import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/models/item.dart';
import '../../domain/models/wish.dart';
import 'api_client.dart';

class LocalStorageService {
  static const _kSnapshot = 'guiwu_snapshot_v1';
  static const _kServerUrl = 'guiwu_server_url';
  static const _kApiToken = 'guiwu_api_token';
  static const _kDarkMode = 'guiwu_dark_mode';

  Future<GuiwuSnapshot> loadSnapshot() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kSnapshot);
    if (raw != null && raw.isNotEmpty) {
      try {
        return GuiwuSnapshot.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      } catch (_) {}
    }
    final seeded = createSeedSnapshot();
    await saveSnapshot(seeded);
    return seeded;
  }

  Future<void> saveSnapshot(GuiwuSnapshot snapshot) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kSnapshot, jsonEncode(snapshot.toJson()));
  }

  Future<ServerConfig> loadServerConfig() async {
    final prefs = await SharedPreferences.getInstance();
    return ServerConfig(
      baseUrl: prefs.getString(_kServerUrl) ?? '',
      apiToken: prefs.getString(_kApiToken) ?? '',
    );
  }

  Future<void> saveServerConfig(ServerConfig config) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kServerUrl, config.baseUrl.trim());
    await prefs.setString(_kApiToken, config.apiToken.trim());
  }

  Future<bool> loadDarkMode() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_kDarkMode) ?? false;
  }

  Future<void> saveDarkMode(bool isDark) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kDarkMode, isDark);
  }

  GuiwuSnapshot createSeedSnapshot() {
    return const GuiwuSnapshot(
      items: [
        AssetItem(
          id: 'seed_macbook',
          name: 'MacBook Pro 14"',
          brand: 'Apple',
          category: '数码',
          price: 16999,
          purchaseDate: '2024-11-12',
          status: ItemStatus.active,
          room: '书房',
          container: '胡桃木升降桌',
          warrantyEnd: '2027-11-12',
          serialNumber: 'C02X94KMQ05P',
          channel: 'Apple 官网',
          note: '主力工作机，三年 AppleCare+ 很安心。',
          imageUrl: 'asset:assets/samples/laptop_360.jpg',
          extras: [
            ItemExtra(
              id: 'ex_ac',
              itemId: 'seed_macbook',
              name: 'AppleCare+ 延保',
              amount: 1999,
              date: '2024-11-12',
            ),
          ],
        ),
        AssetItem(
          id: 'seed_camera',
          name: 'A7C II + 35mm',
          brand: 'Sony',
          category: '摄影',
          price: 21600,
          purchaseDate: '2025-05-01',
          status: ItemStatus.active,
          room: '书房',
          container: '电子防潮箱',
          warrantyEnd: '2027-05-01',
          serialNumber: 'SN-A7C2-883920',
          channel: '索尼直营店',
          note: '挂机 35mm 扫街与旅行记录，轻便克制。',
          imageUrl: 'asset:assets/samples/camera_360.jpg',
          extras: [
            ItemExtra(
              id: 'ex_uv',
              itemId: 'seed_camera',
              name: 'B+W 保护镜与皮质肩带',
              amount: 580,
              date: '2025-05-03',
            ),
          ],
        ),
        AssetItem(
          id: 'seed_coffee',
          name: '意式浓缩咖啡机',
          brand: 'Breville',
          category: '生活',
          price: 5680,
          purchaseDate: '2024-03-10',
          status: ItemStatus.active,
          room: '客厅',
          container: '餐边柜咖啡角',
          warrantyEnd: '2026-03-10',
          serialNumber: 'BRV-878-44102',
          channel: '官方旗舰店',
          note: '每天清晨一杯澳白，早已替代外带咖啡。',
          imageUrl: 'asset:assets/samples/coffee_360.jpg',
          extras: [
            ItemExtra(
              id: 'ex_tamper',
              itemId: 'seed_coffee',
              name: '定力粉锤与布粉器',
              amount: 420,
              date: '2024-03-15',
            ),
          ],
        ),
        AssetItem(
          id: 'seed_watch',
          name: 'Watch Ultra 2',
          brand: 'Apple',
          category: '穿戴',
          price: 5899,
          purchaseDate: '2025-01-15',
          status: ItemStatus.active,
          room: '卧室',
          container: '床头托盘',
          warrantyEnd: '2027-01-15',
          serialNumber: 'AWU2-7721K9',
          channel: 'Apple Store',
          note: '跑步配速与日常睡眠记录，留意保修到期日。',
          imageUrl: 'asset:assets/samples/watch_360.jpg',
        ),
        AssetItem(
          id: 'seed_earbuds',
          name: 'AirPods Pro 2',
          brand: 'Apple',
          category: '数码',
          price: 1599,
          purchaseDate: '2023-10-20',
          status: ItemStatus.active,
          room: '随身',
          container: '通勤背包前袋',
          warrantyEnd: '2025-10-20',
          serialNumber: 'H2ML901X1059',
          channel: '京东自营',
          note: '使用率最高的随身物件，日均早已跌破两元。',
          imageUrl: 'asset:assets/samples/earbuds_360.jpg',
        ),
        AssetItem(
          id: 'seed_chair',
          name: 'Embody 人体工学椅',
          brand: 'Herman Miller',
          category: '家居',
          price: 11800,
          purchaseDate: '2023-06-18',
          status: ItemStatus.active,
          room: '书房',
          container: '办公区',
          warrantyEnd: '2035-06-18',
          serialNumber: 'HM-EMB-230618',
          channel: '授权经销商',
          note: '十二年质保，对久坐最值得的一笔长期投资。',
          imageUrl: 'asset:assets/samples/chair_360.jpg',
        ),
        AssetItem(
          id: 'seed_keyboard',
          name: 'HHKB Type-S 静电容',
          brand: 'PFU',
          category: '数码',
          price: 2180,
          purchaseDate: '2022-11-11',
          status: ItemStatus.active,
          room: '书房',
          container: '胡桃木升降桌',
          warrantyEnd: '2024-11-11',
          serialNumber: 'PD-KB800WS-991',
          channel: '官方旗舰店',
          note: '无刻雪白配色，服役四年手感如初。',
          imageUrl: 'asset:assets/samples/keyboard_360.jpg',
        ),
        AssetItem(
          id: 'seed_luggage',
          name: 'Classic Cabin 登机箱',
          brand: 'Rimowa',
          category: '出行',
          price: 8950,
          purchaseDate: '2024-08-22',
          status: ItemStatus.idle,
          room: '储物间',
          container: '上层隔板',
          warrantyEnd: '2099-12-31',
          serialNumber: 'RIM-832536',
          channel: '专柜购入',
          note: '终身质保，今年出差变少暂时闲置。',
          imageUrl: 'asset:assets/samples/luggage_360.jpg',
        ),
        AssetItem(
          id: 'seed_iphone',
          name: 'iPhone 15 Pro 256G',
          brand: 'Apple',
          category: '数码',
          price: 8999,
          purchaseDate: '2023-09-22',
          status: ItemStatus.retired,
          room: '已退役',
          container: '二手转出',
          warrantyEnd: '2024-09-22',
          serialNumber: 'F2L99210P',
          channel: 'Apple Store',
          note: '完整陪伴三年后置换新机。',
          imageUrl: 'asset:assets/samples/earbuds_360.jpg',
          recovered: 4200,
          retiredDate: '2026-09-25',
          retiredReason: '转卖',
        ),
      ],
      wishes: [
        WishItem(
          id: 'seed_w1',
          name: 'Ricoh GR IV',
          brand: 'Ricoh',
          category: '摄影',
          price: 7999,
          createdDate: '2026-12-05',
          coolDays: 14,
          reason: '随身放进外套口袋的扫街机，弥补全画幅偏重的问题。',
          imageUrl: 'asset:assets/samples/camera_360.jpg',
        ),
        WishItem(
          id: 'seed_w2',
          name: 'Sculptor 064s 磨豆机',
          brand: 'Timemore',
          category: '生活',
          price: 2999,
          createdDate: '2026-11-12',
          coolDays: 30,
          reason: '意式手冲兼顾，冷静满 30 天仍觉得刚需。',
          imageUrl: 'asset:assets/samples/coffee_360.jpg',
        ),
      ],
      savedAmount: 4650,
      resistedCount: 3,
    );
  }
}
