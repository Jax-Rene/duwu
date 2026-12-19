import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/models/item.dart';
import '../../domain/models/wish.dart';
import 'api_client.dart';

class LocalStorageService {
  static const _kSnapshot = 'duwu_snapshot_v1';
  static const _kPurgedMockV2 = 'duwu_purged_mock_v2';
  static const _kServerUrl = 'duwu_server_url';
  static const _kApiToken = 'duwu_api_token';
  static const _kDarkMode = 'duwu_dark_mode';
  static const _kThemeMode = 'duwu_theme_mode';

  Future<DuwuSnapshot> loadSnapshot() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kSnapshot);
    final purgedMock = prefs.getBool(_kPurgedMockV2) ?? false;

    if (raw != null && raw.isNotEmpty) {
      try {
        var snap = DuwuSnapshot.fromJson(jsonDecode(raw) as Map<String, dynamic>);
        // Automatically strip legacy built-in demo/mock seed_* records once on upgrade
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
      savedAmount: 0,
      resistedCount: 0,
    );
  }
}
