import 'package:duwu_app/ui/core/theme.dart';
import 'package:duwu_app/ui/core/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _panel(
  WidgetTester t,
  List<SpecRow> rows, {
  bool enlarged = false,
}) async {
  await t.pumpWidget(
    MaterialApp(
      theme: DuwuTheme.build(enlarged),
      home: MediaQuery(
        data: MediaQueryData(
          boldText: enlarged,
          textScaler: TextScaler.linear(enlarged ? 2 : 1.2),
        ),
        child: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
              width: enlarged ? 280 : 320,
              child: Column(children: rows),
            ),
          ),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);
}

void main() {
  testWidgets('short actions leave the label room and stay centered', (
    t,
  ) async {
    const label = '桌面小组件（2×2 静物 · 4×2 日均 · 4×2 心愿）';
    const backup = '复制全量 JSON 备份';
    var tapped = 0;
    await _panel(t, [
      const SpecRow(label: label, value: '去配置'),
      SpecRow(label: backup, value: '导出', onTap: () => tapped++),
      const SpecRow(label: '下载完整备份包（.zip 含全部图片）', value: '下载'),
    ]);
    final area = t.getRect(find.byType(SpecRow).first);
    final title = t.getRect(find.text(label));
    final action = t.getRect(find.text('去配置'));
    expect(title.width, greaterThan(area.width * .65));
    expect(action.center.dy, closeTo(title.center.dy, 1));
    expect(action.left, greaterThan(title.right));
    expect(find.text('下载'), findsOneWidget);
    await t.tap(find.text(backup));
    await t.tap(find.text('导出'));
    expect(tapped, 2);
  });
  testWidgets(
    'large text preserves actions, identifiers and the provided mask',
    (t) async {
      const serial = 'PHOTO-2026-A87B02997Y2-4406-XYZA-06441-28';
      await _panel(t, const [
        SpecRow(label: '序列号', value: serial),
        SpecRow(label: '保养 / 耗材', value: '下次需更换滤芯与密封圈', actionLabel: '打卡'),
        SpecRow(label: '原始价格', value: '¥****'),
        SpecRow(label: '存放位置', value: '客厅与阳台之间 · 靠窗的收纳柜第二层'),
        SpecRow(label: '旅行装备升级 · 2026-01-28', value: '+¥12,988.50'),
      ], enlarged: true);
      expect(find.text('¥****'), findsOneWidget);
      expect(t.getSize(find.text('序列号')).width, 248);
      expect(find.textContaining('打卡'), findsOneWidget);
      expect(
        t.getTopLeft(find.text(serial)).dy,
        greaterThan(t.getBottomLeft(find.text('序列号')).dy),
      );
      for (final text in t.renderObjectList<RenderParagraph>(
        find.byType(RichText),
      )) {
        expect(text.didExceedMaxLines, isFalse);
      }
    },
  );
}
