import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../domain/models/item.dart';
import '../../domain/models/wish.dart';
import '../services/api_client.dart';
import '../services/local_storage.dart';

/// Offline-first Single Source of Truth repository.
/// Always writes locally immediately for 0ms native feel, and syncs to the
/// user's self-hosted Go server when configured.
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
    savedAmount: 0,
    resistedCount: 0,
  );
  ServerConfig _serverConfig = const ServerConfig();
  ThemeMode _themeMode = ThemeMode.system;

  DuwuSnapshot get snapshot => _snapshot;
  ServerConfig get serverConfig => _serverConfig;
  ThemeMode get themeMode => _themeMode;

  Future<void> init() async {
    _snapshot = await storage.loadSnapshot();
    _serverConfig = await storage.loadServerConfig();
    _themeMode = _parseThemeMode(await storage.loadThemeMode());
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    _themeMode = mode;
    await storage.saveThemeMode(_encodeThemeMode(mode));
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

  /// Pulls latest snapshot from self-hosted server; merges any offline user-created items first.
  Future<void> syncWithServer() async {
    if (!_serverConfig.isConfigured) return;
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
          savedAmount: _snapshot.savedAmount,
          resistedCount: _snapshot.resistedCount,
        ),
      );
    } else {
      _snapshot = remote;
    }
    await storage.saveSnapshot(_snapshot);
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

  Future<ParsedLinkItem> parseEcommerceLink(
    String text, {
    bool generateSticker = true,
  }) {
    if (!_serverConfig.isConfigured) {
      throw const HttpException('请先绑定个人服务器以解析商品链接');
    }
    return apiClient.parseEcommerceLink(
      _serverConfig,
      text,
      generateSticker: generateSticker,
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
    final items = List<AssetItem>.from(_snapshot.items);
    final idx = items.indexWhere((e) => e.id == item.id);
    if (idx >= 0) {
      items[idx] = item;
    } else {
      items.insert(0, item);
    }
    _snapshot = DuwuSnapshot(
      items: items,
      wishes: _snapshot.wishes,
      savedAmount: _snapshot.savedAmount,
      resistedCount: _snapshot.resistedCount,
    );
    await storage.saveSnapshot(_snapshot);

    if (_serverConfig.isConfigured) {
      try {
        await apiClient.upsertItem(_serverConfig, item);
      } catch (_) {}
    }
  }

  Future<void> addExtra(String itemId, ItemExtra extra) async {
    final items = _snapshot.items.map((it) {
      if (it.id != itemId) return it;
      return it.copyWith(extras: [...it.extras, extra]);
    }).toList();
    _snapshot = DuwuSnapshot(
      items: items,
      wishes: _snapshot.wishes,
      savedAmount: _snapshot.savedAmount,
      resistedCount: _snapshot.resistedCount,
    );
    await storage.saveSnapshot(_snapshot);

    if (_serverConfig.isConfigured) {
      try {
        await apiClient.addExtra(_serverConfig, itemId, extra);
      } catch (_) {}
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
    _snapshot = DuwuSnapshot(
      items: items,
      wishes: _snapshot.wishes,
      savedAmount: _snapshot.savedAmount,
      resistedCount: _snapshot.resistedCount,
    );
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
      } catch (_) {}
    }
  }

  Future<void> deleteItem(String itemId) async {
    final items = _snapshot.items.where((it) => it.id != itemId).toList();
    _snapshot = DuwuSnapshot(
      items: items,
      wishes: _snapshot.wishes,
      savedAmount: _snapshot.savedAmount,
      resistedCount: _snapshot.resistedCount,
    );
    await storage.saveSnapshot(_snapshot);

    if (_serverConfig.isConfigured) {
      try {
        await apiClient.deleteItem(_serverConfig, itemId);
      } catch (_) {}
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
    _snapshot = DuwuSnapshot(
      items: _snapshot.items,
      wishes: wishes,
      savedAmount: _snapshot.savedAmount,
      resistedCount: _snapshot.resistedCount,
    );
    await storage.saveSnapshot(_snapshot);

    if (_serverConfig.isConfigured) {
      try {
        await apiClient.upsertWish(_serverConfig, wish);
      } catch (_) {}
    }
  }

  Future<void> abandonWish(String wishId) async {
    final target = _snapshot.wishes.where((w) => w.id == wishId).firstOrNull;
    if (target == null) return;
    final wishes = _snapshot.wishes.where((w) => w.id != wishId).toList();
    _snapshot = DuwuSnapshot(
      items: _snapshot.items,
      wishes: wishes,
      savedAmount: _snapshot.savedAmount + target.price,
      resistedCount: _snapshot.resistedCount + 1,
    );
    await storage.saveSnapshot(_snapshot);

    if (_serverConfig.isConfigured) {
      try {
        await apiClient.updateWishStatus(_serverConfig, wishId, WishStatus.abandoned);
      } catch (_) {}
    }
  }

  Future<void> fulfillWish(String wishId, String todayStr) async {
    final target = _snapshot.wishes.where((w) => w.id == wishId).firstOrNull;
    if (target == null) return;
    final wishes = _snapshot.wishes.where((w) => w.id != wishId).toList();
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
    _snapshot = DuwuSnapshot(
      items: [newItem, ..._snapshot.items],
      wishes: wishes,
      savedAmount: _snapshot.savedAmount,
      resistedCount: _snapshot.resistedCount,
    );
    await storage.saveSnapshot(_snapshot);

    if (_serverConfig.isConfigured) {
      try {
        await apiClient.updateWishStatus(_serverConfig, wishId, WishStatus.bought);
        await apiClient.upsertItem(_serverConfig, newItem);
      } catch (_) {}
    }
  }

  String exportBackupJson() => const JsonEncoder.withIndent('  ').convert(_snapshot.toJson());

  Future<void> importBackupJson(String rawJson) async {
    final parsed = DuwuSnapshot.fromJson(jsonDecode(rawJson) as Map<String, dynamic>);
    _snapshot = parsed;
    await storage.saveSnapshot(_snapshot);
    if (_serverConfig.isConfigured) {
      try {
        await apiClient.importSnapshot(_serverConfig, _snapshot);
      } catch (_) {}
    }
  }

  Future<void> clearAllLocalData() async {
    _snapshot = storage.createEmptySnapshot();
    await storage.saveSnapshot(_snapshot);
  }
}
