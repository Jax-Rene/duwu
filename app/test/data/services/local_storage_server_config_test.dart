import 'dart:async';
import 'dart:convert';

import 'package:duwu_app/data/services/local_storage.dart';
import 'package:duwu_app/data/services/api_client.dart';
import 'package:duwu_app/data/repositories/duwu_repository.dart';
import 'package:duwu_app/domain/models/item.dart';
import 'package:duwu_app/domain/models/wish.dart';
import 'package:duwu_app/ui/core/theme.dart';
import 'package:duwu_app/ui/features/app_view_model.dart';
import 'package:duwu_app/ui/features/settings/settings_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeSecureKeyValueStore implements SecureKeyValueStore {
  _FakeSecureKeyValueStore([Map<String, String>? initialValues])
    : data = Map<String, String>.from(initialValues ?? const {});

  final Map<String, String> data;
  int readCalls = 0;
  int writeCalls = 0;
  int deleteCalls = 0;

  Object? readError;
  Object? writeError;
  Object? deleteError;
  bool ignoreWrites = false;
  bool ignoreDeletes = false;

  @override
  Future<String?> read(String key) async {
    readCalls++;
    if (readError != null) throw readError!;
    return data[key];
  }

  @override
  Future<void> write(String key, String value) async {
    writeCalls++;
    if (writeError != null) throw writeError!;
    if (!ignoreWrites) {
      data[key] = value;
    }
  }

  @override
  Future<void> delete(String key) async {
    deleteCalls++;
    if (deleteError != null) throw deleteError!;
    if (!ignoreDeletes) {
      data.remove(key);
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
  });

  group('LocalStorageService server config secure storage', () {
    test(
      'fresh install unbound config returns empty without accessing secure plugin',
      () async {
        final fakeStore = _FakeSecureKeyValueStore()
          ..readError = PlatformException(code: 'SHOULD_NOT_BE_CALLED')
          ..writeError = PlatformException(code: 'SHOULD_NOT_BE_CALLED')
          ..deleteError = PlatformException(code: 'SHOULD_NOT_BE_CALLED');

        final storage = LocalStorageService(secureStore: fakeStore);
        final loaded = await storage.loadServerConfig();

        expect(loaded.baseUrl, isEmpty);
        expect(loaded.apiToken, isEmpty);
        expect(loaded.allowInsecureLanHttp, isFalse);
        expect(storage.lastServerConfigError, isNull);
        expect(fakeStore.readCalls, 0);
        expect(fakeStore.writeCalls, 0);
        expect(fakeStore.deleteCalls, 0);

        await storage.saveServerConfig(const ServerConfig());
        expect(fakeStore.writeCalls, 0);
      },
    );

    const legacy = <String, Object>{
      'duwu_server_url': '  http://192.168.1.20:8080  ',
      'duwu_api_token': '  legacy-secret-token  ',
      'duwu_allow_insecure_lan_http': true,
    };
    const a = ServerConfig(baseUrl: 'https://a.test', apiToken: 'token-a');
    const b = ServerConfig(baseUrl: 'https://b.test', apiToken: 'token-b');
    const op = PendingSyncOp(
      id: 'op1',
      type: 'deleteItem',
      payload: {'itemId': 'i1'},
      createdAtMs: 123,
    );
    DuwuSnapshot snapshot(double amount) => DuwuSnapshot(
      items: const [],
      wishes: const [],
      savedAmount: amount,
      resistedCount: 1,
    );

    test(
      'migrates and verifies legacy credentials, snapshot and queue across restart',
      () async {
        SharedPreferences.setMockInitialValues(legacy);
        final storage = LocalStorageService();
        await storage.saveSnapshot(snapshot(700));
        await storage.savePendingOps([op]);
        final migrated = await storage.loadServerConfig();
        expect(migrated.baseUrl, 'http://192.168.1.20:8080');
        expect(migrated.apiToken, 'legacy-secret-token');
        expect(migrated.allowInsecureLanHttp, isTrue);
        expect(storage.lastServerConfigError, isNull);
        final prefs = await SharedPreferences.getInstance();
        for (final key in legacy.keys) {
          expect(prefs.containsKey(key), isFalse);
        }
        for (final key in prefs.getKeys()) {
          expect('${prefs.get(key)}', isNot(contains('legacy-secret-token')));
        }
        final vault = await const FlutterSecureStorage().readAll();
        expect(vault, hasLength(1));
        final value = jsonDecode(vault.values.single);
        expect(value['apiToken'], 'legacy-secret-token');
        expect(value['baseUrl'], migrated.baseUrl);
        expect(value['allowInsecureLanHttp'], isTrue);

        final restart = LocalStorageService();
        expect((await restart.loadServerConfig()).apiToken, migrated.apiToken);
        expect((await restart.loadSnapshot()).savedAmount, 700);
        expect((await restart.loadPendingOps()).single.id, op.id);
      },
    );

    test(
      'overwriting an origin does not mix the old token, new cache or previous pending writes',
      () async {
        final storage = LocalStorageService();
        await storage.saveServerBinding(a, snapshot(100), [op]);
        await storage.saveServerBinding(b, snapshot(200), []);
        final restart = LocalStorageService();
        final config = await restart.loadServerConfig();
        expect(config.apiToken, b.apiToken);
        expect(config.baseUrl, b.baseUrl);
        expect((await restart.loadSnapshot()).savedAmount, 200);
        expect((await restart.loadPendingOps()), isEmpty);
        final vault = await const FlutterSecureStorage().readAll();
        expect(vault, hasLength(1));
        expect(vault.values.single, isNot(contains(a.apiToken)));

        await restart.saveServerConfig(const ServerConfig());
        expect(
          (await LocalStorageService().loadServerConfig()).isConfigured,
          isFalse,
        );
        final unbound = await const FlutterSecureStorage().readAll();
        for (final raw in unbound.values) {
          expect(raw, isNot(contains(b.apiToken)));
        }
      },
    );

    test(
      'verify failure keeps legacy values until successful migration',
      () async {
        SharedPreferences.setMockInitialValues(legacy);
        final fake = _FakeSecureKeyValueStore()..ignoreWrites = true;
        final storage = LocalStorageService(secureStore: fake);
        expect(
          (await storage.loadServerConfig()).apiToken,
          'legacy-secret-token',
        );
        expect(storage.lastServerConfigError, isNotNull);
        final prefs = await SharedPreferences.getInstance();
        for (final key in legacy.keys) {
          expect(prefs.get(key), legacy[key]);
        }
        fake.ignoreWrites = false;
        expect(
          (await storage.loadServerConfig()).apiToken,
          'legacy-secret-token',
        );
        expect(prefs.containsKey('duwu_api_token'), isFalse);
        expect(storage.lastServerConfigError, isNull);
      },
    );

    test(
      'write, readback and plugin failures do not change the active origin or cache',
      () async {
        final fake = _FakeSecureKeyValueStore();
        final storage = LocalStorageService(secureStore: fake);
        await storage.saveServerBinding(a, snapshot(110), [op]);
        for (final failure in ['write', 'read', 'ignore']) {
          fake.writeError = failure == 'write' ? Exception('token-b') : null;
          fake.readError = failure == 'read' ? Exception('token-b') : null;
          if (failure == 'ignore') {
            fake.data.removeWhere((k, v) => v.contains(b.apiToken));
            fake.ignoreWrites = true;
          }
          await expectLater(
            storage.saveServerBinding(b, snapshot(220), []),
            throwsA(
              isA<SecureStorageException>().having(
                (e) => e.toString(),
                'redacted',
                isNot(contains(b.apiToken)),
              ),
            ),
          );
          fake.readError = null;
          final restart = LocalStorageService(secureStore: fake);
          expect((await restart.loadServerConfig()).apiToken, a.apiToken);
          expect((await restart.loadSnapshot()).savedAmount, 110);
          expect((await restart.loadPendingOps()).single.id, op.id);
        }
      },
    );

    test(
      'locked vault keeps the offline cache, queues edits and prevents rebinding to another server',
      () async {
        final fake = _FakeSecureKeyValueStore();
        final storage = LocalStorageService(secureStore: fake);
        await storage.saveServerBinding(a, snapshot(140), [op]);
        fake.readError = PlatformException(code: 'LOCKED');
        final repo = DuwuRepository(storage: storage, apiClient: ApiClient());
        await repo.init();
        expect(repo.serverConfig.isConfigured, isFalse);
        expect(storage.lastServerConfigError, isNotNull);
        expect(repo.snapshot.savedAmount, 140);
        await repo.deleteItem('i2');
        expect(repo.pendingSyncCount, 2);
        await expectLater(
          repo.prepareServerBind(b),
          throwsA(isA<SecureStorageException>()),
        );
        fake.readError = null;
        final restart = LocalStorageService(secureStore: fake);
        expect((await restart.loadServerConfig()).apiToken, a.apiToken);
        expect(await restart.loadPendingOps(), hasLength(2));
      },
    );

    const localItem = AssetItem(
      id: 'it_local_1',
      name: '旧相机',
      brand: '富士',
      category: '数码',
      price: 1200,
      purchaseDate: '2025-01-01',
      status: ItemStatus.active,
      room: '书房',
      container: '防潮箱',
    );
    const remoteItem = AssetItem(
      id: 'it_remote_1',
      name: '云端镜头',
      brand: '富士',
      category: '数码',
      price: 2600,
      purchaseDate: '2025-02-01',
      status: ItemStatus.active,
      room: '书房',
      container: '防潮箱',
    );
    const populatedLocal = DuwuSnapshot(
      items: [localItem],
      wishes: [],
      archivedWishes: [],
      savedAmount: 0,
      resistedCount: 0,
    );
    const populatedRemote = DuwuSnapshot(
      items: [remoteItem],
      wishes: [],
      archivedWishes: [],
      savedAmount: 0,
      resistedCount: 0,
    );
    const emptySnapshot = DuwuSnapshot(
      items: [],
      wishes: [],
      archivedWishes: [],
      savedAmount: 0,
      resistedCount: 0,
    );
    const aNewToken = ServerConfig(
      baseUrl: 'https://A.Test:443/',
      apiToken: 'token-a-new',
    );

    test(
      'stages SHA-256 origin fingerprint without plaintext endpoint, cleans stale slot, and fails closed',
      () async {
        final storage = LocalStorageService();
        expect(
          await storage.matchesActiveServerFingerprint(a.baseUrl),
          isFalse,
        );

        await storage.saveServerBinding(a, populatedLocal, [op]);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.containsKey('duwu_server_fingerprint_v1_a'), isTrue);
        expect(prefs.containsKey('duwu_server_fingerprint_v1_b'), isFalse);
        for (final key in prefs.getKeys()) {
          final val = '${prefs.get(key)}';
          expect(val, isNot(contains('a.test')));
          expect(val, isNot(contains(a.apiToken)));
        }
        expect(
          await storage.matchesActiveServerFingerprint('https://A.Test:443/'),
          isTrue,
        );
        expect(
          await storage.matchesActiveServerFingerprint(b.baseUrl),
          isFalse,
        );

        await storage.saveServerBinding(b, populatedRemote, []);
        expect(prefs.containsKey('duwu_server_fingerprint_v1_a'), isFalse);
        expect(prefs.containsKey('duwu_server_fingerprint_v1_b'), isTrue);
        expect(await storage.matchesActiveServerFingerprint(b.baseUrl), isTrue);
        expect(
          await storage.matchesActiveServerFingerprint(a.baseUrl),
          isFalse,
        );

        await prefs.remove('duwu_server_fingerprint_v1_b');
        expect(
          await storage.matchesActiveServerFingerprint(b.baseUrl),
          isFalse,
        );

        await prefs.setString('duwu_active_storage_slot_v1', 'invalid');
        expect(
          await storage.matchesActiveServerFingerprint(b.baseUrl),
          isFalse,
        );
        final broken = LocalStorageService();
        expect((await broken.loadServerConfig()).isConfigured, isFalse);
        expect(broken.lastServerConfigError, isNotNull);
      },
    );

    test(
      'wrong address or missing fingerprint rejects recovery before any network call',
      () async {
        final fake = _FakeSecureKeyValueStore();
        final storage = LocalStorageService(secureStore: fake);
        await storage.saveServerBinding(a, populatedLocal, [op]);
        fake.data.clear();

        final requests = <http.Request>[];
        final client = ApiClient(
          client: MockClient((req) async {
            requests.add(req);
            return http.Response(
              jsonEncode(populatedRemote.toJson()),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }),
        );
        final repo = DuwuRepository(storage: storage, apiClient: client);
        await repo.init();
        expect(repo.isServerCredentialsLocked, isTrue);

        await expectLater(
          repo.recoverOriginalServerCredentials(aNewToken, confirmed: false),
          throwsA(
            isA<DuwuSyncException>().having(
              (e) => e.code,
              'code',
              ServerBindErrorCode.confirmationRequired,
            ),
          ),
        );
        await expectLater(
          repo.recoverOriginalServerCredentials(b, confirmed: true),
          throwsA(
            isA<DuwuSyncException>().having(
              (e) => e.code,
              'code',
              ServerBindErrorCode.invalidUrl,
            ),
          ),
        );
        expect(requests, isEmpty);

        // Existing locked protections remain intact.
        await expectLater(
          repo.prepareServerBind(aNewToken),
          throwsA(isA<SecureStorageException>()),
        );
        await expectLater(
          repo.importBackupJson(jsonEncode(populatedRemote.toJson())),
          throwsA(isA<SecureStorageException>()),
        );

        // Missing fingerprint also fails closed before network.
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('duwu_server_fingerprint_v1_a');
        await expectLater(
          repo.recoverOriginalServerCredentials(aNewToken, confirmed: true),
          throwsA(
            isA<DuwuSyncException>().having(
              (e) => e.code,
              'code',
              ServerBindErrorCode.invalidUrl,
            ),
          ),
        );
        expect(requests, isEmpty);
        expect(repo.snapshot.items.single.id, localItem.id);
        expect(repo.pendingSyncCount, 1);
      },
    );

    test(
      'same origin with new token retains local data and pending ops without upload and allows later sync',
      () async {
        final fake = _FakeSecureKeyValueStore();
        final storage = LocalStorageService(secureStore: fake);
        await storage.saveServerBinding(a, populatedLocal, [op]);
        await storage.saveThemeMode('dark');
        await storage.saveCustomCategories(['摄影']);
        fake.data.clear();

        final requests = <({String method, String path, String? auth})>[];
        final client = ApiClient(
          client: MockClient((req) async {
            requests.add((
              method: req.method,
              path: req.url.path,
              auth: req.headers['Authorization'],
            ));
            if (req.method == 'GET' && req.url.path == '/api/v1/snapshot') {
              return http.Response(
                jsonEncode(populatedRemote.toJson()),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'},
              );
            }
            if (req.method == 'DELETE') {
              return http.Response('', 204);
            }
            return http.Response('unexpected', 500);
          }),
        );
        final repo = DuwuRepository(storage: storage, apiClient: client);
        await repo.init();
        await repo.deleteItem('i2');
        expect(repo.isServerCredentialsLocked, isTrue);
        expect(repo.pendingSyncCount, 2);

        await repo.recoverOriginalServerCredentials(aNewToken, confirmed: true);

        expect(requests, hasLength(1));
        expect(requests.single.method, 'GET');
        expect(requests.single.path, '/api/v1/snapshot');
        expect(requests.single.auth, 'Bearer token-a-new');

        expect(repo.isServerCredentialsLocked, isFalse);
        expect(storage.lastServerConfigError, isNull);
        expect(repo.serverConfig.baseUrl, 'https://a.test');
        expect(repo.serverConfig.apiToken, 'token-a-new');
        expect(repo.snapshot.items.single.id, localItem.id);
        expect(repo.pendingSyncCount, 2);
        expect(repo.themeMode, ThemeMode.dark);
        expect(repo.customCategories, ['摄影']);

        final restart = LocalStorageService(secureStore: fake);
        expect((await restart.loadServerConfig()).apiToken, 'token-a-new');
        expect((await restart.loadSnapshot()).items.single.id, localItem.id);
        expect(await restart.loadPendingOps(), hasLength(2));
        expect(fake.data, hasLength(1));

        // Later user-initiated sync replays pending ops and pulls remote state.
        await repo.syncWithServer();
        expect(repo.pendingSyncCount, 0);
        expect(repo.snapshot.items.single.id, remoteItem.id);
        expect(requests.where((r) => r.method == 'DELETE').map((r) => r.path), [
          '/api/v1/items/i1',
          '/api/v1/items/i2',
        ]);
      },
    );

    test(
      'rejects unexpectedly empty remote when local has data and preserves exportable state',
      () async {
        final fake = _FakeSecureKeyValueStore();
        final storage = LocalStorageService(secureStore: fake);
        await storage.saveServerBinding(a, populatedLocal, [op]);
        fake.data.clear();

        final client = ApiClient(
          client: MockClient(
            (_) async => http.Response(
              jsonEncode(emptySnapshot.toJson()),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            ),
          ),
        );
        final repo = DuwuRepository(storage: storage, apiClient: client);
        await repo.init();

        await expectLater(
          repo.recoverOriginalServerCredentials(aNewToken, confirmed: true),
          throwsA(
            isA<DuwuSyncException>().having(
              (e) => e.code,
              'code',
              ServerBindErrorCode.conflict,
            ),
          ),
        );
        expect(repo.isServerCredentialsLocked, isTrue);
        expect(repo.serverConfig.isConfigured, isFalse);
        expect(repo.snapshot.items.single.id, localItem.id);
        expect(repo.pendingSyncCount, 1);
        expect(repo.exportBackupJson(), contains(localItem.id));
      },
    );

    test(
      'fake secure store failure during recovery causes no data loss and keeps export available',
      () async {
        final fake = _FakeSecureKeyValueStore();
        final storage = LocalStorageService(secureStore: fake);
        await storage.saveServerBinding(a, populatedLocal, [op]);
        fake.data.clear();

        final client = ApiClient(
          client: MockClient(
            (_) async => http.Response(
              jsonEncode(populatedRemote.toJson()),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            ),
          ),
        );
        final repo = DuwuRepository(storage: storage, apiClient: client);
        await repo.init();

        for (final mode in ['writeError', 'readbackMismatch']) {
          fake.writeError = mode == 'writeError'
              ? PlatformException(code: 'WRITE_FAILED', message: 'token-a-new')
              : null;
          fake.ignoreWrites = mode == 'readbackMismatch';

          await expectLater(
            repo.recoverOriginalServerCredentials(aNewToken, confirmed: true),
            throwsA(
              isA<SecureStorageException>().having(
                (e) => e.toString(),
                'redacted',
                isNot(contains('token-a-new')),
              ),
            ),
          );
          expect(repo.isServerCredentialsLocked, isTrue);
          expect(repo.serverConfig.isConfigured, isFalse);
          expect(repo.snapshot.items.single.id, localItem.id);
          expect(repo.pendingSyncCount, 1);
          expect(repo.exportBackupJson(), contains(localItem.id));
        }
      },
    );

    test(
      'concurrent local mutation during recovery aborts cleanly via mutation epoch check',
      () async {
        final fake = _FakeSecureKeyValueStore();
        final storage = LocalStorageService(secureStore: fake);
        await storage.saveServerBinding(a, populatedLocal, [op]);
        fake.data.clear();

        final fetchStarted = Completer<void>();
        final allowFetchFinish = Completer<void>();
        final client = ApiClient(
          client: MockClient((_) async {
            fetchStarted.complete();
            await allowFetchFinish.future;
            return http.Response(
              jsonEncode(populatedRemote.toJson()),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }),
        );
        final repo = DuwuRepository(storage: storage, apiClient: client);
        await repo.init();

        final recovery = repo.recoverOriginalServerCredentials(
          aNewToken,
          confirmed: true,
        );
        await fetchStarted.future;
        await repo.deleteItem('i_concurrent');
        allowFetchFinish.complete();

        await expectLater(
          recovery,
          throwsA(
            isA<DuwuSyncException>().having(
              (e) => e.code,
              'code',
              ServerBindErrorCode.stalePlan,
            ),
          ),
        );
        expect(repo.isServerCredentialsLocked, isTrue);
        expect(repo.pendingSyncCount, 2);
      },
    );

    test(
      'atomic local state stays intact across credential loss, locked offline edits, recovery, server switch, unbind, and restart',
      () async {
        final fake = _FakeSecureKeyValueStore();
        final storage = LocalStorageService(secureStore: fake);
        await storage.saveServerBinding(a, populatedLocal, [op]);

        final prefs = await SharedPreferences.getInstance();
        expect(prefs.containsKey('duwu_local_state_v1_a'), isTrue);
        expect(prefs.containsKey('duwu_local_state_v1_b'), isFalse);

        // Simulate credential loss; locked offline mutation commits atomically to slot a.
        fake.data.clear();
        final client = ApiClient(
          client: MockClient(
            (_) async => http.Response(
              jsonEncode(populatedRemote.toJson()),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            ),
          ),
        );
        final lockedRepo = DuwuRepository(storage: storage, apiClient: client);
        await lockedRepo.init();
        expect(lockedRepo.isServerCredentialsLocked, isTrue);
        await lockedRepo.deleteItem('i_locked_edit');
        expect(lockedRepo.pendingSyncCount, 2);

        // Recover credentials -> flips to slot b and cleans slot a combined record.
        await lockedRepo.recoverOriginalServerCredentials(
          aNewToken,
          confirmed: true,
        );
        expect(prefs.containsKey('duwu_local_state_v1_b'), isTrue);
        expect(prefs.containsKey('duwu_local_state_v1_a'), isFalse);

        final afterRecovery = LocalStorageService(secureStore: fake);
        final loadedRecovery = await afterRecovery.loadLocalData();
        expect(loadedRecovery.snapshot.items.single.id, localItem.id);
        expect(loadedRecovery.pendingOps, hasLength(2));

        // Switch server -> flips back to slot a with server B snapshot and cleans slot b.
        await afterRecovery.saveServerBinding(b, populatedRemote, const []);
        expect(prefs.containsKey('duwu_local_state_v1_a'), isTrue);
        expect(prefs.containsKey('duwu_local_state_v1_b'), isFalse);

        // Unbind via saveServerConfig -> preserves combined local state across slot flip.
        await afterRecovery.saveServerConfig(const ServerConfig());
        expect(prefs.containsKey('duwu_local_state_v1_b'), isTrue);
        expect(prefs.containsKey('duwu_local_state_v1_a'), isFalse);

        final afterUnbind = LocalStorageService(secureStore: fake);
        expect((await afterUnbind.loadServerConfig()).isConfigured, isFalse);
        final loadedUnbind = await afterUnbind.loadLocalData();
        expect(loadedUnbind.snapshot.items.single.id, remoteItem.id);
        expect(loadedUnbind.pendingOps, isEmpty);
      },
    );

    test(
      'locked clearAllLocalData atomically unbinds via saveServerBinding, keeps state on error, and normal clear keeps binding',
      () async {
        const legacyHttp = ServerConfig(
          baseUrl: 'http://legacy.example.com',
          apiToken: 'legacy-token',
        );
        final fake = _FakeSecureKeyValueStore();
        final storage = LocalStorageService(secureStore: fake);
        await storage.saveServerBinding(legacyHttp, populatedLocal, [op]);
        fake.data.clear();

        final client = ApiClient(
          client: MockClient(
            (_) async => http.Response(
              jsonEncode(populatedRemote.toJson()),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            ),
          ),
        );
        final repo = DuwuRepository(storage: storage, apiClient: client);
        await repo.init();
        expect(repo.isServerCredentialsLocked, isTrue);
        expect(storage.lastServerConfigError, isNotNull);

        // Storage write failure preserves locked state, error, and local data.
        fake.writeError = PlatformException(
          code: 'WRITE_FAIL',
          message: 'secret-leak',
        );
        await expectLater(
          repo.clearAllLocalData(),
          throwsA(
            isA<SecureStorageException>().having(
              (e) => e.toString(),
              'redacted',
              isNot(contains('secret-leak')),
            ),
          ),
        );
        expect(repo.isServerCredentialsLocked, isTrue);
        expect(storage.lastServerConfigError, isNotNull);
        expect(repo.snapshot.items.single.id, localItem.id);
        expect(repo.pendingSyncCount, 1);
        final afterFail = await LocalStorageService(
          secureStore: fake,
        ).loadLocalData();
        expect(afterFail.snapshot.items.single.id, localItem.id);
        expect(afterFail.pendingOps, hasLength(1));

        // Succeeding locked clear atomically writes empty data, queue, and credentials.
        fake.writeError = null;
        await repo.clearAllLocalData();

        expect(repo.isServerCredentialsLocked, isFalse);
        expect(storage.lastServerConfigError, isNull);
        expect(repo.serverConfig.isConfigured, isFalse);
        expect(repo.snapshot.items, isEmpty);
        expect(repo.pendingSyncCount, 0);
        expect(
          await storage.matchesActiveServerFingerprint(legacyHttp.baseUrl),
          isFalse,
        );

        final prefs = await SharedPreferences.getInstance();
        expect(prefs.containsKey('duwu_local_state_v1_b'), isTrue);
        expect(prefs.containsKey('duwu_local_state_v1_a'), isFalse);
        expect(prefs.containsKey('duwu_server_fingerprint_v1_a'), isFalse);

        final restartStorage = LocalStorageService(secureStore: fake);
        expect((await restartStorage.loadServerConfig()).isConfigured, isFalse);
        expect(restartStorage.lastServerConfigError, isNull);
        final restartData = await restartStorage.loadLocalData();
        expect(restartData.snapshot.items, isEmpty);
        expect(restartData.pendingOps, isEmpty);

        // Escaped app can import backups and prepare binding to a new server.
        await repo.importBackupJson(jsonEncode(populatedLocal.toJson()));
        expect(repo.snapshot.items.single.id, localItem.id);
        final plan = await repo.prepareServerBind(b);
        expect(plan.mode, ServerBindMode.initialMerge);

        // Normal (unlocked) clear must NOT unbind the active server.
        await storage.saveServerBinding(b, populatedRemote, [op]);
        final boundRepo = DuwuRepository(storage: storage, apiClient: client);
        await boundRepo.init();
        expect(boundRepo.isServerCredentialsLocked, isFalse);

        await boundRepo.clearAllLocalData();
        expect(boundRepo.serverConfig.baseUrl, b.baseUrl);
        expect(boundRepo.serverConfig.apiToken, b.apiToken);
        expect(boundRepo.snapshot.items, isEmpty);
        expect(boundRepo.pendingSyncCount, 0);

        final afterNormalClear = LocalStorageService(secureStore: fake);
        expect(
          (await afterNormalClear.loadServerConfig()).apiToken,
          b.apiToken,
        );
        expect(
          (await afterNormalClear.loadLocalData()).snapshot.items,
          isEmpty,
        );
      },
    );

    testWidgets(
      'SettingsPage locked permanent clear explains unbinding and unlocks the page',
      (tester) async {
        final fake = _FakeSecureKeyValueStore();
        final storage = LocalStorageService(secureStore: fake);
        await storage.saveServerBinding(a, populatedLocal, [op]);
        fake.data.clear();

        final vm = AppViewModel(
          repository: DuwuRepository(storage: storage, apiClient: ApiClient()),
        );
        await vm.loadLocalState();
        expect(vm.isServerCredentialsLocked, isTrue);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(extensions: const [DuwuColors.light]),
            home: SettingsPage(vm: vm),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('凭证受限'), findsOneWidget);
        expect(find.text('恢复原服务器连接'), findsOneWidget);

        final listScrollable = find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        );
        await tester.scrollUntilVisible(
          find.text('清空本地数据'),
          300,
          scrollable: listScrollable,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('清空本地数据'));
        await tester.pumpAndSettle();

        expect(find.text('永久清空本机记录？'), findsOneWidget);
        expect(find.textContaining('同时解除已失效的服务器绑定'), findsOneWidget);

        final phraseField = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        );
        await tester.enterText(phraseField, '清空');
        await tester.pump();
        await tester.tap(find.text('永久清空'));
        await tester.pumpAndSettle();

        expect(vm.isServerCredentialsLocked, isFalse);
        expect(vm.serverConfigWarning, isNull);
        expect(vm.serverConfig.isConfigured, isFalse);
        expect(vm.rawAllItems, isEmpty);
        expect(vm.pendingSyncCount, 0);
        expect(find.text('已清空本机记录并解除失效绑定'), findsOneWidget);

        await tester.scrollUntilVisible(
          find.text('未绑定'),
          -300,
          scrollable: listScrollable,
        );
        await tester.pumpAndSettle();
        expect(find.text('未绑定'), findsOneWidget);
        expect(find.text('保存并同步'), findsOneWidget);
        expect(find.text('凭证受限'), findsNothing);
      },
    );
  });
}
