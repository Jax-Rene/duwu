import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:duwu_app/data/repositories/duwu_repository.dart';
import 'package:duwu_app/data/services/api_client.dart';
import 'package:duwu_app/data/services/local_storage.dart';
import 'package:duwu_app/data/services/media_integrity.dart';
import 'package:duwu_app/domain/models/item.dart';
import 'package:duwu_app/domain/models/wish.dart';
import 'package:duwu_app/ui/core/widgets.dart';
import 'package:duwu_app/ui/features/app_view_model.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class InMemoryLocalStorage extends LocalStorageService {
  InMemoryLocalStorage({
    DuwuSnapshot? initialSnapshot,
    ServerConfig? initialConfig,
    List<PendingSyncOp>? initialPendingOps,
    String? initialServerConfigError,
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
       _pendingOps = List<PendingSyncOp>.from(initialPendingOps ?? const []),
       _serverConfigError = initialServerConfigError;

  DuwuSnapshot _snapshot;
  ServerConfig _config;
  List<PendingSyncOp> _pendingOps;
  final String? _serverConfigError;
  int saveSnapshotCount = 0;
  String _themeMode = 'system';
  List<String> _customCategories = [];
  ReminderSettings _reminderSettings = const ReminderSettings();
  WidgetPreferences _widgetPreferences = const WidgetPreferences();

  @override
  String? get lastServerConfigError => _serverConfigError;

  DuwuSnapshot get persistedSnapshot => _snapshot;
  ServerConfig get persistedConfig => _config;
  List<PendingSyncOp> get persistedPendingOps => List.unmodifiable(_pendingOps);

  @override
  Future<DuwuSnapshot> loadSnapshot() async => _snapshot;

  @override
  Future<void> saveSnapshot(DuwuSnapshot snapshot) async {
    saveSnapshotCount++;
    _snapshot = snapshot;
  }

  @override
  Future<void> saveLocalData(
    DuwuSnapshot snapshot,
    List<PendingSyncOp> ops,
  ) async {
    saveSnapshotCount++;
    _snapshot = snapshot;
    _pendingOps = List<PendingSyncOp>.from(ops);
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
  Future<void> saveServerBinding(
    ServerConfig config,
    DuwuSnapshot snapshot,
    List<PendingSyncOp> operations,
  ) async {
    await saveServerConfig(config);
    await saveSnapshot(snapshot);
    await savePendingOps(operations);
  }

  @override
  Future<void> saveServerConfig(ServerConfig config) async {
    _config = config;
  }

  @override
  Future<String> loadThemeMode() async => _themeMode;

  @override
  Future<void> saveThemeMode(String mode) async {
    _themeMode = mode;
  }
}

class FakeServerState {
  FakeServerState({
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
  final List<String> uploadedPaths = [];
  final List<String> callLog = [];
  final List<String> tokensSeen = [];
  int fetchCount = 0;
  int importCount = 0;
  bool lastInsertOnly = false;
  DuwuSnapshot? lastImportPayload;

  DuwuSnapshot toSnapshot() {
    final waiting = wishes.values
        .where((w) => w.status == WishStatus.waiting)
        .toList();
    final archived = wishes.values
        .where((w) => w.status != WishStatus.waiting)
        .toList();
    final abandoned = archived.where((w) => w.status == WishStatus.abandoned);
    final savedAmount = abandoned.fold<double>(0.0, (s, w) => s + w.price);
    return DuwuSnapshot(
      items: items.values.toList(),
      wishes: waiting,
      archivedWishes: archived,
      savedAmount: savedAmount,
      resistedCount: abandoned.length,
    );
  }
}

/// Deterministic fake API client faithfully mirroring Go+SQLite server rules:
/// - Bearer auth per server origin
/// - `importSnapshot` upserts payload rows by ID without deleting omitted rows
/// - Optional failure / Completer gates for non-flaky concurrency & error tests
class FakeDuwuApiClient extends ApiClient {
  FakeDuwuApiClient(this.servers);

  final Map<String, FakeServerState> servers;
  bool failAllNetwork = false;
  bool failUploads = false;
  bool failImport = false;
  int? failUploadOnAttempt;
  int _uploadAttempts = 0;
  int? failUpsertOnAttempt;
  int _upsertAttempts = 0;
  int? failUpdateWishStatusCode;

  Completer<void>? upsertStarted;
  Completer<void>? allowUpsert;
  Completer<void>? fetchStartedGate;
  Completer<void>? releaseFetchGate;
  Completer<void>? importStartedGate;
  Completer<void>? releaseImportGate;
  Completer<void>? upsertStartedGate;
  Completer<void>? releaseUpsertGate;

  FakeServerState _auth(ServerConfig cfg, String opName) {
    requireValidServerConfig(cfg);
    final key = canonicalServerKey(cfg.baseUrl);
    final server = servers[key];
    if (server == null) {
      throw const SocketException('Unknown fake server');
    }
    server.tokensSeen.add(cfg.apiToken.trim());
    server.callLog.add(opName);
    if (failAllNetwork) {
      throw const SocketException('Simulated offline network');
    }
    if (cfg.apiToken.trim() != server.validToken) {
      throw const ApiHttpException(401, 'Server error 401');
    }
    return server;
  }

  @override
  Future<DuwuSnapshot> fetchSnapshot(ServerConfig cfg) async {
    final server = _auth(cfg, 'fetchSnapshot');
    server.fetchCount++;
    if (fetchStartedGate != null && !fetchStartedGate!.isCompleted) {
      fetchStartedGate!.complete();
    }
    if (releaseFetchGate != null) {
      final gate = releaseFetchGate!;
      await gate.future;
    }
    return server.toSnapshot();
  }

  @override
  Future<DuwuSnapshot> importSnapshot(
    ServerConfig cfg,
    DuwuSnapshot snap, {
    bool insertOnly = false,
  }) async {
    final server = _auth(cfg, 'importSnapshot');
    server.importCount++;
    server.lastInsertOnly = insertOnly;
    server.lastImportPayload = snap;
    if (importStartedGate != null && !importStartedGate!.isCompleted) {
      importStartedGate!.complete();
    }
    if (releaseImportGate != null) {
      final gate = releaseImportGate!;
      await gate.future;
    }
    if (failImport) {
      throw const ApiHttpException(500, 'Server error 500');
    }
    // Server semantics: upsert payload by ID; NEVER delete rows not present.
    for (final it in snap.items) {
      server.items[it.id] = it;
    }
    for (final w in snap.wishes) {
      server.wishes[w.id] = w;
    }
    for (final w in snap.archivedWishes) {
      server.wishes[w.id] = w;
    }
    return server.toSnapshot();
  }

  @override
  Future<String> uploadImage(ServerConfig cfg, File file) async {
    final server = _auth(cfg, 'uploadImage:${file.path}');
    _uploadAttempts++;
    if (failUploads ||
        (failUploadOnAttempt != null &&
            _uploadAttempts == failUploadOnAttempt)) {
      throw const ApiHttpException(502, 'Server error 502');
    }
    server.uploadedPaths.add(file.path);
    return '/uploads/${server.uploadedPaths.length}_${file.uri.pathSegments.last}';
  }

  @override
  Future<AssetItem> upsertItem(ServerConfig cfg, AssetItem item) async {
    final server = _auth(cfg, 'upsertItem:${item.id}:${item.name}');
    _upsertAttempts++;
    if (_upsertAttempts == 1 && allowUpsert != null) {
      upsertStarted!.complete();
      await allowUpsert!.future;
    }
    if (upsertStartedGate != null && !upsertStartedGate!.isCompleted) {
      upsertStartedGate!.complete();
    }
    if (releaseUpsertGate != null) {
      final gate = releaseUpsertGate!;
      await gate.future;
    }
    if (failUpsertOnAttempt != null && _upsertAttempts == failUpsertOnAttempt) {
      throw const ApiHttpException(500, 'Server error 500');
    }
    server.items[item.id] = item;
    return item;
  }

  @override
  Future<AssetItem> addExtra(
    ServerConfig cfg,
    String itemId,
    ItemExtra extra,
  ) async {
    final server = _auth(cfg, 'addExtra:$itemId:${extra.id}');
    final existing = server.items[itemId];
    if (existing == null) {
      throw const ApiHttpException(404, 'Server error 404');
    }
    final updated = existing.copyWith(extras: [...existing.extras, extra]);
    server.items[itemId] = updated;
    return updated;
  }

  @override
  Future<AssetItem> retireItem(
    ServerConfig cfg,
    String itemId, {
    required double recovered,
    required String reason,
    required String retiredDate,
  }) async {
    final server = _auth(cfg, 'retireItem:$itemId');
    final existing = server.items[itemId];
    if (existing == null) {
      throw const ApiHttpException(404, 'Server error 404');
    }
    final updated = existing.copyWith(
      status: ItemStatus.retired,
      recovered: recovered,
      retiredReason: reason,
      retiredDate: retiredDate,
    );
    server.items[itemId] = updated;
    return updated;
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
  Future<void> updateWishStatus(
    ServerConfig cfg,
    String wishId,
    WishStatus status,
  ) async {
    final server = _auth(cfg, 'updateWishStatus:$wishId:${status.value}');
    if (failUpdateWishStatusCode != null) {
      throw ApiHttpException(
        failUpdateWishStatusCode!,
        'Server error $failUpdateWishStatusCode',
      );
    }
    final existing = server.wishes[wishId];
    if (existing == null) {
      throw const ApiHttpException(404, 'Server error 404');
    }
    server.wishes[wishId] = existing.copyWith(status: status);
  }

  @override
  Future<void> deleteWish(ServerConfig cfg, String wishId) async {
    final server = _auth(cfg, 'deleteWish:$wishId');
    server.wishes.remove(wishId);
  }
}

AssetItem _item(
  String id,
  String name, {
  double price = 1000,
  String imageUrl = '',
  List<String> receiptUrls = const [],
  List<ItemExtra> extras = const [],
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
    extras: extras,
  );
}

ItemExtra _extra(
  String id,
  String itemId, {
  String name = '配件',
  double amount = 100,
  String date = '2026-01-15',
}) {
  return ItemExtra(
    id: id,
    itemId: itemId,
    name: name,
    amount: amount,
    date: date,
  );
}

WishItem _wish(
  String id,
  String name, {
  double price = 500,
  WishStatus status = WishStatus.waiting,
  String imageUrl = '',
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
    imageUrl: imageUrl,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const serverAUrl = 'https://server-a.example.com';
  const serverBUrl = 'https://server-b.example.com';
  const tokenA = 'token-alpha-secret';
  const tokenB = 'token-beta-secret';

  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('duwu_sync_test_');
    ProductPhotoStage.activeApiToken = '';
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  File createTempImage(String name) {
    final f = File('${tempDir.path}/$name');
    f.writeAsBytesSync([0x89, 0x50, 0x4e, 0x47, 1, 2, 3]);
    return f;
  }

  test(
    'a server write between preview and confirmation cannot be silently overwritten',
    () async {
      const cfg = ServerConfig(baseUrl: serverAUrl, apiToken: tokenA);
      final storage = InMemoryLocalStorage();
      final server = FakeServerState(validToken: tokenA);
      final api = FakeDuwuApiClient({canonicalServerKey(serverAUrl)!: server});
      final repo = DuwuRepository(storage: storage, apiClient: api);
      await repo.init();
      await repo.upsertItem(_item('it_1', 'Phone'));
      final plan = await repo.prepareServerBind(cfg);
      server.items['it_1'] = _item('it_1', 'Web');
      await expectLater(
        repo.commitServerBind(plan),
        throwsA(isA<DuwuSyncException>()),
      );
      expect(server.importCount, 0);
      expect(server.items['it_1']!.name, 'Web');
      expect(repo.snapshot.items.single.name, 'Phone');
      expect(repo.serverConfig.isConfigured, isFalse);
    },
  );

  test(
    'online edits are durable before sending and cannot overtake each other',
    () async {
      const cfg = ServerConfig(baseUrl: serverAUrl, apiToken: tokenA);
      final storage = InMemoryLocalStorage(initialConfig: cfg);
      final server = FakeServerState(validToken: tokenA);
      final api = FakeDuwuApiClient({canonicalServerKey(serverAUrl)!: server})
        ..upsertStarted = Completer<void>()
        ..allowUpsert = Completer<void>();
      final repo = DuwuRepository(storage: storage, apiClient: api);
      await repo.init();
      final first = repo.upsertItem(_item('it_1', 'First'));
      await api.upsertStarted!.future.timeout(const Duration(seconds: 2));
      expect(storage.persistedPendingOps, hasLength(1));
      await repo.upsertItem(_item('it_1', 'Latest'));
      expect(server.items, isEmpty);
      expect(storage.persistedPendingOps, hasLength(2));
      api.allowUpsert!.complete();
      await first;
      expect(storage.persistedPendingOps, isEmpty);
      expect(repo.snapshot.items.single.name, 'Latest');
      expect(server.items['it_1']!.name, 'Latest');
    },
  );
  group('Initial bind merge (Pixel 7 offline Canon + server Coffee Mill)', () {
    test(
      'verifies first with zero remote writes, then merges local real data & photos while preserving server records and skipping seeds',
      () async {
        final canonPhoto = createTempImage('canon.png');
        final canonReceipt = createTempImage('canon_receipt.png');

        final storage = InMemoryLocalStorage(
          initialSnapshot: DuwuSnapshot(
            items: [
              _item('seed_demo', 'Demo Seed'),
              _item(
                'it_canon',
                'Canon',
                price: 8999,
                imageUrl: 'file:${canonPhoto.path}',
                receiptUrls: ['file:${canonReceipt.path}'],
              ),
            ],
            wishes: [
              _wish('seed_wish', 'Seed Wish'),
              _wish('w_local', 'Lens 35mm', price: 2200),
            ],
            archivedWishes: [
              _wish(
                'w_archived_local',
                'Impulse Watch',
                price: 1500,
                status: WishStatus.abandoned,
              ),
            ],
            savedAmount: 1500,
            resistedCount: 1,
          ),
        );

        final serverA = FakeServerState(
          validToken: tokenA,
          items: [_item('it_coffee', 'Coffee Mill', price: 1200)],
          wishes: [_wish('w_server', 'Pour-over Kettle', price: 400)],
        );
        final api = FakeDuwuApiClient({
          canonicalServerKey(serverAUrl)!: serverA,
        });
        final repo = DuwuRepository(storage: storage, apiClient: api);
        final vm = AppViewModel(repository: repo);
        await vm.init();

        const cfgA = ServerConfig(baseUrl: serverAUrl, apiToken: tokenA);

        // Phase 1: verify only — no remote writes, no credentials saved yet.
        final plan = await vm.prepareServerBind(cfgA);
        expect(plan.mode, ServerBindMode.initialMerge);
        expect(plan.needsUserConfirmation, isTrue);
        expect(plan.hasConflicts, isFalse);
        expect(plan.localItemsToUpload.map((e) => e.id), ['it_canon']);
        expect(plan.localWishesToUpload.map((e) => e.id), ['w_local']);
        expect(plan.localArchivedWishesToUpload.map((e) => e.id), [
          'w_archived_local',
        ]);
        expect(plan.localMediaToUploadCount, 2);
        expect(serverA.uploadImageCallsCount, 0);
        expect(serverA.importCount, 0);
        expect(vm.serverConfig.isConfigured, isFalse);
        expect(storage.persistedConfig.isConfigured, isFalse);
        expect(ProductPhotoStage.activeApiToken, isEmpty);

        // Phase 2: user confirms intended combination.
        await vm.commitServerBind(plan);

        expect(vm.serverConfig.isConfigured, isTrue);
        expect(storage.persistedConfig.baseUrl, serverAUrl);
        expect(ProductPhotoStage.activeApiToken, tokenA);
        expect(serverA.importCount, 1);
        expect(serverA.lastInsertOnly, isTrue);
        expect(serverA.uploadedPaths.length, 2);

        // Verify payload sent to importSnapshot contained ONLY local real additions (no seeds, no Coffee Mill).
        final payload = serverA.lastImportPayload!;
        expect(payload.items.map((e) => e.id), ['it_canon']);
        expect(payload.wishes.map((e) => e.id), ['w_local']);
        expect(payload.archivedWishes.map((e) => e.id), ['w_archived_local']);
        expect(payload.items.first.imageUrl, startsWith('/uploads/'));
        expect(payload.items.first.receiptUrls.first, startsWith('/uploads/'));

        // Both server and local preserve Coffee Mill AND Canon (plus wishes & archived, no seeds).
        expect(serverA.items.keys.toSet(), {'it_coffee', 'it_canon'});
        expect(vm.allItems.map((e) => e.id).toSet(), {'it_coffee', 'it_canon'});
        expect(vm.wishes.map((e) => e.id).toSet(), {'w_server', 'w_local'});
        expect(vm.archivedWishes.map((e) => e.id).toSet(), {
          'w_archived_local',
        });
        expect(vm.savedAmount, 1500);
        expect(vm.resistedCount, 1);
      },
    );

    test(
      'deduplicates identical IDs and safely aborts when same ID has differing server data',
      () async {
        final identicalItem = _item('it_same', 'Tripod', price: 600);
        final localConflict = _item('it_dup', 'Canon Local', price: 8000);
        final remoteConflict = _item('it_dup', 'Canon Server', price: 9000);

        final storage = InMemoryLocalStorage(
          initialSnapshot: DuwuSnapshot(
            items: [identicalItem, localConflict, _item('it_new', 'Strap')],
            wishes: const [],
            archivedWishes: const [],
            savedAmount: 0,
            resistedCount: 0,
          ),
        );
        final serverA = FakeServerState(
          validToken: tokenA,
          items: [identicalItem, remoteConflict],
        );
        final api = FakeDuwuApiClient({
          canonicalServerKey(serverAUrl)!: serverA,
        });
        final repo = DuwuRepository(storage: storage, apiClient: api);
        final vm = AppViewModel(repository: repo);
        await vm.init();

        const cfgA = ServerConfig(baseUrl: serverAUrl, apiToken: tokenA);
        final plan = await vm.prepareServerBind(cfgA);
        expect(plan.hasConflicts, isTrue);
        expect(plan.identicalLocalCount, 1);
        expect(plan.conflicts.length, 1);
        expect(plan.conflicts.first.id, 'it_dup');

        await expectLater(
          vm.commitServerBind(plan),
          throwsA(
            isA<DuwuSyncException>().having(
              (e) => e.code,
              'code',
              ServerBindErrorCode.conflict,
            ),
          ),
        );

        // Zero remote writes; local config remains unbound; server & local untouched.
        expect(serverA.importCount, 0);
        expect(serverA.items['it_dup']!.name, 'Canon Server');
        expect(vm.serverConfig.isConfigured, isFalse);
        expect(vm.allItems.map((e) => e.id).toSet(), {
          'it_same',
          'it_dup',
          'it_new',
        });
      },
    );

    test(
      'retains local snapshot and config on auth, upload, or import failure without false success',
      () async {
        final photo = createTempImage('canon_fail.png');
        final storage = InMemoryLocalStorage(
          initialSnapshot: DuwuSnapshot(
            items: [_item('it_canon', 'Canon', imageUrl: 'file:${photo.path}')],
            wishes: const [],
            archivedWishes: const [],
            savedAmount: 0,
            resistedCount: 0,
          ),
        );
        final serverA = FakeServerState(
          validToken: tokenA,
          items: [_item('it_coffee', 'Coffee Mill')],
        );
        final api = FakeDuwuApiClient({
          canonicalServerKey(serverAUrl)!: serverA,
        });
        final repo = DuwuRepository(storage: storage, apiClient: api);
        final vm = AppViewModel(repository: repo);
        await vm.init();

        // 1. Auth failure (401)
        await expectLater(
          vm.prepareServerBind(
            const ServerConfig(baseUrl: serverAUrl, apiToken: 'wrong-token'),
          ),
          throwsA(isA<ApiHttpException>()),
        );
        expect(vm.serverConfig.isConfigured, isFalse);
        expect(vm.allItems.map((e) => e.id), ['it_canon']);

        // 2. Upload failure mid-commit retains original file: URI and skips importSnapshot
        final plan1 = await vm.prepareServerBind(
          const ServerConfig(baseUrl: serverAUrl, apiToken: tokenA),
        );
        api.failUploads = true;
        await expectLater(
          vm.commitServerBind(plan1),
          throwsA(isA<ApiHttpException>()),
        );
        expect(serverA.importCount, 0);
        expect(vm.serverConfig.isConfigured, isFalse);
        expect(storage.persistedConfig.isConfigured, isFalse);
        expect(vm.allItems.single.imageUrl, 'file:${photo.path}');
        expect(vm.lastSyncError, isNotNull);
        expect(vm.lastSyncError, isNot(contains('HttpException')));

        // 3. importSnapshot failure retains unbound state and local Canon
        api.failUploads = false;
        api.failImport = true;
        final plan2 = await vm.prepareServerBind(
          const ServerConfig(baseUrl: serverAUrl, apiToken: tokenA),
        );
        await expectLater(
          vm.commitServerBind(plan2),
          throwsA(isA<ApiHttpException>()),
        );
        expect(vm.serverConfig.isConfigured, isFalse);
        expect(storage.persistedConfig.isConfigured, isFalse);
        expect(ProductPhotoStage.activeApiToken, isEmpty);
        expect(vm.allItems.map((e) => e.id), ['it_canon']);
        expect(vm.allItems.single.imageUrl, 'file:${photo.path}');

        // 4. Direct verifyAndBindServer refuses unconfirmed initial merge
        api.failImport = false;
        await expectLater(
          vm.verifyAndBindServer(
            const ServerConfig(baseUrl: serverAUrl, apiToken: tokenA),
          ),
          throwsA(
            isA<DuwuSyncException>().having(
              (e) => e.code,
              'code',
              ServerBindErrorCode.confirmationRequired,
            ),
          ),
        );
        expect(vm.serverConfig.isConfigured, isFalse);
      },
    );

    test(
      'triggers initialMerge when only local archived wishes exist',
      () async {
        final storage = InMemoryLocalStorage(
          initialSnapshot: DuwuSnapshot(
            items: const [],
            wishes: const [],
            archivedWishes: [
              _wish(
                'w_arch_only',
                'Resisted Headphone',
                price: 1800,
                status: WishStatus.abandoned,
              ),
            ],
            savedAmount: 1800,
            resistedCount: 1,
          ),
        );
        final serverA = FakeServerState(
          validToken: tokenA,
          items: [_item('it_coffee', 'Coffee Mill')],
        );
        final api = FakeDuwuApiClient({
          canonicalServerKey(serverAUrl)!: serverA,
        });
        final repo = DuwuRepository(storage: storage, apiClient: api);
        final vm = AppViewModel(repository: repo);
        await vm.init();

        final plan = await vm.prepareServerBind(
          const ServerConfig(baseUrl: serverAUrl, apiToken: tokenA),
        );
        expect(plan.mode, ServerBindMode.initialMerge);
        expect(plan.needsUserConfirmation, isTrue);
        expect(plan.localArchivedWishesToUpload.map((w) => w.id), [
          'w_arch_only',
        ]);

        await vm.commitServerBind(plan);
        expect(vm.allItems.map((i) => i.id), ['it_coffee']);
        expect(vm.archivedWishes.map((w) => w.id), ['w_arch_only']);
        expect(vm.savedAmount, 1800);
        expect(vm.resistedCount, 1);
      },
    );
  });

  group('Normal authoritative sync & pending queue concurrency', () {
    test(
      'normal empty remote honors remote deletions instead of auto-resurrecting local cache',
      () async {
        const cfgA = ServerConfig(baseUrl: serverAUrl, apiToken: tokenA);
        final storage = InMemoryLocalStorage(
          initialConfig: cfgA,
          initialSnapshot: DuwuSnapshot(
            items: [_item('it_coffee', 'Coffee Mill')],
            wishes: [_wish('w_1', 'Kettle')],
            archivedWishes: const [],
            savedAmount: 0,
            resistedCount: 0,
          ),
        );
        // Server is completely empty (items/wishes deleted on another device/web).
        final serverA = FakeServerState(validToken: tokenA);
        final api = FakeDuwuApiClient({
          canonicalServerKey(serverAUrl)!: serverA,
        });
        final repo = DuwuRepository(storage: storage, apiClient: api);
        final vm = AppViewModel(repository: repo);
        await vm.init();

        expect(serverA.importCount, 0);
        expect(serverA.items, isEmpty);
        expect(serverA.wishes, isEmpty);
        expect(vm.allItems, isEmpty);
        expect(vm.wishes, isEmpty);
        expect(storage.persistedSnapshot.items, isEmpty);
      },
    );

    test(
      'coalesces overlapping syncNow calls without redundant starts and preserves FIFO pending op order',
      () async {
        const cfgA = ServerConfig(baseUrl: serverAUrl, apiToken: tokenA);
        final storage = InMemoryLocalStorage(initialConfig: cfgA);
        final serverA = FakeServerState(validToken: tokenA);
        final api = FakeDuwuApiClient({
          canonicalServerKey(serverAUrl)!: serverA,
        });
        final repo = DuwuRepository(storage: storage, apiClient: api);
        final vm = AppViewModel(repository: repo);
        await vm.init();
        serverA.fetchCount = 0;

        // Go offline and make two ordered updates to the same item.
        api.failAllNetwork = true;
        await vm.saveItem(_item('it_1', 'Canon v1', price: 5000));
        expect(vm.pendingSyncCount, 1);

        // Even if network recovers before sync, subsequent writes MUST queue behind
        // pending ops so v1 cannot later overwrite v2.
        api.failAllNetwork = false;
        await vm.saveItem(_item('it_1', 'Canon v2', price: 5500));
        expect(vm.pendingSyncCount, 2);

        // Pause fetchSnapshot to prove two concurrent syncNow calls coalesce.
        api.fetchStartedGate = Completer<void>();
        api.releaseFetchGate = Completer<void>();

        final f1 = vm.syncNow();
        await api.fetchStartedGate!.future;
        final f2 = vm.syncNow();
        expect(vm.syncing, isTrue);

        api.releaseFetchGate!.complete();
        final results = await Future.wait([f1, f2]);
        expect(results, [true, true]);
        expect(vm.pendingSyncCount, 0);
        expect(serverA.fetchCount, 1);
        expect(serverA.items['it_1']!.name, 'Canon v2');
        expect(vm.allItems.single.name, 'Canon v2');
      },
    );

    test(
      'does not drop a concurrent local write arriving while fetchSnapshot is in flight',
      () async {
        const cfgA = ServerConfig(baseUrl: serverAUrl, apiToken: tokenA);
        final storage = InMemoryLocalStorage(initialConfig: cfgA);
        final serverA = FakeServerState(
          validToken: tokenA,
          items: [_item('it_coffee', 'Coffee Mill')],
        );
        final api = FakeDuwuApiClient({
          canonicalServerKey(serverAUrl)!: serverA,
        });
        final repo = DuwuRepository(storage: storage, apiClient: api);
        final vm = AppViewModel(repository: repo);
        await vm.init();

        api.fetchStartedGate = Completer<void>();
        api.releaseFetchGate = Completer<void>();

        final syncFuture = vm.syncNow();
        await api.fetchStartedGate!.future;

        // Concurrent write while fetchSnapshot is in flight.
        await vm.saveItem(_item('it_leica', 'Leica Q3', price: 42000));
        expect(vm.pendingSyncCount, 1);

        // Release stale fetchSnapshot (which did NOT contain Leica Q3).
        api.releaseFetchGate!.complete();
        final ok = await syncFuture;

        expect(ok, isTrue);
        expect(vm.pendingSyncCount, 0);
        expect(serverA.items.keys.toSet(), {'it_coffee', 'it_leica'});
        expect(vm.allItems.map((e) => e.id).toSet(), {'it_coffee', 'it_leica'});
      },
    );

    test(
      'preserves concurrent local write arriving while initialMerge importSnapshot is in flight',
      () async {
        final storage = InMemoryLocalStorage(
          initialSnapshot: DuwuSnapshot(
            items: [_item('it_canon', 'Canon')],
            wishes: const [],
            archivedWishes: const [],
            savedAmount: 0,
            resistedCount: 0,
          ),
        );
        final serverA = FakeServerState(
          validToken: tokenA,
          items: [_item('it_coffee', 'Coffee Mill')],
        );
        final api = FakeDuwuApiClient({
          canonicalServerKey(serverAUrl)!: serverA,
        });
        final repo = DuwuRepository(storage: storage, apiClient: api);
        final vm = AppViewModel(repository: repo);
        await vm.init();

        final plan = await vm.prepareServerBind(
          const ServerConfig(baseUrl: serverAUrl, apiToken: tokenA),
        );
        api.importStartedGate = Completer<void>();
        api.releaseImportGate = Completer<void>();

        final commitFuture = vm.commitServerBind(plan);
        await api.importStartedGate!.future;

        // Concurrent write during importSnapshot.
        await vm.saveItem(_item('it_leica', 'Leica M11'));

        api.releaseImportGate!.complete();
        await commitFuture;

        expect(vm.pendingSyncCount, 0);
        expect(serverA.items.keys.toSet(), {
          'it_coffee',
          'it_canon',
          'it_leica',
        });
        expect(vm.allItems.map((e) => e.id).toSet(), {
          'it_coffee',
          'it_canon',
          'it_leica',
        });
      },
    );

    test(
      'syncNow returns false and surfaces clean error when offline',
      () async {
        const cfgA = ServerConfig(baseUrl: serverAUrl, apiToken: tokenA);
        final storage = InMemoryLocalStorage(
          initialConfig: cfgA,
          initialSnapshot: DuwuSnapshot(
            items: [_item('it_coffee', 'Coffee Mill')],
            wishes: const [],
            archivedWishes: const [],
            savedAmount: 0,
            resistedCount: 0,
          ),
        );
        final serverA = FakeServerState(validToken: tokenA);
        final api = FakeDuwuApiClient({
          canonicalServerKey(serverAUrl)!: serverA,
        })..failAllNetwork = true;
        final repo = DuwuRepository(storage: storage, apiClient: api);
        final vm = AppViewModel(repository: repo);
        await vm.init();

        final ok = await vm.syncNow();
        expect(ok, isFalse);
        expect(vm.lastSyncError, isNotNull);
        expect(vm.lastSyncError, isNot(contains('SocketException')));
        expect(vm.allItems.map((e) => e.id), ['it_coffee']);
      },
    );

    test(
      'non-blocking startup init exposes offline items immediately during pending fetch and updates when server completes',
      () async {
        const cfgA = ServerConfig(baseUrl: serverAUrl, apiToken: tokenA);
        final storage = InMemoryLocalStorage(
          initialConfig: cfgA,
          initialSnapshot: DuwuSnapshot(
            items: [_item('it_cached', 'Cached Camera', price: 3200)],
            wishes: const [],
            archivedWishes: const [],
            savedAmount: 0,
            resistedCount: 0,
          ),
        );
        final serverA = FakeServerState(
          validToken: tokenA,
          items: [
            _item('it_cached', 'Cached Camera', price: 3200),
            _item('it_remote', 'Server Lens', price: 4800),
          ],
        );
        final api =
            FakeDuwuApiClient({canonicalServerKey(serverAUrl)!: serverA})
              ..fetchStartedGate = Completer<void>()
              ..releaseFetchGate = Completer<void>();
        final repo = DuwuRepository(storage: storage, apiClient: api);
        final vm = AppViewModel(repository: repo);

        // Startup returns immediately after local load without awaiting the slow fetch.
        await vm
            .init(awaitServerSync: false)
            .timeout(const Duration(seconds: 2));

        expect(vm.initialized, isTrue);
        expect(vm.syncing, isTrue);
        expect(vm.allItems.map((e) => e.id), ['it_cached']);
        expect(vm.allItems.single.name, 'Cached Camera');

        await api.fetchStartedGate!.future.timeout(const Duration(seconds: 2));

        // Duplicate init / syncNow calls while startup sync is pending must coalesce.
        await vm.init(awaitServerSync: false);
        final inFlightSync = vm.syncNow();
        expect(serverA.fetchCount, 1);

        var notifyCount = 0;
        vm.addListener(() => notifyCount++);

        // Release server fetch and verify UI state updates cleanly.
        api.releaseFetchGate!.complete();
        expect(await inFlightSync, isTrue);
        expect(vm.syncing, isFalse);
        expect(vm.lastSyncError, isNull);
        expect(serverA.fetchCount, 1);
        expect(notifyCount, greaterThanOrEqualTo(1));
        expect(vm.allItems.map((e) => e.id).toSet(), {
          'it_cached',
          'it_remote',
        });
      },
    );

    test(
      'non-blocking startup init handles background failure and dispose without unhandled errors',
      () async {
        const cfgA = ServerConfig(baseUrl: serverAUrl, apiToken: tokenA);
        final cached = _item('it_cached', 'Cached Camera', price: 3200);

        // Part 1: Background fetch error preserves local items and surfaces a clean error.
        final storage1 = InMemoryLocalStorage(
          initialConfig: cfgA,
          initialSnapshot: DuwuSnapshot(
            items: [cached],
            wishes: const [],
            archivedWishes: const [],
            savedAmount: 0,
            resistedCount: 0,
          ),
        );
        final serverA = FakeServerState(validToken: tokenA);
        final api1 =
            FakeDuwuApiClient({canonicalServerKey(serverAUrl)!: serverA})
              ..fetchStartedGate = Completer<void>()
              ..releaseFetchGate = Completer<void>();
        final vm1 = AppViewModel(
          repository: DuwuRepository(storage: storage1, apiClient: api1),
        );

        await vm1.init(awaitServerSync: false);
        await api1.fetchStartedGate!.future.timeout(const Duration(seconds: 2));
        expect(vm1.allItems.map((e) => e.id), ['it_cached']);
        expect(vm1.syncing, isTrue);

        final failedSync = vm1.syncNow();
        api1.releaseFetchGate!.completeError(
          const SocketException('Simulated startup timeout'),
        );

        expect(await failedSync, isFalse);
        expect(vm1.syncing, isFalse);
        expect(vm1.lastSyncError, isNotNull);
        expect(vm1.lastSyncError, isNot(contains('SocketException')));
        expect(vm1.allItems.map((e) => e.id), ['it_cached']);

        // Part 2: Disposing ViewModel while startup sync is in flight does not throw.
        final storage2 = InMemoryLocalStorage(
          initialConfig: cfgA,
          initialSnapshot: DuwuSnapshot(
            items: [cached],
            wishes: const [],
            archivedWishes: const [],
            savedAmount: 0,
            resistedCount: 0,
          ),
        );
        final api2 =
            FakeDuwuApiClient({canonicalServerKey(serverAUrl)!: serverA})
              ..fetchStartedGate = Completer<void>()
              ..releaseFetchGate = Completer<void>();
        final vm2 = AppViewModel(
          repository: DuwuRepository(storage: storage2, apiClient: api2),
        );

        await vm2.init(awaitServerSync: false);
        await api2.fetchStartedGate!.future.timeout(const Duration(seconds: 2));
        final disposedSync = vm2.syncNow();
        vm2.dispose();
        api2.releaseFetchGate!.complete();

        expect(await disposedSync, isFalse);
      },
    );
  });

  group('Server switch isolation, same-server renewal & URL enforcement', () {
    test(
      'blocks server switch when pending ops or unuploaded local media exist without contacting new server',
      () async {
        const cfgA = ServerConfig(baseUrl: serverAUrl, apiToken: tokenA);
        final photo = createTempImage('local_only.png');

        // Case 1: pending ops exist
        final storage1 = InMemoryLocalStorage(
          initialConfig: cfgA,
          initialSnapshot: DuwuSnapshot(
            items: [_item('it_a', 'Item A')],
            wishes: const [],
            archivedWishes: const [],
            savedAmount: 0,
            resistedCount: 0,
          ),
          initialPendingOps: [
            PendingSyncOp(
              id: 'op_1',
              type: 'upsertItem',
              payload: _item('it_a', 'Item A').toJson(),
              createdAtMs: 1,
            ),
          ],
        );
        final serverA = FakeServerState(validToken: tokenA);
        final serverB = FakeServerState(validToken: tokenB);
        final api1 = FakeDuwuApiClient({
          canonicalServerKey(serverAUrl)!: serverA,
          canonicalServerKey(serverBUrl)!: serverB,
        });
        final repo1 = DuwuRepository(storage: storage1, apiClient: api1);
        await repo1.init();

        await expectLater(
          repo1.prepareServerBind(
            const ServerConfig(baseUrl: serverBUrl, apiToken: tokenB),
          ),
          throwsA(
            isA<DuwuSyncException>().having(
              (e) => e.code,
              'code',
              ServerBindErrorCode.unsyncedChangesBeforeSwitch,
            ),
          ),
        );
        expect(serverB.callLog, isEmpty);
        expect(repo1.serverConfig.baseUrl, serverAUrl);

        // Case 2: 0 pending ops, but unuploaded local file: photo exists
        final storage2 = InMemoryLocalStorage(
          initialConfig: cfgA,
          initialSnapshot: DuwuSnapshot(
            items: [_item('it_a', 'Item A', imageUrl: 'file:${photo.path}')],
            wishes: const [],
            archivedWishes: const [],
            savedAmount: 0,
            resistedCount: 0,
          ),
        );
        final repo2 = DuwuRepository(storage: storage2, apiClient: api1);
        await repo2.init();

        await expectLater(
          repo2.prepareServerBind(
            const ServerConfig(baseUrl: serverBUrl, apiToken: tokenB),
          ),
          throwsA(
            isA<DuwuSyncException>().having(
              (e) => e.code,
              'code',
              ServerBindErrorCode.unsyncedChangesBeforeSwitch,
            ),
          ),
        );
        expect(serverB.callLog, isEmpty);
        expect(serverB.uploadedPaths, isEmpty);
        expect(repo2.serverConfig.baseUrl, serverAUrl);
      },
    );

    test(
      'intentional server switch replaces local cache only, without importing/replaying to B or deleting from A',
      () async {
        const cfgA = ServerConfig(baseUrl: serverAUrl, apiToken: tokenA);
        final storage = InMemoryLocalStorage(
          initialConfig: cfgA,
          initialSnapshot: DuwuSnapshot(
            items: [_item('it_a', 'Account A Camera')],
            wishes: const [],
            archivedWishes: const [],
            savedAmount: 0,
            resistedCount: 0,
          ),
        );
        final serverA = FakeServerState(
          validToken: tokenA,
          items: [_item('it_a', 'Account A Camera')],
        );
        final serverB = FakeServerState(
          validToken: tokenB,
          items: [_item('it_b', 'Account B Coffee')],
        );
        final api = FakeDuwuApiClient({
          canonicalServerKey(serverAUrl)!: serverA,
          canonicalServerKey(serverBUrl)!: serverB,
        });
        final repo = DuwuRepository(storage: storage, apiClient: api);
        final vm = AppViewModel(repository: repo);
        await vm.init();

        const cfgB = ServerConfig(baseUrl: serverBUrl, apiToken: tokenB);
        final plan = await vm.prepareServerBind(cfgB);
        expect(plan.mode, ServerBindMode.serverSwitch);
        expect(plan.needsUserConfirmation, isTrue);
        expect(serverB.tokensSeen, [tokenB]);
        expect(serverB.tokensSeen, isNot(contains(tokenA)));

        // Unconfirmed verifyAndBindServer must refuse switch.
        await expectLater(
          vm.verifyAndBindServer(cfgB),
          throwsA(
            isA<DuwuSyncException>().having(
              (e) => e.code,
              'code',
              ServerBindErrorCode.confirmationRequired,
            ),
          ),
        );
        expect(vm.serverConfig.baseUrl, serverAUrl);

        // Confirm switch.
        await vm.commitServerBind(plan);
        expect(vm.serverConfig.baseUrl, serverBUrl);
        expect(ProductPhotoStage.activeApiToken, tokenB);
        expect(vm.allItems.map((e) => e.id), ['it_b']);

        // Neither server had destructive or cross-account writes.
        expect(serverB.importCount, 0);
        expect(serverB.items.keys.toSet(), {'it_b'});
        expect(serverA.items.keys.toSet(), {'it_a'});
      },
    );

    test(
      'failed server switch with bad token keeps old server config and cache intact',
      () async {
        const cfgA = ServerConfig(baseUrl: serverAUrl, apiToken: tokenA);
        final storage = InMemoryLocalStorage(
          initialConfig: cfgA,
          initialSnapshot: DuwuSnapshot(
            items: [_item('it_a', 'Account A Camera')],
            wishes: const [],
            archivedWishes: const [],
            savedAmount: 0,
            resistedCount: 0,
          ),
        );
        final serverA = FakeServerState(
          validToken: tokenA,
          items: [_item('it_a', 'Account A Camera')],
        );
        final serverB = FakeServerState(
          validToken: tokenB,
          items: [_item('it_b', 'Account B Coffee')],
        );
        final api = FakeDuwuApiClient({
          canonicalServerKey(serverAUrl)!: serverA,
          canonicalServerKey(serverBUrl)!: serverB,
        });
        final repo = DuwuRepository(storage: storage, apiClient: api);
        final vm = AppViewModel(repository: repo);
        await vm.init();

        await expectLater(
          vm.prepareServerBind(
            const ServerConfig(baseUrl: serverBUrl, apiToken: 'bad-token'),
          ),
          throwsA(isA<ApiHttpException>()),
        );
        expect(vm.serverConfig.baseUrl, serverAUrl);
        expect(vm.serverConfig.apiToken, tokenA);
        expect(ProductPhotoStage.activeApiToken, tokenA);
        expect(vm.allItems.map((e) => e.id), ['it_a']);
      },
    );

    test(
      'same-server renewal failure retains old config and pending ops with no false success',
      () async {
        const oldCfg = ServerConfig(
          baseUrl: serverAUrl,
          apiToken: 'expired-token',
        );
        final storage = InMemoryLocalStorage(
          initialConfig: oldCfg,
          initialSnapshot: DuwuSnapshot(
            items: [_item('it_local_edit', 'Edited Offline')],
            wishes: const [],
            archivedWishes: const [],
            savedAmount: 0,
            resistedCount: 0,
          ),
          initialPendingOps: [
            PendingSyncOp(
              id: 'op_fail_1',
              type: 'upsertItem',
              payload: _item('it_local_edit', 'Edited Offline').toJson(),
              createdAtMs: 100,
            ),
          ],
        );
        final serverA = FakeServerState(validToken: 'rotated-new-token');
        final api = FakeDuwuApiClient({
          canonicalServerKey(serverAUrl)!: serverA,
        });
        final repo = DuwuRepository(storage: storage, apiClient: api);
        final vm = AppViewModel(repository: repo);
        await vm.init();

        final plan = await vm.prepareServerBind(
          const ServerConfig(
            baseUrl: serverAUrl,
            apiToken: 'rotated-new-token',
          ),
        );
        api.failUpsertOnAttempt = 1;
        await expectLater(
          vm.commitServerBind(plan),
          throwsA(isA<ApiHttpException>()),
        );

        expect(vm.serverConfig.apiToken, 'expired-token');
        expect(storage.persistedConfig.apiToken, 'expired-token');
        expect(vm.pendingSyncCount, 1);
        expect(vm.allItems.map((e) => e.id), ['it_local_edit']);
        expect(vm.lastSyncError, isNotNull);
      },
    );

    test(
      'same-server credential renewal flushes queued offline ops with the new token',
      () async {
        const oldCfg = ServerConfig(
          baseUrl: serverAUrl,
          apiToken: 'expired-token',
        );
        final storage = InMemoryLocalStorage(
          initialConfig: oldCfg,
          initialSnapshot: DuwuSnapshot(
            items: [_item('it_local_edit', 'Edited Offline')],
            wishes: const [],
            archivedWishes: const [],
            savedAmount: 0,
            resistedCount: 0,
          ),
          initialPendingOps: [
            PendingSyncOp(
              id: 'op_pending_1',
              type: 'upsertItem',
              payload: _item('it_local_edit', 'Edited Offline').toJson(),
              createdAtMs: 100,
            ),
          ],
        );
        final serverA = FakeServerState(
          validToken: 'rotated-new-token',
          items: [_item('it_existing', 'Existing Remote')],
        );
        final api = FakeDuwuApiClient({
          canonicalServerKey(serverAUrl)!: serverA,
        });
        final repo = DuwuRepository(storage: storage, apiClient: api);
        final vm = AppViewModel(repository: repo);
        await vm.init();
        // Initial sync failed with 401; pending op must remain queued.
        expect(vm.pendingSyncCount, 1);

        const renewedCfg = ServerConfig(
          baseUrl: serverAUrl,
          apiToken: 'rotated-new-token',
        );
        final plan = await vm.prepareServerBind(renewedCfg);
        expect(plan.mode, ServerBindMode.sameServerRenewal);
        expect(plan.needsUserConfirmation, isFalse);

        await vm.commitServerBind(plan);
        expect(vm.serverConfig.apiToken, 'rotated-new-token');
        expect(ProductPhotoStage.activeApiToken, 'rotated-new-token');
        expect(vm.pendingSyncCount, 0);
        expect(serverA.items.keys.toSet(), {'it_existing', 'it_local_edit'});
        expect(vm.allItems.map((e) => e.id).toSet(), {
          'it_existing',
          'it_local_edit',
        });
      },
    );

    test(
      'sameServerRenewal drains active direct mutations after sync before committing binding',
      () async {
        const oldCfg = ServerConfig(
          baseUrl: serverAUrl,
          apiToken: 'expired-token',
        );
        const newCfg = ServerConfig(
          baseUrl: serverAUrl,
          apiToken: 'rotated-new-token',
        );
        final latePhoto = createTempImage('late_renewal.png');
        final storage = _GatedSnapshotLocalStorage(
          initialConfig: oldCfg,
          initialSnapshot: _snap(
            items: [_item('it_local_edit', 'Edited Offline')],
          ),
          initialPendingOps: [
            PendingSyncOp(
              id: 'op_pending_renewal',
              type: 'upsertItem',
              payload: _item('it_local_edit', 'Edited Offline').toJson(),
              createdAtMs: 100,
            ),
          ],
        );
        final serverA = FakeServerState(
          validToken: 'rotated-new-token',
          items: [_item('it_existing', 'Existing Remote')],
        );
        final api = FakeDuwuApiClient({
          canonicalServerKey(serverAUrl)!: serverA,
        });
        final mediaStarted = Completer<void>();
        final mediaRelease = Completer<void>();
        final repo = DuwuRepository(
          storage: storage,
          apiClient: api,
          mediaStore: _GatedLocalMediaStore(
            mediaStarted,
            mediaRelease,
            documentsDirProvider: () async => tempDir,
          ),
        );
        await repo.init();

        final plan = await repo.prepareServerBind(newCfg);
        expect(plan.mode, ServerBindMode.sameServerRenewal);

        storage.armNextSaveSnapshotGate();
        var commitDone = false;
        final commitFuture = repo
            .commitServerBind(plan)
            .whenComplete(() => commitDone = true);
        await storage.nextSaveStarted.timeout(const Duration(seconds: 2));

        // Start a direct media-bearing write while sync's final saveSnapshot is in flight.
        final lateWrite = repo.upsertItem(
          _item(
            'it_late',
            'Late Concurrent',
            imageUrl: 'file:${latePhoto.path}',
          ),
        );
        await mediaStarted.future.timeout(const Duration(seconds: 2));

        // Let syncFuture finish while the direct mutation is still active.
        storage.releaseNextSave();
        await Future<void>.delayed(Duration.zero);
        expect(commitDone, isFalse);

        mediaRelease.complete();
        await Future.wait([lateWrite, commitFuture]);

        expect(repo.serverConfig.apiToken, 'rotated-new-token');
        expect(storage.persistedConfig.apiToken, 'rotated-new-token');
        expect(repo.pendingSyncCount, 0);
        expect(storage.persistedPendingOps, isEmpty);
        expect(serverA.items.keys.toSet(), {
          'it_existing',
          'it_local_edit',
          'it_late',
        });
        expect(repo.snapshot.items.map((e) => e.id).toSet(), {
          'it_existing',
          'it_local_edit',
          'it_late',
        });
        expect(serverA.items['it_late']!.imageUrl, startsWith('/uploads/'));
      },
    );

    test(
      'repository enforces HTTPS / loopback HTTP / explicit LAN HTTP acknowledgement',
      () async {
        final storage = InMemoryLocalStorage();
        const lanUrl = 'http://192.168.1.50:8080';
        final lanServer = FakeServerState(validToken: tokenA);
        final api = FakeDuwuApiClient({canonicalServerKey(lanUrl)!: lanServer});
        final repo = DuwuRepository(storage: storage, apiClient: api);
        await repo.init();

        // Public HTTP rejected before network.
        await expectLater(
          repo.prepareServerBind(
            const ServerConfig(
              baseUrl: 'http://public.example.com',
              apiToken: tokenA,
              allowInsecureLanHttp: true,
            ),
          ),
          throwsA(
            isA<DuwuSyncException>().having(
              (e) => e.code,
              'code',
              ServerBindErrorCode.publicHttpNotAllowed,
            ),
          ),
        );

        // LAN HTTP rejected without explicit acknowledgement.
        await expectLater(
          repo.prepareServerBind(
            const ServerConfig(baseUrl: lanUrl, apiToken: tokenA),
          ),
          throwsA(
            isA<DuwuSyncException>().having(
              (e) => e.code,
              'code',
              ServerBindErrorCode.lanHttpNotConfirmed,
            ),
          ),
        );
        expect(lanServer.callLog, isEmpty);

        // LAN HTTP succeeds with explicit acknowledgement and persists flag.
        final plan = await repo.prepareServerBind(
          const ServerConfig(
            baseUrl: lanUrl,
            apiToken: tokenA,
            allowInsecureLanHttp: true,
          ),
        );
        await repo.commitServerBind(plan);
        expect(repo.serverConfig.allowInsecureLanHttp, isTrue);
        expect(storage.persistedConfig.allowInsecureLanHttp, isTrue);
      },
    );
  });

  group('Backup JSON import integrity & concurrency', () {
    test(
      'rejects empty, malformed, wrong-shape, duplicate, and blank-ID JSON without mutating local data or contacting server',
      () async {
        const cfgA = ServerConfig(baseUrl: serverAUrl, apiToken: tokenA);
        final existing = _item('it_existing', 'Existing Camera');
        final storage = InMemoryLocalStorage(
          initialConfig: cfgA,
          initialSnapshot: DuwuSnapshot(
            items: [existing],
            wishes: const [],
            archivedWishes: const [],
            savedAmount: 0,
            resistedCount: 0,
          ),
        );
        final serverA = FakeServerState(validToken: tokenA, items: [existing]);
        final api = FakeDuwuApiClient({
          canonicalServerKey(serverAUrl)!: serverA,
        });
        final repo = DuwuRepository(storage: storage, apiClient: api);
        final vm = AppViewModel(repository: repo);
        await vm.init();

        final badPayloads = <String>[
          '',
          'not json',
          '[]',
          '{}',
          '{"items": []}',
          '{"items": [], "wishes": [], "archivedWishes": []}',
          '{"wishes": [{"id": "w1", "name": "Kettle"}]}',
          '{"items": "wrong"}',
          '{"items": ["not-an-object"]}',
          '{"items": [{"id": "   ", "name": "Blank ID"}]}',
          '{"items": [{"id": "it_1", "name": "  "}]}',
          '{"items": [{"id": "it_1", "name": "Bad Status", "status": "broken"}]}',
          '{"items": [{"id": "it_dup", "name": "A"}, {"id": "it_dup", "name": "B"}]}',
          '{"items": [], "wishes": [{"id": "w_dup", "name": "A"}], "archivedWishes": [{"id": "w_dup", "name": "B", "status": "abandoned"}]}',
        ];

        for (final raw in badPayloads) {
          await expectLater(
            vm.importBackupJson(raw),
            throwsA(isA<DuwuSyncException>()),
          );
        }

        expect(serverA.importCount, 0);
        expect(vm.allItems.map((e) => e.id), ['it_existing']);
        expect(storage.persistedSnapshot.items.map((e) => e.id), [
          'it_existing',
        ]);
      },
    );

    test(
      'unbound import merges by ID, preserves unrelated local records, accepts omitted optional arrays, and sanitizes untrusted media',
      () async {
        final storage = InMemoryLocalStorage(
          initialSnapshot: DuwuSnapshot(
            items: [
              _item('it_keep', 'Keep Local'),
              _item('it_same', 'Old Title', price: 500),
            ],
            wishes: [_wish('w_keep', 'Keep Wish')],
            archivedWishes: const [],
            savedAmount: 0,
            resistedCount: 0,
          ),
        );
        final api = FakeDuwuApiClient(const {});
        final repo = DuwuRepository(storage: storage, apiClient: api);
        final vm = AppViewModel(repository: repo);
        await vm.init();

        // Older backup shape omitting wishes, archivedWishes, savedAmount, resistedCount.
        final olderBackup = jsonEncode({
          'items': [
            _item('it_same', 'Updated Title', price: 888).toJson(),
            _item(
              'it_new',
              'Imported Lens',
              imageUrl: 'file:/etc/passwd',
              receiptUrls: ['/uploads/safe.png', 'file:///etc/hosts'],
            ).toJson(),
          ],
        });

        await vm.importBackupJson(olderBackup);

        expect(vm.allItems.map((e) => e.id).toSet(), {
          'it_keep',
          'it_same',
          'it_new',
        });
        expect(vm.findItemById('it_same')!.name, 'Updated Title');
        expect(vm.findItemById('it_same')!.price, 888);
        expect(vm.findItemById('it_new')!.imageUrl, isEmpty);
        expect(vm.findItemById('it_new')!.receiptUrls, ['/uploads/safe.png']);
        expect(vm.wishes.map((w) => w.id), ['w_keep']);
        expect(storage.persistedSnapshot.items.map((e) => e.id).toSet(), {
          'it_keep',
          'it_same',
          'it_new',
        });
      },
    );

    test(
      'rejects import while pending ops, active sync, bind, or direct mutation are in progress',
      () async {
        const cfgA = ServerConfig(baseUrl: serverAUrl, apiToken: tokenA);
        final validBackup = jsonEncode({
          'items': [_item('it_backup', 'Backup Item').toJson()],
          'wishes': const [],
          'archivedWishes': const [],
          'savedAmount': 0,
          'resistedCount': 0,
        });

        // 1. Pending offline op exists
        final storage1 = InMemoryLocalStorage(
          initialConfig: cfgA,
          initialSnapshot: DuwuSnapshot(
            items: [_item('it_offline', 'Offline Edit')],
            wishes: const [],
            archivedWishes: const [],
            savedAmount: 0,
            resistedCount: 0,
          ),
          initialPendingOps: [
            PendingSyncOp(
              id: 'op_1',
              type: 'upsertItem',
              payload: _item('it_offline', 'Offline Edit').toJson(),
              createdAtMs: 1,
            ),
          ],
        );
        final serverA = FakeServerState(validToken: tokenA);
        final api = FakeDuwuApiClient({
          canonicalServerKey(serverAUrl)!: serverA,
        });
        final repo1 = DuwuRepository(storage: storage1, apiClient: api);
        await repo1.init();

        await expectLater(
          repo1.importBackupJson(validBackup),
          throwsA(isA<DuwuSyncException>()),
        );
        expect(repo1.pendingSyncCount, 1);
        expect(storage1.persistedPendingOps.length, 1);
        expect(serverA.importCount, 0);

        // 2. Active sync in progress
        final storage2 = InMemoryLocalStorage(initialConfig: cfgA);
        final repo2 = DuwuRepository(storage: storage2, apiClient: api);
        await repo2.init();
        api.fetchStartedGate = Completer<void>();
        api.releaseFetchGate = Completer<void>();
        final syncFuture = repo2.syncWithServer();
        await api.fetchStartedGate!.future;
        await expectLater(
          repo2.importBackupJson(validBackup),
          throwsA(isA<DuwuSyncException>()),
        );
        api.releaseFetchGate!.complete();
        await syncFuture;
        api.fetchStartedGate = null;
        api.releaseFetchGate = null;

        // 3. Active direct mutation in progress
        api.upsertStartedGate = Completer<void>();
        api.releaseUpsertGate = Completer<void>();
        final upsertFuture = repo2.upsertItem(
          _item('it_direct', 'Direct Edit'),
        );
        await api.upsertStartedGate!.future;
        await expectLater(
          repo2.importBackupJson(validBackup),
          throwsA(isA<DuwuSyncException>()),
        );
        api.releaseUpsertGate!.complete();
        await upsertFuture;
        api.upsertStartedGate = null;
        api.releaseUpsertGate = null;

        // 4. Active bind in progress
        final storage3 = InMemoryLocalStorage(
          initialSnapshot: DuwuSnapshot(
            items: [_item('it_local_bind', 'Local Before Bind')],
            wishes: const [],
            archivedWishes: const [],
            savedAmount: 0,
            resistedCount: 0,
          ),
        );
        final repo3 = DuwuRepository(storage: storage3, apiClient: api);
        await repo3.init();
        final plan = await repo3.prepareServerBind(cfgA);
        api.importStartedGate = Completer<void>();
        api.releaseImportGate = Completer<void>();
        final bindFuture = repo3.commitServerBind(plan);
        await api.importStartedGate!.future;
        await expectLater(
          repo3.importBackupJson(validBackup),
          throwsA(
            isA<DuwuSyncException>().having(
              (e) => e.code,
              'code',
              ServerBindErrorCode.bindInProgress,
            ),
          ),
        );
        api.releaseImportGate!.complete();
        await bindFuture;
      },
    );

    test(
      'configured device commits locally only after server success, rejects overlapping imports, and preserves concurrent local mutations',
      () async {
        const cfgA = ServerConfig(baseUrl: serverAUrl, apiToken: tokenA);
        final existing = _item('it_existing', 'Server Coffee');
        final validBackup = jsonEncode({
          'items': [_item('it_imported', 'Imported Tripod').toJson()],
          'wishes': const [],
          'archivedWishes': const [],
          'savedAmount': 0,
          'resistedCount': 0,
        });

        // Part 1: Server failure surfaces error and preserves concurrent local mutation + pending op.
        final storage1 = InMemoryLocalStorage(
          initialConfig: cfgA,
          initialSnapshot: DuwuSnapshot(
            items: [existing],
            wishes: const [],
            archivedWishes: const [],
            savedAmount: 0,
            resistedCount: 0,
          ),
        );
        final serverA = FakeServerState(validToken: tokenA, items: [existing]);
        final api1 =
            FakeDuwuApiClient({canonicalServerKey(serverAUrl)!: serverA})
              ..failImport = true
              ..importStartedGate = Completer<void>()
              ..releaseImportGate = Completer<void>();
        final repo1 = DuwuRepository(storage: storage1, apiClient: api1);
        final vm1 = AppViewModel(repository: repo1);
        await vm1.init();

        final failedImport = vm1.importBackupJson(validBackup);
        await api1.importStartedGate!.future;

        // Overlapping duplicate import attempt is rejected immediately.
        await expectLater(
          vm1.importBackupJson(validBackup),
          throwsA(
            isA<DuwuSyncException>().having(
              (e) => e.code,
              'code',
              ServerBindErrorCode.bindInProgress,
            ),
          ),
        );

        // Local state has not been overwritten while server call is in flight;
        // concurrent local mutation queues safely and survives import failure.
        expect(vm1.allItems.map((e) => e.id), ['it_existing']);
        await vm1.saveItem(_item('it_concurrent_fail', 'Concurrent On Fail'));
        api1.releaseImportGate!.complete();

        await expectLater(failedImport, throwsA(isA<ApiHttpException>()));
        expect(vm1.allItems.map((e) => e.id).toSet(), {
          'it_existing',
          'it_concurrent_fail',
        });
        expect(vm1.pendingSyncCount, 1);
        expect(storage1.persistedPendingOps.length, 1);

        // Part 2: Server success preserves concurrent local mutation made during importSnapshot.
        final storage2 = InMemoryLocalStorage(
          initialConfig: cfgA,
          initialSnapshot: DuwuSnapshot(
            items: [existing],
            wishes: const [],
            archivedWishes: const [],
            savedAmount: 0,
            resistedCount: 0,
          ),
        );
        final serverA2 = FakeServerState(validToken: tokenA, items: [existing]);
        final api2 =
            FakeDuwuApiClient({canonicalServerKey(serverAUrl)!: serverA2})
              ..importStartedGate = Completer<void>()
              ..releaseImportGate = Completer<void>();
        final repo2 = DuwuRepository(storage: storage2, apiClient: api2);
        final vm2 = AppViewModel(repository: repo2);
        await vm2.init();

        final successImport = vm2.importBackupJson(validBackup);
        await api2.importStartedGate!.future;
        await vm2.saveItem(_item('it_concurrent_ok', 'Concurrent On Success'));
        api2.releaseImportGate!.complete();
        await successImport;

        expect(serverA2.importCount, 1);
        expect(vm2.pendingSyncCount, 0);
        expect(serverA2.items.keys.toSet(), {
          'it_existing',
          'it_imported',
          'it_concurrent_ok',
        });
        expect(vm2.allItems.map((e) => e.id).toSet(), {
          'it_existing',
          'it_imported',
          'it_concurrent_ok',
        });
      },
    );

    test(
      'rejects importBackupJson immediately with SecureStorageException when credentials are unavailable',
      () async {
        const credErr = '暂时无法读取服务器凭证。已保留本机记录，请解锁设备后重启应用。';
        final storage = InMemoryLocalStorage(
          initialSnapshot: _snap(items: [_item('it_keep', 'Keep Local')]),
          initialServerConfigError: credErr,
        );
        final serverA = FakeServerState(validToken: tokenA);
        final api = FakeDuwuApiClient({
          canonicalServerKey(serverAUrl)!: serverA,
        });
        final repo = DuwuRepository(storage: storage, apiClient: api);
        await repo.init();

        final validBackup = jsonEncode({
          'items': [_item('it_imported', 'Imported Item').toJson()],
        });
        for (final payload in [validBackup, 'not json']) {
          await expectLater(
            repo.importBackupJson(payload),
            throwsA(
              isA<SecureStorageException>().having(
                (e) => e.userMessage,
                'msg',
                credErr,
              ),
            ),
          );
        }
        expect(storage.saveSnapshotCount, 0);
        expect(storage.persistedSnapshot.items.map((e) => e.id), ['it_keep']);
        expect(repo.snapshot.items.map((e) => e.id), ['it_keep']);
        expect(serverA.importCount, 0);
      },
    );

    test(
      'initialMerge drains pending local media-persistence mutation before committing binding',
      () async {
        const cfgA = ServerConfig(baseUrl: serverAUrl, apiToken: tokenA);
        final canonPhoto = createTempImage('canon_merge.png');
        final leicaPhoto = createTempImage('leica_concurrent.png');
        final storage = InMemoryLocalStorage(
          initialSnapshot: _snap(
            items: [
              _item('it_canon', 'Canon', imageUrl: 'file:${canonPhoto.path}'),
            ],
          ),
        );
        final serverA = FakeServerState(
          validToken: tokenA,
          items: [_item('it_coffee', 'Coffee Mill')],
        );
        final api =
            FakeDuwuApiClient({canonicalServerKey(serverAUrl)!: serverA})
              ..importStartedGate = Completer<void>()
              ..releaseImportGate = Completer<void>();
        final mediaStarted = Completer<void>();
        final mediaRelease = Completer<void>();
        final repo = DuwuRepository(
          storage: storage,
          apiClient: api,
          mediaStore: _GatedLocalMediaStore(
            mediaStarted,
            mediaRelease,
            documentsDirProvider: () async => tempDir,
          ),
        );
        await repo.init();

        final plan = await repo.prepareServerBind(cfgA);
        var commitDone = false;
        final commitFuture = repo
            .commitServerBind(plan)
            .whenComplete(() => commitDone = true);
        await api.importStartedGate!.future;

        final concurrentWrite = repo.upsertItem(
          _item('it_leica', 'Leica M11', imageUrl: 'file:${leicaPhoto.path}'),
        );
        await mediaStarted.future;

        // Remote import finishes while concurrent media persistence is still pending.
        api.releaseImportGate!.complete();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(commitDone, isFalse);

        mediaRelease.complete();
        await Future.wait([concurrentWrite, commitFuture]);

        expect(repo.serverConfig.isConfigured, isTrue);
        expect(storage.persistedConfig.baseUrl, serverAUrl);
        expect(repo.pendingSyncCount, 0);
        expect(serverA.importCount, 1);
        expect(serverA.items.keys.toSet(), {
          'it_coffee',
          'it_canon',
          'it_leica',
        });
        expect(repo.snapshot.items.map((e) => e.id).toSet(), {
          'it_coffee',
          'it_canon',
          'it_leica',
        });
        expect(serverA.items['it_canon']!.imageUrl, startsWith('/uploads/'));
        expect(serverA.items['it_leica']!.imageUrl, startsWith('/uploads/'));
      },
    );

    test(
      'initialMerge follow-up sync failure after committed binding does not report binding failure and keeps queued retry intact',
      () async {
        const cfgA = ServerConfig(baseUrl: serverAUrl, apiToken: tokenA);
        final storage = InMemoryLocalStorage(
          initialSnapshot: _snap(items: [_item('it_canon', 'Canon')]),
        );
        final serverA = FakeServerState(
          validToken: tokenA,
          items: [_item('it_coffee', 'Coffee Mill')],
        );
        final api =
            FakeDuwuApiClient({canonicalServerKey(serverAUrl)!: serverA})
              ..importStartedGate = Completer<void>()
              ..releaseImportGate = Completer<void>()
              ..failUpsertOnAttempt = 1;
        final repo = DuwuRepository(storage: storage, apiClient: api);
        final vm = AppViewModel(repository: repo);
        await vm.init();

        final plan = await vm.prepareServerBind(cfgA);
        final commitFuture = vm.commitServerBind(plan);
        await api.importStartedGate!.future.timeout(const Duration(seconds: 2));

        // Concurrent local write during importSnapshot queues for follow-up sync.
        await vm.saveItem(_item('it_leica', 'Leica M11'));

        api.releaseImportGate!.complete();
        final bindResult = await commitFuture;

        // Binding committed despite the follow-up sync error; sync failure state
        // is preserved (distinct from binding failure) and retry stays queued.
        expect(bindResult.followUpSyncSucceeded, isFalse);
        expect(vm.serverConfig.isConfigured, isTrue);
        expect(storage.persistedConfig.baseUrl, serverAUrl);
        expect(ProductPhotoStage.activeApiToken, tokenA);
        expect(vm.lastSyncError, isNotNull);
        expect(vm.lastSyncError, isNot(contains('绑定失败')));
        expect(vm.lastSyncError, isNot(contains('Server error')));
        expect(vm.lastSyncError, isNot(contains('Exception')));
        expect(vm.pendingSyncCount, 1);
        expect(storage.persistedPendingOps, hasLength(1));
        expect(storage.persistedPendingOps.single.type, 'upsertItem');
        expect(storage.persistedPendingOps.single.payload['id'], 'it_leica');
        expect(vm.allItems.map((e) => e.id).toSet(), {
          'it_coffee',
          'it_canon',
          'it_leica',
        });
        expect(serverA.items.keys.toSet(), {'it_coffee', 'it_canon'});

        // Explicit retry flushes the queued concurrent write cleanly.
        expect(await vm.syncNow(), isTrue);
        expect(vm.lastSyncError, isNull);
        expect(vm.pendingSyncCount, 0);
        expect(storage.persistedPendingOps, isEmpty);
        expect(serverA.items.keys.toSet(), {
          'it_coffee',
          'it_canon',
          'it_leica',
        });
        expect(vm.allItems.map((e) => e.id).toSet(), {
          'it_coffee',
          'it_canon',
          'it_leica',
        });
      },
    );

    test(
      'sameServerRenewal follow-up sync failure keeps renewed binding, surfaces safe retryable sync error, and clears on retry',
      () async {
        const oldCfg = ServerConfig(
          baseUrl: serverAUrl,
          apiToken: 'expired-token',
        );
        const newCfg = ServerConfig(
          baseUrl: serverAUrl,
          apiToken: 'rotated-new-token',
        );
        final latePhoto = createTempImage('late_renewal_fail.png');
        final storage = _GatedSnapshotLocalStorage(
          initialConfig: oldCfg,
          initialSnapshot: _snap(
            items: [_item('it_local_edit', 'Edited Offline')],
          ),
          initialPendingOps: [
            PendingSyncOp(
              id: 'op_pending_renewal_fail',
              type: 'upsertItem',
              payload: _item('it_local_edit', 'Edited Offline').toJson(),
              createdAtMs: 100,
            ),
          ],
        );
        final serverA = FakeServerState(
          validToken: 'rotated-new-token',
          items: [_item('it_existing', 'Existing Remote')],
        );
        final api = FakeDuwuApiClient({
          canonicalServerKey(serverAUrl)!: serverA,
        });
        final mediaStarted = Completer<void>();
        final mediaRelease = Completer<void>();
        final repo = DuwuRepository(
          storage: storage,
          apiClient: api,
          mediaStore: _GatedLocalMediaStore(
            mediaStarted,
            mediaRelease,
            documentsDirProvider: () async => tempDir,
          ),
        );
        final vm = AppViewModel(repository: repo);
        await vm.loadLocalState();

        final plan = await vm.prepareServerBind(newCfg);
        expect(plan.mode, ServerBindMode.sameServerRenewal);

        storage.armNextSaveSnapshotGate();
        final commitFuture = vm.commitServerBind(plan);
        await storage.nextSaveStarted.timeout(const Duration(seconds: 2));

        final lateWrite = vm.saveItem(
          _item(
            'it_late',
            'Late Concurrent',
            imageUrl: 'file:${latePhoto.path}',
          ),
        );
        await mediaStarted.future.timeout(const Duration(seconds: 2));

        api.failUploads = true;
        storage.releaseNextSave();
        mediaRelease.complete();
        await lateWrite;
        final bindResult = await commitFuture;

        expect(bindResult.followUpSyncSucceeded, isFalse);
        expect(vm.serverConfig.apiToken, 'rotated-new-token');
        expect(storage.persistedConfig.apiToken, 'rotated-new-token');
        expect(ProductPhotoStage.activeApiToken, 'rotated-new-token');
        expect(vm.lastSyncError, isNotNull);
        expect(vm.lastSyncError, isNot(contains('绑定失败')));
        expect(vm.lastSyncError, isNot(contains('Server error')));
        expect(vm.lastSyncError, isNot(contains('Exception')));
        expect(vm.pendingSyncCount, 1);

        api.failUploads = false;
        expect(await vm.syncNow(), isTrue);
        expect(vm.lastSyncError, isNull);
        expect(vm.pendingSyncCount, 0);
        expect(serverA.items.keys.toSet(), {
          'it_existing',
          'it_local_edit',
          'it_late',
        });
      },
    );

    test(
      'rejects duplicate extra IDs across items or against retained existing items before any change, while preserving valid same-item updates',
      () async {
        const cfgA = ServerConfig(baseUrl: serverAUrl, apiToken: tokenA);
        final existingKeep = _item(
          'it_keep',
          'Keep Camera',
          extras: [_extra('ex_keep', 'it_keep', name: 'UV 镜', amount: 120)],
        );
        final existingUpdate = _item(
          'it_update',
          'Update Tripod',
          extras: [_extra('ex_own', 'it_update', name: '云台', amount: 300)],
        );
        final cfgStorage = InMemoryLocalStorage(
          initialConfig: cfgA,
          initialSnapshot: _snap(items: [existingKeep, existingUpdate]),
        );
        final serverA = FakeServerState(
          validToken: tokenA,
          items: [existingKeep, existingUpdate],
        );
        final api = FakeDuwuApiClient({
          canonicalServerKey(serverAUrl)!: serverA,
        });
        final cfgRepo = DuwuRepository(storage: cfgStorage, apiClient: api);
        await cfgRepo.init();
        final saveCountBefore = cfgStorage.saveSnapshotCount;

        // 1. Duplicate extra ID across different items in the same backup JSON.
        final crossItemDupJson = jsonEncode({
          'items': [
            _item(
              'it_a',
              'Item A',
              extras: [_extra('ex_dup', 'it_a')],
            ).toJson(),
            _item(
              'it_b',
              'Item B',
              extras: [_extra('ex_dup', 'it_b')],
            ).toJson(),
          ],
        });
        await expectLater(
          cfgRepo.importBackupJson(crossItemDupJson),
          throwsA(isA<DuwuSyncException>()),
        );
        expect(serverA.importCount, 0);
        expect(cfgStorage.saveSnapshotCount, saveCountBefore);
        expect(cfgRepo.snapshot.items.map((e) => e.id).toSet(), {
          'it_keep',
          'it_update',
        });

        // 2. Duplicate extra ID colliding with a retained existing item's extra.
        final retainedConflictJson = jsonEncode({
          'items': [
            _item(
              'it_new',
              'New Lens',
              extras: [_extra('ex_keep', 'it_new', name: '滤镜', amount: 80)],
            ).toJson(),
          ],
        });
        await expectLater(
          cfgRepo.importBackupJson(retainedConflictJson),
          throwsA(isA<DuwuSyncException>()),
        );
        expect(serverA.importCount, 0);
        expect(cfgStorage.saveSnapshotCount, saveCountBefore);
        expect(cfgRepo.snapshot.items.map((e) => e.id).toSet(), {
          'it_keep',
          'it_update',
        });

        final unboundStorage = InMemoryLocalStorage(
          initialSnapshot: _snap(items: [existingKeep, existingUpdate]),
        );
        final unboundRepo = DuwuRepository(
          storage: unboundStorage,
          apiClient: FakeDuwuApiClient(const {}),
        );
        await unboundRepo.init();
        await expectLater(
          unboundRepo.importBackupJson(retainedConflictJson),
          throwsA(isA<DuwuSyncException>()),
        );
        expect(unboundStorage.saveSnapshotCount, 0);
        expect(unboundRepo.snapshot.items.map((e) => e.id).toSet(), {
          'it_keep',
          'it_update',
        });

        // 3. Valid same-item update keeping/editing its own extra ID is preserved.
        final validUpdateJson = jsonEncode({
          'items': [
            _item(
              'it_update',
              'Update Tripod v2',
              extras: [
                _extra('ex_own', 'it_update', name: '碳纤维云台', amount: 450),
                _extra('ex_new', 'it_update', name: '快装板', amount: 90),
              ],
            ).toJson(),
          ],
        });
        await unboundRepo.importBackupJson(validUpdateJson);
        expect(unboundRepo.snapshot.items.map((e) => e.id).toSet(), {
          'it_keep',
          'it_update',
        });
        final updatedUnbound = unboundRepo.snapshot.items.firstWhere(
          (i) => i.id == 'it_update',
        );
        expect(updatedUnbound.name, 'Update Tripod v2');
        expect(updatedUnbound.extras.map((e) => e.id).toList(), [
          'ex_own',
          'ex_new',
        ]);
        expect(updatedUnbound.extras.first.amount, 450);

        await cfgRepo.importBackupJson(validUpdateJson);
        expect(serverA.importCount, 1);
        expect(serverA.items['it_update']!.name, 'Update Tripod v2');
        expect(serverA.items['it_update']!.extras.map((e) => e.id).toList(), [
          'ex_own',
          'ex_new',
        ]);
        expect(serverA.items['it_keep']!.extras.single.id, 'ex_keep');

        // 4. Reassigning an extra ID from a replaced (non-retained) item in the same backup is allowed.
        final reassignReplacedJson = jsonEncode({
          'items': [
            _item('it_keep', 'Keep Camera Cleaned', extras: const []).toJson(),
            _item(
              'it_receiver',
              'Receiver Body',
              extras: [
                _extra('ex_keep', 'it_receiver', name: 'UV 镜', amount: 120),
              ],
            ).toJson(),
          ],
        });
        await unboundRepo.importBackupJson(reassignReplacedJson);
        expect(
          unboundRepo.snapshot.items
              .firstWhere((i) => i.id == 'it_keep')
              .extras,
          isEmpty,
        );
        expect(
          unboundRepo.snapshot.items
              .firstWhere((i) => i.id == 'it_receiver')
              .extras
              .single
              .id,
          'ex_keep',
        );
      },
    );

    test(
      'replay treats server-deleted wish 404 on updateWishStatus as gone and continues queued ops without swallowing other errors',
      () async {
        const cfgA = ServerConfig(baseUrl: serverAUrl, apiToken: tokenA);
        final storage = InMemoryLocalStorage(
          initialConfig: cfgA,
          initialSnapshot: _snap(
            wishes: [_wish('w_gone', 'Deleted On Server')],
          ),
        );
        final server = FakeServerState(validToken: tokenA);
        final api = FakeDuwuApiClient({canonicalServerKey(serverAUrl)!: server})
          ..failAllNetwork = true;
        final repo = DuwuRepository(storage: storage, apiClient: api);
        await repo.init();

        await repo.fulfillWishWithItem(
          'w_gone',
          _item('it_bought', 'Bought Lens'),
        );
        expect(repo.pendingSyncCount, 2);

        api.failAllNetwork = false;
        await repo.syncWithServer();
        expect(repo.pendingSyncCount, 0);
        expect(storage.persistedPendingOps, isEmpty);
        expect(server.items.keys, contains('it_bought'));
        expect(repo.snapshot.items.map((e) => e.id), ['it_bought']);
        expect(repo.snapshot.wishes, isEmpty);
        expect(repo.snapshot.archivedWishes, isEmpty);

        // Non-404 errors must still propagate and keep queued ops intact.
        await repo.addWish(_wish('w_err', 'Server Error Wish'));
        api.failAllNetwork = true;
        await repo.fulfillWishWithItem(
          'w_err',
          _item('it_blocked', 'Blocked Lens'),
        );
        api.failAllNetwork = false;
        api.failUpdateWishStatusCode = 500;
        await expectLater(
          repo.syncWithServer(),
          throwsA(
            isA<ApiHttpException>().having((e) => e.statusCode, 'code', 500),
          ),
        );
        expect(repo.pendingSyncCount, 2);
        expect(server.items.containsKey('it_blocked'), isFalse);
      },
    );
  });

  group(
    'Atomic persistence, write-failure rollback & clearAllLocalData mutual exclusion',
    () {
      setUp(() {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        FlutterSecureStorage.setMockInitialValues(<String, String>{});
      });

      test(
        'deleteItem write failure with real LocalStorageService leaves memory, queue, disk, and later sync intact',
        () async {
          const cfgA = ServerConfig(baseUrl: serverAUrl, apiToken: tokenA);
          var failWrites = false;
          final storage = LocalStorageService(
            prefWriter: (prefs, key, value) async {
              if (failWrites) return false;
              return value is String
                  ? prefs.setString(key, value)
                  : prefs.setBool(key, value as bool);
            },
          );
          final keep = _item('it_keep', 'Keep Camera');
          await storage.saveServerBinding(cfgA, _snap(items: [keep]), const []);

          final server = FakeServerState(validToken: tokenA, items: [keep]);
          final api = FakeDuwuApiClient({
            canonicalServerKey(serverAUrl)!: server,
          });
          final repo = DuwuRepository(storage: storage, apiClient: api);
          await repo.init();

          failWrites = true;
          await expectLater(
            repo.deleteItem('it_keep'),
            throwsA(isA<FileSystemException>()),
          );

          // Memory, pending queue, and disk must remain untouched.
          expect(repo.snapshot.items.map((e) => e.id), ['it_keep']);
          expect(repo.pendingSyncCount, 0);
          expect(server.items.keys, contains('it_keep'));
          expect(
            (await LocalStorageService().loadLocalData()).snapshot.items.map(
              (e) => e.id,
            ),
            ['it_keep'],
          );
          expect((await LocalStorageService().loadPendingOps()), isEmpty);

          // Subsequent unrelated save + sync + restart must NOT delete it_keep.
          failWrites = false;
          await repo.upsertItem(_item('it_other', 'Tripod'));
          await repo.syncWithServer();
          expect(server.items.keys.toSet(), {'it_keep', 'it_other'});
          expect(repo.snapshot.items.map((e) => e.id).toSet(), {
            'it_keep',
            'it_other',
          });

          final restarted = DuwuRepository(
            storage: LocalStorageService(),
            apiClient: api,
          );
          await restarted.init();
          expect(restarted.snapshot.items.map((e) => e.id).toSet(), {
            'it_keep',
            'it_other',
          });
          expect(restarted.pendingSyncCount, 0);
        },
      );

      test(
        'addExtra write failure and retry via AppViewModel does not duplicate expense locally or on server',
        () async {
          const cfgA = ServerConfig(baseUrl: serverAUrl, apiToken: tokenA);
          var failWrites = false;
          final storage = LocalStorageService(
            prefWriter: (prefs, key, value) async {
              if (failWrites) {
                throw const FileSystemException('Disk full');
              }
              return value is String
                  ? prefs.setString(key, value)
                  : prefs.setBool(key, value as bool);
            },
          );
          final camera = _item('it_cam', 'GR3');
          await storage.saveServerBinding(
            cfgA,
            _snap(items: [camera]),
            const [],
          );

          final server = FakeServerState(validToken: tokenA, items: [camera]);
          final api = FakeDuwuApiClient({
            canonicalServerKey(serverAUrl)!: server,
          });
          final repo = DuwuRepository(storage: storage, apiClient: api);
          final vm = AppViewModel(repository: repo);
          await vm.init();

          failWrites = true;
          await expectLater(
            vm.addExtra('it_cam', '电池', 199),
            throwsA(isA<FileSystemException>()),
          );
          expect(vm.findItemById('it_cam')!.extras, isEmpty);
          expect(vm.pendingSyncCount, 0);
          expect(server.items['it_cam']!.extras, isEmpty);

          // Ensure retry generates a distinct millisecond-based extra ID.
          await Future<void>.delayed(const Duration(milliseconds: 2));
          failWrites = false;
          await vm.addExtra('it_cam', '电池', 199);

          expect(vm.findItemById('it_cam')!.extras, hasLength(1));
          expect(vm.findItemById('it_cam')!.extras.single.amount, 199);
          expect(vm.pendingSyncCount, 0);
          expect(server.items['it_cam']!.extras, hasLength(1));
          expect(server.items['it_cam']!.extras.single.amount, 199);

          final restarted = await LocalStorageService().loadLocalData();
          expect(restarted.snapshot.items.single.extras, hasLength(1));
          expect(restarted.pendingOps, isEmpty);
        },
      );

      test(
        'write failures on retire, wish mutations, and offline queue do not poison subsequent offline writes or sync',
        () async {
          const cfgA = ServerConfig(baseUrl: serverAUrl, apiToken: tokenA);
          var failWrites = false;
          final storage = LocalStorageService(
            prefWriter: (prefs, key, value) async {
              if (failWrites) return false;
              return value is String
                  ? prefs.setString(key, value)
                  : prefs.setBool(key, value as bool);
            },
          );
          final item = _item('it_1', 'Lens');
          final wish = _wish('w_1', 'Watch', price: 800);
          await storage.saveServerBinding(
            cfgA,
            _snap(items: [item], wishes: [wish]),
            const [],
          );

          final server = FakeServerState(
            validToken: tokenA,
            items: [item],
            wishes: [wish],
          );
          final api = FakeDuwuApiClient({
            canonicalServerKey(serverAUrl)!: server,
          })..failAllNetwork = true;
          final repo = DuwuRepository(storage: storage, apiClient: api);
          await repo.init();

          failWrites = true;
          await expectLater(
            repo.retireItem(
              'it_1',
              recovered: 300,
              reason: '出掉',
              retiredDate: '2026-06-01',
            ),
            throwsA(isA<FileSystemException>()),
          );
          await expectLater(
            repo.abandonWish('w_1'),
            throwsA(isA<FileSystemException>()),
          );
          await expectLater(
            repo.fulfillWishWithItem('w_1', _item('it_new', 'Watch Bought')),
            throwsA(isA<FileSystemException>()),
          );
          await expectLater(
            repo.deleteWish('w_1'),
            throwsA(isA<FileSystemException>()),
          );

          expect(repo.snapshot.items.single.status, ItemStatus.active);
          expect(repo.snapshot.wishes.single.id, 'w_1');
          expect(repo.snapshot.archivedWishes, isEmpty);
          expect(repo.snapshot.savedAmount, 0);
          expect(repo.snapshot.resistedCount, 0);
          expect(repo.pendingSyncCount, 0);

          // Disk recovers: subsequent offline write and later sync succeed cleanly.
          failWrites = false;
          await repo.abandonWish('w_1');
          expect(repo.snapshot.wishes, isEmpty);
          expect(repo.snapshot.archivedWishes.single.id, 'w_1');
          expect(repo.snapshot.savedAmount, 800);
          expect(repo.snapshot.resistedCount, 1);
          expect(repo.pendingSyncCount, 1);

          api.failAllNetwork = false;
          await repo.syncWithServer();
          expect(repo.pendingSyncCount, 0);
          expect(server.items['it_1']!.status, ItemStatus.active);
          expect(server.wishes['w_1']!.status, WishStatus.abandoned);
        },
      );

      test(
        'committed local edit does not report unsaved on network failure or post-replay queue-pop disk failure',
        () async {
          const cfgA = ServerConfig(baseUrl: serverAUrl, apiToken: tokenA);
          var writeCalls = 0;
          int? failOnWriteCall;
          final storage = LocalStorageService(
            prefWriter: (prefs, key, value) async {
              writeCalls++;
              if (failOnWriteCall != null && writeCalls == failOnWriteCall) {
                return false;
              }
              return value is String
                  ? prefs.setString(key, value)
                  : prefs.setBool(key, value as bool);
            },
          );
          await storage.saveServerBinding(cfgA, _snap(), const []);
          final server = FakeServerState(validToken: tokenA);
          final api = FakeDuwuApiClient({
            canonicalServerKey(serverAUrl)!: server,
          });
          final repo = DuwuRepository(storage: storage, apiClient: api);
          await repo.init();

          // Part 1: Network fails after local commit -> does NOT throw.
          api.failAllNetwork = true;
          await repo.upsertItem(_item('it_offline', 'Offline Saved'));
          expect(repo.snapshot.items.single.id, 'it_offline');
          expect(repo.pendingSyncCount, 1);
          expect(server.items, isEmpty);

          api.failAllNetwork = false;
          await repo.syncWithServer();
          expect(repo.pendingSyncCount, 0);
          expect(server.items.keys, contains('it_offline'));

          // Part 2: Initial local commit succeeds, server upsert succeeds, then
          // post-replay queue-pop write fails -> still does NOT throw "unsaved",
          // and keeps in-memory pendingOps aligned with disk for later sync.
          failOnWriteCall = writeCalls + 2; // 1st = commit, 2nd = pop
          await repo.upsertItem(_item('it_pop_fail', 'Pop Disk Fail'));
          expect(repo.snapshot.items.map((e) => e.id).toSet(), {
            'it_offline',
            'it_pop_fail',
          });
          expect(server.items.keys, contains('it_pop_fail'));
          expect(repo.pendingSyncCount, 1);
          expect(await LocalStorageService().loadPendingOps(), hasLength(1));

          // Once disk is writable again, sync replays idempotently and drains queue.
          failOnWriteCall = null;
          await repo.syncWithServer();
          expect(repo.pendingSyncCount, 0);
          expect(await LocalStorageService().loadPendingOps(), isEmpty);
        },
      );

      test(
        'overlapping concurrent writes serialize cleanly without losing updates on success or failure',
        () async {
          const cfgA = ServerConfig(baseUrl: serverAUrl, apiToken: tokenA);
          final storage = _ControllableLocalStorage(initialConfig: cfgA);
          final server = FakeServerState(validToken: tokenA);
          final api = FakeDuwuApiClient({
            canonicalServerKey(serverAUrl)!: server,
          })..failAllNetwork = true;
          final repo = DuwuRepository(storage: storage, apiClient: api);
          await repo.init();

          // Case 1: First concurrent write fails on disk; second succeeds and is preserved.
          final gate1Started = Completer<void>();
          final gate1Release = Completer<void>();
          storage.onSaveLocalData = (snap, ops) async {
            if (!gate1Started.isCompleted) {
              gate1Started.complete();
              await gate1Release.future;
              throw const FileSystemException('Write 1 failed');
            }
          };

          final w1 = repo.upsertItem(_item('it_fail', 'Should Rollback'));
          await gate1Started.future;
          final w2 = repo.upsertItem(_item('it_ok', 'Should Persist'));

          gate1Release.complete();
          await expectLater(w1, throwsA(isA<FileSystemException>()));
          await w2;

          expect(repo.snapshot.items.map((e) => e.id), ['it_ok']);
          expect(repo.pendingSyncCount, 1);
          expect(storage.persistedSnapshot.items.map((e) => e.id), ['it_ok']);
          expect(storage.persistedPendingOps, hasLength(1));

          // Case 2: Two overlapping writes both succeed -> neither overwrites the other.
          final gate2Started = Completer<void>();
          final gate2Release = Completer<void>();
          var gated = false;
          storage.onSaveLocalData = (snap, ops) async {
            if (!gated) {
              gated = true;
              gate2Started.complete();
              await gate2Release.future;
            }
          };

          final w3 = repo.upsertItem(_item('it_c1', 'Concurrent 1'));
          await gate2Started.future;
          final w4 = repo.upsertItem(_item('it_c2', 'Concurrent 2'));
          gate2Release.complete();
          await Future.wait([w3, w4]);

          expect(repo.snapshot.items.map((e) => e.id).toSet(), {
            'it_ok',
            'it_c1',
            'it_c2',
          });
          expect(storage.persistedSnapshot.items.map((e) => e.id).toSet(), {
            'it_ok',
            'it_c1',
            'it_c2',
          });
          expect(repo.pendingSyncCount, 3);
        },
      );

      test(
        'failed concurrent write during initialMerge does not leak into concurrentOpsDuringBind',
        () async {
          const cfgA = ServerConfig(baseUrl: serverAUrl, apiToken: tokenA);
          final storage = _ControllableLocalStorage(
            initialSnapshot: _snap(items: [_item('it_canon', 'Canon')]),
          );
          final server = FakeServerState(
            validToken: tokenA,
            items: [_item('it_coffee', 'Coffee Mill')],
          );
          final api =
              FakeDuwuApiClient({canonicalServerKey(serverAUrl)!: server})
                ..importStartedGate = Completer<void>()
                ..releaseImportGate = Completer<void>();
          final repo = DuwuRepository(storage: storage, apiClient: api);
          await repo.init();

          final plan = await repo.prepareServerBind(cfgA);
          final bindFuture = repo.commitServerBind(plan);
          await api.importStartedGate!.future;

          // Fail disk write for concurrent deleteItem during importSnapshot.
          storage.onSaveLocalData = (snap, ops) async {
            throw const FileSystemException('Disk full during bind');
          };
          await expectLater(
            repo.deleteItem('it_coffee'),
            throwsA(isA<FileSystemException>()),
          );

          storage.onSaveLocalData = null;
          api.releaseImportGate!.complete();
          await bindFuture;

          // Failed delete must NOT have been applied or replayed to server.
          expect(repo.pendingSyncCount, 0);
          expect(server.items.keys.toSet(), {'it_coffee', 'it_canon'});
          expect(repo.snapshot.items.map((e) => e.id).toSet(), {
            'it_coffee',
            'it_canon',
          });
        },
      );

      test(
        'clearAllLocalData enforces bidirectional concurrency mutual exclusion and rolls back atomically on failure',
        () async {
          const cfgA = ServerConfig(baseUrl: serverAUrl, apiToken: tokenA);
          final existing = _item('it_keep', 'Keep Item');

          // 1. Rejects clearAllLocalData while syncWithServer is in flight.
          final storage1 = _ControllableLocalStorage(
            initialConfig: cfgA,
            initialSnapshot: _snap(items: [existing]),
          );
          final server1 = FakeServerState(
            validToken: tokenA,
            items: [existing],
          );
          final api1 =
              FakeDuwuApiClient({canonicalServerKey(serverAUrl)!: server1})
                ..fetchStartedGate = Completer<void>()
                ..releaseFetchGate = Completer<void>();
          final repo1 = DuwuRepository(storage: storage1, apiClient: api1);
          await repo1.init();

          final syncFuture = repo1.syncWithServer();
          await api1.fetchStartedGate!.future;
          await expectLater(
            repo1.clearAllLocalData(),
            throwsA(isA<DuwuSyncException>()),
          );
          api1.releaseFetchGate!.complete();
          await syncFuture;
          expect(repo1.snapshot.items.single.id, 'it_keep');

          // 2. Rejects clearAllLocalData while direct online mutation is in flight.
          api1.fetchStartedGate = null;
          api1.releaseFetchGate = null;
          api1.upsertStartedGate = Completer<void>();
          api1.releaseUpsertGate = Completer<void>();
          final upsertFuture = repo1.upsertItem(_item('it_edit', 'Editing'));
          await api1.upsertStartedGate!.future;
          await expectLater(
            repo1.clearAllLocalData(),
            throwsA(isA<DuwuSyncException>()),
          );
          api1.releaseUpsertGate!.complete();
          await upsertFuture;
          api1.upsertStartedGate = null;
          api1.releaseUpsertGate = null;

          // 3. Rejects clearAllLocalData while importBackupJson is in flight.
          api1.importStartedGate = Completer<void>();
          api1.releaseImportGate = Completer<void>();
          final importFuture = repo1.importBackupJson(
            jsonEncode({
              'items': [_item('it_imp', 'Imported').toJson()],
            }),
          );
          await api1.importStartedGate!.future;
          await expectLater(
            repo1.clearAllLocalData(),
            throwsA(isA<DuwuSyncException>()),
          );
          api1.releaseImportGate!.complete();
          await importFuture;
          api1.importStartedGate = null;
          api1.releaseImportGate = null;

          // 4. Rejects clearAllLocalData while commitServerBind is in flight.
          final storageBind = _ControllableLocalStorage(
            initialSnapshot: _snap(
              items: [_item('it_local_only', 'Local Only')],
            ),
          );
          final apiBind =
              FakeDuwuApiClient({canonicalServerKey(serverAUrl)!: server1})
                ..importStartedGate = Completer<void>()
                ..releaseImportGate = Completer<void>();
          final repoBind = DuwuRepository(
            storage: storageBind,
            apiClient: apiBind,
          );
          await repoBind.init();
          final bindPlan = await repoBind.prepareServerBind(cfgA);
          expect(bindPlan.mode, ServerBindMode.initialMerge);
          final bindFuture = repoBind.commitServerBind(bindPlan);
          await apiBind.importStartedGate!.future;
          await expectLater(
            repoBind.clearAllLocalData(),
            throwsA(
              isA<DuwuSyncException>().having(
                (e) => e.code,
                'code',
                ServerBindErrorCode.bindInProgress,
              ),
            ),
          );
          apiBind.releaseImportGate!.complete();
          await bindFuture;

          // 5. Rejects clearAllLocalData while media persistence is in flight.
          final mediaPhoto = createTempImage('clear_guard.png');
          final mediaStarted = Completer<void>();
          final mediaRelease = Completer<void>();
          final repoMedia = DuwuRepository(
            storage: _ControllableLocalStorage(),
            apiClient: FakeDuwuApiClient(const {}),
            mediaStore: _GatedLocalMediaStore(
              mediaStarted,
              mediaRelease,
              documentsDirProvider: () async => tempDir,
            ),
          );
          await repoMedia.init();
          final mediaWrite = repoMedia.upsertItem(
            _item('it_m', 'Photo Item', imageUrl: 'file:${mediaPhoto.path}'),
          );
          await mediaStarted.future;
          await expectLater(
            repoMedia.clearAllLocalData(),
            throwsA(isA<DuwuSyncException>()),
          );
          mediaRelease.complete();
          await mediaWrite;

          // 6. While clearAllLocalData is in flight: blocks overlapping clear,
          //    mutations, importBackupJson, commitServerBind, and skips syncWithServer.
          final clearStarted = Completer<void>();
          final clearRelease = Completer<void>();
          storage1.onSaveLocalData = (snap, ops) async {
            if (!clearStarted.isCompleted) {
              clearStarted.complete();
              await clearRelease.future;
            }
          };
          final renewalPlan = await repo1.prepareServerBind(cfgA);
          final fetchCountBeforeClear = server1.fetchCount;

          final clearFuture = repo1.clearAllLocalData();
          await clearStarted.future;

          await expectLater(
            repo1.clearAllLocalData(),
            throwsA(
              isA<DuwuSyncException>().having(
                (e) => e.code,
                'code',
                ServerBindErrorCode.bindInProgress,
              ),
            ),
          );
          await expectLater(
            repo1.upsertItem(_item('it_blocked', 'Blocked')),
            throwsA(
              isA<DuwuSyncException>().having(
                (e) => e.code,
                'code',
                ServerBindErrorCode.bindInProgress,
              ),
            ),
          );
          await expectLater(
            repo1.importBackupJson(
              jsonEncode({
                'items': [_item('it_blocked_imp', 'Blocked Imp').toJson()],
              }),
            ),
            throwsA(
              isA<DuwuSyncException>().having(
                (e) => e.code,
                'code',
                ServerBindErrorCode.bindInProgress,
              ),
            ),
          );
          await expectLater(
            repo1.commitServerBind(renewalPlan),
            throwsA(
              isA<DuwuSyncException>().having(
                (e) => e.code,
                'code',
                ServerBindErrorCode.stalePlan,
              ),
            ),
          );
          await repo1.syncWithServer();
          expect(server1.fetchCount, fetchCountBeforeClear);

          clearRelease.complete();
          await clearFuture;
          storage1.onSaveLocalData = null;

          expect(repo1.snapshot.items, isEmpty);
          expect(repo1.pendingSyncCount, 0);
          // Plan prepared before clear must also be stale afterwards.
          await expectLater(
            repo1.commitServerBind(renewalPlan),
            throwsA(
              isA<DuwuSyncException>().having(
                (e) => e.code,
                'code',
                ServerBindErrorCode.stalePlan,
              ),
            ),
          );

          // 7. Disk failure during clearAllLocalData preserves both snapshot & pendingOps atomically.
          var failClear = false;
          final realStorage = LocalStorageService(
            prefWriter: (prefs, key, value) async {
              if (failClear) return false;
              return value is String
                  ? prefs.setString(key, value)
                  : prefs.setBool(key, value as bool);
            },
          );
          final queuedOp = PendingSyncOp(
            id: 'op_keep_1',
            type: 'deleteItem',
            payload: {'itemId': 'it_old'},
            createdAtMs: 123,
          );
          await realStorage.saveServerBinding(cfgA, _snap(items: [existing]), [
            queuedOp,
          ]);
          final realRepo = DuwuRepository(
            storage: realStorage,
            apiClient: FakeDuwuApiClient({
              canonicalServerKey(serverAUrl)!: server1,
            }),
          );
          await realRepo.init();

          failClear = true;
          await expectLater(
            realRepo.clearAllLocalData(),
            throwsA(isA<FileSystemException>()),
          );
          expect(realRepo.snapshot.items.single.id, 'it_keep');
          expect(realRepo.pendingSyncCount, 1);

          final restartedAfterFail = await LocalStorageService()
              .loadLocalData();
          expect(restartedAfterFail.snapshot.items.single.id, 'it_keep');
          expect(restartedAfterFail.pendingOps.single.id, 'op_keep_1');

          // Retry succeeds once disk is writable and clears both atomically.
          failClear = false;
          await realRepo.clearAllLocalData();
          expect(realRepo.snapshot.items, isEmpty);
          expect(realRepo.pendingSyncCount, 0);

          final restartedAfterClear = await LocalStorageService()
              .loadLocalData();
          expect(restartedAfterClear.snapshot.items, isEmpty);
          expect(restartedAfterClear.pendingOps, isEmpty);
        },
      );
    },
  );
}

DuwuSnapshot _snap({
  List<AssetItem> items = const [],
  List<WishItem> wishes = const [],
}) => DuwuSnapshot(
  items: items,
  wishes: wishes,
  archivedWishes: const [],
  savedAmount: 0,
  resistedCount: 0,
);

class _ControllableLocalStorage extends InMemoryLocalStorage {
  _ControllableLocalStorage({super.initialSnapshot, super.initialConfig});

  Future<void> Function(DuwuSnapshot snapshot, List<PendingSyncOp> ops)?
  onSaveLocalData;

  @override
  Future<void> saveLocalData(
    DuwuSnapshot snapshot,
    List<PendingSyncOp> ops,
  ) async {
    if (onSaveLocalData != null) {
      await onSaveLocalData!(snapshot, ops);
    }
    await super.saveLocalData(snapshot, ops);
  }
}

class _GatedSnapshotLocalStorage extends InMemoryLocalStorage {
  _GatedSnapshotLocalStorage({
    super.initialSnapshot,
    super.initialConfig,
    super.initialPendingOps,
  });

  final _started = Completer<void>();
  final _release = Completer<void>();
  bool _armed = false;

  void armNextSaveSnapshotGate() => _armed = true;

  Future<void> get nextSaveStarted => _started.future;

  void releaseNextSave() => _release.complete();

  @override
  Future<void> saveSnapshot(DuwuSnapshot snapshot) async {
    if (_armed) {
      _armed = false;
      _started.complete();
      await _release.future.timeout(const Duration(seconds: 3));
    }
    await super.saveSnapshot(snapshot);
  }
}

class _GatedLocalMediaStore extends LocalMediaStore {
  _GatedLocalMediaStore(
    this.started,
    this.release, {
    super.documentsDirProvider,
  });
  final Completer<void> started;
  final Completer<void> release;

  @override
  Future<AssetItem> persistItemMedia(AssetItem item) async {
    if (!started.isCompleted) started.complete();
    await release.future;
    return super.persistItemMedia(item);
  }
}

extension on FakeServerState {
  int get uploadImageCallsCount => uploadedPaths.length;
}
