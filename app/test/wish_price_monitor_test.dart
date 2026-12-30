import 'dart:io';

import 'package:duwu_app/data/repositories/duwu_repository.dart';
import 'package:duwu_app/data/services/api_client.dart';
import 'package:duwu_app/data/services/local_storage.dart';
import 'package:duwu_app/data/services/media_integrity.dart';
import 'package:duwu_app/domain/models/wish.dart';
import 'package:duwu_app/ui/core/formatters.dart';
import 'package:duwu_app/ui/core/theme.dart';
import 'package:duwu_app/ui/features/app_view_model.dart';
import 'package:duwu_app/ui/features/wish/wish_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

class _InMemoryLocalStorage extends LocalStorageService {
  DuwuSnapshot savedSnapshot = const DuwuSnapshot(
    items: [],
    wishes: [],
    archivedWishes: [],
    savedAmount: 0,
    resistedCount: 0,
  );
  List<PendingSyncOp> savedOps = const [];

  @override
  Future<DuwuSnapshot> loadSnapshot() async => savedSnapshot;

  @override
  Future<void> saveSnapshot(DuwuSnapshot snap) async {
    savedSnapshot = snap;
  }

  @override
  Future<List<PendingSyncOp>> loadPendingOps() async =>
      List<PendingSyncOp>.from(savedOps);

  @override
  Future<void> savePendingOps(List<PendingSyncOp> ops) async {
    savedOps = List<PendingSyncOp>.from(ops);
  }

  @override
  Future<void> saveLocalData(
    DuwuSnapshot snap,
    List<PendingSyncOp> ops,
  ) async {
    savedSnapshot = snap;
    savedOps = List<PendingSyncOp>.from(ops);
  }

  @override
  Future<ServerConfig> loadServerConfig() async => _config;

  @override
  Future<void> saveServerConfig(ServerConfig cfg) async {
    _config = cfg;
  }

  ServerConfig _config = const ServerConfig();

  @override
  Future<String> loadThemeMode() async => 'light';

  @override
  Future<void> saveThemeMode(String mode) async {}

  @override
  Future<ReminderSettings> loadReminderSettings() async =>
      const ReminderSettings();

  @override
  Future<void> saveReminderSettings(ReminderSettings settings) async {}

  @override
  Future<List<String>> loadCustomCategories() async => const [];

  @override
  Future<void> saveCustomCategories(List<String> cats) async {}

  @override
  Future<WidgetPreferences> loadWidgetPreferences() async =>
      const WidgetPreferences();

  @override
  Future<void> saveWidgetPreferences(WidgetPreferences prefs) async {}
}

class _FakeWishViewModel extends ChangeNotifier implements AppViewModel {
  _FakeWishViewModel({
    required List<WishItem> initialWishes,
    List<WishItem> initialArchivedWishes = const [],
  }) : _wishes = List<WishItem>.from(initialWishes),
       _archivedWishes = List<WishItem>.from(initialArchivedWishes);

  final List<WishItem> _wishes;
  final List<WishItem> _archivedWishes;
  int restoreWishCalls = 0;
  int deletePriceRecordCalls = 0;

  @override
  bool get privacyMode => false;

  @override
  List<WishItem> get wishes => List.unmodifiable(_wishes);

  @override
  List<WishItem> get archivedWishes => List.unmodifiable(_archivedWishes);

  @override
  Future<void> restoreWish(String wishId) async {
    restoreWishCalls++;
    final idx = _archivedWishes.indexWhere((w) => w.id == wishId);
    if (idx < 0) return;
    final w = _archivedWishes.removeAt(idx);
    _wishes.insert(0, w.copyWith(status: WishStatus.waiting));
    notifyListeners();
  }

  @override
  double get savedAmount => 0;

  @override
  int get resistedCount => 0;

  @override
  ServerConfig get serverConfig => const ServerConfig();

  @override
  List<String> get itemCategories => kItemCategories;

  @override
  Future<WishItem?> addWishPriceRecord(
    String wishId, {
    required double price,
    String note = '',
  }) async {
    final idx = _wishes.indexWhere((w) => w.id == wishId);
    if (idx < 0) return null;
    final target = _wishes[idx];
    final nextHistory = [
      ...target.priceHistory,
      WishPricePoint(
        id: 'wp_manual_${target.priceHistory.length + 1}',
        wishId: wishId,
        price: price,
        source: WishPriceSource.manual,
        note: note,
        recordedAt: '2026-12-29T10:00:00Z',
      ),
    ];
    final updated = target.copyWith(price: price, priceHistory: nextHistory);
    _wishes[idx] = updated;
    notifyListeners();
    return updated;
  }

  @override
  Future<WishItem?> deleteWishPriceRecord(
    String wishId,
    String recordId,
  ) async {
    deletePriceRecordCalls++;
    final idx = _wishes.indexWhere((w) => w.id == wishId);
    if (idx < 0) return null;
    final target = _wishes[idx];
    final nextHistory = target.priceHistory
        .where((p) => p.id != recordId)
        .toList();
    final updated = target.copyWith(
      price: nextHistory.isNotEmpty ? nextHistory.last.price : target.price,
      priceHistory: nextHistory,
    );
    _wishes[idx] = updated;
    notifyListeners();
    return updated;
  }

  @override
  Future<WishItem?> updateWishMonitorConfig(
    String wishId, {
    double? targetPrice,
    bool? monitorEnabled,
    int? monitorIntervalHours,
    String? sourceUrl,
  }) async {
    final idx = _wishes.indexWhere((w) => w.id == wishId);
    if (idx < 0) return null;
    final target = _wishes[idx];
    final updated = target.copyWith(
      targetPrice: targetPrice ?? target.targetPrice,
      monitorEnabled: monitorEnabled ?? target.monitorEnabled,
      monitorIntervalHours:
          monitorIntervalHours ?? target.monitorIntervalHours,
      sourceUrl: sourceUrl ?? target.sourceUrl,
    );
    _wishes[idx] = updated;
    notifyListeners();
    return updated;
  }

  @override
  Future<BatchWishPriceCheckOutcome> checkAllWishPrices({
    bool includeAll = false,
  }) async {
    throw const HttpException('请先绑定个人服务器后再一键巡检价格');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _wrapApp(Widget child, {double textScale = 1.0}) {
  return MaterialApp(
    theme: DuwuTheme.build(false),
    localizationsDelegates: const [
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    supportedLocales: const [Locale('zh', 'CN')],
    home: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
      child: child,
    ),
  );
}

class _FakePriceApiClient extends ApiClient {
  _FakePriceApiClient({
    this.onCheckWishPrice,
    this.onCheckAllWishPrices,
    this.onParseEcommerceLink,
  });

  final Future<WishPriceCheckOutcome> Function(int attempt, String wishId)?
  onCheckWishPrice;
  final Future<BatchWishPriceCheckOutcome> Function()? onCheckAllWishPrices;
  final Future<ParsedLinkItem> Function(String text, bool generateSticker)?
  onParseEcommerceLink;

  int upsertWishCalls = 0;
  int checkWishPriceCalls = 0;

  @override
  Future<WishItem> upsertWish(ServerConfig cfg, WishItem wish) async {
    upsertWishCalls++;
    return wish;
  }

  @override
  Future<WishPriceCheckOutcome> checkWishPrice(
    ServerConfig cfg,
    String wishId, {
    Map<String, dynamic>? pageContext,
  }) async {
    checkWishPriceCalls++;
    return onCheckWishPrice!(checkWishPriceCalls, wishId);
  }

  @override
  Future<BatchWishPriceCheckOutcome> checkAllWishPrices(
    ServerConfig cfg, {
    bool includeAll = false,
  }) async {
    return onCheckAllWishPrices!();
  }

  @override
  Future<ParsedLinkItem> parseEcommerceLink(
    ServerConfig cfg,
    String text, {
    bool generateSticker = true,
    Map<String, dynamic>? pageContext,
  }) async {
    return onParseEcommerceLink!(text, generateSticker);
  }
}

void main() {
  group('WishItem price monitoring model', () {
    test('round-trips JSON and handles legacy payloads without history', () {
      final legacy = WishItem.fromJson({
        'id': 'ws_legacy',
        'name': '旧心愿',
        'brand': '品牌',
        'category': '数码',
        'price': 999,
        'createdDate': '2026-12-01',
        'coolDays': 14,
        'reason': '想买 https://example.com/p/1',
      });
      expect(legacy.targetPrice, 0);
      expect(legacy.monitorEnabled, isFalse);
      expect(legacy.currentPrice, 999);
      expect(legacy.effectiveSourceUrl, 'https://example.com/p/1');

      final enriched = legacy.copyWith(
        targetPrice: 900,
        sourceUrl: 'https://example.com/p/2',
        monitorEnabled: true,
        priceHistory: const [
          WishPricePoint(
            id: 'wp1',
            wishId: 'ws_legacy',
            price: 999,
            source: WishPriceSource.initial,
            recordedAt: '2026-12-01T00:00:00Z',
          ),
          WishPricePoint(
            id: 'wp2',
            wishId: 'ws_legacy',
            price: 880,
            source: WishPriceSource.direct,
            note: '券后价',
            recordedAt: '2026-12-20T09:00:00Z',
          ),
        ],
      );
      final decoded = WishItem.fromJson(enriched.toJson());
      expect(areWishItemsEqual(enriched, decoded), isTrue);
      expect(decoded.initialPrice, 999);
      expect(decoded.currentPrice, 880);
      expect(decoded.lowestPrice, 880);
      expect(decoded.priceDelta, -119);
      expect(decoded.isTargetReached, isTrue);
      expect(decoded.isDualReady(DateTime(2026, 12, 20)), isTrue);
    });

    test('sanitizes untrusted sourceUrl on WishItem', () {
      const bad = WishItem(
        id: 'ws_bad',
        name: 'Bad Link',
        brand: '',
        category: '数码',
        price: 100,
        createdDate: '2026-12-01',
        coolDays: 14,
        sourceUrl: 'javascript:alert(1)',
      );
      expect(sanitizeUntrustedWishItem(bad).sourceUrl, isEmpty);

      const cred = WishItem(
        id: 'ws_cred',
        name: 'Cred Link',
        brand: '',
        category: '数码',
        price: 100,
        createdDate: '2026-12-01',
        coolDays: 14,
        sourceUrl: 'https://user:pass@example.com/item',
      );
      expect(sanitizeUntrustedWishItem(cred).sourceUrl, isEmpty);
    });
  });

  group('DuwuRepository offline wish price records', () {
    test('seeds initial record and updates/deletes price points locally', () async {
      final storage = _InMemoryLocalStorage();
      final repo = DuwuRepository(
        storage: storage,
        apiClient: ApiClient(),
      );
      await repo.init();

      await repo.addWish(
        const WishItem(
          id: 'ws_repo_1',
          name: 'Sony XM5',
          brand: 'Sony',
          category: '数码',
          price: 2199,
          targetPrice: 1800,
          monitorEnabled: true,
          createdDate: '2026-12-10',
          coolDays: 14,
        ),
      );
      expect(repo.snapshot.wishes.first.priceHistory.length, 1);

      final added = await repo.addWishPriceRecord(
        'ws_repo_1',
        const WishPricePoint(
          id: 'wp_manual_1',
          wishId: 'ws_repo_1',
          price: 1799,
          source: WishPriceSource.manual,
          note: '百亿补贴',
          recordedAt: '2026-12-20T09:00:00Z',
        ),
      );
      expect(added?.currentPrice, 1799);
      expect(added?.isTargetReached, isTrue);
      expect(storage.savedSnapshot.wishes.first.priceHistory.length, 2);

      final deleted = await repo.deleteWishPriceRecord(
        'ws_repo_1',
        'wp_manual_1',
      );
      expect(deleted?.currentPrice, 2199);
      expect(deleted?.priceHistory.length, 1);
    });

    test('restoreWish rolls back savedAmount for abandoned and preserves bought', () async {
      final storage = _InMemoryLocalStorage();
      final repo = DuwuRepository(
        storage: storage,
        apiClient: ApiClient(),
      );
      await repo.init();

      await repo.addWish(
        const WishItem(
          id: 'ws_ab',
          name: 'Sony XM5',
          brand: 'Sony',
          category: '数码',
          price: 1899,
          createdDate: '2026-12-10',
          coolDays: 14,
        ),
      );
      await repo.abandonWish('ws_ab');
      expect(repo.snapshot.wishes, isEmpty);
      expect(repo.snapshot.archivedWishes.length, 1);
      expect(repo.snapshot.savedAmount, 1899);
      expect(repo.snapshot.resistedCount, 1);

      await repo.restoreWish('ws_ab');
      expect(repo.snapshot.wishes.length, 1);
      expect(repo.snapshot.wishes.first.status, WishStatus.waiting);
      expect(repo.snapshot.archivedWishes, isEmpty);
      expect(repo.snapshot.savedAmount, 0);
      expect(repo.snapshot.resistedCount, 0);

      // Restoring a bought wish does not alter savedAmount or resistedCount.
      await repo.fulfillWish('ws_ab', '2026-12-20');
      expect(repo.snapshot.archivedWishes.length, 1);
      expect(repo.snapshot.archivedWishes.first.status, WishStatus.bought);
      await repo.restoreWish('ws_ab');
      expect(repo.snapshot.wishes.length, 1);
      expect(repo.snapshot.archivedWishes, isEmpty);
      expect(repo.snapshot.savedAmount, 0);
      expect(repo.snapshot.resistedCount, 0);
    });

    test('retries after auto-upserting when server returns 404 wish not found', () async {
      final storage = _InMemoryLocalStorage()
        .._config = const ServerConfig(
          baseUrl: 'https://duwu.example.com',
          apiToken: 'test-token',
        );
      final api = _FakePriceApiClient(
        onCheckWishPrice: (attempt, wishId) async {
          if (attempt == 1) {
            throw const ApiHttpException(
              404,
              'Server error 404',
              responseBody: '{"error":"wish not found"}',
            );
          }
          return const WishPriceCheckOutcome(
            wish: WishItem(
              id: 'ws_retry',
              name: 'Ricoh GR IIIx',
              brand: 'Ricoh',
              category: '摄影',
              price: 6899,
              targetPrice: 7000,
              monitorEnabled: true,
              createdDate: '2026-12-01',
              coolDays: 14,
            ),
            price: 6899,
            source: 'direct',
            status: 'ok',
            message: '已从公开商品页读取最新价格 ¥6899',
            targetReached: true,
          );
        },
      );
      final repo = DuwuRepository(storage: storage, apiClient: api);
      await repo.init();
      await repo.addWish(
        const WishItem(
          id: 'ws_retry',
          name: 'Ricoh GR IIIx',
          brand: 'Ricoh',
          category: '摄影',
          price: 7499,
          targetPrice: 7000,
          monitorEnabled: true,
          createdDate: '2026-12-01',
          coolDays: 14,
        ),
      );

      final outcome = await repo.checkWishPrice('ws_retry');
      expect(api.upsertWishCalls, greaterThanOrEqualTo(1));
      expect(api.checkWishPriceCalls, 2);
      expect(outcome.price, 6899);
      expect(outcome.targetReached, isTrue);
    });

    test('falls back to legacy parseEcommerceLink on 404 page not found', () async {
      final storage = _InMemoryLocalStorage()
        .._config = const ServerConfig(
          baseUrl: 'https://duwu.example.com',
          apiToken: 'test-token',
        );
      final api = _FakePriceApiClient(
        onCheckWishPrice: (_, _) async {
          throw const ApiHttpException(
            404,
            'Server error 404',
            responseBody: '404 page not found\n',
          );
        },
        onCheckAllWishPrices: () async {
          throw const ApiHttpException(
            404,
            'Server error 404',
            responseBody: '404 page not found\n',
          );
        },
        onParseEcommerceLink: (text, generateSticker) async {
          expect(generateSticker, isFalse);
          return const ParsedLinkItem(
            name: 'Sony XM5',
            brand: 'Sony',
            category: '数码',
            price: 1799,
            platform: '淘宝',
            reason: '参考价',
            sourceUrl: '',
            contentFetched: false,
          );
        },
      );
      final repo = DuwuRepository(storage: storage, apiClient: api);
      await repo.init();
      await repo.addWish(
        const WishItem(
          id: 'ws_legacy_srv',
          name: 'Sony XM5',
          brand: 'Sony',
          category: '数码',
          price: 2199,
          targetPrice: 1800,
          monitorEnabled: true,
          createdDate: '2026-12-01',
          coolDays: 14,
        ),
      );

      final single = await repo.checkWishPrice('ws_legacy_srv');
      expect(single.price, 1799);
      expect(single.source, 'ai');
      expect(single.targetReached, isTrue);
      expect(repo.snapshot.wishes.first.priceHistory.length, 2);

      final batch = await repo.checkAllWishPrices(includeAll: true);
      expect(batch.checkedCount, 1);
      expect(batch.updatedCount, 1);
      expect(batch.hitCount, 1);
    });

    test('explains clearly when legacy server lacks both endpoint and AI key', () async {
      final storage = _InMemoryLocalStorage()
        .._config = const ServerConfig(
          baseUrl: 'https://duwu.example.com',
          apiToken: 'test-token',
        );
      final api = _FakePriceApiClient(
        onCheckWishPrice: (_, _) async {
          throw const ApiHttpException(
            404,
            'Server error 404',
            responseBody: '404 page not found\n',
          );
        },
        onParseEcommerceLink: (_, _) async {
          throw const ApiHttpException(
            412,
            'Server error 412',
            responseBody: '{"error":"GEMINI_API_KEY not configured"}',
          );
        },
      );
      final repo = DuwuRepository(storage: storage, apiClient: api);
      await repo.init();
      await repo.addWish(
        const WishItem(
          id: 'ws_no_key',
          name: 'Fellow Kettle',
          brand: 'Fellow',
          category: '家居',
          price: 1299,
          createdDate: '2026-12-01',
          coolDays: 14,
        ),
      );

      expect(
        () => repo.checkWishPrice('ws_no_key'),
        throwsA(
          isA<HttpException>().having(
            (e) => e.message,
            'message',
            contains('duwud'),
          ),
        ),
      );
    });
  });

  group('WishPage price monitoring UI', () {
    testWidgets('filters, opens detail sheet, and logs manual price at textScale 1.3', (
      tester,
    ) async {
      final vm = _FakeWishViewModel(
        initialWishes: const [
          WishItem(
            id: 'ws_hit',
            name: 'Ricoh GR IIIx',
            brand: 'Ricoh',
            category: '摄影',
            price: 6899,
            targetPrice: 7000,
            monitorEnabled: true,
            createdDate: '2026-12-01',
            coolDays: 14,
            sourceUrl: 'https://example.com/gr3x',
            priceHistory: [
              WishPricePoint(
                id: 'p1',
                wishId: 'ws_hit',
                price: 7499,
                source: WishPriceSource.initial,
                note: '首次记录',
                recordedAt: '2026-12-01T00:00:00Z',
              ),
              WishPricePoint(
                id: 'p2',
                wishId: 'ws_hit',
                price: 6899,
                source: WishPriceSource.direct,
                note: '券后价',
                recordedAt: '2026-12-20T09:00:00Z',
              ),
            ],
          ),
          WishItem(
            id: 'ws_wait',
            name: 'Fellow Stagg EKG',
            brand: 'Fellow',
            category: '家居',
            price: 1299,
            targetPrice: 1099,
            monitorEnabled: true,
            lastCheckStatus: 'blocked',
            createdDate: '2026-12-28',
            coolDays: 30,
          ),
        ],
      );

      await tester.pumpWidget(
        _wrapApp(Scaffold(body: WishPage(vm: vm)), textScale: 1.3),
      );
      await tester.pumpAndSettle();

      expect(find.text('Ricoh GR IIIx'), findsOneWidget);
      expect(find.text('Fellow Stagg EKG'), findsOneWidget);

      // Filter by 已达好价
      await tester.tap(find.text('已达好价'));
      await tester.pumpAndSettle();
      expect(find.text('Ricoh GR IIIx'), findsOneWidget);
      expect(find.text('Fellow Stagg EKG'), findsNothing);

      // Open detail bottom sheet via 走势
      await tester.tap(find.text('走势'));
      await tester.pumpAndSettle();
      expect(find.text('价格走势'), findsOneWidget);

      // Scroll down inside the draggable sheet to reach check & manual log controls
      final sheetList = find.byType(ListView).last;
      await tester.scrollUntilVisible(
        find.text('立即查价'),
        200,
        scrollable: find
            .descendant(of: sheetList, matching: find.byType(Scrollable))
            .first,
      );
      expect(find.text('立即查价'), findsOneWidget);

      // Log a manual price record inside the sheet
      final manualPriceField = find.widgetWithText(TextField, '手动报价 ¥');
      await tester.ensureVisible(manualPriceField);
      await tester.enterText(manualPriceField, '6799');
      await tester.tap(find.text('记一笔'));
      await tester.pumpAndSettle();

      expect(vm.wishes.first.currentPrice, 6799);
      expect(tester.takeException(), isNull);

      // Verify non-manual (direct/webview) erroneous price records can also be deleted.
      final delButtons = find.byTooltip('删除记录');
      expect(delButtons, findsWidgets);
      await tester.ensureVisible(delButtons.first);
      await tester.tap(delButtons.first);
      await tester.pumpAndSettle();
      expect(vm.deletePriceRecordCalls, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'archived wish tile right-aligns price and restores wish at 360px textScale 1.3',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final vm = _FakeWishViewModel(
          initialWishes: const [],
          initialArchivedWishes: const [
            WishItem(
              id: 'ws_arch_1',
              name: 'Fellow Stagg EKG 手冲温控咖啡壶 哑光黑',
              brand: 'Fellow',
              category: '家居',
              price: 1899,
              createdDate: '2026-12-01',
              coolDays: 14,
              status: WishStatus.abandoned,
            ),
          ],
        );

        await tester.pumpWidget(
          _wrapApp(Scaffold(body: WishPage(vm: vm)), textScale: 1.3),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('历史心愿归档（1）'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final priceFinder = find.text('¥1,899');
        expect(priceFinder, findsOneWidget);
        final priceRect = tester.getRect(priceFinder);
        // Card runs from x=20 to x=340 (center=180); price must hug the right edge.
        expect(priceRect.right, greaterThan(290));

        await tester.tap(find.text('恢复'));
        await tester.pumpAndSettle();

        expect(vm.restoreWishCalls, 1);
        expect(vm.wishes.length, 1);
        expect(vm.archivedWishes, isEmpty);
        expect(find.text('已恢复到心愿单'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
