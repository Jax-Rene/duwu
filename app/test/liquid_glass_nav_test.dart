import 'dart:ui' show Tristate;

import 'package:duwu_app/data/repositories/duwu_repository.dart';
import 'package:duwu_app/data/services/api_client.dart';
import 'package:duwu_app/data/services/local_storage.dart';
import 'package:duwu_app/data/services/native_bridge.dart';
import 'package:duwu_app/domain/models/wish.dart';
import 'package:duwu_app/ui/core/theme.dart';
import 'package:duwu_app/ui/core/widgets.dart';
import 'package:duwu_app/ui/features/app_view_model.dart';
import 'package:duwu_app/ui/features/items/items_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('LiquidGlassAddButton & SpeedDialOverlay', () {
    testWidgets('opens staggered actions on tap and dismisses cleanly',
        (tester) async {
      for (final dark in [false, true]) {
        var open = false;
        var selected = '';
        var underTap = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: DuwuTheme.build(dark),
            home: StatefulBuilder(
              builder: (context, setState) => Scaffold(
                body: Stack(
                  fit: StackFit.expand,
                  children: [
                    Center(
                      child: TextButton(
                        onPressed: () => underTap++,
                        child: const Text('底部内容'),
                      ),
                    ),
                    Positioned.fill(
                      child: LiquidGlassSpeedDialOverlay(
                        isOpen: open,
                        onDismiss: () => setState(() => open = false),
                        actions: [
                          LiquidGlassActionItem(
                            icon: Icons.link_rounded,
                            label: '电商链接导入',
                            subtitle: '小红书 / 淘宝 / 京东',
                            onTap: () => selected = 'link',
                          ),
                          LiquidGlassActionItem(
                            icon: Icons.photo_camera_outlined,
                            label: '拍照识物手绘',
                            subtitle: '一键生成手绘贴纸',
                            primary: true,
                            onTap: () => selected = 'camera',
                          ),
                        ],
                      ),
                    ),
                    Positioned(
                      right: 16,
                      bottom: 20,
                      child: LiquidGlassAddButton(
                        isOpen: open,
                        onPressed: () => setState(() => open = !open),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        expect(find.byType(LiquidGlassAddButton), findsOneWidget);
        expect(find.text('拍照识物手绘'), findsNothing);

        // Underlying content must remain fully interactive when overlay is closed
        await tester.tap(find.text('底部内容'));
        await tester.pump();
        expect(underTap, 1);

        // Open speed dial
        await tester.tap(find.byType(LiquidGlassAddButton));
        await tester.pumpAndSettle();

        expect(find.text('拍照识物手绘'), findsOneWidget);
        expect(find.text('电商链接导入'), findsOneWidget);

        // Tap an action pill -> triggers callback and closes menu
        await tester.tap(find.text('电商链接导入'));
        await tester.pumpAndSettle();

        expect(selected, 'link');
        expect(find.text('拍照识物手绘'), findsNothing);
      }
    });
  });

  group('ItemsPage top bar cleanup', () {
    testWidgets('no longer renders redundant link icon in top bar',
        (tester) async {
      final repo = DuwuRepository(
        storage: _StubStorage(),
        apiClient: ApiClient(),
      );
      await repo.init();
      final vm = AppViewModel(repository: repo);

      await tester.pumpWidget(
        MaterialApp(
          theme: DuwuTheme.build(false),
          home: Scaffold(body: ItemsPage(vm: vm)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byTooltip('电商链接导入'), findsNothing);
      expect(find.byIcon(Icons.link_rounded), findsNothing);
      expect(find.byTooltip('搜索'), findsOneWidget);
      expect(find.byTooltip('长图分享'), findsOneWidget);
      expect(find.byTooltip('切换视图'), findsOneWidget);
      expect(find.byTooltip('排序与设置'), findsOneWidget);
    });
  });

  group('Link parsing snapshot & multimodal metadata', () {
    test('WebPageSnapshot parses native map and serializes to API context', () {
      final snap = WebPageSnapshot.fromMap({
        'finalUrl': 'https://www.xiaohongshu.com/goods-detail/abc123',
        'title': 'MVT运动速干长袖',
        'pageText': 'Lululemon Metal Vent Tech 长袖运动T恤 ¥680',
        'imageUrls': [
          'https://sns-webpic-qc.xhscdn.com/photo1.jpg',
          '  ',
          'https://sns-webpic-qc.xhscdn.com/photo2.jpg',
        ],
        'blocked': false,
      });

      expect(snap.hasAnySignal, isTrue);
      expect(snap.imageUrls.length, 2);
      final json = snap.toJson();
      expect(json['finalUrl'], 'https://www.xiaohongshu.com/goods-detail/abc123');
      expect(json.containsKey('blocked'), isFalse);
      expect((json['imageUrls'] as List).first,
          'https://sns-webpic-qc.xhscdn.com/photo1.jpg');
    });

    test('ParsedLinkItem reads contentFetched and imageFetched flags', () {
      final item = ParsedLinkItem.fromJson({
        'name': 'Lululemon MVT 速干长袖',
        'brand': 'Lululemon',
        'price': 680,
        'platform': '小红书',
        'imageUrl': '/uploads/link_prod.jpg',
        'stickerUrl': '/uploads/sticker.png',
        'contentFetched': true,
        'imageFetched': true,
      });

      expect(item.contentFetched, isTrue);
      expect(item.imageFetched, isTrue);
      expect(item.brand, 'Lululemon');
      expect(item.price, 680);
    });
  });

  group('LiquidGlassTabBar fluid switching', () {
    const items = [
      LiquidGlassTabItem(
        icon: Icons.grid_view_outlined,
        activeIcon: Icons.grid_view_rounded,
        label: '物品',
      ),
      LiquidGlassTabItem(
        icon: Icons.home_outlined,
        activeIcon: Icons.home_rounded,
        label: '空间',
      ),
      LiquidGlassTabItem(
        icon: Icons.bar_chart_outlined,
        activeIcon: Icons.bar_chart_rounded,
        label: '统计',
      ),
      LiquidGlassTabItem(
        icon: Icons.favorite_border_rounded,
        activeIcon: Icons.favorite_rounded,
        label: '心愿',
      ),
    ];

    Widget buildHarness({
      required bool dark,
      required int initialIndex,
      required ValueChanged<int> onChanged,
      double textScale = 1.0,
    }) {
      var current = initialIndex;
      return MaterialApp(
        theme: DuwuTheme.build(dark),
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: LiquidGlassTabBar(
                    items: items,
                    selectedIndex: current,
                    onSelect: (next) {
                      setState(() => current = next);
                      onChanged(next);
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('tap switching glides smoothly in light and dark modes', (
      tester,
    ) async {
      for (final dark in [false, true]) {
        final history = <int>[];
        await tester.pumpWidget(
          buildHarness(dark: dark, initialIndex: 0, onChanged: history.add),
        );

        await tester.tap(find.text('统计'));
        await tester.pump(const Duration(milliseconds: 70));
        expect(tester.takeException(), isNull);
        expect(history, [2]);

        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final statsSemantics = tester.getSemantics(find.text('统计'));
        expect(
          statsSemantics.flagsCollection.isSelected,
          Tristate.isTrue,
          reason: 'dark=$dark stats tab should be selected',
        );
        final itemsSemantics = tester.getSemantics(find.text('物品'));
        expect(itemsSemantics.flagsCollection.isSelected, Tristate.isFalse);
      }
    });

    testWidgets('rapid mid-flight retargeting settles cleanly', (tester) async {
      final history = <int>[];
      await tester.pumpWidget(
        buildHarness(dark: false, initialIndex: 0, onChanged: history.add),
      );

      await tester.tap(find.text('心愿'));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.text('空间'));
      await tester.pumpAndSettle();

      expect(history, [3, 1]);
      expect(
        tester.getSemantics(find.text('空间')).flagsCollection.isSelected,
        Tristate.isTrue,
      );
      expect(
        tester.getSemantics(find.text('心愿')).flagsCollection.isSelected,
        Tristate.isFalse,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('horizontal drag scrub selects destination tab smoothly', (
      tester,
    ) async {
      final history = <int>[];
      await tester.pumpWidget(
        buildHarness(dark: false, initialIndex: 0, onChanged: history.add),
      );

      final barRect = tester.getRect(find.byType(LiquidGlassTabBar));
      final start = Offset(barRect.left + barRect.width * 0.125, barRect.center.dy);
      final gesture = await tester.startGesture(start);
      await gesture.moveBy(Offset(barRect.width * 0.25, 0));
      await tester.pump(const Duration(milliseconds: 16));
      await gesture.moveBy(Offset(barRect.width * 0.25, 0));
      await tester.pump(const Duration(milliseconds: 16));
      await gesture.up();
      await tester.pumpAndSettle();

      expect(history, isNotEmpty);
      expect(history.last, 2);
      expect(
        tester.getSemantics(find.text('统计')).flagsCollection.isSelected,
        Tristate.isTrue,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders cleanly on narrow 360px screen with 1.2x text scale', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        buildHarness(dark: false, initialIndex: 1, onChanged: (_) {}, textScale: 1.2),
      );
      await tester.pumpAndSettle();

      expect(find.byType(LiquidGlassTabBar), findsOneWidget);
      expect(find.text('物品'), findsOneWidget);
      expect(find.text('空间'), findsOneWidget);
      expect(find.text('统计'), findsOneWidget);
      expect(find.text('心愿'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}

class _StubStorage extends LocalStorageService {
  @override
  Future<DuwuSnapshot> loadSnapshot() async => const DuwuSnapshot(
        items: [],
        wishes: [],
        archivedWishes: [],
        savedAmount: 0,
        resistedCount: 0,
      );

  @override
  Future<void> saveSnapshot(DuwuSnapshot snapshot) async {}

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
