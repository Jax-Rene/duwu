import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../domain/models/item.dart';
import '../../domain/models/wish.dart';
import '../services/api_client.dart';
import '../services/local_storage.dart';
import '../services/native_bridge.dart';

/// Offline-first Single Source of Truth repository with persistent mutation queue
/// and automatic local-photo upload backfill on reconnect.
class DuwuRepository {
  DuwuRepository({
    required this.storage,
    required this.apiClient,
  });

  final LocalStorageService storage;
  final ApiClient apiClient;

  DuwuSnapshot _snapshot = const DuwuSnapshot(
    items: [],
    wishes: [],
    archivedWishes: [],
    savedAmount: 0,
    resistedCount: 0,
  );
  ServerConfig _serverConfig = const ServerConfig();
  ThemeMode _themeMode = ThemeMode.system;
  List<PendingSyncOp> _pendingOps = [];
  List<String> _customCategories = [];
  ReminderSettings _reminderSettings = const ReminderSettings();
  WidgetPreferences _widgetPreferences = const WidgetPreferences();

  DuwuSnapshot get snapshot => _snapshot;
  ServerConfig get serverConfig => _serverConfig;
  ThemeMode get themeMode => _themeMode;
  int get pendingSyncCount => _pendingOps.length;
  List<String> get customCategories => List.unmodifiable(_customCategories);
  ReminderSettings get reminderSettings => _reminderSettings;
  WidgetPreferences get widgetPreferences => _widgetPreferences;

  Future<void> init() async {
    _snapshot = await storage.loadSnapshot();
    _serverConfig = await storage.loadServerConfig();
    _themeMode = _parseThemeMode(await storage.loadThemeMode());
    _pendingOps = await storage.loadPendingOps();
    _customCategories = await storage.loadCustomCategories();
    _reminderSettings = await storage.loadReminderSettings();
    _widgetPreferences = await storage.loadWidgetPreferences();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    _themeMode = mode;
    await storage.saveThemeMode(_encodeThemeMode(mode));
  }

  Future<void> saveCustomCategories(List<String> categories) async {
    final cleaned = <String>[];
    for (final c in categories) {
      final t = c.trim();
      if (t.isNotEmpty && !cleaned.contains(t)) {
        cleaned.add(t);
      }
    }
    _customCategories = cleaned;
    await storage.saveCustomCategories(_customCategories);
  }

  Future<void> saveReminderSettings(ReminderSettings settings) async {
    _reminderSettings = settings;
    await storage.saveReminderSettings(settings);
  }

  Future<void> saveWidgetPreferences(WidgetPreferences prefs) async {
    _widgetPreferences = prefs;
    await storage.saveWidgetPreferences(prefs);
  }

  ThemeMode _parseThemeMode(String raw) {
    switch (raw) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }

  String _encodeThemeMode(ThemeMode mode) {
    switch (mode) {
      case ThemeMode.light:
        return 'light';
      case ThemeMode.dark:
        return 'dark';
      case ThemeMode.system:
        return 'system';
    }
  }

  Future<void> saveServerConfig(ServerConfig config) async {
    _serverConfig = config;
    await storage.saveServerConfig(config);
  }

  /// Verifies BOTH server reachability AND Bearer API Token validity against `/api/v1/snapshot`.
  Future<DuwuSnapshot> verifyAuthAndFetch(ServerConfig config) {
    return apiClient.fetchSnapshot(config);
  }

  Future<void> _enqueueOp(String type, Map<String, dynamic> payload) async {
    final op = PendingSyncOp(
      id: 'op_${DateTime.now().microsecondsSinceEpoch}',
      type: type,
      payload: payload,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    _pendingOps = [..._pendingOps, op];
    await storage.savePendingOps(_pendingOps);
  }

  Future<String> _maybeUploadLocalFile(String url) async {
    if (!url.startsWith('file:')) return url;
    final path = url.substring(5);
    final file = File(path);
    if (!await file.exists()) return url;
    final uploaded = await apiClient.uploadImage(_serverConfig, file);
    return uploaded.isNotEmpty ? uploaded : url;
  }

  Future<AssetItem> _uploadItemLocalMedia(AssetItem item) async {
    var changed = false;
    var cover = item.imageUrl;
    if (cover.startsWith('file:')) {
      final up = await _maybeUploadLocalFile(cover);
      if (up != cover) {
        cover = up;
        changed = true;
      }
    }
    final newReceipts = <String>[];
    for (final r in item.receiptUrls) {
      if (r.startsWith('file:')) {
        final up = await _maybeUploadLocalFile(r);
        if (up != r) changed = true;
        newReceipts.add(up);
      } else {
        newReceipts.add(r);
      }
    }
    if (!changed) return item;
    final updated = item.copyWith(imageUrl: cover, receiptUrls: newReceipts);
    _replaceLocalItem(updated);
    await storage.saveSnapshot(_snapshot);
    return updated;
  }

  Future<WishItem> _uploadWishLocalMedia(WishItem wish) async {
    if (!wish.imageUrl.startsWith('file:')) return wish;
    final up = await _maybeUploadLocalFile(wish.imageUrl);
    if (up == wish.imageUrl) return wish;
    final updated = wish.copyWith(imageUrl: up);
    final wishes = _snapshot.wishes.map((w) => w.id == updated.id ? updated : w).toList();
    _snapshot = _copySnapshot(wishes: wishes);
    await storage.saveSnapshot(_snapshot);
    return updated;
  }

  void _replaceLocalItem(AssetItem item) {
    final items = List<AssetItem>.from(_snapshot.items);
    final idx = items.indexWhere((e) => e.id == item.id);
    if (idx >= 0) {
      items[idx] = item;
    } else {
      items.insert(0, item);
    }
    _snapshot = _copySnapshot(items: items);
  }

  DuwuSnapshot _copySnapshot({
    List<AssetItem>? items,
    List<WishItem>? wishes,
    List<WishItem>? archivedWishes,
    double? savedAmount,
    int? resistedCount,
  }) {
    return DuwuSnapshot(
      items: items ?? _snapshot.items,
      wishes: wishes ?? _snapshot.wishes,
      archivedWishes: archivedWishes ?? _snapshot.archivedWishes,
      savedAmount: savedAmount ?? _snapshot.savedAmount,
      resistedCount: resistedCount ?? _snapshot.resistedCount,
    );
  }

  /// Flushes pending offline mutations & local image uploads first, then pulls remote snapshot.
  /// Never clobbers unsynced local changes if flushing fails.
  Future<void> syncWithServer() async {
    if (!_serverConfig.isConfigured) return;

    // 1. Backfill any unuploaded local file: photos on current items/wishes
    for (final it in List<AssetItem>.from(_snapshot.items)) {
      final hasLocal = it.imageUrl.startsWith('file:') ||
          it.receiptUrls.any((r) => r.startsWith('file:'));
      if (hasLocal) {
        final uploaded = await _uploadItemLocalMedia(it);
        if (uploaded.imageUrl != it.imageUrl ||
            uploaded.receiptUrls.join('|') != it.receiptUrls.join('|')) {
          await apiClient.upsertItem(_serverConfig, uploaded);
        }
      }
    }
    for (final w in List<WishItem>.from(_snapshot.wishes)) {
      if (w.imageUrl.startsWith('file:')) {
        final uploaded = await _uploadWishLocalMedia(w);
        if (uploaded.imageUrl != w.imageUrl) {
          await apiClient.upsertWish(_serverConfig, uploaded);
        }
      }
    }

    // 2. Replay pending offline operations in FIFO order
    while (_pendingOps.isNotEmpty) {
      final op = _pendingOps.first;
      await _replayOp(op);
      _pendingOps = _pendingOps.sublist(1);
      await storage.savePendingOps(_pendingOps);
    }

    // 3. Pull authoritative snapshot from server
    final remote = await apiClient.fetchSnapshot(_serverConfig);
    final localRealItems =
        _snapshot.items.where((i) => !i.id.startsWith('seed_')).toList();
    final localRealWishes =
        _snapshot.wishes.where((w) => !w.id.startsWith('seed_')).toList();

    if (remote.items.isEmpty &&
        remote.wishes.isEmpty &&
        (localRealItems.isNotEmpty || localRealWishes.isNotEmpty)) {
      _snapshot = await apiClient.importSnapshot(
        _serverConfig,
        DuwuSnapshot(
          items: localRealItems,
          wishes: localRealWishes,
          archivedWishes: _snapshot.archivedWishes,
          savedAmount: _snapshot.savedAmount,
          resistedCount: _snapshot.resistedCount,
        ),
      );
    } else {
      _snapshot = remote;
    }
    await storage.saveSnapshot(_snapshot);
  }

  Future<void> _replayOp(PendingSyncOp op) async {
    switch (op.type) {
      case 'upsertItem':
        var item = AssetItem.fromJson(op.payload);
        item = await _uploadItemLocalMedia(item);
        await apiClient.upsertItem(_serverConfig, item);
        return;
      case 'addExtra':
        final itemId = op.payload['itemId'] as String? ?? '';
        final extra = ItemExtra.fromJson(
          Map<String, dynamic>.from(op.payload['extra'] as Map? ?? const {}),
        );
        try {
          await apiClient.addExtra(_serverConfig, itemId, extra);
        } on HttpException catch (e) {
          if (!e.message.contains('404')) rethrow;
        }
        return;
      case 'updateExtra':
        final itemId = op.payload['itemId'] as String? ?? '';
        final extra = ItemExtra.fromJson(
          Map<String, dynamic>.from(op.payload['extra'] as Map? ?? const {}),
        );
        try {
          await apiClient.updateExtra(_serverConfig, itemId, extra);
        } on HttpException catch (e) {
          if (!e.message.contains('404')) rethrow;
        }
        return;
      case 'deleteExtra':
        final itemId = op.payload['itemId'] as String? ?? '';
        final extraId = op.payload['extraId'] as String? ?? '';
        try {
          await apiClient.deleteExtra(_serverConfig, itemId, extraId);
        } on HttpException catch (e) {
          if (!e.message.contains('404')) rethrow;
        }
        return;
      case 'retireItem':
        try {
          await apiClient.retireItem(
            _serverConfig,
            op.payload['itemId'] as String? ?? '',
            recovered: (op.payload['recovered'] as num?)?.toDouble() ?? 0,
            reason: op.payload['reason'] as String? ?? '',
            retiredDate: op.payload['retiredDate'] as String? ?? '',
          );
        } on HttpException catch (e) {
          if (!e.message.contains('404')) rethrow;
        }
        return;
      case 'deleteItem':
        await apiClient.deleteItem(_serverConfig, op.payload['itemId'] as String? ?? '');
        return;
      case 'upsertWish':
        var wish = WishItem.fromJson(op.payload);
        wish = await _uploadWishLocalMedia(wish);
        await apiClient.upsertWish(_serverConfig, wish);
        return;
      case 'updateWishStatus':
        await apiClient.updateWishStatus(
          _serverConfig,
          op.payload['wishId'] as String? ?? '',
          WishStatus.fromString(op.payload['status'] as String?),
        );
        return;
      case 'deleteWish':
        await apiClient.deleteWish(_serverConfig, op.payload['wishId'] as String? ?? '');
        return;
      case 'renameSpace':
        await apiClient.renameSpace(
          _serverConfig,
          oldRoom: op.payload['oldRoom'] as String? ?? '',
          newRoom: op.payload['newRoom'] as String? ?? '',
          oldContainer: op.payload['oldContainer'] as String? ?? '',
          newContainer: op.payload['newContainer'] as String? ?? '',
        );
        return;
      case 'moveItems':
        final ids = (op.payload['itemIds'] as List<dynamic>? ?? const [])
            .whereType<String>()
            .toList();
        await apiClient.moveItems(
          _serverConfig,
          itemIds: ids,
          room: op.payload['room'] as String? ?? '',
          container: op.payload['container'] as String? ?? '',
        );
        return;
    }
  }

  Future<AiConfigStatus> getAiConfig() async {
    if (!_serverConfig.isConfigured) return const AiConfigStatus();
    return apiClient.getAiConfig(_serverConfig);
  }

  Future<AiConfigStatus> saveAiConfig({
    String? apiKey,
    String? imageModel,
    String? visionModel,
  }) {
    if (!_serverConfig.isConfigured) {
      throw const HttpException('请先绑定个人服务器');
    }
    return apiClient.saveAiConfig(
      _serverConfig,
      apiKey: apiKey,
      imageModel: imageModel,
      visionModel: visionModel,
    );
  }

  Future<AiRecognizeResult> recognizePhoto(File file) {
    if (!_serverConfig.isConfigured) {
      throw const HttpException('请先绑定个人服务器以使用 AI 识物');
    }
    return apiClient.recognizePhoto(_serverConfig, file);
  }

  Future<ParseOrdersResponse> parseOrderScreenshot(File file) {
    if (!_serverConfig.isConfigured) {
      throw const HttpException('请先绑定个人服务器以使用订单截图导入');
    }
    return apiClient.parseOrderScreenshot(_serverConfig, file);
  }

  static final _reFirstHttpUrl =
      RegExp(r'https?://[^\s\u4e00-\u9fff「」【】<>"]+');

  Future<ParsedLinkItem> parseEcommerceLink(
    String text, {
    bool generateSticker = true,
  }) async {
    if (!_serverConfig.isConfigured) {
      throw const HttpException('请先绑定个人服务器以解析商品链接');
    }
    Map<String, dynamic>? pageContext;
    final match = _reFirstHttpUrl.firstMatch(text);
    if (match != null) {
      final rawUrl =
          match.group(0)?.replaceAll(RegExp(r'[.,;!?)\]}]+$'), '') ?? '';
      if (rawUrl.isNotEmpty) {
        final snap =
            await NativeBridgeService.instance.fetchWebPageSnapshot(rawUrl);
        if (snap != null && snap.hasAnySignal) {
          pageContext = snap.toJson();
        }
      }
    }
    return apiClient.parseEcommerceLink(
      _serverConfig,
      text,
      generateSticker: generateSticker,
      pageContext: pageContext,
    );
  }

  Future<ResaleCopyResult> generateResaleCopy(
    AssetItem item, {
    String platform = '闲鱼',
    String condition = '95新，功能完好',
  }) {
    if (!_serverConfig.isConfigured) {
      throw const HttpException('请先绑定个人服务器以使用 AI 生成出物文案');
    }
    return apiClient.generateResaleCopy(
      _serverConfig,
      item,
      platform: platform,
      condition: condition,
    );
  }

  Future<String> generateSticker({
    required String name,
    String brand = '',
    String category = '',
  }) {
    if (!_serverConfig.isConfigured) {
      throw const HttpException('请先绑定个人服务器以生成手绘贴图');
    }
    return apiClient.generateSticker(
      _serverConfig,
      name: name,
      brand: brand,
      category: category,
    );
  }

  Future<String?> uploadPhoto(File file) async {
    if (!_serverConfig.isConfigured) {
      return 'file:${file.path}';
    }
    try {
      return await apiClient.uploadImage(_serverConfig, file);
    } catch (_) {
      return 'file:${file.path}';
    }
  }

  Future<void> upsertItem(AssetItem item) async {
    _replaceLocalItem(item);
    await storage.saveSnapshot(_snapshot);

    if (_serverConfig.isConfigured) {
      try {
        final uploaded = await _uploadItemLocalMedia(item);
        await apiClient.upsertItem(_serverConfig, uploaded);
      } catch (_) {
        await _enqueueOp('upsertItem', item.toJson());
      }
    }
  }

  Future<void> addExtra(String itemId, ItemExtra extra) async {
    final items = _snapshot.items.map((it) {
      if (it.id != itemId) return it;
      return it.copyWith(extras: [...it.extras, extra]);
    }).toList();
    _snapshot = _copySnapshot(items: items);
    await storage.saveSnapshot(_snapshot);

    if (_serverConfig.isConfigured) {
      try {
        await apiClient.addExtra(_serverConfig, itemId, extra);
      } catch (_) {
        await _enqueueOp('addExtra', {
          'itemId': itemId,
          'extra': extra.toJson(),
        });
      }
    }
  }

  Future<void> updateExtra(String itemId, ItemExtra extra) async {
    final items = _snapshot.items.map((it) {
      if (it.id != itemId) return it;
      final nextExtras = it.extras
          .map((e) => e.id == extra.id ? extra : e)
          .toList();
      return it.copyWith(extras: nextExtras);
    }).toList();
    _snapshot = _copySnapshot(items: items);
    await storage.saveSnapshot(_snapshot);

    if (_serverConfig.isConfigured) {
      try {
        await apiClient.updateExtra(_serverConfig, itemId, extra);
      } catch (_) {
        await _enqueueOp('updateExtra', {
          'itemId': itemId,
          'extra': extra.toJson(),
        });
      }
    }
  }

  Future<void> deleteExtra(String itemId, String extraId) async {
    final items = _snapshot.items.map((it) {
      if (it.id != itemId) return it;
      final nextExtras = it.extras.where((e) => e.id != extraId).toList();
      return it.copyWith(extras: nextExtras);
    }).toList();
    _snapshot = _copySnapshot(items: items);
    await storage.saveSnapshot(_snapshot);

    if (_serverConfig.isConfigured) {
      try {
        await apiClient.deleteExtra(_serverConfig, itemId, extraId);
      } catch (_) {
        await _enqueueOp('deleteExtra', {
          'itemId': itemId,
          'extraId': extraId,
        });
      }
    }
  }

  Future<void> retireItem(
    String itemId, {
    required double recovered,
    required String reason,
    required String retiredDate,
  }) async {
    final items = _snapshot.items.map((it) {
      if (it.id != itemId) return it;
      return it.copyWith(
        status: ItemStatus.retired,
        recovered: recovered,
        retiredReason: reason,
        retiredDate: retiredDate,
      );
    }).toList();
    _snapshot = _copySnapshot(items: items);
    await storage.saveSnapshot(_snapshot);

    if (_serverConfig.isConfigured) {
      try {
        await apiClient.retireItem(
          _serverConfig,
          itemId,
          recovered: recovered,
          reason: reason,
          retiredDate: retiredDate,
        );
      } catch (_) {
        await _enqueueOp('retireItem', {
          'itemId': itemId,
          'recovered': recovered,
          'reason': reason,
          'retiredDate': retiredDate,
        });
      }
    }
  }

  Future<void> deleteItem(String itemId) async {
    final items = _snapshot.items.where((it) => it.id != itemId).toList();
    _snapshot = _copySnapshot(items: items);
    await storage.saveSnapshot(_snapshot);

    if (_serverConfig.isConfigured) {
      try {
        await apiClient.deleteItem(_serverConfig, itemId);
      } catch (_) {
        await _enqueueOp('deleteItem', {'itemId': itemId});
      }
    }
  }

  Future<void> renameSpace({
    required String oldRoom,
    required String newRoom,
    String oldContainer = '',
    String newContainer = '',
  }) async {
    final cleanNewRoom = newRoom.trim();
    final cleanNewContainer = newContainer.trim();
    final items = _snapshot.items.map((it) {
      if (it.room != oldRoom) return it;
      if (oldContainer.isNotEmpty) {
        if (it.container != oldContainer) return it;
        return it.copyWith(room: cleanNewRoom, container: cleanNewContainer);
      }
      return it.copyWith(room: cleanNewRoom);
    }).toList();
    _snapshot = _copySnapshot(items: items);
    await storage.saveSnapshot(_snapshot);

    if (_serverConfig.isConfigured) {
      try {
        await apiClient.renameSpace(
          _serverConfig,
          oldRoom: oldRoom,
          newRoom: cleanNewRoom,
          oldContainer: oldContainer,
          newContainer: cleanNewContainer,
        );
      } catch (_) {
        await _enqueueOp('renameSpace', {
          'oldRoom': oldRoom,
          'newRoom': cleanNewRoom,
          'oldContainer': oldContainer,
          'newContainer': cleanNewContainer,
        });
      }
    }
  }

  Future<void> moveItems({
    required List<String> itemIds,
    required String room,
    required String container,
  }) async {
    final idSet = itemIds.toSet();
    final cleanRoom = room.trim();
    final cleanContainer = container.trim();
    final items = _snapshot.items.map((it) {
      if (!idSet.contains(it.id)) return it;
      return it.copyWith(room: cleanRoom, container: cleanContainer);
    }).toList();
    _snapshot = _copySnapshot(items: items);
    await storage.saveSnapshot(_snapshot);

    if (_serverConfig.isConfigured) {
      try {
        await apiClient.moveItems(
          _serverConfig,
          itemIds: itemIds,
          room: cleanRoom,
          container: cleanContainer,
        );
      } catch (_) {
        await _enqueueOp('moveItems', {
          'itemIds': itemIds,
          'room': cleanRoom,
          'container': cleanContainer,
        });
      }
    }
  }

  Future<void> addWish(WishItem wish) async {
    final wishes = List<WishItem>.from(_snapshot.wishes);
    final idx = wishes.indexWhere((w) => w.id == wish.id);
    if (idx >= 0) {
      wishes[idx] = wish;
    } else {
      wishes.insert(0, wish);
    }
    _snapshot = _copySnapshot(wishes: wishes);
    await storage.saveSnapshot(_snapshot);

    if (_serverConfig.isConfigured) {
      try {
        final uploaded = await _uploadWishLocalMedia(wish);
        await apiClient.upsertWish(_serverConfig, uploaded);
      } catch (_) {
        await _enqueueOp('upsertWish', wish.toJson());
      }
    }
  }

  Future<void> abandonWish(String wishId) async {
    final target = _snapshot.wishes.where((w) => w.id == wishId).firstOrNull;
    if (target == null) return;
    final wishes = _snapshot.wishes.where((w) => w.id != wishId).toList();
    final archived = [
      target.copyWith(status: WishStatus.abandoned),
      ..._snapshot.archivedWishes.where((w) => w.id != wishId),
    ];
    _snapshot = _copySnapshot(
      wishes: wishes,
      archivedWishes: archived,
      savedAmount: _snapshot.savedAmount + target.price,
      resistedCount: _snapshot.resistedCount + 1,
    );
    await storage.saveSnapshot(_snapshot);

    if (_serverConfig.isConfigured) {
      try {
        await apiClient.updateWishStatus(_serverConfig, wishId, WishStatus.abandoned);
      } catch (_) {
        await _enqueueOp('updateWishStatus', {
          'wishId': wishId,
          'status': WishStatus.abandoned.value,
        });
      }
    }
  }

  Future<void> fulfillWishWithItem(String wishId, AssetItem confirmedItem) async {
    final target = _snapshot.wishes.where((w) => w.id == wishId).firstOrNull;
    final wishes = _snapshot.wishes.where((w) => w.id != wishId).toList();
    final archived = target == null
        ? _snapshot.archivedWishes
        : [
            target.copyWith(status: WishStatus.bought),
            ..._snapshot.archivedWishes.where((w) => w.id != wishId),
          ];
    _snapshot = _copySnapshot(
      items: [confirmedItem, ..._snapshot.items.where((i) => i.id != confirmedItem.id)],
      wishes: wishes,
      archivedWishes: archived,
    );
    await storage.saveSnapshot(_snapshot);

    if (_serverConfig.isConfigured) {
      try {
        await apiClient.updateWishStatus(_serverConfig, wishId, WishStatus.bought);
      } catch (_) {
        await _enqueueOp('updateWishStatus', {
          'wishId': wishId,
          'status': WishStatus.bought.value,
        });
      }
      try {
        final uploaded = await _uploadItemLocalMedia(confirmedItem);
        await apiClient.upsertItem(_serverConfig, uploaded);
      } catch (_) {
        await _enqueueOp('upsertItem', confirmedItem.toJson());
      }
    }
  }

  Future<void> fulfillWish(String wishId, String todayStr) async {
    final target = _snapshot.wishes.where((w) => w.id == wishId).firstOrNull;
    if (target == null) return;
    final newItem = AssetItem(
      id: 'it_${DateTime.now().millisecondsSinceEpoch}',
      name: target.name,
      brand: target.brand.isEmpty ? '自选' : target.brand,
      category: target.category,
      price: target.price,
      purchaseDate: todayStr,
      status: ItemStatus.active,
      room: '书房',
      container: '待整理',
      note: target.reason,
      imageUrl: target.imageUrl,
      channel: '心愿单转入',
    );
    await fulfillWishWithItem(wishId, newItem);
  }

  Future<void> deleteWish(String wishId) async {
    final wishes = _snapshot.wishes.where((w) => w.id != wishId).toList();
    final archived =
        _snapshot.archivedWishes.where((w) => w.id != wishId).toList();
    _snapshot = _copySnapshot(wishes: wishes, archivedWishes: archived);
    await storage.saveSnapshot(_snapshot);

    if (_serverConfig.isConfigured) {
      try {
        await apiClient.deleteWish(_serverConfig, wishId);
      } catch (_) {
        await _enqueueOp('deleteWish', {'wishId': wishId});
      }
    }
  }

  Future<Uint8List> downloadBackupZip() {
    if (!_serverConfig.isConfigured) {
      throw const HttpException('请先绑定个人服务器');
    }
    return apiClient.downloadBackupZip(_serverConfig);
  }

  Future<Uint8List> downloadExportCsv() {
    if (!_serverConfig.isConfigured) {
      throw const HttpException('请先绑定个人服务器');
    }
    return apiClient.downloadExportCsv(_serverConfig);
  }

  Future<CleanupUploadsResult> cleanupOrphanUploads() {
    if (!_serverConfig.isConfigured) {
      throw const HttpException('请先绑定个人服务器');
    }
    return apiClient.cleanupOrphanUploads(_serverConfig);
  }

  String exportBackupJson() => const JsonEncoder.withIndent('  ').convert(_snapshot.toJson());

  Future<void> importBackupJson(String rawJson) async {
    final parsed = DuwuSnapshot.fromJson(jsonDecode(rawJson) as Map<String, dynamic>);
    _snapshot = parsed;
    _pendingOps = [];
    await storage.savePendingOps(_pendingOps);
    await storage.saveSnapshot(_snapshot);
    if (_serverConfig.isConfigured) {
      try {
        _snapshot = await apiClient.importSnapshot(_serverConfig, _snapshot);
        await storage.saveSnapshot(_snapshot);
      } catch (_) {}
    }
  }

  Future<void> clearAllLocalData() async {
    _snapshot = storage.createEmptySnapshot();
    _pendingOps = [];
    await storage.savePendingOps(_pendingOps);
    await storage.saveSnapshot(_snapshot);
  }
}
