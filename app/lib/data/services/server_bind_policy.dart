import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../domain/models/item.dart';
import '../../domain/models/wish.dart';
import 'media_integrity.dart' show UploadImageException;

class ServerConfig {
  const ServerConfig({
    this.baseUrl = '',
    this.apiToken = '',
    this.allowInsecureLanHttp = false,
  });

  final String baseUrl;
  final String apiToken;
  final bool allowInsecureLanHttp;

  bool get isConfigured =>
      baseUrl.trim().isNotEmpty && apiToken.trim().isNotEmpty;

  String get normalizedBaseUrl => normalizeServerBaseUrl(baseUrl);

  String? get canonicalKey => canonicalServerKey(baseUrl);

  bool isSameServer(ServerConfig other) =>
      isSameServerUrl(baseUrl, other.baseUrl);

  ServerConfig copyWith({
    String? baseUrl,
    String? apiToken,
    bool? allowInsecureLanHttp,
  }) {
    return ServerConfig(
      baseUrl: baseUrl ?? this.baseUrl,
      apiToken: apiToken ?? this.apiToken,
      allowInsecureLanHttp: allowInsecureLanHttp ?? this.allowInsecureLanHttp,
    );
  }
}

enum ServerUrlStatus {
  validHttps,
  validLoopbackHttp,
  validLanHttp,
  requiresLanHttpConfirmation,
  publicHttpRejected,
  invalidUrl,
}

class ServerUrlValidation {
  const ServerUrlValidation({
    required this.status,
    this.normalizedBaseUrl = '',
    this.canonicalKey = '',
    this.host = '',
    this.errorMessage = '',
  });

  final ServerUrlStatus status;
  final String normalizedBaseUrl;
  final String canonicalKey;
  final String host;
  final String errorMessage;

  bool get isAllowed =>
      status == ServerUrlStatus.validHttps ||
      status == ServerUrlStatus.validLoopbackHttp ||
      status == ServerUrlStatus.validLanHttp;

  bool get isLanHttp =>
      status == ServerUrlStatus.validLanHttp ||
      status == ServerUrlStatus.requiresLanHttpConfirmation;
}

enum _HostKind { loopback, lan, publicHost, invalid }

String normalizeServerBaseUrl(String rawUrl) {
  var trimmed = rawUrl.trim();
  while (trimmed.endsWith('/')) {
    trimmed = trimmed.substring(0, trimmed.length - 1);
  }
  return trimmed;
}

String _stripIpv6Brackets(String host) {
  if (host.startsWith('[') && host.endsWith(']') && host.length > 2) {
    return host.substring(1, host.length - 1);
  }
  return host;
}

_HostKind _classifyIpv4(int a, int b, int c, int d) {
  if (a == 0) return _HostKind.invalid; // 0.0.0.0/8 unspecified
  if (a == 127) return _HostKind.loopback; // 127.0.0.0/8 loopback
  if (a == 10) return _HostKind.lan; // 10.0.0.0/8 RFC1918
  if (a == 172 && b >= 16 && b <= 31) return _HostKind.lan; // 172.16.0.0/12
  if (a == 192 && b == 168) return _HostKind.lan; // 192.168.0.0/16
  if (a == 169 && b == 254) return _HostKind.lan; // 169.254.0.0/16 link-local
  if (a >= 224) return _HostKind.invalid; // multicast / reserved
  return _HostKind.publicHost;
}

_HostKind _classifyIp(InternetAddress ip) {
  final b = ip.rawAddress;
  if (ip.type == InternetAddressType.IPv4 && b.length == 4) {
    return _classifyIpv4(b[0], b[1], b[2], b[3]);
  }
  if (ip.type == InternetAddressType.IPv6 && b.length == 16) {
    if (b.every((v) => v == 0)) return _HostKind.invalid; // ::

    var isLoopback = true;
    for (var i = 0; i < 15; i++) {
      if (b[i] != 0) {
        isLoopback = false;
        break;
      }
    }
    if (isLoopback && b[15] == 1) return _HostKind.loopback; // ::1

    // IPv4-mapped IPv6 ::ffff:a.b.c.d
    var isIpv4Mapped = true;
    for (var i = 0; i < 10; i++) {
      if (b[i] != 0) {
        isIpv4Mapped = false;
        break;
      }
    }
    if (isIpv4Mapped && b[10] == 0xff && b[11] == 0xff) {
      return _classifyIpv4(b[12], b[13], b[14], b[15]);
    }

    if (b[0] == 0xff) return _HostKind.invalid; // multicast
    if ((b[0] & 0xfe) == 0xfc) return _HostKind.lan; // fc00::/7 ULA
    if (b[0] == 0xfe && (b[1] & 0xc0) == 0x80) {
      return _HostKind.lan; // fe80::/10 link-local
    }
    return _HostKind.publicHost;
  }
  return _HostKind.invalid;
}

_HostKind _classifyHost(String rawHost) {
  final host = _stripIpv6Brackets(rawHost).toLowerCase();
  if (host.isEmpty || host.contains('%')) return _HostKind.invalid;
  if (host == 'localhost') return _HostKind.loopback;

  final ip = InternetAddress.tryParse(host);
  if (ip != null) {
    return _classifyIp(ip);
  }

  if (host.endsWith('.local') ||
      host.endsWith('.lan') ||
      host.endsWith('.home.arpa')) {
    return _HostKind.lan;
  }
  return _HostKind.publicHost;
}

/// Validates server base URL transport security and normalizes canonical identity.
///
/// By default, only HTTPS and loopback HTTP (`localhost`, `127.0.0.0/8`, `::1`)
/// are accepted. Private LAN HTTP requires explicit user acknowledgement via
/// [allowInsecureLanHttp]. Public HTTP is always rejected.
ServerUrlValidation validateServerUrl(
  String rawUrl, {
  bool allowInsecureLanHttp = false,
}) {
  final trimmed = rawUrl.trim();
  if (trimmed.isEmpty || RegExp(r'\s').hasMatch(trimmed)) {
    return const ServerUrlValidation(
      status: ServerUrlStatus.invalidUrl,
      errorMessage: '服务器地址格式不正确，请输入有效的 https:// 地址',
    );
  }

  final uri = Uri.tryParse(trimmed);
  if (uri == null ||
      !uri.hasScheme ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    return const ServerUrlValidation(
      status: ServerUrlStatus.invalidUrl,
      errorMessage: '服务器地址格式不正确，请输入不含查询参数或账密的 https:// 地址',
    );
  }

  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'https' && scheme != 'http') {
    return const ServerUrlValidation(
      status: ServerUrlStatus.invalidUrl,
      errorMessage: '仅支持 https://（或本地回环 http://localhost）服务器地址',
    );
  }

  final port = uri.port;
  if (port <= 0 || port > 65535) {
    return const ServerUrlValidation(
      status: ServerUrlStatus.invalidUrl,
      errorMessage: '服务器端口无效，请检查地址后重试',
    );
  }

  final host = _stripIpv6Brackets(uri.host).toLowerCase();
  final hostKind = _classifyHost(host);
  if (hostKind == _HostKind.invalid) {
    return const ServerUrlValidation(
      status: ServerUrlStatus.invalidUrl,
      errorMessage: '服务器主机地址无效，请检查后重试',
    );
  }

  var cleanPath = uri.path;
  while (cleanPath.endsWith('/')) {
    cleanPath = cleanPath.substring(0, cleanPath.length - 1);
  }

  final hostForUrl = host.contains(':') ? '[$host]' : host;
  final isDefaultPort =
      (scheme == 'https' && port == 443) || (scheme == 'http' && port == 80);
  final portSuffix = isDefaultPort ? '' : ':$port';
  final normalized = '$scheme://$hostForUrl$portSuffix$cleanPath';
  final canonical = '$scheme://$hostForUrl:$port$cleanPath';

  if (scheme == 'https') {
    return ServerUrlValidation(
      status: ServerUrlStatus.validHttps,
      normalizedBaseUrl: normalized,
      canonicalKey: canonical,
      host: host,
    );
  }

  // HTTP scheme rules
  switch (hostKind) {
    case _HostKind.loopback:
      return ServerUrlValidation(
        status: ServerUrlStatus.validLoopbackHttp,
        normalizedBaseUrl: normalized,
        canonicalKey: canonical,
        host: host,
      );
    case _HostKind.lan:
      if (allowInsecureLanHttp) {
        return ServerUrlValidation(
          status: ServerUrlStatus.validLanHttp,
          normalizedBaseUrl: normalized,
          canonicalKey: canonical,
          host: host,
        );
      }
      return ServerUrlValidation(
        status: ServerUrlStatus.requiresLanHttpConfirmation,
        normalizedBaseUrl: normalized,
        canonicalKey: canonical,
        host: host,
        errorMessage: '局域网明文 HTTP 连接需要明确确认风险后才能启用',
      );
    case _HostKind.publicHost:
      return ServerUrlValidation(
        status: ServerUrlStatus.publicHttpRejected,
        normalizedBaseUrl: normalized,
        canonicalKey: canonical,
        host: host,
        errorMessage: '为保护 API Token 与资产隐私，公网服务器必须使用 HTTPS 协议',
      );
    case _HostKind.invalid:
      return const ServerUrlValidation(
        status: ServerUrlStatus.invalidUrl,
        errorMessage: '服务器主机地址无效，请检查后重试',
      );
  }
}

/// Returns a canonical scheme+host+port+path key for comparing server identity,
/// or `null` when [rawUrl] is not a valid HTTP(S) URL.
String? canonicalServerKey(String rawUrl) {
  final v = validateServerUrl(rawUrl, allowInsecureLanHttp: true);
  if (v.canonicalKey.isEmpty) return null;
  return v.canonicalKey;
}

bool isSameServerUrl(String urlA, String urlB) {
  final keyA = canonicalServerKey(urlA);
  final keyB = canonicalServerKey(urlB);
  if (keyA == null || keyB == null) {
    final normA = normalizeServerBaseUrl(urlA).toLowerCase();
    final normB = normalizeServerBaseUrl(urlB).toLowerCase();
    return normA.isNotEmpty && normA == normB;
  }
  return keyA == keyB;
}

bool _rawUrlHasAuthorityAtSign(String trimmedUrl) {
  final schemeSep = trimmedUrl.indexOf('://');
  if (schemeSep < 0) return false;
  final afterScheme = trimmedUrl.substring(schemeSep + 3);
  final slashIdx = afterScheme.indexOf('/');
  final rawAuthority = slashIdx >= 0
      ? afterScheme.substring(0, slashIdx)
      : afterScheme;
  return rawAuthority.contains('@');
}

/// Returns true only when upgrading a policy-blocked legacy public HTTP origin
/// (default port 80, root path, no userinfo) to HTTPS (default port 443, root
/// path, no userinfo) on the exact same normalized host.
bool isLegacyPublicHttpToHttpsUpgrade(String previousUrl, String targetUrl) {
  final prevTrimmed = previousUrl.trim();
  final targetTrimmed = targetUrl.trim();
  if (_rawUrlHasAuthorityAtSign(prevTrimmed) ||
      _rawUrlHasAuthorityAtSign(targetTrimmed)) {
    return false;
  }

  final oldVal = validateServerUrl(prevTrimmed, allowInsecureLanHttp: false);
  if (oldVal.status != ServerUrlStatus.publicHttpRejected) return false;

  final newVal = validateServerUrl(targetTrimmed, allowInsecureLanHttp: false);
  if (newVal.status != ServerUrlStatus.validHttps) return false;

  final oldUri = Uri.tryParse(prevTrimmed);
  final newUri = Uri.tryParse(targetTrimmed);
  if (oldUri == null ||
      newUri == null ||
      oldUri.userInfo.isNotEmpty ||
      newUri.userInfo.isNotEmpty ||
      (oldUri.path.isNotEmpty && oldUri.path != '/') ||
      (newUri.path.isNotEmpty && newUri.path != '/')) {
    return false;
  }

  if (oldVal.host.isEmpty || oldVal.host != newVal.host) return false;

  final hostForUrl = oldVal.host.contains(':')
      ? '[${oldVal.host}]'
      : oldVal.host;
  return oldVal.canonicalKey == 'http://$hostForUrl:80' &&
      newVal.canonicalKey == 'https://$hostForUrl:443';
}

class PastedServerConfigResult {
  const PastedServerConfigResult({
    required this.url,
    required this.token,
    required this.clearedOldToken,
    required this.isError,
    required this.message,
  });

  final String url;
  final String token;
  final bool clearedOldToken;
  final bool isError;
  final String message;
}

/// Pure clipboard parser for SettingsPage. Never performs network requests,
/// and never carries an existing token onto a different server origin.
PastedServerConfigResult parsePastedServerConfig(
  String rawClipboard, {
  required String currentUrl,
  required String currentToken,
  required ServerConfig boundConfig,
}) {
  final raw = rawClipboard.trim();
  if (raw.isEmpty) {
    return PastedServerConfigResult(
      url: currentUrl,
      token: currentToken,
      clearedOldToken: false,
      isError: true,
      message: '剪贴板为空，请先复制服务器配置或 API Token',
    );
  }

  final lower = raw.toLowerCase();
  if (lower.startsWith('http://') || lower.startsWith('https://')) {
    final hashIdx = raw.indexOf('#');
    final pastedUrl = (hashIdx >= 0 ? raw.substring(0, hashIdx) : raw).trim();
    final pastedToken = hashIdx >= 0 ? raw.substring(hashIdx + 1).trim() : '';

    if (pastedToken.isNotEmpty) {
      return PastedServerConfigResult(
        url: pastedUrl,
        token: pastedToken,
        clearedOldToken: false,
        isError: false,
        message: '已粘贴服务器地址与 Token，请核对后点击「保存并同步」',
      );
    }

    // URL-only paste: refuse to carry over any secret token to a different origin.
    final sameAsCurrent =
        currentUrl.trim().isNotEmpty && isSameServerUrl(pastedUrl, currentUrl);
    final sameAsBound =
        !boundConfig.isConfigured ||
        isSameServerUrl(pastedUrl, boundConfig.baseUrl);
    final keepToken = sameAsCurrent && sameAsBound;
    final nextToken = keepToken ? currentToken : '';
    final cleared = !keepToken && currentToken.trim().isNotEmpty;

    final isHttpsUpgrade =
        boundConfig.isConfigured &&
        isLegacyPublicHttpToHttpsUpgrade(boundConfig.baseUrl, pastedUrl);

    return PastedServerConfigResult(
      url: pastedUrl,
      token: nextToken,
      clearedOldToken: cleared,
      isError: false,
      message: cleared
          ? (isHttpsUpgrade
                ? '已粘贴同主机的 HTTPS 地址并清空旧 Token，请重新填写该服务器的 API Token 后再保存'
                : '已粘贴新服务器地址并清空旧 Token，请填写新服务器的 API Token 后再保存')
          : (nextToken.trim().isEmpty
                ? '已粘贴服务器地址，请填写 API Token 后点击「保存并同步」'
                : '已粘贴服务器地址，请核对后点击「保存并同步」'),
    );
  }

  return PastedServerConfigResult(
    url: currentUrl,
    token: raw,
    clearedOldToken: false,
    isError: false,
    message: '已粘贴 API Token，请核对后点击「保存并同步」',
  );
}

enum ServerBindErrorCode {
  missingCredentials,
  invalidUrl,
  lanHttpNotConfirmed,
  publicHttpNotAllowed,
  unsyncedChangesBeforeSwitch,
  conflict,
  confirmationRequired,
  stalePlan,
  bindInProgress,
  mediaUploadFailed,
  syncFailed,
}

class DuwuSyncException implements Exception {
  const DuwuSyncException(this.code, this.userMessage, {this.cause});

  final ServerBindErrorCode code;
  final String userMessage;
  final Object? cause;

  @override
  String toString() => userMessage;
}

/// Safe credential storage error whose message never contains secrets or drafts.
class SecureStorageException implements Exception {
  const SecureStorageException(this.userMessage);

  final String userMessage;

  @override
  String toString() => userMessage;
}

/// Structured HTTP error that remains compatible with `on HttpException`.
class ApiHttpException extends HttpException {
  const ApiHttpException(
    this.statusCode,
    super.message, {
    this.responseBody = '',
    super.uri,
  });

  final int statusCode;
  final String responseBody;
}

/// Converts low-level network/parsing/HTTP exceptions into clean Chinese
/// user-facing messages without leaking raw exception strings or stack noise.
String formatUserFriendlyError(Object error, {String fallback = '操作失败，请稍后重试'}) {
  if (error is UploadImageException) return error.message;
  if (error is DuwuSyncException) {
    return error.userMessage;
  }
  if (error is SecureStorageException) {
    return error.userMessage;
  }
  if (error is ApiHttpException) {
    final code = error.statusCode;
    if (code == 401 || code == 403) {
      return '鉴权失败（$code）：API Token 不正确或已失效，请核对后重试';
    }
    if (code == 404) {
      if (error.responseBody.toLowerCase().contains('wish not found')) {
        return '该心愿尚未同步到服务器，请稍候或先刷新同步后再试';
      }
      return '服务器接口不存在（404），请确认服务器地址或更新 duwud 服务端容器';
    }
    if (code == 409) {
      return '服务器已有相同编号的记录。请刷新数据后重新确认。';
    }
    if (code == 413) {
      return '上传的图片或数据体积过大，请压缩后重试';
    }
    if (code == 429) {
      return '请求过于频繁，请稍后再试';
    }
    if (code >= 500) {
      return '服务器内部异常（$code），请稍后重试或检查服务端状态';
    }
    return '服务器拒绝了本次请求（状态码 $code），请检查配置后重试';
  }
  if (error is TimeoutException) {
    return '连接超时，请检查网络或确认服务器已正常启动';
  }
  if (error is HandshakeException || error is TlsException) {
    return 'HTTPS 证书校验失败，请检查服务器证书配置';
  }
  if (error is SocketException) {
    return '无法连接到服务器，请检查网络连接与服务器地址';
  }
  if (error is http.ClientException) {
    return '网络请求失败，请检查网络连接与服务器地址';
  }
  if (error is FormatException) {
    return '数据格式异常，无法解析返回内容';
  }
  if (error is HttpException) {
    final msg = error.message;
    if (msg.contains('401') || msg.contains('403')) {
      return '鉴权失败：API Token 不正确或已失效，请核对后重试';
    }
    if (msg.contains('404')) {
      return '服务器接口不存在（404），请确认服务器地址与服务端版本';
    }
    // Preserve clean Chinese domain messages raised directly without raw prefixes.
    if (RegExp(r'[\u4e00-\u9fff]').hasMatch(msg) &&
        !msg.contains('Server error') &&
        !msg.contains('Exception')) {
      return msg;
    }
    return fallback;
  }
  if (error is UnsupportedError) {
    return '当前平台暂不支持此操作';
  }
  return fallback;
}

enum ServerBindMode {
  /// Unbound -> bind and adopt remote snapshot with no local real records to upload.
  initialAdoptRemote,

  /// Unbound -> bind and merge non-conflicting local real records into server by ID.
  initialMerge,

  /// Already bound to same server -> verify new credentials and sync pending ops.
  sameServerRenewal,

  /// Already bound to a policy-blocked legacy public HTTP origin -> explicitly
  /// upgrade to default-port HTTPS on the same normalized host while preserving
  /// local snapshot and pending queue until commit succeeds.
  sameServerHttpsUpgrade,

  /// Already bound to another server -> replace local cache without importing/replaying.
  serverSwitch,
}

enum BindRecordKind { item, wish, archivedWish }

class BindRecordConflict {
  const BindRecordConflict({
    required this.kind,
    required this.id,
    required this.localName,
    required this.remoteName,
  });

  final BindRecordKind kind;
  final String id;
  final String localName;
  final String remoteName;

  String get kindLabel {
    switch (kind) {
      case BindRecordKind.item:
        return '物品';
      case BindRecordKind.wish:
        return '心愿';
      case BindRecordKind.archivedWish:
        return '归档心愿';
    }
  }
}

class ServerBindPlan {
  const ServerBindPlan({
    required this.mode,
    required this.previousConfig,
    required this.targetConfig,
    required this.remoteSnapshot,
    required this.localItemsToUpload,
    required this.localWishesToUpload,
    required this.localArchivedWishesToUpload,
    required this.identicalLocalCount,
    required this.localMediaToUploadCount,
    required this.conflicts,
    required this.localMutationEpoch,
    required this.localCachedItemCount,
    required this.localCachedWishCount,
    required this.localCachedArchivedWishCount,
    this.pendingSyncCount = 0,
    this.sharedRecordCount = 0,
  });

  final ServerBindMode mode;
  final ServerConfig previousConfig;
  final ServerConfig targetConfig;
  final DuwuSnapshot remoteSnapshot;
  final List<AssetItem> localItemsToUpload;
  final List<WishItem> localWishesToUpload;
  final List<WishItem> localArchivedWishesToUpload;
  final int identicalLocalCount;
  final int localMediaToUploadCount;
  final List<BindRecordConflict> conflicts;
  final int localMutationEpoch;
  final int localCachedItemCount;
  final int localCachedWishCount;
  final int localCachedArchivedWishCount;
  final int pendingSyncCount;
  final int sharedRecordCount;

  bool get hasConflicts => conflicts.isNotEmpty;

  bool get hasLocalAdditions =>
      localItemsToUpload.isNotEmpty ||
      localWishesToUpload.isNotEmpty ||
      localArchivedWishesToUpload.isNotEmpty;

  bool get needsUserConfirmation =>
      !hasConflicts &&
      (mode == ServerBindMode.initialMerge ||
          mode == ServerBindMode.sameServerHttpsUpgrade ||
          mode == ServerBindMode.serverSwitch);

  String buildConflictSummary() {
    if (conflicts.isEmpty) return '';
    final preview = conflicts
        .take(3)
        .map(
          (c) =>
              '${c.kindLabel}「${c.localName.isNotEmpty ? c.localName : c.id}」',
        )
        .join('、');
    final suffix = conflicts.length > 3 ? ' 等 ${conflicts.length} 条记录' : '';
    return '检测到 ${conflicts.length} 条同 ID 数据冲突（$preview$suffix），为防止误覆盖服务器数据，已中止本次绑定。本地数据与配置保持不变。';
  }
}

bool areItemExtrasEqual(List<ItemExtra> a, List<ItemExtra> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    final ea = a[i];
    final eb = b[i];
    if (ea.id != eb.id ||
        ea.itemId != eb.itemId ||
        ea.name != eb.name ||
        ea.amount != eb.amount ||
        ea.date != eb.date) {
      return false;
    }
  }
  return true;
}

bool areStringListsEqual(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool areAssetItemsEqual(AssetItem a, AssetItem b) {
  return a.id == b.id &&
      a.name == b.name &&
      a.brand == b.brand &&
      a.category == b.category &&
      a.price == b.price &&
      a.purchaseDate == b.purchaseDate &&
      a.status == b.status &&
      a.room == b.room &&
      a.container == b.container &&
      a.warrantyEnd == b.warrantyEnd &&
      a.serialNumber == b.serialNumber &&
      a.channel == b.channel &&
      a.note == b.note &&
      a.imageUrl == b.imageUrl &&
      areStringListsEqual(a.receiptUrls, b.receiptUrls) &&
      a.maintenanceDays == b.maintenanceDays &&
      a.lastMaintainedDate == b.lastMaintainedDate &&
      a.recovered == b.recovered &&
      a.retiredDate == b.retiredDate &&
      a.retiredReason == b.retiredReason &&
      a.hidden == b.hidden &&
      areItemExtrasEqual(a.extras, b.extras);
}

bool areWishPricePointsEqual(List<WishPricePoint> a, List<WishPricePoint> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    final x = a[i];
    final y = b[i];
    if (x.id != y.id ||
        x.wishId != y.wishId ||
        x.price != y.price ||
        x.source != y.source ||
        x.note != y.note ||
        x.recordedAt != y.recordedAt) {
      return false;
    }
  }
  return true;
}

bool areWishItemsEqual(WishItem a, WishItem b) {
  return a.id == b.id &&
      a.name == b.name &&
      a.brand == b.brand &&
      a.category == b.category &&
      a.price == b.price &&
      a.createdDate == b.createdDate &&
      a.coolDays == b.coolDays &&
      a.reason == b.reason &&
      a.imageUrl == b.imageUrl &&
      a.status == b.status &&
      a.targetPrice == b.targetPrice &&
      a.sourceUrl == b.sourceUrl &&
      a.monitorEnabled == b.monitorEnabled &&
      a.monitorIntervalHours == b.monitorIntervalHours &&
      a.lastCheckedAt == b.lastCheckedAt &&
      a.lastCheckStatus == b.lastCheckStatus &&
      a.lastCheckMessage == b.lastCheckMessage &&
      areWishPricePointsEqual(a.priceHistory, b.priceHistory);
}

/// Validates [cfg] for required credentials and URL transport policy,
/// returning the normalized [ServerUrlValidation] or throwing [DuwuSyncException].
ServerUrlValidation requireValidServerConfig(ServerConfig cfg) {
  if (cfg.baseUrl.trim().isEmpty || cfg.apiToken.trim().isEmpty) {
    throw const DuwuSyncException(
      ServerBindErrorCode.missingCredentials,
      '请同时填写服务器地址与 API Token',
    );
  }
  final v = validateServerUrl(
    cfg.baseUrl,
    allowInsecureLanHttp: cfg.allowInsecureLanHttp,
  );
  if (!v.isAllowed) {
    final code = switch (v.status) {
      ServerUrlStatus.requiresLanHttpConfirmation =>
        ServerBindErrorCode.lanHttpNotConfirmed,
      ServerUrlStatus.publicHttpRejected =>
        ServerBindErrorCode.publicHttpNotAllowed,
      _ => ServerBindErrorCode.invalidUrl,
    };
    throw DuwuSyncException(code, v.errorMessage);
  }
  return v;
}
