import 'dart:io';

import 'package:duwu_app/data/repositories/duwu_repository.dart';
import 'package:duwu_app/data/services/api_client.dart';
import 'package:duwu_app/data/services/local_storage.dart';
import 'package:duwu_app/domain/models/item.dart';
import 'package:duwu_app/domain/models/wish.dart';
import 'package:duwu_app/ui/core/theme.dart';
import 'package:duwu_app/ui/core/widgets.dart';
import 'package:duwu_app/ui/features/app_view_model.dart';
import 'package:duwu_app/ui/features/settings/settings_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _UpgradeTestStorage extends LocalStorageService {
  _UpgradeTestStorage({
    DuwuSnapshot? initialSnapshot,
    ServerConfig? initialConfig,
    List<PendingSyncOp>? initialPendingOps,
  }) : _snapshot =
           initialSnapshot ??
           const DuwuSnapshot(
             items: [],
             wishes: [],
             archivedWishes: [],
             savedAmount: 0,
             resistedCount: 0,
           ),
       _config = initialConfig ?? const ServerConfig(),
       _pendingOps = List<PendingSyncOp>.from(initialPendingOps ?? const []);

  DuwuSnapshot _snapshot;
  ServerConfig _config;
  List<PendingSyncOp> _pendingOps;
  String _themeMode = 'system';
  List<String> _customCategories = [];
  ReminderSettings _reminderSettings = const ReminderSettings();
  WidgetPreferences _widgetPreferences = const WidgetPreferences();

  bool failSaveServerBinding = false;
  final List<String> eventLog = [];
  int saveBindingCount = 0;
  DuwuSnapshot? lastCommittedBindingSnapshot;
  List<PendingSyncOp>? lastCommittedBindingOps;

  DuwuSnapshot get persistedSnapshot => _snapshot;
  ServerConfig get persistedConfig => _config;
  List<PendingSyncOp> get persistedPendingOps => List.unmodifiable(_pendingOps);

  @override
  Future<DuwuSnapshot> loadSnapshot() async => _snapshot;

  @override
  Future<void> saveLocalData(
    DuwuSnapshot snapshot,
    List<PendingSyncOp> ops,
  ) async {
    _snapshot = snapshot;
    _pendingOps = List<PendingSyncOp>.from(ops);
  }

  @override
  Future<void> saveSnapshot(DuwuSnapshot snapshot) async {
    _snapshot = snapshot;
  }

  @override
  Future<List<PendingSyncOp>> loadPendingOps() async =>
      List<PendingSyncOp>.from(_pendingOps);

  @override
  Future<void> savePendingOps(List<PendingSyncOp> ops) async {
    _pendingOps = List<PendingSyncOp>.from(ops);
  }

  @override
  Future<List<String>> loadCustomCategories() async =>
      List<String>.from(_customCategories);

  @override
  Future<void> saveCustomCategories(List<String> categories) async {
    _customCategories = List<String>.from(categories);
  }

  @override
  Future<ReminderSettings> loadReminderSettings() async => _reminderSettings;

  @override
  Future<void> saveReminderSettings(ReminderSettings settings) async {
    _reminderSettings = settings;
  }

  @override
  Future<WidgetPreferences> loadWidgetPreferences() async => _widgetPreferences;

  @override
  Future<void> saveWidgetPreferences(WidgetPreferences widgetPrefs) async {
    _widgetPreferences = widgetPrefs;
  }

  @override
  Future<ServerConfig> loadServerConfig() async => _config;

  @override
  Future<void> saveServerConfig(ServerConfig config) async {
    _config = config;
  }

  @override
  Future<void> saveServerBinding(
    ServerConfig config,
    DuwuSnapshot snapshot,
    List<PendingSyncOp> operations,
  ) async {
    eventLog.add('saveServerBinding:${config.baseUrl}');
    if (failSaveServerBinding) {
      throw const SecureStorageException('模拟存储写入失败');
    }
    saveBindingCount++;
    lastCommittedBindingSnapshot = snapshot;
    lastCommittedBindingOps = List<PendingSyncOp>.from(operations);
    await saveServerConfig(config);
    await saveSnapshot(snapshot);
    await savePendingOps(operations);
  }

  @override
  Future<String> loadThemeMode() async => _themeMode;

  @override
  Future<void> saveThemeMode(String mode) async {
    _themeMode = mode;
  }
}

class _FakeRemoteServer {
  _FakeRemoteServer({
    required this.validToken,
    List<AssetItem>? items,
    List<WishItem>? wishes,
    List<WishItem>? archivedWishes,
  }) : items = {for (final i in items ?? const <AssetItem>[]) i.id: i},
       wishes = {
         for (final w in wishes ?? const <WishItem>[]) w.id: w,
         for (final w in archivedWishes ?? const <WishItem>[]) w.id: w,
       };

  String validToken;
  final Map<String, AssetItem> items;
  final Map<String, WishItem> wishes;
  final List<String> callLog = [];
  final List<String> uploadedPaths = [];
  int fetchCount = 0;

  DuwuSnapshot toSnapshot() {
    final waiting = wishes.values
        .where((w) => w.status == WishStatus.waiting)
        .toList();
    final archived = wishes.values
        .where((w) => w.status != WishStatus.waiting)
        .toList();
    final abandoned = archived.where((w) => w.status == WishStatus.abandoned);
    return DuwuSnapshot(
      items: items.values.toList(),
      wishes: waiting,
      archivedWishes: archived,
      savedAmount: abandoned.fold<double>(0.0, (s, w) => s + w.price),
      resistedCount: abandoned.length,
    );
  }
}

class _FakeUpgradeApiClient extends ApiClient {
  _FakeUpgradeApiClient(this.servers, {this.sharedEventLog});

  final Map<String, _FakeRemoteServer> servers;
  final List<String>? sharedEventLog;
  int? failFetchOnAttempt;
  int _fetchAttempts = 0;
  int? failUpsertOnAttempt;
  int _upsertAttempts = 0;

  _FakeRemoteServer _auth(ServerConfig cfg, String opName) {
    requireValidServerConfig(cfg);
    final key = canonicalServerKey(cfg.baseUrl);
    final server = servers[key];
    if (server == null) {
      throw const SocketException('Unknown fake server');
    }
    server.callLog.add(opName);
    sharedEventLog?.add(opName);
    if (cfg.apiToken.trim() != server.validToken) {
      throw const ApiHttpException(401, 'Server error 401');
    }
    return server;
  }

  @override
  Future<DuwuSnapshot> fetchSnapshot(ServerConfig cfg) async {
    final server = _auth(cfg, 'fetchSnapshot');
    _fetchAttempts++;
    server.fetchCount++;
    if (failFetchOnAttempt != null && _fetchAttempts == failFetchOnAttempt) {
      throw const ApiHttpException(503, 'Server error 503');
    }
    return server.toSnapshot();
  }

  @override
  Future<String> uploadImage(ServerConfig cfg, File file) async {
    final server = _auth(cfg, 'uploadImage:${file.uri.pathSegments.last}');
    server.uploadedPaths.add(file.path);
    return '/uploads/${server.uploadedPaths.length}_${file.uri.pathSegments.last}';
  }

  @override
  Future<AssetItem> upsertItem(ServerConfig cfg, AssetItem item) async {
    final server = _auth(cfg, 'upsertItem:${item.id}');
    _upsertAttempts++;
    if (failUpsertOnAttempt != null && _upsertAttempts == failUpsertOnAttempt) {
      throw const ApiHttpException(500, 'Server error 500');
    }
    server.items[item.id] = item;
    return item;
  }

  @override
  Future<void> deleteItem(ServerConfig cfg, String itemId) async {
    final server = _auth(cfg, 'deleteItem:$itemId');
    server.items.remove(itemId);
  }

  @override
  Future<WishItem> upsertWish(ServerConfig cfg, WishItem wish) async {
    final server = _auth(cfg, 'upsertWish:${wish.id}');
    server.wishes[wish.id] = wish;
    return wish;
  }

  @override
  Future<void> deleteWish(ServerConfig cfg, String wishId) async {
    final server = _auth(cfg, 'deleteWish:$wishId');
    server.wishes.remove(wishId);
  }

  @override
  Future<AiConfigStatus> getAiConfig(ServerConfig cfg) async {
    _auth(cfg, 'getAiConfig');
    return const AiConfigStatus();
  }
}

AssetItem _item(
  String id,
  String name, {
  double price = 1000,
  String imageUrl = '',
  List<String> receiptUrls = const [],
}) {
  return AssetItem(
    id: id,
    name: name,
    brand: 'Brand',
    category: '数码',
    price: price,
    purchaseDate: '2026-01-10',
    status: ItemStatus.active,
    room: '书房',
    container: '桌面',
    imageUrl: imageUrl,
    receiptUrls: receiptUrls,
  );
}

WishItem _wish(
  String id,
  String name, {
  double price = 500,
  WishStatus status = WishStatus.waiting,
}) {
  return WishItem(
    id: id,
    name: name,
    brand: 'Brand',
    category: '数码',
    price: price,
    createdDate: '2026-01-12',
    coolDays: 14,
    status: status,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const legacyHttpUrl = 'http://duwu.example.com';
  const upgradedHttpsUrl = 'https://duwu.example.com';
  const legacyToken = 'legacy-http-token';
  const httpsToken = 'upgraded-https-token';

  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('duwu_https_upgrade_test_');
    ProductPhotoStage.activeApiToken = '';
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  File createTempImage(String name) {
    final file = File('${tempDir.path}/$name');
    file.writeAsBytesSync([0x89, 0x50, 0x4e, 0x47, 1, 2, 3]);
    return file;
  }

  group('isLegacyPublicHttpToHttpsUpgrade policy', () {
    test(
      'allows exact same normalized public host with default 80 -> 443 and root path',
      () {
        expect(
          isLegacyPublicHttpToHttpsUpgrade(
            'http://duwu.example.com',
            'https://duwu.example.com',
          ),
          isTrue,
        );
        expect(
          isLegacyPublicHttpToHttpsUpgrade(
            'HTTP://DUWU.EXAMPLE.COM:80/',
            'https://duwu.example.com:443/',
          ),
          isTrue,
        );
        expect(
          isLegacyPublicHttpToHttpsUpgrade('http://8.8.8.8', 'https://8.8.8.8'),
          isTrue,
        );
        expect(
          isLegacyPublicHttpToHttpsUpgrade(
            'http://[2001:4860:4860::8888]',
            'https://[2001:4860:4860::8888]',
          ),
          isTrue,
        );
      },
    );

    test(
      'rejects cross-host, LAN, loopback, non-default port, non-root path, userinfo, and downgrade',
      () {
        final disallowedPairs = <(String, String)>[
          // Cross-host / subdomain
          ('http://a.example.com', 'https://b.example.com'),
          ('http://duwu.example.com', 'https://www.duwu.example.com'),
          // LAN and loopback (not policy-blocked legacy public HTTP)
          ('http://192.168.1.20', 'https://192.168.1.20'),
          ('http://10.0.0.5', 'https://10.0.0.5'),
          ('http://nas.local', 'https://nas.local'),
          ('http://[fd00::1]', 'https://[fd00::1]'),
          ('http://localhost', 'https://localhost'),
          ('http://127.0.0.1', 'https://127.0.0.1'),
          ('http://[::1]', 'https://[::1]'),
          // Non-default ports
          ('http://duwu.example.com:8080', 'https://duwu.example.com'),
          ('http://duwu.example.com', 'https://duwu.example.com:8443'),
          ('http://duwu.example.com:8080', 'https://duwu.example.com:8443'),
          // Non-root paths
          ('http://duwu.example.com/duwu', 'https://duwu.example.com/duwu'),
          ('http://duwu.example.com/duwu', 'https://duwu.example.com'),
          ('http://duwu.example.com', 'https://duwu.example.com/duwu'),
          ('http://duwu.example.com//', 'https://duwu.example.com'),
          // Userinfo / query / fragment
          ('http://user:pass@duwu.example.com', 'https://duwu.example.com'),
          ('http://duwu.example.com', 'https://user@duwu.example.com'),
          ('http://@duwu.example.com', 'https://duwu.example.com'),
          ('http://duwu.example.com', 'https://@duwu.example.com'),
          ('http://duwu.example.com?a=1', 'https://duwu.example.com'),
          ('http://duwu.example.com', 'https://duwu.example.com#frag'),
          // Downgrade or already HTTPS
          ('https://duwu.example.com', 'http://duwu.example.com'),
          ('https://duwu.example.com', 'https://duwu.example.com'),
        ];

        for (final (prev, next) in disallowedPairs) {
          expect(
            isLegacyPublicHttpToHttpsUpgrade(prev, next),
            isFalse,
            reason: 'Should reject upgrade from $prev to $next',
          );
        }
      },
    );

    test(
      'parsePastedServerConfig clears old token when pasting HTTPS URL for same host without #token',
      () {
        const boundHttp = ServerConfig(
          baseUrl: legacyHttpUrl,
          apiToken: legacyToken,
        );
        final res = parsePastedServerConfig(
          upgradedHttpsUrl,
          currentUrl: legacyHttpUrl,
          currentToken: legacyToken,
          boundConfig: boundHttp,
        );
        expect(res.isError, isFalse);
        expect(res.url, upgradedHttpsUrl);
        expect(res.token, isEmpty);
        expect(res.clearedOldToken, isTrue);
      },
    );
  });

  group('Same-server legacy public HTTP -> HTTPS upgrade flow', () {
    test(
      'preflights read-only, enforces explicit confirmation for legacy callers, commits before syncing, and flushes pending ops and local photos over HTTPS',
      () async {
        final photo = createTempImage('canon.png');
        final receipt = createTempImage('canon_receipt.png');
        final offlineCanon = _item(
          'it_canon',
          'Canon R6',
          price: 12999,
          imageUrl: 'file:${photo.path}',
          receiptUrls: ['file:${receipt.path}'],
        );
        final historicalCoffee = _item('it_coffee', 'Coffee Mill', price: 1200);

        final storage = _UpgradeTestStorage(
          initialConfig: const ServerConfig(
            baseUrl: legacyHttpUrl,
            apiToken: legacyToken,
          ),
          initialSnapshot: DuwuSnapshot(
            items: [historicalCoffee, offlineCanon],
            wishes: const [],
            archivedWishes: const [],
            savedAmount: 0,
            resistedCount: 0,
          ),
          initialPendingOps: [
            PendingSyncOp(
              id: 'op_canon',
              type: 'upsertItem',
              payload: offlineCanon.toJson(),
              createdAtMs: 1000,
            ),
          ],
        );

        final httpsServer = _FakeRemoteServer(
          validToken: httpsToken,
          items: [historicalCoffee],
        );
        final api = _FakeUpgradeApiClient({
          canonicalServerKey(upgradedHttpsUrl)!: httpsServer,
        }, sharedEventLog: storage.eventLog);
        final repo = DuwuRepository(storage: storage, apiClient: api);
        final vm = AppViewModel(repository: repo);
        await vm.loadLocalState();

        // Syncing directly on legacy public HTTP must remain blocked.
        await expectLater(
          () => repo.syncWithServer(),
          throwsA(
            isA<DuwuSyncException>().having(
              (e) => e.code,
              'code',
              ServerBindErrorCode.publicHttpNotAllowed,
            ),
          ),
        );

        const httpsCfg = ServerConfig(
          baseUrl: upgradedHttpsUrl,
          apiToken: httpsToken,
          allowInsecureLanHttp:
              true, // Should be normalized to false for HTTPS.
        );

        // Phase 1: read-only preflight only.
        final plan = await vm.prepareServerBind(httpsCfg);
        expect(plan.mode, ServerBindMode.sameServerHttpsUpgrade);
        expect(plan.needsUserConfirmation, isTrue);
        expect(plan.hasConflicts, isFalse);
        expect(plan.pendingSyncCount, 1);
        expect(plan.localMediaToUploadCount, 2);
        expect(plan.sharedRecordCount, 1);
        expect(plan.targetConfig.allowInsecureLanHttp, isFalse);
        expect(httpsServer.callLog, ['fetchSnapshot']);
        expect(httpsServer.uploadedPaths, isEmpty);
        expect(vm.serverConfig.baseUrl, legacyHttpUrl);
        expect(storage.persistedConfig.baseUrl, legacyHttpUrl);
        expect(vm.pendingSyncCount, 1);

        // Legacy API callers without dedicated HTTPS upgrade confirmation must be blocked.
        for (final call in [
          () => vm.verifyAndBindServer(httpsCfg),
          () => vm.verifyAndBindServer(httpsCfg, confirmServerSwitch: true),
          () => vm.verifyAndBindServer(httpsCfg, confirmInitialMerge: true),
          () => vm.commitServerBind(plan),
          () => repo.commitServerBind(plan),
        ]) {
          await expectLater(
            call(),
            throwsA(
              isA<DuwuSyncException>().having(
                (e) => e.code,
                'code',
                ServerBindErrorCode.confirmationRequired,
              ),
            ),
          );
        }
        expect(vm.serverConfig.baseUrl, legacyHttpUrl);
        expect(storage.saveBindingCount, 0);
        expect(httpsServer.uploadedPaths, isEmpty);
        expect(httpsServer.items.keys.toSet(), {'it_coffee'});

        // Phase 2: commit with explicit confirmation.
        storage.eventLog.clear();
        await vm.commitServerBind(plan, confirmSameServerHttpsUpgrade: true);

        // Verify durable commit preserved offline snapshot & queue BEFORE any upload/replay.
        expect(storage.saveBindingCount, 1);
        expect(storage.lastCommittedBindingOps, hasLength(1));
        expect(
          storage.lastCommittedBindingSnapshot!.items.map((e) => e.id).toSet(),
          {'it_coffee', 'it_canon'},
        );
        final commitIdx = storage.eventLog.indexOf(
          'saveServerBinding:$upgradedHttpsUrl',
        );
        final firstUploadIdx = storage.eventLog.indexWhere(
          (e) => e.startsWith('uploadImage:'),
        );
        final firstUpsertIdx = storage.eventLog.indexWhere(
          (e) => e.startsWith('upsertItem:'),
        );
        expect(commitIdx, greaterThanOrEqualTo(0));
        expect(firstUploadIdx, greaterThan(commitIdx));
        expect(firstUpsertIdx, greaterThan(commitIdx));

        // Final synced state over HTTPS.
        expect(vm.serverConfig.baseUrl, upgradedHttpsUrl);
        expect(vm.serverConfig.apiToken, httpsToken);
        expect(vm.serverConfig.allowInsecureLanHttp, isFalse);
        expect(ProductPhotoStage.activeApiToken, httpsToken);
        expect(vm.pendingSyncCount, 0);
        expect(vm.unuploadedLocalMediaCount, 0);
        expect(httpsServer.uploadedPaths, hasLength(2));
        expect(httpsServer.items.keys.toSet(), {'it_coffee', 'it_canon'});
        expect(
          httpsServer.items['it_canon']!.imageUrl,
          startsWith('/uploads/'),
        );
        expect(
          httpsServer.items['it_canon']!.receiptUrls.single,
          startsWith('/uploads/'),
        );
        expect(vm.allItems.map((e) => e.id).toSet(), {'it_coffee', 'it_canon'});
      },
    );

    test(
      'supports explicit verifyAndBindServer with unuploaded local media backfill and offline delete evidence',
      () async {
        final photo = createTempImage('backfill.png');
        final storage1 = _UpgradeTestStorage(
          initialConfig: const ServerConfig(
            baseUrl: legacyHttpUrl,
            apiToken: legacyToken,
          ),
          initialSnapshot: DuwuSnapshot(
            items: [
              _item('it_coffee', 'Coffee Mill', imageUrl: 'file:${photo.path}'),
            ],
            wishes: const [],
            archivedWishes: const [],
            savedAmount: 0,
            resistedCount: 0,
          ),
        );
        final server1 = _FakeRemoteServer(
          validToken: httpsToken,
          items: [_item('it_coffee', 'Coffee Mill')],
        );
        final api1 = _FakeUpgradeApiClient({
          canonicalServerKey(upgradedHttpsUrl)!: server1,
        });
        final vm1 = AppViewModel(
          repository: DuwuRepository(storage: storage1, apiClient: api1),
        );
        await vm1.loadLocalState();

        await vm1.verifyAndBindServer(
          const ServerConfig(baseUrl: upgradedHttpsUrl, apiToken: httpsToken),
          confirmSameServerHttpsUpgrade: true,
        );
        expect(vm1.serverConfig.baseUrl, upgradedHttpsUrl);
        expect(vm1.unuploadedLocalMediaCount, 0);
        expect(server1.items['it_coffee']!.imageUrl, startsWith('/uploads/'));

        // Offline delete of the sole item still matches remote ID via pending op.
        final storage2 = _UpgradeTestStorage(
          initialConfig: const ServerConfig(
            baseUrl: legacyHttpUrl,
            apiToken: legacyToken,
          ),
          initialPendingOps: const [
            PendingSyncOp(
              id: 'op_del_only',
              type: 'deleteItem',
              payload: {'itemId': 'it_only'},
              createdAtMs: 2000,
            ),
          ],
        );
        final server2 = _FakeRemoteServer(
          validToken: httpsToken,
          items: [_item('it_only', 'Only Item')],
        );
        final api2 = _FakeUpgradeApiClient({
          canonicalServerKey(upgradedHttpsUrl)!: server2,
        });
        final vm2 = AppViewModel(
          repository: DuwuRepository(storage: storage2, apiClient: api2),
        );
        await vm2.loadLocalState();

        await vm2.verifyAndBindServer(
          const ServerConfig(baseUrl: upgradedHttpsUrl, apiToken: httpsToken),
          confirmSameServerHttpsUpgrade: true,
        );
        expect(vm2.serverConfig.baseUrl, upgradedHttpsUrl);
        expect(vm2.pendingSyncCount, 0);
        expect(server2.items, isEmpty);
      },
    );

    test(
      'preserves existing unsynced-change blocks for cross-host, LAN, loopback, non-default port, non-root path, and downgrade',
      () async {
        final cases =
            <(String prevUrl, ServerConfig target, ServerBindErrorCode code)>[
              (
                'http://a.example.com',
                const ServerConfig(
                  baseUrl: 'https://b.example.com',
                  apiToken: httpsToken,
                ),
                ServerBindErrorCode.unsyncedChangesBeforeSwitch,
              ),
              (
                'http://duwu.example.com:8080',
                const ServerConfig(
                  baseUrl: 'https://duwu.example.com',
                  apiToken: httpsToken,
                ),
                ServerBindErrorCode.unsyncedChangesBeforeSwitch,
              ),
              (
                'http://duwu.example.com',
                const ServerConfig(
                  baseUrl: 'https://duwu.example.com:8443',
                  apiToken: httpsToken,
                ),
                ServerBindErrorCode.unsyncedChangesBeforeSwitch,
              ),
              (
                'http://duwu.example.com/duwu',
                const ServerConfig(
                  baseUrl: 'https://duwu.example.com/duwu',
                  apiToken: httpsToken,
                ),
                ServerBindErrorCode.unsyncedChangesBeforeSwitch,
              ),
              (
                'http://192.168.1.20',
                const ServerConfig(
                  baseUrl: 'https://192.168.1.20',
                  apiToken: httpsToken,
                ),
                ServerBindErrorCode.unsyncedChangesBeforeSwitch,
              ),
              (
                'http://localhost',
                const ServerConfig(
                  baseUrl: 'https://localhost',
                  apiToken: httpsToken,
                ),
                ServerBindErrorCode.unsyncedChangesBeforeSwitch,
              ),
              (
                'https://duwu.example.com',
                const ServerConfig(
                  baseUrl: 'http://duwu.example.com',
                  apiToken: httpsToken,
                ),
                ServerBindErrorCode.publicHttpNotAllowed,
              ),
              (
                'https://192.168.1.20',
                const ServerConfig(
                  baseUrl: 'http://192.168.1.20',
                  apiToken: httpsToken,
                  allowInsecureLanHttp: true,
                ),
                ServerBindErrorCode.unsyncedChangesBeforeSwitch,
              ),
            ];

        for (final (prevUrl, target, expectedCode) in cases) {
          final targetServer = _FakeRemoteServer(
            validToken: httpsToken,
            items: [_item('it_shared', 'Shared')],
          );
          final targetKey = canonicalServerKey(target.baseUrl);
          final api = _FakeUpgradeApiClient({?targetKey: targetServer});
          final storage = _UpgradeTestStorage(
            initialConfig: ServerConfig(
              baseUrl: prevUrl,
              apiToken: legacyToken,
              allowInsecureLanHttp: prevUrl.contains('192.168.'),
            ),
            initialSnapshot: DuwuSnapshot(
              items: [_item('it_shared', 'Shared')],
              wishes: const [],
              archivedWishes: const [],
              savedAmount: 0,
              resistedCount: 0,
            ),
            initialPendingOps: [
              PendingSyncOp(
                id: 'op_1',
                type: 'upsertItem',
                payload: _item('it_shared', 'Shared Edited').toJson(),
                createdAtMs: 1,
              ),
            ],
          );
          final repo = DuwuRepository(storage: storage, apiClient: api);
          await repo.init();

          await expectLater(
            repo.prepareServerBind(target),
            throwsA(
              isA<DuwuSyncException>().having(
                (e) => e.code,
                'code',
                expectedCode,
              ),
            ),
            reason: 'Expected $expectedCode for $prevUrl -> ${target.baseUrl}',
          );
          expect(
            targetServer.callLog,
            isEmpty,
            reason: 'Must not contact ${target.baseUrl} when blocked',
          );
          expect(repo.serverConfig.baseUrl, prevUrl);
        }
      },
    );

    test(
      'tailors unsyncedChangesBeforeSwitch guidance for blocked public HTTP and unconfirmed LAN HTTP',
      () async {
        final photo = createTempImage('switch_guard.png');
        final cases = <(ServerConfig, ServerConfig, List<String>, String)>[
          (
            const ServerConfig(
              baseUrl: 'http://duwu.example.com:8080',
              apiToken: legacyToken,
            ),
            const ServerConfig(
              baseUrl: 'https://duwu.example.com',
              apiToken: httpsToken,
            ),
            ['原公网 HTTP 已无法连接', '已保留现有记录并停止切换', '单独保存', '不要清空'],
            '请连回原服务器',
          ),
          (
            const ServerConfig(
              baseUrl: 'http://duwu.example.com/duwu',
              apiToken: legacyToken,
            ),
            const ServerConfig(
              baseUrl: 'https://duwu.example.com/duwu',
              apiToken: httpsToken,
            ),
            ['原公网 HTTP 已无法连接', '单独保存', '不要清空'],
            '请连回原服务器',
          ),
          (
            const ServerConfig(
              baseUrl: 'http://a.example.com',
              apiToken: legacyToken,
            ),
            const ServerConfig(
              baseUrl: 'https://b.example.com',
              apiToken: httpsToken,
            ),
            ['原公网 HTTP 已无法连接', '单独保存', '不要清空'],
            '请连回原服务器',
          ),
          (
            const ServerConfig(
              baseUrl: 'http://192.168.1.20:8080',
              apiToken: legacyToken,
            ),
            const ServerConfig(
              baseUrl: 'https://192.168.1.20',
              apiToken: httpsToken,
            ),
            ['原局域网 HTTP 尚未确认', '确认原局域网连接', 'HTTPS'],
            '请连回原服务器',
          ),
          (
            const ServerConfig(
              baseUrl: 'https://a.example.com',
              apiToken: legacyToken,
            ),
            const ServerConfig(
              baseUrl: 'https://b.example.com',
              apiToken: httpsToken,
            ),
            ['请连回原服务器，同步后再切换。'],
            '原公网 HTTP',
          ),
        ];

        for (final (prev, target, expectedParts, forbidden) in cases) {
          final targetServer = _FakeRemoteServer(validToken: httpsToken);
          final api = _FakeUpgradeApiClient({
            canonicalServerKey(target.baseUrl)!: targetServer,
          });
          final item = _item('it_1', 'Camera', imageUrl: 'file:${photo.path}');
          final repo = DuwuRepository(
            storage: _UpgradeTestStorage(
              initialConfig: prev,
              initialSnapshot: DuwuSnapshot(
                items: [item],
                wishes: const [],
                archivedWishes: const [],
                savedAmount: 0,
                resistedCount: 0,
              ),
              initialPendingOps: [
                PendingSyncOp(
                  id: 'op_1',
                  type: 'upsertItem',
                  payload: item.toJson(),
                  createdAtMs: 1,
                ),
              ],
            ),
            apiClient: api,
          );
          await repo.init();
          var matcher = isA<DuwuSyncException>()
              .having(
                (e) => e.code,
                'code',
                ServerBindErrorCode.unsyncedChangesBeforeSwitch,
              )
              .having((e) => e.userMessage, 'msg', isNot(contains(forbidden)));
          for (final part in expectedParts) {
            matcher = matcher.having(
              (e) => e.userMessage,
              'msg',
              contains(part),
            );
          }
          await expectLater(repo.prepareServerBind(target), throwsA(matcher));
          expect(targetServer.callLog, isEmpty);
          expect(repo.serverConfig.baseUrl, prev.baseUrl);
        }
      },
    );

    test(
      'rejects upgrade fail-closed with actionable guidance when target HTTPS DB is empty, unrelated, seed-only, or changes before commit',
      () async {
        final localItem = _item('it_hist', 'Historical Camera');
        final pendingItem = _item('it_new', 'Offline Lens');

        DuwuRepository buildRepo(
          _FakeRemoteServer remoteServer, {
          bool includePending = true,
          List<AssetItem>? localItems,
        }) {
          final storage = _UpgradeTestStorage(
            initialConfig: const ServerConfig(
              baseUrl: legacyHttpUrl,
              apiToken: legacyToken,
            ),
            initialSnapshot: DuwuSnapshot(
              items: localItems ?? [localItem, if (includePending) pendingItem],
              wishes: const [],
              archivedWishes: const [],
              savedAmount: 0,
              resistedCount: 0,
            ),
            initialPendingOps: includePending
                ? [
                    PendingSyncOp(
                      id: 'op_new',
                      type: 'upsertItem',
                      payload: pendingItem.toJson(),
                      createdAtMs: 100,
                    ),
                  ]
                : const [],
          );
          final api = _FakeUpgradeApiClient({
            canonicalServerKey(upgradedHttpsUrl)!: remoteServer,
          });
          return DuwuRepository(storage: storage, apiClient: api);
        }

        const httpsCfg = ServerConfig(
          baseUrl: upgradedHttpsUrl,
          apiToken: httpsToken,
        );

        // 1. Target HTTPS DB is empty while local has historical + pending data.
        final emptyRemote = _FakeRemoteServer(validToken: httpsToken);
        final repoEmpty = buildRepo(emptyRemote);
        await repoEmpty.init();
        await expectLater(
          repoEmpty.prepareServerBind(httpsCfg),
          throwsA(
            isA<DuwuSyncException>()
                .having((e) => e.code, 'code', ServerBindErrorCode.conflict)
                .having((e) => e.userMessage, 'msg', contains('复制全量 JSON 备份'))
                .having((e) => e.userMessage, 'msg', contains('同一数据目录')),
          ),
        );
        expect(emptyRemote.callLog, ['fetchSnapshot']);
        expect(repoEmpty.serverConfig.baseUrl, legacyHttpUrl);
        expect(repoEmpty.pendingSyncCount, 1);

        // 2. Target HTTPS DB is empty even when pending ops == 0 (local has historical bound data).
        final emptyRemoteNoPending = _FakeRemoteServer(validToken: httpsToken);
        final repoNoPending = buildRepo(
          emptyRemoteNoPending,
          includePending: false,
        );
        await repoNoPending.init();
        await expectLater(
          repoNoPending.prepareServerBind(httpsCfg),
          throwsA(
            isA<DuwuSyncException>().having(
              (e) => e.code,
              'code',
              ServerBindErrorCode.conflict,
            ),
          ),
        );
        expect(repoNoPending.serverConfig.baseUrl, legacyHttpUrl);
        expect(repoNoPending.snapshot.items.map((e) => e.id), ['it_hist']);

        // 3. Target HTTPS DB has unrelated records (zero shared IDs).
        final unrelatedRemote = _FakeRemoteServer(
          validToken: httpsToken,
          items: [_item('it_someone_else', 'Other Server Item')],
        );
        final repoUnrelated = buildRepo(unrelatedRemote);
        await repoUnrelated.init();
        await expectLater(
          repoUnrelated.prepareServerBind(httpsCfg),
          throwsA(
            isA<DuwuSyncException>()
                .having((e) => e.code, 'code', ServerBindErrorCode.conflict)
                .having((e) => e.userMessage, 'msg', contains('证据不足'))
                .having((e) => e.userMessage, 'msg', contains('复制全量 JSON 备份')),
          ),
        );
        expect(unrelatedRemote.callLog, ['fetchSnapshot']);
        expect(unrelatedRemote.items.keys.toSet(), {'it_someone_else'});
        expect(repoUnrelated.serverConfig.baseUrl, legacyHttpUrl);
        expect(repoUnrelated.pendingSyncCount, 1);

        // 4. Demo seed_* IDs must never count as shared server identity evidence.
        final seedOnlyRemote = _FakeRemoteServer(
          validToken: httpsToken,
          items: [_item('seed_demo', 'Demo Seed')],
        );
        final repoSeedOnly = buildRepo(
          seedOnlyRemote,
          localItems: [_item('seed_demo', 'Demo Seed'), localItem, pendingItem],
        );
        await repoSeedOnly.init();
        await expectLater(
          repoSeedOnly.prepareServerBind(httpsCfg),
          throwsA(
            isA<DuwuSyncException>().having(
              (e) => e.code,
              'code',
              ServerBindErrorCode.conflict,
            ),
          ),
        );
        expect(repoSeedOnly.serverConfig.baseUrl, legacyHttpUrl);

        // 5. TOCTOU: target DB matches at prepare time, then gets wiped before commit.
        final toctouRemote = _FakeRemoteServer(
          validToken: httpsToken,
          items: [localItem],
        );
        final repoToctou = buildRepo(toctouRemote);
        await repoToctou.init();
        final plan = await repoToctou.prepareServerBind(httpsCfg);
        expect(plan.mode, ServerBindMode.sameServerHttpsUpgrade);

        toctouRemote.items.clear();
        await expectLater(
          repoToctou.commitServerBind(
            plan,
            confirmSameServerHttpsUpgrade: true,
          ),
          throwsA(
            isA<DuwuSyncException>().having(
              (e) => e.code,
              'code',
              ServerBindErrorCode.conflict,
            ),
          ),
        );
        expect(toctouRemote.callLog, ['fetchSnapshot', 'fetchSnapshot']);
        expect(repoToctou.serverConfig.baseUrl, legacyHttpUrl);
        expect(repoToctou.pendingSyncCount, 1);
      },
    );

    test(
      'preserves old config and sends zero writes if binding commit fails; preserves HTTPS and pending queue if post-commit sync fails',
      () async {
        final hist = _item('it_hist', 'Coffee Mill');
        final pending = _item('it_pending', 'Offline Tripod');

        // Case A: storage commit fails -> zero writes to remote, old HTTP config preserved.
        final storageFailCommit = _UpgradeTestStorage(
          initialConfig: const ServerConfig(
            baseUrl: legacyHttpUrl,
            apiToken: legacyToken,
          ),
          initialSnapshot: DuwuSnapshot(
            items: [hist, pending],
            wishes: const [],
            archivedWishes: const [],
            savedAmount: 0,
            resistedCount: 0,
          ),
          initialPendingOps: [
            PendingSyncOp(
              id: 'op_1',
              type: 'upsertItem',
              payload: pending.toJson(),
              createdAtMs: 1,
            ),
          ],
        )..failSaveServerBinding = true;

        final serverA = _FakeRemoteServer(
          validToken: httpsToken,
          items: [hist],
        );
        final apiA = _FakeUpgradeApiClient({
          canonicalServerKey(upgradedHttpsUrl)!: serverA,
        });
        final repoA = DuwuRepository(
          storage: storageFailCommit,
          apiClient: apiA,
        );
        await repoA.init();

        const httpsCfg = ServerConfig(
          baseUrl: upgradedHttpsUrl,
          apiToken: httpsToken,
        );
        final planA = await repoA.prepareServerBind(httpsCfg);
        await expectLater(
          repoA.commitServerBind(planA, confirmSameServerHttpsUpgrade: true),
          throwsA(isA<SecureStorageException>()),
        );
        expect(repoA.serverConfig.baseUrl, legacyHttpUrl);
        expect(storageFailCommit.persistedConfig.baseUrl, legacyHttpUrl);
        expect(repoA.pendingSyncCount, 1);
        expect(serverA.callLog, ['fetchSnapshot', 'fetchSnapshot']);
        expect(serverA.items.keys.toSet(), {'it_hist'});

        // Case B: commit succeeds, follow-up sync fails -> HTTPS committed and queue preserved for retry.
        final storageSyncRetry = _UpgradeTestStorage(
          initialConfig: const ServerConfig(
            baseUrl: legacyHttpUrl,
            apiToken: legacyToken,
          ),
          initialSnapshot: DuwuSnapshot(
            items: [hist, pending],
            wishes: const [],
            archivedWishes: const [],
            savedAmount: 0,
            resistedCount: 0,
          ),
          initialPendingOps: [
            PendingSyncOp(
              id: 'op_retry',
              type: 'upsertItem',
              payload: pending.toJson(),
              createdAtMs: 2,
            ),
          ],
        );
        final serverB = _FakeRemoteServer(
          validToken: httpsToken,
          items: [hist],
        );
        final apiB = _FakeUpgradeApiClient({
          canonicalServerKey(upgradedHttpsUrl)!: serverB,
        })..failUpsertOnAttempt = 1;
        final vmB = AppViewModel(
          repository: DuwuRepository(
            storage: storageSyncRetry,
            apiClient: apiB,
          ),
        );
        await vmB.loadLocalState();

        final planB = await vmB.prepareServerBind(httpsCfg);
        final commitResultB = await vmB.commitServerBind(
          planB,
          confirmSameServerHttpsUpgrade: true,
        );

        expect(commitResultB.followUpSyncSucceeded, isFalse);
        expect(vmB.serverConfig.baseUrl, upgradedHttpsUrl);
        expect(storageSyncRetry.persistedConfig.baseUrl, upgradedHttpsUrl);
        expect(ProductPhotoStage.activeApiToken, httpsToken);
        expect(vmB.lastSyncError, isNotNull);
        expect(vmB.lastSyncError, isNot(contains('Server error')));
        expect(vmB.lastSyncError, isNot(contains('绑定失败')));
        expect(vmB.pendingSyncCount, 1);
        expect(storageSyncRetry.persistedPendingOps, hasLength(1));
        expect(vmB.allItems.map((e) => e.id).toSet(), {
          'it_hist',
          'it_pending',
        });

        // Subsequent retry succeeds cleanly over HTTPS.
        expect(await vmB.syncNow(), isTrue);
        expect(vmB.lastSyncError, isNull);
        expect(vmB.pendingSyncCount, 0);
        expect(serverB.items.keys.toSet(), {'it_hist', 'it_pending'});
      },
    );

    test(
      'commits freshRemote directly without stale data when upgrading with zero pending ops and zero local media',
      () async {
        final hist = _item('it_hist', 'Coffee Mill');
        final remoteNew = _item('it_remote_new', 'Web Added Grinder');
        final storage = _UpgradeTestStorage(
          initialConfig: const ServerConfig(
            baseUrl: legacyHttpUrl,
            apiToken: legacyToken,
          ),
          initialSnapshot: DuwuSnapshot(
            items: [hist],
            wishes: const [],
            archivedWishes: const [],
            savedAmount: 0,
            resistedCount: 0,
          ),
        );
        final server = _FakeRemoteServer(
          validToken: httpsToken,
          items: [hist, remoteNew],
        );
        final api = _FakeUpgradeApiClient({
          canonicalServerKey(upgradedHttpsUrl)!: server,
        })..failFetchOnAttempt = 3;
        final vm = AppViewModel(
          repository: DuwuRepository(storage: storage, apiClient: api),
        );
        await vm.loadLocalState();

        const httpsCfg = ServerConfig(
          baseUrl: upgradedHttpsUrl,
          apiToken: httpsToken,
        );
        final plan = await vm.prepareServerBind(httpsCfg);
        final result = await vm.commitServerBind(
          plan,
          confirmSameServerHttpsUpgrade: true,
        );

        expect(result.followUpSyncSucceeded, isTrue);
        expect(vm.lastSyncError, isNull);
        expect(vm.serverConfig.baseUrl, upgradedHttpsUrl);
        expect(storage.persistedConfig.baseUrl, upgradedHttpsUrl);
        expect(server.fetchCount, 2);
        expect(
          storage.lastCommittedBindingSnapshot!.items.map((e) => e.id).toSet(),
          {'it_hist', 'it_remote_new'},
        );
        expect(vm.allItems.map((e) => e.id).toSet(), {
          'it_hist',
          'it_remote_new',
        });
      },
    );

    test(
      'rejects stale plan if local state mutates between prepare and commit',
      () async {
        final hist = _item('it_hist', 'Coffee Mill');
        final storage = _UpgradeTestStorage(
          initialConfig: const ServerConfig(
            baseUrl: legacyHttpUrl,
            apiToken: legacyToken,
          ),
          initialSnapshot: DuwuSnapshot(
            items: [hist],
            wishes: [_wish('w_1', 'Kettle')],
            archivedWishes: const [],
            savedAmount: 0,
            resistedCount: 0,
          ),
        );
        final server = _FakeRemoteServer(validToken: httpsToken, items: [hist]);
        final api = _FakeUpgradeApiClient({
          canonicalServerKey(upgradedHttpsUrl)!: server,
        });
        final repo = DuwuRepository(storage: storage, apiClient: api);
        await repo.init();

        final plan = await repo.prepareServerBind(
          const ServerConfig(baseUrl: upgradedHttpsUrl, apiToken: httpsToken),
        );
        await repo.upsertItem(_item('it_late', 'Late Offline Edit'));

        await expectLater(
          repo.commitServerBind(plan, confirmSameServerHttpsUpgrade: true),
          throwsA(
            isA<DuwuSyncException>().having(
              (e) => e.code,
              'code',
              ServerBindErrorCode.stalePlan,
            ),
          ),
        );
        expect(repo.serverConfig.baseUrl, legacyHttpUrl);
        expect(server.callLog, ['fetchSnapshot']);
      },
    );
  });

  group('SettingsPage same-server HTTPS upgrade interaction', () {
    testWidgets(
      'requires re-entering token, shows mandatory confirmation dialog with details, preserves state on cancel, and upgrades on confirm',
      (tester) async {
        final photo = createTempImage('ui_canon.png');
        final receipt = createTempImage('ui_receipt.png');
        final hist = _item('it_coffee', 'Coffee Mill');
        final offline = _item(
          'it_canon',
          'Canon R6',
          imageUrl: 'file:${photo.path}',
          receiptUrls: ['file:${receipt.path}'],
        );

        final storage = _UpgradeTestStorage(
          initialConfig: const ServerConfig(
            baseUrl: legacyHttpUrl,
            apiToken: legacyToken,
          ),
          initialSnapshot: DuwuSnapshot(
            items: [hist, offline],
            wishes: const [],
            archivedWishes: const [],
            savedAmount: 0,
            resistedCount: 0,
          ),
          initialPendingOps: [
            PendingSyncOp(
              id: 'op_ui_1',
              type: 'upsertItem',
              payload: offline.toJson(),
              createdAtMs: 500,
            ),
          ],
        );
        final server = _FakeRemoteServer(validToken: httpsToken, items: [hist]);
        final api = _FakeUpgradeApiClient({
          canonicalServerKey(upgradedHttpsUrl)!: server,
        });
        final vm = AppViewModel(
          repository: DuwuRepository(storage: storage, apiClient: api),
        );
        await vm.loadLocalState();

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(extensions: const [DuwuColors.light]),
            home: SettingsPage(vm: vm),
          ),
        );
        await tester.pumpAndSettle();

        final urlField = find.byType(TextField).at(0);
        final tokenField = find.byType(TextField).at(1);
        final saveButton = find.text('保存并同步');

        // Changing http:// to https:// clears old token so credentials must be re-entered.
        await tester.enterText(urlField, upgradedHttpsUrl);
        await tester.pump();
        expect(tester.widget<TextField>(tokenField).controller!.text, isEmpty);

        // Attempting to save without re-entering token is blocked before network.
        await tester.tap(saveButton);
        await tester.pump();
        expect(find.text('请同时填写服务器地址与 API Token'), findsOneWidget);
        expect(server.callLog, isEmpty);

        // Re-enter token and tap save -> mandatory HTTPS upgrade confirmation dialog opens.
        await tester.enterText(tokenField, httpsToken);
        await tester.pump();
        await tester.tap(saveButton);
        await tester.pumpAndSettle();

        expect(find.text('确认升级为 HTTPS 连接？'), findsOneWidget);
        expect(find.textContaining('原地址：$legacyHttpUrl'), findsOneWidget);
        expect(find.textContaining('新地址：$upgradedHttpsUrl'), findsOneWidget);
        expect(find.textContaining('本机待同步变更：1 条'), findsOneWidget);
        expect(find.textContaining('待上传的照片和凭证：2 张'), findsOneWidget);
        expect(find.textContaining('同一数据目录'), findsOneWidget);
        expect(find.textContaining('同步风险提示'), findsOneWidget);
        expect(server.callLog, ['fetchSnapshot']);
        expect(server.uploadedPaths, isEmpty);

        // Cancel must not migrate or mutate anything.
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(vm.serverConfig.baseUrl, legacyHttpUrl);
        expect(vm.pendingSyncCount, 1);
        expect(server.uploadedPaths, isEmpty);
        expect(find.textContaining('已取消 HTTPS 升级'), findsOneWidget);

        // Confirm upgrades to HTTPS and completes sync.
        await tester.tap(saveButton);
        await tester.pumpAndSettle();
        expect(find.text('确认升级为 HTTPS 连接？'), findsOneWidget);

        await tester.tap(find.text('确认同一服务器并升级'));
        await tester.pump();
        // Real file checks (one per attachment) complete outside fake time.
        // Pump between checks so the next continuation can start.
        for (
          var i = 0;
          i < 50 &&
              (vm.syncing ||
                  vm.serverConfig.baseUrl != upgradedHttpsUrl ||
                  vm.pendingSyncCount > 0);
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();

        expect(vm.serverConfig.baseUrl, upgradedHttpsUrl);
        expect(vm.serverConfig.apiToken, httpsToken);
        expect(vm.pendingSyncCount, 0);
        expect(vm.unuploadedLocalMediaCount, 0);
        expect(server.uploadedPaths, hasLength(2));
        expect(server.items.keys.toSet(), {'it_coffee', 'it_canon'});
        expect(find.textContaining('已升级至 HTTPS 并完成同步'), findsOneWidget);
      },
    );

    testWidgets(
      'surfaces retryable sync failure without false success when post-upgrade pull fails after queue drains',
      (tester) async {
        final hist = _item('it_coffee', 'Coffee Mill');
        final pending = _item('it_pending', 'Offline Kettle');
        final remoteWeb = _item('it_remote_web', 'Web Added Lamp');
        final storage = _UpgradeTestStorage(
          initialConfig: const ServerConfig(
            baseUrl: legacyHttpUrl,
            apiToken: legacyToken,
          ),
          initialSnapshot: DuwuSnapshot(
            items: [hist, pending],
            wishes: const [],
            archivedWishes: const [],
            savedAmount: 0,
            resistedCount: 0,
          ),
          initialPendingOps: [
            PendingSyncOp(
              id: 'op_pull_fail',
              type: 'upsertItem',
              payload: pending.toJson(),
              createdAtMs: 600,
            ),
          ],
        );
        final server = _FakeRemoteServer(
          validToken: httpsToken,
          items: [hist, remoteWeb],
        );
        // 1st fetch: prepare, 2nd fetch: pre-commit recheck, 3rd fetch: follow-up pull fails.
        final api = _FakeUpgradeApiClient({
          canonicalServerKey(upgradedHttpsUrl)!: server,
        })..failFetchOnAttempt = 3;
        final vm = AppViewModel(
          repository: DuwuRepository(storage: storage, apiClient: api),
        );
        await vm.loadLocalState();

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(extensions: const [DuwuColors.light]),
            home: SettingsPage(vm: vm),
          ),
        );
        await tester.pumpAndSettle();

        final urlField = find.byType(TextField).at(0);
        final tokenField = find.byType(TextField).at(1);
        await tester.enterText(urlField, upgradedHttpsUrl);
        await tester.pump();
        await tester.enterText(tokenField, httpsToken);
        await tester.pump();
        await tester.tap(find.text('保存并同步'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('确认同一服务器并升级'));
        await tester.pumpAndSettle();

        expect(vm.serverConfig.baseUrl, upgradedHttpsUrl);
        expect(storage.persistedConfig.baseUrl, upgradedHttpsUrl);
        expect(ProductPhotoStage.activeApiToken, httpsToken);
        expect(vm.pendingSyncCount, 0);
        expect(vm.lastSyncError, isNotNull);
        expect(vm.lastSyncError, isNot(contains('Server error')));
        expect(vm.lastSyncError, isNot(contains('绑定失败')));
        expect(
          tester.widget<TextField>(urlField).controller!.text,
          upgradedHttpsUrl,
        );

        final statusFinder = find.text('已升级至 HTTPS，但本次同步未完成，请稍后重试同步');
        expect(statusFinder, findsOneWidget);
        expect(
          tester.widget<Text>(statusFinder).style?.color,
          DuwuColors.light.crimson,
        );
        expect(find.textContaining('完成同步'), findsNothing);

        // Retry pulls remoteWeb and clears the failure state.
        expect(await vm.syncNow(), isTrue);
        expect(vm.lastSyncError, isNull);
        expect(vm.allItems.map((e) => e.id).toSet(), {
          'it_coffee',
          'it_pending',
          'it_remote_web',
        });
      },
    );
  });
}
