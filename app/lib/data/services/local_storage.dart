import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/models/item.dart';
import '../../domain/models/wish.dart';
import 'api_client.dart';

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
      payload: Map<String, dynamic>.from(
        json['payload'] as Map? ?? const {},
      ),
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

class LocalStorageService {
  static const _kSnapshot = 'duwu_snapshot_v1';
  static const _kPurgedMockV2 = 'duwu_purged_mock_v2';
  static const _kServerUrl = 'duwu_server_url';
  static const _kApiToken = 'duwu_api_token';
  static const _kDarkMode = 'duwu_dark_mode';
  static const _kThemeMode = 'duwu_theme_mode';
  static const _kPendingOps = 'duwu_pending_ops_v1';
  static const _kCustomCategories = 'duwu_custom_categories_v1';
  static const _kReminderSettings = 'duwu_reminder_settings_v1';
  static const _kWidgetPrefs = 'duwu_widget_prefs_v1';

  Future<DuwuSnapshot> loadSnapshot() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kSnapshot);
    final purgedMock = prefs.getBool(_kPurgedMockV2) ?? false;

    if (raw != null && raw.isNotEmpty) {
      try {
        var snap = DuwuSnapshot.fromJson(jsonDecode(raw) as Map<String, dynamic>);
        if (!purgedMock) {
          final realItems =
              snap.items.where((i) => !i.id.startsWith('seed_')).toList();
          final realWishes =
              snap.wishes.where((w) => !w.id.startsWith('seed_')).toList();
          final hadMock = realItems.length != snap.items.length ||
              realWishes.length != snap.wishes.length;
          snap = DuwuSnapshot(
            items: realItems,
            wishes: realWishes,
            archivedWishes: snap.archivedWishes,
            savedAmount: hadMock && realWishes.isEmpty ? 0 : snap.savedAmount,
            resistedCount: hadMock && realWishes.isEmpty ? 0 : snap.resistedCount,
          );
          await saveSnapshot(snap);
          await prefs.setBool(_kPurgedMockV2, true);
        }
        return snap;
      } catch (_) {}
    }

    await prefs.setBool(_kPurgedMockV2, true);
    const empty = DuwuSnapshot(
      items: [],
      wishes: [],
      archivedWishes: [],
      savedAmount: 0,
      resistedCount: 0,
    );
    await saveSnapshot(empty);
    return empty;
  }

  Future<void> saveSnapshot(DuwuSnapshot snapshot) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kSnapshot, jsonEncode(snapshot.toJson()));
  }

  Future<List<PendingSyncOp>> loadPendingOps() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kPendingOps);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .whereType<Map<String, dynamic>>()
          .map(PendingSyncOp.fromJson)
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> savePendingOps(List<PendingSyncOp> ops) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _kPendingOps,
      jsonEncode(ops.map((e) => e.toJson()).toList()),
    );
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
      return ReminderSettings.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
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

  Future<ServerConfig> loadServerConfig() async {
    final prefs = await SharedPreferences.getInstance();
    return ServerConfig(
      baseUrl: prefs.getString(_kServerUrl) ?? '',
      apiToken: prefs.getString(_kApiToken) ?? '',
    );
  }

  Future<void> saveServerConfig(ServerConfig config) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kServerUrl, config.baseUrl.trim());
    await prefs.setString(_kApiToken, config.apiToken.trim());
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
