import 'package:flutter_test/flutter_test.dart';
import 'package:duwu_app/data/repositories/duwu_repository.dart';
import 'package:duwu_app/data/services/api_client.dart';
import 'package:duwu_app/data/services/local_storage.dart';
import 'package:duwu_app/data/services/update_service.dart';
import 'package:duwu_app/data/services/widget_sync_service.dart';
import 'package:duwu_app/domain/models/item.dart';
import 'package:duwu_app/domain/models/wish.dart';
import 'package:duwu_app/ui/features/app_view_model.dart';
import 'package:duwu_app/ui/features/items/order_import_page.dart';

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

  group('AssetItem maintenance & receipts', () {
    test('calculates maintenance due state and serializes receiptUrls', () {
      final ref = DateTime(2026, 12, 20);
      const item = AssetItem(
        id: 'm1',
        name: '意式咖啡机',
        brand: 'Breville',
        category: '家居',
        price: 4500,
        purchaseDate: '2026-01-01',
        status: ItemStatus.active,
        room: '厨房',
        container: '吧台',
        receiptUrls: ['/uploads/invoice.jpg', '/uploads/warranty.png'],
        maintenanceDays: 90,
        lastMaintainedDate: '2026-09-25', // +90d = 2026-12-24 (4 days left)
      );

      expect(item.maintenanceDaysLeft(ref), 4);
      expect(item.isMaintenanceDue(ref), isTrue);
      expect(item.needsAttention(ref), isTrue);

      final roundTrip = AssetItem.fromJson(item.toJson());
      expect(roundTrip.receiptUrls, ['/uploads/invoice.jpg', '/uploads/warranty.png']);
      expect(roundTrip.maintenanceDays, 90);
      expect(roundTrip.lastMaintainedDate, '2026-09-25');
    });
  });

  group('DuwuSnapshot archivedWishes', () {
    test('preserves archivedWishes across JSON serialization', () {
      const snap = DuwuSnapshot(
        items: [],
        wishes: [],
        archivedWishes: [
          WishItem(
            id: 'w_old',
            name: '降噪耳机',
            brand: 'Sony',
            category: '数码',
            price: 1999,
            createdDate: '2026-11-01',
            coolDays: 14,
            status: WishStatus.abandoned,
          ),
        ],
        savedAmount: 1999,
        resistedCount: 1,
      );
      final parsed = DuwuSnapshot.fromJson(snap.toJson());
      expect(parsed.archivedWishes.length, 1);
      expect(parsed.archivedWishes.first.status, WishStatus.abandoned);
      expect(parsed.archivedWishes.first.remainingCoolDays(DateTime(2026, 11, 5)), 10);
    });
  });

  group('Hidden items isolation', () {
    test('serializes hidden flag and defaults to false for legacy payloads', () {
      final legacy = AssetItem.fromJson(const {
        'id': 'legacy_1',
        'name': '旧物件',
        'brand': 'Test',
        'category': '数码',
        'price': 500,
        'purchaseDate': '2026-01-01',
        'status': 'active',
        'room': '书房',
        'container': '',
      });
      expect(legacy.hidden, isFalse);

      final hiddenItem = legacy.copyWith(hidden: true);
      final roundTrip = AssetItem.fromJson(hiddenItem.toJson());
      expect(roundTrip.hidden, isTrue);
    });

    test('excludes hidden items from public totals, lists, and rooms', () async {
      final storage = _InMemoryStorage(
        const DuwuSnapshot(
          items: [
            AssetItem(
              id: 'pub_1',
              name: '公开笔记本',
              brand: 'Apple',
              category: '数码',
              price: 10000,
              purchaseDate: '2026-01-01',
              status: ItemStatus.active,
              room: '书房',
              container: '桌面',
              hidden: false,
            ),
            AssetItem(
              id: 'hid_1',
              name: '隐藏手办',
              brand: 'Secret',
              category: '兴趣',
              price: 4000,
              purchaseDate: '2026-01-01',
              status: ItemStatus.active,
              room: '私密柜',
              container: '暗格',
              hidden: true,
            ),
            AssetItem(
              id: 'hid_2',
              name: '隐藏退役物',
              brand: 'Secret',
              category: '兴趣',
              price: 1200,
              purchaseDate: '2025-01-01',
              status: ItemStatus.retired,
              room: '私密柜',
              container: '',
              recovered: 600,
              retiredDate: '2026-01-01',
              hidden: true,
            ),
          ],
          wishes: [],
          archivedWishes: [],
          savedAmount: 0,
          resistedCount: 0,
        ),
      );
      final repo = DuwuRepository(storage: storage, apiClient: ApiClient());
      await repo.init();
      final vm = AppViewModel(repository: repo);

      // Public scope strictly excludes hidden items
      expect(vm.allItems.map((e) => e.id).toList(), ['pub_1']);
      expect(vm.inUseItems.map((e) => e.id).toList(), ['pub_1']);
      expect(vm.filteredItems.map((e) => e.id).toList(), ['pub_1']);
      expect(vm.totalActiveValue, 10000);
      expect(vm.totalRecovered, 0);
      expect(vm.retiredCount, 0);
      expect(vm.existingRooms, ['书房']);

      // Hidden scope tracks hidden items and combined totals separately
      expect(vm.hiddenItems.length, 2);
      expect(vm.hiddenInUseItems.map((e) => e.id).toList(), ['hid_1']);
      expect(vm.hiddenRetiredCount, 1);
      expect(vm.hiddenActiveValue, 4000);
      expect(vm.combinedActiveValue, 14000);
      expect(vm.findItemById('hid_1')?.name, '隐藏手办');
    });
  });

  group('E-commerce clipboard detection', () {
    test('detects JD, Taobao, Dewu, Pinduoduo, Douyin Mall share links', () {
      expect(
        detectEcommerceSharePlatform('https://item.m.jd.com/product/10001234.html'),
        '京东',
      );
      expect(
        detectEcommerceSharePlatform('【淘宝】https://e.tb.cn/h.g8abc「索尼降噪耳机」点击链接'),
        '淘宝',
      );
      expect(
        detectEcommerceSharePlatform('【得物App】https://dw4.co/t/A/12345 Nike Dunk Low'),
        '得物',
      );
      expect(
        detectEcommerceSharePlatform('https://mobile.yangkeduo.com/goods.html?goods_id=123'),
        '拼多多',
      );
      expect(
        detectEcommerceSharePlatform('8.92 复制打开抖音商城，看看【好物】https://v.douyin.com/iR123/'),
        '抖音商城',
      );
      expect(
        detectEcommerceSharePlatform('【淘宝】￥AbC123DeF￥ 复制口令打开淘宝'),
        '淘宝',
      );
      expect(
        detectEcommerceSharePlatform(
          '【小红书】MVT运动速干长袖 😆 38xkyiZe78L 😆 https://xhslink.com/m/4RFuNsUFlgm 点击链接或者复制本条信息打开【小红书app】查看 CZ3581',
        ),
        '小红书',
      );
      expect(
        detectEcommerceSharePlatform('【小红书】MVT运动速干长袖 复制本条信息打开【小红书app】查看'),
        '小红书',
      );
      expect(
        detectEcommerceSharePlatform('【闲鱼】https://m.tb.cn/h.abc123 「富士X100VI」 点击链接直接打开'),
        '闲鱼',
      );
    });

    test('ignores ordinary non-shopping clipboard text', () {
      expect(detectEcommerceSharePlatform(''), isNull);
      expect(detectEcommerceSharePlatform('今天晚上去吃火锅'), isNull);
      expect(detectEcommerceSharePlatform('我昨天去了京东附近吃饭'), isNull);
      expect(detectEcommerceSharePlatform('我今天在小红书看了一篇游记'), isNull);
      expect(detectEcommerceSharePlatform('https://example.com/blog/hello'), isNull);
    });
  });

  group('buildWidgetPayload', () {
    test('excludes hidden/retired items and respects poolMode sorting', () {
      final ref = DateTime(2026, 12, 25);
      final items = [
        const AssetItem(
          id: 'old_cheap',
          name: 'HHKB',
          brand: 'PFU',
          category: '数码',
          price: 1000,
          purchaseDate: '2024-04-01', // ~1000d -> ~¥1/天
          status: ItemStatus.active,
          room: '书房',
          container: '桌面',
          imageUrl: '/uploads/hhkb.png',
        ),
        const AssetItem(
          id: 'new_pricey',
          name: 'Leica Q3',
          brand: 'Leica',
          category: '摄影',
          price: 4000,
          purchaseDate: '2026-12-15', // 10d -> ¥400/天
          status: ItemStatus.active,
          room: '书房',
          container: '防潮箱',
          imageUrl: '/uploads/q3.png',
        ),
        const AssetItem(
          id: 'secret',
          name: '私密物品',
          brand: 'X',
          category: '兴趣',
          price: 9999,
          purchaseDate: '2026-12-24',
          status: ItemStatus.active,
          room: '暗格',
          container: '',
          hidden: true,
        ),
        const AssetItem(
          id: 'gone',
          name: '已出掉',
          brand: 'X',
          category: '数码',
          price: 500,
          purchaseDate: '2025-01-01',
          status: ItemStatus.retired,
          room: '书房',
          container: '',
          retiredDate: '2026-01-01',
        ),
      ];
      final wishes = [
        const WishItem(
          id: 'w_soon',
          name: 'Sony 35mm',
          brand: 'Sony',
          category: '摄影',
          price: 8899,
          createdDate: '2026-12-15',
          coolDays: 14, // 4d left
        ),
        const WishItem(
          id: 'w_later',
          name: 'Rimowa',
          brand: 'Rimowa',
          category: '出行',
          price: 5400,
          createdDate: '2026-12-24',
          coolDays: 21, // 20d left
        ),
        const WishItem(
          id: 'w_done',
          name: '已放弃',
          brand: 'X',
          category: '数码',
          price: 1000,
          createdDate: '2026-12-01',
          coolDays: 7,
          status: WishStatus.abandoned,
        ),
      ];

      final byValue = buildWidgetPayload(
        items: items,
        wishes: wishes,
        savedAmount: 1000,
        resistedCount: 1,
        poolMode: 'value',
        reference: ref,
      );
      expect(byValue['inUseCount'], 2);
      expect(byValue['totalActiveValue'], 5000);
      expect((byValue['inUseCalc'] as List).length, 2);
      expect(
        (byValue['items'] as List).map((e) => (e as Map)['id']).toList(),
        ['old_cheap', 'new_pricey'],
      );
      expect(
        (byValue['wishes'] as List).map((e) => (e as Map)['id']).toList(),
        ['w_soon', 'w_later'],
      );

      final byRecent = buildWidgetPayload(
        items: items,
        wishes: wishes,
        savedAmount: 1000,
        resistedCount: 1,
        poolMode: 'recent',
        reference: ref,
      );
      expect(
        (byRecent['items'] as List).map((e) => (e as Map)['id']).toList(),
        ['new_pricey', 'old_cheap'],
      );
    });
  });
}

class _InMemoryStorage extends LocalStorageService {
  _InMemoryStorage(this._snapshot);

  DuwuSnapshot _snapshot;

  @override
  Future<DuwuSnapshot> loadSnapshot() async => _snapshot;

  @override
  Future<void> saveSnapshot(DuwuSnapshot snapshot) async {
    _snapshot = snapshot;
  }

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
