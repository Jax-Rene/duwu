import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:duwu_app/data/services/update_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tempDir = Directory.systemTemp.createTempSync('duwu_update_test_');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  AppMeta metaFor({
    String version = '0.8.6',
    String abi = 'arm64-v8a',
    String? dir,
  }) => AppMeta(version: version, abi: abi, updatesDir: dir ?? tempDir.path);

  http.Response jsonResponse(Object? body) => http.Response.bytes(
    utf8.encode(jsonEncode(body)),
    200,
    headers: const {'content-type': 'application/json; charset=utf-8'},
  );

  String sha256Of(List<int> bytes) => sha256.convert(bytes).toString();

  Map<String, dynamic> validGitHubReleaseJson({
    String tag = 'v0.8.7',
    int size = 256,
    String? arm64Digest,
    String? androidDigest,
  }) => <String, dynamic>{
    'tag_name': tag,
    'name': '渡物 $tag',
    'body': '更新说明',
    'assets': <Map<String, dynamic>>[
      <String, dynamic>{
        'name': 'checksums.txt',
        'size': 64,
        'browser_download_url':
            'https://github.com/$kOfficialGitHubRepo/releases/download/$tag/checksums.txt',
      },
      <String, dynamic>{
        'name': 'duwu-$tag-arm64-v8a.apk',
        'size': size,
        'digest': ?arm64Digest,
        'browser_download_url':
            'https://github.com/$kOfficialGitHubRepo/releases/download/$tag/duwu-$tag-arm64-v8a.apk',
      },
      <String, dynamic>{
        'name': 'duwu-$tag-android.apk',
        'size': size + 32,
        'digest': ?androidDigest,
        'browser_download_url':
            'https://github.com/$kOfficialGitHubRepo/releases/download/$tag/duwu-$tag-android.apk',
      },
    ],
  };

  Map<String, dynamic> validProxyReleaseJson({
    String tag = 'v0.8.7',
    int size = 256,
    String proxyPrefix = '',
  }) => <String, dynamic>{
    'tagName': tag,
    'version': tag.substring(1),
    'title': '渡物 $tag',
    'notes': '代理更新说明',
    'assets': <Map<String, dynamic>>[
      <String, dynamic>{
        'name': 'duwu-$tag-arm64-v8a.apk',
        'size': size,
        'proxyPath':
            '$proxyPrefix/app-update/download/$tag/duwu-$tag-arm64-v8a.apk',
        'directUrl':
            'https://github.com/$kOfficialGitHubRepo/releases/download/$tag/duwu-$tag-arm64-v8a.apk',
      },
      <String, dynamic>{
        'name': 'duwu-$tag-android.apk',
        'size': size + 32,
        'proxyPath':
            '$proxyPrefix/app-update/download/$tag/duwu-$tag-android.apk',
        'directUrl':
            'https://github.com/$kOfficialGitHubRepo/releases/download/$tag/duwu-$tag-android.apk',
      },
    ],
  };

  group('filename and tag validators', () {
    test('accepts official names and rejects traversal or invalid names', () {
      expect(isValidApkFileName('duwu-v0.8.7-arm64-v8a.apk'), isTrue);
      expect(isValidApkFileName('duwu-v0.8.7-android.apk'), isTrue);
      expect(isValidApkFileName('../duwu-v0.8.7-android.apk'), isFalse);
      expect(isValidApkFileName('dir/duwu-v0.8.7-android.apk'), isFalse);
      expect(isValidApkFileName(r'dir\duwu-v0.8.7-android.apk'), isFalse);
      expect(isValidApkFileName('.hidden.apk'), isFalse);
      expect(isValidApkFileName('duwu..apk'), isFalse);
      expect(isValidApkFileName('duwu-v0.8.7.zip'), isFalse);
      expect(isValidApkFileName('duwu-${'a' * 130}.apk'), isFalse);

      expect(isValidReleaseTag('v0.8.7'), isTrue);
      expect(isValidReleaseTag('v0.8.7-rc.1'), isTrue);
      expect(isValidReleaseTag('v0.8.7/../bad'), isFalse);
      expect(isValidReleaseTag('0.8.7'), isFalse);
    });
  });

  group('checkForUpdate metadata validation and fallback', () {
    test(
      'uses self-hosted prefix and HTTP LAN proxy and picks ABI asset',
      () async {
        final requestedUris = <Uri>[];
        final client = MockClient((req) async {
          requestedUris.add(req.url);
          if (req.url.toString() ==
              'http://192.168.1.20:8080/duwu/app-update/latest') {
            return jsonResponse(validProxyReleaseJson());
          }
          return http.Response('unexpected', 404);
        });

        final arm64Service = UpdateService(
          client: client,
          appMetaProvider: () async => metaFor(abi: 'arm64-v8a'),
        );
        final arm64Info = await arm64Service.checkForUpdate(
          configuredServerUrl: 'http://192.168.1.20:8080/duwu/',
          allowInsecureLanHttp: true,
          ignoreSkipped: true,
        );
        expect(arm64Info, isNotNull);
        expect(arm64Info!.asset.name, 'duwu-v0.8.7-arm64-v8a.apk');
        expect(
          arm64Info.asset.downloadUrl,
          'http://192.168.1.20:8080/duwu/app-update/download/v0.8.7/duwu-v0.8.7-arm64-v8a.apk',
        );
        expect(
          arm64Info.asset.fallbackUrl,
          'https://github.com/$kOfficialGitHubRepo/releases/download/v0.8.7/duwu-v0.8.7-arm64-v8a.apk',
        );

        final v7Service = UpdateService(
          client: client,
          appMetaProvider: () async => metaFor(abi: 'armeabi-v7a'),
        );
        final v7Info = await v7Service.checkForUpdate(
          configuredServerUrl: 'http://192.168.1.20:8080/duwu',
          allowInsecureLanHttp: true,
          ignoreSkipped: true,
        );
        expect(v7Info, isNotNull);
        expect(v7Info!.asset.name, 'duwu-v0.8.7-android.apk');
        expect(requestedUris.every((u) => u.host == '192.168.1.20'), isTrue);
      },
    );

    test('falls back to GitHub when proxy returns invalid metadata', () async {
      final digestHex = sha256Of(utf8.encode('release-bytes'));
      final invalidPayloads = <Map<String, dynamic>>[
        // Path traversal filename
        <String, dynamic>{
          'tagName': 'v0.8.7',
          'version': '0.8.7',
          'assets': <Map<String, dynamic>>[
            <String, dynamic>{
              'name': '../duwu-v0.8.7-arm64-v8a.apk',
              'size': 256,
              'proxyPath':
                  '/app-update/download/v0.8.7/../duwu-v0.8.7-arm64-v8a.apk',
              'directUrl':
                  'https://github.com/$kOfficialGitHubRepo/releases/download/v0.8.7/duwu-v0.8.7-arm64-v8a.apk',
            },
          ],
        },
        // Non-positive size
        <String, dynamic>{
          'tagName': 'v0.8.7',
          'version': '0.8.7',
          'assets': <Map<String, dynamic>>[
            <String, dynamic>{
              'name': 'duwu-v0.8.7-arm64-v8a.apk',
              'size': 0,
              'proxyPath':
                  '/app-update/download/v0.8.7/duwu-v0.8.7-arm64-v8a.apk',
            },
          ],
        },
        // Size above 256 MiB limit
        <String, dynamic>{
          'tagName': 'v0.8.7',
          'version': '0.8.7',
          'assets': <Map<String, dynamic>>[
            <String, dynamic>{
              'name': 'duwu-v0.8.7-arm64-v8a.apk',
              'size': kMaxApkBytes + 1,
              'proxyPath':
                  '/app-update/download/v0.8.7/duwu-v0.8.7-arm64-v8a.apk',
            },
          ],
        },
        // Attempted download host redirect via directUrl
        <String, dynamic>{
          'tagName': 'v0.8.7',
          'version': '0.8.7',
          'assets': <Map<String, dynamic>>[
            <String, dynamic>{
              'name': 'duwu-v0.8.7-arm64-v8a.apk',
              'size': 256,
              'proxyPath':
                  '/app-update/download/v0.8.7/duwu-v0.8.7-arm64-v8a.apk',
              'directUrl':
                  'https://untrusted.example/duwu-v0.8.7-arm64-v8a.apk',
            },
          ],
        },
        // Attempted path override via proxyPath
        <String, dynamic>{
          'tagName': 'v0.8.7',
          'version': '0.8.7',
          'assets': <Map<String, dynamic>>[
            <String, dynamic>{
              'name': 'duwu-v0.8.7-arm64-v8a.apk',
              'size': 256,
              'proxyPath': '//untrusted.example/duwu-v0.8.7-arm64-v8a.apk',
            },
          ],
        },
        // Mismatched version vs tagName
        <String, dynamic>{
          'tagName': 'v0.8.7',
          'version': '9.9.9',
          'assets': <Map<String, dynamic>>[
            <String, dynamic>{
              'name': 'duwu-v0.8.7-arm64-v8a.apk',
              'size': 256,
              'proxyPath':
                  '/app-update/download/v0.8.7/duwu-v0.8.7-arm64-v8a.apk',
            },
          ],
        },
      ];

      for (final badPayload in invalidPayloads) {
        var githubCalled = false;
        final client = MockClient((req) async {
          if (req.url.host == 'duwu.jaxrene.dev') {
            return jsonResponse(badPayload);
          }
          if (req.url.host == 'api.github.com') {
            githubCalled = true;
            return jsonResponse(
              validGitHubReleaseJson(arm64Digest: 'sha256:$digestHex'),
            );
          }
          return http.Response('not found', 404);
        });

        final service = UpdateService(
          client: client,
          appMetaProvider: () async => metaFor(),
        );
        final info = await service.checkForUpdate(ignoreSkipped: true);
        expect(githubCalled, isTrue);
        expect(info, isNotNull);
        expect(
          info!.asset.downloadUrl,
          'https://github.com/$kOfficialGitHubRepo/releases/download/v0.8.7/duwu-v0.8.7-arm64-v8a.apk',
        );
        expect(info.asset.sha256, digestHex);
      }
    });

    test(
      'returns null when both proxy and GitHub metadata are invalid',
      () async {
        final client = MockClient((req) async {
          if (req.url.host == 'duwu.jaxrene.dev') {
            return http.Response('unavailable', 502);
          }
          return http.Response(
            jsonEncode(<String, dynamic>{
              'tag_name': 'v0.8.7',
              'assets': <Map<String, dynamic>>[
                <String, dynamic>{
                  'name': 'duwu-v0.8.7-arm64-v8a.apk',
                  'size': 1024,
                  'browser_download_url':
                      'https://other.example/duwu-v0.8.7-arm64-v8a.apk',
                },
              ],
            }),
            200,
          );
        });

        final service = UpdateService(
          client: client,
          appMetaProvider: () async => metaFor(),
        );
        final info = await service.checkForUpdate(ignoreSkipped: true);
        expect(info, isNull);
      },
    );

    test(
      'checks only authorized proxies and falls back without credentials',
      () async {
        const endpoint = '/app-update/latest';
        const fallback =
            'https://api.github.com/repos/$kOfficialGitHubRepo/releases/latest';
        const proxyPath =
            '/app-update/download/v0.8.7/duwu-v0.8.7-arm64-v8a.apk';
        const directUrl =
            'https://github.com/$kOfficialGitHubRepo/releases/download/v0.8.7/duwu-v0.8.7-arm64-v8a.apk';
        const https = 'https://self.example.com:8443/duwu';
        const local = 'http://127.0.0.1:8080/duwu';
        const namedLocal = 'http://localhost:8080/duwu';

        Future<void> check(
          String raw,
          String expectedBase, {
          bool consent = false,
          bool proxyDown = false,
        }) async {
          final requests = <http.Request>[];
          final service = UpdateService(
            appMetaProvider: () async => metaFor(),
            client: MockClient((request) async {
              requests.add(request);
              if (request.url.toString() == fallback) {
                return jsonResponse(validGitHubReleaseJson());
              }
              return proxyDown
                  ? http.Response('unavailable', 502)
                  : jsonResponse(validProxyReleaseJson());
            }),
          );
          final info = await service.checkForUpdate(
            configuredServerUrl: raw,
            allowInsecureLanHttp: consent,
            ignoreSkipped: true,
          );
          expect(requests.map((r) => r.url.toString()), [
            '$expectedBase$endpoint',
            if (proxyDown) fallback,
          ], reason: raw);
          for (final r in requests) {
            expect(
              r.headers.keys.map((k) => k.toLowerCase()),
              isNot(contains('authorization')),
            );
          }
          expect(
            info?.asset.downloadUrl,
            proxyDown ? directUrl : '$expectedBase$proxyPath',
          );
        }

        await check('http://192.168.1.20:8080/duwu/', kDefaultUpdateServer);
        await check(
          'http://public.example.com/duwu',
          kDefaultUpdateServer,
          consent: true,
          proxyDown: true,
        );
        for (final raw in const [
          'https://user:pass@legacy.example.com/duwu',
          'https://@legacy.example.com/duwu',
          'https://legacy.example.com/duwu?token=secret',
          'https://legacy.example.com/duwu#frag',
        ]) {
          await check(raw, kDefaultUpdateServer, consent: true);
        }
        await check('$https/', https);
        await check('$local/', local);
        await check(namedLocal, namedLocal, proxyDown: true);
      },
    );
  });

  group('downloadApk integrity, limits, cache reuse, and fallback', () {
    test(
      'downloads from legacy proxy without sha256 and does not reuse cache by size alone',
      () async {
        final oldBytes = List<int>.filled(64, 0x11);
        final freshBytes = List<int>.filled(64, 0x22);
        final existing = File('${tempDir.path}/duwu-v0.8.7-arm64-v8a.apk')
          ..writeAsBytesSync(oldBytes);

        var hits = 0;
        final client = MockClient((req) async {
          hits++;
          return http.Response.bytes(freshBytes, 200);
        });

        final service = UpdateService(
          client: client,
          appMetaProvider: () async => metaFor(),
        );
        final asset = AppReleaseAsset(
          name: 'duwu-v0.8.7-arm64-v8a.apk',
          size: freshBytes.length,
          downloadUrl:
              'https://duwu.jaxrene.dev/app-update/download/v0.8.7/duwu-v0.8.7-arm64-v8a.apk',
          fallbackUrl:
              'https://github.com/$kOfficialGitHubRepo/releases/download/v0.8.7/duwu-v0.8.7-arm64-v8a.apk',
        );

        final savedPath = await service.downloadApk(
          asset,
          onProgress: (_, _) {},
        );

        expect(hits, 1);
        expect(File(savedPath).readAsBytesSync(), equals(freshBytes));
        expect(existing.readAsBytesSync(), equals(freshBytes));
        // No leftover temporary .part files.
        final partFiles = tempDir
            .listSync()
            .where((e) => e.path.endsWith('.part'))
            .toList();
        expect(partFiles, isEmpty);
      },
    );

    test(
      'verifies sha256, follows GitHub CDN redirect, and only reuses verified cache',
      () async {
        final validBytes = utf8.encode('verified-duwu-apk-payload-0.8.7');
        final corruptSameSize = List<int>.filled(validBytes.length, 0x00);
        final expectedHex = sha256Of(validBytes);
        final target = File('${tempDir.path}/duwu-v0.8.7-arm64-v8a.apk')
          ..writeAsBytesSync(corruptSameSize);

        var networkHits = 0;
        final client = MockClient((req) async {
          networkHits++;
          if (req.url.host == 'github.com') {
            return http.Response(
              '',
              302,
              headers: <String, String>{
                'location':
                    'https://release-assets.githubusercontent.com/assets/123?sig=ok',
              },
            );
          }
          if (req.url.host == 'release-assets.githubusercontent.com') {
            return http.Response.bytes(validBytes, 200);
          }
          return http.Response('unexpected', 404);
        });

        final service = UpdateService(
          client: client,
          appMetaProvider: () async => metaFor(),
        );
        final asset = AppReleaseAsset(
          name: 'duwu-v0.8.7-arm64-v8a.apk',
          size: validBytes.length,
          downloadUrl:
              'https://github.com/$kOfficialGitHubRepo/releases/download/v0.8.7/duwu-v0.8.7-arm64-v8a.apk',
          sha256: expectedHex,
        );

        // Corrupt same-size cached file must not be reused.
        final firstPath = await service.downloadApk(
          asset,
          onProgress: (_, _) {},
        );
        expect(networkHits, 2); // GitHub 302 + CDN 200
        expect(File(firstPath).readAsBytesSync(), equals(validBytes));
        expect(target.readAsBytesSync(), equals(validBytes));

        // Now cached file matches both size and sha256 -> reused without network.
        final secondPath = await service.downloadApk(
          asset,
          onProgress: (_, _) {},
        );
        expect(secondPath, firstPath);
        expect(networkHits, 2);
      },
    );

    test(
      'falls back to GitHub when proxy returns 502 or disallowed redirect',
      () async {
        final apkBytes = utf8.encode('good-fallback-apk-data');
        final expectedHex = sha256Of(apkBytes);

        for (final mode in <String>['http502', 'badRedirect']) {
          var sawFallback = false;
          final client = MockClient((req) async {
            if (req.url.host == 'duwu.jaxrene.dev') {
              if (mode == 'http502') {
                return http.Response('bad gateway', 502);
              }
              return http.Response(
                '',
                302,
                headers: const <String, String>{
                  'location': 'https://untrusted.example/other.apk',
                },
              );
            }
            if (req.url.host == 'github.com') {
              sawFallback = true;
              return http.Response(
                '',
                302,
                headers: const <String, String>{
                  'location':
                      'https://objects.githubusercontent.com/release/asset',
                },
              );
            }
            if (req.url.host == 'objects.githubusercontent.com') {
              return http.Response.bytes(apkBytes, 200);
            }
            return http.Response('unexpected', 404);
          });

          final service = UpdateService(
            client: client,
            appMetaProvider: () async => metaFor(),
          );
          final asset = AppReleaseAsset(
            name: 'duwu-v0.8.7-arm64-v8a.apk',
            size: apkBytes.length,
            downloadUrl:
                'https://duwu.jaxrene.dev/app-update/download/v0.8.7/duwu-v0.8.7-arm64-v8a.apk',
            fallbackUrl:
                'https://github.com/$kOfficialGitHubRepo/releases/download/v0.8.7/duwu-v0.8.7-arm64-v8a.apk',
            sha256: expectedHex,
          );

          final path = await service.downloadApk(
            asset,
            onProgress: (_, _) {},
            forceRefresh: true,
          );
          expect(sawFallback, isTrue);
          expect(File(path).readAsBytesSync(), equals(apkBytes));
          expect(
            tempDir.listSync().where((e) => e.path.endsWith('.part')),
            isEmpty,
          );
        }
      },
    );

    test('cleans up temp file and preserves intact APK on failure cases', () async {
      final intactBytes = utf8.encode('previous-intact-apk-bytes');
      final existing = File('${tempDir.path}/duwu-v0.8.7-arm64-v8a.apk')
        ..writeAsBytesSync(intactBytes);

      final scenarios =
          <
            ({
              String label,
              UpdateErrorCode expectedCode,
              Future<http.StreamedResponse> Function(http.BaseRequest)
              responder,
              String? sha,
            })
          >[
            (
              label: 'empty stream',
              expectedCode: UpdateErrorCode.emptyDownload,
              responder: (_) async =>
                  http.StreamedResponse(const Stream<List<int>>.empty(), 200),
              sha: null,
            ),
            (
              label: 'truncated stream',
              expectedCode: UpdateErrorCode.truncatedDownload,
              responder: (_) async => http.StreamedResponse(
                Stream<List<int>>.value(List<int>.filled(10, 1)),
                200,
                contentLength: 32,
              ),
              sha: null,
            ),
            (
              label: 'oversized chunked stream',
              expectedCode: UpdateErrorCode.sizeMismatch,
              responder: (_) async => http.StreamedResponse(
                Stream<List<int>>.fromIterable(<List<int>>[
                  List<int>.filled(20, 1),
                  List<int>.filled(20, 2),
                ]),
                200,
              ),
              sha: null,
            ),
            (
              label: 'declared content-length mismatch',
              expectedCode: UpdateErrorCode.sizeMismatch,
              responder: (_) async => http.StreamedResponse(
                Stream<List<int>>.value(List<int>.filled(64, 1)),
                200,
                contentLength: 64,
              ),
              sha: null,
            ),
            (
              label: 'sha256 mismatch',
              expectedCode: UpdateErrorCode.integrityMismatch,
              responder: (_) async => http.StreamedResponse(
                Stream<List<int>>.value(List<int>.filled(32, 0x55)),
                200,
                contentLength: 32,
              ),
              sha: sha256Of(List<int>.filled(32, 0x44)),
            ),
            (
              label: 'stream idle timeout',
              expectedCode: UpdateErrorCode.timeout,
              responder: (_) async {
                final controller = StreamController<List<int>>();
                controller.onCancel = controller.close;
                return http.StreamedResponse(controller.stream, 200);
              },
              sha: null,
            ),
          ];

      for (final s in scenarios) {
        final client = MockClient.streaming((req, _) => s.responder(req));
        final service = UpdateService(
          client: client,
          appMetaProvider: () async => metaFor(),
          streamIdleTimeout: const Duration(milliseconds: 60),
          requestTimeout: const Duration(milliseconds: 120),
          totalDownloadTimeout: const Duration(milliseconds: 300),
        );
        final asset = AppReleaseAsset(
          name: 'duwu-v0.8.7-arm64-v8a.apk',
          size: 32,
          downloadUrl:
              'https://github.com/$kOfficialGitHubRepo/releases/download/v0.8.7/duwu-v0.8.7-arm64-v8a.apk',
          sha256: s.sha,
        );

        await expectLater(
          () => service.downloadApk(asset, onProgress: (_, _) {}),
          throwsA(
            isA<UpdateException>().having(
              (e) => e.code,
              'code',
              s.expectedCode,
            ),
          ),
          reason: s.label,
        );

        // Existing intact package must remain untouched and no .part left behind.
        expect(
          existing.readAsBytesSync(),
          equals(intactBytes),
          reason: s.label,
        );
        expect(
          tempDir.listSync().where((e) => e.path.endsWith('.part')),
          isEmpty,
          reason: s.label,
        );
      }
    });

    test(
      'rejects invalid filename, size over 256 MiB, and disallowed URL before IO',
      () async {
        var networkCalled = false;
        final client = MockClient((_) async {
          networkCalled = true;
          return http.Response.bytes(const <int>[1, 2, 3], 200);
        });
        final service = UpdateService(
          client: client,
          appMetaProvider: () async => metaFor(),
        );

        await expectLater(
          () => service.downloadApk(
            const AppReleaseAsset(
              name: '../escape.apk',
              size: 16,
              downloadUrl:
                  'https://github.com/$kOfficialGitHubRepo/releases/download/v0.8.7/duwu-v0.8.7-android.apk',
            ),
            onProgress: (_, _) {},
          ),
          throwsA(
            isA<UpdateException>().having(
              (e) => e.code,
              'code',
              UpdateErrorCode.invalidFileName,
            ),
          ),
        );

        await expectLater(
          () => service.downloadApk(
            const AppReleaseAsset(
              name: 'duwu-v0.8.7-android.apk',
              size: kMaxApkBytes + 1,
              downloadUrl:
                  'https://github.com/$kOfficialGitHubRepo/releases/download/v0.8.7/duwu-v0.8.7-android.apk',
            ),
            onProgress: (_, _) {},
          ),
          throwsA(
            isA<UpdateException>().having(
              (e) => e.code,
              'code',
              UpdateErrorCode.sizeLimitExceeded,
            ),
          ),
        );

        await expectLater(
          () => service.downloadApk(
            const AppReleaseAsset(
              name: 'duwu-v0.8.7-android.apk',
              size: 16,
              downloadUrl: 'https://untrusted.example/duwu-v0.8.7-android.apk',
            ),
            onProgress: (_, _) {},
          ),
          throwsA(
            isA<UpdateException>().having(
              (e) => e.code,
              'code',
              UpdateErrorCode.invalidUrl,
            ),
          ),
        );

        expect(networkCalled, isFalse);
        expect(tempDir.listSync(), isEmpty);
      },
    );

    test('refuses to follow local symlink at target APK or updatesDir', () async {
      if (Platform.isWindows) return;

      final outsideDir = Directory.systemTemp.createTempSync(
        'duwu_outside_target_',
      );
      try {
        final outsideFile = File('${outsideDir.path}/keep.apk')
          ..writeAsStringSync('keep');
        Link(
          '${tempDir.path}/duwu-v0.8.7-arm64-v8a.apk',
        ).createSync(outsideFile.path);

        final client = MockClient(
          (_) async => http.Response.bytes(List<int>.filled(16, 0x33), 200),
        );
        final service = UpdateService(
          client: client,
          appMetaProvider: () async => metaFor(),
        );

        await expectLater(
          () => service.downloadApk(
            const AppReleaseAsset(
              name: 'duwu-v0.8.7-arm64-v8a.apk',
              size: 16,
              downloadUrl:
                  'https://github.com/$kOfficialGitHubRepo/releases/download/v0.8.7/duwu-v0.8.7-arm64-v8a.apk',
            ),
            onProgress: (_, _) {},
          ),
          throwsA(
            isA<UpdateException>().having(
              (e) => e.code,
              'code',
              UpdateErrorCode.unsafePath,
            ),
          ),
        );
        expect(outsideFile.readAsStringSync(), 'keep');

        // Also reject symlinked updatesDir root.
        final linkRoot = '${tempDir.path}/linked_root';
        Link(linkRoot).createSync(outsideDir.path);
        final linkedService = UpdateService(
          client: client,
          appMetaProvider: () async => metaFor(dir: linkRoot),
        );
        await expectLater(
          () => linkedService.downloadApk(
            const AppReleaseAsset(
              name: 'duwu-v0.8.7-android.apk',
              size: 16,
              downloadUrl:
                  'https://github.com/$kOfficialGitHubRepo/releases/download/v0.8.7/duwu-v0.8.7-android.apk',
            ),
            onProgress: (_, _) {},
          ),
          throwsA(
            isA<UpdateException>().having(
              (e) => e.code,
              'code',
              UpdateErrorCode.unsafePath,
            ),
          ),
        );
      } finally {
        if (outsideDir.existsSync()) {
          outsideDir.deleteSync(recursive: true);
        }
      }
    });
  });
}
