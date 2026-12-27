import 'dart:async';
import 'package:duwu_app/ui/features/items/private_catalog_route.dart';
import 'package:duwu_app/data/repositories/duwu_repository.dart';
import 'package:duwu_app/data/services/api_client.dart';
import 'package:duwu_app/data/services/local_storage.dart';
import 'package:duwu_app/domain/models/item.dart';
import 'package:duwu_app/domain/models/wish.dart';
import 'package:duwu_app/ui/core/theme.dart';
import 'package:duwu_app/ui/features/app_view_model.dart';
import 'package:duwu_app/ui/features/items/items_page.dart';
import 'package:duwu_app/ui/features/items/item_catalog.dart';
import 'package:duwu_app/ui/features/items/item_detail_page.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

AssetItem sample(
  int n, {
  bool hidden = false,
  ItemStatus status = ItemStatus.active,
}) => AssetItem(
  id: 'id$n',
  name: hidden ? '私人物品$n' : '公开物品$n',
  brand: '品牌',
  category: hidden ? '特别收藏' : '数码',
  price: hidden ? 8999 : 50,
  purchaseDate: '2026-02-03',
  status: status,
  room: '书房',
  container: '',
  hidden: hidden,
  note: hidden ? '私有备注' : '',
);

Future<AppViewModel> mountHome(
  WidgetTester tester, {
  double width = 393,
  double height = 850,
  double scale = 1,
  bool dark = false,
  List<AssetItem>? data,
  ValueNotifier<bool>? active,
  ValueNotifier<int>? navigation,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final repo = DuwuRepository(
    storage: _StubStorage(data ?? [sample(1), sample(2, hidden: true)]),
    apiClient: ApiClient(),
  );
  await repo.init();
  final vm = AppViewModel(repository: repo);
  final tab = active ?? ValueNotifier(true);
  final nav = navigation ?? ValueNotifier(0);
  await tester.pumpWidget(
    MaterialApp(
      theme: DuwuTheme.build(dark),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(
        body: ValueListenableBuilder(
          valueListenable: tab,
          builder: (_, isActive, child) => ValueListenableBuilder(
            valueListenable: nav,
            builder: (_, epoch, _) => ItemsPage(
              vm: vm,
              isActiveTab: isActive,
              navigationEpoch: epoch,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return vm;
}

Future<void> tap(WidgetTester tester, Finder target) async {
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> openPanel(WidgetTester tester) => tap(tester, find.text('设置'));
Future<void> closePanel(WidgetTester tester) =>
    tap(tester, find.byTooltip('关闭设置'));
Future<void> preview(WidgetTester tester) async {
  await openPanel(tester);
  await tap(tester, find.text('显示隐藏物品'));
  await closePanel(tester);
}

void main() {
  Future<void> background(WidgetTester tester) async {
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  testWidgets(
    'async completion under privacy cover returns its result without popping the cover',
    (tester) async {
      await mountHome(tester);
      await openPanel(tester);
      await tap(tester, find.text('管理隐藏物品'));
      final owner = tester.element(find.text('私人物品2'));
      final result = showModalBottomSheet<int>(
        context: owner,
        builder: (_) => const Text('保存中'),
      );
      await tester.pumpAndSettle();
      final sheet = tester.element(find.text('保存中'));
      await background(tester);
      finishCatalogRoute(sheet, 42);
      await tester.pumpAndSettle();
      expect(await result, 42);
      expect(find.text('继续操作'), findsOneWidget);
      expect(find.text('私人物品2'), findsNothing);
      await tap(tester, find.text('继续操作'));
      expect(find.text('保存中', skipOffstage: false), findsNothing);
      expect(find.text('私人物品2'), findsOneWidget);
      await background(tester);
      expect(find.text('公开物品1'), findsOneWidget);
    },
  );
  testWidgets(
    'picker cancellation and permission failure do not disable background protection',
    (tester) async {
      await mountHome(tester);
      await openPanel(tester);
      await tap(tester, find.text('管理隐藏物品'));
      final owner = tester.element(find.text('私人物品2'));
      for (final fail in [false, true]) {
        final picked = Completer<String?>();
        final result = withCatalogPicker(owner, () => picked.future);
        await background(tester);
        expect(find.text('继续操作'), findsOneWidget);
        if (fail) {
          final checked = expectLater(result, throwsStateError);
          picked.completeError(StateError('permission'));
          await checked;
        } else {
          picked.complete(null);
          expect(await result, isNull);
        }
        await tester.pumpAndSettle();
        expect(find.text('私人物品2'), findsOneWidget);
      }
      await background(tester);
      expect(find.text('公开物品1'), findsOneWidget);
    },
  );
  test('trimmed category labels also match imported category values', () {
    expect(
      filterCatalogItems(
        [sample(1).copyWith(category: '  数码 ')],
        scope: null,
        category: '数码',
        query: '',
        sortMode: AssetSortMode.newest,
      ),
      hasLength(1),
    );
  });
  testWidgets(
    'private collection and child detail close together on background',
    (tester) async {
      await mountHome(tester);
      await openPanel(tester);
      await tap(tester, find.text('管理隐藏物品'));
      await tap(tester, find.text('私人物品2'));
      await background(tester);
      expect(find.text('公开物品1'), findsOneWidget);
      expect(find.textContaining('私人物品2', skipOffstage: false), findsNothing);
    },
  );

  testWidgets(
    'a system picker keeps private detail mounted and hands back the result',
    (tester) async {
      await mountHome(tester);
      await preview(tester);
      await tap(tester, find.text('私人物品2'));
      final owner = tester.element(find.textContaining('私人物品2').first);
      final picked = Completer<String>();
      final result = withCatalogPicker(owner, () => picked.future);
      await background(tester);
      expect(find.text('继续操作'), findsOneWidget);
      expect(find.textContaining('私人物品2'), findsNothing);
      expect(owner.mounted, isTrue);
      picked.complete('example.png');
      expect(await result, 'example.png');
      await tester.pumpAndSettle();
      expect(find.text('继续操作'), findsNothing);
      expect(find.textContaining('私人物品2'), findsWidgets);
      await background(tester);
      expect(find.text('公开物品1'), findsOneWidget);
    },
  );

  testWidgets(
    'privacy cover consumes back and permits resuming or discarding a sheet',
    (tester) async {
      await mountHome(tester);
      await openPanel(tester);
      await tap(tester, find.text('管理隐藏物品'));
      final owner = tester.element(find.text('私人物品2'));
      unawaited(
        showModalBottomSheet<void>(
          context: owner,
          builder: (_) => const Text('编辑中的物品'),
        ),
      );
      await tester.pumpAndSettle();
      await background(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('继续操作'), findsOneWidget);
      expect(find.text('编辑中的物品'), findsNothing);
      await tap(tester, find.text('继续操作'));
      expect(find.text('编辑中的物品'), findsOneWidget);
      await background(tester);
      await tap(tester, find.text('放弃未保存的内容并返回首页'));
      expect(find.text('公开物品1'), findsOneWidget);
      expect(find.text('编辑中的物品', skipOffstage: false), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('settings can reach last option on short screens', (
    tester,
  ) async {
    await mountHome(tester, width: 760, height: 320);
    await openPanel(tester);
    final manager = find.text('管理隐藏物品');
    await tester.ensureVisible(manager);
    await tester.pumpAndSettle();
    await tap(tester, manager);
    expect(find.textContaining('隐藏在役'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'settings show hidden records temporarily without changing totals, privacy or records',
    (tester) async {
      final vm = await mountHome(tester);
      expect(find.text('私人物品2'), findsNothing);
      expect(vm.totalActiveValue, 50);
      await openPanel(tester);
      await tap(tester, find.text('显示隐藏物品'));
      expect(vm.privacyMode, isFalse);
      await tap(tester, find.text('隐藏金额'));
      expect(vm.privacyMode, isTrue);
      await tap(tester, find.text('列表'));
      expect(vm.gridLayout, isFalse);
      await closePanel(tester);
      expect(find.text('私人物品2'), findsOneWidget);
      expect(find.text('公开物品1'), findsOneWidget);
      expect(find.textContaining('已隐藏'), findsWidgets);
      expect(vm.allItems.single.id, 'id1');
      expect(vm.filteredItems.single.id, 'id1');
      expect(vm.totalActiveValue, 50);
      expect(vm.rawAllItems.last.hidden, isTrue);
      expect(find.textContaining('8,999'), findsNothing);
      await tap(tester, find.text('收起'));
      expect(find.text('私人物品2'), findsNothing);
      expect(vm.privacyMode, isTrue);
      expect(vm.hiddenItems.single.id, 'id2');
    },
  );

  testWidgets(
    'preview queries are isolated from the previous public filters on tab change',
    (tester) async {
      final active = ValueNotifier(true);
      final vm = await mountHome(tester, active: active, width: 834);
      vm.setCategory('数码');
      await tester.pumpAndSettle();
      await preview(tester);
      await tap(tester, find.byTooltip('搜索'));
      await tester.enterText(find.byType(TextField), '私有备注');
      await tester.pumpAndSettle();
      expect(find.text('私人物品2'), findsOneWidget);
      expect(find.text('公开物品1'), findsNothing);
      expect(vm.category, '数码');
      expect(vm.searchQuery, isEmpty);
      active.value = false;
      await tester.pumpAndSettle();
      active.value = true;
      await tester.pumpAndSettle();
      expect(find.text('已显示隐藏物品'), findsNothing);
      expect(find.text('私人物品2'), findsNothing);
      expect(find.text('特别收藏'), findsNothing);
      expect(find.text('公开物品1'), findsOneWidget);
      await tap(tester, find.byTooltip('搜索'));
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
    },
  );

  testWidgets('backgrounding resets the preview even while settings is open', (
    tester,
  ) async {
    await mountHome(tester, width: 768, dark: true);
    await preview(tester);
    expect(find.text('私人物品2'), findsOneWidget);
    await openPanel(tester);
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
      await tester.pump();
    }
    await tester.pumpAndSettle();
    await closePanel(tester);
    expect(find.text('私人物品2'), findsNothing);
    expect(find.text('收起'), findsNothing);
  });

  testWidgets(
    'a retired-only hidden inventory is immediately recoverable from both entry points',
    (tester) async {
      final vm = await mountHome(
        tester,
        data: [sample(7, hidden: true, status: ItemStatus.retired)],
      );
      await preview(tester);
      expect(find.text('私人物品7'), findsOneWidget);
      expect(vm.allItems, isEmpty);
      await tap(tester, find.text('收起'));
      await openPanel(tester);
      await tap(tester, find.text('管理隐藏物品'));
      expect(find.text('私人物品7'), findsOneWidget);
    },
  );

  testWidgets('a public detail stops rendering immediately on a remote hide', (
    tester,
  ) async {
    final vm = await mountHome(tester);
    await tap(tester, find.text('公开物品1'));
    expect(find.text('编辑'), findsOneWidget);
    await vm.toggleHidden('id1');
    await tester.pumpAndSettle();
    expect(find.text('编辑'), findsNothing);
    expect(find.text('公开物品1'), findsNothing);
    expect(find.text('设置'), findsOneWidget);
    await background(tester);
    expect(find.text('公开物品1'), findsNothing);
  });

  testWidgets(
    'a public editor shields an unsaved hidden draft and closes only its detail after save',
    (tester) async {
      final vm = await mountHome(tester, height: 1280);
      await tap(tester, find.text('公开物品1'));
      await tap(tester, find.text('编辑'));
      final toggle = find.byType(Switch).last;
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      await tap(tester, toggle);
      expect(tester.widget<Switch>(toggle).value, isTrue);
      await background(tester);
      expect(find.text('继续操作'), findsOneWidget);
      expect(find.text('公开物品1'), findsNothing);
      await tap(tester, find.text('继续操作'));
      await tap(tester, find.text('保存'));
      expect(vm.findItemById('id1')?.hidden, isTrue);
      expect(find.text('公开物品1'), findsNothing);
      expect(find.text('编辑'), findsNothing);
      expect(find.text('设置'), findsOneWidget);
      await background(tester);
      expect(find.text('公开物品1'), findsNothing);
      await preview(tester);
      await tap(tester, find.text('公开物品1'));
      expect(find.text('编辑'), findsOneWidget);
      await background(tester);
      expect(find.text('公开物品1'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('backgrounding a private detail returns to the public catalog', (
    tester,
  ) async {
    await mountHome(tester);
    await preview(tester);
    await tap(tester, find.text('私人物品2'));
    expect(find.textContaining('私人物品2'), findsWidgets);
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.text('公开物品1'), findsOneWidget);
    expect(find.textContaining('私人物品2'), findsNothing);
    expect(find.text('收起'), findsNothing);
  });
  testWidgets(
    'toggling theme in a phone sheet refreshes the canvas, sorting works in place',
    (tester) async {
      final vm = await mountHome(tester);
      await tester.pumpWidget(
        ListenableBuilder(
          listenable: vm,
          builder: (_, child) => MaterialApp(
            theme: DuwuTheme.build(vm.themeMode == ThemeMode.dark),
            home: Scaffold(body: ItemsPage(vm: vm)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await openPanel(tester);
      await tap(tester, find.text('外观'));
      await tap(tester, find.text('外观'));
      expect(vm.themeMode, ThemeMode.dark);
      expect(
        tester
            .widget<ColoredBox>(
              find.byKey(const Key('catalog_sheet_background')),
            )
            .color,
        DuwuColors.dark.canvas,
      );
      await tap(tester, find.text('排序'));
      final priceSort = find.ancestor(
        of: find.text('总价从高到低'),
        matching: find.byType(CheckedPopupMenuItem<AssetSortMode>),
      );
      await tester.ensureVisible(priceSort);
      await tester.pumpAndSettle();
      await tap(tester, priceSort);
      expect(vm.sortMode, AssetSortMode.priceDesc);
      await closePanel(tester);
    },
  );

  testWidgets(
    'accepted external navigation closes the preview without a pause',
    (tester) async {
      final navigation = ValueNotifier(0);
      await mountHome(tester, width: 840, navigation: navigation);
      await preview(tester);
      expect(find.text('已显示隐藏物品'), findsOneWidget);
      navigation.value++;
      await tester.pumpAndSettle();
      expect(find.text('已显示隐藏物品'), findsNothing);
      expect(find.text('私人物品2'), findsNothing);
    },
  );

  testWidgets(
    'hidden manager fits 2x text on a narrow screen with multiple categories',
    (tester) async {
      await mountHome(
        tester,
        width: 320,
        height: 720,
        scale: 2,
        data: [
          sample(2, hidden: true),
          sample(3, hidden: true).copyWith(category: '数码'),
        ],
      );
      await openPanel(tester);
      final manage = find.text('管理隐藏物品');
      await tester.ensureVisible(manage);
      await tester.pumpAndSettle();
      await tap(tester, manage);
      expect(find.text('隐藏物件'), findsOneWidget);
      expect(find.text('特别收藏'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('narrow large-type settings can scroll and toggle visibility', (
    tester,
  ) async {
    await mountHome(tester, width: 320, height: 620, scale: 2);
    await preview(tester);
    expect(find.text('收起'), findsOneWidget);
  });

  testWidgets(
    'scrolling and changing window widths keeps the lazy catalog usable',
    (tester) async {
      await mountHome(
        tester,
        width: 852,
        data: List.generate(95, (n) => sample(n, hidden: n.isEven)),
      );
      await preview(tester);
      final scroll = find.byType(CustomScrollView).first;
      await tester.drag(scroll, const Offset(0, -1400));
      await tester.pumpAndSettle();
      for (final width in [390.0, 600.0, 760.0, 1024.0, 320.0, 852.0]) {
        tester.view.physicalSize = Size(width, 840);
        await tester.pumpAndSettle();
        expect(find.byType(ItemCatalog), findsOneWidget);
      }
      await tap(tester, find.text('收起'));
      expect(find.textContaining('私人物品'), findsNothing);
    },
  );
  testWidgets(
    'hiding an item from public detail edit button redacts and closes only the detail',
    (tester) async {
      final vm = await mountHome(
        tester,
        height: 2150,
        data: [
          sample(1).copyWith(note: '敏感备注1', serialNumber: 'SN-PUBLIC-1'),
          sample(2, hidden: true),
          sample(3),
        ],
      );
      await tap(tester, find.text('公开物品1'));
      expect(find.byType(ItemDetailPage), findsOneWidget);
      expect(find.text('敏感备注1'), findsOneWidget);
      await tap(tester, find.text('编辑'));
      final hiddenSwitch = find.byType(Switch);
      await tester.ensureVisible(hiddenSwitch);
      await tester.pumpAndSettle();
      await tap(tester, hiddenSwitch);
      await tap(tester, find.text('保存'));
      expect(vm.findItemById('id1')!.hidden, isTrue);
      expect(find.byType(ItemDetailPage), findsNothing);
      expect(find.text('公开物品3'), findsOneWidget);
      expect(find.textContaining('公开物品1', skipOffstage: false), findsNothing);
      expect(find.textContaining('敏感备注1', skipOffstage: false), findsNothing);
      expect(
        find.textContaining('SN-PUBLIC-1', skipOffstage: false),
        findsNothing,
      );
      await background(tester);
      expect(find.text('公开物品3'), findsOneWidget);
      expect(find.textContaining('敏感备注1', skipOffstage: false), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'hiding an item from public detail more menu closes only the detail',
    (tester) async {
      final vm = await mountHome(
        tester,
        height: 2150,
        data: [
          sample(1).copyWith(note: '敏感备注1'),
          sample(3).copyWith(note: '敏感备注3'),
        ],
      );
      await tap(tester, find.text('公开物品1'));
      await tap(tester, find.byIcon(Icons.more_horiz_rounded));
      await tap(tester, find.text('编辑物品信息'));
      final hiddenSwitch = find.byType(Switch);
      await tester.ensureVisible(hiddenSwitch);
      await tester.pumpAndSettle();
      await tap(tester, hiddenSwitch);
      await tap(tester, find.text('保存'));
      expect(vm.findItemById('id1')!.hidden, isTrue);
      expect(find.byType(ItemDetailPage), findsNothing);
      expect(find.text('公开物品3'), findsOneWidget);
      expect(find.textContaining('敏感备注1', skipOffstage: false), findsNothing);

      await tap(tester, find.text('公开物品3'));
      await tap(tester, find.byIcon(Icons.more_horiz_rounded));
      await tap(tester, find.text('隐藏此物品'));
      expect(vm.findItemById('id3')!.hidden, isTrue);
      expect(find.byType(ItemDetailPage), findsNothing);
      expect(find.byType(ItemsPage), findsOneWidget);
      expect(find.textContaining('敏感备注3', skipOffstage: false), findsNothing);
      expect(find.text('已隐藏，可在首页右上角「设置」中打开「显示隐藏物品」'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'non-private detail opened for an already-hidden item never renders sensitive data and closes',
    (tester) async {
      final vm = await mountHome(tester, height: 2150);
      final homeCtx = tester.element(find.text('公开物品1'));
      unawaited(
        Navigator.of(homeCtx).push<void>(
          CupertinoPageRoute<void>(
            builder: (_) => ItemDetailPage(vm: vm, itemId: 'id2'),
          ),
        ),
      );
      await tester.pump();
      expect(find.textContaining('私人物品2', skipOffstage: false), findsNothing);
      expect(find.textContaining('私有备注', skipOffstage: false), findsNothing);
      expect(find.text('编辑', skipOffstage: false), findsNothing);
      await tester.pumpAndSettle();
      expect(find.byType(ItemDetailPage), findsNothing);
      expect(find.text('公开物品1'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'non-private root detail for a hidden item stays redacted without popping root',
    (tester) async {
      final repo = DuwuRepository(
        storage: _StubStorage([sample(2, hidden: true)]),
        apiClient: ApiClient(),
      );
      await repo.init();
      final vm = AppViewModel(repository: repo);
      await tester.pumpWidget(
        MaterialApp(
          theme: DuwuTheme.build(false),
          home: ItemDetailPage(vm: vm, itemId: 'id2'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ItemDetailPage), findsOneWidget);
      expect(find.textContaining('私人物品2', skipOffstage: false), findsNothing);
      expect(find.textContaining('私有备注', skipOffstage: false), findsNothing);
      expect(find.text('编辑', skipOffstage: false), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'sync hiding an item closes an unobstructed non-private detail and waits behind modals',
    (tester) async {
      final vm = await mountHome(
        tester,
        height: 2150,
        data: [
          sample(1).copyWith(note: '同步敏感备注1'),
          sample(3).copyWith(note: '同步敏感备注3'),
        ],
      );

      await tap(tester, find.text('公开物品1'));
      await vm.saveItem(vm.findItemById('id1')!.copyWith(hidden: true));
      await tester.pump();
      expect(find.textContaining('同步敏感备注1', skipOffstage: false), findsNothing);
      await tester.pumpAndSettle();
      expect(find.byType(ItemDetailPage), findsNothing);
      expect(find.text('公开物品3'), findsOneWidget);

      await tap(tester, find.text('公开物品3'));
      final detailOwner = tester.element(find.text('同步敏感备注3'));
      final sheetResult = showModalBottomSheet<int>(
        context: detailOwner,
        builder: (_) => const Text('保存中弹层'),
      );
      await tester.pumpAndSettle();
      final sheetContext = tester.element(find.text('保存中弹层'));
      unawaited(
        showDialog<void>(
          context: sheetContext,
          builder: (_) => const AlertDialog(content: Text('确认弹窗')),
        ),
      );
      await tester.pumpAndSettle();

      await vm.saveItem(vm.findItemById('id3')!.copyWith(hidden: true));
      await tester.pump();
      expect(find.textContaining('同步敏感备注3', skipOffstage: false), findsNothing);
      expect(find.textContaining('公开物品3', skipOffstage: false), findsNothing);
      expect(find.text('确认弹窗'), findsOneWidget);
      expect(find.text('保存中弹层'), findsOneWidget);
      expect(find.byType(ItemDetailPage), findsOneWidget);

      Navigator.of(tester.element(find.text('确认弹窗'))).pop();
      await tester.pumpAndSettle();
      expect(find.text('确认弹窗'), findsNothing);
      expect(find.text('保存中弹层'), findsOneWidget);
      expect(find.byType(ItemDetailPage), findsOneWidget);
      expect(find.textContaining('同步敏感备注3', skipOffstage: false), findsNothing);

      finishCatalogRoute(sheetContext, 99);
      await tester.pumpAndSettle();
      expect(await sheetResult, 99);
      expect(find.text('保存中弹层', skipOffstage: false), findsNothing);
      expect(find.byType(ItemDetailPage), findsNothing);
      expect(find.byType(ItemsPage), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'private preview and hidden manager details keep editing and background protection',
    (tester) async {
      final vm = await mountHome(tester, height: 2150);

      await preview(tester);
      await tap(tester, find.text('私人物品2'));
      await tap(tester, find.text('编辑'));
      final previewNameField = find.widgetWithText(TextField, '私人物品2');
      await tester.ensureVisible(previewNameField);
      await tester.pumpAndSettle();
      await tester.enterText(previewNameField, '私人物品2改');
      await tester.pumpAndSettle();
      await tap(tester, find.text('保存'));
      expect(find.byType(ItemDetailPage), findsOneWidget);
      expect(find.text('私人物品2改'), findsOneWidget);
      expect(find.text('私有备注'), findsOneWidget);
      expect(vm.findItemById('id2')!.hidden, isTrue);
      await background(tester);
      expect(find.byType(ItemDetailPage), findsNothing);
      expect(find.text('公开物品1'), findsOneWidget);
      expect(find.textContaining('私人物品2', skipOffstage: false), findsNothing);

      await openPanel(tester);
      await tap(tester, find.text('管理隐藏物品'));
      await tap(tester, find.text('私人物品2改'));
      await tap(tester, find.byIcon(Icons.more_horiz_rounded));
      await tap(tester, find.text('编辑物品信息'));
      final managerNameField = find.widgetWithText(TextField, '私人物品2改');
      await tester.ensureVisible(managerNameField);
      await tester.pumpAndSettle();
      await tester.enterText(managerNameField, '私人物品2再改');
      await tester.pumpAndSettle();
      await tap(tester, find.text('保存'));
      expect(find.byType(ItemDetailPage), findsOneWidget);
      expect(find.text('私人物品2再改'), findsOneWidget);
      expect(vm.findItemById('id2')!.hidden, isTrue);
      await background(tester);
      expect(find.byType(ItemDetailPage), findsNothing);
      expect(find.text('公开物品1'), findsOneWidget);
      expect(find.textContaining('私人物品2', skipOffstage: false), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}

class _StubStorage extends LocalStorageService {
  _StubStorage(this.items);
  final List<AssetItem> items;
  @override
  Future<DuwuSnapshot> loadSnapshot() async => DuwuSnapshot(
    items: items,
    wishes: [],
    archivedWishes: [],
    savedAmount: 0,
    resistedCount: 0,
  );

  @override
  Future<void> saveSnapshot(DuwuSnapshot snapshot) async {}

  @override
  Future<void> saveLocalData(
    DuwuSnapshot snapshot,
    List<PendingSyncOp> ops,
  ) async {}
  @override
  Future<void> saveThemeMode(String mode) async {}

  @override
  Future<ServerConfig> loadServerConfig() async => const ServerConfig();

  @override
  Future<String> loadThemeMode() async => 'system';

  @override
  Future<List<PendingSyncOp>> loadPendingOps() async => [];

  @override
  Future<List<String>> loadCustomCategories() async => [];

  @override
  Future<ReminderSettings> loadReminderSettings() async =>
      const ReminderSettings();

  @override
  Future<WidgetPreferences> loadWidgetPreferences() async =>
      const WidgetPreferences();

  @override
  Future<void> saveWidgetPreferences(WidgetPreferences widgetPrefs) async {}
}
