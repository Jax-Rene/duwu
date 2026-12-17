import 'package:flutter_test/flutter_test.dart';
import 'package:guiwu_app/data/services/update_service.dart';
import 'package:guiwu_app/domain/models/item.dart';
import 'package:guiwu_app/domain/models/wish.dart';

void main() {
  group('AssetItem daily depreciation', () {
    test('computes daily cost with extras and retirement recovery', () {
      final ref = DateTime(2026, 12, 16);
      const item = AssetItem(
        id: 't1',
        name: 'MacBook Pro',
        brand: 'Apple',
        category: '数码',
        price: 10000,
        purchaseDate: '2026-09-07', // 100 days before 2026-12-16
        status: ItemStatus.active,
        room: '书房',
        container: '桌面',
        extras: [
          ItemExtra(
            id: 'e1',
            itemId: 't1',
            name: 'AppleCare+',
            amount: 2000,
            date: '2026-09-07',
          ),
        ],
      );

      expect(item.totalInvested, 12000);
      expect(item.heldDays(ref), 100);
      expect(item.dailyCost(ref), closeTo(120.0, 0.001));

      final retired = item.copyWith(
        status: ItemStatus.retired,
        recovered: 6000,
        retiredDate: '2026-12-16',
        retiredReason: '转卖',
      );
      expect(retired.netCost, 6000);
      expect(retired.dailyCost(ref), closeTo(60.0, 0.001));
    });
  });

  group('WishItem cooling-off progress', () {
    test('tracks cooling-off days and ready state', () {
      final ref = DateTime(2026, 12, 16);
      const wish = WishItem(
        id: 'w1',
        name: 'Ricoh GR IV',
        brand: 'Ricoh',
        category: '摄影',
        price: 7300,
        createdDate: '2026-12-01',
        coolDays: 14,
      );

      expect(wish.waitedDays(ref), 15);
      expect(wish.isReady(ref), isTrue);
      expect(wish.progress(ref), 1.0);
      expect(wish.estimatedDailyCost, closeTo(20.0, 0.01));
    });
  });

  group('isNewerSemver', () {
    test('compares semantic versions accurately', () {
      expect(isNewerSemver('0.2.0', '0.1.0'), isTrue);
      expect(isNewerSemver('v0.2.1', '0.2.0'), isTrue);
      expect(isNewerSemver('0.2.0', '0.2.0'), isFalse);
      expect(isNewerSemver('0.1.9', '0.2.0'), isFalse);
      expect(isNewerSemver('1.0.0', '0.9.9'), isTrue);
    });
  });
}
