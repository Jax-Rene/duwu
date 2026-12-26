import 'dart:convert';
import 'dart:io';

import 'package:duwu_app/data/repositories/duwu_repository.dart';
import 'package:duwu_app/data/services/api_client.dart';
import 'package:duwu_app/data/services/local_storage.dart';
import 'package:duwu_app/data/services/media_integrity.dart';
import 'package:duwu_app/domain/models/item.dart';
import 'package:duwu_app/domain/models/wish.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _InMemoryStorage extends LocalStorageService {
  _InMemoryStorage({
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

  DuwuSnapshot get persistedSnapshot => _snapshot;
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

class _StubApiClient extends ApiClient {
  DuwuSnapshot remoteSnapshot = const DuwuSnapshot(
    items: [],
    wishes: [],
    archivedWishes: [],
    savedAmount: 0,
    resistedCount: 0,
  );
  final List<String> uploadedFilePaths = [];
  final List<AssetItem> upsertedItems = [];
  final List<WishItem> upsertedWishes = [];
  final List<DuwuSnapshot> importedSnapshots = [];

  String? customUploadResponse;
  AiRecognizeResult? customRecognizeResult;
  ParsedLinkItem? customParsedLinkItem;
  String customStickerUrl = '/uploads/sticker_ok.png';

  @override
  Future<DuwuSnapshot> fetchSnapshot(ServerConfig cfg) async => remoteSnapshot;

  @override
  Future<DuwuSnapshot> importSnapshot(
    ServerConfig cfg,
    DuwuSnapshot snap, {
    bool insertOnly = false,
  }) async {
    importedSnapshots.add(snap);
    final itemsById = <String, AssetItem>{
      for (final i in remoteSnapshot.items) i.id: i,
      for (final i in snap.items) i.id: i,
    };
    final wishesById = <String, WishItem>{
      for (final w in remoteSnapshot.wishes) w.id: w,
      for (final w in snap.wishes) w.id: w,
    };
    final archivedById = <String, WishItem>{
      for (final w in remoteSnapshot.archivedWishes) w.id: w,
      for (final w in snap.archivedWishes) w.id: w,
    };
    remoteSnapshot = DuwuSnapshot(
      items: itemsById.values.toList(),
      wishes: wishesById.values.toList(),
      archivedWishes: archivedById.values.toList(),
      savedAmount: remoteSnapshot.savedAmount + snap.savedAmount,
      resistedCount: remoteSnapshot.resistedCount + snap.resistedCount,
    );
    return remoteSnapshot;
  }

  @override
  Future<String> uploadImage(ServerConfig cfg, File file) async {
    uploadedFilePaths.add(file.path);
    if (customUploadResponse != null) return customUploadResponse!;
    final name = file.uri.pathSegments.last;
    return '/uploads/${uploadedFilePaths.length}_$name';
  }

  @override
  Future<AssetItem> upsertItem(ServerConfig cfg, AssetItem item) async {
    upsertedItems.add(item);
    final next = [...remoteSnapshot.items.where((i) => i.id != item.id), item];
    remoteSnapshot = DuwuSnapshot(
      items: next,
      wishes: remoteSnapshot.wishes,
      archivedWishes: remoteSnapshot.archivedWishes,
      savedAmount: remoteSnapshot.savedAmount,
      resistedCount: remoteSnapshot.resistedCount,
    );
    return item;
  }

  @override
  Future<WishItem> upsertWish(ServerConfig cfg, WishItem wish) async {
    upsertedWishes.add(wish);
    final next = [...remoteSnapshot.wishes.where((w) => w.id != wish.id), wish];
    remoteSnapshot = DuwuSnapshot(
      items: remoteSnapshot.items,
      wishes: next,
      archivedWishes: remoteSnapshot.archivedWishes,
      savedAmount: remoteSnapshot.savedAmount,
      resistedCount: remoteSnapshot.resistedCount,
    );
    return wish;
  }

  @override
  Future<AiRecognizeResult> recognizePhoto(ServerConfig cfg, File file) async {
    return customRecognizeResult ??
        const AiRecognizeResult(
          name: '相机',
          brand: 'Canon',
          category: '数码',
          estimatedPrice: 5000,
          room: '书房',
          container: '桌面',
          note: '',
          stickerUrl: '/uploads/sticker.png',
          originalUrl: '/uploads/orig.jpg',
        );
  }

  @override
  Future<ParsedLinkItem> parseEcommerceLink(
    ServerConfig cfg,
    String text, {
    bool generateSticker = true,
    Map<String, dynamic>? pageContext,
  }) async {
    return customParsedLinkItem ??
        const ParsedLinkItem(
          name: '键盘',
          brand: 'HHKB',
          category: '数码',
          price: 1800,
          platform: '京东',
          reason: '',
          sourceUrl: 'https://item.jd.com/123.html',
          imageUrl: 'https://cdn.example.com/kb.jpg',
          stickerUrl: '/uploads/kb_sticker.png',
        );
  }

  @override
  Future<String> generateSticker(
    ServerConfig cfg, {
    required String name,
    String brand = '',
    String category = '',
  }) async {
    return customStickerUrl;
  }
}

AssetItem _item(
  String id,
  String name, {
  String imageUrl = '',
  List<String> receiptUrls = const [],
}) {
  return AssetItem(
    id: id,
    name: name,
    brand: 'Brand',
    category: '数码',
    price: 999,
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
  String imageUrl = '',
  WishStatus status = WishStatus.waiting,
}) {
  return WishItem(
    id: id,
    name: name,
    brand: 'Brand',
    category: '数码',
    price: 499,
    createdDate: '2026-01-12',
    coolDays: 14,
    status: status,
    imageUrl: imageUrl,
  );
}

http.Response _jsonResponse(Map<String, dynamic> body, {int status = 200}) {
  return http.Response.bytes(
    utf8.encode(jsonEncode(body)),
    status,
    headers: const {'content-type': 'application/json; charset=utf-8'},
  );
}

void main() {
  const serverCfg = ServerConfig(
    baseUrl: 'https://duwu.example.com',
    apiToken: 'test-token-123',
  );

  late Directory rootTemp;
  late Directory pickerCacheDir;
  late Directory appDocsDir;

  setUp(() {
    rootTemp = Directory.systemTemp.createTempSync('duwu_media_integrity_');
    pickerCacheDir = Directory('${rootTemp.path}/cache')..createSync();
    appDocsDir = Directory('${rootTemp.path}/docs')..createSync();
  });

  tearDown(() {
    if (rootTemp.existsSync()) {
      rootTemp.deleteSync(recursive: true);
    }
  });

  File writeFile(Directory dir, String name, List<int> bytes) {
    final f = File('${dir.path}/$name');
    f.writeAsBytesSync(bytes);
    return f;
  }

  group('Durable offline media persistence', () {
    test(
      'persists new item photo, receipts, and wish photo into durable docs dir without mutating originals, survives cache clear, and uploads on bind',
      () async {
        final coverBytes = [0x89, 0x50, 0x4e, 0x47, 1, 2, 3, 4];
        final receiptBytes = [0xff, 0xd8, 0xff, 0xe0, 5, 6, 7, 8];
        final wishBytes = [0x89, 0x50, 0x4e, 0x47, 9, 10, 11, 12];

        final coverFile = writeFile(
          pickerCacheDir,
          'image_picker_cover.png',
          coverBytes,
        );
        final receiptFile = writeFile(
          pickerCacheDir,
          'image_picker_receipt.jpg',
          receiptBytes,
        );
        final wishFile = writeFile(
          pickerCacheDir,
          'image_picker_wish.png',
          wishBytes,
        );
        final abandonedFile = writeFile(
          pickerCacheDir,
          'image_picker_abandoned.jpg',
          [1, 1, 2, 3, 5, 8],
        );

        final storage = _InMemoryStorage();
        final api = _StubApiClient();
        final mediaStore = LocalMediaStore(
          documentsDirProvider: () async => appDocsDir,
        );
        final repo = DuwuRepository(
          storage: storage,
          apiClient: api,
          mediaStore: mediaStore,
        );
        await repo.init();

        // Abandoned uploadPhoto while unbound must not copy into durable docs.
        final abandonedRef = await repo.uploadPhoto(abandonedFile);
        expect(abandonedRef, 'file:${abandonedFile.path}');
        final durableDir = Directory(
          '${appDocsDir.path}${Platform.pathSeparator}duwu_media',
        );
        expect(durableDir.existsSync(), isFalse);

        // Explicitly save item with cover + receipt and wish with cover.
        await repo.upsertItem(
          _item(
            'it_1',
            'Grinder',
            imageUrl: 'file:${coverFile.path}',
            receiptUrls: ['file:${receiptFile.path}'],
          ),
        );
        await repo.addWish(
          _wish('w_1', 'Scale', imageUrl: 'file:${wishFile.path}'),
        );

        // Originals remain intact and untouched.
        expect(coverFile.existsSync(), isTrue);
        expect(coverFile.readAsBytesSync(), coverBytes);
        expect(receiptFile.existsSync(), isTrue);
        expect(receiptFile.readAsBytesSync(), receiptBytes);
        expect(wishFile.existsSync(), isTrue);
        expect(wishFile.readAsBytesSync(), wishBytes);

        final savedItem = repo.snapshot.items.single;
        final savedWish = repo.snapshot.wishes.single;
        expect(savedItem.imageUrl, startsWith('file:${durableDir.path}'));
        expect(
          savedItem.receiptUrls.single,
          startsWith('file:${durableDir.path}'),
        );
        expect(savedWish.imageUrl, startsWith('file:${durableDir.path}'));

        // Re-saving an already-durable item must not create extra copies.
        final countBeforeResave = durableDir.listSync().length;
        await repo.upsertItem(savedItem.copyWith(name: 'Grinder Pro'));
        expect(durableDir.listSync().length, countBeforeResave);
        expect(repo.snapshot.items.single.imageUrl, savedItem.imageUrl);
        expect(repo.snapshot.items.single.receiptUrls, savedItem.receiptUrls);

        // Simulate OS clearing the ephemeral picker cache directory.
        pickerCacheDir.deleteSync(recursive: true);
        expect(coverFile.existsSync(), isFalse);
        expect(receiptFile.existsSync(), isFalse);
        expect(wishFile.existsSync(), isFalse);

        // Later binding still uploads all 3 durable local files cleanly.
        final plan = await repo.prepareServerBind(serverCfg);
        expect(plan.mode, ServerBindMode.initialMerge);
        expect(plan.localMediaToUploadCount, 3);

        await repo.commitServerBind(plan);
        expect(api.uploadedFilePaths.length, 3);
        expect(
          api.uploadedFilePaths.every((p) => p.startsWith(durableDir.path)),
          isTrue,
        );
        expect(repo.snapshot.items.single.imageUrl, startsWith('/uploads/'));
        expect(
          repo.snapshot.items.single.receiptUrls.single,
          startsWith('/uploads/'),
        );
        expect(repo.snapshot.wishes.single.imageUrl, startsWith('/uploads/'));
      },
    );

    test(
      'preserves trusted local snapshot with legacy image_picker cache files and uploads them on sync',
      () async {
        final legacyPhoto = writeFile(pickerCacheDir, 'legacy_picker_42.jpg', [
          0xff,
          0xd8,
          0xff,
          0xdb,
          42,
          43,
        ]);
        final storage = _InMemoryStorage(
          initialConfig: serverCfg,
          initialSnapshot: DuwuSnapshot(
            items: [
              _item(
                'it_legacy',
                'Legacy Camera',
                imageUrl: 'file:${legacyPhoto.path}',
              ),
            ],
            wishes: const [],
            archivedWishes: const [],
            savedAmount: 0,
            resistedCount: 0,
          ),
        );
        final api = _StubApiClient();
        final repo = DuwuRepository(
          storage: storage,
          apiClient: api,
          mediaStore: LocalMediaStore(
            documentsDirProvider: () async => appDocsDir,
          ),
        );

        // Trusted local snapshot must keep its legacy file: URL on init().
        await repo.init();
        expect(repo.snapshot.items.single.imageUrl, 'file:${legacyPhoto.path}');
        expect(repo.unuploadedLocalMediaCount, 1);

        // Sync uploads legacy file and updates remote + local snapshot.
        await repo.syncWithServer();
        expect(api.uploadedFilePaths, [legacyPhoto.path]);
        expect(api.upsertedItems.single.imageUrl, startsWith('/uploads/'));
        expect(repo.snapshot.items.single.imageUrl, startsWith('/uploads/'));
        expect(repo.unuploadedLocalMediaCount, 0);
      },
    );
  });

  group('Untrusted remote, backup, and AI media sanitization', () {
    test(
      'strips file:, traversal, content:, and cleartext http from remote snapshots and never reads attacker paths',
      () async {
        final secretFile = writeFile(
          rootTemp,
          'device_secret.txt',
          utf8.encode('TOP_SECRET_DATA'),
        );
        final storage = _InMemoryStorage(initialConfig: serverCfg);
        final api = _StubApiClient()
          ..remoteSnapshot = DuwuSnapshot(
            items: [
              _item(
                'it_attack',
                'Poisoned Item',
                imageUrl: 'file:${secretFile.path}',
                receiptUrls: [
                  'FILE://${secretFile.path}',
                  '/uploads/../shared_prefs/prefs.xml',
                  'content://media/external/images/1',
                  'http://127.0.0.1:8080/internal.png',
                  '/uploads/valid_receipt.jpg',
                  'https://cdn.example.com/receipt.png',
                  'asset:assets/samples/camera.png',
                  'asset:assets/../secret.txt',
                ],
              ),
            ],
            wishes: [
              _wish(
                'w_attack',
                'Poisoned Wish',
                imageUrl: 'file://${secretFile.path}',
              ),
            ],
            archivedWishes: [
              _wish(
                'w_arch',
                'Safe Archived',
                status: WishStatus.abandoned,
                imageUrl: 'https://cdn.example.com/wish.webp',
              ),
            ],
            savedAmount: 499,
            resistedCount: 1,
          );
        final repo = DuwuRepository(
          storage: storage,
          apiClient: api,
          mediaStore: LocalMediaStore(
            documentsDirProvider: () async => appDocsDir,
          ),
        );
        await repo.init();
        await repo.syncWithServer();

        final item = repo.snapshot.items.single;
        expect(item.imageUrl, isEmpty);
        expect(item.receiptUrls, [
          '/uploads/valid_receipt.jpg',
          'https://cdn.example.com/receipt.png',
          'asset:assets/samples/camera.png',
        ]);
        expect(repo.snapshot.wishes.single.imageUrl, isEmpty);
        expect(
          repo.snapshot.archivedWishes.single.imageUrl,
          'https://cdn.example.com/wish.webp',
        );
        // Persisted snapshot was sanitized BEFORE save, so a follow-up sync
        // never attempts to read or exfiltrate device_secret.txt.
        expect(storage.persistedSnapshot.items.single.imageUrl, isEmpty);
        await repo.syncWithServer();
        expect(api.uploadedFilePaths, isEmpty);
      },
    );

    test(
      'strips disallowed media URLs in importBackupJson before saving locally or importing to server',
      () async {
        final secretFile = writeFile(rootTemp, 'secret.png', [1, 2, 3]);
        final storage = _InMemoryStorage(initialConfig: serverCfg);
        final api = _StubApiClient();
        final repo = DuwuRepository(
          storage: storage,
          apiClient: api,
          mediaStore: LocalMediaStore(
            documentsDirProvider: () async => appDocsDir,
          ),
        );
        await repo.init();

        final maliciousBackup = jsonEncode({
          'items': [
            _item(
              'it_b1',
              'Backup Item',
              imageUrl: 'file:${secretFile.path}',
              receiptUrls: [
                'file:${secretFile.path}',
                '/uploads/safe_1.png',
                '/uploads/nested/bad.png',
              ],
            ).toJson(),
          ],
          'wishes': [
            _wish(
              'w_b1',
              'Backup Wish',
              imageUrl: 'data:image/png;base64,AAAA',
            ).toJson(),
          ],
          'archivedWishes': const [],
          'savedAmount': 0,
          'resistedCount': 0,
        });

        await repo.importBackupJson(maliciousBackup);

        expect(repo.snapshot.items.single.imageUrl, isEmpty);
        expect(repo.snapshot.items.single.receiptUrls, ['/uploads/safe_1.png']);
        expect(repo.snapshot.wishes.single.imageUrl, isEmpty);
        expect(storage.persistedSnapshot.items.single.imageUrl, isEmpty);
        expect(api.importedSnapshots.single.items.single.imageUrl, isEmpty);
        expect(api.importedSnapshots.single.items.single.receiptUrls, [
          '/uploads/safe_1.png',
        ]);
      },
    );

    test(
      'sanitizes AI recognizePhoto, parseEcommerceLink, generateSticker, and uploadImage responses',
      () async {
        final dummyPhoto = writeFile(pickerCacheDir, 'shot.jpg', [1, 2, 3]);
        final storage = _InMemoryStorage(initialConfig: serverCfg);
        final api = _StubApiClient()
          ..customRecognizeResult = const AiRecognizeResult(
            name: '耳机',
            brand: 'Sony',
            category: '数码',
            estimatedPrice: 1200,
            room: '书房',
            container: '桌面',
            note: '',
            stickerUrl: 'file:/data/user/0/com.duwu.app/secret.png',
            originalUrl: '/uploads/valid_orig.jpg',
          )
          ..customParsedLinkItem = const ParsedLinkItem(
            name: '鼠标',
            brand: 'Logitech',
            category: '数码',
            price: 599,
            platform: '京东',
            reason: '',
            sourceUrl: 'javascript:alert(1)',
            imageUrl: 'file:///etc/passwd',
            stickerUrl: '/uploads/../escape.png',
          )
          ..customStickerUrl = 'file:/etc/hosts'
          ..customUploadResponse = 'file:/etc/passwd';

        final repo = DuwuRepository(
          storage: storage,
          apiClient: api,
          mediaStore: LocalMediaStore(
            documentsDirProvider: () async => appDocsDir,
          ),
        );
        await repo.init();

        final rec = await repo.recognizePhoto(dummyPhoto);
        expect(rec.stickerUrl, isEmpty);
        expect(rec.originalUrl, '/uploads/valid_orig.jpg');

        final link = await repo.parseEcommerceLink('罗技无线鼠标');
        expect(link.sourceUrl, isEmpty);
        expect(link.imageUrl, isEmpty);
        expect(link.stickerUrl, isEmpty);

        // Valid web sourceUrl and https photo survive ParsedLinkItem.fromJson.
        final safeLink = ParsedLinkItem.fromJson(const {
          'name': '键盘',
          'sourceUrl': 'https://item.jd.com/123.html',
          'imageUrl': 'https://cdn.example.com/item.jpg',
          'stickerUrl': '/uploads/s_1.png',
        });
        expect(safeLink.sourceUrl, 'https://item.jd.com/123.html');
        expect(safeLink.imageUrl, 'https://cdn.example.com/item.jpg');
        expect(safeLink.stickerUrl, '/uploads/s_1.png');

        final sticker = await repo.generateSticker(name: '相机');
        expect(sticker, isEmpty);

        // Malicious uploadImage response must not poison uploadPhoto or sync.
        final uploaded = await repo.uploadPhoto(dummyPhoto);
        expect(uploaded, 'file:${dummyPhoto.path}');

        await repo.upsertItem(
          _item('it_u', 'Upload Guard', imageUrl: 'file:${dummyPhoto.path}'),
        );
        // Online upsert failed upload validation -> queued locally, never sent.
        expect(api.upsertedItems, isEmpty);
        expect(repo.pendingSyncCount, 1);
      },
    );
  });

  group('Real server writes never receive device-private path strings', () {
    test(
      'strips missing/evicted local file: paths before server writes while uploading valid sibling media',
      () async {
        final validReceipt = writeFile(pickerCacheDir, 'valid_receipt.png', [
          0x89,
          0x50,
          0x4e,
          0x47,
          7,
          8,
          9,
        ]);
        final missingCover = '${pickerCacheDir.path}/evicted_cover.jpg';
        final missingReceipt = '${pickerCacheDir.path}/evicted_receipt.jpg';

        final storage = _InMemoryStorage(initialConfig: serverCfg);
        final api = _StubApiClient();
        final repo = DuwuRepository(
          storage: storage,
          apiClient: api,
          mediaStore: LocalMediaStore(
            documentsDirProvider: () async => appDocsDir,
          ),
        );
        await repo.init();

        await repo.upsertItem(
          _item(
            'it_evicted',
            'Evicted Cover Item',
            imageUrl: 'file:$missingCover',
            receiptUrls: ['file:$missingReceipt', 'file:${validReceipt.path}'],
          ),
        );

        expect(api.upsertedItems.length, 1);
        final sent = api.upsertedItems.single;
        expect(sent.imageUrl, isEmpty);
        expect(sent.receiptUrls.length, 1);
        expect(sent.receiptUrls.single, startsWith('/uploads/'));
        expect(jsonEncode(sent.toJson()), isNot(contains('file:')));
        expect(jsonEncode(sent.toJson()), isNot(contains(rootTemp.path)));
      },
    );

    test(
      'real ApiClient strips device-private paths from outbound payloads and inbound responses',
      () async {
        final outboundBodies = <String>[];
        final mockHttp = MockClient((req) async {
          outboundBodies.add(req.body);
          if (req.url.path == '/api/v1/items/it_1') {
            return _jsonResponse(
              _item(
                'it_1',
                'Server Item',
                imageUrl: 'file:/data/user/0/com.duwu.app/private.db',
                receiptUrls: ['/uploads/ok.png', 'file:///etc/passwd'],
              ).toJson(),
            );
          }
          if (req.url.path == '/api/v1/wishes/w_1') {
            return _jsonResponse(
              _wish(
                'w_1',
                'Server Wish',
                imageUrl: 'file:/etc/shadow',
              ).toJson(),
            );
          }
          if (req.url.path == '/api/v1/backup/import') {
            return _jsonResponse(
              DuwuSnapshot(
                items: [
                  _item('it_1', 'Imported', imageUrl: 'file:/private/a.jpg'),
                ],
                wishes: const [],
                archivedWishes: const [],
                savedAmount: 0,
                resistedCount: 0,
              ).toJson(),
            );
          }
          return _jsonResponse(const {});
        });

        final client = ApiClient(client: mockHttp);

        final returnedItem = await client.upsertItem(
          serverCfg,
          _item(
            'it_1',
            'Local Item',
            imageUrl: 'file:/data/user/0/com.duwu.app/cache/pic.jpg',
            receiptUrls: [
              '/data/user/0/com.duwu.app/files/secret.jpg',
              '/uploads/clean.jpg',
            ],
          ),
        );
        expect(returnedItem.imageUrl, isEmpty);
        expect(returnedItem.receiptUrls, ['/uploads/ok.png']);

        final returnedWish = await client.upsertWish(
          serverCfg,
          _wish(
            'w_1',
            'Local Wish',
            imageUrl: 'file:/var/mobile/private/wish.jpg',
          ),
        );
        expect(returnedWish.imageUrl, isEmpty);

        final returnedSnap = await client.importSnapshot(
          serverCfg,
          DuwuSnapshot(
            items: [
              _item('it_1', 'Snap Item', imageUrl: 'file:/private/cover.jpg'),
            ],
            wishes: const [],
            archivedWishes: const [],
            savedAmount: 0,
            resistedCount: 0,
          ),
        );
        expect(returnedSnap.items.single.imageUrl, isEmpty);

        for (final body in outboundBodies) {
          expect(body, isNot(contains('file:')));
          expect(body, isNot(contains('/data/user/0')));
          expect(body, isNot(contains('/var/mobile')));
          expect(body, isNot(contains('/private/')));
        }
      },
    );
  });

  group('Upload image normalization, delegation, and cleanup', () {
    List<int> validJpeg([String tag = 'JPG']) => [
      0xFF,
      0xD8,
      0xFF,
      0xE0,
      ...utf8.encode(tag),
    ];
    List<int> validPng([String tag = 'PNG']) => [
      0x89,
      0x50,
      0x4E,
      0x47,
      0x0D,
      0x0A,
      0x1A,
      0x0A,
      ...utf8.encode(tag),
    ];
    List<int> validWebp() => [
      ...utf8.encode('RIFF'),
      0x10,
      0,
      0,
      0,
      ...utf8.encode('WEBP'),
      1,
      2,
      3,
      4,
    ];
    List<int> validHeic() => [
      0,
      0,
      0,
      24,
      ...utf8.encode('ftypheic'),
      0,
      0,
      0,
      0,
      ...utf8.encode('mif1'),
    ];
    List<int> mp4Video() => [
      0,
      0,
      0,
      20,
      ...utf8.encode('ftypisom'),
      0,
      0,
      0,
      0,
      ...utf8.encode('mp42'),
    ];

    test(
      'passes normal JPEG, PNG, and WebP through without invoking normalizer or mutating originals',
      () async {
        final jpg = writeFile(pickerCacheDir, 'a.jpg', validJpeg('RAW_JPG'));
        final png = writeFile(pickerCacheDir, 'b.png', validPng('RAW_PNG'));
        final webp = writeFile(pickerCacheDir, 'c.webp', validWebp());
        var normalizerCalls = 0;
        var uploadCalls = 0;
        final mockHttp = MockClient((req) async {
          uploadCalls++;
          return _jsonResponse({'url': '/uploads/ok_$uploadCalls.jpg'});
        });
        final client = ApiClient(
          client: mockHttp,
          imageNormalizer:
              (
                path, {
                maxEdge = kUploadImageMaxEdge,
                maxBytes = kMaxServerUploadImageBytes,
              }) async {
                normalizerCalls++;
                return null;
              },
        );

        expect(await client.uploadImage(serverCfg, jpg), '/uploads/ok_1.jpg');
        expect(await client.uploadImage(serverCfg, png), '/uploads/ok_2.jpg');
        expect(await client.uploadImage(serverCfg, webp), '/uploads/ok_3.jpg');
        expect(normalizerCalls, 0);
        expect(jpg.existsSync(), isTrue);
        expect(png.existsSync(), isTrue);
        expect(webp.existsSync(), isTrue);
      },
    );

    test(
      'delegates HEIC normalization on upload, preserves original, and cleans up temp JPEG on success and failure',
      () async {
        final heic = writeFile(pickerCacheDir, 'queued.heic', validHeic());
        final originalBytes = heic.readAsBytesSync();
        final createdTemps = <File>[];
        final seenArgs = <(String, int, int)>[];
        var shouldFailServer = false;
        String? lastMultipartBody;

        final mockHttp = MockClient((req) async {
          lastMultipartBody = utf8.decode(req.bodyBytes, allowMalformed: true);
          if (shouldFailServer) return http.Response('server fail', 500);
          return _jsonResponse({'url': '/uploads/normalized.jpg'});
        });
        final client = ApiClient(
          client: mockHttp,
          imageNormalizer:
              (
                path, {
                maxEdge = kUploadImageMaxEdge,
                maxBytes = kMaxServerUploadImageBytes,
              }) async {
                seenArgs.add((path, maxEdge, maxBytes));
                final tmp = writeFile(
                  rootTemp,
                  'norm_${createdTemps.length}.jpg',
                  validJpeg('CONVERTED_JPEG'),
                );
                createdTemps.add(tmp);
                return tmp.path;
              },
        );

        // Success path: uploads converted JPEG and deletes temp file.
        final url = await client.uploadImage(serverCfg, heic);
        expect(url, '/uploads/normalized.jpg');
        expect(seenArgs, [
          (heic.path, kUploadImageMaxEdge, kMaxServerUploadImageBytes),
        ]);
        expect(lastMultipartBody, contains('CONVERTED_JPEG'));
        expect(lastMultipartBody, isNot(contains('ftypheic')));
        expect(createdTemps[0].existsSync(), isFalse);
        expect(heic.existsSync(), isTrue);
        expect(heic.readAsBytesSync(), originalBytes);

        // Failure path: temp file is still cleaned up on HTTP error.
        shouldFailServer = true;
        await expectLater(
          client.uploadImage(serverCfg, heic),
          throwsA(isA<ApiHttpException>()),
        );
        expect(createdTemps[1].existsSync(), isFalse);
        expect(heic.existsSync(), isTrue);
      },
    );

    test(
      'normalizes oversized JPEG, cleans up invalid normalizer output, and blocks unintended inputs before delegation',
      () async {
        // Oversized JPEG delegates to normalizer and disposes temp file.
        final bigJpg = writeFile(
          pickerCacheDir,
          'oversized.jpg',
          validJpeg('X' * 120),
        );
        late File tempOut;
        final prepared = await prepareImageForUpload(
          bigJpg,
          maxBytes: 64,
          normalizer:
              (
                path, {
                maxEdge = kUploadImageMaxEdge,
                maxBytes = kMaxServerUploadImageBytes,
              }) async {
                tempOut = writeFile(rootTemp, 'shrunk.jpg', validJpeg('SMALL'));
                return tempOut.path;
              },
        );
        expect(prepared.isTemporary, isTrue);
        expect(tempOut.existsSync(), isTrue);
        await prepared.dispose();
        expect(tempOut.existsSync(), isFalse);
        expect(bigJpg.existsSync(), isTrue);

        // Bad normalizer output (still oversized) is deleted before throwing.
        late File badTemp;
        await expectLater(
          prepareImageForUpload(
            bigJpg,
            maxBytes: 64,
            normalizer:
                (
                  path, {
                  maxEdge = kUploadImageMaxEdge,
                  maxBytes = kMaxServerUploadImageBytes,
                }) async {
                  badTemp = writeFile(
                    rootTemp,
                    'still_big.jpg',
                    validJpeg('Y' * 120),
                  );
                  return badTemp.path;
                },
          ),
          throwsA(isA<UploadImageException>()),
        );
        expect(badTemp.existsSync(), isFalse);

        // Unintended inputs (HTML text disguised as .jpg, MP4 video) never reach normalizer or HTTP.
        final fakeText = writeFile(
          pickerCacheDir,
          'fake.jpg',
          utf8.encode('<html>nope</html>'),
        );
        final video = writeFile(pickerCacheDir, 'clip.mp4', mp4Video());
        var normalizerCalls = 0;
        var httpCalls = 0;
        final client = ApiClient(
          client: MockClient((_) async {
            httpCalls++;
            return _jsonResponse({'url': '/uploads/never.jpg'});
          }),
          imageNormalizer:
              (
                path, {
                maxEdge = kUploadImageMaxEdge,
                maxBytes = kMaxServerUploadImageBytes,
              }) async {
                normalizerCalls++;
                return null;
              },
        );
        await expectLater(
          client.uploadImage(serverCfg, fakeText),
          throwsA(isA<UploadImageException>()),
        );
        await expectLater(
          client.uploadImage(serverCfg, video),
          throwsA(isA<UploadImageException>()),
        );
        expect(normalizerCalls, 0);
        expect(httpCalls, 0);

        // Before enqueueing, require actual device conversion, not just a
        // matching file extension. Never keep the temporary conversion.
        final heic = writeFile(pickerCacheDir, 'pick.heic', validHeic());
        final converted = File('${pickerCacheDir.path}/converted.jpg');
        var canConvert = false;
        final store = LocalMediaStore(
          documentsDirProvider: () async => appDocsDir,
          imageNormalizer: (path, {maxEdge = 2560, maxBytes = 10485760}) async {
            if (!canConvert) return null;
            await converted.writeAsBytes([0xff, 0xd8, 0xff, 0xe0, 1, 2, 3]);
            return converted.path;
          },
        );
        for (final file in [heic, fakeText]) {
          await expectLater(
            store.persistFileUrl('file:${file.path}'),
            throwsA(isA<UploadImageException>()),
          );
        }
        canConvert = true;
        final local = await store.persistFileUrl('file:${heic.path}');
        expect(await File(local.substring(5)).readAsBytes(), validHeic());
        expect(await converted.exists(), isFalse);
        expect(await heic.exists(), isTrue);
      },
    );
  });
}
