import 'package:duwu_app/data/services/server_bind_policy.dart';
import 'package:duwu_app/domain/models/item.dart';
import 'package:duwu_app/domain/models/wish.dart';
import 'package:duwu_app/ui/core/formatters.dart';
import 'package:duwu_app/ui/core/theme.dart';
import 'package:duwu_app/ui/features/app_view_model.dart';
import 'package:duwu_app/ui/features/stats/stats_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeStatsViewModel extends ChangeNotifier implements AppViewModel {
  _FakeStatsViewModel({
    List<AssetItem> items = const [],
    this.privacyMode = false,
    this.overrideTotalDailyCost,
    this.overrideTotalRecovered,
  }) : _items = List<AssetItem>.from(items);

  final List<AssetItem> _items;
  @override
  bool privacyMode;
  final double? overrideTotalDailyCost;
  final double? overrideTotalRecovered;

  @override
  bool get initialized => true;

  @override
  bool get syncing => false;

  @override
  ServerConfig get serverConfig => const ServerConfig();

  @override
  ThemeMode get themeMode => ThemeMode.light;

  @override
  List<AssetItem> get rawAllItems => List.unmodifiable(_items);

  @override
  List<AssetItem> get allItems => _items.where((i) => !i.hidden).toList();

  @override
  List<AssetItem> get inUseItems =>
      allItems.where((i) => i.status != ItemStatus.retired).toList();

  @override
  int get idleCount =>
      allItems.where((i) => i.status == ItemStatus.idle).length;

  @override
  int get retiredCount =>
      allItems.where((i) => i.status == ItemStatus.retired).length;

  @override
  double get totalActiveValue =>
      inUseItems.fold(0.0, (s, i) => s + i.totalInvested);

  @override
  double get totalDailyCost =>
      overrideTotalDailyCost ??
      inUseItems.fold(0.0, (s, i) => s + i.dailyCost());

  @override
  double get totalRecovered =>
      overrideTotalRecovered ?? allItems.fold(0.0, (s, i) => s + i.recovered);

  @override
  List<WishItem> get wishes => const [];

  @override
  List<WishItem> get archivedWishes => const [];

  @override
  double get savedAmount => 0;

  @override
  int get resistedCount => 0;

  @override
  AssetItem? findItemById(String id) {
    for (final it in _items) {
      if (it.id == id) return it;
    }
    return null;
  }

  @override
  void togglePrivacy() {
    privacyMode = !privacyMode;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

String _isoDate(DateTime d) => formatTodayIso(d);

String _monthDate(DateTime now, int monthsAgo, {int day = 10}) {
  final d = DateTime(now.year, now.month - monthsAgo, day);
  return _isoDate(d);
}

Future<void> _pumpStatsPage(
  WidgetTester tester,
  _FakeStatsViewModel vm, {
  Size size = const Size(390, 844),
  double textScale = 1.0,
  bool dark = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      theme: DuwuTheme.build(dark),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(body: StatsPage(vm: vm)),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('StatsPage overview and responsive layout', () {
    testWidgets(
      'displays unified 30-day average & recovery card aligned on phone and tablet, and stacks cleanly on 320dp 2x',
      (tester) async {
        final now = DateTime.now();
        final vm = _FakeStatsViewModel(
          items: [
            AssetItem(
              id: 'cam',
              name: '全画幅微单机身',
              brand: 'Sony',
              category: '摄影',
              price: 18999.5,
              purchaseDate: _isoDate(now.subtract(const Duration(days: 40))),
              status: ItemStatus.active,
              room: '书房',
              container: '防潮箱',
            ),
            AssetItem(
              id: 'old_phone',
              name: '旧主力手机',
              brand: 'Apple',
              category: '数码',
              price: 8999,
              purchaseDate: _isoDate(now.subtract(const Duration(days: 400))),
              status: ItemStatus.retired,
              room: '书房',
              container: '',
              recovered: 543.5,
              retiredDate: _monthDate(now, 1),
            ),
          ],
          overrideTotalDailyCost: 123 / 30.0,
          overrideTotalRecovered: 54,
        );
        addTearDown(vm.dispose);

        // Standard phone (390dp, 1.0x): side-by-side, aligned baseline.
        await _pumpStatsPage(tester, vm, size: const Size(390, 844));
        expect(tester.takeException(), isNull);
        expect(find.text('月均持有成本'), findsOneWidget);
        expect(find.text('累计回血'), findsOneWidget);
        expect(find.text('月均折旧成本'), findsNothing);
        expect(find.text('年度报告'), findsOneWidget);
        expect(find.text('年度报告长图'), findsNothing);

        final annualBtn = tester.widget<ButtonStyleButton>(
          find.ancestor(
            of: find.text('年度报告'),
            matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
          ),
        );
        expect(annualBtn.onPressed, isNotNull);

        final leftValFinder = find.text('¥123');
        final rightValFinder = find.text('¥54');
        expect(leftValFinder, findsOneWidget);
        expect(rightValFinder, findsOneWidget);

        final leftRect = tester.getRect(leftValFinder);
        final rightRect = tester.getRect(rightValFinder);
        expect(leftRect.left, lessThan(rightRect.left));
        expect((leftRect.top - rightRect.top).abs(), lessThan(1.0));
        expect(rightRect.right, lessThanOrEqualTo(390));

        // Tablet (768dp, 2.0x): still fits side-by-side without overflow.
        await _pumpStatsPage(
          tester,
          vm,
          size: const Size(768, 1024),
          textScale: 2.0,
        );
        expect(tester.takeException(), isNull);
        final tabLeft = tester.getRect(leftValFinder);
        final tabRight = tester.getRect(rightValFinder);
        expect(tabLeft.left, lessThan(tabRight.left));
        expect((tabLeft.top - tabRight.top).abs(), lessThan(1.0));
        expect(tabRight.right, lessThanOrEqualTo(768));

        // Narrow phone (320dp, 2.0x) in light and dark: stacks cleanly with no overflow.
        for (final dark in [false, true]) {
          await _pumpStatsPage(
            tester,
            vm,
            size: const Size(320, 666),
            textScale: 2.0,
            dark: dark,
          );
          expect(tester.takeException(), isNull);
          final narrowLeft = tester.getRect(leftValFinder);
          final narrowRight = tester.getRect(rightValFinder);
          expect(narrowRight.top, greaterThan(narrowLeft.bottom));
          expect(narrowLeft.right, lessThanOrEqualTo(320));
          expect(narrowRight.right, lessThanOrEqualTo(320));
        }
      },
    );

    testWidgets(
      'five-digit totals and labels remain intact on a narrow phone with enlarged text',
      (tester) async {
        final vm = _FakeStatsViewModel(
          overrideTotalDailyCost: 13485.33 / 30,
          overrideTotalRecovered: 0,
          items: [
            AssetItem(
              id: 'lamp',
              name: '落地灯',
              brand: '',
              category: '家居',
              price: 16884.40,
              purchaseDate: _isoDate(DateTime.now()),
              status: ItemStatus.active,
              room: '客厅',
              container: '',
            ),
          ],
        );
        addTearDown(vm.dispose);
        for (final scale in [1.0, 1.2, 1.45, 2.0]) {
          await _pumpStatsPage(
            tester,
            vm,
            size: const Size(360, 825),
            textScale: scale,
          );
          expect(tester.takeException(), isNull);
          final amount = find.text('¥13,485.33');
          final text = tester.widget<Text>(amount);
          expect(text.maxLines, 1);
          expect(text.softWrap, isFalse);
          final left = tester.getRect(amount);
          final right = tester.getRect(find.text('¥0').first);
          expect(left.right, lessThanOrEqualTo(340));
          expect(left.left, greaterThanOrEqualTo(20));
          expect(left.overlaps(right), isFalse);
          expect(
            right.top > left.bottom || (left.top - right.top).abs() < 1,
            isTrue,
          );
          for (final pair in [('购入', '¥16,884.40'), ('回血', '¥0')]) {
            final label = find.text(pair.$1);
            final labelBox = tester.getRect(label);
            final row = find
                .ancestor(of: label, matching: find.byType(Row))
                .first;
            final valueBox = tester.getRect(
              find.descendant(of: row, matching: find.text(pair.$2)),
            );
            // A label and its value move as a pair. They never split across lines.
            expect(labelBox.height, lessThanOrEqualTo(22 * scale));
            expect(labelBox.center.dy, closeTo(valueBox.center.dy, 1.0));
          }
        }
      },
    );

    testWidgets('explains the cost and routes directly to the annual poster', (
      tester,
    ) async {
      final vm = _FakeStatsViewModel(
        items: [
          AssetItem(
            id: 'd',
            name: '手表',
            brand: '',
            category: '穿戴',
            price: 560,
            purchaseDate: _isoDate(DateTime.now()),
            status: ItemStatus.active,
            room: '',
            container: '',
          ),
        ],
      );
      addTearDown(vm.dispose);
      await _pumpStatsPage(tester, vm);
      await tester.tap(find.text('月均持有成本'));
      await tester.pumpAndSettle();
      expect(find.textContaining('1 件在役物品'), findsOneWidget);
      expect(find.textContaining('乘以 30'), findsOneWidget);
      await tester.tap(find.text('知道了'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('年度报告'));
      await tester.pumpAndSettle();
      expect(find.text('DUWU ANNUAL REPORT'), findsOneWidget);
      expect(find.text('本年购入'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'scales down only an extreme amount when stacked space is exhausted on 320dp 2x',
      (tester) async {
        final vm = _FakeStatsViewModel(
          overrideTotalDailyCost: 12345678.90 / 30.0,
          overrideTotalRecovered: 88.5,
        );
        addTearDown(vm.dispose);

        await _pumpStatsPage(
          tester,
          vm,
          size: const Size(320, 666),
          textScale: 2.0,
        );
        expect(tester.takeException(), isNull);
        expect(find.text('¥12,345,678.90'), findsOneWidget);
        expect(find.text('¥88.50'), findsOneWidget);
        expect(
          tester.getRect(find.text('¥12,345,678.90')).right,
          lessThanOrEqualTo(320),
        );
      },
    );
  });

  group('StatsPage trend chart interactions and accessibility', () {
    testWidgets(
      'supports tap select/cancel, horizontal drag, reset on timeframe switch, detail picker, and semantics',
      (tester) async {
        final now = DateTime.now();
        final currentMonthLabel = '${now.year}年${now.month}月';
        final twoMonthsAgo = DateTime(now.year, now.month - 2, 1);
        final twoMonthsAgoLabel = '${twoMonthsAgo.year}年${twoMonthsAgo.month}月';
        final oldYear = now.year - 2;

        final vm = _FakeStatsViewModel(
          items: [
            AssetItem(
              id: 'cur_buy',
              name: '本月新装备',
              brand: '',
              category: '数码',
              price: 4321.5,
              purchaseDate: _monthDate(now, 0),
              status: ItemStatus.active,
              room: '书房',
              container: '',
            ),
            AssetItem(
              id: 'two_ago_retire',
              name: '两月前回血物件',
              brand: '',
              category: '摄影',
              price: 3000,
              purchaseDate: '$oldYear-06-15',
              status: ItemStatus.retired,
              room: '书房',
              container: '',
              recovered: 1234.56,
              retiredDate: _monthDate(now, 2),
            ),
          ],
        );
        addTearDown(vm.dispose);

        await _pumpStatsPage(tester, vm, size: const Size(390, 844));
        expect(tester.takeException(), isNull);

        // Toggle buttons meet accessible touch target and semantic selection.
        final monthlyInk = find
            .ancestor(of: find.text('近12月'), matching: find.byType(InkWell))
            .first;
        final yearlyInk = find
            .ancestor(of: find.text('按年'), matching: find.byType(InkWell))
            .first;
        expect(tester.getSize(monthlyInk).height, greaterThanOrEqualTo(48));
        expect(tester.getSize(yearlyInk).height, greaterThanOrEqualTo(48));

        final monthlySemantics = find.ancestor(
          of: find.text('近12月'),
          matching: find.byWidgetPredicate(
            (w) =>
                w is Semantics &&
                w.properties.button == true &&
                w.properties.selected == true,
          ),
        );
        expect(monthlySemantics, findsOneWidget);

        // Initial readout shows 12-month combined totals.
        expect(find.text('购入与回血'), findsOneWidget);
        expect(find.text('¥4,321.50'), findsWidgets);
        expect(find.text('¥1,234.56'), findsWidgets);

        // Tap the rightmost (current month) column -> selects exact YYYY年M月.
        final chartFinder = find.byKey(
          const ValueKey<String>('stats_trend_chart'),
        );
        expect(chartFinder, findsOneWidget);
        final chartRect = tester.getRect(chartFinder);
        final slotWidth = chartRect.width / 12;
        final latestCenter = Offset(
          chartRect.left + slotWidth * 11.5,
          chartRect.center.dy,
        );
        await tester.tapAt(latestCenter);
        await tester.pumpAndSettle();

        expect(find.text(currentMonthLabel), findsOneWidget);
        expect(find.text('¥4,321.50'), findsWidgets);
        expect(find.text('¥0'), findsWidgets);

        // Per-bucket semantics provides exact data for screen readers.
        expect(
          find.bySemanticsLabel(
            RegExp('$twoMonthsAgoLabel，购入 ¥0，回血 ¥1,234\\.56'),
          ),
          findsOneWidget,
        );

        // Tapping the same column again cancels selection.
        await tester.tapAt(latestCenter);
        await tester.pumpAndSettle();
        expect(find.text('购入与回血'), findsOneWidget);

        // Horizontal drag across bars selects the month under the pointer.
        final startOffset = Offset(
          chartRect.left + slotWidth * 11.5,
          chartRect.center.dy,
        );
        final targetOffset = Offset(
          chartRect.left + slotWidth * 9.5,
          chartRect.center.dy,
        );
        await tester.timedDragFrom(
          startOffset,
          targetOffset - startOffset,
          const Duration(milliseconds: 220),
        );
        await tester.pumpAndSettle();
        expect(find.text(twoMonthsAgoLabel), findsOneWidget);
        expect(find.text('¥1,234.56'), findsWidgets);

        // Switching to 按年 resets selection cleanly.
        await tester.tap(find.text('按年'));
        await tester.pumpAndSettle();
        expect(find.text(twoMonthsAgoLabel), findsNothing);
        expect(find.text('购入与回血'), findsOneWidget);

        // Every year is also available as a full-width, accessible row.
        await tester.tap(find.text('购入与回血'));
        await tester.pumpAndSettle();
        expect(find.text('年度明细'), findsOneWidget);
        final year = find.text('${now.year}年');
        final pickerRow = find
            .ancestor(of: year, matching: find.byType(InkWell))
            .first;
        expect(tester.getSize(pickerRow).height, greaterThanOrEqualTo(48));
        await tester.tap(pickerRow);
        await tester.pumpAndSettle();
        expect(year, findsOneWidget);
        expect(find.text('年度明细'), findsNothing);
        await tester.tap(year);
        await tester.pumpAndSettle();
        expect(find.text('购入与回血'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'older purchases and a retirement-only year remain selectable beyond the last six years',
      (tester) async {
        final year = DateTime.now().year;
        final vm = _FakeStatsViewModel(
          items: [
            for (var i = 0; i < 6; i++)
              AssetItem(
                id: 'item$i',
                name: '书 $i',
                brand: '',
                category: '书',
                price: 100,
                purchaseDate: '${year - i}-01-01',
                status: ItemStatus.active,
                room: '',
                container: '',
              ),
            const AssetItem(
              id: 'old',
              name: '古董',
              brand: '',
              category: '藏品',
              price: 912.56,
              purchaseDate: '1995-07-01',
              status: ItemStatus.retired,
              retiredDate: '1997-05-10',
              recovered: 211.11,
              room: '',
              container: '',
            ),
          ],
        );
        addTearDown(vm.dispose);
        await _pumpStatsPage(tester, vm, size: const Size(420, 915));
        await tester.tap(find.text('按年'));
        await tester.pumpAndSettle();
        expect(find.text('${year - 5}–$year 年合计'), findsOneWidget);
        expect(find.text('¥600'), findsWidgets);
        for (final pair in [('1997年', '¥211.11'), ('1995年', '¥912.56')]) {
          await tester.tap(find.text('购入与回血'));
          await tester.pumpAndSettle();
          final scroll = find
              .descendant(
                of: find.byType(BottomSheet),
                matching: find.byType(Scrollable),
              )
              .first;
          final target = find.text(pair.$1);
          await tester.scrollUntilVisible(target, 175, scrollable: scroll);
          await tester.pumpAndSettle();
          await tester.tap(target);
          await tester.pumpAndSettle();
          expect(find.text('年度明细'), findsNothing);
          expect(target, findsOneWidget);
          final row = find
              .ancestor(of: find.text('购入'), matching: find.byType(Wrap))
              .first;
          expect(
            find.descendant(of: row, matching: find.text(pair.$2)),
            findsOneWidget,
          );
          if (pair.$1 == '1995年') {
            final chart = find.byKey(
              const ValueKey<String>('stats_trend_chart'),
            );
            final original = tester.getRect(chart);
            for (final cell in [
              (1, '1997年'),
              (2, '${year - 5}年'),
              (0, '1995年'),
            ]) {
              await tester.tapAt(
                Offset(
                  original.left + original.width * (cell.$1 + .5) / 6,
                  original.center.dy,
                ),
              );
              await tester.pumpAndSettle();
              expect(find.text(cell.$2), findsOneWidget);
              expect(tester.getRect(chart).top, closeTo(original.top, .1));
            }
          }
          await tester.tap(target);
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('selecting a month does not move the chart under a finger', (
      t,
    ) async {
      final now = DateTime.now();
      final vm = _FakeStatsViewModel(
        items: [
          AssetItem(
            id: 'cam',
            name: '相机',
            brand: '',
            category: '摄影',
            price: 18234.56,
            purchaseDate: _monthDate(now, 3),
            status: ItemStatus.retired,
            retiredDate: _monthDate(now, 1),
            recovered: 10678.90,
            room: '',
            container: '',
          ),
        ],
      );
      addTearDown(vm.dispose);
      for (final scale in [1.0, 1.2, 1.45, 2.0]) {
        await _pumpStatsPage(
          t,
          vm,
          size: const Size(360, 1120),
          textScale: scale,
        );
        final chart = find.byKey(const ValueKey<String>('stats_trend_chart'));
        final original = t.getRect(chart);
        final toggle = t.getRect(find.text('按年'));
        for (final index in [6, 8, 10, 11, 11]) {
          await t.tapAt(
            Offset(
              original.left + original.width * (index + .5) / 12,
              original.center.dy,
            ),
          );
          await t.pumpAndSettle();
          expect(t.takeException(), isNull);
          expect(
            t.getRect(chart).top,
            closeTo(original.top, .1),
            reason: 'font $scale, month $index',
          );
          expect(t.getRect(find.text('按年')).top, closeTo(toggle.top, .1));
        }
        expect(find.text('购入与回血'), findsOneWidget);
      }
    });

    testWidgets('enabling in-app privacy closes an open detail sheet', (
      t,
    ) async {
      final vm = _FakeStatsViewModel(
        items: [
          AssetItem(
            id: 'cam',
            name: '相机',
            brand: '',
            category: '摄影',
            price: 3123.89,
            purchaseDate: _monthDate(DateTime.now(), 2),
            status: ItemStatus.active,
            room: '',
            container: '',
          ),
        ],
      );
      addTearDown(vm.dispose);
      await _pumpStatsPage(t, vm);
      await t.tap(find.text('购入与回血'));
      await t.tap(find.text('购入与回血'), warnIfMissed: false);
      await t.pumpAndSettle();
      expect(find.text('月度明细'), findsOneWidget);
      expect(find.text('¥3,123.89'), findsWidgets);
      vm.togglePrivacy();
      await t.pumpAndSettle();
      expect(find.text('月度明细'), findsNothing);
      expect(find.text('¥3,123.89'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('stats_trend_chart')),
        findsNothing,
      );
      expect(t.takeException(), isNull);
    });
    testWidgets('shows empty trend state when there are no records', (
      tester,
    ) async {
      final vm = _FakeStatsViewModel();
      addTearDown(vm.dispose);

      await _pumpStatsPage(tester, vm, size: const Size(360, 780));
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey<String>('stats_trend_chart')),
        findsNothing,
      );
      expect(find.text('近12个月暂无购入或回血记录'), findsOneWidget);

      await tester.tap(find.text('按年'));
      await tester.pumpAndSettle();
      expect(find.text('暂无购入或回血记录'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('StatsPage categories, rankings, alerts, and narrow 2x resilience', () {
    testWidgets(
      'lists all categories without fake zero-investment bars and protects currency from long names',
      (tester) async {
        final now = DateTime.now();
        final today = _isoDate(now);
        const longCat = '超长自定义生活美学与户外露营装备分类名称测试';
        final vm = _FakeStatsViewModel(
          items: [
            AssetItem(
              id: 'c1',
              name: '电脑',
              brand: '',
              category: '数码',
              price: 12000,
              purchaseDate: today,
              status: ItemStatus.active,
              room: '书房',
              container: '',
            ),
            AssetItem(
              id: 'c2',
              name: '镜头',
              brand: '',
              category: '摄影',
              price: 6000,
              purchaseDate: today,
              status: ItemStatus.active,
              room: '书房',
              container: '',
            ),
            AssetItem(
              id: 'c3',
              name: '咖啡机',
              brand: '',
              category: '家居',
              price: 3000,
              purchaseDate: today,
              status: ItemStatus.active,
              room: '厨房',
              container: '',
            ),
            AssetItem(
              id: 'c4',
              name: '手表',
              brand: '',
              category: '穿戴',
              price: 2000,
              purchaseDate: today,
              status: ItemStatus.active,
              room: '卧室',
              container: '',
            ),
            AssetItem(
              id: 'c5',
              name: '水杯',
              brand: '',
              category: '生活',
              price: 500,
              purchaseDate: today,
              status: ItemStatus.active,
              room: '客厅',
              container: '',
            ),
            AssetItem(
              id: 'c6',
              name: '帐篷',
              brand: '',
              category: longCat,
              price: 12345.67,
              purchaseDate: today,
              status: ItemStatus.active,
              room: '储物间',
              container: '',
            ),
            AssetItem(
              id: 'c7',
              name: '赠品帆布袋',
              brand: '',
              category: '免费赠品',
              price: 0,
              purchaseDate: today,
              status: ItemStatus.active,
              room: '玄关',
              container: '',
            ),
          ],
        );
        addTearDown(vm.dispose);

        await _pumpStatsPage(
          tester,
          vm,
          size: const Size(320, 800),
          textScale: 2.0,
        );
        expect(tester.takeException(), isNull);

        final scrollable = find.byType(Scrollable).first;
        // Categories are ordered by total investment descending.
        for (final cat in [longCat, '数码', '摄影', '家居', '穿戴', '生活', '免费赠品']) {
          await tester.scrollUntilVisible(
            find.text(cat),
            180,
            scrollable: scrollable,
          );
          expect(find.text(cat), findsOneWidget);
          if (cat == longCat) {
            expect(find.text('¥12,345.67'), findsOneWidget);
            expect(
              tester.getRect(find.text('¥12,345.67')).right,
              lessThanOrEqualTo(320),
            );
          } else if (cat == '数码') {
            expect(
              find.byKey(const ValueKey<String>('category_bar_fill_数码')),
              findsOneWidget,
            );
          } else if (cat == '免费赠品') {
            expect(
              find.byKey(const ValueKey<String>('category_bar_fill_免费赠品')),
              findsNothing,
            );
          }
        }
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('draws no fake category bars when total investment is zero', (
      tester,
    ) async {
      final today = _isoDate(DateTime.now());
      final vm = _FakeStatsViewModel(
        items: [
          AssetItem(
            id: 'g1',
            name: '朋友赠送音箱',
            brand: '',
            category: '数码',
            price: 0,
            purchaseDate: today,
            status: ItemStatus.active,
            room: '客厅',
            container: '',
          ),
        ],
      );
      addTearDown(vm.dispose);

      await _pumpStatsPage(tester, vm, size: const Size(360, 780));
      expect(tester.takeException(), isNull);
      expect(find.text('数码'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('category_bar_fill_数码')),
        findsNothing,
      );
    });

    testWidgets(
      'handles extreme item names, neutral copy, and alerts without overflow at 320dp 2x',
      (tester) async {
        final now = DateTime.now();
        final vm = _FakeStatsViewModel(
          items: [
            AssetItem(
              id: 'long_high',
              name: '超长名称高单价桌面工作站显示器校准套装专业版特别限定款二〇二六',
              brand: '',
              category: '数码',
              price: 25680.5,
              purchaseDate: _isoDate(now.subtract(const Duration(days: 2))),
              status: ItemStatus.active,
              room: '书房',
              container: '',
            ),
            AssetItem(
              id: 'long_low',
              name: '陪伴超过一年的经典机械键盘极长自定义备注名称验证不溢出',
              brand: '',
              category: '数码',
              price: 299,
              purchaseDate: _isoDate(now.subtract(const Duration(days: 420))),
              status: ItemStatus.active,
              room: '书房',
              container: '',
            ),
            AssetItem(
              id: 'idle_alert',
              name: '闲置且即将过保并需更换滤芯的空气净化器',
              brand: '',
              category: '家居',
              price: 1599,
              purchaseDate: _isoDate(now.subtract(const Duration(days: 180))),
              status: ItemStatus.idle,
              room: '客厅',
              container: '',
              warrantyEnd: _isoDate(now.add(const Duration(days: 15))),
              maintenanceDays: 90,
              lastMaintainedDate: _isoDate(
                now.subtract(const Duration(days: 92)),
              ),
            ),
          ],
        );
        addTearDown(vm.dispose);

        await _pumpStatsPage(
          tester,
          vm,
          size: const Size(320, 666),
          textScale: 2.0,
        );
        expect(tester.takeException(), isNull);

        final scrollable = find.byType(Scrollable).first;
        await tester.scrollUntilVisible(
          find.text('日均较高'),
          240,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();
        expect(find.text('日均较高'), findsOneWidget);
        expect(find.textContaining('多用或趁早出闲置'), findsNothing);
        expect(find.textContaining('回本压力榜'), findsNothing);

        await tester.scrollUntilVisible(
          find.text('陪伴里程碑'),
          240,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();
        expect(find.text('陪伴里程碑'), findsOneWidget);

        await tester.scrollUntilVisible(
          find.text('闲置、保修与保养提醒'),
          240,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();
        expect(find.text('闲置、保修与保养提醒'), findsOneWidget);
        expect(find.textContaining('保养 / 耗材已逾期 2 天'), findsOneWidget);
        expect(find.textContaining('保修剩余 15 天'), findsOneWidget);
        expect(find.textContaining('闲置中'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('StatsPage privacy mode', () {
    testWidgets(
      'hides amounts, trend bars, category value order/bars, and daily-cost rankings while keeping useful non-sensitive info',
      (tester) async {
        final now = DateTime.now();
        final vm = _FakeStatsViewModel(
          privacyMode: true,
          items: [
            AssetItem(
              id: 'exp_cat',
              name: '旗舰中画幅相机',
              brand: '',
              category: '高端摄影',
              price: 52000,
              purchaseDate: _monthDate(now, 0),
              status: ItemStatus.active,
              room: '书房',
              container: '',
            ),
            AssetItem(
              id: 'cheap_1',
              name: '日常工具一',
              brand: '',
              category: '日常物件',
              price: 120,
              purchaseDate: _isoDate(now.subtract(const Duration(days: 150))),
              status: ItemStatus.active,
              room: '书房',
              container: '',
            ),
            AssetItem(
              id: 'cheap_2',
              name: '日常工具二',
              brand: '',
              category: '日常物件',
              price: 80,
              purchaseDate: _isoDate(now.subtract(const Duration(days: 400))),
              status: ItemStatus.active,
              room: '书房',
              container: '',
            ),
            AssetItem(
              id: 'cheap_3',
              name: '闲置日常工具三',
              brand: '',
              category: '日常物件',
              price: 50,
              purchaseDate: _isoDate(now.subtract(const Duration(days: 60))),
              status: ItemStatus.idle,
              room: '客厅',
              container: '',
            ),
          ],
        );
        addTearDown(vm.dispose);

        await _pumpStatsPage(
          tester,
          vm,
          size: const Size(320, 666),
          textScale: 2.0,
        );
        expect(tester.takeException(), isNull);

        // Overview amounts masked; raw monetary amounts absent everywhere.
        expect(find.text('¥ ••••'), findsNWidgets(2));
        expect(find.textContaining('52,000'), findsNothing);
        expect(find.textContaining('52000'), findsNothing);

        // Trend bar chart is hidden, replaced with non-sensitive counts.
        final scrollable = find.byType(Scrollable).first;
        await tester.scrollUntilVisible(
          find.textContaining('新增购入'),
          160,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('stats_trend_chart')),
          findsNothing,
        );
        expect(find.textContaining('新增购入'), findsOneWidget);
        expect(find.textContaining('52,000'), findsNothing);

        // Category breakdown sorts by item count (3 > 1), not value, with no fill bars.
        await tester.scrollUntilVisible(
          find.text('高端摄影'),
          180,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();
        expect(find.text('日常物件'), findsOneWidget);
        expect(find.text('高端摄影'), findsOneWidget);
        expect(find.text('3 件'), findsOneWidget);
        expect(find.text('1 件'), findsOneWidget);
        expect(
          tester.getRect(find.text('日常物件')).top,
          lessThan(tester.getRect(find.text('高端摄影')).top),
        );
        expect(
          find.byKey(const ValueKey<String>('category_bar_fill_高端摄影')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('category_bar_fill_日常物件')),
          findsNothing,
        );
        expect(find.textContaining('%'), findsNothing);

        // Daily-cost rankings are hidden; non-sensitive longest-held list is shown.
        await tester.scrollUntilVisible(
          find.text('长期陪伴'),
          180,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();
        expect(find.text('低成本长伴'), findsNothing);
        expect(find.text('日均较高'), findsNothing);
        expect(find.text('长期陪伴'), findsOneWidget);

        // Cost milestone (< ¥1/day) is hidden; duration milestones & alerts remain.
        await tester.scrollUntilVisible(
          find.text('陪伴里程碑'),
          180,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('日均已低于'), findsNothing);
        await tester.scrollUntilVisible(
          find.textContaining('已满一周年'),
          160,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('已满一周年'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.textContaining('百日相伴达成'),
          160,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('百日相伴达成'), findsOneWidget);

        await tester.scrollUntilVisible(
          find.text('闲置、保修与保养提醒'),
          180,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();
        expect(find.text('闲置、保修与保养提醒'), findsOneWidget);
        expect(find.textContaining('闲置中'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
