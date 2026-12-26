import 'package:duwu_app/ui/core/formatters.dart';
import 'package:duwu_app/ui/features/items/order_import_page.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('formatMoney', () {
    test(
      'formats nonzero cents including 18.50, negatives, and separators',
      () {
        expect(formatMoney(18.50), '¥18.50');
        expect(formatMoney(18.5), '¥18.50');
        expect(formatMoney(0.05), '¥0.05');
        expect(formatMoney(-18.50), '-¥18.50');
        expect(formatMoney(1234.50), '¥1,234.50');
        expect(formatMoney(-1234567.89), '-¥1,234,567.89');
      },
    );

    test('keeps whole exact amounts without trailing .00', () {
      expect(formatMoney(19.0), '¥19');
      expect(formatMoney(1200.0), '¥1,200');
      expect(formatMoney(-19.0), '-¥19');
      expect(formatMoney(-1234567.0), '-¥1,234,567');
    });

    test('prevents binary floating-point artifacts', () {
      expect(formatMoney(0.1 + 0.2), '¥0.30');
      expect(formatMoney(1.1 + 2.2 - 0.3), '¥3');
      expect(formatMoney(100.0 - 99.9), '¥0.10');
      expect(formatMoney(1000.1 + 0.2), '¥1,000.30');
      expect(formatMoney(0.29 * 100), '¥29');
      expect(formatMoney(0.3 - 0.1 - 0.2), '¥0');
      expect(formatMoney(18.999), '¥19');
    });

    test('handles zero and never displays NaN or Infinity', () {
      expect(formatMoney(0.0), '¥0');
      expect(formatMoney(-0.0), '¥0');
      expect(formatMoney(-0.001), '¥0');
      expect(formatMoney(double.nan), '¥0');
      expect(formatMoney(double.infinity), '¥0');
      expect(formatMoney(double.negativeInfinity), '¥0');
      expect(formatMoney(double.nan, decimals: 2), '¥0.00');
      expect(formatMoney(double.infinity, decimals: 1), '¥0.0');
    });

    test('respects explicit decimals 0/1/2 overrides for unit displays', () {
      expect(formatMoney(18.50, decimals: 0), '¥19');
      expect(formatMoney(18.50, decimals: 1), '¥18.5');
      expect(formatMoney(18.50, decimals: 2), '¥18.50');
      expect(formatMoney(19.0, decimals: 0), '¥19');
      expect(formatMoney(19.0, decimals: 1), '¥19.0');
      expect(formatMoney(19.0, decimals: 2), '¥19.00');
      expect(formatMoney(1234.56, decimals: 1), '¥1,234.6');
      expect(formatMoney(-0.001, decimals: 2), '¥0.00');
    });

    test('preserves privacy masking', () {
      expect(formatMoney(18.50, privacy: true), '¥ ••••');
      expect(formatMoney(19.0, decimals: 2, privacy: true), '¥ ••••');
      expect(formatMoney(-1234.50, privacy: true), '¥ ••••');
      expect(formatMoney(double.nan, privacy: true), '¥ ••••');
    });

    test('rounds decimal half-up ties symmetrically across 0/1/2 places', () {
      expect(formatMoney(1288.55, decimals: 1), '¥1,288.6');
      expect(formatMoney(-1288.55, decimals: 1), '-¥1,288.6');
      expect(formatMoney(999.95, decimals: 1), '¥1,000.0');
      expect(formatMoney(-999.95, decimals: 1), '-¥1,000.0');
      expect(formatMoney(1.005), '¥1.01');
      expect(formatMoney(-1.005), '-¥1.01');
      expect(formatMoney(2.675), '¥2.68');
      expect(formatMoney(-2.675), '-¥2.68');
      expect(formatMoney(2628.55), '¥2,628.55');
      expect(formatMoney(-2628.55), '-¥2,628.55');
      expect(formatMoney(0.5, decimals: 0), '¥1');
      expect(formatMoney(-0.5, decimals: 0), '-¥1');
      expect(formatMoney(0.05, decimals: 1), '¥0.1');
      expect(formatMoney(-0.05, decimals: 1), '-¥0.1');
      expect(formatMoney(0.005), '¥0.01');
      expect(formatMoney(-0.005), '-¥0.01');
      expect(formatMoney(0.995), '¥1');
      expect(formatMoney(0.995, decimals: 2), '¥1.00');
    });

    test('does not over-round values immediately below decimal ties', () {
      expect(formatMoney(1288.5499999999997, decimals: 1), '¥1,288.5');
      expect(formatMoney(-1288.5499999999997, decimals: 1), '-¥1,288.5');
      expect(formatMoney(1.0049999999999997), '¥1');
      expect(formatMoney(1.0049999999999997, decimals: 2), '¥1.00');
      expect(formatMoney(2.6749999999999994), '¥2.67');
      expect(formatMoney(999.9499999999999, decimals: 1), '¥999.9');
      expect(formatMoney(-0.04, decimals: 1), '¥0.0');
      expect(formatMoney(-0.4, decimals: 0), '¥0');
    });

    test('handles large signed values, scientific notation, and subnormals', () {
      expect(formatMoney(2147483648.55), '¥2,147,483,648.55');
      expect(formatMoney(-2147483648.55), '-¥2,147,483,648.55');
      expect(formatMoney(2147483648.55, decimals: 1), '¥2,147,483,648.6');
      expect(formatMoney(1e12 + 0.55), '¥1,000,000,000,000.55');
      expect(formatMoney(-(1e12 + 0.55), decimals: 1), '-¥1,000,000,000,000.6');
      expect(formatMoney(1e21), '¥1,000,000,000,000,000,000,000');
      expect(formatMoney(-1e21), '-¥1,000,000,000,000,000,000,000');
      expect(formatMoney(double.minPositive), '¥0');
      expect(formatMoney(-double.minPositive, decimals: 1), '¥0.0');
    });
  });

  group('formatPriceInput', () {
    test(
      'preserves cents without dropping to integers or emitting artifacts',
      () {
        expect(formatPriceInput(18.50), '18.50');
        expect(formatPriceInput(19.0), '19');
        expect(formatPriceInput(0.1 + 0.2), '0.30');
        expect(formatPriceInput(1.1 + 2.2 - 0.3), '3');
        expect(formatPriceInput(0.01), '0.01');
        expect(formatPriceInput(0.0), '');
        expect(formatPriceInput(-18.5), '');
        expect(formatPriceInput(0.001), '');
        expect(formatPriceInput(double.nan), '');
        expect(formatPriceInput(double.infinity), '');
      },
    );
  });

  group('orderDedupKey', () {
    test('retains cents and handles non-finite prices without crashing', () {
      expect(
        orderDedupKey('Camera Case', 18.50, '2026-06-15'),
        'cameracase|18.50|2026-06-15',
      );
      expect(
        orderDedupKey('Camera Case', 18.50, '2026-06-15'),
        isNot(orderDedupKey('Camera Case', 19.00, '2026-06-15')),
      );
      expect(
        orderDedupKey('Camera Case', 18.50, '2026-06-15'),
        isNot(orderDedupKey('Camera Case', 18.51, '2026-06-15')),
      );
      expect(
        orderDedupKey('Camera Case', 0.1 + 0.2, '2026-06-15'),
        orderDedupKey('Camera Case', 0.30, '2026-06-15'),
      );
      expect(
        orderDedupKey('Camera Case', 0.0, '2026-06-15'),
        orderDedupKey('Camera Case', -0.0, '2026-06-15'),
      );
      expect(
        orderDedupKey('Camera Case', double.nan, '2026-06-15'),
        'cameracase|invalid|2026-06-15',
      );
      expect(
        orderDedupKey('Camera Case', double.infinity, '2026-06-15'),
        'cameracase|invalid|2026-06-15',
      );
      expect(
        orderDedupKey('Camera Case', double.nan, '2026-06-15'),
        isNot(orderDedupKey('Camera Case', 0.0, '2026-06-15')),
      );
    });
  });
}
