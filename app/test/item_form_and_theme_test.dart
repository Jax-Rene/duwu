import 'dart:io';
import 'dart:math' as math;

import 'package:duwu_app/data/services/server_bind_policy.dart';
import 'package:duwu_app/ui/core/theme.dart';
import 'package:duwu_app/ui/core/widgets.dart';
import 'package:duwu_app/ui/features/items/add_item_sheet.dart';
import 'package:duwu_app/ui/features/items/order_import_page.dart';
import 'package:duwu_app/ui/features/wish/wish_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

double _channelLuminance(double channel) {
  return channel <= 0.03928
      ? channel / 12.92
      : math.pow((channel + 0.055) / 1.055, 2.4).toDouble();
}

double _relativeLuminance(Color c) {
  final r = _channelLuminance(c.r);
  final g = _channelLuminance(c.g);
  final b = _channelLuminance(c.b);
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

double _contrastRatio(Color fg, Color bg) {
  final l1 = _relativeLuminance(fg);
  final l2 = _relativeLuminance(bg);
  final lighter = math.max(l1, l2);
  final darker = math.min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  group('parseItemPriceInput', () {
    test('allows blank and zero for legitimate free items', () {
      for (final raw in ['', '   ', '0', '0.0', '0.00']) {
        final res = parseItemPriceInput(raw);
        expect(res.isValid, isTrue, reason: 'Expected "$raw" to be valid');
        expect(res.value, 0.0);
        expect(res.error, isNull);
      }
    });

    test('parses valid finite positive amounts', () {
      expect(parseItemPriceInput('199').value, 199.0);
      expect(parseItemPriceInput('1299.50').value, 1299.5);
      expect(parseItemPriceInput(' 0.99 ').value, 0.99);
    });

    test('rejects negative, non-finite, and malformed amounts', () {
      for (final raw in [
        '-1',
        '-0.01',
        '-0',
        'NaN',
        'Infinity',
        '-Infinity',
        '1e309',
        'abc',
        '12..3',
        '¥100',
      ]) {
        final res = parseItemPriceInput(raw);
        expect(res.isValid, isFalse, reason: 'Expected "$raw" to be rejected');
        expect(res.value, isNull);
        expect(res.error, isNotNull);
      }
    });
  });

  group('formatItemSaveError', () {
    test('preserves clean domain Chinese FileSystemException messages', () {
      expect(
        formatItemSaveError(const FileSystemException('未能保存物品记录，请检查剩余空间')),
        '未能保存物品记录，请检查剩余空间',
      );
    });

    test('sanitizes raw FileSystemException paths and OS errors', () {
      final msg = formatItemSaveError(
        const FileSystemException(
          'Cannot open file',
          '/private/var/mobile/duwu/secret.json',
          OSError('No space left on device', 28),
        ),
      );
      expect(msg, '未能保存到本机，请检查设备剩余空间后重试');
      expect(msg, isNot(contains('/private')));
      expect(msg, isNot(contains('No space left')));
    });

    test(
      'preserves DuwuSyncException user message and sanitizes unknown errors',
      () {
        expect(
          formatItemSaveError(
            const DuwuSyncException(
              ServerBindErrorCode.syncFailed,
              '未能写入待同步队列，请稍后重试',
            ),
          ),
          '未能写入待同步队列，请稍后重试',
        );

        final fallback = formatItemSaveError(
          Exception('raw internal failure token=abc123 /tmp/db'),
        );
        expect(fallback, contains('草稿已保留'));
        expect(fallback, isNot(contains('token=abc123')));
        expect(fallback, isNot(contains('/tmp/db')));
      },
    );

    test('supports custom fallback while still sanitizing raw paths', () {
      expect(
        formatItemSaveError(
          Exception('boom /private/secret.db'),
          fallback: '链接解析暂未成功',
        ),
        '链接解析暂未成功',
      );
      final fsErr = formatItemSaveError(
        const FileSystemException('denied', '/var/mobile/duwu.json'),
        fallback: '自定义兜底',
      );
      expect(fsErr, '未能保存到本机，请检查设备剩余空间后重试');
      expect(fsErr, isNot(contains('/var/mobile')));
    });
  });

  group('parsePurchaseDateInput', () {
    final today = DateTime(2026, 6, 15, 22, 10);

    test('accepts valid past, today, leap day, and min bound dates', () {
      for (final raw in ['2026-06-15', ' 2024-02-29 ', '1995-01-01']) {
        final res = parsePurchaseDateInput(raw, now: today);
        expect(res.isValid, isTrue, reason: 'Expected "$raw" to be valid');
        expect(res.value, raw.trim());
      }
    });

    test('rejects future, invalid calendar, pre-1995, and malformed dates', () {
      expect(
        parsePurchaseDateInput('2026-06-16', now: today).error,
        '购入日期不能晚于今天',
      );
      expect(
        parsePurchaseDateInput('2099-01-01', now: today).error,
        '购入日期不能晚于今天',
      );
      expect(
        parsePurchaseDateInput('1994-12-31', now: today).error,
        '购入日期不能早于 1995-01-01',
      );
      for (final bad in [
        '',
        '   ',
        '2026-02-30',
        '2025-02-29',
        '2026-13-01',
        '2026/06/15',
        'abc',
      ]) {
        final res = parsePurchaseDateInput(bad, now: today);
        expect(res.isValid, isFalse, reason: 'Expected "$bad" to be rejected');
        expect(res.error, isNotNull);
      }
    });
  });

  group('wish and order validation & partial failure reporting', () {
    final today = DateTime(2026, 6, 15);

    test('validateWishInput allows blank/free and rejects invalid prices', () {
      final free = validateWishInput('咖啡杯', '');
      expect(free.nameError, isNull);
      expect(free.price.value, 0.0);
      final bad = validateWishInput('  ', '-9');
      expect(bad.nameError, isNotNull);
      expect(bad.price.isValid, isFalse);
      expect(validateWishInput('相机', 'NaN').price.isValid, isFalse);
      expect(validateWishInput('相机', 'Infinity').price.isValid, isFalse);
    });

    test(
      'validateOrderEditInput rejects invalid price and future/bad date',
      () {
        final ok = validateOrderEditInput('键盘', '0', '2026-06-15', now: today);
        expect(ok.nameError, isNull);
        expect(ok.price.value, 0.0);
        expect(ok.date.value, '2026-06-15');
        final bad = validateOrderEditInput(
          '键盘',
          'Infinity',
          '2026-06-16',
          now: today,
        );
        expect(bad.price.isValid, isFalse);
        expect(bad.date.isValid, isFalse);
        expect(bad.date.error, '购入日期不能晚于今天');
      },
    );

    test(
      'formatOrderImportFailureNotice reports partial and full failures',
      () {
        final partial = formatOrderImportFailureNotice(2, 1, '保存失败');
        expect(
          partial,
          allOf(contains('已导入 2 件'), contains('1 件失败'), contains('已保留草稿')),
        );
        final full = formatOrderImportFailureNotice(0, 2, '未能保存到本机');
        expect(full, allOf(contains('导入失败'), contains('草稿已保留')));
      },
    );
  });

  group('purchase and warranty date clamping', () {
    final today = DateTime(2026, 6, 15, 18, 30);

    test('keeps valid past and today dates unchanged', () {
      expect(
        resolvePurchaseDate('2026-06-15', now: today),
        DateTime(2026, 6, 15),
      );
      expect(
        resolvePurchaseDate('2024-03-10', now: today),
        DateTime(2024, 3, 10),
      );
    });

    test('clamps future dates to today and pre-1995 dates to min bound', () {
      expect(
        resolvePurchaseDate('2026-06-16', now: today),
        DateTime(2026, 6, 15),
      );
      expect(
        resolvePurchaseDate('2099-01-01', now: today),
        DateTime(2026, 6, 15),
      );
      expect(resolvePurchaseDate('1980-05-01', now: today), kPurchaseDateMin);
      expect(
        resolvePurchaseDate('not-a-date', now: today),
        DateTime(2026, 6, 15),
      );
    });

    test('clamps warranty date into supported picker bounds', () {
      expect(
        resolveWarrantyDate('1990-01-01', fallbackBase: DateTime(2026, 6, 15)),
        kWarrantyDateMin,
      );
      expect(
        resolveWarrantyDate('2150-01-01', fallbackBase: DateTime(2026, 6, 15)),
        kWarrantyDateMax,
      );
    });
  });

  group('DuwuColors contrast and decorative preservation', () {
    test('light theme secondary and tertiary text pass AA on all surfaces', () {
      const c = DuwuColors.light;
      for (final bg in [c.surface, c.canvas, c.surfaceSubtle]) {
        expect(_contrastRatio(c.inkSecondary, bg), greaterThanOrEqualTo(4.5));
        expect(_contrastRatio(c.inkTertiary, bg), greaterThanOrEqualTo(4.5));
      }
      // Decorative hairline contrast stays untouched
      expect(c.hairline, const Color(0x14171715));
    });

    test('dark theme secondary and tertiary text pass AA on all surfaces', () {
      const c = DuwuColors.dark;
      for (final bg in [c.surface, c.canvas, c.surfaceSubtle]) {
        expect(_contrastRatio(c.inkSecondary, bg), greaterThanOrEqualTo(4.5));
        expect(_contrastRatio(c.inkTertiary, bg), greaterThanOrEqualTo(4.5));
      }
      // Decorative hairline contrast stays untouched
      expect(c.hairline, const Color(0x16FFFFFF));
    });
  });

  group('ProductPhotoStage category fallback artwork', () {
    test(
      'maps categories to specific icons instead of generic archive box',
      () {
        expect(categoryFallbackIcon('摄影'), Icons.photo_camera_outlined);
        expect(categoryFallbackIcon('数码'), Icons.devices_outlined);
        expect(categoryFallbackIcon('家居'), Icons.chair_outlined);
        expect(categoryFallbackIcon('穿戴'), Icons.watch_outlined);
        expect(categoryFallbackIcon('生活'), Icons.coffee_outlined);
        expect(categoryFallbackIcon('出行'), Icons.luggage_outlined);
        expect(categoryFallbackIcon('其他'), Icons.category_outlined);
      },
    );

    test(
      'hasPhotoSource distinguishes valid sources from empty or unconfigured paths',
      () {
        expect(ProductPhotoStage.hasPhotoSource(''), isFalse);
        expect(ProductPhotoStage.hasPhotoSource('   '), isFalse);
        expect(ProductPhotoStage.hasPhotoSource('/uploads/a.png'), isFalse);
        expect(
          ProductPhotoStage.hasPhotoSource(
            '/uploads/a.png',
            serverBaseUrl: 'https://example.com',
          ),
          isTrue,
        );
        expect(
          ProductPhotoStage.hasPhotoSource(
            'asset:assets/samples/camera_360.jpg',
          ),
          isTrue,
        );
      },
    );

    testWidgets(
      'renders category camera fallback in both themes without overflow',
      (tester) async {
        for (final dark in [false, true]) {
          await tester.pumpWidget(
            MaterialApp(
              theme: DuwuTheme.build(dark),
              home: const Scaffold(
                body: Center(
                  child: SizedBox(
                    width: 160,
                    height: 160,
                    child: ProductPhotoStage(imageUrl: '', category: '摄影'),
                  ),
                ),
              ),
            ),
          );

          expect(find.byIcon(Icons.photo_camera_outlined), findsOneWidget);
          expect(find.byIcon(Icons.inventory_2_outlined), findsNothing);
          expect(find.text('摄影'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      },
    );
  });
}
