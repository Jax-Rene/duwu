import 'dart:ui' as ui;

import 'package:duwu_app/data/services/server_bind_policy.dart';
import 'package:duwu_app/domain/models/item.dart';
import 'package:duwu_app/ui/core/theme.dart';
import 'package:duwu_app/ui/features/app_view_model.dart';
import 'package:duwu_app/ui/features/share/share_poster_page.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _Reports extends ChangeNotifier implements AppViewModel {
  _Reports({required this.flip});
  final bool flip;

  @override
  bool get privacyMode => true;
  @override
  ServerConfig get serverConfig => const ServerConfig();
  @override
  int get resistedCount => 1;
  @override
  double get savedAmount => flip ? 43.25 : 99.99;
  @override
  List<AssetItem> get allItems {
    final year = DateTime.now().year;
    return [
      for (var i = 0; i < 8; i++)
        AssetItem(
          id: 'item$i',
          name: i == 0 ? '微单套装与远行配件 · 长名称测试' : '物品 $i',
          brand: '',
          category: i < 3 ? '摄影' : '生活',
          channel: i == 0 ? '官方店铺与海外代购渠道' : '',
          price: i < 3 ? (flip ? 120 : 8807688.89) : (flip ? 305 : 55),
          purchaseDate: '$year-01-01',
          status: ItemStatus.active,
          room: '书房',
          container: '',
        ),
      AssetItem(
        id: 'sold',
        name: '已出售',
        brand: '',
        category: '数码',
        price: 1024,
        purchaseDate: '${year - 4}-03-10',
        retiredDate: '${year - 2}-10-10',
        recovered: flip ? 300 : 445.90,
        status: ItemStatus.retired,
        room: '书房',
        container: '',
      ),
    ];
  }

  @override
  List<AssetItem> get inUseItems =>
      allItems.where((i) => i.status != ItemStatus.retired).toList();
  @override
  double get totalDailyCost =>
      inUseItems.fold(0.0, (s, i) => s + i.dailyCost());
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _open(
  WidgetTester t, {
  bool flip = false,
  double scale = 1,
  double width = 430,
  double height = 880,
  SharePosterStyle style = SharePosterStyle.annualReport,
}) async {
  t.view.physicalSize = Size(width, height);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  await t.pumpWidget(
    MaterialApp(
      theme: DuwuTheme.build(false),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: SharePosterPage(
        key: ValueKey((style, flip)),
        vm: _Reports(flip: flip),
        initialStyle: style,
      ),
    ),
  );
  await t.pumpAndSettle();
  if (style != SharePosterStyle.annualReport) {
    // Ensure bundled brand mark finishes decoding before pixel comparison.
    final asset = style == SharePosterStyle.obsidianArchive
        ? 'assets/brand/duwu_boat_dark.png'
        : 'assets/brand/duwu_boat_light.png';
    await t.runAsync(() async {
      await precacheImage(
        AssetImage(asset),
        t.element(find.byType(SharePosterPage)),
      );
    });
    await t.pumpAndSettle();
  }
}

Finder _posterMarker(SharePosterStyle style) => switch (style) {
  SharePosterStyle.paperGrid => find.textContaining('DUWU COLLECTION'),
  SharePosterStyle.obsidianArchive => find.textContaining(
    'PERSONAL BELONGINGS INDEX',
  ),
  SharePosterStyle.stickerWall => find.text('我的渡物手账墙'),
  SharePosterStyle.annualReport => find.text('DUWU ANNUAL REPORT'),
};

Future<Uint8List> _poster(
  WidgetTester t, {
  SharePosterStyle style = SharePosterStyle.annualReport,
}) async {
  final poster = find
      .ancestor(
        of: _posterMarker(style),
        matching: find.byType(RepaintBoundary),
      )
      .first;
  final render = t.renderObject<RenderRepaintBoundary>(poster);
  return (await t.runAsync(() async {
    final image = await render.toImage();
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      return data!.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }))!;
}

void main() {
  testWidgets('the entire masked annual canvas is independent of every price', (
    t,
  ) async {
    await _open(t);
    final original = await _poster(t);
    expect(original.length, greaterThan(100000));
    await _open(t, flip: true);
    final changed = await _poster(t);
    expect(
      listEquals(changed, original),
      isTrue,
      reason: 'Prices must not influence order, highlights, or chart geometry',
    );
    expect(find.text('日均成本最低'), findsNothing);
    expect(find.textContaining('¥'), findsNothing);
    expect(find.text('8 件'), findsNWidgets(2));
    expect(find.text('本年退役'), findsOneWidget);
    expect(find.text('当前在役'), findsOneWidget);
    expect(find.text('价值最高'), findsNothing);
  });

  testWidgets('selecting a retirement-only year includes its actual recovery', (
    t,
  ) async {
    await _open(t);
    final year = DateTime.now().year - 2;
    await t.tap(find.text('$year 年'));
    await t.pumpAndSettle();
    expect(find.textContaining('445.90'), findsNothing);
    await t.tap(find.text('隐藏价格'));
    await t.pumpAndSettle();
    expect(find.textContaining('445.90'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'large fonts leave space to preview and use the privacy controls',
    (t) async {
      await _open(t, width: 320, height: 568, scale: 2);
      expect(t.takeException(), isNull);
      expect(find.text('隐藏价格').hitTestable(), findsOneWidget);
      await t.tap(find.text('隐藏价格'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('controls can scroll away without shifting the exported canvas', (
    t,
  ) async {
    await _open(t, width: 320, height: 568, scale: 2);
    final before = await _poster(t);
    expect(find.text('保存').hitTestable(), findsOneWidget);
    await t.drag(find.text('隐藏价格'), const Offset(0, -380));
    await t.pumpAndSettle();
    expect(find.text('隐藏价格').hitTestable(), findsNothing);
    expect(find.text('保存').hitTestable(), findsOneWidget);
    final after = await _poster(t);
    expect(after.length, before.length);
    expect(t.takeException(), isNull);
  });

  testWidgets('closing the save picker keeps the poster available for retry', (
    t,
  ) async {
    await _open(t, width: 320, height: 568, scale: 2);
    final messenger = t.binding.defaultBinaryMessenger;
    const channel = MethodChannel('com.duwu.app/share');
    final attempts = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      attempts.add(call);
      if (attempts.length == 1) throw PlatformException(code: 'SAVE_CANCELLED');
      return '所选位置';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    Future<void> save() async {
      await t.tap(find.text('保存'));
      await t.pump();
      // The PNG encoder finishes on the engine thread. Flush UI frames until
      // the native save call has completed, including the cancellation path.
      await t.runAsync(() async {
        for (
          var i = 0;
          i < 500 && find.text('生成中').evaluate().isNotEmpty;
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await t.pump();
        }
      });
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    }

    await save();
    expect(find.text('保存').hitTestable(), findsOneWidget);
    expect(attempts.single.method, 'saveImageToGallery');
    expect(find.byType(SnackBar), findsNothing);
    expect(find.text('隐藏价格'), findsOneWidget);
    await save();
    expect(attempts, hasLength(2));
    expect(find.text('长图已保存'), findsOneWidget);
  });

  for (final style in SharePosterStyle.values.where(
    (s) => s != SharePosterStyle.annualReport,
  )) {
    testWidgets('${style.name} discards price ranking when hidden', (t) async {
      Future<Uint8List> render(bool flip) async {
        // Items have identical dates. Flip reverses the price ordering of
        // the two groups, while the expected stable ID order stays the same.
        await _open(t, flip: flip, style: style);
        await t.tap(find.text('隐藏价格'));
        await t.pumpAndSettle();
        await t.tap(find.text('陪伴最久'));
        await t.pumpAndSettle();
        expect(find.text('价值最高'), findsOneWidget);
        // A value that fits the widget tree might still have become "¥1,23…"
        // on the exported canvas. Check what the text engine laid out.
        final prices = find.byWidgetPredicate(
          (w) => w is RichText && w.text.toPlainText().contains('¥'),
        );
        expect(prices, findsWidgets);
        for (final amount in t.renderObjectList<RenderParagraph>(prices)) {
          expect(
            amount.didExceedMaxLines,
            isFalse,
            reason: '${style.name} truncated ${amount.text.toPlainText()}',
          );
        }
        await t.tap(find.text('隐藏价格'));
        await t.pumpAndSettle();
        expect(find.text('陪伴最久'), findsOneWidget);
        expect(find.text('价值最高'), findsNothing);
        expect(prices, findsNothing);
        expect(t.takeException(), isNull);
        return _poster(t, style: style);
      }

      final original = await render(false);
      final reversed = await render(true);
      expect(original.length, greaterThan(100000));
      expect(
        listEquals(original, reversed),
        isTrue,
        reason:
            'Hidden price, ranking and item placement must be independent of price.',
      );
    });
  }
}
