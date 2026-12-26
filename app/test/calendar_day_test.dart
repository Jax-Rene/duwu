import 'package:duwu_app/domain/models/item.dart';
import 'package:duwu_app/domain/models/wish.dart';
import 'package:duwu_app/ui/features/app_view_model.dart';
import 'package:duwu_app/ui/features/items/item_detail_page.dart';
import 'package:flutter_test/flutter_test.dart';

AssetItem _makeItem({
  String id = 'it_1',
  String name = '测试物品',
  double price = 300,
  String purchaseDate = '2026-03-01',
  ItemStatus status = ItemStatus.active,
  String warrantyEnd = '',
  int maintenanceDays = 0,
  String lastMaintainedDate = '',
  double recovered = 0,
  String retiredDate = '',
  List<ItemExtra> extras = const [],
}) {
  return AssetItem(
    id: id,
    name: name,
    brand: 'TestBrand',
    category: '数码',
    price: price,
    purchaseDate: purchaseDate,
    status: status,
    room: '书房',
    container: '桌面',
    warrantyEnd: warrantyEnd,
    maintenanceDays: maintenanceDays,
    lastMaintainedDate: lastMaintainedDate,
    recovered: recovered,
    retiredDate: retiredDate,
    extras: extras,
  );
}

WishItem _makeWish({
  String id = 'w_1',
  String name = '测试心愿',
  double price = 1000,
  String createdDate = '2026-03-01',
  int coolDays = 14,
  WishStatus status = WishStatus.waiting,
}) {
  return WishItem(
    id: id,
    name: name,
    brand: 'TestBrand',
    category: '数码',
    price: price,
    createdDate: createdDate,
    coolDays: coolDays,
    status: status,
  );
}

void main() {
  test('late catch-ups never cross midnight or displace the next day', () {
    // March 8 includes the spring transition in Pacific time. Each item
    // contributes both a seven-day warranty alert and a maintenance alert.
    List<DateTime> triggers(DateTime now) => buildScheduledReminders(
      enabled: true,
      warrantyAlerts: true,
      wishAlerts: true,
      maintenanceAlerts: true,
      inUseItems: [
        _makeItem(id: 'today', warrantyEnd: '2026-03-15', maintenanceDays: 7),
        _makeItem(
          id: 'tomorrow',
          warrantyEnd: '2026-03-16',
          maintenanceDays: 8,
        ),
        _makeItem(id: 'thirty', warrantyEnd: '2026-04-07'),
      ],
      wishes: [
        _makeWish(id: 'today', coolDays: 7),
        _makeWish(id: 'tomorrow', coolDays: 8),
      ],
      reference: now,
    ).map((r) => DateTime.fromMillisecondsSinceEpoch(r.triggerAtMs)).toList();

    final future = [
      ...List.filled(3, DateTime(2026, 3, 9, 9, 30)),
      // The 7-day alert for the item whose 30-day alert is due today.
      DateTime(2026, 3, 31, 9, 30),
    ];
    expect(triggers(DateTime(2026, 3, 8, 23, 57, 59)), [
      ...List.filled(4, DateTime(2026, 3, 8, 23, 59, 59)),
      ...future,
    ]);
    expect(triggers(DateTime(2026, 3, 8, 23, 58)), future);
    expect(triggers(DateTime(2026, 3, 8, 23, 59, 59)), future);
    expect(triggers(DateTime(2026, 3, 9)), future);
  });

  group('Calendar-day helpers across DST and local midnight boundaries', () {
    test(
      'handles spring-forward and fall-back transitions without truncation',
      () {
        // America/Los_Angeles 2026 spring-forward (23h day: 2026-03-08).
        expect(calendarDayDiff(DateTime(2026, 3, 8), DateTime(2026, 3, 9)), 1);
        expect(calendarDayDiff(DateTime(2026, 3, 9), DateTime(2026, 3, 8)), -1);
        expect(
          calendarDayDiff(DateTime(2026, 3, 1), DateTime(2026, 3, 31)),
          30,
        );
        final springPlus = addCalendarDays(DateTime(2026, 3, 8), 1);
        expect(
          (springPlus.year, springPlus.month, springPlus.day),
          (2026, 3, 9),
        );
        final springMinus = addCalendarDays(DateTime(2026, 3, 15), -7);
        expect(
          (springMinus.year, springMinus.month, springMinus.day),
          (2026, 3, 8),
        );

        // America/Los_Angeles 2026 fall-back (25h day: 2026-11-01).
        expect(
          calendarDayDiff(DateTime(2026, 11, 1), DateTime(2026, 11, 2)),
          1,
        );
        expect(
          calendarDayDiff(DateTime(2026, 11, 2), DateTime(2026, 11, 1)),
          -1,
        );
        final fallPlus = addCalendarDays(DateTime(2026, 11, 1), 1);
        expect((fallPlus.year, fallPlus.month, fallPlus.day), (2026, 11, 2));
        final fallSpan = addCalendarDays(DateTime(2026, 10, 20), 30);
        expect((fallSpan.year, fallSpan.month, fallSpan.day), (2026, 11, 19));
        final fallMinus = addCalendarDays(DateTime(2026, 11, 5), -7);
        expect(
          (fallMinus.year, fallMinus.month, fallMinus.day),
          (2026, 10, 29),
        );
      },
    );

    test('uses local Y/M/D without converting instant to UTC', () {
      // Late-night local time (23:59 in negative UTC offsets is next day in UTC)
      // and early-morning local time (00:01 in positive UTC offsets is prev day in UTC).
      expect(
        calendarDayDiff(
          DateTime(2026, 3, 8, 0, 1),
          DateTime(2026, 3, 8, 23, 59),
        ),
        0,
      );
      expect(
        calendarDayDiff(
          DateTime(2026, 3, 8, 23, 59, 59),
          DateTime(2026, 3, 9, 0, 0, 1),
        ),
        1,
      );
    });
  });

  group('Warranty expiry today, before, after, and lifetime rules', () {
    test('includes expiry day and disappears the next day', () {
      final item = _makeItem(
        purchaseDate: '2025-03-09',
        warrantyEnd: '2026-03-09',
      );

      // 46 days before expiry: outside attention window.
      final day46Before = DateTime(2026, 1, 22, 12, 0);
      expect(item.warrantyDaysLeft(day46Before), 46);
      expect(item.needsAttention(day46Before), isFalse);
      expect(shouldHighlightWarranty(item, day46Before), isFalse);
      expect(formatWarrantyStatusText(item, day46Before), '2026-03-09（剩 46 天）');

      // 45 days before expiry: enters attention window.
      final day45Before = DateTime(2026, 1, 23, 12, 0);
      expect(item.warrantyDaysLeft(day45Before), 45);
      expect(item.needsAttention(day45Before), isTrue);
      expect(shouldHighlightWarranty(item, day45Before), isTrue);
      expect(formatWarrantyStatusText(item, day45Before), '2026-03-09（剩 45 天）');

      // Day before expiry across spring-forward DST, late at night local time.
      final dayBeforeLate = DateTime(2026, 3, 8, 23, 30);
      expect(item.warrantyDaysLeft(dayBeforeLate), 1);
      expect(item.needsAttention(dayBeforeLate), isTrue);
      expect(shouldHighlightWarranty(item, dayBeforeLate), isTrue);
      expect(
        formatWarrantyStatusText(item, dayBeforeLate),
        '2026-03-09（剩 1 天）',
      );

      // Expiry day itself (both early morning and late night).
      for (final today in [
        DateTime(2026, 3, 9, 0, 5),
        DateTime(2026, 3, 9, 23, 55),
      ]) {
        expect(item.warrantyDaysLeft(today), 0);
        expect(item.needsAttention(today), isTrue);
        expect(shouldHighlightWarranty(item, today), isTrue);
        expect(formatWarrantyStatusText(item, today), '2026-03-09（今日到期）');
      }

      // Day after expiry: disappears from attention and shows expired text.
      final dayAfterEarly = DateTime(2026, 3, 10, 0, 5);
      expect(item.warrantyDaysLeft(dayAfterEarly), -1);
      expect(item.needsAttention(dayAfterEarly), isFalse);
      expect(shouldHighlightWarranty(item, dayAfterEarly), isFalse);
      expect(formatWarrantyStatusText(item, dayAfterEarly), '已过保（2026-03-09）');
    });

    test(
      'DST spring-forward does not treat yesterday expiry as today or 46d as 45d',
      () {
        final expiredOnDst = _makeItem(warrantyEnd: '2026-03-08');
        final nextDay = DateTime(2026, 3, 9, 8, 0);
        expect(expiredOnDst.warrantyDaysLeft(nextDay), -1);
        expect(expiredOnDst.needsAttention(nextDay), isFalse);
        expect(
          formatWarrantyStatusText(expiredOnDst, nextDay),
          '已过保（2026-03-08）',
        );

        final day46AcrossDst = _makeItem(warrantyEnd: '2026-04-23');
        final dstMorning = DateTime(2026, 3, 8, 8, 0);
        expect(day46AcrossDst.warrantyDaysLeft(dstMorning), 46);
        expect(day46AcrossDst.needsAttention(dstMorning), isFalse);

        final day45AcrossDst = _makeItem(warrantyEnd: '2026-04-22');
        expect(day45AcrossDst.warrantyDaysLeft(dstMorning), 45);
        expect(day45AcrossDst.needsAttention(dstMorning), isTrue);
      },
    );

    test(
      'preserves 2099 lifetime warranty rule and empty/invalid handling',
      () {
        final lifetime = _makeItem(warrantyEnd: '2099-12-31');
        final ref = DateTime(2026, 3, 8, 12, 0);
        expect(lifetime.warrantyDaysLeft(ref), 99999);
        expect(lifetime.warrantyDaysLeft(DateTime(2099, 12, 31)), 99999);
        expect(lifetime.needsAttention(ref), isFalse);
        expect(shouldHighlightWarranty(lifetime, ref), isFalse);
        expect(formatWarrantyStatusText(lifetime, ref), '终身质保');

        final noWarranty = _makeItem(warrantyEnd: '');
        expect(noWarranty.warrantyDaysLeft(ref), isNull);
        expect(noWarranty.needsAttention(ref), isFalse);
        expect(formatWarrantyStatusText(noWarranty, ref), '无记录');

        final badWarranty = _makeItem(warrantyEnd: 'not-a-date');
        expect(badWarranty.warrantyDaysLeft(ref), isNull);
        expect(badWarranty.needsAttention(ref), isFalse);
      },
    );

    test('only the promised 30d and 7d reminders fire, across DST', () {
      final camera = _makeItem(name: '相机', warrantyEnd: '2026-03-15');
      List<DateTime> triggers(AssetItem item, DateTime reference) =>
          buildScheduledReminders(
                enabled: true,
                warrantyAlerts: true,
                wishAlerts: false,
                maintenanceAlerts: false,
                inUseItems: [item],
                wishes: const [],
                reference: reference,
              )
              .map((r) => DateTime.fromMillisecondsSinceEpoch(r.triggerAtMs))
              .toList();
      expect(triggers(camera, DateTime(2026, 2, 1)), [
        DateTime(2026, 2, 13, 9, 30),
        DateTime(2026, 3, 8, 9, 30),
      ]);
      expect(triggers(camera, DateTime(2026, 3, 15, 8)), isEmpty);
      expect(triggers(camera, DateTime(2026, 3, 16, 8)), isEmpty);
      expect(
        triggers(_makeItem(warrantyEnd: '2026-11-03'), DateTime(2026, 10, 21)),
        [DateTime(2026, 10, 27, 9, 30)],
      );
      expect(
        triggers(_makeItem(warrantyEnd: '2099-01-01'), DateTime(2098, 12, 1)),
        isEmpty,
      );
    });
  });

  group('Leap-year February transitions', () {
    test('handles leap year 2024 and common year 2025 accurately', () {
      final leapItem = _makeItem(
        purchaseDate: '2024-02-28',
        warrantyEnd: '2024-02-29',
        maintenanceDays: 30,
        lastMaintainedDate: '2024-02-01',
      );
      expect(leapItem.heldDays(DateTime(2024, 3, 1)), 2);
      expect(leapItem.warrantyDaysLeft(DateTime(2024, 2, 29, 23, 0)), 0);
      expect(leapItem.needsAttention(DateTime(2024, 2, 29)), isTrue);
      expect(
        formatWarrantyStatusText(leapItem, DateTime(2024, 2, 29)),
        '2024-02-29（今日到期）',
      );
      expect(leapItem.warrantyDaysLeft(DateTime(2024, 3, 1)), -1);
      expect(
        formatWarrantyStatusText(leapItem, DateTime(2024, 3, 1)),
        '已过保（2024-02-29）',
      );
      // 2024-02-01 + 30 calendar days = 2024-03-02 (Feb has 29 days).
      expect(leapItem.maintenanceDaysLeft(DateTime(2024, 3, 1)), 1);
      expect(leapItem.maintenanceDaysLeft(DateTime(2024, 3, 2)), 0);

      final commonItem = _makeItem(
        purchaseDate: '2025-02-28',
        warrantyEnd: '2025-03-01',
        maintenanceDays: 30,
        lastMaintainedDate: '2025-02-01',
      );
      expect(commonItem.heldDays(DateTime(2025, 3, 1)), 1);
      expect(commonItem.warrantyDaysLeft(DateTime(2025, 2, 28)), 1);
      // 2025-02-01 + 30 calendar days = 2025-03-03 (Feb has 28 days).
      expect(commonItem.maintenanceDaysLeft(DateTime(2025, 3, 2)), 1);
      expect(commonItem.maintenanceDaysLeft(DateTime(2025, 3, 3)), 0);

      // Full-year leap vs common year span.
      expect(
        _makeItem(purchaseDate: '2024-01-01').heldDays(DateTime(2025, 1, 1)),
        366,
      );
      expect(
        _makeItem(purchaseDate: '2025-01-01').heldDays(DateTime(2026, 1, 1)),
        365,
      );

      // Wish cooling across leap February vs common February.
      final leapWish = _makeWish(createdDate: '2024-02-20', coolDays: 14);
      expect(leapWish.waitedDays(DateTime(2024, 3, 4)), 13);
      expect(leapWish.isReady(DateTime(2024, 3, 4)), isFalse);
      expect(leapWish.waitedDays(DateTime(2024, 3, 5)), 14);
      expect(leapWish.isReady(DateTime(2024, 3, 5)), isTrue);

      final commonWish = _makeWish(createdDate: '2025-02-20', coolDays: 14);
      expect(commonWish.waitedDays(DateTime(2025, 3, 5)), 13);
      expect(commonWish.isReady(DateTime(2025, 3, 5)), isFalse);
      expect(commonWish.waitedDays(DateTime(2025, 3, 6)), 14);
      expect(commonWish.isReady(DateTime(2025, 3, 6)), isTrue);
    });
  });

  group('Wishlist cooling days and reminders across DST', () {
    test(
      'clamps minimum waitedDays to 1 and crosses spring-forward accurately',
      () {
        final wish = _makeWish(createdDate: '2026-03-01', coolDays: 14);

        expect(wish.waitedDays(DateTime(2026, 3, 1)), 1);
        expect(wish.waitedDays(DateTime(2026, 2, 20)), 1);
        expect(wish.waitedDays(DateTime(2026, 3, 14)), 13);
        expect(wish.remainingCoolDays(DateTime(2026, 3, 14)), 1);
        expect(wish.isReady(DateTime(2026, 3, 14)), isFalse);

        // Crossing 2026-03-08 spring-forward must still yield 14 days on Mar 15.
        final matureDate = DateTime(2026, 3, 15, 23, 30);
        expect(wish.waitedDays(matureDate), 14);
        expect(wish.remainingCoolDays(matureDate), 0);
        expect(wish.isReady(matureDate), isTrue);
        expect(wish.progress(matureDate), 1.0);

        // Day after maturity does not re-trigger reminder across spring-forward.
        final pastMature = buildScheduledReminders(
          enabled: true,
          warrantyAlerts: false,
          wishAlerts: true,
          maintenanceAlerts: false,
          inUseItems: const [],
          wishes: [wish],
          reference: DateTime(2026, 3, 16, 8, 0),
        );
        expect(pastMature, isEmpty);
      },
    );

    test(
      'schedules wish maturity alarm on exact calendar day across fall-back',
      () {
        final fallWish = _makeWish(
          id: 'w_fall',
          name: '胶片机',
          createdDate: '2026-10-25',
          coolDays: 14,
        );
        final scheduled = buildScheduledReminders(
          enabled: true,
          warrantyAlerts: false,
          wishAlerts: true,
          maintenanceAlerts: false,
          inUseItems: const [],
          wishes: [fallWish],
          reference: DateTime(2026, 10, 30, 8, 0),
        );
        expect(scheduled, hasLength(1));
        expect(scheduled.single.title, '心愿冷静期已满 · 胶片机');
        expect(
          DateTime.fromMillisecondsSinceEpoch(scheduled.single.triggerAtMs),
          DateTime(2026, 11, 8, 9, 30),
        );
      },
    );
  });

  group('Maintenance cycle calculations, display text, and reminders', () {
    test(
      'handles due today, overdue, upcoming, and DST spring-forward / fall-back',
      () {
        final springMaint = _makeItem(
          id: 'm_spring',
          name: '净水器滤芯',
          purchaseDate: '2025-01-01',
          maintenanceDays: 10,
          lastMaintainedDate: '2026-03-01',
        );
        expect(springMaint.maintenanceDaysLeft(DateTime(2026, 3, 3)), 8);
        expect(springMaint.isMaintenanceDue(DateTime(2026, 3, 3)), isFalse);
        expect(
          formatMaintenanceStatusText(springMaint, DateTime(2026, 3, 3)),
          '每 10 天 · 剩 8 天',
        );

        expect(springMaint.maintenanceDaysLeft(DateTime(2026, 3, 4)), 7);
        expect(springMaint.isMaintenanceDue(DateTime(2026, 3, 4)), isTrue);
        expect(springMaint.needsAttention(DateTime(2026, 3, 4)), isTrue);

        // Due today: 0 days left shows 今日到期 instead of 已到期 0 天.
        expect(springMaint.maintenanceDaysLeft(DateTime(2026, 3, 11)), 0);
        expect(springMaint.isMaintenanceDue(DateTime(2026, 3, 11)), isTrue);
        expect(
          formatMaintenanceStatusText(springMaint, DateTime(2026, 3, 11)),
          '每 10 天 · 今日到期',
        );

        // Overdue by 1 day across spring-forward.
        expect(springMaint.maintenanceDaysLeft(DateTime(2026, 3, 12)), -1);
        expect(springMaint.isMaintenanceDue(DateTime(2026, 3, 12)), isTrue);
        expect(
          formatMaintenanceStatusText(springMaint, DateTime(2026, 3, 12)),
          '每 10 天 · 已到期 1 天',
        );

        // Fall-back DST: 2026-10-20 + 30 days = 2026-11-19.
        final fallMaint = _makeItem(
          id: 'm_fall',
          name: '咖啡机除垢',
          purchaseDate: '2026-10-20',
          maintenanceDays: 30,
        );
        expect(fallMaint.maintenanceDaysLeft(DateTime(2026, 11, 18)), 1);
        expect(fallMaint.maintenanceDaysLeft(DateTime(2026, 11, 19)), 0);
        expect(
          formatMaintenanceStatusText(fallMaint, DateTime(2026, 11, 19)),
          '每 30 天 · 今日到期',
        );
        expect(fallMaint.maintenanceDaysLeft(DateTime(2026, 11, 20)), -1);

        final fallMaintReminders = buildScheduledReminders(
          enabled: true,
          warrantyAlerts: false,
          wishAlerts: false,
          maintenanceAlerts: true,
          inUseItems: [fallMaint],
          wishes: const [],
          reference: DateTime(2026, 10, 30, 8, 0),
        );
        expect(fallMaintReminders, hasLength(1));
        expect(
          DateTime.fromMillisecondsSinceEpoch(
            fallMaintReminders.single.triggerAtMs,
          ),
          DateTime(2026, 11, 19, 9, 30),
        );

        // Disabled cycle returns null and empty display text.
        final noMaint = _makeItem(maintenanceDays: 0);
        expect(noMaint.maintenanceDaysLeft(DateTime(2026, 3, 10)), isNull);
        expect(noMaint.isMaintenanceDue(DateTime(2026, 3, 10)), isFalse);
        expect(formatMaintenanceStatusText(noMaint, DateTime(2026, 3, 10)), '');
      },
    );
  });

  group('Status rules, retirement freeze, and daily / 30-day monthly cost basis', () {
    test(
      'enforces minimum 1 held day and active/idle/retired attention rules',
      () {
        final ref = DateTime(2026, 3, 8, 12, 0);
        final sameDay = _makeItem(purchaseDate: '2026-03-08', price: 120);
        expect(sameDay.heldDays(ref), 1);
        expect(sameDay.dailyCost(ref), 120.0);

        final futurePurchase = _makeItem(
          purchaseDate: '2026-03-20',
          price: 120,
        );
        expect(futurePurchase.heldDays(ref), 1);
        expect(futurePurchase.dailyCost(ref), 120.0);

        final idleItem = _makeItem(status: ItemStatus.idle);
        expect(idleItem.needsAttention(ref), isTrue);

        final retiredUrgent = _makeItem(
          status: ItemStatus.retired,
          warrantyEnd: '2026-03-08',
          maintenanceDays: 7,
          lastMaintainedDate: '2026-02-01',
          retiredDate: '2026-03-05',
        );
        expect(retiredUrgent.needsAttention(ref), isFalse);
        expect(shouldHighlightWarranty(retiredUrgent, ref), isFalse);
        expect(retiredUrgent.maintenanceDaysLeft(ref), isNull);
        expect(
          buildScheduledReminders(
            enabled: true,
            warrantyAlerts: true,
            wishAlerts: true,
            maintenanceAlerts: true,
            inUseItems: [retiredUrgent],
            wishes: const [],
            reference: ref,
          ),
          isEmpty,
        );
      },
    );

    test('freezes heldDays and dailyCost on retiredDate across DST', () {
      // 2026-03-01 to 2026-03-31 crosses spring-forward DST -> exact 30 days.
      final retired = _makeItem(
        price: 300,
        purchaseDate: '2026-03-01',
        status: ItemStatus.retired,
        retiredDate: '2026-03-31',
        recovered: 60,
        extras: const [
          ItemExtra(
            id: 'ex_1',
            itemId: 'it_1',
            name: '保护壳',
            amount: 60,
            date: '2026-03-02',
          ),
        ],
      );
      expect(retired.netCost, 300.0);
      expect(retired.heldDays(DateTime(2026, 4, 15)), 30);
      expect(retired.dailyCost(DateTime(2026, 4, 15)), 10.0);
      // Advancing reference far into the future keeps heldDays and cost frozen.
      expect(retired.heldDays(DateTime(2028, 12, 31)), 30);
      expect(retired.dailyCost(DateTime(2028, 12, 31)), 10.0);

      // Same-day retirement keeps minimum 1 held day.
      final sameDayRetired = _makeItem(
        price: 150,
        purchaseDate: '2026-03-08',
        status: ItemStatus.retired,
        retiredDate: '2026-03-08',
      );
      expect(sameDayRetired.heldDays(DateTime(2026, 6, 1)), 1);
      expect(sameDayRetired.dailyCost(DateTime(2026, 6, 1)), 150.0);
    });

    test(
      'keeps dailyCost and 30-day monthly-equivalent basis exact across DST and leap months',
      () {
        // AssetItem exposes dailyCost (no standalone monthlyCost getter in model);
        // verify exact 30-calendar-day amortization and dailyCost * 30 across
        // spring-forward, fall-back, and leap February.
        final springItem = _makeItem(price: 300, purchaseDate: '2026-03-01');
        final springRef = DateTime(2026, 3, 31, 22, 0);
        expect(springItem.heldDays(springRef), 30);
        expect(springItem.dailyCost(springRef), closeTo(10.0, 1e-9));
        expect(springItem.dailyCost(springRef) * 30, closeTo(300.0, 1e-9));

        final fallItem = _makeItem(price: 300, purchaseDate: '2026-10-20');
        final fallRef = DateTime(2026, 11, 19, 22, 0);
        expect(fallItem.heldDays(fallRef), 30);
        expect(fallItem.dailyCost(fallRef), closeTo(10.0, 1e-9));
        expect(fallItem.dailyCost(fallRef) * 30, closeTo(300.0, 1e-9));

        final leapItem = _makeItem(price: 300, purchaseDate: '2024-02-01');
        final leapRef = DateTime(2024, 3, 2, 12, 0);
        expect(leapItem.heldDays(leapRef), 30);
        expect(leapItem.dailyCost(leapRef), closeTo(10.0, 1e-9));
        expect(leapItem.dailyCost(leapRef) * 30, closeTo(300.0, 1e-9));
      },
    );
  });
}
