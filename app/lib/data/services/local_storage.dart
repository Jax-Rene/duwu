import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/models/item.dart';
import '../../domain/models/wish.dart';
import 'api_client.dart';
import 'server_bind_policy.dart';

class ReminderSettings {
  const ReminderSettings({
    this.enabled = true,
    this.warrantyAlerts = true,
    this.wishAlerts = true,
    this.maintenanceAlerts = true,
  });

  final bool enabled;
  final bool warrantyAlerts;
  final bool wishAlerts;
  final bool maintenanceAlerts;

  ReminderSettings copyWith({
    bool? enabled,
    bool? warrantyAlerts,
    bool? wishAlerts,
    bool? maintenanceAlerts,
  }) {
    return ReminderSettings(
      enabled: enabled ?? this.enabled,
      warrantyAlerts: warrantyAlerts ?? this.warrantyAlerts,
      wishAlerts: wishAlerts ?? this.wishAlerts,
      maintenanceAlerts: maintenanceAlerts ?? this.maintenanceAlerts,
    );
  }

  factory ReminderSettings.fromJson(Map<String, dynamic> json) {
    return ReminderSettings(
      enabled: json['enabled'] as bool? ?? true,
      warrantyAlerts: json['warrantyAlerts'] as bool? ?? true,
      wishAlerts: json['wishAlerts'] as bool? ?? true,
      maintenanceAlerts: json['maintenanceAlerts'] as bool? ?? true,
    );
  }

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'warrantyAlerts': warrantyAlerts,
    'wishAlerts': wishAlerts,
    'maintenanceAlerts': maintenanceAlerts,
  };
}

class WidgetPreferences {
  const WidgetPreferences({
    this.theme = 'auto',
    this.poolMode = 'value',
    this.defaultPrivacy = false,
  });

  /// 'auto' | 'light' | 'dark' | 'frost'
  final String theme;

  /// 'value' (lowest daily cost first) | 'recent' (newest purchase date first)
  final String poolMode;

  final bool defaultPrivacy;

  WidgetPreferences copyWith({
    String? theme,
    String? poolMode,
    bool? defaultPrivacy,
  }) {
    return WidgetPreferences(
      theme: theme ?? this.theme,
      poolMode: poolMode ?? this.poolMode,
      defaultPrivacy: defaultPrivacy ?? this.defaultPrivacy,
    );
  }

  factory WidgetPreferences.fromJson(Map<String, dynamic> json) {
    final t = json['theme'] as String? ?? 'auto';
    final p = json['poolMode'] as String? ?? 'value';
    return WidgetPreferences(
      theme: const {'auto', 'light', 'dark', 'frost'}.contains(t) ? t : 'auto',
      poolMode: const {'value', 'recent'}.contains(p) ? p : 'value',
      defaultPrivacy: json['defaultPrivacy'] as bool? ?? false,
    );
  }

  Map<String, dynamic> toJson() => {
    'theme': theme,
    'poolMode': poolMode,
    'defaultPrivacy': defaultPrivacy,
  };
}

class PendingSyncOp {
  const PendingSyncOp({
    required this.id,
    required this.type,
    required this.payload,
    required this.createdAtMs,
  });

  final String id;
  final String type;
  final Map<String, dynamic> payload;
  final int createdAtMs;

  factory PendingSyncOp.fromJson(Map<String, dynamic> json) {
    return PendingSyncOp(
      id: json['id'] as String? ?? '',
      type: json['type'] as String? ?? '',
      payload: Map<String, dynamic>.from(json['payload'] as Map? ?? const {}),
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type,
    'payload': payload,
    'createdAtMs': createdAtMs,
  };
}

/// Minimal key-value abstraction for secure credential storage.
abstract interface class SecureKeyValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class _FlutterSecureStorageStore implements SecureKeyValueStore {
  const _FlutterSecureStorageStore(this._storage);

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

enum LocalStorageFailureKind {
  snapshotCorrupted,
  pendingOpsCorrupted,
  migrationWriteFailed,
  storageError,
}

class LocalStorageRecoveryException implements Exception {
  const LocalStorageRecoveryException(this.kind, this.userMessage);
  final LocalStorageFailureKind kind;
  final String userMessage;
  @override
  String toString() => userMessage;
}

typedef PrefWriter =
    Future<bool> Function(SharedPreferences prefs, String key, Object value);

class LocalStorageService {
  LocalStorageService({
    SecureKeyValueStore? secureStore,
    PrefWriter? prefWriter,
  }) : _secureStore =
           secureStore ??
           const _FlutterSecureStorageStore(FlutterSecureStorage()),
       _prefWriter = prefWriter ?? _defaultPrefWriter;

  /// Single secure JSON key holding server origin, token, and LAN HTTP flag.
  static const secureServerConfigKey = 'duwu_server_config_v1';

  static const _kLocalState = 'duwu_local_state_v1';
  static const _kSnapshot = 'duwu_snapshot_v1';
  static const _kPurgedMockV2 = 'duwu_purged_mock_v2';
  static const _kServerUrl = 'duwu_server_url';
  static const _kApiToken = 'duwu_api_token';
  static const _kAllowInsecureLanHttp = 'duwu_allow_insecure_lan_http';
  static const _kServerFingerprint = 'duwu_server_fingerprint_v1';
  // The single pointer is switched only after the vault entry and both cache
  // records are durable. Before migration, null selects the original keys.
  static const _activeSlot = 'duwu_active_storage_slot_v1';
  static String _key(String name, bool? slot) => switch (slot) {
    null => name,
    true => '${name}_a',
    false => '${name}_b',
  };

  static bool? _readActiveSlot(SharedPreferences prefs) {
    if (!prefs.containsKey(_activeSlot)) return null;
    final raw = prefs.get(_activeSlot);
    if (raw is bool) return raw;
    throw const LocalStorageRecoveryException(
      LocalStorageFailureKind.storageError,
      '无法确认当前使用的是哪份记录。',
    );
  }

  static const _kDarkMode = 'duwu_dark_mode';
  static const _kThemeMode = 'duwu_theme_mode';
  static const _kPendingOps = 'duwu_pending_ops_v1';
  static const _kCustomCategories = 'duwu_custom_categories_v1';
  static const _kReminderSettings = 'duwu_reminder_settings_v1';
  static const _kWidgetPrefs = 'duwu_widget_prefs_v1';
  static const _itemStr = [
    'name',
    'brand',
    'category',
    'purchaseDate',
    'status',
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
  static const _wishStr = [
    'name',
    'brand',
    'category',
    'createdDate',
    'reason',
    'imageUrl',
    'status',
  ];

  final SecureKeyValueStore _secureStore;
  final PrefWriter _prefWriter;
  String? _lastServerConfigError;

  static Future<bool> _defaultPrefWriter(
    SharedPreferences prefs,
    String key,
    Object value,
  ) => value is String
      ? prefs.setString(key, value)
      : prefs.setBool(key, value as bool);

  static bool _nonEmpty(Object? v) => v is String && v.trim().isNotEmpty;
  static bool _optNum(Object? v) => v == null || (v is num && v.isFinite);
  static bool _hasTypes(
    Map<String, dynamic> m,
    List<String> s,
    List<String> n,
  ) =>
      s.every((k) => m[k] == null || m[k] is String) &&
      n.every((k) => _optNum(m[k]));

  static bool _validItem(Object? e) =>
      e is Map<String, dynamic> &&
      _nonEmpty(e['id']) &&
      _hasTypes(e, _itemStr, const ['price', 'maintenanceDays', 'recovered']) &&
      (e['hidden'] == null || e['hidden'] is bool) &&
      (e['receiptUrls'] == null ||
          (e['receiptUrls'] is List &&
              (e['receiptUrls'] as List).every((x) => x is String))) &&
      (e['extras'] == null ||
          (e['extras'] is List &&
              (e['extras'] as List).every(
                (x) =>
                    x is Map<String, dynamic> &&
                    _nonEmpty(x['id']) &&
                    _hasTypes(
                      x,
                      const ['itemId', 'name', 'date'],
                      const ['amount'],
                    ),
              )));

  static bool _validWish(Object? e) =>
      e is Map<String, dynamic> &&
      _nonEmpty(e['id']) &&
      _hasTypes(e, _wishStr, const ['price', 'coolDays']);

  static DuwuSnapshot _decodeSnapshotValue(Object? d) {
    const err = LocalStorageRecoveryException(
      LocalStorageFailureKind.snapshotCorrupted,
      '部分物品或心愿的记录格式有误。',
    );
    if (d is! Map<String, dynamic>) throw err;
    final items = d['items'],
        wishes = d['wishes'],
        archived = d['archivedWishes'];
    if (items is! List ||
        wishes is! List ||
        (archived != null && archived is! List) ||
        !_hasTypes(d, const [], const ['savedAmount', 'resistedCount']) ||
        !items.every(_validItem) ||
        !wishes.every(_validWish) ||
        (archived != null && !archived.every(_validWish))) {
      throw err;
    }
    try {
      return DuwuSnapshot.fromJson(d);
    } catch (_) {
      throw err;
    }
  }

  static DuwuSnapshot _decodeSnapshot(Object? raw) {
    const err = LocalStorageRecoveryException(
      LocalStorageFailureKind.snapshotCorrupted,
      '部分物品或心愿的记录格式有误。',
    );
    if (raw is! String || raw.trim().isEmpty) throw err;
    try {
      return _decodeSnapshotValue(jsonDecode(raw));
    } on LocalStorageRecoveryException {
      rethrow;
    } catch (_) {
      throw err;
    }
  }

  static List<PendingSyncOp> _decodePendingOpsValue(Object? list) {
    const err = LocalStorageRecoveryException(
      LocalStorageFailureKind.pendingOpsCorrupted,
      '有些离线修改暂时无法读取。',
    );
    if (list is! List) throw err;
    for (final e in list) {
      if (e is! Map<String, dynamic> ||
          !_nonEmpty(e['id']) ||
          !_nonEmpty(e['type']) ||
          e['payload'] is! Map<String, dynamic> ||
          !_optNum(e['createdAtMs'])) {
        throw err;
      }
    }
    try {
      return list
          .map((e) => PendingSyncOp.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      throw err;
    }
  }

  static List<PendingSyncOp> _decodePendingOps(Object? raw) {
    const err = LocalStorageRecoveryException(
      LocalStorageFailureKind.pendingOpsCorrupted,
      '有些离线修改暂时无法读取。',
    );
    if (raw is! String || raw.trim().isEmpty) throw err;
    try {
      return _decodePendingOpsValue(jsonDecode(raw));
    } on LocalStorageRecoveryException {
      rethrow;
    } catch (_) {
      throw err;
    }
  }

  static String _encodeLocalState(
    DuwuSnapshot snapshot,
    List<PendingSyncOp> ops,
  ) => jsonEncode({
    'v': 1,
    'snapshot': snapshot.toJson(),
    'pendingOps': ops.map((e) => e.toJson()).toList(),
  });

  static ({DuwuSnapshot snapshot, List<PendingSyncOp> pendingOps})
  _decodeLocalState(Object? raw) {
    const err = LocalStorageRecoveryException(
      LocalStorageFailureKind.snapshotCorrupted,
      '部分物品或心愿的记录格式有误。',
    );
    if (raw is! String || raw.trim().isEmpty) throw err;
    try {
      final d = jsonDecode(raw);
      if (d is! Map<String, dynamic> ||
          d['v'] != 1 ||
          !d.containsKey('snapshot') ||
          !d.containsKey('pendingOps')) {
        throw err;
      }
      // Validate queue first so corrupt pending ops always fail closed before
      // any snapshot migration runs.
      final pendingOps = _decodePendingOpsValue(d['pendingOps']);
      final snapshot = _decodeSnapshotValue(d['snapshot']);
      return (snapshot: snapshot, pendingOps: pendingOps);
    } on LocalStorageRecoveryException {
      rethrow;
    } catch (_) {
      throw err;
    }
  }

  Future<SharedPreferences> _getPrefs() async {
    try {
      return await SharedPreferences.getInstance();
    } catch (_) {
      throw const LocalStorageRecoveryException(
        LocalStorageFailureKind.storageError,
        '暂时无法访问本机存储，请稍后重试。',
      );
    }
  }

  Future<void> _rollbackPrefs(SharedPreferences prefs) async {
    try {
      await prefs.reload();
    } catch (_) {}
  }

  Future<void> _writePref(
    SharedPreferences prefs,
    String key,
    Object value,
    String msg, {
    LocalStorageFailureKind kind = LocalStorageFailureKind.storageError,
  }) async {
    try {
      if (!await _prefWriter(prefs, key, value)) {
        throw const FileSystemException();
      }
    } catch (_) {
      await _rollbackPrefs(prefs);
      throw LocalStorageRecoveryException(kind, msg);
    }
  }

  /// Non-secret user-facing error from the most recent [loadServerConfig] call,
  /// or `null` when loading succeeded.
  String? get lastServerConfigError => _lastServerConfigError;

  /// Read the queue first. A corrupt queue must prevent even a one-time
  /// snapshot migration. Each local record is decoded just once on startup.
  Future<({DuwuSnapshot snapshot, List<PendingSyncOp> pendingOps})>
  loadLocalData() async {
    final pendingOps = await loadPendingOps();
    final snapshot = await loadSnapshot();
    return (snapshot: snapshot, pendingOps: pendingOps);
  }

  /// Exports only the active slot's raw snapshot and pending queue records.
  /// Excludes credentials, inactive slots, and unrelated preferences.
  Future<String> buildRecoveryBackupJson({DateTime? now}) async {
    final prefs = await _getPrefs();
    final slot = _readActiveSlot(prefs);
    Map<String, dynamic> rawEntry(String name) {
      final k = _key(name, slot);
      if (!prefs.containsKey(k)) return const {'present': false};
      final raw = prefs.get(k);
      return {
        'present': true,
        if (raw is String) 'raw': raw else 'rawValue': raw,
      };
    }

    final combinedKey = _key(_kLocalState, slot);
    final hasCombined = prefs.containsKey(combinedKey);
    var snapshotEntry = hasCombined
        ? const <String, dynamic>{'present': false}
        : rawEntry(_kSnapshot);
    var pendingOpsEntry = hasCombined
        ? const <String, dynamic>{'present': false}
        : rawEntry(_kPendingOps);
    Map<String, dynamic>? localStateEntry;

    if (hasCombined) {
      localStateEntry = rawEntry(_kLocalState);
      final raw = prefs.get(combinedKey);
      if (raw is String) {
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map<String, dynamic>) {
            if (decoded.containsKey('snapshot')) {
              snapshotEntry = {
                'present': true,
                'raw': decoded['snapshot'] is String
                    ? decoded['snapshot']
                    : jsonEncode(decoded['snapshot']),
              };
            }
            if (decoded.containsKey('pendingOps')) {
              pendingOpsEntry = {
                'present': true,
                'raw': decoded['pendingOps'] is String
                    ? decoded['pendingOps']
                    : jsonEncode(decoded['pendingOps']),
              };
            }
          }
        } catch (_) {
          // Preserve the verbatim raw payload in `localState` when truncated or corrupted.
        }
      }
    }

    return const JsonEncoder.withIndent('  ').convert({
      'format': 'duwu_local_recovery_v1',
      'exportedAt': (now ?? DateTime.now()).toUtc().toIso8601String(),
      'activeSlot': switch (slot) {
        null => 'default',
        true => 'a',
        false => 'b',
      },
      'snapshot': snapshotEntry,
      'pendingOps': pendingOpsEntry,
      'localState': ?localStateEntry,
    });
  }

  Future<DuwuSnapshot> loadSnapshot() async {
    final prefs = await _getPrefs();
    final slot = _readActiveSlot(prefs);
    final combinedKey = _key(_kLocalState, slot);
    final hasCombined = prefs.containsKey(combinedKey);
    final legacyKey = _key(_kSnapshot, slot);

    if (!hasCombined && !prefs.containsKey(legacyKey)) {
      final empty = createEmptySnapshot();
      await _writePref(
        prefs,
        legacyKey,
        jsonEncode(empty.toJson()),
        '未能初始化本机物品记录，请检查存储空间后重试。',
      );
      await _writePref(prefs, _kPurgedMockV2, true, '未能保存本机初始化标记，请检查存储空间后重试。');
      return empty;
    }

    late DuwuSnapshot snap;
    List<PendingSyncOp>? combinedOps;
    if (hasCombined) {
      final state = _decodeLocalState(prefs.get(combinedKey));
      snap = state.snapshot;
      combinedOps = state.pendingOps;
    } else {
      snap = _decodeSnapshot(prefs.get(legacyKey));
    }

    if ((prefs.containsKey(_kPurgedMockV2)
            ? prefs.get(_kPurgedMockV2)
            : false) !=
        true) {
      final realItems = snap.items
          .where((i) => !i.id.startsWith('seed_'))
          .toList();
      final realWishes = snap.wishes
          .where((w) => !w.id.startsWith('seed_'))
          .toList();
      if (realItems.length != snap.items.length ||
          realWishes.length != snap.wishes.length) {
        snap = DuwuSnapshot(
          items: realItems,
          wishes: realWishes,
          archivedWishes: snap.archivedWishes,
          savedAmount: realWishes.isEmpty ? 0 : snap.savedAmount,
          resistedCount: realWishes.isEmpty ? 0 : snap.resistedCount,
        );
        await _writePref(
          prefs,
          hasCombined ? combinedKey : legacyKey,
          hasCombined
              ? _encodeLocalState(snap, combinedOps!)
              : jsonEncode(snap.toJson()),
          '本机记录迁移写入失败，已保留原始数据，请检查剩余空间后重试。',
          kind: LocalStorageFailureKind.migrationWriteFailed,
        );
      }
      await _writePref(
        prefs,
        _kPurgedMockV2,
        true,
        '本机记录迁移标记写入失败，已保留原始数据，请检查剩余空间后重试。',
        kind: LocalStorageFailureKind.migrationWriteFailed,
      );
    }
    return snap;
  }

  /// Atomically commits both snapshot and pending sync queue into a single
  /// active-slot record so local disk state cannot split on write failure.
  Future<void> saveLocalData(
    DuwuSnapshot snapshot,
    List<PendingSyncOp> ops,
  ) async {
    final prefs = await _getPrefs();
    final slot = _readActiveSlot(prefs);
    final combinedKey = _key(_kLocalState, slot);
    await _saveRawKey(
      prefs,
      combinedKey,
      _encodeLocalState(snapshot, ops),
      '未能保存本机记录，请检查剩余空间',
    );
    await _cleanupLegacyDataKeys(prefs, slot);
  }

  Future<void> saveSnapshot(DuwuSnapshot snapshot) async {
    final prefs = await _getPrefs();
    final slot = _readActiveSlot(prefs);
    final combinedKey = _key(_kLocalState, slot);
    if (prefs.containsKey(combinedKey)) {
      final current = _decodeLocalState(prefs.get(combinedKey));
      await _saveRawKey(
        prefs,
        combinedKey,
        _encodeLocalState(snapshot, current.pendingOps),
        '未能保存物品记录，请检查剩余空间',
      );
      return;
    }
    await _saveRawKey(
      prefs,
      _key(_kSnapshot, slot),
      jsonEncode(snapshot.toJson()),
      '未能保存物品记录，请检查剩余空间',
    );
  }

  Future<List<PendingSyncOp>> loadPendingOps() async {
    final prefs = await _getPrefs();
    final slot = _readActiveSlot(prefs);
    final combinedKey = _key(_kLocalState, slot);
    if (prefs.containsKey(combinedKey)) {
      return _decodeLocalState(prefs.get(combinedKey)).pendingOps;
    }
    final key = _key(_kPendingOps, slot);
    return prefs.containsKey(key) ? _decodePendingOps(prefs.get(key)) : [];
  }

  Future<void> savePendingOps(List<PendingSyncOp> ops) async {
    final prefs = await _getPrefs();
    final slot = _readActiveSlot(prefs);
    final combinedKey = _key(_kLocalState, slot);
    if (prefs.containsKey(combinedKey)) {
      final current = _decodeLocalState(prefs.get(combinedKey));
      await _saveRawKey(
        prefs,
        combinedKey,
        _encodeLocalState(current.snapshot, ops),
        '未能保存待同步记录，请检查剩余空间',
      );
      return;
    }
    await _saveRawKey(
      prefs,
      _key(_kPendingOps, slot),
      jsonEncode(ops.map((e) => e.toJson()).toList()),
      '未能保存待同步记录，请检查剩余空间',
    );
  }

  Future<void> _saveRawKey(
    SharedPreferences prefs,
    String key,
    String value,
    String err,
  ) async {
    try {
      if (!await _prefWriter(prefs, key, value)) throw FileSystemException(err);
    } catch (e) {
      await _rollbackPrefs(prefs);
      if (e is FileSystemException) rethrow;
      throw FileSystemException(err);
    }
  }

  Future<void> _cleanupLegacyDataKeys(
    SharedPreferences prefs,
    bool? slot,
  ) async {
    try {
      for (final name in [_kSnapshot, _kPendingOps]) {
        final key = _key(name, slot);
        if (prefs.containsKey(key)) {
          await prefs.remove(key);
        }
      }
    } catch (_) {
      // Combined key takes precedence on read; leftover legacy keys are ignored.
    }
  }

  Future<List<String>> loadCustomCategories() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_kCustomCategories) ?? [];
  }

  Future<void> saveCustomCategories(List<String> categories) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_kCustomCategories, categories);
  }

  Future<ReminderSettings> loadReminderSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kReminderSettings);
    if (raw == null || raw.isEmpty) return const ReminderSettings();
    try {
      return ReminderSettings.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return const ReminderSettings();
    }
  }

  Future<void> saveReminderSettings(ReminderSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kReminderSettings, jsonEncode(settings.toJson()));
  }

  Future<WidgetPreferences> loadWidgetPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kWidgetPrefs);
    if (raw == null || raw.isEmpty) return const WidgetPreferences();
    try {
      return WidgetPreferences.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
    } catch (_) {
      return const WidgetPreferences();
    }
  }

  Future<void> saveWidgetPreferences(WidgetPreferences widgetPrefs) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kWidgetPrefs, jsonEncode(widgetPrefs.toJson()));
  }

  static String? _originFingerprint(String baseUrl) {
    final key = canonicalServerKey(baseUrl);
    return key == null || key.isEmpty
        ? null
        : sha256.convert(utf8.encode(key)).toString();
  }

  /// Compares a validated origin against the active slot's SHA-256 fingerprint,
  /// failing closed when the slot or fingerprint is missing or invalid.
  Future<bool> matchesActiveServerFingerprint(String validatedOrigin) async {
    final expected = _originFingerprint(validatedOrigin);
    if (expected == null) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      final slot = prefs.get(_activeSlot);
      if (slot is! bool) return false;
      final saved = prefs.get(_key(_kServerFingerprint, slot));
      return saved is String && saved == expected;
    } catch (_) {
      return false;
    }
  }

  Future<ServerConfig> loadServerConfig() async {
    _lastServerConfigError = null;
    final prefs = await SharedPreferences.getInstance();
    final rawSlot = prefs.get(_activeSlot);
    if (rawSlot != null && rawSlot is! bool) {
      _lastServerConfigError = '暂时无法读取服务器凭证。已保留本机记录，请解锁设备后重启应用。';
      return const ServerConfig();
    }
    final slot = rawSlot as bool?;
    if (slot != null) {
      try {
        final raw = await _secureStore.read(_key(secureServerConfigKey, slot));
        final record = jsonDecode(raw!) as Map<String, dynamic>;
        if (record['v'] != 1) throw const FormatException();
        final config = ServerConfig(
          baseUrl: record['baseUrl'] as String,
          apiToken: record['apiToken'] as String,
          allowInsecureLanHttp: record['allowInsecureLanHttp'] as bool,
        );
        await _clearLegacyPrefs(prefs);
        return config;
      } catch (_) {
        _lastServerConfigError = '暂时无法读取服务器凭证。已保留本机记录，请解锁设备后重启应用。';
        return const ServerConfig();
      }
    }
    final legacy = ServerConfig(
      baseUrl: (prefs.getString(_kServerUrl) ?? '').trim(),
      apiToken: (prefs.getString(_kApiToken) ?? '').trim(),
      allowInsecureLanHttp: prefs.getBool(_kAllowInsecureLanHttp) ?? false,
    );
    if (legacy.baseUrl.isEmpty && legacy.apiToken.isEmpty) {
      return const ServerConfig();
    }
    try {
      await saveServerConfig(legacy);
    } catch (_) {
      _lastServerConfigError = '凭证迁移暂未完成。原配置已保留，下次启动会自动重试。';
    }
    return legacy;
  }

  Future<void> saveServerConfig(ServerConfig config) =>
      _commitServerState(config);

  Future<void> saveServerBinding(
    ServerConfig config,
    DuwuSnapshot snapshot,
    List<PendingSyncOp> operations,
  ) => _commitServerState(
    config,
    localState: _encodeLocalState(snapshot, operations),
  );

  Future<void> _commitServerState(
    ServerConfig config, {
    String? localState,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final rawSlot = prefs.get(_activeSlot);
    if (rawSlot != null && rawSlot is! bool) {
      throw const SecureStorageException('未能安全保存服务器配置。请检查设备存储后重试。');
    }
    final current = rawSlot as bool?;
    final next = current != true;
    final unbound =
        config.baseUrl.trim().isEmpty && config.apiToken.trim().isEmpty;
    if (unbound && current == null && localState == null) {
      await _clearLegacyPrefs(prefs);
      return;
    }
    final fingerprint = unbound ? null : _originFingerprint(config.baseUrl);
    final record = jsonEncode({
      'v': 1,
      'baseUrl': config.baseUrl.trim(),
      'apiToken': config.apiToken.trim(),
      'allowInsecureLanHttp': !unbound && config.allowInsecureLanHttp,
    });

    Future<void> stageString(String name, String? value) async {
      final key = _key(name, next);
      if (value == null) {
        if (prefs.containsKey(key) && !await prefs.remove(key)) {
          throw const FileSystemException();
        }
        return;
      }
      if (!await _prefWriter(prefs, key, value)) {
        throw const FileSystemException();
      }
    }

    try {
      final key = _key(secureServerConfigKey, next);
      await _secureStore.write(key, record);
      if (await _secureStore.read(key) != record) {
        throw const FormatException();
      }
      if (localState != null) {
        await stageString(_kLocalState, localState);
        await stageString(_kSnapshot, null);
        await stageString(_kPendingOps, null);
      } else if (prefs.containsKey(_key(_kLocalState, current))) {
        await stageString(
          _kLocalState,
          prefs.getString(_key(_kLocalState, current)),
        );
        await stageString(_kSnapshot, null);
        await stageString(_kPendingOps, null);
      } else {
        await stageString(_kLocalState, null);
        await stageString(
          _kSnapshot,
          prefs.getString(_key(_kSnapshot, current)),
        );
        await stageString(
          _kPendingOps,
          prefs.getString(_key(_kPendingOps, current)),
        );
      }
      final fpKey = _key(_kServerFingerprint, next);
      final fpOk = fingerprint == null
          ? (!prefs.containsKey(fpKey) || await prefs.remove(fpKey))
          : await _prefWriter(prefs, fpKey, fingerprint);
      if (!fpOk) throw const FileSystemException();
      if (!await _prefWriter(prefs, _activeSlot, next)) {
        throw const FileSystemException();
      }
    } catch (_) {
      // SharedPreferences updates its in-memory cache before the native write.
      await prefs.reload();
      throw const SecureStorageException('未能安全保存服务器配置。请检查设备存储后重试。');
    }
    _lastServerConfigError = null;
    await _clearLegacyPrefs(prefs);
    try {
      await prefs.remove(_key(_kLocalState, current));
      await prefs.remove(_key(_kSnapshot, current));
      await prefs.remove(_key(_kPendingOps, current));
      await prefs.remove(_key(_kServerFingerprint, current));
      if (current != null) {
        await _secureStore.delete(_key(secureServerConfigKey, current));
      }
    } catch (_) {
      // The inactive slot is never read and is replaced before its next use.
    }
  }

  Future<void> _clearLegacyPrefs(SharedPreferences prefs) async {
    try {
      for (final key in [_kApiToken, _kServerUrl, _kAllowInsecureLanHttp]) {
        if (prefs.containsKey(key) && !await prefs.remove(key)) {
          throw const FileSystemException();
        }
      }
    } catch (_) {
      _lastServerConfigError = '旧配置清理暂未完成，下次启动会自动重试。';
    }
  }

  Future<String> loadThemeMode() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_kThemeMode);
    if (saved == 'light' || saved == 'dark' || saved == 'system') {
      return saved!;
    }
    if (prefs.containsKey(_kDarkMode)) {
      return (prefs.getBool(_kDarkMode) ?? false) ? 'dark' : 'light';
    }
    return 'system';
  }

  Future<void> saveThemeMode(String mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kThemeMode, mode);
    if (mode == 'dark' || mode == 'light') {
      await prefs.setBool(_kDarkMode, mode == 'dark');
    }
  }

  DuwuSnapshot createEmptySnapshot() {
    return const DuwuSnapshot(
      items: <AssetItem>[],
      wishes: <WishItem>[],
      archivedWishes: <WishItem>[],
      savedAmount: 0,
      resistedCount: 0,
    );
  }
}
