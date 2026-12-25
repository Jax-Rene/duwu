import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../data/repositories/duwu_repository.dart';
import '../../data/services/api_client.dart';
import '../../data/services/local_storage.dart';
import '../../data/services/native_bridge.dart';
import '../../data/services/widget_sync_service.dart';
import '../../domain/models/item.dart';
import '../../domain/models/wish.dart';
import '../core/formatters.dart';
import '../core/widgets.dart';

enum AssetSortMode { newest, priceDesc, dailyDesc, dailyAsc }

enum StatusScope { active, idle, retired }

class AppViewModel extends ChangeNotifier {
  AppViewModel({required DuwuRepository repository}) : _repo = repository;

  final DuwuRepository _repo;

  bool _initialized = false;
  bool _syncing = false;
  String? _lastSyncError;
  bool _privacyMode = false;
  bool _gridLayout = true;
  StatusScope _scope = StatusScope.active;
  String _category = '全部';
  String _searchQuery = '';
  AssetSortMode _sortMode = AssetSortMode.newest;

  bool get initialized => _initialized;
  bool get syncing => _syncing;
  String? get lastSyncError => _lastSyncError;
  int get pendingSyncCount => _repo.pendingSyncCount;
  ReminderSettings get reminderSettings => _repo.reminderSettings;
  WidgetPreferences get widgetPreferences => _repo.widgetPreferences;
  List<String> get customCategories => _repo.customCategories;

  /// All item categories (built-in + custom + any category already used by items).
  List<String> get itemCategories {
    final set = <String>{...kItemCategories, ..._repo.customCategories};
    for (final it in allItems) {
      final c = it.category.trim();
      if (c.isNotEmpty) set.add(c);
    }
    return set.toList();
  }

  /// Category filter tabs including leading '全部'.
  List<String> get allCategoryTabs => ['全部', ...itemCategories];

  ThemeMode get themeMode => _repo.themeMode;
  String get themeModeLabel {
    switch (_repo.themeMode) {
      case ThemeMode.light:
        return '浅色纸感';
      case ThemeMode.dark:
        return '深色墨黑';
      case ThemeMode.system:
        return '跟随系统';
    }
  }

  ServerConfig get serverConfig => _repo.serverConfig;
  bool get privacyMode => _privacyMode;
  bool get gridLayout => _gridLayout;
  StatusScope get scope => _scope;
  String get category => _category;
  String get searchQuery => _searchQuery;
  AssetSortMode get sortMode => _sortMode;

  /// Raw full inventory including hidden items (for lookup, dedup, backup).
  List<AssetItem> get rawAllItems => _repo.snapshot.items;

  /// Public items shown across Home, Spaces, Stats, Share Posters, Widget, and Reminders.
  List<AssetItem> get allItems =>
      _repo.snapshot.items.where((i) => !i.hidden).toList();

  /// Hidden items shown only inside the discreet HiddenItemsPage.
  List<AssetItem> get hiddenItems =>
      _repo.snapshot.items.where((i) => i.hidden).toList();

  List<AssetItem> get hiddenInUseItems =>
      hiddenItems.where((i) => i.status != ItemStatus.retired).toList();

  int get hiddenIdleCount =>
      hiddenItems.where((i) => i.status == ItemStatus.idle).length;

  int get hiddenRetiredCount =>
      hiddenItems.where((i) => i.status == ItemStatus.retired).length;

  double get hiddenActiveValue =>
      hiddenInUseItems.fold(0.0, (s, i) => s + i.totalInvested);

  double get hiddenDailyCost =>
      hiddenInUseItems.fold(0.0, (s, i) => s + i.dailyCost());

  double get combinedActiveValue => totalActiveValue + hiddenActiveValue;
  double get combinedDailyCost => totalDailyCost + hiddenDailyCost;

  List<WishItem> get wishes => _repo.snapshot.wishes;
  List<WishItem> get archivedWishes => _repo.snapshot.archivedWishes;
  double get savedAmount => _repo.snapshot.savedAmount;
  int get resistedCount => _repo.snapshot.resistedCount;

  List<AssetItem> get inUseItems =>
      allItems.where((i) => i.status != ItemStatus.retired).toList();

  int get idleCount => allItems.where((i) => i.status == ItemStatus.idle).length;
  int get retiredCount =>
      allItems.where((i) => i.status == ItemStatus.retired).length;

  double get totalActiveValue =>
      inUseItems.fold(0.0, (s, i) => s + i.totalInvested);

  double get totalDailyCost =>
      inUseItems.fold(0.0, (s, i) => s + i.dailyCost());

  double get totalRecovered =>
      allItems.fold(0.0, (s, i) => s + i.recovered);

  List<String> get existingRooms {
    final set = <String>{};
    for (final it in allItems) {
      final r = it.room.trim();
      if (r.isNotEmpty) set.add(r);
    }
    return set.toList();
  }

  List<AssetItem> get filteredItems {
    final q = _searchQuery.trim().toLowerCase();
    final list = allItems.where((it) {
      if (_scope == StatusScope.active && it.status == ItemStatus.retired) {
        return false;
      }
      if (_scope == StatusScope.idle && it.status != ItemStatus.idle) {
        return false;
      }
      if (_scope == StatusScope.retired && it.status != ItemStatus.retired) {
        return false;
      }
      if (_category != '全部' && it.category != _category) return false;
      if (q.isNotEmpty) {
        final extrasHay = it.extras.map((e) => e.name).join(' ');
        final hay =
            '${it.name} ${it.brand} ${it.room} ${it.container} ${it.category} '
            '${it.channel} ${it.serialNumber} ${it.note} $extrasHay'
                .toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList();

    list.sort((a, b) {
      switch (_sortMode) {
        case AssetSortMode.newest:
          return b.purchaseDate.compareTo(a.purchaseDate);
        case AssetSortMode.priceDesc:
          return b.totalInvested.compareTo(a.totalInvested);
        case AssetSortMode.dailyDesc:
          return b.dailyCost().compareTo(a.dailyCost());
        case AssetSortMode.dailyAsc:
          return a.dailyCost().compareTo(b.dailyCost());
      }
    });
    return list;
  }

  AssetItem? findItemById(String id) {
    for (final it in rawAllItems) {
      if (it.id == id) return it;
    }
    return null;
  }

  Future<void> init() async {
    await _repo.init();
    ProductPhotoStage.activeApiToken = _repo.serverConfig.apiToken;
    _initialized = true;
    notifyListeners();
    _pushNativeIntegrations();
    if (_repo.serverConfig.isConfigured) {
      await syncNow();
    }
  }

  void _pushNativeIntegrations() {
    _syncHomeWidget();
    _syncLocalReminders();
  }

  void _syncHomeWidget({bool syncPrivacy = false}) {
    final prefs = _repo.widgetPreferences;
    final payload = buildWidgetPayload(
      items: allItems,
      wishes: wishes,
      savedAmount: savedAmount,
      resistedCount: resistedCount,
      poolMode: prefs.poolMode,
    );
    final payloadJson = jsonEncode(payload);
    final privacy = syncPrivacy ? _privacyMode : prefs.defaultPrivacy;

    NativeBridgeService.instance.syncHomeWidgets(
      payloadJson: payloadJson,
      theme: prefs.theme,
      privacy: privacy,
      syncPrivacy: syncPrivacy,
    );

    // Cache thumbnails in background and refresh widgets if any changed
    () async {
      final nativeState = await NativeBridgeService.instance.getWidgetState();
      if (nativeState.thumbsDir.isEmpty) return;
      final changed = await WidgetSyncService.instance.syncThumbnails(
        thumbsDir: nativeState.thumbsDir,
        payload: payload,
        serverBaseUrl: _repo.serverConfig.baseUrl,
        apiToken: _repo.serverConfig.apiToken,
      );
      if (changed) {
        await NativeBridgeService.instance.syncHomeWidgets(
          payloadJson: payloadJson,
          theme: prefs.theme,
          privacy: privacy,
          syncPrivacy: false,
        );
      }
    }();
  }

  Future<void> updateWidgetPreferences(
    WidgetPreferences prefs, {
    bool syncPrivacy = false,
  }) async {
    await _repo.saveWidgetPreferences(prefs);
    final payload = buildWidgetPayload(
      items: allItems,
      wishes: wishes,
      savedAmount: savedAmount,
      resistedCount: resistedCount,
      poolMode: prefs.poolMode,
    );
    final payloadJson = jsonEncode(payload);
    await NativeBridgeService.instance.syncHomeWidgets(
      payloadJson: payloadJson,
      theme: prefs.theme,
      privacy: prefs.defaultPrivacy,
      syncPrivacy: syncPrivacy,
    );
    notifyListeners();

    final nativeState = await NativeBridgeService.instance.getWidgetState();
    if (nativeState.thumbsDir.isNotEmpty) {
      final changed = await WidgetSyncService.instance.syncThumbnails(
        thumbsDir: nativeState.thumbsDir,
        payload: payload,
        serverBaseUrl: _repo.serverConfig.baseUrl,
        apiToken: _repo.serverConfig.apiToken,
      );
      if (changed) {
        await NativeBridgeService.instance.syncHomeWidgets(
          payloadJson: payloadJson,
          theme: prefs.theme,
          privacy: prefs.defaultPrivacy,
          syncPrivacy: false,
        );
      }
    }
  }

  void _syncLocalReminders() {
    final settings = _repo.reminderSettings;
    if (!settings.enabled) {
      NativeBridgeService.instance.syncReminders(const []);
      return;
    }
    final now = DateTime.now();
    final reminders = <ScheduledReminder>[];

    int stableId(String key) => key.hashCode & 0x3fffffff;

    DateTime atNineAm(DateTime date) {
      final t = DateTime(date.year, date.month, date.day, 9, 30);
      if (t.isBefore(now)) {
        return now.add(const Duration(minutes: 2));
      }
      return t;
    }

    if (settings.warrantyAlerts) {
      for (final it in inUseItems) {
        final left = it.warrantyDaysLeft(now);
        if (left == null || left == 99999 || left < 0) continue;
        final end = DateTime.tryParse(it.warrantyEnd);
        if (end == null) continue;

        for (final daysBefore in [30, 7]) {
          final targetDay = end.subtract(Duration(days: daysBefore));
          final diffFromNow = targetDay.difference(DateTime(now.year, now.month, now.day)).inDays;
          if (diffFromNow >= 0 && diffFromNow <= 45) {
            reminders.add(
              ScheduledReminder(
                id: stableId('w_${it.id}_$daysBefore'),
                title: '保修即将到期 · ${it.name}',
                body: '距离保修截止（${it.warrantyEnd}）还剩 $daysBefore 天，如有小毛病可趁早售后。',
                triggerAtMs: atNineAm(targetDay).millisecondsSinceEpoch,
              ),
            );
          }
        }
      }
    }

    if (settings.wishAlerts) {
      for (final w in wishes) {
        final start = DateTime.tryParse(w.createdDate);
        if (start == null) continue;
        final matureDay = start.add(Duration(days: w.coolDays));
        final diff = matureDay.difference(DateTime(now.year, now.month, now.day)).inDays;
        if (diff >= 0 && diff <= 60) {
          reminders.add(
            ScheduledReminder(
              id: stableId('wish_${w.id}'),
              title: '心愿冷静期已满 · ${w.name}',
              body: '已冷静 ${w.coolDays} 天，现在决定是正式入手还是理性放弃？',
              triggerAtMs: atNineAm(matureDay).millisecondsSinceEpoch,
            ),
          );
        }
      }
    }

    if (settings.maintenanceAlerts) {
      for (final it in inUseItems) {
        final left = it.maintenanceDaysLeft(now);
        if (left == null) continue;
        final dueDate = DateTime(now.year, now.month, now.day).add(Duration(days: left));
        if (left >= 0 && left <= 60) {
          reminders.add(
            ScheduledReminder(
              id: stableId('maint_${it.id}'),
              title: '保养/耗材到期 · ${it.name}',
              body: '已到 ${it.maintenanceDays} 天保养周期，记得清洁或更换耗材后在渡物打卡。',
              triggerAtMs: atNineAm(dueDate).millisecondsSinceEpoch,
            ),
          );
        }
      }
    }

    // Cap at 40 alarms to stay super lightweight for Android AlarmManager
    reminders.sort((a, b) => a.triggerAtMs.compareTo(b.triggerAtMs));
    NativeBridgeService.instance.syncReminders(reminders.take(40).toList());
  }

  Future<void> updateReminderSettings(ReminderSettings settings) async {
    await _repo.saveReminderSettings(settings);
    if (settings.enabled) {
      await NativeBridgeService.instance.requestNotificationPermission();
    }
    _syncLocalReminders();
    notifyListeners();
  }

  Future<void> addCustomCategory(String name) async {
    final clean = name.trim();
    if (clean.isEmpty || clean == '全部') return;
    if (kItemCategories.contains(clean) || _repo.customCategories.contains(clean)) {
      return;
    }
    await _repo.saveCustomCategories([..._repo.customCategories, clean]);
    notifyListeners();
  }

  Future<void> removeCustomCategory(String name) async {
    final next = _repo.customCategories.where((c) => c != name).toList();
    await _repo.saveCustomCategories(next);
    if (_category == name) _category = '全部';
    notifyListeners();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    await _repo.setThemeMode(mode);
    notifyListeners();
  }

  Future<void> cycleThemeMode() async {
    final next = switch (_repo.themeMode) {
      ThemeMode.system => ThemeMode.light,
      ThemeMode.light => ThemeMode.dark,
      ThemeMode.dark => ThemeMode.system,
    };
    await setThemeMode(next);
  }

  void togglePrivacy() {
    _privacyMode = !_privacyMode;
    _syncHomeWidget(syncPrivacy: true);
    notifyListeners();
  }

  void toggleLayout() {
    _gridLayout = !_gridLayout;
    notifyListeners();
  }

  void setScope(StatusScope scope) {
    _scope = scope;
    notifyListeners();
  }

  void setCategory(String cat) {
    _category = cat;
    notifyListeners();
  }

  void setSearchQuery(String q) {
    _searchQuery = q;
    notifyListeners();
  }

  void setSortMode(AssetSortMode mode) {
    _sortMode = mode;
    notifyListeners();
  }

  Future<void> verifyAndBindServer(ServerConfig cfg) async {
    await _repo.verifyAuthAndFetch(cfg);
    await _repo.saveServerConfig(cfg);
    ProductPhotoStage.activeApiToken = cfg.apiToken;
    notifyListeners();
    await syncNow();
  }

  Future<bool> syncNow() async {
    if (!_repo.serverConfig.isConfigured) return false;
    _syncing = true;
    _lastSyncError = null;
    notifyListeners();
    try {
      await _repo.syncWithServer();
      _pushNativeIntegrations();
      return true;
    } catch (e) {
      _lastSyncError = e.toString();
      return false;
    } finally {
      _syncing = false;
      notifyListeners();
    }
  }

  Future<AiConfigStatus> getAiConfig() => _repo.getAiConfig();

  Future<AiConfigStatus> saveAiConfig({
    String? apiKey,
    String? imageModel,
    String? visionModel,
  }) =>
      _repo.saveAiConfig(
        apiKey: apiKey,
        imageModel: imageModel,
        visionModel: visionModel,
      );

  Future<AiRecognizeResult> recognizePhoto(File file) =>
      _repo.recognizePhoto(file);

  Future<ParseOrdersResponse> parseOrderScreenshot(File file) =>
      _repo.parseOrderScreenshot(file);

  Future<ParsedLinkItem> parseEcommerceLink(
    String text, {
    bool generateSticker = true,
  }) =>
      _repo.parseEcommerceLink(text, generateSticker: generateSticker);

  Future<ResaleCopyResult> generateResaleCopy(
    AssetItem item, {
    String platform = '闲鱼',
    String condition = '95新，功能完好',
  }) =>
      _repo.generateResaleCopy(item, platform: platform, condition: condition);

  Future<String> generateSticker({
    required String name,
    String brand = '',
    String category = '',
  }) =>
      _repo.generateSticker(name: name, brand: brand, category: category);

  Future<String?> uploadPhoto(File file) => _repo.uploadPhoto(file);

  Future<void> saveItem(AssetItem item) async {
    await _repo.upsertItem(item);
    _pushNativeIntegrations();
    notifyListeners();
  }

  Future<void> addExtra(String itemId, String name, double amount) async {
    final extra = ItemExtra(
      id: 'ex_${DateTime.now().millisecondsSinceEpoch}',
      itemId: itemId,
      name: name,
      amount: amount,
      date: formatTodayIso(),
    );
    await _repo.addExtra(itemId, extra);
    _pushNativeIntegrations();
    notifyListeners();
  }

  Future<void> updateExtra(String itemId, ItemExtra extra) async {
    await _repo.updateExtra(itemId, extra);
    _pushNativeIntegrations();
    notifyListeners();
  }

  Future<void> deleteExtra(String itemId, String extraId) async {
    await _repo.deleteExtra(itemId, extraId);
    _pushNativeIntegrations();
    notifyListeners();
  }

  Future<void> addReceiptPhoto(String itemId, File file) async {
    final item = findItemById(itemId);
    if (item == null) return;
    final uploaded = await _repo.uploadPhoto(file);
    if (uploaded == null || uploaded.isEmpty) return;
    final updated = item.copyWith(receiptUrls: [...item.receiptUrls, uploaded]);
    await _repo.upsertItem(updated);
    notifyListeners();
  }

  Future<void> removeReceiptPhoto(String itemId, String url) async {
    final item = findItemById(itemId);
    if (item == null) return;
    final updated = item.copyWith(
      receiptUrls: item.receiptUrls.where((u) => u != url).toList(),
    );
    await _repo.upsertItem(updated);
    notifyListeners();
  }

  Future<void> markMaintained(String itemId) async {
    final item = findItemById(itemId);
    if (item == null) return;
    final updated = item.copyWith(lastMaintainedDate: formatTodayIso());
    await _repo.upsertItem(updated);
    _syncLocalReminders();
    notifyListeners();
  }

  Future<void> toggleIdle(String itemId) async {
    final it = findItemById(itemId);
    if (it == null) return;
    final next = it.status == ItemStatus.idle ? ItemStatus.active : ItemStatus.idle;
    await _repo.upsertItem(it.copyWith(status: next));
    _pushNativeIntegrations();
    notifyListeners();
  }

  Future<void> toggleHidden(String itemId) async {
    final it = findItemById(itemId);
    if (it == null) return;
    await _repo.upsertItem(it.copyWith(hidden: !it.hidden));
    _pushNativeIntegrations();
    notifyListeners();
  }

  Future<void> retireItem(String itemId, double recovered, String reason) async {
    await _repo.retireItem(
      itemId,
      recovered: recovered,
      reason: reason,
      retiredDate: formatTodayIso(),
    );
    _pushNativeIntegrations();
    notifyListeners();
  }

  Future<void> restoreItem(String itemId) async {
    final it = findItemById(itemId);
    if (it == null) return;
    await _repo.upsertItem(
      it.copyWith(status: ItemStatus.active, retiredDate: '', retiredReason: ''),
    );
    _pushNativeIntegrations();
    notifyListeners();
  }

  Future<void> deleteItem(String itemId) async {
    await _repo.deleteItem(itemId);
    _pushNativeIntegrations();
    notifyListeners();
  }

  Future<void> renameSpace({
    required String oldRoom,
    required String newRoom,
    String oldContainer = '',
    String newContainer = '',
  }) async {
    await _repo.renameSpace(
      oldRoom: oldRoom,
      newRoom: newRoom,
      oldContainer: oldContainer,
      newContainer: newContainer,
    );
    notifyListeners();
  }

  Future<void> moveItems({
    required List<String> itemIds,
    required String room,
    required String container,
  }) async {
    await _repo.moveItems(itemIds: itemIds, room: room, container: container);
    notifyListeners();
  }

  Future<void> addWish(WishItem wish) async {
    await _repo.addWish(wish);
    _pushNativeIntegrations();
    notifyListeners();
  }

  Future<void> abandonWish(String wishId) async {
    await _repo.abandonWish(wishId);
    _pushNativeIntegrations();
    notifyListeners();
  }

  Future<void> fulfillWish(String wishId) async {
    await _repo.fulfillWish(wishId, formatTodayIso());
    _pushNativeIntegrations();
    notifyListeners();
  }

  Future<void> fulfillWishWithItem(String wishId, AssetItem confirmedItem) async {
    await _repo.fulfillWishWithItem(wishId, confirmedItem);
    _pushNativeIntegrations();
    notifyListeners();
  }

  Future<void> deleteWish(String wishId) async {
    await _repo.deleteWish(wishId);
    _pushNativeIntegrations();
    notifyListeners();
  }

  Future<Uint8List> downloadBackupZip() => _repo.downloadBackupZip();
  Future<Uint8List> downloadExportCsv() => _repo.downloadExportCsv();
  Future<CleanupUploadsResult> cleanupOrphanUploads() =>
      _repo.cleanupOrphanUploads();

  String exportBackupJson() => _repo.exportBackupJson();

  Future<void> importBackupJson(String raw) async {
    await _repo.importBackupJson(raw);
    _pushNativeIntegrations();
    notifyListeners();
  }

  Future<void> clearLocalData() async {
    await _repo.clearAllLocalData();
    _pushNativeIntegrations();
    notifyListeners();
  }
}
