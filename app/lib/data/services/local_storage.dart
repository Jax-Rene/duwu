import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/models/item.dart';
import '../../domain/models/wish.dart';
import 'api_client.dart';

class LocalStorageService {
  static const _kSnapshot = 'guiwu_snapshot_v1';
  static const _kPurgedMockV2 = 'guiwu_purged_mock_v2';
  static const _kServerUrl = 'guiwu_server_url';
  static const _kApiToken = 'guiwu_api_token';
  static const _kDarkMode = 'guiwu_dark_mode';

  Future<GuiwuSnapshot> loadSnapshot() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kSnapshot);
    final purgedMock = prefs.getBool(_kPurgedMockV2) ?? false;

    if (raw != null && raw.isNotEmpty) {
      try {
        var snap = GuiwuSnapshot.fromJson(jsonDecode(raw) as Map<String, dynamic>);
        // Automatically strip legacy built-in demo/mock seed_* records once on upgrade
        if (!purgedMock) {
          final realItems =
              snap.items.where((i) => !i.id.startsWith('seed_')).toList();
          final realWishes =
              snap.wishes.where((w) => !w.id.startsWith('seed_')).toList();
          final hadMock = realItems.length != snap.items.length ||
              realWishes.length != snap.wishes.length;
          snap = GuiwuSnapshot(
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
    const empty = GuiwuSnapshot(
      items: [],
      wishes: [],
      savedAmount: 0,
      resistedCount: 0,
    );
    await saveSnapshot(empty);
    return empty;
  }

  Future<void> saveSnapshot(GuiwuSnapshot snapshot) async {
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

  Future<bool> loadDarkMode() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_kDarkMode) ?? false;
  }

  Future<void> saveDarkMode(bool isDark) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kDarkMode, isDark);
  }

  GuiwuSnapshot createEmptySnapshot() {
    return const GuiwuSnapshot(
      items: <AssetItem>[],
      wishes: <WishItem>[],
      savedAmount: 0,
      resistedCount: 0,
    );
  }
}
