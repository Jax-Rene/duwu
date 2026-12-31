import 'dart:async';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart'
    show SynchronousFuture, objectRuntimeType;
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../../data/services/image_disk_cache.dart';
import '../../data/services/media_integrity.dart';
import '../../data/services/server_bind_policy.dart';
import 'theme.dart';

/// Crisp native surface card with subtle 0.5px hairline border and feather shadow.
class HairlineCard extends StatelessWidget {
  const HairlineCard({
    super.key,
    required this.child,
    this.radius = 18,
    this.padding,
    this.onTap,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry? padding;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    final box = Container(
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: c.hairline, width: 0.6),
        boxShadow: c.isDark
            ? null
            : const [
                BoxShadow(
                  color: Color(0x07000000),
                  blurRadius: 6,
                  offset: Offset(0, 1),
                ),
              ],
      ),
      clipBehavior: Clip.antiAlias,
      child: padding != null ? Padding(padding: padding!, child: child) : child,
    );

    if (onTap == null) return box;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(radius),
        onTap: onTap,
        child: box,
      ),
    );
  }
}

/// Visual styling for category-specific no-photo fallback artwork.
class CategoryFallbackStyle {
  const CategoryFallbackStyle({
    required this.icon,
    required this.surface,
    required this.badgeSurface,
    required this.iconColor,
    required this.accentLine,
  });

  final IconData icon;
  final Color surface;
  final Color badgeSurface;
  final Color iconColor;
  final Color accentLine;
}

/// Maps an item category to an intentional Material icon without external assets.
IconData categoryFallbackIcon(String category) {
  final c = category.trim();
  if (c == '摄影' || c.contains('相机') || c.contains('镜头') || c.contains('影像')) {
    return Icons.photo_camera_outlined;
  }
  if (c == '数码' ||
      c.contains('电脑') ||
      c.contains('手机') ||
      c.contains('耳机') ||
      c.contains('电子')) {
    return Icons.devices_outlined;
  }
  if (c == '家居' || c.contains('家具') || c.contains('家电') || c.contains('厨')) {
    return Icons.chair_outlined;
  }
  if (c == '穿戴' ||
      c.contains('手表') ||
      c.contains('服') ||
      c.contains('鞋') ||
      c.contains('饰')) {
    return Icons.watch_outlined;
  }
  if (c == '生活' || c.contains('咖啡') || c.contains('茶') || c.contains('日用')) {
    return Icons.coffee_outlined;
  }
  if (c == '出行' ||
      c.contains('箱') ||
      c.contains('包') ||
      c.contains('车') ||
      c.contains('户外')) {
    return Icons.luggage_outlined;
  }
  return Icons.category_outlined;
}

/// Computes restrained neutral-tinted fallback surface tokens matching the warm
/// archival paper (Light) and OLED carbon (Dark) palette.
CategoryFallbackStyle categoryFallbackStyleFor(String category, DuwuColors c) {
  final icon = categoryFallbackIcon(category);
  final dark = c.isDark;

  final Color tint;
  if (icon == Icons.photo_camera_outlined) {
    tint = dark ? const Color(0xFF23252A) : const Color(0xFFECEEEB);
  } else if (icon == Icons.devices_outlined) {
    tint = dark ? const Color(0xFF212329) : const Color(0xFFECEEEF);
  } else if (icon == Icons.chair_outlined) {
    tint = dark ? const Color(0xFF272421) : const Color(0xFFF1EEE8);
  } else if (icon == Icons.watch_outlined) {
    tint = dark ? const Color(0xFF262326) : const Color(0xFFF0ECEC);
  } else if (icon == Icons.coffee_outlined) {
    tint = dark ? const Color(0xFF222623) : const Color(0xFFECEFE9);
  } else if (icon == Icons.luggage_outlined) {
    tint = dark ? const Color(0xFF212627) : const Color(0xFFEBEFEF);
  } else {
    tint = c.surfaceSubtle;
  }

  return CategoryFallbackStyle(
    icon: icon,
    surface: tint,
    badgeSurface: dark
        ? c.surface.withValues(alpha: 0.78)
        : c.surface.withValues(alpha: 0.84),
    iconColor: c.inkSecondary,
    accentLine: c.hairline,
  );
}

/// Renders bundled studio sample assets, self-hosted server uploads, or local picked files.
class ProductPhotoStage extends StatelessWidget {
  static ServerConfig _activeServerConfig = const ServerConfig();
  static ServerUrlValidation? _activeServerValidation;
  static final ValueNotifier<int> _remoteRefreshEpoch = ValueNotifier<int>(0);
  static final Map<({String url, bool authed}), int> _activeRemoteAttempts =
      <({String url, bool authed}), int>{};
  static final RemoteImageDiskCache _diskCache = RemoteImageDiskCache();

  /// Test hook to inject a temporary directory-backed disk cache.
  static RemoteImageDiskCache? debugDiskCacheOverride;

  static RemoteImageDiskCache? get _activeDiskCache {
    if (debugDiskCacheOverride != null) return debugDiskCacheOverride;
    var bypassForFakeHttp = false;
    assert(() {
      bypassForFakeHttp = debugNetworkImageHttpClientProvider != null;
      return true;
    }());
    return bypassForFakeHttp ? null : _diskCache;
  }

  /// Clears all persisted remote image cache files from disk.
  static Future<void> clearDiskCache() async {
    await _activeDiskCache?.clearAll();
  }

  /// Current refresh epoch bumped on successful sync or credential changes.
  static int get remoteRefreshEpoch => _remoteRefreshEpoch.value;

  /// Active validated server token, or empty when unbound or invalid.
  static String get activeApiToken => _activeServerConfig.apiToken;

  static set activeApiToken(String token) {
    final trimmed = token.trim();
    setActiveServerConfig(
      trimmed.isEmpty
          ? const ServerConfig()
          : _activeServerConfig.copyWith(apiToken: trimmed),
    );
  }

  static (ServerConfig, ServerUrlValidation?) _validateServer(
    ServerConfig config,
  ) {
    if (!config.isConfigured) return (const ServerConfig(), null);
    final v = validateServerUrl(
      config.baseUrl,
      allowInsecureLanHttp: config.allowInsecureLanHttp,
    );
    if (!v.isAllowed) return (const ServerConfig(), null);
    return (
      ServerConfig(
        baseUrl: v.normalizedBaseUrl,
        apiToken: config.apiToken.trim(),
        allowInsecureLanHttp: config.allowInsecureLanHttp,
      ),
      v,
    );
  }

  /// Validates and normalizes [config] for protected media requests, returning
  /// an empty [ServerConfig] when unbound or disallowed by transport policy.
  static ServerConfig validatedServerConfig(ServerConfig config) =>
      _validateServer(config).$1;

  /// Sets active bound server credentials for `/uploads/` media; invalid or
  /// unconfigured configs clear stale credentials.
  static void setActiveServerConfig(
    ServerConfig config, {
    bool forceRefresh = false,
  }) {
    final (next, validation) = _validateServer(config);
    final prev = _activeServerConfig;
    final prevValidation = _activeServerValidation;
    final serverOriginChanged =
        (prevValidation?.canonicalKey != null &&
            validation?.canonicalKey != null &&
            prevValidation!.canonicalKey != validation!.canonicalKey) ||
        (prev.isConfigured && !next.isConfigured);
    final changed =
        prev.baseUrl != next.baseUrl ||
        prev.apiToken != next.apiToken ||
        prev.allowInsecureLanHttp != next.allowInsecureLanHttp;
    if (changed) _activeRemoteAttempts.clear();
    if (serverOriginChanged) {
      unawaited(clearDiskCache());
    }
    _activeServerConfig = next;
    _activeServerValidation = validation;
    if (changed || forceRefresh) _remoteRefreshEpoch.value++;
  }

  static ({
    String url,
    Map<String, String>? headers,
    bool authed,
    String cacheScope,
  })?
  _resolveRemoteMedia(
    String trimmedUrl,
    String serverBaseUrl, {
    int? thumbnailWidth,
  }) {
    if (trimmedUrl.startsWith('/uploads/')) {
      final basename = trimmedUrl.substring('/uploads/'.length);
      final base = serverBaseUrl.trim();
      if (!isSafeUploadBasename(basename) || base.isEmpty) return null;
      final query = (thumbnailWidth != null && thumbnailWidth > 0)
          ? '?w=$thumbnailWidth'
          : '';

      final active = _activeServerValidation;
      if (active != null && _activeServerConfig.isConfigured) {
        final candidate = validateServerUrl(
          base,
          allowInsecureLanHttp: _activeServerConfig.allowInsecureLanHttp,
        );
        if (candidate.isAllowed &&
            candidate.canonicalKey == active.canonicalKey) {
          return (
            url: '${active.normalizedBaseUrl}$trimmedUrl$query',
            headers: {
              'Authorization': 'Bearer ${_activeServerConfig.apiToken}',
            },
            authed: true,
            cacheScope: RemoteImageDiskCache.buildScopeKey(
              authed: true,
              canonicalOrigin: active.canonicalKey,
              apiToken: _activeServerConfig.apiToken,
            ),
          );
        }
      }

      // Other origins never receive Authorization; unconfirmed/public HTTP is rejected.
      final fallback = validateServerUrl(base, allowInsecureLanHttp: false);
      if (!fallback.isAllowed) return null;
      return (
        url: '${fallback.normalizedBaseUrl}$trimmedUrl$query',
        headers: null,
        authed: false,
        cacheScope: 'pub',
      );
    }

    final uri = Uri.tryParse(trimmedUrl);
    if (uri != null &&
        uri.scheme.toLowerCase() == 'https' &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty) {
      return (url: trimmedUrl, headers: null, authed: false, cacheScope: 'pub');
    }
    return null;
  }

  const ProductPhotoStage({
    super.key,
    required this.imageUrl,
    this.serverBaseUrl = '',
    this.fit = BoxFit.cover,
    this.borderRadius = BorderRadius.zero,
    this.category = '',
    this.fallbackLabel,
    this.compact = false,
    this.thumbnailWidth,
  });

  final String imageUrl;
  final String serverBaseUrl;
  final BoxFit fit;
  final BorderRadius borderRadius;
  final String category;
  final String? fallbackLabel;
  final bool compact;
  final int? thumbnailWidth;

  /// Returns true when [imageUrl] resolves to a concrete loadable image source.
  static bool hasPhotoSource(String imageUrl, {String serverBaseUrl = ''}) {
    final trimmed = imageUrl.trim();
    if (trimmed.isEmpty) return false;
    if (trimmed.startsWith('asset:') && trimmed.length > 6) return true;
    if (trimmed.startsWith('file:') && trimmed.length > 5) return true;
    return _resolveRemoteMedia(trimmed, serverBaseUrl) != null;
  }

  static _ScopedRemoteImageProvider _resolveRemoteProvider(
    ({
      String url,
      Map<String, String>? headers,
      bool authed,
      String cacheScope,
    })
    resolved,
    int epoch,
  ) {
    final id = (url: resolved.url, authed: resolved.authed);
    final cache = PaintingBinding.instance.imageCache;
    final previous = _activeRemoteAttempts[id];
    var attempt = epoch;
    if (previous != null && previous != epoch) {
      final key = _ScopedRemoteImageProvider(
        url: resolved.url,
        authed: resolved.authed,
        attempt: previous,
        cacheScope: resolved.cacheScope,
      );
      final status = cache.statusForKey(key);
      if (status.keepAlive || (status.live && !status.pending)) {
        attempt = previous;
      } else {
        cache.evict(key);
      }
    } else if (previous == null && _activeRemoteAttempts.length >= 512) {
      _activeRemoteAttempts.remove(_activeRemoteAttempts.keys.first);
    }
    _activeRemoteAttempts[id] = attempt;
    return _ScopedRemoteImageProvider(
      url: resolved.url,
      authed: resolved.authed,
      attempt: attempt,
      cacheScope: resolved.cacheScope,
      headers: resolved.headers,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    final trimmed = imageUrl.trim();
    final isRemote =
        trimmed.startsWith('/uploads/') ||
        trimmed.toLowerCase().startsWith('https://');

    if (isRemote) {
      // Rebuild remote images on sync refresh epoch so failed or stuck in-flight
      // loads retry with a fresh scoped attempt while already-cached successes
      // reuse Flutter's ImageCache without raw secrets in URLs or widget keys.
      return ClipRRect(
        borderRadius: borderRadius,
        child: ValueListenableBuilder<int>(
          valueListenable: _remoteRefreshEpoch,
          builder: (_, epoch, _) {
            final r = _resolveRemoteMedia(
              trimmed,
              serverBaseUrl,
              thumbnailWidth: thumbnailWidth,
            );
            final fallbackSurface = categoryFallbackStyleFor(
              category,
              c,
            ).surface;
            if (r == null) {
              return ColoredBox(color: fallbackSurface, child: _placeholder());
            }
            final provider = _resolveRemoteProvider(r, epoch);
            return ColoredBox(
              color: fallbackSurface,
              child: Image(
                key: ValueKey<String>(
                  'remote:${r.url.hashCode}#${r.authed ? 1 : 0}#${provider.attempt}',
                ),
                image: provider,
                fit: fit,
                frameBuilder: (_, child, frame, wasSynchronouslyLoaded) {
                  if (wasSynchronouslyLoaded || frame != null) {
                    return ColoredBox(color: c.photoStage, child: child);
                  }
                  return _placeholder();
                },
                errorBuilder: (_, _, _) => _placeholder(),
              ),
            );
          },
        ),
      );
    }

    final Widget content;
    final bool hasSource;
    if (trimmed.startsWith('asset:') && trimmed.length > 6) {
      hasSource = true;
      content = Image.asset(
        trimmed.substring(6),
        fit: fit,
        errorBuilder: (_, _, _) => _placeholder(),
      );
    } else if (trimmed.startsWith('file:') && trimmed.length > 5) {
      hasSource = true;
      content = Image.file(
        File(trimmed.substring(5)),
        fit: fit,
        errorBuilder: (_, _, _) => _placeholder(),
      );
    } else {
      hasSource = false;
      content = _placeholder();
    }

    return ClipRRect(
      borderRadius: borderRadius,
      child: ColoredBox(
        color: hasSource
            ? c.photoStage
            : categoryFallbackStyleFor(category, c).surface,
        child: content,
      ),
    );
  }

  Widget _placeholder() {
    return _CategoryFallbackArtwork(
      category: category,
      compact: compact,
      label: fallbackLabel,
    );
  }
}

/// Attempt-scoped remote image provider that isolates retries in [ImageCache]
/// without mutating request URLs or embedding raw tokens in cache keys.
@immutable
class _ScopedRemoteImageProvider
    extends ImageProvider<_ScopedRemoteImageProvider> {
  const _ScopedRemoteImageProvider({
    required this.url,
    required this.authed,
    required this.attempt,
    this.cacheScope = 'pub',
    this.headers,
  });

  final String url;
  final bool authed;
  final int attempt;
  final String cacheScope;
  final Map<String, String>? headers;

  // Server upload cap is 10 MiB; allow headroom up to 16 MiB after expansion.
  static const int _maxResponseBytes = 16 * 1024 * 1024;
  static const int _maxPublicRedirects = 3;
  static const int _maxDecodeDimension = 2048;
  static const Duration _connectTimeout = Duration(seconds: 10);
  static const Duration _requestDeadline = Duration(seconds: 20);

  static final HttpClient _sharedHttpClient = HttpClient()
    ..autoUncompress = false
    ..connectionTimeout = _connectTimeout;

  static HttpClient get _httpClient {
    HttpClient? client;
    assert(() {
      if (debugNetworkImageHttpClientProvider != null) {
        client = debugNetworkImageHttpClientProvider!();
      }
      return true;
    }());
    return client ?? _sharedHttpClient;
  }

  static bool _isRedirectStatus(int statusCode) {
    return statusCode == HttpStatus.movedPermanently ||
        statusCode == HttpStatus.found ||
        statusCode == HttpStatus.seeOther ||
        statusCode == HttpStatus.temporaryRedirect ||
        statusCode == HttpStatus.permanentRedirect;
  }

  static Duration _remainingDeadline(Stopwatch stopwatch, String origin) {
    final remaining = _requestDeadline - stopwatch.elapsed;
    if (remaining <= Duration.zero) {
      throw _RemoteImageException('图片加载超时', origin: origin);
    }
    return remaining;
  }

  static void _abortRequestSafely(HttpClientRequest request) {
    try {
      request.abort();
    } catch (_) {
      // Test fakes may not implement abort().
    }
  }

  static void _discardResponse(HttpClientResponse response) {
    final sub = response.listen(
      (_) {},
      onError: (Object _) {},
      cancelOnError: true,
    );
    unawaited(sub.cancel().catchError((Object _) {}));
  }

  static Future<Uint8List> _readResponseBounded(
    HttpClientResponse response, {
    required Duration timeout,
    required int maxBytes,
    required String origin,
    required StreamController<ImageChunkEvent> chunkEvents,
  }) async {
    final contentLength = response.contentLength;
    if (contentLength > maxBytes) {
      _discardResponse(response);
      throw _RemoteImageException('图片体积超过限制', origin: origin);
    }
    if (timeout <= Duration.zero) {
      _discardResponse(response);
      throw _RemoteImageException('图片加载超时', origin: origin);
    }

    final isCompressed =
        response.compressionState ==
        HttpClientResponseCompressionState.compressed;
    final expectedTotalBytes = !isCompressed && contentLength >= 0
        ? contentLength
        : null;

    final builder = BytesBuilder(copy: false);
    final completer = Completer<Uint8List>();
    StreamSubscription<List<int>>? sub;
    Timer? timer;
    var wireBytes = 0;
    var expandedBytes = 0;
    var settled = false;
    var shouldCancel = false;

    void fail(Object error) {
      if (settled) return;
      settled = true;
      timer?.cancel();
      builder.clear();
      final currentSub = sub;
      if (currentSub != null) {
        unawaited(currentSub.cancel().catchError((Object _) {}));
      } else {
        shouldCancel = true;
      }
      completer.completeError(error);
    }

    void succeed() {
      if (settled) return;
      settled = true;
      timer?.cancel();
      completer.complete(builder.takeBytes());
    }

    void appendExpanded(List<int> chunk) {
      if (settled || chunk.isEmpty) return;
      expandedBytes += chunk.length;
      if (expandedBytes > maxBytes) {
        fail(_RemoteImageException('图片体积超过限制', origin: origin));
        throw const _AbortReadSignal();
      }
      builder.add(chunk);
      if (!chunkEvents.isClosed) {
        chunkEvents.add(
          ImageChunkEvent(
            cumulativeBytesLoaded: expandedBytes,
            expectedTotalBytes: expectedTotalBytes,
          ),
        );
      }
    }

    final Sink<List<int>>? gzipInputSink = isCompressed
        ? gzip.decoder.startChunkedConversion(_CallbackByteSink(appendExpanded))
        : null;

    timer = Timer(timeout, () {
      fail(_RemoteImageException('图片加载超时', origin: origin));
    });

    sub = response.listen(
      (List<int> chunk) {
        if (settled || chunk.isEmpty) return;
        wireBytes += chunk.length;
        if (wireBytes > maxBytes) {
          fail(_RemoteImageException('图片体积超过限制', origin: origin));
          return;
        }
        if (gzipInputSink != null) {
          try {
            gzipInputSink.add(chunk);
          } on _AbortReadSignal {
            return;
          } catch (_) {
            fail(_RemoteImageException('图片解压失败', origin: origin));
          }
          return;
        }
        try {
          appendExpanded(chunk);
        } on _AbortReadSignal {
          return;
        }
      },
      onError: (Object error, StackTrace _) {
        fail(_wrapError(error, origin));
      },
      onDone: () {
        if (settled) return;
        if (gzipInputSink != null) {
          try {
            gzipInputSink.close();
          } on _AbortReadSignal {
            return;
          } catch (_) {
            fail(_RemoteImageException('图片解压失败', origin: origin));
            return;
          }
        }
        if (settled) return;
        succeed();
      },
      cancelOnError: true,
    );

    if (shouldCancel) {
      unawaited(sub.cancel().catchError((Object _) {}));
    }
    return completer.future;
  }

  static ui.TargetImageSize _targetImageSize(
    int intrinsicWidth,
    int intrinsicHeight,
  ) {
    if (intrinsicWidth <= 0 || intrinsicHeight <= 0) {
      return const ui.TargetImageSize();
    }
    if (intrinsicWidth <= _maxDecodeDimension &&
        intrinsicHeight <= _maxDecodeDimension) {
      return const ui.TargetImageSize();
    }
    // Constrain only the longer side so the engine preserves aspect ratio.
    if (intrinsicWidth >= intrinsicHeight) {
      return const ui.TargetImageSize(width: _maxDecodeDimension);
    }
    return const ui.TargetImageSize(height: _maxDecodeDimension);
  }

  static _RemoteImageException _wrapError(Object error, String origin) {
    if (error is _RemoteImageException) return error;
    if (error is TimeoutException) {
      return _RemoteImageException('图片加载超时', origin: origin);
    }
    if (error is SocketException) {
      return _RemoteImageException('网络连接失败', origin: origin);
    }
    if (error is TlsException) {
      return _RemoteImageException('安全连接失败', origin: origin);
    }
    if (error is HttpException) {
      return _RemoteImageException('HTTP 请求失败', origin: origin);
    }
    if (error is FormatException) {
      return _RemoteImageException('图片数据无效', origin: origin);
    }
    return _RemoteImageException('图片加载失败', origin: origin);
  }

  Future<HttpClientResponse> _openResponse(
    _ScopedRemoteImageProvider key, {
    required HttpClient client,
    required Stopwatch stopwatch,
    required String origin,
  }) async {
    final initialUri = Uri.tryParse(key.url);
    if (initialUri == null ||
        !initialUri.hasScheme ||
        initialUri.host.isEmpty) {
      throw _RemoteImageException('图片地址无效', origin: origin);
    }

    var currentUri = initialUri;
    var redirectsFollowed = 0;

    while (true) {
      final connectTimeout = _remainingDeadline(stopwatch, origin);
      final requestFuture = client.getUrl(currentUri);
      final HttpClientRequest request;
      try {
        request = await requestFuture.timeout(connectTimeout);
      } catch (_) {
        unawaited(
          requestFuture.then<void>(_abortRequestSafely, onError: (Object _) {}),
        );
        rethrow;
      }

      final HttpClientResponse response;
      try {
        request.followRedirects = false;
        if (key.authed && redirectsFollowed == 0) {
          key.headers?.forEach((String name, String value) {
            request.headers.add(name, value);
          });
        }
        final headerTimeout = _remainingDeadline(stopwatch, origin);
        final responseFuture = request.close();
        try {
          response = await responseFuture.timeout(headerTimeout);
        } catch (_) {
          unawaited(
            responseFuture.then<void>(_discardResponse, onError: (Object _) {}),
          );
          rethrow;
        }
      } catch (_) {
        _abortRequestSafely(request);
        rethrow;
      }

      if (!_isRedirectStatus(response.statusCode)) {
        return response;
      }

      _discardResponse(response);
      if (key.authed) {
        throw _RemoteImageException('不允许认证图片重定向', origin: origin);
      }
      if (redirectsFollowed >= _maxPublicRedirects) {
        throw _RemoteImageException('图片重定向次数过多', origin: origin);
      }
      final location = response.headers
          .value(HttpHeaders.locationHeader)
          ?.trim();
      if (location == null || location.isEmpty) {
        throw _RemoteImageException('图片重定向无效', origin: origin);
      }
      final parsedLocation = Uri.tryParse(location);
      if (parsedLocation == null) {
        throw _RemoteImageException('图片重定向无效', origin: origin);
      }
      final nextUri = currentUri.resolveUri(parsedLocation);
      if (nextUri.scheme.toLowerCase() != 'https' ||
          nextUri.host.isEmpty ||
          nextUri.userInfo.isNotEmpty) {
        throw _RemoteImageException('不允许不安全的图片重定向', origin: origin);
      }
      currentUri = nextUri;
      redirectsFollowed++;
    }
  }

  @override
  Future<_ScopedRemoteImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) {
    return SynchronousFuture<_ScopedRemoteImageProvider>(this);
  }

  @override
  ImageStreamCompleter loadImage(
    _ScopedRemoteImageProvider key,
    ImageDecoderCallback decode,
  ) {
    final chunkEvents = StreamController<ImageChunkEvent>();
    final completer = MultiFrameImageStreamCompleter(
      codec: _loadAsync(key, chunkEvents, decode: decode),
      chunkEvents: chunkEvents.stream,
      scale: 1.0,
      debugLabel: resolvedLabel,
    );
    // Keep a one-shot listener attached so a superseded in-flight request that
    // fails late after widget unmount/eviction cannot surface an unhandled error.
    late final ImageStreamListener guardListener;
    guardListener = ImageStreamListener(
      (ImageInfo info, bool synchronousCall) {
        info.dispose();
        completer.removeListener(guardListener);
      },
      onError: (Object exception, StackTrace? stackTrace) {
        completer.removeListener(guardListener);
      },
    );
    completer.addListener(guardListener);
    return completer;
  }

  Future<ui.Codec> _loadAsync(
    _ScopedRemoteImageProvider key,
    StreamController<ImageChunkEvent> chunkEvents, {
    required ImageDecoderCallback decode,
  }) async {
    final origin = resolvedLabel;
    final stopwatch = Stopwatch()..start();
    try {
      assert(key == this);
      final diskCache = ProductPhotoStage._activeDiskCache;
      if (diskCache != null) {
        final cachedBytes = await diskCache.read(
          scopeKey: key.cacheScope,
          url: key.url,
        );
        if (cachedBytes != null && cachedBytes.isNotEmpty) {
          try {
            final cachedBuffer = await ui.ImmutableBuffer.fromUint8List(
              cachedBytes,
            );
            return await decode(cachedBuffer, getTargetSize: _targetImageSize);
          } catch (_) {
            unawaited(diskCache.evict(scopeKey: key.cacheScope, url: key.url));
          }
        }
      }

      final response = await _openResponse(
        key,
        client: _httpClient,
        stopwatch: stopwatch,
        origin: origin,
      );
      if (response.statusCode != HttpStatus.ok) {
        _discardResponse(response);
        throw _RemoteImageException(
          'HTTP ${response.statusCode}',
          origin: origin,
        );
      }

      final bytes = await _readResponseBounded(
        response,
        timeout: _remainingDeadline(stopwatch, origin),
        maxBytes: _maxResponseBytes,
        origin: origin,
        chunkEvents: chunkEvents,
      );
      if (bytes.isEmpty) {
        throw _RemoteImageException('图片内容为空', origin: origin);
      }
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      final codec = await decode(buffer, getTargetSize: _targetImageSize);
      if (diskCache != null) {
        unawaited(
          diskCache.write(scopeKey: key.cacheScope, url: key.url, bytes: bytes),
        );
      }
      return codec;
    } catch (e) {
      // Evict only this scoped attempt key so a late failure on an obsolete
      // request can never evict a newer attempt's cached image.
      scheduleMicrotask(() {
        PaintingBinding.instance.imageCache.evict(key);
      });
      throw _wrapError(e, origin);
    } finally {
      unawaited(chunkEvents.close());
    }
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is _ScopedRemoteImageProvider &&
        other.url == url &&
        other.authed == authed &&
        other.attempt == attempt &&
        other.cacheScope == cacheScope;
  }

  @override
  int get hashCode => Object.hash(url, authed, attempt, cacheScope);

  String get resolvedLabel {
    final uri = Uri.tryParse(url);
    if (uri != null &&
        (uri.isScheme('http') || uri.isScheme('https')) &&
        uri.host.isNotEmpty) {
      return uri.origin;
    }
    return 'remote-image';
  }

  @override
  String toString() =>
      '${objectRuntimeType(this, '_ScopedRemoteImageProvider')}($resolvedLabel, authed: $authed, attempt: $attempt)';
}

/// Sanitized remote image failure carrying only origin and reason (never paths,
/// queries, or credentials).
class _RemoteImageException implements Exception {
  const _RemoteImageException(this.message, {required this.origin});

  final String message;
  final String origin;

  @override
  String toString() => 'RemoteImageException($origin): $message';
}

/// Internal sentinel used to stop chunked gzip decompression immediately when
/// the expanded byte limit is exceeded.
class _AbortReadSignal {
  const _AbortReadSignal();
}

/// Lightweight [Sink] adapter forwarding decoded byte chunks to a callback.
class _CallbackByteSink implements Sink<List<int>> {
  const _CallbackByteSink(this._onAdd);

  final void Function(List<int> chunk) _onAdd;

  @override
  void add(List<int> data) => _onAdd(data);

  @override
  void close() {}
}

class _CategoryFallbackArtwork extends StatelessWidget {
  const _CategoryFallbackArtwork({
    required this.category,
    required this.compact,
    this.label,
  });

  final String category;
  final bool compact;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    final style = categoryFallbackStyleFor(category, c);
    final caption = (label ?? category).trim();

    return ColoredBox(
      color: style.surface,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final hasBoundedW = constraints.hasBoundedWidth;
          final hasBoundedH = constraints.hasBoundedHeight;
          final w = hasBoundedW ? constraints.maxWidth : 120.0;
          final h = hasBoundedH ? constraints.maxHeight : 120.0;
          final minSide = math.min(w, h);
          final isTiny = compact || minSide <= 68;

          final Widget inner;
          if (isTiny) {
            final iconSize = (minSide * 0.42).clamp(18.0, 26.0);
            inner = Center(
              child: Icon(style.icon, size: iconSize, color: style.iconColor),
            );
          } else {
            final badgeSize = (minSide * 0.42).clamp(44.0, 62.0);
            final iconSize = (badgeSize * 0.48).clamp(22.0, 30.0);
            final scaledCaptionHeight =
                MediaQuery.textScalerOf(context).scale(11.5) * 1.6;
            final showCaption =
                caption.isNotEmpty &&
                w >= 96 &&
                h >= badgeSize + scaledCaptionHeight + 26;

            inner = Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: badgeSize,
                      height: badgeSize,
                      decoration: BoxDecoration(
                        color: style.badgeSurface,
                        borderRadius: BorderRadius.circular(badgeSize * 0.30),
                        border: Border.all(color: style.accentLine, width: 0.7),
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        style.icon,
                        size: iconSize,
                        color: style.iconColor,
                      ),
                    ),
                    if (showCaption) ...[
                      const SizedBox(height: 8),
                      Text(
                        caption,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          letterSpacing: 0.2,
                          color: c.inkTertiary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          }

          final content = Stack(
            alignment: Alignment.center,
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _ArchivalMotifPainter(
                    lineColor: style.accentLine,
                    compact: isTiny,
                  ),
                ),
              ),
              inner,
            ],
          );

          if (!hasBoundedW || !hasBoundedH) {
            return SizedBox(width: w, height: h, child: content);
          }
          return SizedBox.expand(child: content);
        },
      ),
    );
  }
}

/// Subtle archival corner ticks painted on empty photo fallback surfaces.
class _ArchivalMotifPainter extends CustomPainter {
  const _ArchivalMotifPainter({required this.lineColor, required this.compact});

  final Color lineColor;
  final bool compact;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 32 || size.height < 32) return;
    final paint = Paint()
      ..color = lineColor
      ..strokeWidth = 0.8
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    if (compact) {
      final inset = math.min(size.width, size.height) * 0.14;
      final r = math.max(4.0, math.min(size.width, size.height) * 0.16);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            inset,
            inset,
            size.width - inset * 2,
            size.height - inset * 2,
          ),
          Radius.circular(r),
        ),
        paint,
      );
      return;
    }

    // Minimalist archival viewfinder corner brackets
    final margin = math.min(size.width, size.height) * 0.11;
    final arm = (math.min(size.width, size.height) * 0.08).clamp(7.0, 13.0);
    final left = margin;
    final top = margin;
    final right = size.width - margin;
    final bottom = size.height - margin;

    // Top-left
    canvas.drawLine(Offset(left, top + arm), Offset(left, top), paint);
    canvas.drawLine(Offset(left, top), Offset(left + arm, top), paint);
    // Top-right
    canvas.drawLine(Offset(right - arm, top), Offset(right, top), paint);
    canvas.drawLine(Offset(right, top), Offset(right, top + arm), paint);
    // Bottom-left
    canvas.drawLine(Offset(left, bottom - arm), Offset(left, bottom), paint);
    canvas.drawLine(Offset(left, bottom), Offset(left + arm, bottom), paint);
    // Bottom-right
    canvas.drawLine(Offset(right - arm, bottom), Offset(right, bottom), paint);
    canvas.drawLine(Offset(right, bottom), Offset(right, bottom - arm), paint);
  }

  @override
  bool shouldRepaint(covariant _ArchivalMotifPainter old) =>
      old.lineColor != lineColor || old.compact != compact;
}

/// Minimalist 1.6px depreciation curve painter (no loud gradients or grids).
class CostSparkline extends StatelessWidget {
  const CostSparkline({
    super.key,
    required this.netCost,
    required this.heldDays,
  });

  final double netCost;
  final int heldDays;

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    return SizedBox(
      height: 54,
      width: double.infinity,
      child: CustomPaint(
        painter: _CostSparklinePainter(
          netCost: netCost,
          heldDays: math.max(1, heldDays),
          strokeColor: c.ink,
          baselineColor: c.hairline,
        ),
      ),
    );
  }
}

class _CostSparklinePainter extends CustomPainter {
  _CostSparklinePainter({
    required this.netCost,
    required this.heldDays,
    required this.strokeColor,
    required this.baselineColor,
  });

  final double netCost;
  final int heldDays;
  final Color strokeColor;
  final Color baselineColor;

  @override
  void paint(Canvas canvas, Size size) {
    final basePaint = Paint()
      ..color = baselineColor
      ..strokeWidth = 1;
    canvas.drawLine(
      Offset(0, size.height - 6),
      Offset(size.width, size.height - 6),
      basePaint,
    );

    const steps = 16;
    final minDay = math.max(1, (heldDays * 0.1).floor());
    final values = List<double>.generate(steps + 1, (i) {
      final d = math.max(
        1,
        (minDay + (heldDays - minDay) * (i / steps)).round(),
      );
      return netCost / d;
    });

    final hi = values.first;
    final lo = values.last * 0.9;
    final span = math.max(1.0, hi - lo);

    final path = Path();
    for (var i = 0; i <= steps; i++) {
      final x = 4 + (size.width - 8) * (i / steps);
      final y = 6 + (size.height - 14) * (1 - (values[i] - lo) / span);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }

    final linePaint = Paint()
      ..color = strokeColor
      ..strokeWidth = 1.6
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, linePaint);
  }

  @override
  bool shouldRepaint(covariant _CostSparklinePainter old) =>
      old.netCost != netCost ||
      old.heldDays != heldDays ||
      old.strokeColor != strokeColor;
}

class SpecRow extends StatelessWidget {
  const SpecRow({
    super.key,
    required this.label,
    required this.value,
    this.showDivider = true,
    this.valueColor,
    this.actionLabel,
    this.onTap,
  });

  final String label;
  final String value;
  final bool showDivider;
  final Color? valueColor;
  final String? actionLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    final trailing = [
      value,
      ?actionLabel,
    ].where((s) => s.isNotEmpty).join('  ·  ');
    final title = Text(
      label,
      style: TextStyle(fontSize: 13.5, color: c.inkSecondary),
    );
    final valueStyle = TextStyle(
      fontSize: 13.5,
      color: valueColor ?? c.ink,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final row = Container(
      decoration: showDivider
          ? BoxDecoration(
              border: Border(top: BorderSide(color: c.hairline, width: 0.6)),
            )
          : null,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Short actions only need their natural width. A long serial number,
          // location or reminder gets a full line of its own below the label.
          final style = DefaultTextStyle.of(context).style.merge(valueStyle);
          final width = TextPainter.computeWidth(
            text: TextSpan(
              text: trailing,
              style: MediaQuery.boldTextOf(context)
                  ? style.copyWith(fontWeight: FontWeight.bold)
                  : style,
            ),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            locale: Localizations.maybeLocaleOf(context),
          );
          const gap = 16.0;
          final limit = (constraints.maxWidth - gap) / 2;
          if (!constraints.hasBoundedWidth ||
              width > limit ||
              trailing.contains('\n')) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: constraints.hasBoundedWidth
                  ? CrossAxisAlignment.stretch
                  : CrossAxisAlignment.start,
              children: [
                title,
                const SizedBox(height: 6),
                Text(trailing, style: valueStyle),
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: title),
              const SizedBox(width: gap),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: limit),
                child: Text(
                  trailing,
                  textAlign: TextAlign.end,
                  style: valueStyle,
                ),
              ),
            ],
          );
        },
      ),
    );
    if (onTap == null) return row;
    return InkWell(onTap: onTap, child: row);
  }
}

class SheetHandle extends StatelessWidget {
  const SheetHandle({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 6),
      child: Center(
        child: Container(
          width: 36,
          height: 4,
          decoration: BoxDecoration(
            color: context.g.ink.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      ),
    );
  }
}

/// Translucent Liquid Glass container with saturation-boosted backdrop blur,
/// crystal-clear meniscus fill, curved upper specular glare, lower caustic
/// bounce, and crisp double-rim edge refraction.
class LiquidGlassSurface extends StatelessWidget {
  const LiquidGlassSurface({
    super.key,
    required this.child,
    this.borderRadius = 29,
    this.padding,
    this.blurSigma = 20,
    this.isCircle = false,
    this.prominent = false,
  });

  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final double blurSigma;
  final bool isCircle;

  /// Slightly stronger frosted backing for high-legibility floating menu pills.
  final bool prominent;

  // ~1.35x saturation boost so colors refracting behind the glass stay vivid
  // rather than turning muddy gray.
  static const List<double> _saturationMatrix = <double>[
    1.275,
    -0.250,
    -0.025,
    0,
    0,
    -0.075,
    1.100,
    -0.025,
    0,
    0,
    -0.075,
    -0.250,
    1.325,
    0,
    0,
    0,
    0,
    0,
    1,
    0,
  ];

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    final dark = c.isDark;
    final br = isCircle
        ? BorderRadius.circular(999)
        : BorderRadius.circular(borderRadius);

    final List<Color> bodyColors;
    if (prominent) {
      bodyColors = dark
          ? const [Color(0xCC1E1F24), Color(0xD416171B), Color(0xDA111216)]
          : const [Color(0xB4FFFFFF), Color(0x86FAFBF8), Color(0xA0FFFFFF)];
    } else {
      bodyColors = dark
          ? const [Color(0x7423242A), Color(0x7E17181C), Color(0x86111216)]
          : const [Color(0x66FFFFFF), Color(0x28FFFFFF), Color(0x44FFFFFF)];
    }

    return CustomPaint(
      painter: _LiquidGlassOuterShadowPainter(
        radius: isCircle ? -1 : borderRadius,
        dark: dark,
      ),
      child: ClipRRect(
        borderRadius: br,
        child: BackdropFilter(
          filter: ui.ImageFilter.compose(
            outer: ui.ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
            inner: const ColorFilter.matrix(_saturationMatrix),
          ),
          child: CustomPaint(
            painter: _LiquidGlassUnderGlowPainter(
              radius: isCircle ? -1 : borderRadius,
              dark: dark,
            ),
            foregroundPainter: _LiquidGlassRimPainter(
              radius: isCircle ? -1 : borderRadius,
              dark: dark,
              isCircle: isCircle,
            ),
            child: Container(
              padding: padding,
              decoration: BoxDecoration(
                borderRadius: br,
                gradient: LinearGradient(
                  begin: dark ? Alignment.topCenter : Alignment.topLeft,
                  end: dark ? Alignment.bottomCenter : Alignment.bottomRight,
                  colors: bodyColors,
                  stops: const [0.0, 0.50, 1.0],
                ),
              ),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

/// Paints soft ambient & contact shadows strictly OUTSIDE the glass silhouette
/// so [BackdropFilter] never blurs a dark self-shadow through the crystal body.
class _LiquidGlassOuterShadowPainter extends CustomPainter {
  const _LiquidGlassOuterShadowPainter({
    required this.radius,
    required this.dark,
  });

  final double radius;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final r = radius < 0 ? math.min(size.width, size.height) / 2 : radius;
    final shape = Path()
      ..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(r)));

    canvas.save();
    // Clip out the interior of the glass so shadows fall ONLY outside the rim
    final outerBounds = Path()..addRect(rect.inflate(48));
    final outsideOnly = Path.combine(
      PathOperation.difference,
      outerBounds,
      shape,
    );
    canvas.clipPath(outsideOnly);

    canvas.drawPath(
      shape.shift(Offset(0, dark ? 5 : 6)),
      Paint()
        ..color = (dark ? Colors.black : const Color(0xFF141B19)).withValues(
          alpha: dark ? 0.34 : 0.11,
        )
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, dark ? 12 : 13),
    );
    canvas.drawPath(
      shape.shift(const Offset(0, 2)),
      Paint()
        ..color = (dark ? Colors.black : const Color(0xFF141B19)).withValues(
          alpha: dark ? 0.22 : 0.06,
        )
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _LiquidGlassOuterShadowPainter old) =>
      old.radius != radius || old.dark != dark;
}

/// Paints soft internal optical depth & prismatic glass whisper behind content.
class _LiquidGlassUnderGlowPainter extends CustomPainter {
  const _LiquidGlassUnderGlowPainter({
    required this.radius,
    required this.dark,
  });

  final double radius;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    if (dark) {
      // Dark obsidian glass: whisper-subtle cool optical sheen only, zero milky fog
      canvas.drawRect(
        rect,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0x0BFFFFFF), Colors.transparent, Color(0x06D4E4FF)],
            stops: [0.0, 0.42, 1.0],
          ).createShader(rect),
      );
      return;
    }

    // Light crystal glass: delicate prismatic dispersion + lower bevel bounce
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0x1ADDF0EC), Colors.transparent, Color(0x16D8E6F8)],
        ).createShader(rect),
    );
    final bottomGlow = Rect.fromLTWH(
      0,
      size.height * 0.72,
      size.width,
      size.height * 0.28,
    );
    canvas.drawRect(
      bottomGlow,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: 0.0),
            Colors.white.withValues(alpha: 0.34),
          ],
        ).createShader(bottomGlow),
    );
  }

  @override
  bool shouldRepaint(covariant _LiquidGlassUnderGlowPainter old) =>
      old.radius != radius || old.dark != dark;
}

/// Paints seamless upper curved-lens sheen + inner refraction bevel + crisp edge.
class _LiquidGlassRimPainter extends CustomPainter {
  const _LiquidGlassRimPainter({
    required this.radius,
    required this.dark,
    required this.isCircle,
  });

  final double radius;
  final bool dark;
  final bool isCircle;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final r = radius < 0 ? math.min(size.width, size.height) / 2 : radius;

    if (dark) {
      // 1. Hair-thin wet-obsidian top meniscus luster (never turns the body gray)
      final topGlint = Rect.fromLTWH(0, 0, size.width, size.height * 0.18);
      canvas.drawRect(
        topGlint,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.white.withValues(alpha: 0.075),
              Colors.white.withValues(alpha: 0.0),
            ],
          ).createShader(topGlint),
      );

      // 2. Single surgical specular rim catching light at top-left & bottom-right
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          rect.deflate(0.95),
          Radius.circular(math.max(0, r - 0.7)),
        ),
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Colors.white.withValues(alpha: 0.32),
              Colors.white.withValues(alpha: 0.07),
              Colors.white.withValues(alpha: 0.05),
              Colors.white.withValues(alpha: 0.16),
            ],
            stops: const [0.0, 0.30, 0.72, 1.0],
          ).createShader(rect)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0,
      );

      // 3. Precision dark outer contour so smoked glass separates cleanly over bright cards
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect.deflate(0.25), Radius.circular(r)),
        Paint()
          ..color = Colors.black.withValues(alpha: 0.55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.75,
      );
      return;
    }

    // Light crystal mode
    // 1. Soft upper meniscus gloss hugging the top curvature
    final topSheenRect = Rect.fromLTWH(0, 0, size.width, size.height * 0.42);
    canvas.drawRect(
      topSheenRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: 0.48),
            Colors.white.withValues(alpha: 0.10),
            Colors.white.withValues(alpha: 0.0),
          ],
          stops: const [0.0, 0.50, 1.0],
        ).createShader(topSheenRect),
    );

    // 2. Soft interior refractive thickness halo (inner bevel ring)
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        rect.deflate(2.2),
        Radius.circular(math.max(0, r - 2.0)),
      ),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: 0.78),
            Colors.white.withValues(alpha: 0.10),
            Colors.white.withValues(alpha: 0.56),
          ],
        ).createShader(rect)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.4),
    );

    // 3. Sharp directional specular rim (top-left & bottom-right chamfered edge light)
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        rect.deflate(0.95),
        Radius.circular(math.max(0, r - 0.6)),
      ),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: 0.98),
            Colors.white.withValues(alpha: 0.34),
            Colors.white.withValues(alpha: 0.28),
            Colors.white.withValues(alpha: 0.88),
          ],
          stops: const [0.0, 0.36, 0.66, 1.0],
        ).createShader(rect)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.35,
    );

    // 4. Razor-crisp outer defining hairline so glass contour stays crisp on any background
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect.deflate(0.35), Radius.circular(r)),
      Paint()
        ..color = const Color(0x22171A19)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.75,
    );
  }

  @override
  bool shouldRepaint(covariant _LiquidGlassRimPainter old) =>
      old.radius != radius || old.dark != dark || old.isCircle != isCircle;
}

/// Descriptor for a tab inside [LiquidGlassTabBar].
class LiquidGlassTabItem {
  const LiquidGlassTabItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
  });

  final IconData icon;
  final IconData activeIcon;
  final String label;
}

/// Floating Liquid Glass tab bar with a continuous spring-driven sliding pill,
/// velocity-based fluid stretching, dynamic specular shimmer, icon crossfading,
/// and horizontal scrub gesture support.
class LiquidGlassTabBar extends StatefulWidget {
  const LiquidGlassTabBar({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelect,
    this.height = 58.0,
    this.borderRadius = 29.0,
    this.horizontalPadding = 5.0,
  }) : assert(items.length > 0);

  final List<LiquidGlassTabItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final double height;
  final double borderRadius;
  final double horizontalPadding;

  @override
  State<LiquidGlassTabBar> createState() => _LiquidGlassTabBarState();
}

class _LiquidGlassTabBarState extends State<LiquidGlassTabBar>
    with TickerProviderStateMixin {
  static final SpringDescription _glideSpring =
      SpringDescription.withDampingRatio(
        mass: 1.0,
        stiffness: 290.0,
        ratio: 0.80,
      );
  static const Tolerance _springTolerance = Tolerance(
    distance: 0.0015,
    velocity: 0.005,
  );

  late final AnimationController _posCtrl;
  late final AnimationController _energyCtrl;
  int? _pressedIndex;
  bool _dragging = false;
  double _dragVelocity = 0.0;
  int _dragLastHovered = 0;
  int? _lastDragMicros;

  @override
  void initState() {
    super.initState();
    final initial = widget.selectedIndex.clamp(0, widget.items.length - 1);
    _posCtrl = AnimationController.unbounded(
      vsync: this,
      value: initial.toDouble(),
    );
    _energyCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 130),
      reverseDuration: const Duration(milliseconds: 280),
    );
    _dragLastHovered = initial;
  }

  @override
  void didUpdateWidget(covariant LiquidGlassTabBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selectedIndex != oldWidget.selectedIndex && !_dragging) {
      _animateTo(widget.selectedIndex);
    }
  }

  @override
  void dispose() {
    _posCtrl.dispose();
    _energyCtrl.dispose();
    super.dispose();
  }

  void _animateTo(int targetIndex, {double? initialVelocity}) {
    final target = targetIndex.clamp(0, widget.items.length - 1);
    final disableAnimations =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (disableAnimations) {
      _posCtrl.value = target.toDouble();
      return;
    }
    final velocity = (initialVelocity ?? _posCtrl.velocity).clamp(-22.0, 22.0);
    final sim = SpringSimulation(
      _glideSpring,
      _posCtrl.value,
      target.toDouble(),
      velocity,
      snapToEnd: true,
      tolerance: _springTolerance,
    );
    _posCtrl.animateWith(sim);
  }

  double _rubberBand(double value, double min, double max) {
    const maxOvershoot = 0.22;
    if (value < min) {
      final delta = min - value;
      return min - (delta * maxOvershoot) / (delta + maxOvershoot * 3.0);
    }
    if (value > max) {
      final delta = value - max;
      return max + (delta * maxOvershoot) / (delta + maxOvershoot * 3.0);
    }
    return value;
  }

  void _handleDragStart(DragStartDetails details, double slotWidth) {
    final count = widget.items.length;
    if (slotWidth <= 0 || count <= 0) return;
    _posCtrl.stop();
    setState(() {
      _dragging = true;
      _pressedIndex = null;
    });
    _dragVelocity = 0.0;
    _dragLastHovered = widget.selectedIndex.clamp(0, count - 1);
    _lastDragMicros = details.sourceTimeStamp?.inMicroseconds;
    _energyCtrl.animateTo(1.0, curve: Curves.easeOutCubic);
    final rawPos = details.localPosition.dx / slotWidth - 0.5;
    _posCtrl.value = _rubberBand(rawPos, 0.0, (count - 1).toDouble());
  }

  void _handleDragUpdate(DragUpdateDetails details, double slotWidth) {
    final count = widget.items.length;
    if (!_dragging || slotWidth <= 0 || count <= 0) return;
    final rawPos = details.localPosition.dx / slotWidth - 0.5;
    final nextPos = _rubberBand(rawPos, 0.0, (count - 1).toDouble());
    final micros = details.sourceTimeStamp?.inMicroseconds;
    if (micros != null && _lastDragMicros != null) {
      final dt = (micros - _lastDragMicros!) / 1e6;
      if (dt > 0) {
        final instantVel = ((nextPos - _posCtrl.value) / dt).clamp(-18.0, 18.0);
        _dragVelocity = _dragVelocity * 0.65 + instantVel * 0.35;
      }
    }
    _lastDragMicros = micros;
    _posCtrl.value = nextPos;
    final hovered = nextPos.round().clamp(0, count - 1);
    if (hovered != _dragLastHovered) {
      _dragLastHovered = hovered;
      HapticFeedback.selectionClick();
    }
  }

  void _handleDragEnd(DragEndDetails details, double slotWidth) {
    final count = widget.items.length;
    if (!_dragging || slotWidth <= 0 || count <= 0) return;
    final velSlotsPerSec = (details.velocity.pixelsPerSecond.dx / slotWidth)
        .clamp(-16.0, 16.0);
    final target = (_posCtrl.value + velSlotsPerSec * 0.06).round().clamp(
      0,
      count - 1,
    );
    setState(() {
      _dragging = false;
    });
    _dragVelocity = 0.0;
    _lastDragMicros = null;
    _energyCtrl.animateTo(0.0, curve: Curves.easeOutCubic);
    _animateTo(target, initialVelocity: velSlotsPerSec);
    widget.onSelect(target);
  }

  void _handleDragCancel() {
    if (!_dragging) return;
    setState(() {
      _dragging = false;
    });
    _dragVelocity = 0.0;
    _lastDragMicros = null;
    _energyCtrl.animateTo(0.0, curve: Curves.easeOutCubic);
    _animateTo(widget.selectedIndex);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    final dark = c.isDark;
    final inactiveColor = dark
        ? Colors.white.withValues(alpha: 0.54)
        : c.inkTertiary;
    final count = widget.items.length;

    return SizedBox(
      height: widget.height,
      child: LiquidGlassSurface(
        borderRadius: widget.borderRadius,
        padding: EdgeInsets.symmetric(horizontal: widget.horizontalPadding),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final slotWidth = constraints.maxWidth / count;
            return GestureDetector(
              behavior: HitTestBehavior.translucent,
              onHorizontalDragStart: (d) => _handleDragStart(d, slotWidth),
              onHorizontalDragUpdate: (d) => _handleDragUpdate(d, slotWidth),
              onHorizontalDragEnd: (d) => _handleDragEnd(d, slotWidth),
              onHorizontalDragCancel: _handleDragCancel,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: IgnorePointer(
                      child: AnimatedBuilder(
                        animation: Listenable.merge([_posCtrl, _energyCtrl]),
                        builder: (_, _) => CustomPaint(
                          painter: _LiquidGlassTabPillPainter(
                            position: _posCtrl.value,
                            velocity: _dragging
                                ? _dragVelocity
                                : _posCtrl.velocity,
                            energy: _energyCtrl.value,
                            count: count,
                            dark: dark,
                          ),
                        ),
                      ),
                    ),
                  ),
                  AnimatedBuilder(
                    animation: _posCtrl,
                    builder: (_, _) {
                      final pos = _posCtrl.value;
                      return Row(
                        children: [
                          for (var i = 0; i < count; i++)
                            _buildTabItem(
                              c: c,
                              item: widget.items[i],
                              index: i,
                              pos: pos,
                              inactiveColor: inactiveColor,
                            ),
                        ],
                      );
                    },
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildTabItem({
    required DuwuColors c,
    required LiquidGlassTabItem item,
    required int index,
    required double pos,
    required Color inactiveColor,
  }) {
    final proximity = Curves.easeOutCubic.transform(
      (1.0 - (pos - index).abs()).clamp(0.0, 1.0),
    );
    final color = Color.lerp(inactiveColor, c.ink, proximity)!;
    final pressed = _pressedIndex == index;

    final Widget iconWidget;
    if (proximity <= 0.01) {
      iconWidget = Icon(item.icon, size: 20, color: color);
    } else if (proximity >= 0.99) {
      iconWidget = Icon(item.activeIcon, size: 20, color: color);
    } else {
      iconWidget = SizedBox(
        width: 20,
        height: 20,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Opacity(
              opacity: (1.0 - proximity).clamp(0.0, 1.0),
              child: Icon(item.icon, size: 20, color: color),
            ),
            Opacity(
              opacity: proximity,
              child: Icon(item.activeIcon, size: 20, color: color),
            ),
          ],
        ),
      );
    }

    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) {
          if (_pressedIndex != index) {
            setState(() => _pressedIndex = index);
          }
        },
        onTapUp: (_) {
          if (_pressedIndex == index) {
            setState(() => _pressedIndex = null);
          }
        },
        onTapCancel: () {
          if (_pressedIndex == index) {
            setState(() => _pressedIndex = null);
          }
        },
        onTap: () {
          if (index != widget.selectedIndex) {
            HapticFeedback.selectionClick();
            _animateTo(index);
          }
          widget.onSelect(index);
        },
        child: Semantics(
          button: true,
          selected: widget.selectedIndex == index,
          child: AnimatedScale(
            scale: pressed ? 0.93 : 1.0,
            duration: Duration(milliseconds: pressed ? 90 : 220),
            curve: pressed ? Curves.easeOutCubic : Curves.easeOutBack,
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Transform.scale(
                  scale: 1.0 + 0.045 * proximity,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      iconWidget,
                      const SizedBox(height: 2),
                      Text(
                        item.label,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.lerp(
                            FontWeight.w400,
                            FontWeight.w600,
                            proximity,
                          ),
                          color: color,
                          height: 1.1,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Paints the sliding Liquid Glass selection lens with velocity-driven stretch,
/// soft wall cushioning, directional meniscus shimmer, and crisp rim light.
class _LiquidGlassTabPillPainter extends CustomPainter {
  const _LiquidGlassTabPillPainter({
    required this.position,
    required this.velocity,
    required this.energy,
    required this.count,
    required this.dark,
  });

  final double position;
  final double velocity;
  final double energy;
  final int count;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0 || count <= 0) return;

    final slotWidth = size.width / count;
    final speedFactor = (velocity.abs() / 11.0).clamp(0.0, 1.0);
    final lensEnergy = math.max(energy, speedFactor).clamp(0.0, 1.0);
    final baseHeight = (size.height - 12.0).clamp(36.0, size.height - 6.0);
    final pillHeight = math.min(size.height - 6.0, baseHeight + 3.0 * lensEnergy);
    final extraWidth = slotWidth * (0.18 * speedFactor + 0.05 * energy);
    final pillWidth = (slotWidth + extraWidth).clamp(slotWidth, size.width);
    final trailOffset = (-velocity / 14.0).clamp(-1.0, 1.0) * slotWidth * 0.055;
    final center = (position + 0.5) * slotWidth + trailOffset;

    final minWidth = slotWidth * 0.92;
    var left = (center - pillWidth / 2).clamp(0.0, size.width - minWidth);
    var right = (center + pillWidth / 2).clamp(minWidth, size.width);
    if (right - left < minWidth) {
      if (left <= 0.001) {
        right = math.min(size.width, minWidth);
      } else {
        left = math.max(0.0, size.width - minWidth);
      }
    }

    final top = (size.height - pillHeight) / 2;
    final rect = Rect.fromLTRB(left, top, right, top + pillHeight);
    final rrect = RRect.fromRectAndRadius(
      rect,
      Radius.circular(pillHeight / 2),
    );

    // 1. Soft ambient contact shadow
    if (dark) {
      if (lensEnergy > 0.01) {
        canvas.drawRRect(
          rrect.shift(const Offset(0, 2.0)),
          Paint()
            ..color = Colors.black.withValues(alpha: 0.24 * lensEnergy)
            ..maskFilter = MaskFilter.blur(
              BlurStyle.normal,
              6.0 + 4.0 * lensEnergy,
            ),
        );
      }
    } else {
      canvas.drawRRect(
        rrect.shift(Offset(0, 2.0 + 1.5 * lensEnergy)),
        Paint()
          ..color = Colors.black.withValues(alpha: 0.06 + 0.04 * lensEnergy)
          ..maskFilter = MaskFilter.blur(
            BlurStyle.normal,
            8.0 + 4.0 * lensEnergy,
          ),
      );
    }

    // 2. Translucent glass lens body
    canvas.drawRRect(
      rrect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: dark
              ? [
                  Colors.white.withValues(alpha: 0.17 + 0.07 * lensEnergy),
                  Colors.white.withValues(alpha: 0.08 + 0.04 * lensEnergy),
                ]
              : [
                  Colors.white.withValues(alpha: 0.82 + 0.10 * lensEnergy),
                  Colors.white.withValues(alpha: 0.44 + 0.10 * lensEnergy),
                ],
        ).createShader(rect),
    );

    // 3. Velocity-shifted top meniscus specular sheen
    final highlightShift = (velocity / 12.0).clamp(-1.0, 1.0) * 0.25;
    canvas.save();
    canvas.clipRRect(rrect);
    final sheenRect = Rect.fromLTWH(
      rect.left,
      rect.top,
      rect.width,
      rect.height * 0.56,
    );
    canvas.drawRect(
      sheenRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment(-0.8 + highlightShift, -1.0),
          end: Alignment(0.8 + highlightShift, 1.0),
          colors: dark
              ? [
                  Colors.white.withValues(alpha: 0.02),
                  Colors.white.withValues(alpha: 0.10 + 0.08 * lensEnergy),
                  Colors.white.withValues(alpha: 0.0),
                ]
              : [
                  Colors.white.withValues(alpha: 0.12),
                  Colors.white.withValues(alpha: 0.52 + 0.18 * lensEnergy),
                  Colors.white.withValues(alpha: 0.0),
                ],
          stops: const [0.0, 0.46, 1.0],
        ).createShader(sheenRect),
    );
    canvas.restore();

    // 4. Crisp directional inner rim highlight
    final strokeWidth = dark ? 0.75 : 0.95;
    final rimRRect = rrect.deflate(strokeWidth / 2);
    canvas.drawRRect(
      rimRRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? [
                  Colors.white.withValues(alpha: 0.22 + 0.10 * lensEnergy),
                  Colors.white.withValues(alpha: 0.06),
                  Colors.white.withValues(alpha: 0.14 + 0.06 * lensEnergy),
                ]
              : [
                  Colors.white.withValues(alpha: 0.96),
                  Colors.white.withValues(alpha: 0.45),
                  Colors.white.withValues(alpha: 0.88),
                ],
          stops: const [0.0, 0.50, 1.0],
        ).createShader(rect)
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth,
    );
  }

  @override
  bool shouldRepaint(covariant _LiquidGlassTabPillPainter old) =>
      old.position != position ||
      old.velocity != velocity ||
      old.energy != energy ||
      old.count != count ||
      old.dark != dark;
}

/// Action entry displayed inside [LiquidGlassSpeedDialOverlay].
class LiquidGlassActionItem {
  const LiquidGlassActionItem({
    required this.icon,
    required this.label,
    required this.subtitle,
    required this.onTap,
    this.primary = false,
  });

  final IconData icon;
  final String label;
  final String subtitle;
  final VoidCallback onTap;
  final bool primary;
}

/// Detached circular Liquid Glass "+" button with tactile press compression
/// and smooth 45-degree spring rotation to "×" when [isOpen] is true.
class LiquidGlassAddButton extends StatefulWidget {
  const LiquidGlassAddButton({
    super.key,
    required this.onPressed,
    this.isOpen = false,
    this.tooltip = '添加物品',
    this.size = 58,
  });

  final VoidCallback onPressed;
  final bool isOpen;
  final String tooltip;
  final double size;

  @override
  State<LiquidGlassAddButton> createState() => _LiquidGlassAddButtonState();
}

class _LiquidGlassAddButtonState extends State<LiquidGlassAddButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    return Semantics(
      button: true,
      label: widget.isOpen ? '关闭菜单' : widget.tooltip,
      child: Tooltip(
        message: widget.isOpen ? '关闭' : widget.tooltip,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _pressed = true),
          onTapUp: (_) => setState(() => _pressed = false),
          onTapCancel: () => setState(() => _pressed = false),
          onTap: () {
            HapticFeedback.lightImpact();
            widget.onPressed();
          },
          child: AnimatedScale(
            scale: _pressed ? 0.90 : 1.0,
            duration: Duration(milliseconds: _pressed ? 100 : 240),
            curve: _pressed ? Curves.easeOutCubic : Curves.easeOutBack,
            child: SizedBox(
              width: widget.size,
              height: widget.size,
              child: LiquidGlassSurface(
                isCircle: true,
                child: Center(
                  child: AnimatedRotation(
                    turns: widget.isOpen ? 0.125 : 0.0, // 45 deg
                    duration: const Duration(milliseconds: 300),
                    curve: Curves.easeOutBack,
                    child: Icon(Icons.add_rounded, size: 25, color: c.ink),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Frosted scrim + staggered spring-animated Liquid Glass action pills that fan
/// upward cleanly above [LiquidGlassAddButton].
class LiquidGlassSpeedDialOverlay extends StatefulWidget {
  const LiquidGlassSpeedDialOverlay({
    super.key,
    required this.isOpen,
    required this.actions,
    required this.onDismiss,
    this.bottomOffset = 94,
    this.rightOffset = 16,
  });

  final bool isOpen;
  final List<LiquidGlassActionItem> actions;
  final VoidCallback onDismiss;
  final double bottomOffset;
  final double rightOffset;

  @override
  State<LiquidGlassSpeedDialOverlay> createState() =>
      _LiquidGlassSpeedDialOverlayState();
}

class _LiquidGlassSpeedDialOverlayState
    extends State<LiquidGlassSpeedDialOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
      reverseDuration: const Duration(milliseconds: 190),
      value: widget.isOpen ? 1.0 : 0.0,
    );
  }

  @override
  void didUpdateWidget(covariant LiquidGlassSpeedDialOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isOpen != oldWidget.isOpen) {
      if (widget.isOpen) {
        _ctrl.forward();
      } else {
        _ctrl.reverse();
      }
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        final v = _ctrl.value;
        if (v <= 0.001 && !widget.isOpen) {
          return const IgnorePointer(child: SizedBox.shrink());
        }
        final scrimAlpha = (v * (c.isDark ? 0.58 : 0.68)).clamp(0.0, 0.72);
        final blur = (v * (c.isDark ? 10.0 : 6.0)).clamp(0.0, 10.0);

        return SizedBox.expand(
          child: Stack(
            children: [
              // Frosted dismiss scrim
              Positioned.fill(
                child: ClipRect(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onDismiss,
                    child: BackdropFilter(
                      filter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
                      child: ColoredBox(
                        color: (c.isDark ? Colors.black : c.canvas).withValues(
                          alpha: scrimAlpha,
                        ),
                      ),
                    ),
                  ),
                ),
              ),

              // Staggered spring action pills anchored above the "+" button
              Positioned(
                right: widget.rightOffset,
                bottom: widget.bottomOffset,
                child: IgnorePointer(
                  ignoring: !widget.isOpen,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      for (var i = 0; i < widget.actions.length; i++)
                        _buildStaggeredPill(
                          c,
                          widget.actions[i],
                          indexFromBottom: widget.actions.length - 1 - i,
                          total: widget.actions.length,
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildStaggeredPill(
    DuwuColors c,
    LiquidGlassActionItem item, {
    required int indexFromBottom,
    required int total,
  }) {
    final start = (indexFromBottom * 0.11).clamp(0.0, 0.45);
    final end = (start + 0.58).clamp(start + 0.1, 1.0);
    final t = Curves.easeOutBack.transform(
      ((_ctrl.value - start) / (end - start)).clamp(0.0, 1.0),
    );
    final opacity = ((_ctrl.value - start) / ((end - start) * 0.65)).clamp(
      0.0,
      1.0,
    );

    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Opacity(
        opacity: opacity,
        child: Transform.translate(
          offset: Offset(0, (1.0 - t) * 20),
          child: Transform.scale(
            scale: 0.86 + t * 0.14,
            alignment: Alignment.centerRight,
            child: _LiquidGlassActionPill(
              item: item,
              onTap: () {
                HapticFeedback.lightImpact();
                widget.onDismiss();
                item.onTap();
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _LiquidGlassActionPill extends StatefulWidget {
  const _LiquidGlassActionPill({required this.item, required this.onTap});

  final LiquidGlassActionItem item;
  final VoidCallback onTap;

  @override
  State<_LiquidGlassActionPill> createState() => _LiquidGlassActionPillState();
}

class _LiquidGlassActionPillState extends State<_LiquidGlassActionPill> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    final item = widget.item;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _pressed ? 0.94 : 1.0,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOutCubic,
        child: LiquidGlassSurface(
          borderRadius: 18,
          blurSigma: 18,
          prominent: true,
          padding: const EdgeInsets.fromLTRB(12, 10, 16, 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: item.primary
                      ? c.actionBg
                      : (c.isDark
                            ? Colors.white.withValues(alpha: 0.09)
                            : c.surfaceSubtle),
                  borderRadius: BorderRadius.circular(11),
                  border: !item.primary && c.isDark
                      ? Border.all(
                          color: Colors.white.withValues(alpha: 0.10),
                          width: 0.6,
                        )
                      : null,
                ),
                alignment: Alignment.center,
                child: Icon(
                  item.icon,
                  size: 18,
                  color: item.primary ? c.actionFg : c.ink,
                ),
              ),
              const SizedBox(width: 11),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.label,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: c.ink,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    item.subtitle,
                    style: TextStyle(
                      fontSize: 11,
                      color: c.isDark ? c.inkSecondary : c.inkTertiary,
                      height: 1.2,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Coordinates launcher shortcuts and incoming shares with active in-memory
/// editing, confirmation, import, and saving flows so drafts are never lost
/// while read-only detail and widget studio routes remain safely navigable.
class ShortcutNavigationGuard {
  ShortcutNavigationGuard._();

  static const String widgetStudioRouteName = '/duwu/widget-studio';
  static const String itemDetailRouteName = '/duwu/item-detail';

  static final Set<bool Function()> _blockers = <bool Function()>{};
  static final Expando<bool> _shortcutPoppableRoutes = Expando<bool>(
    'shortcutPoppableRoute',
  );
  static int _savedItemNoticeEpoch = 0;

  /// Registers a predicate that returns true while an active editor, draft, or
  /// in-flight write must be protected; returns a disposer to unregister it.
  static VoidCallback registerBlocker(bool Function() isBlocking) {
    _blockers.add(isBlocking);
    return () => _blockers.remove(isBlocking);
  }

  /// True if any mounted editor, draft, or saving flow anywhere on the stack
  /// currently protects user state from shortcut-driven route resets.
  static bool get hasActiveBlocker {
    for (final check in List<bool Function()>.of(_blockers)) {
      if (check()) return true;
    }
    return false;
  }

  /// Marks a read-only route (such as ItemDetailPage) as safe to pop on
  /// incoming shortcuts even when pushed without an explicit route name.
  static void markPoppableRoute(Route<dynamic>? route) {
    if (route != null && !route.isFirst) {
      _shortcutPoppableRoutes[route] = true;
    }
  }

  /// Returns true when [route] can be popped back to HomeShell provided no
  /// active blocker is alive underneath.
  static bool isPoppableRoute(Route<dynamic>? route) {
    if (route == null || route.isFirst) return true;
    if (route is PopupRoute) return false;
    final name = route.settings.name;
    if (name == widgetStudioRouteName || name == itemDetailRouteName) {
      return true;
    }
    return _shortcutPoppableRoutes[route] == true;
  }

  /// Peeks the top present route on [navigator] without popping any route.
  static Route<dynamic>? peekTopRoute(NavigatorState navigator) {
    Route<dynamic>? top;
    navigator.popUntil((route) {
      top = route;
      return true;
    });
    return top;
  }

  /// Monotonic token guarding filtered-out saved-item snackbar actions.
  static int get savedItemNoticeEpoch => _savedItemNoticeEpoch;

  /// Invalidates any pending saved-item snackbar action on navigation or edits.
  static int bumpSavedItemNoticeEpoch() => ++_savedItemNoticeEpoch;
}
