import 'package:duwu_app/ui/core/theme.dart';
import 'package:duwu_app/ui/core/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('StickerAddButton', () {
    testWidgets('renders in light & dark themes and handles tap interaction',
        (tester) async {
      var taps = 0;

      for (final dark in [false, true]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: DuwuTheme.build(dark),
            home: Scaffold(
              floatingActionButton: StickerAddButton(
                tooltip: '添加物品',
                onPressed: () => taps++,
              ),
            ),
          ),
        );

        expect(find.byType(StickerAddButton), findsOneWidget);
        expect(find.byTooltip('添加物品'), findsOneWidget);

        // Press, hold briefly to exercise animation, then release to trigger tap
        final gesture = await tester.startGesture(
          tester.getCenter(find.byType(StickerAddButton)),
        );
        await tester.pump(const Duration(milliseconds: 80));
        await gesture.up();
        await tester.pumpAndSettle();
      }

      expect(taps, 2);
    });
  });
}
