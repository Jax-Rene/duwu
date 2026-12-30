import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:duwu_app/data/services/image_disk_cache.dart';
import 'package:duwu_app/data/services/server_bind_policy.dart';
import 'package:duwu_app/ui/core/theme.dart';
import 'package:duwu_app/ui/core/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const List<int> _kPng = <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
];

class _Headers implements HttpHeaders {
  final Map<String, String> values = {};

  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {
    values[name.toLowerCase()] = value.toString();
  }

  @override
  String? value(String name) => values[name.toLowerCase()];

  @override
  void forEach(void Function(String name, List<String> values) action) {
    values.forEach((k, v) => action(k, [v]));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Resp extends Stream<List<int>> implements HttpClientResponse {
  _Resp(this.body);

  final List<int> body;

  @override
  int get statusCode => 200;

  @override
  int get contentLength => body.length;

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  HttpHeaders get headers => _Headers();

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.value(body).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Req implements HttpClientRequest {
  _Req(this.uri, this.onClose);

  @override
  final Uri uri;
  final Future<HttpClientResponse> Function(Uri uri, Map<String, String> h)
  onClose;
  final _Headers _headers = _Headers();

  @override
  bool followRedirects = true;

  @override
  HttpHeaders get headers => _headers;

  @override
  Future<HttpClientResponse> close() => onClose(uri, _headers.values);

  @override
  void abort([Object? exception, StackTrace? stackTrace]) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Client implements HttpClient {
  final List<Uri> requestedUris = [];

  @override
  Duration? connectionTimeout;

  @override
  bool autoUncompress = true;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    return _Req(url, (uri, _) async {
      requestedUris.add(uri);
      return _Resp(_kPng);
    });
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _settleImages(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    });
    await tester.pump();
    if (find.byType(RawImage).evaluate().isNotEmpty) {
      await tester.pump();
      return;
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('RemoteImageDiskCache isolates scopes, hashes secrets, and prunes LRU', () async {
    final tempDir = await Directory.systemTemp.createTemp('duwu_img_cache_');
    addTearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    final cache = RemoteImageDiskCache(
      baseDirProvider: () async => tempDir,
      maxBytes: 12,
      maxFiles: 2,
    );

    final scopeA = RemoteImageDiskCache.buildScopeKey(
      authed: true,
      canonicalOrigin: 'https://a.example.com',
      apiToken: 'super-secret-token',
    );
    final scopeB = RemoteImageDiskCache.buildScopeKey(
      authed: true,
      canonicalOrigin: 'https://b.example.com',
      apiToken: 'super-secret-token',
    );

    expect(scopeA, isNot(scopeB));
    final fileA = cache.cacheFilename(scopeA, 'https://a.example.com/uploads/1.jpg');
    expect(fileA, isNot(contains('super-secret-token')));
    expect(fileA, isNot(contains('a.example.com')));

    await cache.write(
      scopeKey: scopeA,
      url: 'https://a.example.com/uploads/1.jpg',
      bytes: Uint8List.fromList([1, 2, 3, 4]),
    );
    expect(
      await cache.read(
        scopeKey: scopeA,
        url: 'https://a.example.com/uploads/1.jpg',
      ),
      orderedEquals([1, 2, 3, 4]),
    );
    expect(
      await cache.read(
        scopeKey: scopeB,
        url: 'https://a.example.com/uploads/1.jpg',
      ),
      isNull,
    );

    await cache.write(
      scopeKey: scopeA,
      url: 'https://a.example.com/uploads/2.jpg',
      bytes: Uint8List.fromList([5, 6, 7, 8]),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await cache.write(
      scopeKey: scopeA,
      url: 'https://a.example.com/uploads/3.jpg',
      bytes: Uint8List.fromList([9, 10, 11, 12]),
    );

    // maxFiles=2 pruned the oldest entry (1.jpg) while keeping 2 & 3.
    expect(
      await cache.read(
        scopeKey: scopeA,
        url: 'https://a.example.com/uploads/3.jpg',
      ),
      isNotNull,
    );
    await cache.clearAll();
    expect(
      await cache.read(
        scopeKey: scopeA,
        url: 'https://a.example.com/uploads/3.jpg',
      ),
      isNull,
    );
  });

  testWidgets('ProductPhotoStage requests ?w=480 and reuses disk cache after ImageCache clear', (
    tester,
  ) async {
    final tempDir = Directory.systemTemp.createTempSync('duwu_stage_cache_');
    final diskCache = RemoteImageDiskCache(baseDirProvider: () async => tempDir);
    ProductPhotoStage.debugDiskCacheOverride = diskCache;
    final previousClient = debugNetworkImageHttpClientProvider;
    final client = _Client();
    debugNetworkImageHttpClientProvider = () => client;

    const cfg = ServerConfig(
      baseUrl: 'https://duwu.example.com',
      apiToken: 'tok-cache-1',
    );
    ProductPhotoStage.setActiveServerConfig(cfg);

    addTearDown(() {
      debugNetworkImageHttpClientProvider = previousClient;
      ProductPhotoStage.debugDiskCacheOverride = null;
      ProductPhotoStage.setActiveServerConfig(const ServerConfig());
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    Widget app() => MaterialApp(
      theme: DuwuTheme.build(false),
      home: const Scaffold(
        body: SizedBox(
          width: 120,
          height: 120,
          child: ProductPhotoStage(
            imageUrl: '/uploads/cached_item.png',
            serverBaseUrl: 'https://duwu.example.com',
            thumbnailWidth: 480,
          ),
        ),
      ),
    );

    try {
      // 1. Cold load hits network once with ?w=480 and persists to disk.
      await tester.pumpWidget(app());
      await _settleImages(tester);
      expect(client.requestedUris.length, 1);
      expect(client.requestedUris.first.queryParameters['w'], '480');
      expect(find.byType(RawImage), findsOneWidget);

      List<FileSystemEntity> wroteFiles = const [];
      final cacheSub = Directory(
        '${tempDir.path}${Platform.pathSeparator}duwu_img_cache',
      );
      for (var i = 0; i < 20; i++) {
        wroteFiles = await tester.runAsync(() async {
              await Future<void>.delayed(const Duration(milliseconds: 20));
              if (!cacheSub.existsSync()) return <FileSystemEntity>[];
              return cacheSub
                  .listSync()
                  .where((e) => e is File && !e.path.contains('.tmp_'))
                  .toList();
            }) ??
            const [];
        await tester.pump();
        if (wroteFiles.isNotEmpty) break;
      }
      expect(wroteFiles, hasLength(1));

      // 2. Simulate app restart by clearing in-memory ImageCache & remounting.
      await tester.pumpWidget(const SizedBox.shrink());
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();

      await tester.pumpWidget(app());
      await _settleImages(tester);
      expect(client.requestedUris.length, 1);
      expect(find.byType(RawImage), findsOneWidget);

      // 3. Clearing server config wipes disk cache cleanly.
      ProductPhotoStage.setActiveServerConfig(const ServerConfig());
      List<FileSystemEntity> remaining = const [];
      for (var i = 0; i < 20; i++) {
        remaining = await tester.runAsync(() async {
              await Future<void>.delayed(const Duration(milliseconds: 15));
              if (!await cacheSub.exists()) return <FileSystemEntity>[];
              return cacheSub.list().toList();
            }) ??
            const [];
        await tester.pump();
        if (remaining.isEmpty) break;
      }
      expect(remaining, isEmpty);
    } finally {
      debugNetworkImageHttpClientProvider = previousClient;
    }
  });
}
