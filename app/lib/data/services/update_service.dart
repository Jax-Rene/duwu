import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'server_bind_policy.dart';

const kDefaultUpdateServer = 'https://duwu.jaxrene.dev';
const kFallbackAppVersion = '0.8.15';
const kMaxApkBytes = 256 * 1024 * 1024;
const kOfficialGitHubRepo = 'Jax-Rene/duwu';

const _kMaxMetadataBytes = 1024 * 1024;
const _kMaxRedirects = 5;
const _kRedirectStatuses = {301, 302, 303, 307, 308};
const _kGitHubCdnHosts = {
  'objects.githubusercontent.com',
  'release-assets.githubusercontent.com',
  'github-releases.githubusercontent.com',
  'github-production-release-asset-2e65be.s3.amazonaws.com',
};

final _reValidTag = RegExp(r'^v[0-9]+\.[0-9]+\.[0-9]+(?:-[A-Za-z0-9.]+)?$');
final _reValidApkFileName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*\.apk$');
final _reSha256Hex = RegExp(r'^[0-9a-fA-F]{64}$');

/// Validates a GitHub release tag (e.g. `v0.8.7` or `v0.8.7-rc.1`).
bool isValidReleaseTag(String tag) =>
    tag.isNotEmpty &&
    tag.length <= 64 &&
    !tag.contains('..') &&
    _reValidTag.hasMatch(tag);

/// Validates a safe flat APK filename with no path separators or traversal.
bool isValidApkFileName(String name) =>
    name.length >= 5 &&
    name.length <= 128 &&
    !name.contains('..') &&
    _reValidApkFileName.hasMatch(name);

enum UpdateErrorCode {
  invalidMetadata,
  invalidUrl,
  invalidFileName,
  unsafePath,
  networkError,
  httpError,
  sizeMismatch,
  sizeLimitExceeded,
  emptyDownload,
  truncatedDownload,
  integrityMismatch,
  timeout,
}

class UpdateException implements Exception {
  const UpdateException(this.code, this.message);
  final UpdateErrorCode code;
  final String message;

  @override
  String toString() => 'UpdateException(${code.name}): $message';
}

class AppReleaseAsset {
  const AppReleaseAsset({
    required this.name,
    required this.size,
    required this.downloadUrl,
    this.fallbackUrl = '',
    this.sha256,
  });

  final String name;
  final int size;
  final String downloadUrl;
  final String fallbackUrl;
  final String? sha256;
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

  String get formattedSize => asset.size <= 0
      ? ''
      : '${(asset.size / (1024 * 1024)).toStringAsFixed(1)} MB';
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
  List<int> parse(String s) => s
      .trim()
      .replaceFirst(RegExp(r'^[vV]'), '')
      .split(RegExp(r'[-+]'))
      .first
      .split('.')
      .map((p) => int.tryParse(p.trim()) ?? 0)
      .toList();
  final r = parse(remoteRaw);
  final l = parse(localRaw);
  for (var i = 0; i < (r.length > l.length ? r.length : l.length); i++) {
    final rv = i < r.length ? r[i] : 0;
    final lv = i < l.length ? l[i] : 0;
    if (rv != lv) return rv > lv;
  }
  return false;
}

class UpdateService {
  UpdateService({
    http.Client? client,
    this._appMetaProvider,
    this._requestTimeout = const Duration(seconds: 20),
    this._streamIdleTimeout = const Duration(seconds: 20),
    this._totalDownloadTimeout = const Duration(minutes: 10),
  }) : _client = client ?? http.Client();

  static const _channel = MethodChannel('com.duwu.app/installer');
  static const _kSkippedVersion = 'duwu_skipped_version';

  final http.Client _client;
  final Future<AppMeta> Function()? _appMetaProvider;
  final Duration _requestTimeout;
  final Duration _streamIdleTimeout;
  final Duration _totalDownloadTimeout;
  int _tempSeq = 0;

  Future<AppMeta> getAppMeta() async {
    if (_appMetaProvider != null) return _appMetaProvider();
    if (!kIsWeb && Platform.isAndroid) {
      try {
        final raw = await _channel.invokeMapMethod<String, dynamic>(
          'getAppMeta',
        );
        if (raw != null) {
          final v = raw['version'] as String?;
          return AppMeta(
            version: (v != null && v.isNotEmpty) ? v : kFallbackAppVersion,
            abi: raw['abi'] as String? ?? '',
            updatesDir:
                raw['updatesDir'] as String? ?? Directory.systemTemp.path,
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

  Future<String?> getSkippedVersion() async =>
      (await SharedPreferences.getInstance()).getString(_kSkippedVersion);

  Future<void> skipVersion(String version) async =>
      (await SharedPreferences.getInstance()).setString(
        _kSkippedVersion,
        version,
      );

  /// Checks the authorized self-hosted proxy (or default trusted update server)
  /// first, then falls back to GitHub Releases.
  Future<AppUpdateInfo?> checkForUpdate({
    String configuredServerUrl = '',
    bool allowInsecureLanHttp = false,
    bool ignoreSkipped = false,
  }) async {
    final meta = await getAppMeta();
    final skipped = ignoreSkipped ? null : await getSkippedVersion();
    final baseUri =
        _parseServerBaseUri(
          configuredServerUrl,
          allowInsecureLanHttp: allowInsecureLanHttp,
        ) ??
        _parseServerBaseUri(kDefaultUpdateServer);

    final remote =
        (baseUri != null
            ? await _fetchRelease(
                baseUri.replace(path: '${baseUri.path}/app-update/latest'),
                meta.abi,
                const Duration(seconds: 6),
                proxyBase: baseUri,
              )
            : null) ??
        await _fetchRelease(
          Uri.parse(
            'https://api.github.com/repos/$kOfficialGitHubRepo/releases/latest',
          ),
          meta.abi,
          const Duration(seconds: 8),
          headers: const {
            'Accept': 'application/vnd.github+json',
            'User-Agent': 'duwu-flutter-app',
          },
        );

    if (remote == null || !isNewerSemver(remote.version, meta.version)) {
      return null;
    }
    return (!ignoreSkipped && skipped == remote.version) ? null : remote;
  }

  /// Downloads APK into the cache root and atomically commits after full verification.
  Future<String> downloadApk(
    AppReleaseAsset asset, {
    required void Function(int received, int total) onProgress,
    bool forceRefresh = false,
  }) async {
    if (!isValidApkFileName(asset.name)) {
      throw const UpdateException(
        UpdateErrorCode.invalidFileName,
        'Invalid APK filename',
      );
    }
    if (asset.size <= 0 || asset.size > kMaxApkBytes) {
      throw const UpdateException(
        UpdateErrorCode.sizeLimitExceeded,
        'Invalid APK size',
      );
    }
    final parsedDigest = _parseDigest(asset.sha256);
    if (!parsedDigest.valid) {
      throw const UpdateException(
        UpdateErrorCode.invalidMetadata,
        'Invalid SHA-256 digest',
      );
    }
    final expectedSha256 = parsedDigest.value;

    final downloadUri = Uri.tryParse(asset.downloadUrl);
    if (downloadUri == null ||
        (!_isGitHubReleaseUri(downloadUri, asset.name) &&
            !_isProxyDownloadUri(downloadUri, asset.name))) {
      throw const UpdateException(
        UpdateErrorCode.invalidUrl,
        'Disallowed download URL',
      );
    }
    final hasFallback =
        asset.fallbackUrl.isNotEmpty && asset.fallbackUrl != asset.downloadUrl;
    final fallbackUri = hasFallback ? Uri.tryParse(asset.fallbackUrl) : null;
    if (hasFallback &&
        (fallbackUri == null ||
            !_isGitHubReleaseUri(fallbackUri, asset.name))) {
      throw const UpdateException(
        UpdateErrorCode.invalidUrl,
        'Disallowed fallback URL',
      );
    }

    final meta = await getAppMeta();
    final rootPath = await _resolveUpdatesRoot(meta.updatesDir);
    final targetPath = _safeChildPath(rootPath, asset.name);
    final targetType = _assertRegularTargetOrAbsent(targetPath);
    final finalFile = File(targetPath);

    // Reuse cached APK only when a cryptographic digest is present and verified.
    if (!forceRefresh &&
        expectedSha256 != null &&
        targetType == FileSystemEntityType.file) {
      if (await finalFile.length() == asset.size &&
          (await sha256.bind(finalFile.openRead()).first)
                  .toString()
                  .toLowerCase() ==
              expectedSha256 &&
          FileSystemEntity.typeSync(targetPath, followLinks: false) ==
              FileSystemEntityType.file) {
        onProgress(asset.size, asset.size);
        return finalFile.path;
      }
    }

    Future<void> downloadOnce(Uri uri) async {
      final partFile = await _createUniquePartFile(rootPath, asset.name);
      var committed = false;
      try {
        await _streamToFile(uri, partFile, asset, expectedSha256, onProgress);
        _assertRegularTargetOrAbsent(targetPath);
        await partFile.rename(targetPath);
        committed = true;
      } finally {
        if (!committed) await _deleteIfRegularFile(partFile);
      }
    }

    try {
      await downloadOnce(downloadUri);
    } catch (e) {
      if (!hasFallback ||
          (e is UpdateException && e.code == UpdateErrorCode.unsafePath)) {
        rethrow;
      }
      onProgress(0, asset.size);
      await downloadOnce(fallbackUri!);
    }
    return finalFile.path;
  }

  /// Launches Android's system Package Installer (`LAUNCHED`, `NEED_PERMISSION`, or `UNSUPPORTED`).
  Future<String> installApk(String filePath) async {
    if (kIsWeb || !Platform.isAndroid) return 'UNSUPPORTED';
    return await _channel.invokeMethod<String>('installApk', {
          'path': filePath,
        }) ??
        'LAUNCHED';
  }

  Future<AppUpdateInfo?> _fetchRelease(
    Uri uri,
    String abi,
    Duration timeout, {
    Uri? proxyBase,
    Map<String, String> headers = const {},
  }) async {
    try {
      final deadline = DateTime.now().add(timeout);
      final res = await _sendWithRedirects(uri, deadline, timeout, headers, (
        current,
        next,
      ) {
        if (next.userInfo.isNotEmpty) return null;
        if (proxyBase != null) {
          return _isSameOrUpgradedOrigin(current, next) ? next : null;
        }
        return (next.scheme == 'https' &&
                next.host.toLowerCase() == 'api.github.com' &&
                (!next.hasPort || next.port == 443))
            ? next
            : null;
      });
      if (res.contentLength != null &&
          res.contentLength! > _kMaxMetadataBytes) {
        await _cancelStream(res.stream);
        return null;
      }
      final bytes = <int>[];
      await _consumeStream(
        res.stream,
        deadline,
        timeout,
        _kMaxMetadataBytes,
        (c, _) => bytes.addAll(c),
      );
      final data = jsonDecode(utf8.decode(bytes));
      return data is Map<String, dynamic>
          ? _parseRelease(data, abi, proxyBase)
          : null;
    } catch (_) {
      return null;
    }
  }

  AppUpdateInfo? _parseRelease(
    Map<String, dynamic> data,
    String abi,
    Uri? proxyBase,
  ) {
    final isProxy = proxyBase != null;
    final tag = data[isProxy ? 'tagName' : 'tag_name'];
    if (tag is! String || !isValidReleaseTag(tag)) return null;
    final version = tag.substring(1);

    final rawVer = isProxy ? data['version'] : null;
    if (rawVer != null &&
        (rawVer is! String ||
            (rawVer.trim().isNotEmpty &&
                rawVer.trim().replaceFirst(RegExp(r'^[vV]'), '') != version))) {
      return null;
    }

    final rawAssets = data['assets'];
    if (rawAssets is! List<dynamic> || rawAssets.isEmpty) return null;

    final assets = <AppReleaseAsset>[];
    for (final item in rawAssets) {
      if (item is! Map<String, dynamic>) return null;
      final name = item['name'];
      if (name is! String) return null;
      // GitHub releases may include non-APK files such as checksums.txt.
      if (!isProxy && !name.toLowerCase().endsWith('.apk')) continue;
      final asset = _parseAsset(item, tag, proxyBase);
      if (asset == null) return null;
      assets.add(asset);
    }
    if (assets.isEmpty) return null;

    final preferArm64 = abi.isEmpty || abi.contains('arm64');
    final chosen = assets.firstWhere(
      (a) => a.name.toLowerCase().contains('arm64') == preferArm64,
      orElse: () => assets.first,
    );
    final title = data[isProxy ? 'title' : 'name'];
    final notes = data[isProxy ? 'notes' : 'body'];
    return AppUpdateInfo(
      version: version,
      tagName: tag,
      title: (title is String && title.trim().isNotEmpty)
          ? title.trim()
          : '渡物 $tag',
      notes: notes is String ? notes.trim() : '',
      asset: chosen,
    );
  }

  AppReleaseAsset? _parseAsset(
    Map<String, dynamic> raw,
    String tag,
    Uri? proxyBase,
  ) {
    final name = raw['name'];
    final size = raw['size'];
    final d = _parseDigest(raw['digest'], requirePrefix: true);
    final s = _parseDigest(raw['sha256']);
    if (name is! String || !isValidApkFileName(name)) return null;
    if (size is! int || size <= 0 || size > kMaxApkBytes) return null;
    if (!d.valid ||
        !s.valid ||
        (d.value != null && s.value != null && d.value != s.value)) {
      return null;
    }

    final rawDirect =
        raw[proxyBase == null ? 'browser_download_url' : 'directUrl'];
    final rawProxy = proxyBase == null ? null : raw['proxyPath'];
    if ((rawDirect != null && rawDirect is! String) ||
        (rawProxy != null && rawProxy is! String)) {
      return null;
    }
    final directUrl = (rawDirect as String? ?? '').trim();
    final proxyPath = (rawProxy as String? ?? '').trim();
    if (proxyPath.isEmpty && directUrl.isEmpty) return null;
    if (directUrl.isNotEmpty) {
      final uri = Uri.tryParse(directUrl);
      if (uri == null || !_isGitHubReleaseUri(uri, name, expectedTag: tag)) {
        return null;
      }
    }

    // Build canonical download URLs directly from validated tag and filename.
    final canonicalDirect =
        'https://github.com/$kOfficialGitHubRepo/releases/download/$tag/$name';
    if (proxyPath.isEmpty) {
      return AppReleaseAsset(
        name: name,
        size: size,
        downloadUrl: canonicalDirect,
        sha256: d.value ?? s.value,
      );
    }
    final relPath = '/app-update/download/$tag/$name';
    final prefixedPath = '${proxyBase!.path}$relPath';
    if (proxyPath != relPath &&
        !(proxyBase.path.isNotEmpty && proxyPath == prefixedPath)) {
      return null;
    }
    return AppReleaseAsset(
      name: name,
      size: size,
      downloadUrl: proxyBase.replace(path: prefixedPath).toString(),
      fallbackUrl: canonicalDirect,
      sha256: d.value ?? s.value,
    );
  }

  Future<void> _streamToFile(
    Uri initialUri,
    File dst,
    AppReleaseAsset asset,
    String? expectedSha256,
    void Function(int received, int total) onProgress,
  ) async {
    final deadline = DateTime.now().add(_totalDownloadTimeout);
    var onGitHub = _isGitHubReleaseUri(initialUri, asset.name);
    final response = await _sendWithRedirects(
      initialUri,
      deadline,
      _requestTimeout,
      const {'User-Agent': 'duwu-flutter-updater'},
      (current, next) {
        if (!_isCleanHttpUri(next, allowQuery: true) ||
            (current.scheme == 'https' && next.scheme != 'https')) {
          return null;
        }
        if (_isGitHubReleaseUri(next, asset.name)) {
          onGitHub = true;
          return next;
        }
        if (onGitHub) {
          return (next.scheme == 'https' &&
                  (!next.hasPort || next.port == 443) &&
                  _kGitHubCdnHosts.contains(next.host.toLowerCase()))
              ? next
              : null;
        }
        return (_isSameOrUpgradedOrigin(current, next) &&
                next.path == current.path &&
                _isProxyDownloadUri(next, asset.name))
            ? next
            : null;
      },
    );

    // Validate declared Content-Length when provided by the server.
    final clRaw = _header(response.headers, 'content-length')?.trim();
    final hasCl = clRaw != null && clRaw.isNotEmpty;
    final parsedCl = hasCl ? int.tryParse(clRaw) : null;
    final declared = response.contentLength ?? parsedCl;
    if ((hasCl && parsedCl == null) ||
        (declared != null &&
            (declared != asset.size ||
                (parsedCl != null && declared != parsedCl)))) {
      await _cancelStream(response.stream);
      if (!hasCl || parsedCl != null) {
        if (declared != null && declared <= 0) {
          throw const UpdateException(
            UpdateErrorCode.emptyDownload,
            'Empty Content-Length',
          );
        }
        if (declared != null && declared > kMaxApkBytes) {
          throw const UpdateException(
            UpdateErrorCode.sizeLimitExceeded,
            'APK exceeds size limit',
          );
        }
      }
      throw const UpdateException(
        UpdateErrorCode.sizeMismatch,
        'Invalid Content-Length',
      );
    }

    Digest? digest;
    final hashSink = expectedSha256 == null
        ? null
        : sha256.startChunkedConversion(
            ChunkedConversionSink<Digest>.withCallback(
              (c) => digest = c.single,
            ),
          );
    RandomAccessFile? output;
    final int received;
    try {
      final file = output = await dst.open(mode: FileMode.writeOnly);
      received = await _consumeStream(
        response.stream,
        deadline,
        _streamIdleTimeout,
        asset.size,
        (chunk, total) async {
          await file.writeFrom(chunk);
          hashSink?.add(chunk);
          onProgress(total, asset.size);
        },
      );
    } finally {
      if (output == null) {
        await _cancelStream(response.stream);
      } else {
        await output.close();
      }
    }
    hashSink?.close();

    if (received <= 0) {
      throw const UpdateException(UpdateErrorCode.emptyDownload, 'Empty APK');
    }
    if (received < asset.size) {
      throw const UpdateException(
        UpdateErrorCode.truncatedDownload,
        'Truncated APK',
      );
    }
    if (received != asset.size || await dst.length() != asset.size) {
      throw const UpdateException(
        UpdateErrorCode.sizeMismatch,
        'APK size mismatch',
      );
    }
    if (expectedSha256 != null &&
        digest?.toString().toLowerCase() != expectedSha256) {
      throw const UpdateException(
        UpdateErrorCode.integrityMismatch,
        'APK SHA-256 mismatch',
      );
    }
  }

  Future<http.StreamedResponse> _sendWithRedirects(
    Uri uri,
    DateTime deadline,
    Duration stepTimeout,
    Map<String, String> headers,
    Uri? Function(Uri current, Uri next) validateRedirect,
  ) async {
    for (var hop = 0; hop <= _kMaxRedirects; hop++) {
      final remaining = _remainingBudget(deadline, stepTimeout);
      final abort = Completer<void>();
      final req = http.AbortableRequest('GET', uri, abortTrigger: abort.future)
        ..followRedirects = false
        ..maxRedirects = 0
        ..headers.addAll(headers);
      final res = await _client
          .send(req)
          .timeout(
            remaining,
            onTimeout: () {
              abort.complete();
              throw const UpdateException(
                UpdateErrorCode.timeout,
                'Request timed out',
              );
            },
          );
      if (_kRedirectStatuses.contains(res.statusCode)) {
        final loc = _header(res.headers, 'location')?.trim();
        await _cancelStream(res.stream);
        final parsed = (loc != null && loc.isNotEmpty)
            ? Uri.tryParse(loc)
            : null;
        final next = (hop < _kMaxRedirects && parsed != null)
            ? validateRedirect(uri, uri.resolveUri(parsed))
            : null;
        if (next == null) {
          throw const UpdateException(
            UpdateErrorCode.invalidUrl,
            'Bad redirect',
          );
        }
        uri = next;
        continue;
      }
      if (res.statusCode == 200) return res;
      await _cancelStream(res.stream);
      throw UpdateException(
        UpdateErrorCode.httpError,
        'HTTP ${res.statusCode}',
      );
    }
    throw const UpdateException(
      UpdateErrorCode.invalidUrl,
      'Too many redirects',
    );
  }

  Future<int> _consumeStream(
    Stream<List<int>> stream,
    DateTime deadline,
    Duration idleTimeout,
    int maxBytes,
    FutureOr<void> Function(List<int> chunk, int received) onChunk,
  ) async {
    var received = 0;
    final it = StreamIterator<List<int>>(stream);
    try {
      while (await it.moveNext().timeout(
        _remainingBudget(deadline, idleTimeout),
        onTimeout: () => throw const UpdateException(
          UpdateErrorCode.timeout,
          'Stream timed out',
        ),
      )) {
        final chunk = it.current;
        if (chunk.isEmpty) continue;
        received += chunk.length;
        if (received > maxBytes) {
          throw UpdateException(
            received > kMaxApkBytes
                ? UpdateErrorCode.sizeLimitExceeded
                : UpdateErrorCode.sizeMismatch,
            'Stream exceeded size limit',
          );
        }
        await onChunk(chunk, received);
      }
      return received;
    } finally {
      try {
        await it.cancel().timeout(const Duration(seconds: 1));
      } catch (_) {}
    }
  }

  Future<String> _resolveUpdatesRoot(String updatesDir) async {
    final dirPath = updatesDir.trim();
    if (dirPath.isEmpty) {
      throw const UpdateException(UpdateErrorCode.unsafePath, 'Empty dir');
    }
    var type = FileSystemEntity.typeSync(dirPath, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      await Directory(dirPath).create(recursive: true);
      type = FileSystemEntity.typeSync(dirPath, followLinks: false);
    }
    if (type != FileSystemEntityType.directory) {
      throw const UpdateException(
        UpdateErrorCode.unsafePath,
        'Unsafe updates directory',
      );
    }
    return Directory(dirPath).resolveSymbolicLinks();
  }

  FileSystemEntityType _assertRegularTargetOrAbsent(String path) {
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (type != FileSystemEntityType.notFound &&
        type != FileSystemEntityType.file) {
      throw const UpdateException(
        UpdateErrorCode.unsafePath,
        'Unsafe target APK path',
      );
    }
    return type;
  }

  String _safeChildPath(String rootPath, String fileName) {
    final sep = Platform.pathSeparator;
    final cleanRoot = rootPath.endsWith(sep)
        ? rootPath.substring(0, rootPath.length - 1)
        : rootPath;
    final child = '$cleanRoot$sep$fileName';
    if (File(child).parent.path != cleanRoot) {
      throw const UpdateException(
        UpdateErrorCode.unsafePath,
        'Path escapes cache root',
      );
    }
    return child;
  }

  Future<File> _createUniquePartFile(String rootPath, String apkName) async {
    for (var i = 0; i < 8; i++) {
      final partPath = _safeChildPath(
        rootPath,
        '.$apkName.${DateTime.now().microsecondsSinceEpoch}_${_tempSeq++}.part',
      );
      if (FileSystemEntity.typeSync(partPath, followLinks: false) !=
          FileSystemEntityType.notFound) {
        continue;
      }
      try {
        return await File(partPath).create(exclusive: true);
      } on PathExistsException {
        continue;
      }
    }
    throw const UpdateException(
      UpdateErrorCode.unsafePath,
      'Failed to create temp file',
    );
  }

  static Future<void> _deleteIfRegularFile(File file) async {
    try {
      if (FileSystemEntity.typeSync(file.path, followLinks: false) ==
          FileSystemEntityType.file) {
        await file.delete();
      }
    } catch (_) {}
  }

  // --- URL, redirect, stream & digest helpers ---

  static Duration _remainingBudget(DateTime deadline, [Duration? cap]) {
    final remaining = deadline.difference(DateTime.now());
    if (remaining <= Duration.zero) {
      throw const UpdateException(
        UpdateErrorCode.timeout,
        'Operation timed out',
      );
    }
    return (cap != null && cap < remaining) ? cap : remaining;
  }

  static Future<void> _cancelStream(Stream<List<int>> s) async {
    try {
      await s
          .listen((_) {}, onError: (_) {})
          .cancel()
          .timeout(const Duration(seconds: 1));
    } catch (_) {}
  }

  static String? _header(Map<String, String> headers, String lowerKey) {
    for (final e in headers.entries) {
      if (e.key.toLowerCase() == lowerKey) return e.value;
    }
    return null;
  }

  static bool _isCleanHttpUri(
    Uri uri, {
    bool httpsOnly = false,
    bool allowQuery = false,
  }) =>
      (uri.scheme == 'https' || (!httpsOnly && uri.scheme == 'http')) &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      (allowQuery || !uri.hasQuery) &&
      !uri.hasFragment;

  static bool _hasRawAuthorityAtSign(String trimmed) {
    final schemeSep = trimmed.indexOf('://');
    if (schemeSep < 0) return false;
    final afterScheme = trimmed.substring(schemeSep + 3);
    final endIdx = afterScheme.indexOf(RegExp(r'[/?#]'));
    final rawAuthority = endIdx >= 0
        ? afterScheme.substring(0, endIdx)
        : afterScheme;
    return rawAuthority.contains('@');
  }

  static Uri? _parseServerBaseUri(
    String raw, {
    bool allowInsecureLanHttp = false,
  }) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || _hasRawAuthorityAtSign(trimmed)) {
      return null;
    }
    final validation = validateServerUrl(
      trimmed,
      allowInsecureLanHttp: allowInsecureLanHttp,
    );
    if (!validation.isAllowed) {
      return null;
    }
    final uri = Uri.tryParse(validation.normalizedBaseUrl);
    if (uri == null || !_isCleanHttpUri(uri) || uri.path.contains('..')) {
      return null;
    }
    final clean = uri.replace(path: uri.path.replaceAll(RegExp(r'/+$'), ''));
    return clean.pathSegments.any((s) => s.isEmpty || s == '.' || s == '..')
        ? null
        : clean;
  }

  static bool _isGitHubReleaseUri(
    Uri uri,
    String expectedFileName, {
    String? expectedTag,
  }) {
    final s = uri.pathSegments;
    if (!_isCleanHttpUri(uri, httpsOnly: true) ||
        uri.host.toLowerCase() != 'github.com' ||
        (uri.hasPort && uri.port != 443) ||
        s.length != 6) {
      return false;
    }
    final tag = s[4];
    return isValidReleaseTag(tag) &&
        (expectedTag == null || tag == expectedTag) &&
        s[5] == expectedFileName &&
        isValidApkFileName(s[5]) &&
        uri.path ==
            '/$kOfficialGitHubRepo/releases/download/$tag/$expectedFileName';
  }

  static bool _isProxyDownloadUri(Uri uri, String expectedFileName) {
    final s = uri.pathSegments;
    if (!_isCleanHttpUri(uri) ||
        s.length < 4 ||
        s.any((p) => p.isEmpty || p == '.' || p == '..')) {
      return false;
    }
    final n = s.length;
    return s[n - 4] == 'app-update' &&
        s[n - 3] == 'download' &&
        isValidReleaseTag(s[n - 2]) &&
        s[n - 1] == expectedFileName &&
        isValidApkFileName(s[n - 1]) &&
        uri.path == '/${s.join('/')}';
  }

  static bool _isSameOrUpgradedOrigin(Uri from, Uri to) {
    if (from.host.toLowerCase() != to.host.toLowerCase()) return false;
    int port(Uri u) => u.hasPort ? u.port : (u.scheme == 'https' ? 443 : 80);
    if (from.scheme == to.scheme) return port(from) == port(to);
    return from.scheme == 'http' &&
        to.scheme == 'https' &&
        ((port(from) == 80 && port(to) == 443) || port(from) == port(to));
  }

  static ({bool valid, String? value}) _parseDigest(
    Object? raw, {
    bool requirePrefix = false,
  }) {
    if (raw == null) return (valid: true, value: null);
    if (raw is! String) return (valid: false, value: null);
    final lower = raw.trim().toLowerCase();
    if (lower.isEmpty) return (valid: true, value: null);
    final hasPrefix = lower.startsWith('sha256:');
    if (requirePrefix && !hasPrefix) return (valid: false, value: null);
    final hex = hasPrefix ? lower.substring(7) : lower;
    return _reSha256Hex.hasMatch(hex)
        ? (valid: true, value: hex)
        : (valid: false, value: null);
  }
}
