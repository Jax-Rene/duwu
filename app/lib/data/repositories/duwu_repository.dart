import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../domain/models/item.dart';
import '../../domain/models/wish.dart';
import '../services/api_client.dart';
import '../services/local_storage.dart';
import '../services/media_integrity.dart';
import '../services/native_bridge.dart';

class ServerBindCommitResult {
  const ServerBindCommitResult({this.followUpSyncError});

  /// Non-null when the server binding committed durably, but the immediate
  /// post-bind follow-up sync failed and remains retryable.
  final Object? followUpSyncError;

  bool get followUpSyncSucceeded => followUpSyncError == null;
}

/// Offline-first Single Source of Truth repository with persistent mutation queue,
/// safe initial-bind merge, cross-server isolation, and serialized sync.
class DuwuRepository {
  DuwuRepository({
    required this.storage,
    required this.apiClient,
    LocalMediaStore? mediaStore,
  }) : mediaStore =
           mediaStore ??
           LocalMediaStore(
             imageNormalizer: Platform.isAndroid
                 ? NativeBridgeService.instance.normalizeImageForUpload
                 : null,
           );

  final LocalStorageService storage;
  final ApiClient apiClient;
  final LocalMediaStore mediaStore;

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

  int _mutationEpoch = 0;
  int _opSeq = 0;
  Future<void>? _inFlightSync;
  final Set<Future<void>> _activeDirectMutations = {};
  Future<void> _localWriteTail = Future<void>.value();
  bool _bindInProgress = false;
  bool _committingBinding = false;
  bool _importInProgress = false;
  bool _clearInProgress = false;
  bool _drainingMutations = false;
  List<PendingSyncOp> _concurrentOpsDuringBind = [];

  DuwuSnapshot get snapshot => _snapshot;
  ServerConfig get serverConfig => _serverConfig;
  ThemeMode get themeMode => _themeMode;
  int get pendingSyncCount => _pendingOps.length;
  List<String> get customCategories => List.unmodifiable(_customCategories);
  ReminderSettings get reminderSettings => _reminderSettings;
  WidgetPreferences get widgetPreferences => _widgetPreferences;

  int get unuploadedLocalMediaCount {
    return _countLocalMediaOnItems(
          _snapshot.items.where((i) => !i.id.startsWith('seed_')),
        ) +
        _countLocalMediaOnWishes(
          _snapshot.wishes.where((w) => !w.id.startsWith('seed_')),
        ) +
        _countLocalMediaOnWishes(
          _snapshot.archivedWishes.where((w) => !w.id.startsWith('seed_')),
        );
  }

  bool get hasUnuploadedLocalMedia => unuploadedLocalMediaCount > 0;

  Future<void> init() async {
    final local = await storage.loadLocalData();
    _snapshot = local.snapshot;
    _pendingOps = local.pendingOps;
    _serverConfig = await storage.loadServerConfig();
    _themeMode = _parseThemeMode(await storage.loadThemeMode());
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

  Future<void> saveServerConfig(ServerConfig config) {
    return _runSerializedLocalWrite(() async {
      await storage.saveServerConfig(config);
      _serverConfig = config;
    });
  }

  bool get _credentialsUnavailable =>
      !_serverConfig.isConfigured && storage.lastServerConfigError != null;

  bool get isServerCredentialsLocked => _credentialsUnavailable;

  static bool _hasSnapshotData(DuwuSnapshot s) =>
      s.items.any((i) => !i.id.startsWith('seed_')) ||
      s.wishes.any((w) => !w.id.startsWith('seed_')) ||
      s.archivedWishes.any((w) => !w.id.startsWith('seed_')) ||
      s.savedAmount > 0 ||
      s.resistedCount > 0;

  /// Serializes local storage commits and in-memory state publication without
  /// holding the barrier across network requests or media file copies.
  Future<T> _runSerializedLocalWrite<T>(Future<T> Function() action) {
    final prev = _localWriteTail;
    final done = Completer<void>();
    _localWriteTail = done.future;

    Future<T> run() async {
      await prev;
      try {
        return await action();
      } finally {
        if (!done.isCompleted) done.complete();
      }
    }

    return run();
  }

  void _ensureCanMutate() {
    if (_committingBinding) {
      throw const DuwuSyncException(
        ServerBindErrorCode.bindInProgress,
        '正在切换本机数据，请稍后再保存。',
      );
    }
    if (_clearInProgress) {
      throw const DuwuSyncException(
        ServerBindErrorCode.bindInProgress,
        '正在清理本机数据，请稍后再保存。',
      );
    }
  }

  void _ensureCanClearLocalData() {
    if (_clearInProgress) {
      throw const DuwuSyncException(
        ServerBindErrorCode.bindInProgress,
        '正在清理本机数据，请勿重复操作',
      );
    }
    if (_bindInProgress || _committingBinding) {
      throw const DuwuSyncException(
        ServerBindErrorCode.bindInProgress,
        '正在执行服务器绑定，请等待完成后再清理本机数据',
      );
    }
    if (_importInProgress) {
      throw const DuwuSyncException(
        ServerBindErrorCode.bindInProgress,
        '正在导入备份，请等待完成后再清理本机数据',
      );
    }
    if (_inFlightSync != null) {
      throw const DuwuSyncException(
        ServerBindErrorCode.syncFailed,
        '正在同步数据，请等待同步完成后再清理本机数据',
      );
    }
    if (_activeDirectMutations.isNotEmpty || _drainingMutations) {
      throw const DuwuSyncException(
        ServerBindErrorCode.syncFailed,
        '当前有数据变更正在提交，请稍后再清理本机数据',
      );
    }
  }

  Future<void> _drainActiveDirectMutations() async {
    while (_activeDirectMutations.isNotEmpty) {
      await Future.wait(List<Future<void>>.from(_activeDirectMutations));
    }
  }

  Future<void> _commitBinding(
    ServerConfig target,
    DuwuSnapshot snapshot,
    List<PendingSyncOp> operations,
  ) async {
    if (_activeDirectMutations.isNotEmpty || _clearInProgress) {
      throw const DuwuSyncException(
        ServerBindErrorCode.stalePlan,
        '正在保存本机数据，请完成后重试。',
      );
    }
    _committingBinding = true;
    try {
      await _runSerializedLocalWrite(() async {
        if (_activeDirectMutations.isNotEmpty || _clearInProgress) {
          throw const DuwuSyncException(
            ServerBindErrorCode.stalePlan,
            '正在保存本机数据，请完成后重试。',
          );
        }
        // Publish only after the new credentials, snapshot and pending queue
        // have all been committed to the same storage slot.
        await storage.saveServerBinding(target, snapshot, operations);
        _serverConfig = target;
        _snapshot = snapshot;
        _pendingOps = operations;
      });
    } finally {
      _committingBinding = false;
    }
  }

  /// Verifies BOTH server reachability AND Bearer API Token validity against `/api/v1/snapshot`.
  Future<DuwuSnapshot> verifyAuthAndFetch(ServerConfig config) async {
    final validation = requireValidServerConfig(config);
    final normalized = config.copyWith(
      baseUrl: validation.normalizedBaseUrl,
      apiToken: config.apiToken.trim(),
    );
    return sanitizeUntrustedSnapshot(await apiClient.fetchSnapshot(normalized));
  }

  bool _serverConfigEquals(ServerConfig a, ServerConfig b) {
    return a.baseUrl.trim() == b.baseUrl.trim() &&
        a.apiToken.trim() == b.apiToken.trim() &&
        a.allowInsecureLanHttp == b.allowInsecureLanHttp;
  }

  int _countLocalMediaOnItems(Iterable<AssetItem> items) {
    var count = 0;
    for (final it in items) {
      if (isLocalFileMediaUrl(it.imageUrl)) count++;
      for (final r in it.receiptUrls) {
        if (isLocalFileMediaUrl(r)) count++;
      }
    }
    return count;
  }

  int _countLocalMediaOnWishes(Iterable<WishItem> wishes) {
    var count = 0;
    for (final w in wishes) {
      if (isLocalFileMediaUrl(w.imageUrl)) count++;
    }
    return count;
  }

  PendingSyncOp _createOp(String type, Map<String, dynamic> payload) {
    return PendingSyncOp(
      id: 'op_${DateTime.now().microsecondsSinceEpoch}_${++_opSeq}',
      type: type,
      payload: payload,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  /// Recovers credentials only while locked and the re-entered origin matches
  /// the active slot's saved SHA-256 fingerprint, using a read-only check.
  Future<void> recoverOriginalServerCredentials(
    ServerConfig rawConfig, {
    bool confirmed = false,
  }) async {
    if (!_credentialsUnavailable) {
      throw const DuwuSyncException(
        ServerBindErrorCode.stalePlan,
        '当前无需恢复服务器凭证，请使用常规绑定流程。',
      );
    }
    if (!confirmed) {
      throw const DuwuSyncException(
        ServerBindErrorCode.confirmationRequired,
        '请先确认这是原服务器后再恢复连接。',
      );
    }
    if (_bindInProgress || _committingBinding) {
      throw const DuwuSyncException(
        ServerBindErrorCode.bindInProgress,
        '正在处理服务器连接，请稍候。',
      );
    }
    if (_activeDirectMutations.isNotEmpty ||
        _inFlightSync != null ||
        _importInProgress ||
        _clearInProgress) {
      throw const DuwuSyncException(
        ServerBindErrorCode.stalePlan,
        '正在保存或同步数据，请稍后重试。',
      );
    }

    final validation = requireValidServerConfig(rawConfig);
    final targetConfig = ServerConfig(
      baseUrl: validation.normalizedBaseUrl,
      apiToken: rawConfig.apiToken.trim(),
      allowInsecureLanHttp: rawConfig.allowInsecureLanHttp,
    );
    final epochBefore = _mutationEpoch;
    void checkUnchanged() {
      if (!_credentialsUnavailable ||
          _mutationEpoch != epochBefore ||
          _activeDirectMutations.isNotEmpty ||
          _clearInProgress) {
        throw const DuwuSyncException(
          ServerBindErrorCode.stalePlan,
          '恢复期间本机数据已变化，请重新确认后再试。',
        );
      }
    }

    _bindInProgress = true;
    try {
      if (!await storage.matchesActiveServerFingerprint(
        validation.canonicalKey,
      )) {
        throw const DuwuSyncException(
          ServerBindErrorCode.invalidUrl,
          '无法确认这是原绑定服务器，已取消恢复并保留本机记录。请核对原服务器地址后重试。',
        );
      }
      checkUnchanged();
      final remote = sanitizeUntrustedSnapshot(
        await apiClient.fetchSnapshot(targetConfig),
      );
      checkUnchanged();
      if (_hasSnapshotData(_snapshot) && !_hasSnapshotData(remote)) {
        throw const DuwuSyncException(
          ServerBindErrorCode.conflict,
          '服务器当前没有任何记录，但本机仍有数据。为保护本机记录，已取消恢复，请先确认服务端状态或导出备份。',
        );
      }
      await _commitBinding(
        targetConfig,
        _snapshot,
        List<PendingSyncOp>.from(_pendingOps),
      );
    } finally {
      _bindInProgress = false;
    }
  }

  int _countSharedSameServerUpgradeEvidence(
    DuwuSnapshot local,
    List<PendingSyncOp> pendingOps,
    DuwuSnapshot remote,
  ) {
    final remoteItemIds = <String>{
      for (final it in remote.items)
        if (!it.id.startsWith('seed_')) it.id,
    };
    final remoteWishIds = <String>{
      for (final w in remote.wishes)
        if (!w.id.startsWith('seed_')) w.id,
      for (final w in remote.archivedWishes)
        if (!w.id.startsWith('seed_')) w.id,
    };

    final matchedItemIds = <String>{};
    for (final it in local.items) {
      if (!it.id.startsWith('seed_') && remoteItemIds.contains(it.id)) {
        matchedItemIds.add(it.id);
      }
    }

    final matchedWishIds = <String>{};
    for (final w in [...local.wishes, ...local.archivedWishes]) {
      if (!w.id.startsWith('seed_') && remoteWishIds.contains(w.id)) {
        matchedWishIds.add(w.id);
      }
    }

    // Also include pending operations targeting existing remote records
    // (such as offline deletes already removed from the local snapshot).
    for (final op in pendingOps) {
      switch (op.type) {
        case 'upsertItem':
          final id = op.payload['id'] as String? ?? '';
          if (id.isNotEmpty &&
              !id.startsWith('seed_') &&
              remoteItemIds.contains(id)) {
            matchedItemIds.add(id);
          }
          break;
        case 'addExtra':
        case 'updateExtra':
        case 'deleteExtra':
        case 'retireItem':
        case 'deleteItem':
          final id = op.payload['itemId'] as String? ?? '';
          if (id.isNotEmpty &&
              !id.startsWith('seed_') &&
              remoteItemIds.contains(id)) {
            matchedItemIds.add(id);
          }
          break;
        case 'moveItems':
          final ids = op.payload['itemIds'] as List<dynamic>? ?? const [];
          for (final rawId in ids) {
            if (rawId is String &&
                rawId.isNotEmpty &&
                !rawId.startsWith('seed_') &&
                remoteItemIds.contains(rawId)) {
              matchedItemIds.add(rawId);
            }
          }
          break;
        case 'upsertWish':
          final id = op.payload['id'] as String? ?? '';
          if (id.isNotEmpty &&
              !id.startsWith('seed_') &&
              remoteWishIds.contains(id)) {
            matchedWishIds.add(id);
          }
          break;
        case 'updateWishStatus':
        case 'deleteWish':
          final id = op.payload['wishId'] as String? ?? '';
          if (id.isNotEmpty &&
              !id.startsWith('seed_') &&
              remoteWishIds.contains(id)) {
            matchedWishIds.add(id);
          }
          break;
      }
    }

    return matchedItemIds.length + matchedWishIds.length;
  }

  /// Fail-closed guard for same-host legacy HTTP -> HTTPS upgrade: when local
  /// has historical bound records, pending ops, or unuploaded local media,
  /// require positive shared-record evidence on the target HTTPS server.
  int _ensureSameServerHttpsUpgradeEvidence(
    DuwuSnapshot local,
    List<PendingSyncOp> pendingOps,
    DuwuSnapshot remote, {
    required bool hasUnuploadedMedia,
  }) {
    final sharedCount = _countSharedSameServerUpgradeEvidence(
      local,
      pendingOps,
      remote,
    );
    final hasLocalState =
        _hasSnapshotData(local) || pendingOps.isNotEmpty || hasUnuploadedMedia;
    if (!hasLocalState) {
      return sharedCount;
    }
    if (!_hasSnapshotData(remote)) {
      throw const DuwuSyncException(
        ServerBindErrorCode.conflict,
        '新地址没有记录，无法确认是同一数据目录。原配置已保留。请先在设置里选择「复制全量 JSON 备份」，再核对服务器的数据库和图片目录。',
      );
    }
    if (sharedCount == 0) {
      throw const DuwuSyncException(
        ServerBindErrorCode.conflict,
        '新地址与本机没有共同记录，同一服务器的证据不足。原配置已保留。请先在设置里选择「复制全量 JSON 备份」，再核对数据目录。',
      );
    }
    return sharedCount;
  }

  String _unsyncedBeforeSwitchMessage(
    ServerConfig previousConfig,
    List<String> parts,
  ) {
    final summary = parts.join('、');
    final previousValidation = validateServerUrl(
      previousConfig.baseUrl,
      allowInsecureLanHttp: previousConfig.allowInsecureLanHttp,
    );
    return switch (previousValidation.status) {
      ServerUrlStatus.publicHttpRejected =>
        '还有 $summary。原公网 HTTP 已无法连接，已保留现有记录并停止切换。请先导出本机 JSON 备份并单独保存未上传照片与凭证，在核实迁移方案前不要清空。',
      ServerUrlStatus.requiresLanHttpConfirmation =>
        '还有 $summary。原局域网 HTTP 尚未确认，已保留现有记录并停止切换。请先确认原局域网连接同步后再切换，或先导出本机 JSON 备份并单独保存照片后再改用 HTTPS。',
      ServerUrlStatus.invalidUrl =>
        '还有 $summary。原服务器地址无效无法连接，已保留现有记录并停止切换。请先导出本机 JSON 备份并单独保存未上传照片与凭证，在核实迁移方案前不要清空。',
      ServerUrlStatus.validHttps ||
      ServerUrlStatus.validLoopbackHttp ||
      ServerUrlStatus.validLanHttp => '还有 $summary。请连回原服务器，同步后再切换。',
    };
  }

  /// Phase 1 of binding/switching/renewing a server.
  ///
  /// Performs ONLY validation and a read-only `fetchSnapshot`. Never mutates
  /// local snapshot, never saves credentials, and never writes to the remote
  /// server before user confirmation.
  Future<ServerBindPlan> prepareServerBind(ServerConfig rawConfig) async {
    if (_credentialsUnavailable) {
      throw SecureStorageException(storage.lastServerConfigError!);
    }
    final validation = requireValidServerConfig(rawConfig);
    final targetConfig = ServerConfig(
      baseUrl: validation.normalizedBaseUrl,
      apiToken: rawConfig.apiToken.trim(),
      allowInsecureLanHttp:
          validation.isLanHttp && rawConfig.allowInsecureLanHttp,
    );

    final previousConfig = _serverConfig;
    final isAlreadyConfigured = previousConfig.isConfigured;
    final isSameServer =
        isAlreadyConfigured && previousConfig.isSameServer(targetConfig);
    final isSameServerHttpsUpgrade =
        isAlreadyConfigured &&
        !isSameServer &&
        isLegacyPublicHttpToHttpsUpgrade(
          previousConfig.baseUrl,
          targetConfig.baseUrl,
        );
    final isServerSwitch =
        isAlreadyConfigured && !isSameServer && !isSameServerHttpsUpgrade;

    if (isServerSwitch) {
      // Disallow server switching when unsynced local edits or unuploaded local
      // photos/receipts exist. Reject BEFORE contacting the new server.
      final pendingCount = _pendingOps.length;
      final localMediaCount = unuploadedLocalMediaCount;
      if (pendingCount > 0 || localMediaCount > 0) {
        final parts = <String>[];
        if (pendingCount > 0) parts.add('$pendingCount 条待同步变更');
        if (localMediaCount > 0) parts.add('$localMediaCount 张未上传本地图片/凭证');
        throw DuwuSyncException(
          ServerBindErrorCode.unsyncedChangesBeforeSwitch,
          _unsyncedBeforeSwitchMessage(previousConfig, parts),
        );
      }
    }

    final remote = sanitizeUntrustedSnapshot(
      await apiClient.fetchSnapshot(targetConfig),
    );
    final epoch = _mutationEpoch;

    if (isSameServerHttpsUpgrade) {
      final sharedCount = _ensureSameServerHttpsUpgradeEvidence(
        _snapshot,
        _pendingOps,
        remote,
        hasUnuploadedMedia: hasUnuploadedLocalMedia,
      );
      return ServerBindPlan(
        mode: ServerBindMode.sameServerHttpsUpgrade,
        previousConfig: previousConfig,
        targetConfig: targetConfig,
        remoteSnapshot: remote,
        localItemsToUpload: const [],
        localWishesToUpload: const [],
        localArchivedWishesToUpload: const [],
        identicalLocalCount: 0,
        localMediaToUploadCount: unuploadedLocalMediaCount,
        pendingSyncCount: _pendingOps.length,
        sharedRecordCount: sharedCount,
        conflicts: const [],
        localMutationEpoch: epoch,
        localCachedItemCount: _snapshot.items
            .where((i) => !i.id.startsWith('seed_'))
            .length,
        localCachedWishCount: _snapshot.wishes
            .where((w) => !w.id.startsWith('seed_'))
            .length,
        localCachedArchivedWishCount: _snapshot.archivedWishes
            .where((w) => !w.id.startsWith('seed_'))
            .length,
      );
    }

    if (isServerSwitch) {
      return ServerBindPlan(
        mode: ServerBindMode.serverSwitch,
        previousConfig: previousConfig,
        targetConfig: targetConfig,
        remoteSnapshot: remote,
        localItemsToUpload: const [],
        localWishesToUpload: const [],
        localArchivedWishesToUpload: const [],
        identicalLocalCount: 0,
        localMediaToUploadCount: 0,
        conflicts: const [],
        localMutationEpoch: epoch,
        localCachedItemCount: _snapshot.items
            .where((i) => !i.id.startsWith('seed_'))
            .length,
        localCachedWishCount: _snapshot.wishes
            .where((w) => !w.id.startsWith('seed_'))
            .length,
        localCachedArchivedWishCount: _snapshot.archivedWishes
            .where((w) => !w.id.startsWith('seed_'))
            .length,
      );
    }

    if (isSameServer) {
      return ServerBindPlan(
        mode: ServerBindMode.sameServerRenewal,
        previousConfig: previousConfig,
        targetConfig: targetConfig,
        remoteSnapshot: remote,
        localItemsToUpload: const [],
        localWishesToUpload: const [],
        localArchivedWishesToUpload: const [],
        identicalLocalCount: 0,
        localMediaToUploadCount: 0,
        conflicts: const [],
        localMutationEpoch: epoch,
        localCachedItemCount: _snapshot.items.length,
        localCachedWishCount: _snapshot.wishes.length,
        localCachedArchivedWishCount: _snapshot.archivedWishes.length,
      );
    }

    // Initial bind (currently unbound): compare real local items, wishes, and
    // archived wishes (excluding seed_* records) against remote by stable ID.
    final remoteItemsById = <String, AssetItem>{
      for (final it in remote.items) it.id: it,
    };
    final remoteWishesById = <String, WishItem>{
      for (final w in remote.wishes) w.id: w,
      for (final w in remote.archivedWishes) w.id: w,
    };

    final itemsToUpload = <AssetItem>[];
    final wishesToUpload = <WishItem>[];
    final archivedWishesToUpload = <WishItem>[];
    final conflicts = <BindRecordConflict>[];
    var identicalCount = 0;

    final seenLocalItemIds = <String>{};
    for (final local in _snapshot.items) {
      if (local.id.startsWith('seed_')) continue;
      if (!seenLocalItemIds.add(local.id)) continue;
      final remoteMatch = remoteItemsById[local.id];
      if (remoteMatch == null) {
        itemsToUpload.add(local);
      } else if (areAssetItemsEqual(local, remoteMatch)) {
        identicalCount++;
      } else {
        conflicts.add(
          BindRecordConflict(
            kind: BindRecordKind.item,
            id: local.id,
            localName: local.name,
            remoteName: remoteMatch.name,
          ),
        );
      }
    }

    final seenLocalWishes = <String, WishItem>{};
    for (final local in _snapshot.wishes) {
      if (local.id.startsWith('seed_')) continue;
      if (seenLocalWishes.containsKey(local.id)) continue;
      seenLocalWishes[local.id] = local;
      final remoteMatch = remoteWishesById[local.id];
      if (remoteMatch == null) {
        wishesToUpload.add(local);
      } else if (areWishItemsEqual(local, remoteMatch)) {
        identicalCount++;
      } else {
        conflicts.add(
          BindRecordConflict(
            kind: BindRecordKind.wish,
            id: local.id,
            localName: local.name,
            remoteName: remoteMatch.name,
          ),
        );
      }
    }

    for (final local in _snapshot.archivedWishes) {
      if (local.id.startsWith('seed_')) continue;
      final existingLocal = seenLocalWishes[local.id];
      if (existingLocal != null) {
        if (!areWishItemsEqual(existingLocal, local)) {
          conflicts.add(
            BindRecordConflict(
              kind: BindRecordKind.archivedWish,
              id: local.id,
              localName: local.name,
              remoteName: existingLocal.name,
            ),
          );
        }
        continue;
      }
      seenLocalWishes[local.id] = local;
      final remoteMatch = remoteWishesById[local.id];
      if (remoteMatch == null) {
        archivedWishesToUpload.add(local);
      } else if (areWishItemsEqual(local, remoteMatch)) {
        identicalCount++;
      } else {
        conflicts.add(
          BindRecordConflict(
            kind: BindRecordKind.archivedWish,
            id: local.id,
            localName: local.name,
            remoteName: remoteMatch.name,
          ),
        );
      }
    }

    final hasUploadOrConflict =
        itemsToUpload.isNotEmpty ||
        wishesToUpload.isNotEmpty ||
        archivedWishesToUpload.isNotEmpty ||
        conflicts.isNotEmpty;
    final mediaCount =
        _countLocalMediaOnItems(itemsToUpload) +
        _countLocalMediaOnWishes(wishesToUpload) +
        _countLocalMediaOnWishes(archivedWishesToUpload);

    return ServerBindPlan(
      mode: hasUploadOrConflict
          ? ServerBindMode.initialMerge
          : ServerBindMode.initialAdoptRemote,
      previousConfig: previousConfig,
      targetConfig: targetConfig,
      remoteSnapshot: remote,
      localItemsToUpload: List.unmodifiable(itemsToUpload),
      localWishesToUpload: List.unmodifiable(wishesToUpload),
      localArchivedWishesToUpload: List.unmodifiable(archivedWishesToUpload),
      identicalLocalCount: identicalCount,
      localMediaToUploadCount: mediaCount,
      conflicts: List.unmodifiable(conflicts),
      localMutationEpoch: epoch,
      localCachedItemCount: seenLocalItemIds.length,
      localCachedWishCount: _snapshot.wishes
          .where((w) => !w.id.startsWith('seed_'))
          .length,
      localCachedArchivedWishCount: _snapshot.archivedWishes
          .where((w) => !w.id.startsWith('seed_'))
          .length,
    );
  }

  /// Phase 2 of binding/switching/renewing a server after user confirmation.
  ///
  /// Retains local snapshot and previous config intact if any step fails.
  Future<ServerBindCommitResult> commitServerBind(
    ServerBindPlan plan, {
    bool confirmSameServerHttpsUpgrade = false,
  }) async {
    if (_credentialsUnavailable) {
      throw SecureStorageException(storage.lastServerConfigError!);
    }
    if (_bindInProgress) {
      throw const DuwuSyncException(
        ServerBindErrorCode.bindInProgress,
        '正在执行服务器绑定，请稍候',
      );
    }
    if (_activeDirectMutations.isNotEmpty ||
        _inFlightSync != null ||
        _importInProgress ||
        _clearInProgress) {
      throw const DuwuSyncException(
        ServerBindErrorCode.stalePlan,
        '正在保存或同步数据，请稍后重新确认',
      );
    }
    final targetValidation = requireValidServerConfig(plan.targetConfig);
    if (plan.hasConflicts) {
      throw DuwuSyncException(
        ServerBindErrorCode.conflict,
        plan.buildConflictSummary(),
      );
    }
    if (plan.mode == ServerBindMode.sameServerHttpsUpgrade &&
        !confirmSameServerHttpsUpgrade) {
      throw const DuwuSyncException(
        ServerBindErrorCode.confirmationRequired,
        '升级旧公网 HTTP 到同一台服务器的 HTTPS 前，请先明确确认原新地址、待同步内容及数据目录一致后再继续',
      );
    }
    if (!_serverConfigEquals(_serverConfig, plan.previousConfig) ||
        _mutationEpoch != plan.localMutationEpoch) {
      throw const DuwuSyncException(
        ServerBindErrorCode.stalePlan,
        '本地数据或服务器配置已发生变化，请重新点击「保存并同步」以确认最新状态',
      );
    }

    _bindInProgress = true;
    _concurrentOpsDuringBind = [];
    var needsFollowUpSync = false;

    try {
      switch (plan.mode) {
        case ServerBindMode.initialAdoptRemote:
          await _commitBinding(
            plan.targetConfig,
            sanitizeUntrustedSnapshot(plan.remoteSnapshot),
            [],
          );
          break;

        case ServerBindMode.initialMerge:
          // Upload local file: photos & receipts ONLY for local-only records,
          // keeping _snapshot and _serverConfig untouched until import succeeds.
          final uploadedPaths = <String, String>{};
          final preparedItems = <AssetItem>[];
          for (final it in plan.localItemsToUpload) {
            preparedItems.add(
              await _prepareItemForUpload(
                plan.targetConfig,
                it,
                uploadedPaths: uploadedPaths,
              ),
            );
          }
          final preparedWishes = <WishItem>[];
          for (final w in plan.localWishesToUpload) {
            preparedWishes.add(
              await _prepareWishForUpload(
                plan.targetConfig,
                w,
                uploadedPaths: uploadedPaths,
              ),
            );
          }
          final preparedArchived = <WishItem>[];
          for (final w in plan.localArchivedWishesToUpload) {
            preparedArchived.add(
              await _prepareWishForUpload(
                plan.targetConfig,
                w,
                uploadedPaths: uploadedPaths,
              ),
            );
          }

          // Recheck the target after the confirmation dialog and any uploads.
          // New servers additionally enforce insert-only inside the transaction.
          final fresh = await apiClient.fetchSnapshot(plan.targetConfig);
          final incomingIds = preparedItems.map((it) => it.id).toSet();
          final incomingWishIds = [
            ...preparedWishes,
            ...preparedArchived,
          ].map((w) => w.id).toSet();
          if (fresh.items.any((it) => incomingIds.contains(it.id)) ||
              [
                ...fresh.wishes,
                ...fresh.archivedWishes,
              ].any((w) => incomingWishIds.contains(w.id))) {
            throw const DuwuSyncException(
              ServerBindErrorCode.conflict,
              '服务器上出现了相同编号的记录，请重新确认合并内容。',
            );
          }
          final abandonedNew = preparedArchived
              .where((w) => w.status == WishStatus.abandoned)
              .toList();
          final localAbandonedSaved = abandonedNew.fold<double>(
            0.0,
            (s, w) => s + w.price,
          );
          final merged = sanitizeUntrustedSnapshot(
            await apiClient.importSnapshot(
              plan.targetConfig,
              DuwuSnapshot(
                items: preparedItems,
                wishes: preparedWishes,
                archivedWishes: preparedArchived,
                savedAmount: localAbandonedSaved,
                resistedCount: abandonedNew.length,
              ),
              insertOnly: true,
            ),
          );

          // Drain concurrent local writes (including pending media persistence)
          // before capturing concurrent ops and committing the binding.
          await _drainActiveDirectMutations();

          // Re-apply any concurrent local writes made while import was in flight.
          final concurrentOps = List<PendingSyncOp>.from(
            _concurrentOpsDuringBind,
          );
          var committedSnapshot = merged;
          for (final op in concurrentOps) {
            committedSnapshot = _applyOpToSnapshot(committedSnapshot, op);
          }

          await _commitBinding(
            plan.targetConfig,
            committedSnapshot,
            concurrentOps,
          );
          needsFollowUpSync = _pendingOps.isNotEmpty || hasUnuploadedLocalMedia;
          break;

        case ServerBindMode.serverSwitch:
          if (_pendingOps.isNotEmpty || hasUnuploadedLocalMedia) {
            throw const DuwuSyncException(
              ServerBindErrorCode.unsyncedChangesBeforeSwitch,
              '检测到新的未同步本地变更或未上传图片，已取消切换以保护数据',
            );
          }
          // Replace local cache only; never replay or import old server data.
          await _commitBinding(
            plan.targetConfig,
            sanitizeUntrustedSnapshot(plan.remoteSnapshot),
            [],
          );
          break;

        case ServerBindMode.sameServerHttpsUpgrade:
          if (!plan.previousConfig.isConfigured ||
              targetValidation.status != ServerUrlStatus.validHttps ||
              !isLegacyPublicHttpToHttpsUpgrade(
                plan.previousConfig.baseUrl,
                targetValidation.normalizedBaseUrl,
              )) {
            throw const DuwuSyncException(
              ServerBindErrorCode.invalidUrl,
              '仅支持将已禁用的旧公网默认端口 HTTP 升级为同一主机的默认端口 HTTPS',
            );
          }
          final upgradedConfig = ServerConfig(
            baseUrl: targetValidation.normalizedBaseUrl,
            apiToken: plan.targetConfig.apiToken.trim(),
            allowInsecureLanHttp: false,
          );
          // Read-only re-check immediately before committing; never upload or
          // replay anything onto target HTTPS prior to durable binding commit.
          final freshRemote = sanitizeUntrustedSnapshot(
            await apiClient.fetchSnapshot(upgradedConfig),
          );
          if (!_serverConfigEquals(_serverConfig, plan.previousConfig) ||
              _mutationEpoch != plan.localMutationEpoch ||
              _activeDirectMutations.isNotEmpty) {
            throw const DuwuSyncException(
              ServerBindErrorCode.stalePlan,
              '升级确认期间本机数据或配置已变化，请重新点击「保存并同步」以确认最新状态',
            );
          }
          _ensureSameServerHttpsUpgradeEvidence(
            _snapshot,
            _pendingOps,
            freshRemote,
            hasUnuploadedMedia: hasUnuploadedLocalMedia,
          );
          final hasLocalWork =
              _pendingOps.isNotEmpty || hasUnuploadedLocalMedia;
          if (!hasLocalWork) {
            await _commitBinding(upgradedConfig, freshRemote, const []);
          } else {
            await _commitBinding(
              upgradedConfig,
              _snapshot,
              List<PendingSyncOp>.from(_pendingOps),
            );
            needsFollowUpSync = true;
          }
          break;

        case ServerBindMode.sameServerRenewal:
          final hasWorkToFlush =
              _pendingOps.isNotEmpty ||
              hasUnuploadedLocalMedia ||
              _activeDirectMutations.isNotEmpty;
          if (!hasWorkToFlush) {
            await _commitBinding(
              plan.targetConfig,
              sanitizeUntrustedSnapshot(plan.remoteSnapshot),
              [],
            );
          } else {
            final syncFuture =
                _runSyncPasses(
                  plan.targetConfig,
                  expectedStoredConfig: plan.previousConfig,
                ).whenComplete(() {
                  _inFlightSync = null;
                });
            _inFlightSync = syncFuture;
            await syncFuture;
            await _drainActiveDirectMutations();
            await _commitBinding(plan.targetConfig, _snapshot, _pendingOps);
            needsFollowUpSync =
                _pendingOps.isNotEmpty || hasUnuploadedLocalMedia;
          }
          break;
      }
    } finally {
      _bindInProgress = false;
      _concurrentOpsDuringBind = [];
    }

    Object? followUpSyncError;
    if (needsFollowUpSync) {
      try {
        await syncWithServer();
      } catch (e) {
        // Binding is already committed; keep queued ops intact for retry and
        // report the follow-up sync failure to callers.
        followUpSyncError = e;
      }
      if (followUpSyncError == null &&
          (_pendingOps.isNotEmpty || hasUnuploadedLocalMedia)) {
        followUpSyncError = const DuwuSyncException(
          ServerBindErrorCode.syncFailed,
          '仍有未同步的本机数据，请稍后重试同步',
        );
      }
    }
    return ServerBindCommitResult(followUpSyncError: followUpSyncError);
  }

  Future<String> _uploadLocalFileUrl(
    ServerConfig cfg,
    String url, {
    required Map<String, String> uploadedPaths,
  }) async {
    final path = localFilePathFromMediaUrl(url);
    if (path == null) return sanitizeUntrustedMediaUrl(url);
    final cached = uploadedPaths[url];
    if (cached != null && cached.isNotEmpty) return cached;

    if (await FileSystemEntity.type(path) != FileSystemEntityType.file) {
      // Unrecoverable local path: strip instead of leaking device paths to server.
      return '';
    }

    final rawUploaded = await apiClient.uploadImage(cfg, File(path));
    final uploaded = sanitizeUntrustedMediaUrl(rawUploaded, allowAsset: false);
    if (uploaded.isEmpty) {
      throw const DuwuSyncException(
        ServerBindErrorCode.mediaUploadFailed,
        '本地图片上传失败，服务器未返回有效地址',
      );
    }
    uploadedPaths[url] = uploaded;
    return uploaded;
  }

  Future<AssetItem> _prepareItemForUpload(
    ServerConfig cfg,
    AssetItem item, {
    required Map<String, String> uploadedPaths,
  }) async {
    var changed = false;
    final cover = await _uploadLocalFileUrl(
      cfg,
      item.imageUrl,
      uploadedPaths: uploadedPaths,
    );
    if (cover != item.imageUrl) changed = true;

    final newReceipts = <String>[];
    for (final r in item.receiptUrls) {
      final resolved = await _uploadLocalFileUrl(
        cfg,
        r,
        uploadedPaths: uploadedPaths,
      );
      if (resolved != r) changed = true;
      if (resolved.isNotEmpty) {
        newReceipts.add(resolved);
      } else if (r.isNotEmpty) {
        changed = true;
      }
    }
    if (!changed) return item;
    return item.copyWith(imageUrl: cover, receiptUrls: newReceipts);
  }

  Future<WishItem> _prepareWishForUpload(
    ServerConfig cfg,
    WishItem wish, {
    required Map<String, String> uploadedPaths,
  }) async {
    final cover = await _uploadLocalFileUrl(
      cfg,
      wish.imageUrl,
      uploadedPaths: uploadedPaths,
    );
    if (cover == wish.imageUrl) return wish;
    return wish.copyWith(imageUrl: cover);
  }

  Future<void> _runWithLocalMediaGuard(
    bool hasLocal,
    Future<void> Function() action,
  ) async {
    if (!hasLocal) {
      await action();
      return;
    }
    final completer = Completer<void>();
    _activeDirectMutations.add(completer.future);
    try {
      await action();
    } finally {
      _activeDirectMutations.remove(completer.future);
      completer.complete();
    }
  }

  Future<AssetItem> _uploadItemLocalMedia(
    ServerConfig cfg,
    AssetItem item, {
    Map<String, String>? uploadedPaths,
    ServerConfig? expectedStoredConfig,
  }) async {
    final prepared = await _prepareItemForUpload(
      cfg,
      item,
      uploadedPaths: uploadedPaths ?? <String, String>{},
    );
    if (prepared.imageUrl == item.imageUrl &&
        areStringListsEqual(prepared.receiptUrls, item.receiptUrls)) {
      return item;
    }
    final guardCfg = expectedStoredConfig ?? cfg;
    await _runSerializedLocalWrite(() async {
      if (!_serverConfigEquals(_serverConfig, guardCfg)) return;
      if (!_snapshot.items.any((e) => areAssetItemsEqual(e, item))) return;
      final nextSnapshot = _withReplacedItem(_snapshot, prepared);
      await storage.saveSnapshot(nextSnapshot);
      _snapshot = nextSnapshot;
    });
    return prepared;
  }

  Future<WishItem> _uploadWishLocalMedia(
    ServerConfig cfg,
    WishItem wish, {
    Map<String, String>? uploadedPaths,
    ServerConfig? expectedStoredConfig,
  }) async {
    final prepared = await _prepareWishForUpload(
      cfg,
      wish,
      uploadedPaths: uploadedPaths ?? <String, String>{},
    );
    if (prepared.imageUrl == wish.imageUrl) return wish;
    final guardCfg = expectedStoredConfig ?? cfg;
    await _runSerializedLocalWrite(() async {
      if (!_serverConfigEquals(_serverConfig, guardCfg)) return;
      var changed = false;
      final wishes = _snapshot.wishes.map((w) {
        if (!areWishItemsEqual(w, wish)) return w;
        changed = true;
        return prepared;
      }).toList();
      final archived = _snapshot.archivedWishes.map((w) {
        if (!areWishItemsEqual(w, wish)) return w;
        changed = true;
        return prepared;
      }).toList();
      if (!changed) return;
      final nextSnapshot = _copySnapshotFrom(
        _snapshot,
        wishes: wishes,
        archivedWishes: archived,
      );
      await storage.saveSnapshot(nextSnapshot);
      _snapshot = nextSnapshot;
    });
    return prepared;
  }

  DuwuSnapshot _withReplacedItem(DuwuSnapshot base, AssetItem item) {
    final items = List<AssetItem>.from(base.items);
    final idx = items.indexWhere((e) => e.id == item.id);
    if (idx >= 0) {
      items[idx] = item;
    } else {
      items.insert(0, item);
    }
    return _copySnapshotFrom(base, items: items);
  }

  DuwuSnapshot _copySnapshotFrom(
    DuwuSnapshot base, {
    List<AssetItem>? items,
    List<WishItem>? wishes,
    List<WishItem>? archivedWishes,
    double? savedAmount,
    int? resistedCount,
  }) {
    return DuwuSnapshot(
      items: items ?? base.items,
      wishes: wishes ?? base.wishes,
      archivedWishes: archivedWishes ?? base.archivedWishes,
      savedAmount: savedAmount ?? base.savedAmount,
      resistedCount: resistedCount ?? base.resistedCount,
    );
  }

  DuwuSnapshot _applyOpToSnapshot(DuwuSnapshot base, PendingSyncOp op) {
    switch (op.type) {
      case 'upsertItem':
        final item = AssetItem.fromJson(op.payload);
        final items = List<AssetItem>.from(base.items);
        final idx = items.indexWhere((e) => e.id == item.id);
        if (idx >= 0) {
          items[idx] = item;
        } else {
          items.insert(0, item);
        }
        return DuwuSnapshot(
          items: items,
          wishes: base.wishes,
          archivedWishes: base.archivedWishes,
          savedAmount: base.savedAmount,
          resistedCount: base.resistedCount,
        );
      case 'addExtra':
        final itemId = op.payload['itemId'] as String? ?? '';
        final extra = ItemExtra.fromJson(
          Map<String, dynamic>.from(op.payload['extra'] as Map? ?? const {}),
        );
        return DuwuSnapshot(
          items: base.items.map((it) {
            if (it.id != itemId) return it;
            if (it.extras.any((e) => e.id == extra.id)) return it;
            return it.copyWith(extras: [...it.extras, extra]);
          }).toList(),
          wishes: base.wishes,
          archivedWishes: base.archivedWishes,
          savedAmount: base.savedAmount,
          resistedCount: base.resistedCount,
        );
      case 'updateExtra':
        final itemId = op.payload['itemId'] as String? ?? '';
        final extra = ItemExtra.fromJson(
          Map<String, dynamic>.from(op.payload['extra'] as Map? ?? const {}),
        );
        return DuwuSnapshot(
          items: base.items.map((it) {
            if (it.id != itemId) return it;
            return it.copyWith(
              extras: it.extras
                  .map((e) => e.id == extra.id ? extra : e)
                  .toList(),
            );
          }).toList(),
          wishes: base.wishes,
          archivedWishes: base.archivedWishes,
          savedAmount: base.savedAmount,
          resistedCount: base.resistedCount,
        );
      case 'deleteExtra':
        final itemId = op.payload['itemId'] as String? ?? '';
        final extraId = op.payload['extraId'] as String? ?? '';
        return DuwuSnapshot(
          items: base.items.map((it) {
            if (it.id != itemId) return it;
            return it.copyWith(
              extras: it.extras.where((e) => e.id != extraId).toList(),
            );
          }).toList(),
          wishes: base.wishes,
          archivedWishes: base.archivedWishes,
          savedAmount: base.savedAmount,
          resistedCount: base.resistedCount,
        );
      case 'retireItem':
        final itemId = op.payload['itemId'] as String? ?? '';
        final recovered = (op.payload['recovered'] as num?)?.toDouble() ?? 0;
        final reason = op.payload['reason'] as String? ?? '';
        final retiredDate = op.payload['retiredDate'] as String? ?? '';
        return DuwuSnapshot(
          items: base.items.map((it) {
            if (it.id != itemId) return it;
            return it.copyWith(
              status: ItemStatus.retired,
              recovered: recovered,
              retiredReason: reason,
              retiredDate: retiredDate,
            );
          }).toList(),
          wishes: base.wishes,
          archivedWishes: base.archivedWishes,
          savedAmount: base.savedAmount,
          resistedCount: base.resistedCount,
        );
      case 'deleteItem':
        final itemId = op.payload['itemId'] as String? ?? '';
        return DuwuSnapshot(
          items: base.items.where((it) => it.id != itemId).toList(),
          wishes: base.wishes,
          archivedWishes: base.archivedWishes,
          savedAmount: base.savedAmount,
          resistedCount: base.resistedCount,
        );
      case 'renameSpace':
        final oldRoom = op.payload['oldRoom'] as String? ?? '';
        final newRoom = op.payload['newRoom'] as String? ?? '';
        final oldContainer = op.payload['oldContainer'] as String? ?? '';
        final newContainer = op.payload['newContainer'] as String? ?? '';
        return DuwuSnapshot(
          items: base.items.map((it) {
            if (it.room != oldRoom) return it;
            if (oldContainer.isNotEmpty) {
              if (it.container != oldContainer) return it;
              return it.copyWith(room: newRoom, container: newContainer);
            }
            return it.copyWith(room: newRoom);
          }).toList(),
          wishes: base.wishes,
          archivedWishes: base.archivedWishes,
          savedAmount: base.savedAmount,
          resistedCount: base.resistedCount,
        );
      case 'moveItems':
        final idSet = (op.payload['itemIds'] as List<dynamic>? ?? const [])
            .whereType<String>()
            .toSet();
        final room = op.payload['room'] as String? ?? '';
        final container = op.payload['container'] as String? ?? '';
        return DuwuSnapshot(
          items: base.items.map((it) {
            if (!idSet.contains(it.id)) return it;
            return it.copyWith(room: room, container: container);
          }).toList(),
          wishes: base.wishes,
          archivedWishes: base.archivedWishes,
          savedAmount: base.savedAmount,
          resistedCount: base.resistedCount,
        );
      case 'upsertWish':
        final wish = WishItem.fromJson(op.payload);
        final wishes = List<WishItem>.from(base.wishes);
        final idx = wishes.indexWhere((w) => w.id == wish.id);
        if (idx >= 0) {
          wishes[idx] = wish;
        } else {
          wishes.insert(0, wish);
        }
        return DuwuSnapshot(
          items: base.items,
          wishes: wishes,
          archivedWishes: base.archivedWishes,
          savedAmount: base.savedAmount,
          resistedCount: base.resistedCount,
        );
      case 'updateWishStatus':
        final wishId = op.payload['wishId'] as String? ?? '';
        final status = WishStatus.fromString(op.payload['status'] as String?);
        final target = base.wishes.where((w) => w.id == wishId).firstOrNull;
        if (target == null) return base;
        final nextWishes = base.wishes.where((w) => w.id != wishId).toList();
        final nextArchived = [
          target.copyWith(status: status),
          ...base.archivedWishes.where((w) => w.id != wishId),
        ];
        final addSaved = status == WishStatus.abandoned ? target.price : 0.0;
        final addResisted = status == WishStatus.abandoned ? 1 : 0;
        return DuwuSnapshot(
          items: base.items,
          wishes: nextWishes,
          archivedWishes: nextArchived,
          savedAmount: base.savedAmount + addSaved,
          resistedCount: base.resistedCount + addResisted,
        );
      case 'deleteWish':
        final wishId = op.payload['wishId'] as String? ?? '';
        return DuwuSnapshot(
          items: base.items,
          wishes: base.wishes.where((w) => w.id != wishId).toList(),
          archivedWishes: base.archivedWishes
              .where((w) => w.id != wishId)
              .toList(),
          savedAmount: base.savedAmount,
          resistedCount: base.resistedCount,
        );
      default:
        return base;
    }
  }

  /// Flushes pending offline mutations & local image uploads in FIFO order, then
  /// pulls the authoritative remote snapshot (honoring remote deletions,
  /// including an empty server). Coalesces overlapping calls without redundant
  /// starts and never overwrites concurrent local writes with stale pulls.
  Future<void> syncWithServer() {
    if (!_serverConfig.isConfigured) return Future.value();
    requireValidServerConfig(_serverConfig);
    final existing = _inFlightSync;
    if (existing != null) return existing;
    if (_bindInProgress || _importInProgress || _clearInProgress) {
      return Future.value();
    }

    final cfg = _serverConfig;
    final future = _runSyncPasses(cfg, expectedStoredConfig: cfg).whenComplete(
      () {
        _inFlightSync = null;
      },
    );
    _inFlightSync = future;
    return future;
  }

  Future<bool> _popReplayedPendingOp(
    String opId, {
    required ServerConfig expectedCfg,
    required bool ignoreStorageError,
  }) {
    return _runSerializedLocalWrite(() async {
      if (!_serverConfigEquals(_serverConfig, expectedCfg)) return false;
      if (!_pendingOps.any((queued) => queued.id == opId)) return true;
      final nextPendingOps = _pendingOps
          .where((queued) => queued.id != opId)
          .toList();
      try {
        await storage.savePendingOps(nextPendingOps);
      } catch (_) {
        if (ignoreStorageError) return false;
        rethrow;
      }
      _pendingOps = nextPendingOps;
      return true;
    });
  }

  Future<void> _runSyncPasses(
    ServerConfig networkCfg, {
    required ServerConfig expectedStoredConfig,
  }) async {
    requireValidServerConfig(networkCfg);
    final uploadedPaths = <String, String>{};
    const maxPasses = 5;

    for (var pass = 0; pass < maxPasses; pass++) {
      if (!_serverConfigEquals(_serverConfig, expectedStoredConfig)) return;

      // Wait for any already-started direct online mutations to settle so they
      // either succeed on the server or enqueue into _pendingOps.
      await _drainActiveDirectMutations();
      if (!_serverConfigEquals(_serverConfig, expectedStoredConfig)) return;

      // 1. Replay pending offline operations in strict FIFO order.
      while (_pendingOps.isNotEmpty) {
        if (!_serverConfigEquals(_serverConfig, expectedStoredConfig)) return;
        final op = _pendingOps.first;
        await _replayOp(
          networkCfg,
          op,
          uploadedPaths: uploadedPaths,
          expectedStoredConfig: expectedStoredConfig,
        );
        if (!_serverConfigEquals(_serverConfig, expectedStoredConfig)) return;
        final popped = await _popReplayedPendingOp(
          op.id,
          expectedCfg: expectedStoredConfig,
          ignoreStorageError: false,
        );
        if (!popped) return;
      }

      // 2. Backfill any remaining unuploaded local file: photos/receipts on
      //    items, wishes, and archived wishes.
      for (final it in List<AssetItem>.from(_snapshot.items)) {
        if (!_serverConfigEquals(_serverConfig, expectedStoredConfig)) return;
        if (it.id.startsWith('seed_')) continue;
        final hasLocal =
            isLocalFileMediaUrl(it.imageUrl) ||
            it.receiptUrls.any(isLocalFileMediaUrl);
        if (!hasLocal) continue;
        final uploaded = await _uploadItemLocalMedia(
          networkCfg,
          it,
          uploadedPaths: uploadedPaths,
          expectedStoredConfig: expectedStoredConfig,
        );
        if (!_serverConfigEquals(_serverConfig, expectedStoredConfig)) return;
        if (uploaded.imageUrl != it.imageUrl ||
            !areStringListsEqual(uploaded.receiptUrls, it.receiptUrls)) {
          await apiClient.upsertItem(networkCfg, uploaded);
        }
      }
      for (final w in List<WishItem>.from(_snapshot.wishes)) {
        if (!_serverConfigEquals(_serverConfig, expectedStoredConfig)) return;
        if (w.id.startsWith('seed_')) continue;
        if (!isLocalFileMediaUrl(w.imageUrl)) continue;
        final uploaded = await _uploadWishLocalMedia(
          networkCfg,
          w,
          uploadedPaths: uploadedPaths,
          expectedStoredConfig: expectedStoredConfig,
        );
        if (!_serverConfigEquals(_serverConfig, expectedStoredConfig)) return;
        if (uploaded.imageUrl != w.imageUrl) {
          await apiClient.upsertWish(networkCfg, uploaded);
        }
      }
      for (final w in List<WishItem>.from(_snapshot.archivedWishes)) {
        if (!_serverConfigEquals(_serverConfig, expectedStoredConfig)) return;
        if (w.id.startsWith('seed_')) continue;
        if (!isLocalFileMediaUrl(w.imageUrl)) continue;
        final uploaded = await _uploadWishLocalMedia(
          networkCfg,
          w,
          uploadedPaths: uploadedPaths,
          expectedStoredConfig: expectedStoredConfig,
        );
        if (!_serverConfigEquals(_serverConfig, expectedStoredConfig)) return;
        if (uploaded.imageUrl != w.imageUrl) {
          await apiClient.upsertWish(networkCfg, uploaded);
        }
      }

      if (_pendingOps.isNotEmpty || _activeDirectMutations.isNotEmpty) {
        continue;
      }

      // 3. Pull authoritative snapshot from server. Never auto-import local
      //    records when remote is empty: ordinary pulls must honor deletions.
      final epochBeforeFetch = _mutationEpoch;
      final remote = sanitizeUntrustedSnapshot(
        await apiClient.fetchSnapshot(networkCfg),
      );
      if (!_serverConfigEquals(_serverConfig, expectedStoredConfig)) return;

      // Avoid dropping concurrent writes that started while fetchSnapshot was
      // in flight; flush them in the next pass before committing remote state.
      final committed = await _runSerializedLocalWrite(() async {
        if (!_serverConfigEquals(_serverConfig, expectedStoredConfig)) {
          return true;
        }
        if (_mutationEpoch != epochBeforeFetch ||
            _pendingOps.isNotEmpty ||
            _activeDirectMutations.isNotEmpty) {
          return false;
        }
        await storage.saveSnapshot(remote);
        _snapshot = remote;
        return true;
      });
      if (committed) return;
    }
  }

  bool _isNotFoundError(HttpException e) {
    if (e is ApiHttpException) return e.statusCode == 404;
    return e.message.contains('404');
  }

  Future<void> _replayOp(
    ServerConfig cfg,
    PendingSyncOp op, {
    required Map<String, String> uploadedPaths,
    required ServerConfig expectedStoredConfig,
  }) async {
    switch (op.type) {
      case 'upsertItem':
        var item = AssetItem.fromJson(op.payload);
        item = await _uploadItemLocalMedia(
          cfg,
          item,
          uploadedPaths: uploadedPaths,
          expectedStoredConfig: expectedStoredConfig,
        );
        await apiClient.upsertItem(cfg, item);
        return;
      case 'addExtra':
        final itemId = op.payload['itemId'] as String? ?? '';
        final extra = ItemExtra.fromJson(
          Map<String, dynamic>.from(op.payload['extra'] as Map? ?? const {}),
        );
        try {
          await apiClient.addExtra(cfg, itemId, extra);
        } on HttpException catch (e) {
          if (!_isNotFoundError(e)) rethrow;
        }
        return;
      case 'updateExtra':
        final itemId = op.payload['itemId'] as String? ?? '';
        final extra = ItemExtra.fromJson(
          Map<String, dynamic>.from(op.payload['extra'] as Map? ?? const {}),
        );
        try {
          await apiClient.updateExtra(cfg, itemId, extra);
        } on HttpException catch (e) {
          if (!_isNotFoundError(e)) rethrow;
        }
        return;
      case 'deleteExtra':
        final itemId = op.payload['itemId'] as String? ?? '';
        final extraId = op.payload['extraId'] as String? ?? '';
        try {
          await apiClient.deleteExtra(cfg, itemId, extraId);
        } on HttpException catch (e) {
          if (!_isNotFoundError(e)) rethrow;
        }
        return;
      case 'retireItem':
        try {
          await apiClient.retireItem(
            cfg,
            op.payload['itemId'] as String? ?? '',
            recovered: (op.payload['recovered'] as num?)?.toDouble() ?? 0,
            reason: op.payload['reason'] as String? ?? '',
            retiredDate: op.payload['retiredDate'] as String? ?? '',
          );
        } on HttpException catch (e) {
          if (!_isNotFoundError(e)) rethrow;
        }
        return;
      case 'deleteItem':
        await apiClient.deleteItem(cfg, op.payload['itemId'] as String? ?? '');
        return;
      case 'upsertWish':
        var wish = WishItem.fromJson(op.payload);
        wish = await _uploadWishLocalMedia(
          cfg,
          wish,
          uploadedPaths: uploadedPaths,
          expectedStoredConfig: expectedStoredConfig,
        );
        await apiClient.upsertWish(cfg, wish);
        return;
      case 'updateWishStatus':
        try {
          await apiClient.updateWishStatus(
            cfg,
            op.payload['wishId'] as String? ?? '',
            WishStatus.fromString(op.payload['status'] as String?),
          );
        } on HttpException catch (e) {
          if (!_isNotFoundError(e)) rethrow;
        }
        return;
      case 'deleteWish':
        await apiClient.deleteWish(cfg, op.payload['wishId'] as String? ?? '');
        return;
      case 'renameSpace':
        await apiClient.renameSpace(
          cfg,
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
          cfg,
          itemIds: ids,
          room: op.payload['room'] as String? ?? '',
          container: op.payload['container'] as String? ?? '',
        );
        return;
    }
  }

  /// Atomically persists the next snapshot and pending sync queue before
  /// publishing them in memory or entering replayable online state. The first
  /// writer owns online queue draining until it empties or encounters an error;
  /// overlapping edits commit locally without waiting on network I/O.
  Future<void> _commitLocalMutation(
    ({DuwuSnapshot snapshot, List<PendingSyncOp> ops})? Function(
      DuwuSnapshot current,
    )
    build,
  ) async {
    _ensureCanMutate();
    final completer = Completer<void>();
    _activeDirectMutations.add(completer.future);
    var shouldSend = false;
    ServerConfig? drainCfg;
    try {
      await _runSerializedLocalWrite(() async {
        _ensureCanMutate();
        final change = build(_snapshot);
        if (change == null) return;
        final nextSnapshot = change.snapshot;
        final ops = change.ops;

        if (!_serverConfig.isConfigured && !_credentialsUnavailable) {
          await storage.saveLocalData(nextSnapshot, _pendingOps);
          _snapshot = nextSnapshot;
          if (_bindInProgress) {
            _concurrentOpsDuringBind.addAll(ops);
          }
          _mutationEpoch++;
          return;
        }

        final wasQueueEmpty = _pendingOps.isEmpty;
        final nextPendingOps = [..._pendingOps, ...ops];
        await storage.saveLocalData(nextSnapshot, nextPendingOps);
        _snapshot = nextSnapshot;
        _pendingOps = nextPendingOps;
        _mutationEpoch++;

        if (_serverConfig.isConfigured &&
            !_drainingMutations &&
            wasQueueEmpty &&
            _inFlightSync == null &&
            !_bindInProgress &&
            !_importInProgress) {
          _drainingMutations = true;
          shouldSend = true;
          drainCfg = _serverConfig;
        }
      });

      if (!shouldSend || drainCfg == null) return;
      await _drainPendingMutationsOnline(drainCfg!);
    } finally {
      if (shouldSend) _drainingMutations = false;
      _activeDirectMutations.remove(completer.future);
      completer.complete();
    }
  }

  Future<void> _drainPendingMutationsOnline(ServerConfig cfg) async {
    final uploadedPaths = <String, String>{};
    while (_pendingOps.isNotEmpty && _serverConfigEquals(_serverConfig, cfg)) {
      final op = _pendingOps.first;
      try {
        await _replayOp(
          cfg,
          op,
          uploadedPaths: uploadedPaths,
          expectedStoredConfig: cfg,
        );
      } catch (_) {
        // Local mutation is already durable; a later sync retries from here.
        return;
      }
      if (!_serverConfigEquals(_serverConfig, cfg)) return;
      final popped = await _popReplayedPendingOp(
        op.id,
        expectedCfg: cfg,
        ignoreStorageError: true,
      );
      if (!popped) return;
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

  Future<AiRecognizeResult> recognizePhoto(File file) async {
    if (!_serverConfig.isConfigured) {
      throw const HttpException('请先绑定个人服务器以使用 AI 识物');
    }
    final res = await apiClient.recognizePhoto(_serverConfig, file);
    return AiRecognizeResult(
      name: res.name,
      brand: res.brand,
      category: res.category,
      estimatedPrice: res.estimatedPrice,
      purchaseDate: res.purchaseDate,
      channel: res.channel,
      room: res.room,
      container: res.container,
      note: res.note,
      stickerUrl: sanitizeUntrustedMediaUrl(res.stickerUrl, allowAsset: false),
      originalUrl: sanitizeUntrustedMediaUrl(
        res.originalUrl,
        allowAsset: false,
      ),
      imageModelUsed: res.imageModelUsed,
      warning: res.warning,
    );
  }

  Future<ParseOrdersResponse> parseOrderScreenshot(File file) {
    if (!_serverConfig.isConfigured) {
      throw const HttpException('请先绑定个人服务器以使用订单截图导入');
    }
    return apiClient.parseOrderScreenshot(_serverConfig, file);
  }

  static final _reFirstHttpUrl = RegExp(r'https?://[^\s\u4e00-\u9fff「」【】<>"]+');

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
        final snap = await NativeBridgeService.instance.fetchWebPageSnapshot(
          rawUrl,
        );
        if (snap != null && snap.hasAnySignal) {
          pageContext = snap.toJson();
        }
      }
    }
    final res = await apiClient.parseEcommerceLink(
      _serverConfig,
      text,
      generateSticker: generateSticker,
      pageContext: pageContext,
    );
    return ParsedLinkItem(
      name: res.name,
      brand: res.brand,
      category: res.category,
      price: res.price,
      platform: res.platform,
      reason: res.reason,
      sourceUrl: sanitizeUntrustedWebUrl(res.sourceUrl),
      room: res.room,
      container: res.container,
      imageUrl: sanitizeUntrustedMediaUrl(res.imageUrl, allowAsset: false),
      stickerUrl: sanitizeUntrustedMediaUrl(res.stickerUrl, allowAsset: false),
      contentFetched: res.contentFetched,
      imageFetched: res.imageFetched,
      warning: res.warning,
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
  }) async {
    if (!_serverConfig.isConfigured) {
      throw const HttpException('请先绑定个人服务器以生成手绘贴图');
    }
    final url = await apiClient.generateSticker(
      _serverConfig,
      name: name,
      brand: brand,
      category: category,
    );
    return sanitizeUntrustedMediaUrl(url, allowAsset: false);
  }

  Future<String?> uploadPhoto(File file) async {
    if (!_serverConfig.isConfigured || _bindInProgress) {
      return 'file:${file.path}';
    }
    try {
      final uploaded = sanitizeUntrustedMediaUrl(
        await apiClient.uploadImage(_serverConfig, file),
        allowAsset: false,
      );
      return uploaded.isNotEmpty ? uploaded : 'file:${file.path}';
    } catch (_) {
      return 'file:${file.path}';
    }
  }

  Future<void> upsertItem(AssetItem item) async {
    _ensureCanMutate();
    final hasLocal =
        isLocalFileMediaUrl(item.imageUrl) ||
        item.receiptUrls.any(isLocalFileMediaUrl);
    await _runWithLocalMediaGuard(hasLocal, () async {
      final effectiveItem = hasLocal
          ? await mediaStore.persistItemMedia(item)
          : item;
      await _commitLocalMutation(
        (current) => (
          snapshot: _withReplacedItem(current, effectiveItem),
          ops: [_createOp('upsertItem', effectiveItem.toJson())],
        ),
      );
    });
  }

  Future<void> addExtra(String itemId, ItemExtra extra) {
    return _commitLocalMutation((current) {
      final items = current.items.map((it) {
        if (it.id != itemId) return it;
        if (it.extras.any((e) => e.id == extra.id)) return it;
        return it.copyWith(extras: [...it.extras, extra]);
      }).toList();
      return (
        snapshot: _copySnapshotFrom(current, items: items),
        ops: [
          _createOp('addExtra', {'itemId': itemId, 'extra': extra.toJson()}),
        ],
      );
    });
  }

  Future<void> updateExtra(String itemId, ItemExtra extra) {
    return _commitLocalMutation((current) {
      final items = current.items.map((it) {
        if (it.id != itemId) return it;
        final nextExtras = it.extras
            .map((e) => e.id == extra.id ? extra : e)
            .toList();
        return it.copyWith(extras: nextExtras);
      }).toList();
      return (
        snapshot: _copySnapshotFrom(current, items: items),
        ops: [
          _createOp('updateExtra', {'itemId': itemId, 'extra': extra.toJson()}),
        ],
      );
    });
  }

  Future<void> deleteExtra(String itemId, String extraId) {
    return _commitLocalMutation((current) {
      final items = current.items.map((it) {
        if (it.id != itemId) return it;
        final nextExtras = it.extras.where((e) => e.id != extraId).toList();
        return it.copyWith(extras: nextExtras);
      }).toList();
      return (
        snapshot: _copySnapshotFrom(current, items: items),
        ops: [
          _createOp('deleteExtra', {'itemId': itemId, 'extraId': extraId}),
        ],
      );
    });
  }

  Future<void> retireItem(
    String itemId, {
    required double recovered,
    required String reason,
    required String retiredDate,
  }) {
    return _commitLocalMutation((current) {
      final items = current.items.map((it) {
        if (it.id != itemId) return it;
        return it.copyWith(
          status: ItemStatus.retired,
          recovered: recovered,
          retiredReason: reason,
          retiredDate: retiredDate,
        );
      }).toList();
      return (
        snapshot: _copySnapshotFrom(current, items: items),
        ops: [
          _createOp('retireItem', {
            'itemId': itemId,
            'recovered': recovered,
            'reason': reason,
            'retiredDate': retiredDate,
          }),
        ],
      );
    });
  }

  Future<void> deleteItem(String itemId) {
    return _commitLocalMutation((current) {
      final items = current.items.where((it) => it.id != itemId).toList();
      return (
        snapshot: _copySnapshotFrom(current, items: items),
        ops: [
          _createOp('deleteItem', {'itemId': itemId}),
        ],
      );
    });
  }

  Future<void> renameSpace({
    required String oldRoom,
    required String newRoom,
    String oldContainer = '',
    String newContainer = '',
  }) {
    final cleanNewRoom = newRoom.trim();
    final cleanNewContainer = newContainer.trim();
    return _commitLocalMutation((current) {
      final items = current.items.map((it) {
        if (it.room != oldRoom) return it;
        if (oldContainer.isNotEmpty) {
          if (it.container != oldContainer) return it;
          return it.copyWith(room: cleanNewRoom, container: cleanNewContainer);
        }
        return it.copyWith(room: cleanNewRoom);
      }).toList();
      return (
        snapshot: _copySnapshotFrom(current, items: items),
        ops: [
          _createOp('renameSpace', {
            'oldRoom': oldRoom,
            'newRoom': cleanNewRoom,
            'oldContainer': oldContainer,
            'newContainer': cleanNewContainer,
          }),
        ],
      );
    });
  }

  Future<void> moveItems({
    required List<String> itemIds,
    required String room,
    required String container,
  }) {
    final idSet = itemIds.toSet();
    final cleanRoom = room.trim();
    final cleanContainer = container.trim();
    return _commitLocalMutation((current) {
      final items = current.items.map((it) {
        if (!idSet.contains(it.id)) return it;
        return it.copyWith(room: cleanRoom, container: cleanContainer);
      }).toList();
      return (
        snapshot: _copySnapshotFrom(current, items: items),
        ops: [
          _createOp('moveItems', {
            'itemIds': List<String>.from(itemIds),
            'room': cleanRoom,
            'container': cleanContainer,
          }),
        ],
      );
    });
  }

  Future<void> addWish(WishItem wish) async {
    _ensureCanMutate();
    final hasLocal = isLocalFileMediaUrl(wish.imageUrl);
    await _runWithLocalMediaGuard(hasLocal, () async {
      final baseWish = hasLocal
          ? await mediaStore.persistWishMedia(wish)
          : wish;
      final exists = _snapshot.wishes.any((w) => w.id == baseWish.id);
      final effectiveWish =
          (!exists && baseWish.price > 0 && baseWish.priceHistory.isEmpty)
          ? baseWish.copyWith(
              priceHistory: [
                WishPricePoint(
                  id: 'wp_${DateTime.now().millisecondsSinceEpoch}',
                  wishId: baseWish.id,
                  price: baseWish.price,
                  source: WishPriceSource.initial,
                  note: '首次记录',
                  recordedAt: DateTime.now().toUtc().toIso8601String(),
                ),
              ],
            )
          : baseWish;
      await _commitLocalMutation((current) {
        final wishes = List<WishItem>.from(current.wishes);
        final idx = wishes.indexWhere((w) => w.id == effectiveWish.id);
        if (idx >= 0) {
          wishes[idx] = effectiveWish;
        } else {
          wishes.insert(0, effectiveWish);
        }
        return (
          snapshot: _copySnapshotFrom(current, wishes: wishes),
          ops: [_createOp('upsertWish', effectiveWish.toJson())],
        );
      });
    });
  }

  Future<WishItem?> addWishPriceRecord(
    String wishId,
    WishPricePoint point,
  ) async {
    WishItem? updatedWish;
    await _commitLocalMutation((current) {
      final idx = current.wishes.indexWhere((w) => w.id == wishId);
      if (idx < 0) return null;
      final target = current.wishes[idx];
      final normalized = point.copyWith(
        id: point.id.isEmpty
            ? 'wp_${DateTime.now().microsecondsSinceEpoch}'
            : point.id,
        wishId: wishId,
        recordedAt: point.recordedAt.isEmpty
            ? DateTime.now().toUtc().toIso8601String()
            : point.recordedAt,
      );
      final nextHistory = List<WishPricePoint>.from(target.priceHistory);
      if (nextHistory.isEmpty && target.price > 0) {
        nextHistory.add(
          WishPricePoint(
            id: 'wp_init_${target.id}',
            wishId: wishId,
            price: target.price,
            source: WishPriceSource.initial,
            note: '首次记录',
            recordedAt: '${target.createdDate}T00:00:00Z',
          ),
        );
      }
      nextHistory.add(normalized);
      updatedWish = target.copyWith(
        price: normalized.price > 0 ? normalized.price : target.price,
        priceHistory: nextHistory,
        lastCheckedAt: normalized.recordedAt,
        lastCheckStatus: 'ok',
        lastCheckMessage: normalized.note.isNotEmpty
            ? normalized.note
            : '已手动记录报价',
      );
      final wishes = List<WishItem>.from(current.wishes);
      wishes[idx] = updatedWish!;
      return (
        snapshot: _copySnapshotFrom(current, wishes: wishes),
        ops: [_createOp('upsertWish', updatedWish!.toJson())],
      );
    });
    return updatedWish;
  }

  Future<WishItem?> deleteWishPriceRecord(
    String wishId,
    String recordId,
  ) async {
    WishItem? updatedWish;
    await _commitLocalMutation((current) {
      final idx = current.wishes.indexWhere((w) => w.id == wishId);
      if (idx < 0) return null;
      final target = current.wishes[idx];
      final nextHistory = target.priceHistory
          .where((p) => p.id != recordId)
          .toList();
      if (nextHistory.length == target.priceHistory.length) return null;
      final nextPrice = nextHistory.isNotEmpty
          ? nextHistory.last.price
          : target.price;
      updatedWish = target.copyWith(
        price: nextPrice,
        priceHistory: nextHistory,
      );
      final wishes = List<WishItem>.from(current.wishes);
      wishes[idx] = updatedWish!;
      return (
        snapshot: _copySnapshotFrom(current, wishes: wishes),
        ops: [_createOp('upsertWish', updatedWish!.toJson())],
      );
    });
    return updatedWish;
  }

  Future<WishItem?> updateWishMonitorConfig(
    String wishId, {
    double? targetPrice,
    bool? monitorEnabled,
    int? monitorIntervalHours,
    String? sourceUrl,
  }) async {
    WishItem? updatedWish;
    await _commitLocalMutation((current) {
      final idx = current.wishes.indexWhere((w) => w.id == wishId);
      if (idx < 0) return null;
      final target = current.wishes[idx];
      updatedWish = target.copyWith(
        targetPrice: targetPrice ?? target.targetPrice,
        monitorEnabled: monitorEnabled ?? target.monitorEnabled,
        monitorIntervalHours:
            monitorIntervalHours ?? target.monitorIntervalHours,
        sourceUrl: sourceUrl ?? target.sourceUrl,
      );
      final wishes = List<WishItem>.from(current.wishes);
      wishes[idx] = updatedWish!;
      return (
        snapshot: _copySnapshotFrom(current, wishes: wishes),
        ops: [_createOp('upsertWish', updatedWish!.toJson())],
      );
    });
    return updatedWish;
  }

  static final _reCurrencyPrice = RegExp(
    r'[¥￥]\s*((?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d{1,2})?)',
  );
  static final _reKeywordPrice = RegExp(
    r'(?:到手|实付|券后|现价|售价|价格|京东价|仅需|特价|秒杀)[^0-9\n]{0,8}((?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d{1,2})?)',
  );
  static const _priceNoiseKeywords = <String>[
    '红包', '领券', '优惠券', '神券', '券包', '满', '立减', '满减',
    '省钱卡', '运费', '邮费', '免息', '/期', '月供', '分期',
    '首单', '定金', '补贴', '立省', '返现', '抵扣', '立返',
    '新人', '每期', '会员',
  ];

  bool _isWishNotFound404(ApiHttpException e) =>
      e.statusCode == 404 &&
      e.responseBody.toLowerCase().contains('wish not found');

  bool _isMissingEndpoint404(ApiHttpException e) =>
      e.statusCode == 404 && !_isWishNotFound404(e);

  bool _isNoisyPriceContext(String text, int start, int end) {
    final lineStart = text.lastIndexOf('\n', start > 0 ? start - 1 : 0) + 1;
    final rawLineEnd = text.indexOf('\n', end);
    final lineEnd = rawLineEnd < 0 ? text.length : rawLineEnd;
    final leftStart = (start - 24) > lineStart ? start - 24 : lineStart;
    final rightEnd = (end + 24) < lineEnd ? end + 24 : lineEnd;
    final snippet = text.substring(leftStart, rightEnd).toLowerCase();
    for (final kw in _priceNoiseKeywords) {
      if (snippet.contains(kw)) return true;
    }
    return false;
  }

  double _extractExplicitPriceFromText(String raw, {double hintPrice = 0}) {
    final text = raw.trim();
    if (text.isEmpty) return 0;
    final candidates = <({double price, bool keyword})>[];
    for (final entry in [(_reKeywordPrice, true), (_reCurrencyPrice, false)]) {
      for (final m in entry.$1.allMatches(text)) {
        if (_isNoisyPriceContext(text, m.start, m.end)) continue;
        final cleaned = (m.group(1) ?? '').replaceAll(',', '');
        final v = double.tryParse(cleaned);
        if (v != null && v > 0 && v < 500000) {
          candidates.add((price: (v * 100).round() / 100, keyword: entry.$2));
        }
      }
    }
    if (candidates.isEmpty) return 0;
    if (hintPrice >= 50) {
      ({double price, bool keyword})? bestKw;
      ({double price, bool keyword})? bestAny;
      for (final c in candidates) {
        if (c.price < 10 ||
            c.price < hintPrice * 0.2 ||
            c.price > hintPrice * 5.0) {
          continue;
        }
        if (c.keyword) {
          if (bestKw == null ||
              (c.price - hintPrice).abs() < (bestKw.price - hintPrice).abs()) {
            bestKw = c;
          }
        } else if (bestAny == null ||
            (c.price - hintPrice).abs() < (bestAny.price - hintPrice).abs()) {
          bestAny = c;
        }
      }
      return bestKw?.price ?? bestAny?.price ?? 0;
    }
    return candidates.first.price;
  }

  Future<WishPriceCheckOutcome> _checkWishPriceLegacyFallback(
    WishItem target,
    WebPageSnapshot? snap,
  ) async {
    final nowIso = DateTime.now().toUtc().toIso8601String();
    if (snap != null && !snap.blocked) {
      final extracted = _extractExplicitPriceFromText(
        snap.pageText,
        hintPrice: target.currentPrice,
      );
      if (extracted > 0) {
        final updated = await addWishPriceRecord(
          target.id,
          WishPricePoint(
            id: 'wp_${DateTime.now().microsecondsSinceEpoch}',
            wishId: target.id,
            price: extracted,
            source: WishPriceSource.webview,
            note: '端上页面抓价（兼容模式）',
            recordedAt: nowIso,
          ),
        );
        final finalWish = updated ?? target;
        return WishPriceCheckOutcome(
          wish: finalWish,
          price: extracted,
          source: WishPriceSource.webview.value,
          status: 'ok',
          note: '端上页面抓价（兼容模式）',
          message:
              '已通过兼容模式读取页面价格 ¥${extracted.toStringAsFixed(0)}（更新 duwud 服务端可开启历史同步与定时巡检）',
          targetReached: finalWish.isTargetReached,
        );
      }
    }

    final url = target.effectiveSourceUrl;
    final queryText = url.isNotEmpty ? '${target.name} $url' : target.name;
    final pageCtx = (snap != null && snap.hasAnySignal) ? snap.toJson() : null;
    final ParsedLinkItem parsed;
    try {
      parsed = await apiClient.parseEcommerceLink(
        _serverConfig,
        queryText,
        generateSticker: false,
        pageContext: pageCtx,
      );
    } on ApiHttpException catch (e) {
      if (e.statusCode == 412) {
        throw const HttpException(
          '服务端尚未升级价格监控接口，且未配置 Gemini API Key；请更新 duwud 容器，或先配置 Key / 手动记一笔报价',
        );
      }
      if (e.statusCode == 404) {
        throw const HttpException(
          '当前服务端版本较旧（缺少价格监控接口），请在服务器执行 git pull && docker compose up -d --build 更新 duwud',
        );
      }
      rethrow;
    }

    if (parsed.price > 0) {
      final src = parsed.contentFetched
          ? WishPriceSource.direct
          : WishPriceSource.ai;
      final note = parsed.contentFetched ? '兼容模式抓价' : '兼容模式 · AI 参考价';
      final updated = await addWishPriceRecord(
        target.id,
        WishPricePoint(
          id: 'wp_${DateTime.now().microsecondsSinceEpoch}',
          wishId: target.id,
          price: parsed.price,
          source: src,
          note: note,
          recordedAt: nowIso,
        ),
      );
      final finalWish = updated ?? target;
      return WishPriceCheckOutcome(
        wish: finalWish,
        price: parsed.price,
        source: src.value,
        status: parsed.contentFetched ? 'ok' : 'ai_fallback',
        note: note,
        message:
            '已通过兼容模式查价 ¥${parsed.price.toStringAsFixed(0)}（更新 duwud 服务端可支持后台定时巡检）',
        targetReached: finalWish.isTargetReached,
      );
    }

    return WishPriceCheckOutcome(
      wish: target,
      price: 0,
      source: '',
      status: 'error',
      message: '未读取到明确价格，建议手动记一笔报价或更新 duwud 服务端',
    );
  }

  Future<WishPriceCheckOutcome> checkWishPrice(String wishId) =>
      _checkWishPriceImpl(wishId);

  Future<WishPriceCheckOutcome> _checkWishPriceImpl(
    String wishId, {
    bool skipServerEndpoint = false,
  }) async {
    if (!_serverConfig.isConfigured) {
      throw const HttpException('请先绑定个人服务器后再自动查价，离线时可手动记一笔报价');
    }
    await _drainActiveDirectMutations();
    if (_pendingOps.isNotEmpty && !_bindInProgress && !_importInProgress) {
      await _drainPendingMutationsOnline(_serverConfig);
    }
    final target = _snapshot.wishes.where((w) => w.id == wishId).firstOrNull;
    if (target == null) {
      throw const HttpException('未找到该心愿记录');
    }
    WebPageSnapshot? snap;
    Map<String, dynamic>? pageContext;
    final url = target.effectiveSourceUrl;
    if (url.isNotEmpty) {
      snap = await NativeBridgeService.instance.fetchWebPageSnapshot(url);
      if (snap != null && snap.hasAnySignal) {
        pageContext = snap.toJson();
      }
    }

    if (skipServerEndpoint) {
      return _checkWishPriceLegacyFallback(target, snap);
    }

    WishPriceCheckOutcome outcome;
    try {
      outcome = await apiClient.checkWishPrice(
        _serverConfig,
        wishId,
        pageContext: pageContext,
      );
    } on ApiHttpException catch (e) {
      if (_isWishNotFound404(e)) {
        await apiClient.upsertWish(_serverConfig, target);
        outcome = await apiClient.checkWishPrice(
          _serverConfig,
          wishId,
          pageContext: pageContext,
        );
      } else if (_isMissingEndpoint404(e)) {
        return _checkWishPriceLegacyFallback(target, snap);
      } else {
        rethrow;
      }
    }

    await _runSerializedLocalWrite(() async {
      final wishes = _snapshot.wishes
          .map((w) => w.id == outcome.wish.id ? outcome.wish : w)
          .toList();
      final next = _copySnapshotFrom(_snapshot, wishes: wishes);
      await storage.saveSnapshot(next);
      _snapshot = next;
    });
    return outcome;
  }

  Future<BatchWishPriceCheckOutcome> checkAllWishPrices({
    bool includeAll = false,
  }) async {
    if (!_serverConfig.isConfigured) {
      throw const HttpException('请先绑定个人服务器后再一键巡检价格');
    }
    await _drainActiveDirectMutations();
    if (_pendingOps.isNotEmpty && !_bindInProgress && !_importInProgress) {
      await _drainPendingMutationsOnline(_serverConfig);
    }
    BatchWishPriceCheckOutcome outcome;
    try {
      outcome = await apiClient.checkAllWishPrices(
        _serverConfig,
        includeAll: includeAll,
      );
    } on ApiHttpException catch (e) {
      if (!_isMissingEndpoint404(e)) rethrow;
      final waiting = List<WishItem>.from(_snapshot.wishes);
      final filtered = includeAll
          ? waiting
          : waiting.where((w) => w.monitorEnabled).toList();
      final targets = (filtered.isNotEmpty ? filtered : waiting)
          .take(10)
          .toList();
      var checkedCount = 0;
      var updatedCount = 0;
      var hitCount = 0;
      final updatedWishes = <WishItem>[];
      for (final wish in targets) {
        checkedCount++;
        final res = await _checkWishPriceImpl(
          wish.id,
          skipServerEndpoint: true,
        );
        if (res.price > 0) updatedCount++;
        if (res.targetReached) hitCount++;
        updatedWishes.add(res.wish);
      }
      return BatchWishPriceCheckOutcome(
        checkedCount: checkedCount,
        updatedCount: updatedCount,
        hitCount: hitCount,
        wishes: updatedWishes,
      );
    }
    if (outcome.wishes.isNotEmpty) {
      final byId = {for (final w in outcome.wishes) w.id: w};
      await _runSerializedLocalWrite(() async {
        final wishes = _snapshot.wishes
            .map((w) => byId[w.id] ?? w)
            .toList();
        final next = _copySnapshotFrom(_snapshot, wishes: wishes);
        await storage.saveSnapshot(next);
        _snapshot = next;
      });
    }
    return outcome;
  }

  Future<void> abandonWish(String wishId) {
    return _commitLocalMutation((current) {
      final target = current.wishes.where((w) => w.id == wishId).firstOrNull;
      if (target == null) return null;
      final wishes = current.wishes.where((w) => w.id != wishId).toList();
      final archived = [
        target.copyWith(status: WishStatus.abandoned),
        ...current.archivedWishes.where((w) => w.id != wishId),
      ];
      return (
        snapshot: _copySnapshotFrom(
          current,
          wishes: wishes,
          archivedWishes: archived,
          savedAmount: current.savedAmount + target.price,
          resistedCount: current.resistedCount + 1,
        ),
        ops: [
          _createOp('updateWishStatus', {
            'wishId': wishId,
            'status': WishStatus.abandoned.value,
          }),
        ],
      );
    });
  }

  Future<void> restoreWish(String wishId) {
    return _commitLocalMutation((current) {
      final target = current.archivedWishes
          .where((w) => w.id == wishId)
          .firstOrNull;
      if (target == null) return null;
      final archived = current.archivedWishes
          .where((w) => w.id != wishId)
          .toList();
      final wishes = [
        target.copyWith(status: WishStatus.waiting),
        ...current.wishes.where((w) => w.id != wishId),
      ];
      final wasAbandoned = target.status == WishStatus.abandoned;
      final nextSaved = wasAbandoned
          ? (current.savedAmount - target.price).clamp(0.0, double.infinity)
          : current.savedAmount;
      final nextResisted = wasAbandoned
          ? (current.resistedCount - 1).clamp(0, 1 << 30)
          : current.resistedCount;
      return (
        snapshot: _copySnapshotFrom(
          current,
          wishes: wishes,
          archivedWishes: archived,
          savedAmount: nextSaved,
          resistedCount: nextResisted,
        ),
        ops: [
          _createOp('updateWishStatus', {
            'wishId': wishId,
            'status': WishStatus.waiting.value,
          }),
        ],
      );
    });
  }

  Future<void> fulfillWishWithItem(
    String wishId,
    AssetItem confirmedItem,
  ) async {
    _ensureCanMutate();
    final hasLocal =
        isLocalFileMediaUrl(confirmedItem.imageUrl) ||
        confirmedItem.receiptUrls.any(isLocalFileMediaUrl);
    await _runWithLocalMediaGuard(hasLocal, () async {
      final durableItem = hasLocal
          ? await mediaStore.persistItemMedia(confirmedItem)
          : confirmedItem;
      await _commitLocalMutation((current) {
        final target = current.wishes.where((w) => w.id == wishId).firstOrNull;
        final wishes = current.wishes.where((w) => w.id != wishId).toList();
        final archived = target == null
            ? current.archivedWishes
            : [
                target.copyWith(status: WishStatus.bought),
                ...current.archivedWishes.where((w) => w.id != wishId),
              ];
        return (
          snapshot: _copySnapshotFrom(
            current,
            items: [
              durableItem,
              ...current.items.where((i) => i.id != durableItem.id),
            ],
            wishes: wishes,
            archivedWishes: archived,
          ),
          ops: [
            _createOp('updateWishStatus', {
              'wishId': wishId,
              'status': WishStatus.bought.value,
            }),
            _createOp('upsertItem', durableItem.toJson()),
          ],
        );
      });
    });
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

  Future<void> deleteWish(String wishId) {
    return _commitLocalMutation((current) {
      final wishes = current.wishes.where((w) => w.id != wishId).toList();
      final archived = current.archivedWishes
          .where((w) => w.id != wishId)
          .toList();
      return (
        snapshot: _copySnapshotFrom(
          current,
          wishes: wishes,
          archivedWishes: archived,
        ),
        ops: [
          _createOp('deleteWish', {'wishId': wishId}),
        ],
      );
    });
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

  String exportBackupJson() =>
      const JsonEncoder.withIndent('  ').convert(_snapshot.toJson());

  DuwuSnapshot _mergeSnapshots(DuwuSnapshot cur, DuwuSnapshot inc) {
    final items = {
      for (final i in cur.items) i.id: i,
      for (final i in inc.items) i.id: i,
    };
    final wishes = {
      for (final w in [
        ...cur.wishes,
        ...cur.archivedWishes,
        ...inc.wishes,
        ...inc.archivedWishes,
      ])
        w.id: w,
    };
    final active = wishes.values
        .where((w) => w.status == WishStatus.waiting)
        .toList();
    final archived = wishes.values
        .where((w) => w.status != WishStatus.waiting)
        .toList();
    final abandoned = archived.where((w) => w.status == WishStatus.abandoned);
    return DuwuSnapshot(
      items: items.values.toList(),
      wishes: active,
      archivedWishes: archived,
      savedAmount: archived.isNotEmpty
          ? abandoned.fold<double>(0.0, (s, w) => s + w.price)
          : (inc.savedAmount > cur.savedAmount
                ? inc.savedAmount
                : cur.savedAmount),
      resistedCount: archived.isNotEmpty
          ? abandoned.length
          : (inc.resistedCount > cur.resistedCount
                ? inc.resistedCount
                : cur.resistedCount),
    );
  }

  Future<void> importBackupJson(String rawJson) async {
    if (_credentialsUnavailable) {
      throw SecureStorageException(storage.lastServerConfigError!);
    }
    if (_importInProgress) {
      _rejectImport('正在导入备份，请勿重复提交', ServerBindErrorCode.bindInProgress);
    }
    if (_bindInProgress || _committingBinding) {
      _rejectImport(
        '正在执行服务器绑定，请等待完成后再导入备份',
        ServerBindErrorCode.bindInProgress,
      );
    }
    if (_clearInProgress) {
      _rejectImport('正在清理本机数据，请稍后再导入备份', ServerBindErrorCode.bindInProgress);
    }
    if (_inFlightSync != null) _rejectImport('正在同步数据，请等待同步完成后再导入备份');
    if (_activeDirectMutations.isNotEmpty) {
      _rejectImport('当前有数据变更正在提交，请稍后再导入备份');
    }
    if (_pendingOps.isNotEmpty) {
      _rejectImport('当前有 ${_pendingOps.length} 条未同步的离线变更，请先完成同步后再导入备份');
    }
    if (_serverConfig.isConfigured && hasUnuploadedLocalMedia) {
      _rejectImport('当前仍有 $unuploadedLocalMediaCount 张未上传本地图片/凭证，请先完成同步后再导入备份');
    }

    final parsed = parseAndValidateBackupJson(
      rawJson,
      existingItems: _snapshot.items,
    );
    _importInProgress = true;
    var needsFollowUpSync = false;
    try {
      if (!_serverConfig.isConfigured) {
        await _runSerializedLocalWrite(() async {
          _ensureCanMutate();
          final merged = _mergeSnapshots(_snapshot, parsed);
          await storage.saveLocalData(merged, _pendingOps);
          _snapshot = merged;
          _mutationEpoch++;
        });
        return;
      }

      final cfg = _serverConfig;
      final epochBefore = _mutationEpoch;
      final remoteMerged = sanitizeUntrustedSnapshot(
        await apiClient.importSnapshot(cfg, parsed),
      );
      // Let any concurrent media-bearing write finish enqueuing its op.
      await _drainActiveDirectMutations();
      if (!_serverConfigEquals(_serverConfig, cfg)) return;

      await _runSerializedLocalWrite(() async {
        if (!_serverConfigEquals(_serverConfig, cfg)) return;
        if (_pendingOps.isEmpty && _mutationEpoch != epochBefore) return;
        // Re-apply concurrent local writes made while import was in flight.
        var committed = remoteMerged;
        for (final op in _pendingOps) {
          committed = _applyOpToSnapshot(committed, op);
        }
        await storage.saveLocalData(committed, _pendingOps);
        _snapshot = committed;
        _mutationEpoch++;
        needsFollowUpSync = _pendingOps.isNotEmpty;
      });
    } finally {
      _importInProgress = false;
    }

    if (needsFollowUpSync) {
      try {
        await syncWithServer();
      } catch (_) {}
    }
  }

  Future<void> clearAllLocalData() async {
    _ensureCanClearLocalData();
    _clearInProgress = true;
    try {
      await _runSerializedLocalWrite(() async {
        if (_bindInProgress ||
            _committingBinding ||
            _importInProgress ||
            _inFlightSync != null ||
            _activeDirectMutations.isNotEmpty ||
            _drainingMutations) {
          throw const DuwuSyncException(
            ServerBindErrorCode.syncFailed,
            '当前有数据变更或同步正在进行，请稍后再清理本机数据',
          );
        }
        final empty = storage.createEmptySnapshot();
        if (_credentialsUnavailable) {
          // Atomically clear local data, pending queue, and broken credentials
          // in the next dual-slot so a permanently locked vault can unbind cleanly.
          await storage.saveServerBinding(
            const ServerConfig(),
            empty,
            const [],
          );
          _serverConfig = const ServerConfig();
        } else {
          await storage.saveLocalData(empty, const []);
        }
        _snapshot = empty;
        _pendingOps = [];
        _concurrentOpsDuringBind = [];
        _mutationEpoch++;
      });
    } finally {
      _clearInProgress = false;
    }
  }
}

const _kItemStatuses = {'active', 'idle', 'retired'};
const _kWishStatuses = {'waiting', 'bought', 'abandoned'};
const _kItemStrKeys = [
  'brand',
  'category',
  'purchaseDate',
  'room',
  'container',
  'warrantyEnd',
  'serialNumber',
  'channel',
  'note',
  'imageUrl',
  'lastMaintainedDate',
  'retiredDate',
  'retiredReason',
];
const _kWishStrKeys = [
  'brand',
  'category',
  'createdDate',
  'reason',
  'imageUrl',
];

bool _isNonNegNum(Object? v) => v is num && v.isFinite && v >= 0;
bool _isNonNegInt(Object? v) => v is int
    ? v >= 0
    : (v is num && v.isFinite && v >= 0 && v == v.truncateToDouble());

Never _rejectImport(
  String msg, [
  ServerBindErrorCode code = ServerBindErrorCode.syncFailed,
]) => throw DuwuSyncException(code, msg);

void _checkOpt(
  Map<String, dynamic> m,
  String label, {
  List<String> strs = const [],
  List<String> nums = const [],
  List<String> ints = const [],
}) {
  for (final k in strs) {
    if (m.containsKey(k) && m[k] is! String) {
      _rejectImport('备份中的$label字段「$k」格式无效');
    }
  }
  for (final k in nums) {
    if (m.containsKey(k) && !_isNonNegNum(m[k])) {
      _rejectImport('备份中的$label数值「$k」无效');
    }
  }
  for (final k in ints) {
    if (m.containsKey(k) && !_isNonNegInt(m[k])) {
      _rejectImport('备份中的$label整数「$k」无效');
    }
  }
}

Map<String, dynamic> _checkRecord(
  Object? raw,
  Set<String> seenIds,
  Set<String> validStatuses,
  String label,
) {
  if (raw is! Map<String, dynamic>) _rejectImport('备份包含格式无效的$label记录');
  final id = raw['id'] is String ? (raw['id'] as String).trim() : '';
  if (id.isEmpty) _rejectImport('备份包含缺少或空白 ID 的$label记录');
  if (!seenIds.add(id)) _rejectImport('备份包含重复的$label ID：$id');
  if (raw['name'] is! String || (raw['name'] as String).trim().isEmpty) {
    _rejectImport('备份包含缺少名称的$label记录');
  }
  if (raw.containsKey('status')) {
    final s = raw['status'];
    if (s is! String || (s.isNotEmpty && !validStatuses.contains(s))) {
      _rejectImport('备份包含无效的$label状态');
    }
  }
  return raw;
}

/// Validates and parses an explicit JSON backup string into a sanitized
/// [DuwuSnapshot] without mutating repository or storage state.
DuwuSnapshot parseAndValidateBackupJson(
  String rawJson, {
  Iterable<AssetItem> existingItems = const [],
}) {
  final trimmed = rawJson.trim();
  if (trimmed.isEmpty) _rejectImport('请先粘贴 JSON 备份内容');
  final Object? decoded;
  try {
    decoded = jsonDecode(trimmed);
  } on FormatException {
    _rejectImport('JSON 格式无效，请检查是否粘贴了完整的备份内容');
  }
  if (decoded is! Map<String, dynamic>) _rejectImport('备份内容必须是有效的 JSON 对象');

  final rawItems = decoded['items'];
  if (!decoded.containsKey('items') || rawItems is! List<dynamic>) {
    _rejectImport('备份缺少有效的 items 物品列表，请粘贴完整的渡物 JSON 备份');
  }
  final rawWishes = decoded.containsKey('wishes')
      ? decoded['wishes']
      : const <dynamic>[];
  final rawArchived = decoded.containsKey('archivedWishes')
      ? decoded['archivedWishes']
      : const <dynamic>[];
  if (rawWishes is! List<dynamic>) _rejectImport('备份中的 wishes 心愿列表格式无效');
  if (rawArchived is! List<dynamic>) {
    _rejectImport('备份中的 archivedWishes 归档心愿列表格式无效');
  }
  _checkOpt(
    decoded,
    '快照',
    nums: const ['savedAmount'],
    ints: const ['resistedCount'],
  );
  if (rawItems.isEmpty && rawWishes.isEmpty && rawArchived.isEmpty) {
    _rejectImport('备份不包含任何物品或心愿记录，已取消导入');
  }

  final seenItemIds = <String>{};
  final seenExtraIds = <String>{};
  for (final raw in rawItems) {
    final entry = _checkRecord(raw, seenItemIds, _kItemStatuses, '物品');
    if (entry.containsKey('hidden') && entry['hidden'] is! bool) {
      _rejectImport('备份中的物品隐藏标记格式无效');
    }
    _checkOpt(
      entry,
      '物品',
      strs: _kItemStrKeys,
      nums: const ['price', 'recovered'],
      ints: const ['maintenanceDays'],
    );
    if (entry.containsKey('receiptUrls')) {
      final urls = entry['receiptUrls'];
      if (urls is! List<dynamic> || urls.any((e) => e is! String)) {
        _rejectImport('备份中的凭证图片列表格式无效');
      }
    }
    if (entry.containsKey('extras')) {
      final extras = entry['extras'];
      if (extras is! List<dynamic>) _rejectImport('备份中的附加支出列表格式无效');
      for (final rawEx in extras) {
        final ex = _checkRecord(rawEx, seenExtraIds, const {}, '附加支出');
        _checkOpt(
          ex,
          '附加支出',
          nums: const ['amount'],
          strs: const ['itemId', 'date'],
        );
      }
    }
  }

  final seenWishIds = <String>{};
  for (final list in [rawWishes, rawArchived]) {
    for (final raw in list) {
      final entry = _checkRecord(raw, seenWishIds, _kWishStatuses, '心愿');
      _checkOpt(
        entry,
        '心愿',
        strs: _kWishStrKeys,
        nums: const ['price'],
        ints: const ['coolDays'],
      );
    }
  }
  final parsed = sanitizeUntrustedSnapshot(DuwuSnapshot.fromJson(decoded));
  if (existingItems.isNotEmpty && seenExtraIds.isNotEmpty) {
    final incomingItemIds = {for (final item in parsed.items) item.id};
    for (final existing in existingItems) {
      if (incomingItemIds.contains(existing.id)) continue;
      for (final extra in existing.extras) {
        final id = extra.id.trim();
        if (id.isNotEmpty && seenExtraIds.contains(id)) {
          _rejectImport('备份包含与现有物品重复的附加支出 ID：$id');
        }
      }
    }
  }
  return parsed;
}
