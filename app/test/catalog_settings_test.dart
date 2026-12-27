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
          builder: (_, isActive, child) =>
              ItemsPage(vm: vm, isActiveTab: isActive),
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
      await tap(tester, find.text('总价从高到低'));
      expect(vm.sortMode, AssetSortMode.priceDesc);
      await closePanel(tester);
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
