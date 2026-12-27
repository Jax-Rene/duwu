import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:duwu_app/data/services/server_bind_policy.dart';
import 'package:duwu_app/domain/models/item.dart';
import 'package:duwu_app/ui/core/formatters.dart';
import 'package:duwu_app/ui/core/theme.dart';
import 'package:duwu_app/ui/core/widgets.dart';
import 'package:duwu_app/ui/features/app_view_model.dart';
import 'package:duwu_app/ui/features/items/item_catalog.dart';

class _FakeAppViewModel extends ChangeNotifier implements AppViewModel {
  _FakeAppViewModel({
    this.gridLayout = true,
    this.privacyMode = false,
  });

  @override
  bool gridLayout;
  @override
  bool privacyMode;
  @override
  final ServerConfig serverConfig = const ServerConfig();

  @override
  void toggleLayout() {
    gridLayout = !gridLayout;
    notifyListeners();
  }

  @override
  void togglePrivacy() {
    privacyMode = !privacyMode;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

AssetItem _makeItem({
  required String id,
  required String name,
  String category = '数码',
  double price = 1000,
  String? purchaseDate,
  ItemStatus status = ItemStatus.active,
  String room = '书房',
  String container = '桌面',
  String imageUrl = '',
  bool hidden = false,
}) {
  return AssetItem(
    id: id,
    name: name,
    brand: '测试品牌',
    category: category,
    price: price,
    purchaseDate:
        purchaseDate ??
        formatTodayIso(DateTime.now().subtract(const Duration(days: 100))),
    status: status,
    room: room,
    container: container,
    imageUrl: imageUrl,
    hidden: hidden,
  );
}

Future<void> _pumpCatalog(
  WidgetTester tester, {
  required AppViewModel vm,
  required List<AssetItem> items,
  required ValueChanged<String> onOpen,
  double width = 390,
  double height = 900,
  double bottomPadding = 120,
  TextScaler textScaler = TextScaler.noScaling,
  bool dark = false,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    MaterialApp(
      theme: DuwuTheme.build(dark),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: textScaler),
          child: Scaffold(
            body: ListenableBuilder(
              listenable: vm,
              builder: (context, _) => CustomScrollView(
                slivers: [
                  ItemCatalog(
                    vm: vm,
                    items: items,
                    onOpen: onOpen,
                    bottomPadding: bottomPadding,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  group('catalogColumns', () {
    test('maps normal text widths to expected column breakpoints', () {
      const normal = TextScaler.noScaling;

      expect(catalogColumns(double.nan, normal), 1);
      expect(catalogColumns(0, normal), 1);
      expect(catalogColumns(240, normal), 1);
      expect(catalogColumns(319.9, normal), 1);

      expect(catalogColumns(320, normal), 2);
      expect(catalogColumns(390, normal), 2);
      expect(catalogColumns(499, normal), 2);

      expect(catalogColumns(500, normal), 3);
      expect(catalogColumns(599, normal), 3);

      // Foldable inner screens and iPad portrait widths must all be 4 columns.
      for (final w in const [
        600.0,
        673.0,
        720.0,
        768.0,
        834.0,
        852.0,
        912.0,
        980.0,
        999.0,
      ]) {
        expect(catalogColumns(w, normal), 4, reason: 'width $w should be 4');
      }

      expect(catalogColumns(1000, normal), 5);
      expect(catalogColumns(1199, normal), 5);

      expect(catalogColumns(1200, normal), 6);
      expect(catalogColumns(1600, normal), 6);
      expect(catalogColumns(double.infinity, normal), 6);
    });

    test(
      'steps down density under large text scales without exceeding normal',
      () {
        expect(catalogColumns(390, const TextScaler.linear(0.85)), 2);
        expect(catalogColumns(673, const TextScaler.linear(0.85)), 4);

        expect(catalogColumns(390, const TextScaler.linear(2.0)), 1);
        expect(catalogColumns(600, const TextScaler.linear(1.6)), lessThan(4));
        expect(catalogColumns(673, const TextScaler.linear(2.0)), lessThan(4));
        expect(catalogColumns(768, const TextScaler.linear(2.0)), lessThan(4));
        expect(catalogColumns(600, const TextScaler.linear(3.0)), 1);
      },
    );
  });

  group('ItemCatalog grid masonry mode', () {
    testWidgets('uses 2 columns on phone and 4 columns on 600/673/768 widths', (
      tester,
    ) async {
      final vm = _FakeAppViewModel(gridLayout: true);
      final items = List.generate(
        8,
        (i) => _makeItem(id: 'id-$i', name: '物件 $i'),
      );

      await _pumpCatalog(
        tester,
        vm: vm,
        items: items,
        onOpen: (_) {},
        width: 390,
      );
      final phoneCards = tester.widgetList<HairlineCard>(
        find.byType(HairlineCard),
      );
      expect(phoneCards, isNotEmpty);
      final phoneXs = {
        for (var i = 0; i < 4; i++)
          tester.getTopLeft(find.text('物件 $i')).dx.round(),
      };
      expect(phoneXs.length, 2);

      for (final width in const [600.0, 673.0, 768.0]) {
        await _pumpCatalog(
          tester,
          vm: vm,
          items: items,
          onOpen: (_) {},
          width: width,
        );
        expect(find.byType(SliverMasonryGrid), findsOneWidget);
        final rowXs = {
          for (var i = 0; i < 4; i++)
            tester.getTopLeft(find.byType(HairlineCard).at(i)).dx.round(),
        };
        expect(rowXs.length, 4, reason: 'width $width should place 4 columns');
      }
    });

    testWidgets(
      'compresses horizontal margin at 600px and keeps 20px at 673px',
      (tester) async {
        final vm = _FakeAppViewModel(gridLayout: true);
        final items = List.generate(
          4,
          (i) => _makeItem(id: 'id-$i', name: '测试物件 $i'),
        );

        await _pumpCatalog(
          tester,
          vm: vm,
          items: items,
          onOpen: (_) {},
          width: 600,
        );
        final pad600 = tester.widget<SliverPadding>(find.byType(SliverPadding));
        expect(pad600.padding, const EdgeInsets.fromLTRB(12, 0, 12, 120));

        await _pumpCatalog(
          tester,
          vm: vm,
          items: items,
          onOpen: (_) {},
          width: 673,
        );
        final pad673 = tester.widget<SliverPadding>(find.byType(SliverPadding));
        expect(pad673.padding, const EdgeInsets.fromLTRB(20, 0, 20, 120));
      },
    );

    testWidgets(
      'varies card height naturally with photo vs no-photo aspect ratio and uses BoxFit.contain',
      (tester) async {
        final vm = _FakeAppViewModel(gridLayout: true);
        final items = [
          _makeItem(
            id: 'with-photo',
            name: '带图相机',
            category: '摄影',
            imageUrl: 'asset:assets/samples/camera_360.jpg',
          ),
          _makeItem(id: 'no-photo', name: '无图椅子', category: '家居', imageUrl: ''),
        ];

        await _pumpCatalog(
          tester,
          vm: vm,
          items: items,
          onOpen: (_) {},
          width: 390,
        );

        final stages = tester
            .widgetList<ProductPhotoStage>(find.byType(ProductPhotoStage))
            .toList();
        expect(stages.length, 2);
        expect(stages[0].fit, BoxFit.contain);
        expect(stages[0].category, '摄影');
        expect(stages[1].fit, BoxFit.contain);
        expect(stages[1].category, '家居');

        final photoCardRect = tester.getRect(find.byType(HairlineCard).at(0));
        final noPhotoCardRect = tester.getRect(find.byType(HairlineCard).at(1));
        expect(photoCardRect.height, greaterThan(noPhotoCardRect.height));
      },
    );

    testWidgets('lazily builds grid cards and reports exact item id on tap', (
      tester,
    ) async {
      final vm = _FakeAppViewModel(gridLayout: true);
      final opened = <String>[];
      final items = List.generate(
        120,
        (i) => _makeItem(id: 'grid-item-$i', name: '网格物件 #$i'),
      );

      await _pumpCatalog(
        tester,
        vm: vm,
        items: items,
        onOpen: opened.add,
        width: 673,
      );

      expect(find.text('网格物件 #0'), findsOneWidget);
      expect(find.text('网格物件 #119'), findsNothing);

      await tester.tap(find.text('网格物件 #2'));
      await tester.pump();
      expect(opened, ['grid-item-2']);

      await tester.scrollUntilVisible(
        find.text('网格物件 #119'),
        500,
        scrollable: find.byType(Scrollable),
      );
      expect(find.text('网格物件 #119'), findsOneWidget);

      await tester.tap(find.text('网格物件 #119'));
      await tester.pump();
      expect(opened, ['grid-item-2', 'grid-item-119']);
    });
  });

  group('ItemCatalog badges, semantics, privacy, and resilience', () {
    testWidgets(
      'shows non-overlapping hidden badge, preserves semantics, and obeys privacyMode in grid and list',
      (tester) async {
        final vm = _FakeAppViewModel(gridLayout: true, privacyMode: false);
        final hiddenItem = _makeItem(
          id: 'hidden-1',
          name: '私密收藏相机',
          category: '摄影',
          price: 12000,
          status: ItemStatus.idle,
          room: '卧室',
          container: '防潮箱',
          hidden: true,
        );
        final normalItem = _makeItem(
          id: 'visible-1',
          name: '普通水杯',
          category: '生活',
          price: 200,
          hidden: false,
        );
        final expectedDaily =
            '${formatMoney(hiddenItem.dailyCost(), decimals: hiddenItem.dailyCost() < 10 ? 2 : 1)}/天';

        // Grid mode
        await _pumpCatalog(
          tester,
          vm: vm,
          items: [hiddenItem, normalItem],
          onOpen: (_) {},
          width: 600,
        );

        expect(find.text('已隐藏'), findsOneWidget);
        expect(find.bySemanticsLabel(RegExp('已隐藏')), findsOneWidget);
        expect(find.bySemanticsLabel(RegExp('需要关注：闲置')), findsOneWidget);
        expect(find.text(expectedDaily), findsOneWidget);

        final gridPhotoRect = tester.getRect(
          find.byType(ProductPhotoStage).first,
        );
        final gridBadgeRect = tester.getRect(find.text('已隐藏'));
        final gridTitleRect = tester.getRect(find.text('私密收藏相机'));
        expect(gridBadgeRect.top, greaterThanOrEqualTo(gridPhotoRect.bottom));
        expect(gridTitleRect.top, greaterThanOrEqualTo(gridBadgeRect.bottom));

        // Enable privacy mode in grid
        vm.togglePrivacy();
        await tester.pump();
        expect(find.text('¥ ••••/天'), findsNWidgets(2));
        expect(find.text(expectedDaily), findsNothing);

        // Switch to list mode (still privacy on)
        vm.toggleLayout();
        await tester.pump();
        expect(find.byType(SliverList), findsOneWidget);
        expect(find.text('已隐藏'), findsOneWidget);
        expect(find.bySemanticsLabel(RegExp('已隐藏')), findsOneWidget);
        expect(find.bySemanticsLabel(RegExp('需要关注：闲置')), findsOneWidget);
        expect(find.text('卧室 · 防潮箱'), findsOneWidget);
        expect(find.text('¥ ••••/天'), findsNWidgets(2));

        final listPhotoRect = tester.getRect(
          find.byType(ProductPhotoStage).first,
        );
        final listBadgeRect = tester.getRect(find.text('已隐藏'));
        final listTitleRect = tester.getRect(find.text('私密收藏相机'));
        expect(listBadgeRect.left, greaterThanOrEqualTo(listPhotoRect.right));
        expect(listBadgeRect.top, greaterThanOrEqualTo(listTitleRect.bottom));

        // Disable privacy mode in list
        vm.togglePrivacy();
        await tester.pump();
        expect(find.text(expectedDaily), findsOneWidget);
      },
    );

    testWidgets(
      'keeps daily cost single-line and avoids overflow under large text and dark mode',
      (tester) async {
        final vm = _FakeAppViewModel(gridLayout: true);
        final items = [
          _makeItem(
            id: 'expensive',
            name: '超长名称的旗舰级全画幅微单相机与大三元镜头套装',
            price: 999999,
            purchaseDate: formatTodayIso(),
            room: '客厅收纳柜顶部',
            container: '定制防潮铝合金箱',
            status: ItemStatus.idle,
            hidden: true,
          ),
          _makeItem(
            id: 'second',
            name: '人体工学办公椅',
            price: 4500,
            category: '家居',
            imageUrl: 'asset:assets/samples/chair_360.jpg',
          ),
        ];

        final expensiveDaily =
            '${formatMoney(items[0].dailyCost(), decimals: 1)}/天';

        // Tight 600px 4-col in dark mode
        await _pumpCatalog(
          tester,
          vm: vm,
          items: items,
          onOpen: (_) {},
          width: 600,
          dark: true,
        );
        final moneyWidgetGrid = tester.widget<Text>(find.text(expensiveDaily));
        expect(moneyWidgetGrid.maxLines, 1);
        expect(moneyWidgetGrid.softWrap, isFalse);

        // Large text scale in grid mode
        await _pumpCatalog(
          tester,
          vm: vm,
          items: items,
          onOpen: (_) {},
          width: 320,
          textScaler: const TextScaler.linear(2.0),
          dark: true,
        );
        expect(find.text(expensiveDaily), findsOneWidget);

        // Large text scale & narrow width in list mode (stacked layout)
        vm.toggleLayout();
        await tester.pump();
        final moneyWidgetList = tester.widget<Text>(find.text(expensiveDaily));
        expect(moneyWidgetList.maxLines, 1);
        expect(moneyWidgetList.softWrap, isFalse);
      },
    );
  });

  group('ItemCatalog lazy list mode', () {
    testWidgets('uses SliverList lazily and forwards exact item id on tap', (
      tester,
    ) async {
      final vm = _FakeAppViewModel(gridLayout: false);
      final opened = <String>[];
      final items = List.generate(
        120,
        (i) => _makeItem(
          id: 'list-item-$i',
          name: '列表物件 #$i',
          room: '房间 $i',
          container: i.isEven ? '抽屉 $i' : '',
        ),
      );

      await _pumpCatalog(
        tester,
        vm: vm,
        items: items,
        onOpen: opened.add,
        width: 390,
      );

      expect(find.byType(SliverList), findsOneWidget);
      expect(find.text('列表物件 #0'), findsOneWidget);
      expect(find.text('房间 0 · 抽屉 0'), findsOneWidget);
      expect(find.text('房间 1'), findsOneWidget);
      expect(find.text('列表物件 #119'), findsNothing);

      await tester.tap(find.text('列表物件 #1'));
      await tester.pump();
      expect(opened, ['list-item-1']);

      await tester.scrollUntilVisible(
        find.text('列表物件 #119'),
        600,
        scrollable: find.byType(Scrollable),
      );
      expect(find.text('列表物件 #119'), findsOneWidget);

      await tester.tap(find.text('列表物件 #119'));
      await tester.pump();
      expect(opened, ['list-item-1', 'list-item-119']);
    });
  });
}
