import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

const kDefaultUpdateServer = 'https://guiwu.jaxrene.dev';
const kFallbackAppVersion = '0.3.0';

class AppReleaseAsset {
  const AppReleaseAsset({
    required this.name,
    required this.size,
    required this.downloadUrl,
    this.fallbackUrl = '',
  });

  final String name;
  final int size;
  final String downloadUrl;
  final String fallbackUrl;
}

class AppUpdateInfo {
  const AppUpdateInfo({
    required this.version,
    required this.tagName,
    required this.title,
    required this.notes,
    required this.asset,
  });

  final String version;
  final String tagName;
  final String title;
  final String notes;
  final AppReleaseAsset asset;

  String get formattedSize {
    if (asset.size <= 0) return '';
    final mb = asset.size / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }
}

class AppMeta {
  const AppMeta({
    required this.version,
    required this.abi,
    required this.updatesDir,
  });

  final String version;
  final String abi;
  final String updatesDir;
}

/// Pure semantic version comparison (`0.2.1` > `0.2.0`).
bool isNewerSemver(String remoteRaw, String localRaw) {
  List<int> parse(String s) {
    final clean = s.trim().replaceFirst(RegExp(r'^[vV]'), '').split(RegExp(r'[-+]')).first;
    return clean
        .split('.')
        .map((p) => int.tryParse(p.trim()) ?? 0)
        .toList();
  }

  final r = parse(remoteRaw);
  final l = parse(localRaw);
  final len = r.length > l.length ? r.length : l.length;
  for (var i = 0; i < len; i++) {
    final rv = i < r.length ? r[i] : 0;
    final lv = i < l.length ? l[i] : 0;
    if (rv > lv) return true;
    if (rv < lv) return false;
  }
  return false;
}

class UpdateService {
  UpdateService({http.Client? client}) : _client = client ?? http.Client();

  static const _channel = MethodChannel('com.guiwu.app/installer');
  static const _kSkippedVersion = 'guiwu_skipped_version';

  final http.Client _client;

  Future<AppMeta> getAppMeta() async {
    if (!kIsWeb && Platform.isAndroid) {
      try {
        final raw = await _channel.invokeMapMethod<String, dynamic>('getAppMeta');
        if (raw != null) {
          return AppMeta(
            version: (raw['version'] as String?)?.isNotEmpty == true
                ? raw['version'] as String
                : kFallbackAppVersion,
            abi: raw['abi'] as String? ?? '',
            updatesDir: raw['updatesDir'] as String? ?? Directory.systemTemp.path,
          );
        }
      } catch (_) {}
    }
    return AppMeta(
      version: kFallbackAppVersion,
      abi: '',
      updatesDir: Directory.systemTemp.path,
    );
  }

  Future<String?> getSkippedVersion() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_kSkippedVersion);
  }

  Future<void> skipVersion(String version) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kSkippedVersion, version);
  }

  /// Checks self-hosted accelerator proxy first, falling back to GitHub Releases API.
  Future<AppUpdateInfo?> checkForUpdate({
    String configuredServerUrl = '',
    bool ignoreSkipped = false,
  }) async {
    final meta = await getAppMeta();
    final skipped = ignoreSkipped ? null : await getSkippedVersion();

    final base = configuredServerUrl.trim().isNotEmpty
        ? configuredServerUrl.trim().replaceAll(RegExp(r'/+$'), '')
        : kDefaultUpdateServer;

    AppUpdateInfo? remote = await _fetchFromGuiwuProxy(base, meta.abi);
    remote ??= await _fetchFromGitHubDirect(meta.abi);

    if (remote == null) return null;
    if (!isNewerSemver(remote.version, meta.version)) return null;
    if (!ignoreSkipped && skipped == remote.version) return null;
    return remote;
  }

  Future<AppUpdateInfo?> _fetchFromGuiwuProxy(String base, String abi) async {
    try {
      final res = await _client
          .get(Uri.parse('$base/app-update/latest'))
          .timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) return null;
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      final rawAssets = (body['assets'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList();
      if (rawAssets.isEmpty) return null;

      final chosen = _pickBestAsset(rawAssets, abi, isProxy: true, base: base);
      final tag = body['tagName'] as String? ?? '';
      final ver = (body['version'] as String?)?.isNotEmpty == true
          ? body['version'] as String
          : tag.replaceFirst(RegExp(r'^[vV]'), '');
      return AppUpdateInfo(
        version: ver,
        tagName: tag,
        title: (body['title'] as String?)?.isNotEmpty == true
            ? body['title'] as String
            : '归物 v$ver',
        notes: (body['notes'] as String?)?.trim() ?? '',
        asset: chosen,
      );
    } catch (_) {
      return null;
    }
  }

  Future<AppUpdateInfo?> _fetchFromGitHubDirect(String abi) async {
    try {
      final res = await _client
          .get(
            Uri.parse('https://api.github.com/repos/Jax-Rene/guiwu/releases/latest'),
            headers: const {
              'Accept': 'application/vnd.github+json',
              'User-Agent': 'guiwu-flutter-app',
            },
          )
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return null;
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      final rawAssets = (body['assets'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .where((a) => (a['name'] as String? ?? '').toLowerCase().endsWith('.apk'))
          .toList();
      if (rawAssets.isEmpty) return null;

      final chosen = _pickBestAsset(rawAssets, abi, isProxy: false, base: '');
      final tag = body['tag_name'] as String? ?? '';
      final ver = tag.replaceFirst(RegExp(r'^[vV]'), '');
      return AppUpdateInfo(
        version: ver,
        tagName: tag,
        title: (body['name'] as String?)?.isNotEmpty == true
            ? body['name'] as String
            : '归物 $tag',
        notes: (body['body'] as String?)?.trim() ?? '',
        asset: chosen,
      );
    } catch (_) {
      return null;
    }
  }

  AppReleaseAsset _pickBestAsset(
    List<Map<String, dynamic>> rawAssets,
    String abi, {
    required bool isProxy,
    required String base,
  }) {
    Map<String, dynamic> selected = rawAssets.first;
    final preferArm64 = abi.isEmpty || abi.contains('arm64');
    if (preferArm64) {
      for (final a in rawAssets) {
        final name = (a['name'] as String? ?? '').toLowerCase();
        if (name.contains('arm64')) {
          selected = a;
          break;
        }
      }
    } else {
      for (final a in rawAssets) {
        final name = (a['name'] as String? ?? '').toLowerCase();
        if (!name.contains('arm64')) {
          selected = a;
          break;
        }
      }
    }

    final name = selected['name'] as String? ?? 'guiwu-update.apk';
    final size = (selected['size'] as num?)?.toInt() ?? 0;
    if (isProxy) {
      final proxyPath = selected['proxyPath'] as String? ?? '';
      final direct = selected['directUrl'] as String? ?? '';
      return AppReleaseAsset(
        name: name,
        size: size,
        downloadUrl: proxyPath.isNotEmpty ? '$base$proxyPath' : direct,
        fallbackUrl: direct,
      );
    } else {
      final direct = selected['browser_download_url'] as String? ?? '';
      return AppReleaseAsset(
        name: name,
        size: size,
        downloadUrl: direct,
      );
    }
  }

  /// Downloads APK with progress callbacks and returns saved local file path.
  Future<String> downloadApk(
    AppReleaseAsset asset, {
    required void Function(int received, int total) onProgress,
  }) async {
    final meta = await getAppMeta();
    final targetPath = '${meta.updatesDir}/${asset.name}';
    final partFile = File('$targetPath.part');
    final finalFile = File(targetPath);

    // Reuse cached intact APK if already downloaded completely
    if (finalFile.existsSync() &&
        asset.size > 0 &&
        finalFile.lengthSync() == asset.size) {
      onProgress(asset.size, asset.size);
      return finalFile.path;
    }

    try {
      await _streamToFile(asset.downloadUrl, partFile, asset.size, onProgress);
    } catch (_) {
      if (asset.fallbackUrl.isNotEmpty && asset.fallbackUrl != asset.downloadUrl) {
        await _streamToFile(asset.fallbackUrl, partFile, asset.size, onProgress);
      } else {
        rethrow;
      }
    }

    if (finalFile.existsSync()) {
      await finalFile.delete();
    }
    await partFile.rename(finalFile.path);
    return finalFile.path;
  }

  Future<void> _streamToFile(
    String url,
    File dst,
    int expectedSize,
    void Function(int received, int total) onProgress,
  ) async {
    final req = http.Request('GET', Uri.parse(url));
    req.headers['User-Agent'] = 'guiwu-flutter-updater';
    final res = await _client.send(req).timeout(const Duration(seconds: 20));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw HttpException('Download failed with HTTP ${res.statusCode}');
    }
    final total = (res.contentLength != null && res.contentLength! > 0)
        ? res.contentLength!
        : expectedSize;
    final sink = dst.openWrite();
    var received = 0;
    try {
      await for (final chunk in res.stream) {
        sink.add(chunk);
        received += chunk.length;
        onProgress(received, total);
      }
    } finally {
      await sink.close();
    }
  }

  /// Launches Android's system Package Installer.
  /// Returns `'LAUNCHED'`, `'NEED_PERMISSION'`, or `'UNSUPPORTED'`.
  Future<String> installApk(String filePath) async {
    if (kIsWeb || !Platform.isAndroid) return 'UNSUPPORTED';
    final res = await _channel.invokeMethod<String>(
      'installApk',
      {'path': filePath},
    );
    return res ?? 'LAUNCHED';
  }
}
