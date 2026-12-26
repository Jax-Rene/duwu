import 'dart:async';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:duwu_app/data/services/server_bind_policy.dart';
import 'package:duwu_app/ui/core/theme.dart';
import 'package:duwu_app/ui/core/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// Minimal valid 1x1 transparent PNG.
const List<int> _kTransparentPng = <int>[
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x06,
  0x00,
  0x00,
  0x00,
  0x1F,
  0x15,
  0xC4,
  0x89,
  0x00,
  0x00,
  0x00,
  0x0A,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0x9C,
  0x63,
  0x00,
  0x01,
  0x00,
  0x00,
  0x05,
  0x00,
  0x01,
  0x0D,
  0x0A,
  0x2D,
  0xB4,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
];

class _RecordedRequest {
  const _RecordedRequest(this.uri, this.headers);

  final Uri uri;
  final Map<String, String> headers;
}

class _FakeHttpHeaders implements HttpHeaders {
  final Map<String, String> values = <String, String>{};

  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {
    values[name.toLowerCase()] = value.toString();
  }

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    values[name.toLowerCase()] = value.toString();
  }

  @override
  String? value(String name) => values[name.toLowerCase()];

  @override
  void forEach(void Function(String name, List<String> values) action) {
    values.forEach((k, v) => action(k, <String>[v]));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestByteSink implements Sink<List<int>> {
  const _TestByteSink(this._onAdd);

  final void Function(List<int> chunk) _onAdd;

  @override
  void add(List<int> data) => _onAdd(data);

  @override
  void close() {}
}

class _FakeHttpClientResponse extends Stream<List<int>>
    implements HttpClientResponse {
  _FakeHttpClientResponse(
    this.statusCode,
    this._body, {
    int? contentLength,
    this.compressionState = HttpClientResponseCompressionState.notCompressed,
    Map<String, String> headers = const <String, String>{},
    this.stream,
  }) : _contentLength = contentLength ?? _body.length {
    headers.forEach((k, v) => _headers.set(k, v));
  }

  @override
  final int statusCode;
  final List<int> _body;
  final int _contentLength;
  final Stream<List<int>>? stream;
  final _FakeHttpHeaders _headers = _FakeHttpHeaders();

  @override
  int get contentLength => _contentLength;

  @override
  final HttpClientResponseCompressionState compressionState;

  @override
  bool get isRedirect => false;

  @override
  List<RedirectInfo> get redirects => const <RedirectInfo>[];

  @override
  bool get persistentConnection => false;

  @override
  String get reasonPhrase => statusCode == 200 ? 'OK' : 'Error';

  @override
  HttpHeaders get headers => _headers;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    final source = stream ?? Stream<List<int>>.fromIterable(<List<int>>[_body]);
    return source.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpClientRequest implements HttpClientRequest {
  _FakeHttpClientRequest(this.uri, this._onClose);

  @override
  bool followRedirects = true;

  @override
  final Uri uri;

  @override
  final _FakeHttpHeaders headers = _FakeHttpHeaders();

  final Future<HttpClientResponse> Function(
    Uri uri,
    Map<String, String> headers,
  )
  _onClose;

  @override
  Future<HttpClientResponse> close() {
    if (headers.values.containsKey('authorization')) {
      expect(followRedirects, isFalse);
    }
    return _onClose(uri, Map<String, String>.unmodifiable(headers.values));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpClient implements HttpClient {
  _FakeHttpClient(this._handler);

  final Future<HttpClientResponse> Function(
    Uri uri,
    Map<String, String> headers,
  )
  _handler;

  final List<_RecordedRequest> requests = <_RecordedRequest>[];

  @override
  bool autoUncompress = true;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    return _FakeHttpClientRequest(url, (uri, headers) {
      requests.add(_RecordedRequest(uri, headers));
      return _handler(uri, headers);
    });
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _wrapApp(Widget child, {bool dark = false}) {
  return MaterialApp(
    theme: DuwuTheme.build(dark),
    home: Scaffold(body: child),
  );
}

Future<void> _settleImages(WidgetTester tester) async {
  await tester.pump();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await tester.pump();
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    ProductPhotoStage.setActiveServerConfig(const ServerConfig());
  });

  tearDown(() {
    ProductPhotoStage.setActiveServerConfig(const ServerConfig());
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  });

  testWidgets(
    'Failed authenticated /uploads/ thumbnail recovers on sync refresh epoch while cached image reuses Flutter cache without leaking secrets in keys',
    (tester) async {
      const cfg = ServerConfig(
        baseUrl: 'https://duwu.example.com',
        apiToken: 'tok-secret-999',
      );
      ProductPhotoStage.setActiveServerConfig(cfg);

      var offline = true;
      final client = _FakeHttpClient((uri, headers) async {
        if (uri.path == '/uploads/offline_thumb.png' && offline) {
          throw const SocketException('Network unreachable');
        }
        return _FakeHttpClientResponse(200, _kTransparentPng);
      });

      // Flutter caches its shared HttpClient across zones. Override its debug
      // provider for this test and restore it before the binding's leak check.
      final previous = debugNetworkImageHttpClientProvider;
      debugNetworkImageHttpClientProvider = () => client;
      try {
        await tester.pumpWidget(
          _wrapApp(
            const Row(
              children: [
                SizedBox(
                  width: 80,
                  height: 80,
                  child: ProductPhotoStage(
                    imageUrl: '/uploads/offline_thumb.png',
                    serverBaseUrl: 'https://duwu.example.com',
                    category: '摄影',
                  ),
                ),
                SizedBox(
                  width: 80,
                  height: 80,
                  child: ProductPhotoStage(
                    imageUrl: '/uploads/ok_thumb.png',
                    serverBaseUrl: 'https://duwu.example.com',
                    category: '数码',
                  ),
                ),
              ],
            ),
          ),
        );
        await _settleImages(tester);

        // Offline thumbnail shows fallback; cached thumbnail renders.
        expect(find.byIcon(Icons.photo_camera_outlined), findsOneWidget);
        expect(find.byIcon(Icons.devices_outlined), findsNothing);
        expect(find.byType(RawImage), findsOneWidget);
        expect(
          client.requests
              .where((r) => r.uri.path == '/uploads/offline_thumb.png')
              .length,
          1,
        );
        expect(
          client.requests
              .where((r) => r.uri.path == '/uploads/ok_thumb.png')
              .length,
          1,
        );
        for (final r in client.requests) {
          expect(r.headers['authorization'], 'Bearer tok-secret-999');
        }

        // Widget keys must never include raw API tokens.
        for (final img in tester.widgetList<Image>(find.byType(Image))) {
          expect(img.key.toString(), isNot(contains('tok-secret-999')));
        }

        // Connectivity returns and manual sync succeeds -> refresh epoch bumps.
        offline = false;
        ProductPhotoStage.setActiveServerConfig(cfg, forceRefresh: true);
        await _settleImages(tester);

        // Failed thumbnail retries and recovers; already-succeeded image reuses ImageCache.
        expect(find.byIcon(Icons.photo_camera_outlined), findsNothing);
        expect(find.byType(RawImage), findsNWidgets(2));
        expect(
          client.requests
              .where((r) => r.uri.path == '/uploads/offline_thumb.png')
              .length,
          2,
        );
        expect(
          client.requests
              .where((r) => r.uri.path == '/uploads/ok_thumb.png')
              .length,
          1,
        );
      } finally {
        debugNetworkImageHttpClientProvider = previous;
      }
    },
  );

  testWidgets(
    'Protected media auth is strictly scoped to active validated ServerConfig and safe /uploads/ basenames',
    (tester) async {
      ProductPhotoStage.setActiveServerConfig(
        const ServerConfig(
          baseUrl: 'https://bound.example.com:443/',
          apiToken: 'bound-token',
        ),
      );

      final client = _FakeHttpClient(
        (uri, headers) async => _FakeHttpClientResponse(200, _kTransparentPng),
      );

      // Flutter caches its shared HttpClient across zones. Override its debug
      // provider for this test and restore it before the binding's leak check.
      final previous = debugNetworkImageHttpClientProvider;
      debugNetworkImageHttpClientProvider = () => client;
      try {
        await tester.pumpWidget(
          _wrapApp(
            const Column(
              children: [
                // Matching normalized origin -> receives Authorization
                SizedBox(
                  width: 40,
                  height: 40,
                  child: ProductPhotoStage(
                    imageUrl: '/uploads/valid.png',
                    serverBaseUrl: 'https://BOUND.EXAMPLE.COM',
                  ),
                ),
                // Different origin -> must NOT receive Authorization
                SizedBox(
                  width: 40,
                  height: 40,
                  child: ProductPhotoStage(
                    imageUrl: '/uploads/other.png',
                    serverBaseUrl: 'https://other.example.com',
                  ),
                ),
                // Public HTTPS -> must NOT receive Authorization
                SizedBox(
                  width: 40,
                  height: 40,
                  child: ProductPhotoStage(
                    imageUrl: 'https://cdn.example.com/public.png',
                    serverBaseUrl: 'https://bound.example.com',
                  ),
                ),
                // Unsafe basenames -> blocked without network request
                SizedBox(
                  width: 40,
                  height: 40,
                  child: ProductPhotoStage(
                    imageUrl: '/uploads/../secret.png',
                    serverBaseUrl: 'https://bound.example.com',
                  ),
                ),
                SizedBox(
                  width: 40,
                  height: 40,
                  child: ProductPhotoStage(
                    imageUrl: '/uploads/sub/a.png',
                    serverBaseUrl: 'https://bound.example.com',
                  ),
                ),
                // Unconfirmed LAN HTTP -> blocked without network request
                SizedBox(
                  width: 40,
                  height: 40,
                  child: ProductPhotoStage(
                    imageUrl: '/uploads/lan.png',
                    serverBaseUrl: 'http://192.168.1.20:8080',
                  ),
                ),
              ],
            ),
          ),
        );
        await _settleImages(tester);

        expect(client.requests.length, 3);
        final boundReq = client.requests.singleWhere(
          (r) =>
              r.uri.toString() == 'https://bound.example.com/uploads/valid.png',
        );
        expect(boundReq.headers['authorization'], 'Bearer bound-token');

        final otherReq = client.requests.singleWhere(
          (r) =>
              r.uri.toString() == 'https://other.example.com/uploads/other.png',
        );
        expect(otherReq.headers.containsKey('authorization'), isFalse);

        final publicReq = client.requests.singleWhere(
          (r) => r.uri.toString() == 'https://cdn.example.com/public.png',
        );
        expect(publicReq.headers.containsKey('authorization'), isFalse);
      } finally {
        debugNetworkImageHttpClientProvider = previous;
      }

      // Legacy unconfirmed LAN HTTP & public HTTP must clear credentials.
      const legacyUnconfirmed = ServerConfig(
        baseUrl: 'http://192.168.1.20:8080',
        apiToken: 'legacy-secret',
        allowInsecureLanHttp: false,
      );
      expect(
        ProductPhotoStage.validatedServerConfig(legacyUnconfirmed).isConfigured,
        isFalse,
      );
      ProductPhotoStage.setActiveServerConfig(legacyUnconfirmed);
      expect(ProductPhotoStage.activeApiToken, isEmpty);
      expect(
        ProductPhotoStage.hasPhotoSource(
          '/uploads/a.png',
          serverBaseUrl: 'http://192.168.1.20:8080',
        ),
        isFalse,
      );

      const publicHttp = ServerConfig(
        baseUrl: 'http://public.example.com',
        apiToken: 'public-secret',
        allowInsecureLanHttp: true,
      );
      expect(
        ProductPhotoStage.validatedServerConfig(publicHttp).isConfigured,
        isFalse,
      );

      // Confirmed LAN HTTP allows auth ONLY for the matching active LAN origin.
      ProductPhotoStage.setActiveServerConfig(
        const ServerConfig(
          baseUrl: 'http://10.0.2.2:8080',
          apiToken: 'lan-secret',
          allowInsecureLanHttp: true,
        ),
      );
      expect(
        ProductPhotoStage.hasPhotoSource(
          '/uploads/a.png',
          serverBaseUrl: 'http://10.0.2.2:8080',
        ),
        isTrue,
      );
      expect(
        ProductPhotoStage.hasPhotoSource(
          '/uploads/a.png',
          serverBaseUrl: 'http://10.0.2.3:8080',
        ),
        isFalse,
      );
    },
  );

  testWidgets(
    'Switching or clearing server config drops stale credentials for old origins and leaves file/asset images unaffected',
    (tester) async {
      ProductPhotoStage.setActiveServerConfig(
        const ServerConfig(
          baseUrl: 'https://a.example.com',
          apiToken: 'token-a',
        ),
      );
      // Switch to server B
      ProductPhotoStage.setActiveServerConfig(
        const ServerConfig(
          baseUrl: 'https://b.example.com',
          apiToken: 'token-b',
        ),
        forceRefresh: true,
      );

      final client = _FakeHttpClient(
        (uri, headers) async => _FakeHttpClientResponse(200, _kTransparentPng),
      );

      // Flutter caches its shared HttpClient across zones. Override its debug
      // provider for this test and restore it before the binding's leak check.
      final previous = debugNetworkImageHttpClientProvider;
      debugNetworkImageHttpClientProvider = () => client;
      try {
        await tester.pumpWidget(
          _wrapApp(
            const Column(
              children: [
                SizedBox(
                  width: 40,
                  height: 40,
                  child: ProductPhotoStage(
                    imageUrl: '/uploads/from_a.png',
                    serverBaseUrl: 'https://a.example.com',
                  ),
                ),
                SizedBox(
                  width: 40,
                  height: 40,
                  child: ProductPhotoStage(
                    imageUrl: '/uploads/from_b.png',
                    serverBaseUrl: 'https://b.example.com',
                  ),
                ),
                SizedBox(
                  width: 40,
                  height: 40,
                  child: ProductPhotoStage(
                    imageUrl: 'file:/tmp/local_sample.png',
                    category: '生活',
                  ),
                ),
                SizedBox(
                  width: 40,
                  height: 40,
                  child: ProductPhotoStage(
                    imageUrl: 'asset:assets/sample.png',
                    category: '出行',
                  ),
                ),
              ],
            ),
          ),
        );
        await _settleImages(tester);

        final reqA = client.requests.singleWhere(
          (r) => r.uri.toString() == 'https://a.example.com/uploads/from_a.png',
        );
        expect(reqA.headers.containsKey('authorization'), isFalse);

        final reqB = client.requests.singleWhere(
          (r) => r.uri.toString() == 'https://b.example.com/uploads/from_b.png',
        );
        expect(reqB.headers['authorization'], 'Bearer token-b');

        // Local file and bundled asset sources remain unaffected.
        expect(
          ProductPhotoStage.hasPhotoSource('file:/tmp/local_sample.png'),
          isTrue,
        );
        expect(
          ProductPhotoStage.hasPhotoSource('asset:assets/sample.png'),
          isTrue,
        );
        final images = tester.widgetList<Image>(find.byType(Image)).toList();
        expect(images.any((i) => i.image is FileImage), isTrue);
        expect(images.any((i) => i.image is AssetImage), isTrue);

        // Clearing active server config removes token completely.
        ProductPhotoStage.setActiveServerConfig(const ServerConfig());
        expect(ProductPhotoStage.activeApiToken, isEmpty);
      } finally {
        debugNetworkImageHttpClientProvider = previous;
      }
    },
  );

  testWidgets(
    'In-flight /uploads/ request retries once on sync refresh epoch without breaking cached images and late obsolete failure cannot hide newer success',
    (tester) async {
      const cfg = ServerConfig(
        baseUrl: 'https://duwu.example.com',
        apiToken: 'tok-secret-delayed',
      );
      ProductPhotoStage.setActiveServerConfig(cfg);

      final delayedFirstAttempt = Completer<HttpClientResponse>();
      var delayedRequestCount = 0;

      final client = _FakeHttpClient((uri, headers) {
        if (uri.path == '/uploads/delayed_thumb.png') {
          delayedRequestCount++;
          if (delayedRequestCount == 1) {
            return delayedFirstAttempt.future;
          }
          return Future<HttpClientResponse>.value(
            _FakeHttpClientResponse(200, _kTransparentPng),
          );
        }
        return Future<HttpClientResponse>.value(
          _FakeHttpClientResponse(200, _kTransparentPng),
        );
      });

      final previous = debugNetworkImageHttpClientProvider;
      debugNetworkImageHttpClientProvider = () => client;
      try {
        await tester.pumpWidget(
          _wrapApp(
            const Row(
              children: [
                // Two widgets sharing the same pending /uploads/ image must
                // coalesce both the initial load and the epoch retry.
                SizedBox(
                  key: ValueKey<String>('pending-a'),
                  width: 80,
                  height: 80,
                  child: ProductPhotoStage(
                    imageUrl: '/uploads/delayed_thumb.png',
                    serverBaseUrl: 'https://duwu.example.com',
                    category: '摄影',
                  ),
                ),
                SizedBox(
                  key: ValueKey<String>('pending-b'),
                  width: 80,
                  height: 80,
                  child: ProductPhotoStage(
                    imageUrl: '/uploads/delayed_thumb.png',
                    serverBaseUrl: 'https://duwu.example.com',
                    category: '摄影',
                  ),
                ),
                SizedBox(
                  key: ValueKey<String>('cached-ok'),
                  width: 80,
                  height: 80,
                  child: ProductPhotoStage(
                    imageUrl: '/uploads/cached_ok.png',
                    serverBaseUrl: 'https://duwu.example.com',
                    category: '数码',
                  ),
                ),
              ],
            ),
            dark: true,
          ),
        );
        await _settleImages(tester);

        // Pending tiles render neutral dark category placeholder while loading
        // (no glaring white stage), while already-succeeded tile renders RawImage.
        expect(find.byIcon(Icons.photo_camera_outlined), findsNWidgets(2));
        expect(find.byIcon(Icons.devices_outlined), findsNothing);
        expect(find.byType(RawImage), findsOneWidget);
        final pendingBoxes = tester.widgetList<ColoredBox>(
          find.descendant(
            of: find.byKey(const ValueKey<String>('pending-a')),
            matching: find.byType(ColoredBox),
          ),
        );
        expect(pendingBoxes, isNotEmpty);
        for (final box in pendingBoxes) {
          expect(box.color, const Color(0xFF23252A));
        }

        expect(
          client.requests
              .where((r) => r.uri.path == '/uploads/delayed_thumb.png')
              .length,
          1,
        );
        expect(
          client.requests
              .where((r) => r.uri.path == '/uploads/cached_ok.png')
              .length,
          1,
        );

        // Connectivity returns and sync bumps refresh epoch BEFORE the first
        // delayed image request finishes.
        ProductPhotoStage.setActiveServerConfig(cfg, forceRefresh: true);
        await _settleImages(tester);

        // Both pending widgets recover via a single shared retry request; cached
        // image reuses Flutter ImageCache without refetching.
        expect(find.byIcon(Icons.photo_camera_outlined), findsNothing);
        expect(find.byType(RawImage), findsNWidgets(3));

        final delayedReqs = client.requests
            .where((r) => r.uri.path == '/uploads/delayed_thumb.png')
            .toList();
        expect(delayedReqs.length, 2);
        for (final r in delayedReqs) {
          expect(
            r.uri.toString(),
            'https://duwu.example.com/uploads/delayed_thumb.png',
          );
          expect(r.headers['authorization'], 'Bearer tok-secret-delayed');
        }
        expect(
          client.requests
              .where((r) => r.uri.path == '/uploads/cached_ok.png')
              .length,
          1,
        );

        // Widget keys and provider descriptions must never leak raw API tokens.
        for (final img in tester.widgetList<Image>(find.byType(Image))) {
          expect(img.key.toString(), isNot(contains('tok-secret-delayed')));
          expect(img.image.toString(), isNot(contains('tok-secret-delayed')));
        }

        // Now complete the original obsolete request late with a network error.
        delayedFirstAttempt.completeError(
          const SocketException('Delayed offline timeout'),
        );
        await _settleImages(tester);

        // Late obsolete failure must NOT replace the recovered images or throw.
        expect(tester.takeException(), isNull);
        expect(find.byIcon(Icons.photo_camera_outlined), findsNothing);
        expect(find.byType(RawImage), findsNWidgets(3));

        // Subsequent refresh epoch must still reuse the recovered cached image,
        // proving the late obsolete failure did not evict the newer success.
        ProductPhotoStage.setActiveServerConfig(cfg, forceRefresh: true);
        await _settleImages(tester);

        expect(find.byIcon(Icons.photo_camera_outlined), findsNothing);
        expect(find.byType(RawImage), findsNWidgets(3));
        expect(
          client.requests
              .where((r) => r.uri.path == '/uploads/delayed_thumb.png')
              .length,
          2,
        );
        expect(
          client.requests
              .where((r) => r.uri.path == '/uploads/cached_ok.png')
              .length,
          1,
        );
      } finally {
        if (!delayedFirstAttempt.isCompleted) {
          delayedFirstAttempt.complete(
            _FakeHttpClientResponse(200, _kTransparentPng),
          );
        }
        debugNetworkImageHttpClientProvider = previous;
      }
    },
  );

  testWidgets(
    'Remote photo display rejects over-limit uncompressed, streamed, and gzip-expanded responses while rendering valid photos',
    (tester) async {
      const cfg = ServerConfig(
        baseUrl: 'https://duwu.example.com',
        apiToken: 'tok-cap-secret',
      );
      ProductPhotoStage.setActiveServerConfig(cfg);

      const capBytes = 16 * 1024 * 1024;
      final validGzipPng = gzip.encode(_kTransparentPng);
      final oneMiB = List<int>.filled(1024 * 1024, 0);

      // Build a small compressed payload that expands to 17 MiB (> 16 MiB cap).
      final bombBuilder = BytesBuilder(copy: false);
      final gzSink = gzip.encoder.startChunkedConversion(
        _TestByteSink(bombBuilder.add),
      );
      for (var i = 0; i < 17; i++) {
        gzSink.add(oneMiB);
      }
      gzSink.close();
      final gzipBomb = bombBuilder.takeBytes();
      expect(gzipBomb.length, lessThan(1024 * 1024));

      final client = _FakeHttpClient((uri, headers) async {
        switch (uri.path) {
          case '/uploads/valid_plain.png':
            return _FakeHttpClientResponse(200, _kTransparentPng);
          case '/uploads/valid_gzip.png':
            return _FakeHttpClientResponse(
              200,
              validGzipPng,
              compressionState: HttpClientResponseCompressionState.compressed,
            );
          case '/uploads/over_header.png':
            return _FakeHttpClientResponse(
              200,
              _kTransparentPng,
              contentLength: capBytes + 1,
            );
          case '/uploads/over_stream.png':
            return _FakeHttpClientResponse(
              200,
              const <int>[],
              contentLength: -1,
              stream: Stream<List<int>>.fromIterable(
                List<List<int>>.filled(17, oneMiB),
              ),
            );
          case '/uploads/over_gzip.png':
            return _FakeHttpClientResponse(
              200,
              gzipBomb,
              compressionState: HttpClientResponseCompressionState.compressed,
            );
          default:
            return _FakeHttpClientResponse(404, const <int>[]);
        }
      });

      final previous = debugNetworkImageHttpClientProvider;
      debugNetworkImageHttpClientProvider = () => client;
      try {
        await tester.pumpWidget(
          _wrapApp(
            const Row(
              children: [
                SizedBox(
                  key: ValueKey<String>('valid-plain'),
                  width: 40,
                  height: 40,
                  child: ProductPhotoStage(
                    imageUrl: '/uploads/valid_plain.png',
                    serverBaseUrl: 'https://duwu.example.com',
                    category: '生活',
                  ),
                ),
                SizedBox(
                  key: ValueKey<String>('valid-gzip'),
                  width: 40,
                  height: 40,
                  child: ProductPhotoStage(
                    imageUrl: '/uploads/valid_gzip.png',
                    serverBaseUrl: 'https://duwu.example.com',
                    category: '出行',
                  ),
                ),
                SizedBox(
                  key: ValueKey<String>('over-header'),
                  width: 40,
                  height: 40,
                  child: ProductPhotoStage(
                    imageUrl: '/uploads/over_header.png',
                    serverBaseUrl: 'https://duwu.example.com',
                    category: '摄影',
                  ),
                ),
                SizedBox(
                  key: ValueKey<String>('over-stream'),
                  width: 40,
                  height: 40,
                  child: ProductPhotoStage(
                    imageUrl: '/uploads/over_stream.png',
                    serverBaseUrl: 'https://duwu.example.com',
                    category: '数码',
                  ),
                ),
                SizedBox(
                  key: ValueKey<String>('over-gzip'),
                  width: 40,
                  height: 40,
                  child: ProductPhotoStage(
                    imageUrl: '/uploads/over_gzip.png',
                    serverBaseUrl: 'https://duwu.example.com',
                    category: '穿戴',
                  ),
                ),
              ],
            ),
          ),
        );
        await _settleImages(tester);

        expect(tester.takeException(), isNull);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey<String>('valid-plain')),
            matching: find.byType(RawImage),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey<String>('valid-gzip')),
            matching: find.byType(RawImage),
          ),
          findsOneWidget,
        );
        for (final keyName in ['over-header', 'over-stream', 'over-gzip']) {
          expect(
            find.descendant(
              of: find.byKey(ValueKey<String>(keyName)),
              matching: find.byType(RawImage),
            ),
            findsNothing,
          );
        }
        expect(find.byIcon(Icons.photo_camera_outlined), findsOneWidget);
        expect(find.byIcon(Icons.devices_outlined), findsOneWidget);
        expect(find.byIcon(Icons.watch_outlined), findsOneWidget);
      } finally {
        debugNetworkImageHttpClientProvider = previous;
      }
    },
  );

  testWidgets(
    'Remote photo display blocks auth redirects and HTTPS downgrades, allows limited public HTTPS redirects, and sanitizes errors',
    (tester) async {
      const cfg = ServerConfig(
        baseUrl: 'https://bound.example.com',
        apiToken: 'tok-redir-secret',
      );
      ProductPhotoStage.setActiveServerConfig(cfg);

      final client = _FakeHttpClient((uri, headers) async {
        if (uri.toString() ==
            'https://bound.example.com/uploads/auth_redirect.png') {
          return _FakeHttpClientResponse(
            302,
            const <int>[],
            headers: const {'location': 'https://cdn.example.com/leaked.png'},
          );
        }
        if (uri.host == 'public.example.com' && uri.path == '/downgrade.png') {
          return _FakeHttpClientResponse(
            302,
            const <int>[],
            headers: const {'location': 'http://plain.example.com/photo.png'},
          );
        }
        if (uri.host == 'public.example.com' &&
            uri.path.startsWith('/too_many_')) {
          final hop = int.parse(
            uri.path.substring('/too_many_'.length, uri.path.length - 4),
          );
          if (hop < 4) {
            return _FakeHttpClientResponse(
              302,
              const <int>[],
              headers: {'location': '/too_many_${hop + 1}.png'},
            );
          }
          return _FakeHttpClientResponse(200, _kTransparentPng);
        }
        if (uri.toString() == 'https://public.example.com/short.png') {
          return _FakeHttpClientResponse(
            302,
            const <int>[],
            headers: const {'location': 'https://cdn.example.com/final_ok.png'},
          );
        }
        if (uri.toString() == 'https://cdn.example.com/final_ok.png') {
          return _FakeHttpClientResponse(200, _kTransparentPng);
        }
        if (uri.host == 'public.example.com' &&
            uri.path == '/private/secret_path.png') {
          return _FakeHttpClientResponse(500, const <int>[]);
        }
        return _FakeHttpClientResponse(404, const <int>[]);
      });

      final previous = debugNetworkImageHttpClientProvider;
      debugNetworkImageHttpClientProvider = () => client;
      try {
        await tester.pumpWidget(
          _wrapApp(
            const Row(
              children: [
                SizedBox(
                  key: ValueKey<String>('auth-redir'),
                  width: 40,
                  height: 40,
                  child: ProductPhotoStage(
                    imageUrl: '/uploads/auth_redirect.png',
                    serverBaseUrl: 'https://bound.example.com',
                    category: '摄影',
                  ),
                ),
                SizedBox(
                  key: ValueKey<String>('downgrade'),
                  width: 40,
                  height: 40,
                  child: ProductPhotoStage(
                    imageUrl:
                        'https://public.example.com/downgrade.png?sig=secret-q',
                    category: '数码',
                  ),
                ),
                SizedBox(
                  key: ValueKey<String>('too-many'),
                  width: 40,
                  height: 40,
                  child: ProductPhotoStage(
                    imageUrl: 'https://public.example.com/too_many_0.png',
                    category: '穿戴',
                  ),
                ),
                SizedBox(
                  key: ValueKey<String>('valid-redir'),
                  width: 40,
                  height: 40,
                  child: ProductPhotoStage(
                    imageUrl: 'https://public.example.com/short.png',
                    category: '生活',
                  ),
                ),
                SizedBox(
                  key: ValueKey<String>('err-sanitize'),
                  width: 40,
                  height: 40,
                  child: ProductPhotoStage(
                    imageUrl:
                        'https://public.example.com/private/secret_path.png?token=query-secret-123',
                    category: '出行',
                  ),
                ),
              ],
            ),
          ),
        );
        await _settleImages(tester);

        expect(tester.takeException(), isNull);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey<String>('valid-redir')),
            matching: find.byType(RawImage),
          ),
          findsOneWidget,
        );
        for (final keyName in [
          'auth-redir',
          'downgrade',
          'too-many',
          'err-sanitize',
        ]) {
          expect(
            find.descendant(
              of: find.byKey(ValueKey<String>(keyName)),
              matching: find.byType(RawImage),
            ),
            findsNothing,
          );
        }

        // Auth redirect target, HTTP downgrade target, and >3rd hop must never be fetched.
        expect(
          client.requests.any((r) => r.uri.path == '/leaked.png'),
          isFalse,
        );
        expect(
          client.requests.any((r) => r.uri.host == 'plain.example.com'),
          isFalse,
        );
        expect(
          client.requests.any((r) => r.uri.path == '/too_many_4.png'),
          isFalse,
        );
        final finalReq = client.requests.singleWhere(
          (r) => r.uri.toString() == 'https://cdn.example.com/final_ok.png',
        );
        expect(finalReq.headers.containsKey('authorization'), isFalse);

        // Verify thrown error never includes path, query, or credentials.
        final errImage = tester.widget<Image>(
          find.descendant(
            of: find.byKey(const ValueKey<String>('err-sanitize')),
            matching: find.byType(Image),
          ),
        );
        final capturedErrors = <String>[];
        final stream = errImage.image.resolve(ImageConfiguration.empty);
        late final ImageStreamListener errListener;
        errListener = ImageStreamListener(
          (ImageInfo info, _) {
            info.dispose();
            stream.removeListener(errListener);
          },
          onError: (Object error, _) {
            capturedErrors.add(error.toString());
            stream.removeListener(errListener);
          },
        );
        stream.addListener(errListener);
        await _settleImages(tester);

        expect(capturedErrors, hasLength(1));
        expect(capturedErrors.single, contains('https://public.example.com'));
        expect(capturedErrors.single, isNot(contains('secret_path')));
        expect(capturedErrors.single, isNot(contains('query-secret-123')));
        expect(capturedErrors.single, isNot(contains('tok-redir-secret')));
      } finally {
        debugNetworkImageHttpClientProvider = previous;
      }
    },
  );

  testWidgets(
    'Stalled response body and hanging error body time out and cancel streams cleanly',
    (tester) async {
      final stalledOk = StreamController<List<int>>();
      final stalledErr = StreamController<List<int>>();
      var okCancelled = false;
      var errCancelled = false;
      stalledOk.onCancel = () => okCancelled = true;
      stalledErr.onCancel = () => errCancelled = true;

      final client = _FakeHttpClient((uri, headers) async {
        if (uri.path == '/stalled_ok.png') {
          return _FakeHttpClientResponse(
            200,
            const <int>[],
            contentLength: 1024,
            stream: stalledOk.stream,
          );
        }
        return _FakeHttpClientResponse(
          500,
          const <int>[],
          contentLength: 1024,
          stream: stalledErr.stream,
        );
      });

      final previous = debugNetworkImageHttpClientProvider;
      debugNetworkImageHttpClientProvider = () => client;
      try {
        await tester.pumpWidget(
          _wrapApp(
            const Row(
              children: [
                SizedBox(
                  width: 40,
                  height: 40,
                  child: ProductPhotoStage(
                    imageUrl: 'https://public.example.com/stalled_ok.png',
                    category: '摄影',
                  ),
                ),
                SizedBox(
                  width: 40,
                  height: 40,
                  child: ProductPhotoStage(
                    imageUrl: 'https://public.example.com/stalled_err.png',
                    category: '数码',
                  ),
                ),
              ],
            ),
          ),
        );
        await tester.pump();

        // An error body is cancelled without waiting for the server.
        await tester.pump(const Duration(seconds: 3));
        expect(errCancelled, isTrue);
        expect(okCancelled, isFalse);

        // Hanging 200 body times out at the overall read deadline.
        await tester.pump(const Duration(seconds: 20));
        await tester.pump();
        expect(okCancelled, isTrue);
        expect(find.byType(RawImage), findsNothing);
        expect(find.byIcon(Icons.photo_camera_outlined), findsOneWidget);
        expect(find.byIcon(Icons.devices_outlined), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        unawaited(stalledOk.close());
        unawaited(stalledErr.close());
        debugNetworkImageHttpClientProvider = previous;
      }
    },
  );

  testWidgets(
    'Corrupt image decode failure evicts cache key, sanitizes error, and recovers on refresh',
    (tester) async {
      const url =
          'https://public.example.com/private/corrupt_secret.png?token=decode-secret-123';
      var returnCorrupt = true;
      final client = _FakeHttpClient(
        (uri, headers) async => _FakeHttpClientResponse(
          200,
          returnCorrupt ? 'not-an-image'.codeUnits : _kTransparentPng,
        ),
      );

      final previous = debugNetworkImageHttpClientProvider;
      debugNetworkImageHttpClientProvider = () => client;
      try {
        await tester.pumpWidget(
          _wrapApp(
            const SizedBox(
              width: 40,
              height: 40,
              child: ProductPhotoStage(imageUrl: url, category: '摄影'),
            ),
          ),
        );
        await _settleImages(tester);

        expect(tester.takeException(), isNull);
        expect(find.byType(RawImage), findsNothing);
        final provider = tester.widget<Image>(find.byType(Image)).image;
        expect(
          PaintingBinding.instance.imageCache.statusForKey(provider).untracked,
          isTrue,
        );

        final capturedErrors = <String>[];
        final stream = provider.resolve(ImageConfiguration.empty);
        late final ImageStreamListener errListener;
        errListener = ImageStreamListener(
          (ImageInfo info, _) {
            info.dispose();
            stream.removeListener(errListener);
          },
          onError: (Object error, _) {
            capturedErrors.add(error.toString());
            stream.removeListener(errListener);
          },
        );
        stream.addListener(errListener);
        await _settleImages(tester);

        expect(capturedErrors, hasLength(1));
        expect(
          capturedErrors.single,
          contains('RemoteImageException(https://public.example.com)'),
        );
        expect(capturedErrors.single, isNot(contains('corrupt_secret')));
        expect(capturedErrors.single, isNot(contains('decode-secret-123')));

        returnCorrupt = false;
        ProductPhotoStage.setActiveServerConfig(
          const ServerConfig(),
          forceRefresh: true,
        );
        await _settleImages(tester);

        expect(tester.takeException(), isNull);
        expect(find.byType(RawImage), findsOneWidget);
        expect(client.requests, hasLength(3));
      } finally {
        debugNetworkImageHttpClientProvider = previous;
      }
    },
  );
}
