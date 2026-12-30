import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

/// Persistent app-private disk cache for remote item/wish images.
///
/// Cache keys hash `(scopeKey, url)` with SHA-256 so raw API tokens or server
/// URLs never appear in filenames, and private caches are strictly isolated per
/// authenticated `(origin, token)` scope.
class RemoteImageDiskCache {
  RemoteImageDiskCache({
    Future<Directory> Function()? baseDirProvider,
    this.subDirName = 'duwu_img_cache',
    this.maxBytes = 80 * 1024 * 1024,
    this.maxFiles = 400,
    this.maxEntryBytes = 16 * 1024 * 1024,
  }) : _baseDirProvider = baseDirProvider ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _baseDirProvider;
  final String subDirName;
  final int maxBytes;
  final int maxFiles;
  final int maxEntryBytes;

  bool _pruning = false;
  Future<Directory?>? _baseDirFuture;

  /// Builds an opaque scope key isolating private server caches without exposing secrets.
  static String buildScopeKey({
    required bool authed,
    required String canonicalOrigin,
    required String apiToken,
  }) {
    if (!authed) return 'pub';
    final digest = sha256.convert(utf8.encode('$canonicalOrigin\n$apiToken'));
    return 'auth_$digest';
  }

  /// Computes a safe, deterministic filename for `(scopeKey, url)`.
  String cacheFilename(String scopeKey, String url) {
    final digest = sha256.convert(utf8.encode('$scopeKey\n$url'));
    return 'img_$digest.bin';
  }

  Future<Directory?> _resolveCacheDir({bool create = false}) async {
    try {
      final base = await (_baseDirFuture ??= _baseDirProvider().then<Directory?>(
        (d) => d,
        onError: (_) => null,
      ));
      if (base == null) return null;
      final dir = Directory('${base.path}${Platform.pathSeparator}$subDirName');
      if (create && !await dir.exists()) {
        await dir.create(recursive: true);
      }
      return dir;
    } catch (_) {
      // Safe no-op in headless widget tests or when storage is unavailable.
      return null;
    }
  }

  Future<Uint8List?> read({
    required String scopeKey,
    required String url,
  }) async {
    final dir = await _resolveCacheDir();
    if (dir == null) return null;
    final file = File(
      '${dir.path}${Platform.pathSeparator}${cacheFilename(scopeKey, url)}',
    );
    try {
      final stat = await file.stat();
      if (stat.type != FileSystemEntityType.file ||
          stat.size <= 0 ||
          stat.size > maxEntryBytes) {
        return null;
      }
      return await file.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  Future<void> write({
    required String scopeKey,
    required String url,
    required Uint8List bytes,
  }) async {
    if (bytes.isEmpty || bytes.length > maxEntryBytes) return;
    final dir = await _resolveCacheDir(create: true);
    if (dir == null) return;
    final name = cacheFilename(scopeKey, url);
    final sep = Platform.pathSeparator;
    final target = File('${dir.path}$sep$name');
    final tmp = File(
      '${dir.path}$sep.tmp_${DateTime.now().microsecondsSinceEpoch}_$name',
    );
    try {
      await tmp.writeAsBytes(bytes, flush: false);
      await tmp.rename(target.path);
    } catch (_) {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      return;
    }
    await _pruneIfNeeded(dir);
  }

  Future<void> evict({
    required String scopeKey,
    required String url,
  }) async {
    final dir = await _resolveCacheDir();
    if (dir == null) return;
    final file = File(
      '${dir.path}${Platform.pathSeparator}${cacheFilename(scopeKey, url)}',
    );
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  Future<void> clearAll() async {
    final dir = await _resolveCacheDir();
    if (dir == null) return;
    try {
      await for (final entity in dir.list(followLinks: false)) {
        try {
          if (entity is File) await entity.delete();
        } catch (_) {}
      }
    } catch (_) {}
  }

  Future<void> _pruneIfNeeded(Directory dir) async {
    if (_pruning) return;
    _pruning = true;
    try {
      final entries = <({File file, int size, DateTime modified})>[];
      var totalBytes = 0;
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.path.split(Platform.pathSeparator).last;
        if (name.startsWith('.')) continue;
        final stat = await entity.stat();
        if (stat.type != FileSystemEntityType.file) continue;
        entries.add((file: entity, size: stat.size, modified: stat.modified));
        totalBytes += stat.size;
      }
      if (entries.length <= maxFiles && totalBytes <= maxBytes) return;

      entries.sort((a, b) => a.modified.compareTo(b.modified));
      var count = entries.length;
      for (final entry in entries) {
        if (count <= maxFiles && totalBytes <= maxBytes) break;
        try {
          await entry.file.delete();
          count--;
          totalBytes -= entry.size;
        } catch (_) {}
      }
    } catch (_) {
    } finally {
      _pruning = false;
    }
  }
}
