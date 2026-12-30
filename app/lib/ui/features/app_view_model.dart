import 'dart:async';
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

/// The caller supplies the permitted inventory. A null scope includes retired
/// items as well, for the dedicated hidden-items manager.
List<AssetItem> filterCatalogItems(
  Iterable<AssetItem> source, {
  required StatusScope? scope,
  required String category,
  required String query,
  required AssetSortMode sortMode,
}) {
  final q = query.trim().toLowerCase();
  final list = source.where((it) {
    if (scope == StatusScope.active && it.status == ItemStatus.retired) {
      return false;
    }
    if (scope == StatusScope.idle && it.status != ItemStatus.idle) {
      return false;
    }
    if (scope == StatusScope.retired && it.status != ItemStatus.retired) {
      return false;
    }
    if (category != '全部' && it.category.trim() != category) return false;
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
    switch (sortMode) {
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

/// Builds up to 40 upcoming local reminders for warranty expiry, wish cooling
/// maturity, and maintenance cycles using DST-safe calendar-day arithmetic.
List<ScheduledReminder> buildScheduledReminders({
  required bool enabled,
  required bool warrantyAlerts,
  required bool wishAlerts,
  required bool maintenanceAlerts,
  required List<AssetItem> inUseItems,
  required List<WishItem> wishes,
  DateTime? reference,
}) {
  if (!enabled) return const [];
  final now = reference ?? DateTime.now();
  final reminders = <ScheduledReminder>[];

  int stableId(String key) => key.hashCode & 0x3fffffff;

  DateTime? atNineAm(DateTime date) {
    final t = DateTime(date.year, date.month, date.day, 9, 30);
    if (t.isBefore(now)) {
      final catchUp = now.add(const Duration(minutes: 2));
      // Reject late-night catch-ups that spill past the reminder's logical day.
      if (calendarDayDiff(date, catchUp) != 0) return null;
      return catchUp;
    }
    return t;
  }

  if (warrantyAlerts) {
    for (final it in inUseItems) {
      if (it.status == ItemStatus.retired) continue;
      final left = it.warrantyDaysLeft(now);
      if (left == null || left == 99999 || left < 0) continue;
      final end = DateTime.tryParse(it.warrantyEnd);
      if (end == null) continue;

      // The app promises two advance notifications. The due day itself
      // is highlighted in the app without adding another interruption.
      for (final daysBefore in const [30, 7]) {
        final targetDay = addCalendarDays(end, -daysBefore);
        final diffFromNow = calendarDayDiff(now, targetDay);
        if (diffFromNow >= 0 && diffFromNow <= 45) {
          final triggerAt = atNineAm(targetDay);
          if (triggerAt == null) continue;
          reminders.add(
            ScheduledReminder(
              id: stableId('w_${it.id}_$daysBefore'),
              title: '保修即将到期 · ${it.name}',
              body: '距离保修截止（${it.warrantyEnd}）还剩 $daysBefore 天，如有小毛病可趁早售后。',
              triggerAtMs: triggerAt.millisecondsSinceEpoch,
            ),
          );
        }
      }
    }
  }

  if (wishAlerts) {
    for (final w in wishes) {
      if (w.status != WishStatus.waiting) continue;
      final start = DateTime.tryParse(w.createdDate);
      if (start == null) continue;
      final matureDay = addCalendarDays(start, w.coolDays);
      final diff = calendarDayDiff(now, matureDay);
      if (diff >= 0 && diff <= 60) {
        final triggerAt = atNineAm(matureDay);
        if (triggerAt == null) continue;
        reminders.add(
          ScheduledReminder(
            id: stableId('wish_${w.id}'),
            title: '心愿冷静期已满 · ${w.name}',
            body: '已冷静 ${w.coolDays} 天，现在决定是正式入手还是理性放弃？',
            triggerAtMs: triggerAt.millisecondsSinceEpoch,
          ),
        );
      }
    }
  }

  if (maintenanceAlerts) {
    for (final it in inUseItems) {
      if (it.status == ItemStatus.retired) continue;
      final left = it.maintenanceDaysLeft(now);
      if (left == null || left < 0 || left > 60) continue;
      final dueDate = addCalendarDays(now, left);
      final triggerAt = atNineAm(dueDate);
      if (triggerAt == null) continue;
      reminders.add(
        ScheduledReminder(
          id: stableId('maint_${it.id}'),
          title: '保养/耗材到期 · ${it.name}',
          body: '已到 ${it.maintenanceDays} 天保养周期，记得清洁或更换耗材后在渡物打卡。',
          triggerAtMs: triggerAt.millisecondsSinceEpoch,
        ),
      );
    }
  }

  // Cap at 40 alarms to stay super lightweight for Android AlarmManager
  reminders.sort((a, b) => a.triggerAtMs.compareTo(b.triggerAtMs));
  return reminders.take(40).toList();
}

class AppViewModel extends ChangeNotifier {
  AppViewModel({required DuwuRepository repository}) : _repo = repository;

  final DuwuRepository _repo;

  bool _initialized = false;
  Future<void>? _inFlightLocalInit;
  bool _syncing = false;
  Future<bool>? _inFlightSyncNow;
  String? _lastSyncError;
  int _widgetSyncGeneration = 0;
  int _widgetPrivacyOpEpoch = 0;
  bool _widgetThumbSyncInFlight = false;
  bool _widgetThumbResyncQueued = false;
  bool _disposed = false;
  bool _privacyMode = false;
  bool _gridLayout = true;
  StatusScope _scope = StatusScope.active;
  String _category = '全部';
  String _searchQuery = '';
  AssetSortMode _sortMode = AssetSortMode.newest;

  bool get initialized => _initialized;
  bool get syncing => _syncing;
  String? get lastSyncError => _lastSyncError;
  String? get serverConfigWarning => _repo.storage.lastServerConfigError;
  bool get isServerCredentialsLocked => _repo.isServerCredentialsLocked;
  int get pendingSyncCount => _repo.pendingSyncCount;
  int get unuploadedLocalMediaCount => _repo.unuploadedLocalMediaCount;
  bool get hasUnuploadedLocalMedia => _repo.hasUnuploadedLocalMedia;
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

  /// Only used by explicit preview and hidden inventory management.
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

  int get idleCount =>
      allItems.where((i) => i.status == ItemStatus.idle).length;
  int get retiredCount =>
      allItems.where((i) => i.status == ItemStatus.retired).length;

  double get totalActiveValue =>
      inUseItems.fold(0.0, (s, i) => s + i.totalInvested);

  double get totalDailyCost =>
      inUseItems.fold(0.0, (s, i) => s + i.dailyCost());

  double get totalRecovered => allItems.fold(0.0, (s, i) => s + i.recovered);

  List<String> get existingRooms {
    final set = <String>{};
    for (final it in allItems) {
      final r = it.room.trim();
      if (r.isNotEmpty) set.add(r);
    }
    return set.toList();
  }

  List<AssetItem> get filteredItems => filterCatalogItems(
    allItems,
    scope: _scope,
    category: _category,
    query: _searchQuery,
    sortMode: _sortMode,
  );

  AssetItem? findItemById(String id) {
    for (final it in rawAllItems) {
      if (it.id == id) return it;
    }
    return null;
  }

  @override
  void dispose() {
    _disposed = true;
    _widgetSyncGeneration++;
    super.dispose();
  }

  void _safeNotifyListeners() {
    if (!_disposed) notifyListeners();
  }

  /// Loads persisted local snapshot and settings so the UI can render
  /// immediately without waiting for server sync.
  Future<void> loadLocalState() {
    if (_initialized || _disposed) return Future.value();
    final existing = _inFlightLocalInit;
    if (existing != null) return existing;

    final future = _runLoadLocalState();
    _inFlightLocalInit = future;
    return future;
  }

  Future<void> _runLoadLocalState() async {
    try {
      await _repo.init();
      if (_disposed) return;
      ProductPhotoStage.setActiveServerConfig(_repo.serverConfig);
      _initialized = true;
      _safeNotifyListeners();
      _pushNativeIntegrations();
    } finally {
      _inFlightLocalInit = null;
    }
  }

  Future<void> init({bool awaitServerSync = true}) async {
    await loadLocalState();
    if (_disposed || !_repo.serverConfig.isConfigured) return;
    final syncFuture = syncNow();
    if (awaitServerSync) {
      await syncFuture;
    } else {
      unawaited(syncFuture);
    }
  }

  void _pushNativeIntegrations() {
    _syncHomeWidget();
    _syncLocalReminders();
  }

  void _syncHomeWidget({bool syncPrivacy = false}) {
    final prefs = _repo.widgetPreferences;
    _pushHomeWidget(
      prefs: prefs,
      privacy: syncPrivacy ? _privacyMode : prefs.defaultPrivacy,
      syncPrivacy: syncPrivacy,
      syncThumbnails: !syncPrivacy,
    );
  }

  Future<bool> _pushHomeWidget({
    required WidgetPreferences prefs,
    required bool privacy,
    required bool syncPrivacy,
    bool notifyAfterPayload = false,
    bool syncThumbnails = true,
  }) async {
    final mediaServer = ProductPhotoStage.validatedServerConfig(
      _repo.serverConfig,
    );
    final imageSources = <String, String>{};
    final payload = buildWidgetPayload(
      mediaServer: mediaServer,
      imageSources: imageSources,
      items: allItems,
      wishes: wishes,
      savedAmount: savedAmount,
      resistedCount: resistedCount,
      poolMode: prefs.poolMode,
    );
    final payloadJson = jsonEncode(payload);
    final generation = syncThumbnails
        ? ++_widgetSyncGeneration
        : _widgetSyncGeneration;
    final synced = await NativeBridgeService.instance.syncHomeWidgets(
      payloadJson: payloadJson,
      theme: prefs.theme,
      privacy: privacy,
      syncPrivacy: syncPrivacy,
    );
    if (notifyAfterPayload && !_disposed) notifyListeners();
    if (!syncThumbnails ||
        !synced ||
        _disposed ||
        generation != _widgetSyncGeneration) {
      return synced;
    }
    if (_widgetThumbSyncInFlight) {
      _widgetThumbResyncQueued = true;
      return synced;
    }
    _widgetThumbSyncInFlight = true;
    try {
      final nativeState = await NativeBridgeService.instance.getWidgetState();
      if (_disposed ||
          generation != _widgetSyncGeneration ||
          nativeState.thumbsDir.isEmpty) {
        return synced;
      }
      final changed = await WidgetSyncService.instance.syncThumbnails(
        thumbsDir: nativeState.thumbsDir,
        desired: imageSources,
        mediaServer: mediaServer,
      );
      if (_disposed || generation != _widgetSyncGeneration) return synced;
      if (changed) {
        await NativeBridgeService.instance.syncHomeWidgets(
          payloadJson: payloadJson,
          theme: prefs.theme,
          privacy: privacy,
          syncPrivacy: false,
        );
      }
    } finally {
      _widgetThumbSyncInFlight = false;
      if (_widgetThumbResyncQueued && !_disposed) {
        _widgetThumbResyncQueued = false;
        _syncHomeWidget();
      }
    }
    return synced;
  }

  /// Reads the authoritative Android widget state and aligns local preference
  /// cache without writing back to the home widget or touching [_privacyMode].
  Future<NativeWidgetState> readNativeWidgetState() async {
    final opEpoch = ++_widgetPrivacyOpEpoch;
    final state = await NativeBridgeService.instance.getWidgetState();
    if (!_disposed &&
        opEpoch == _widgetPrivacyOpEpoch &&
        state.privacyAuthoritative) {
      final current = _repo.widgetPreferences;
      if (current.defaultPrivacy != state.privacy) {
        try {
          await _repo.saveWidgetPreferences(
            current.copyWith(defaultPrivacy: state.privacy),
          );
        } catch (_) {}
      }
    }
    return state;
  }

  /// Aligns cached widget privacy after a live native desktop toggle without
  /// rewriting the desktop store or altering the home page's [_privacyMode].
  Future<void> syncCachedWidgetPrivacyFromNative(bool privacy) async {
    final opEpoch = ++_widgetPrivacyOpEpoch;
    final current = _repo.widgetPreferences;
    if (current.defaultPrivacy == privacy) return;
    try {
      await _repo.saveWidgetPreferences(
        current.copyWith(defaultPrivacy: privacy),
      );
    } catch (_) {}
    if (!_disposed && opEpoch == _widgetPrivacyOpEpoch) {
      _safeNotifyListeners();
    }
  }

  /// Persists an explicit desktop widget privacy toggle and confirms native write.
  Future<bool> setWidgetPrivacy(bool privacy) {
    return updateWidgetPreferences(
      _repo.widgetPreferences.copyWith(defaultPrivacy: privacy),
      syncPrivacy: true,
    );
  }

  Future<bool> updateWidgetPreferences(
    WidgetPreferences prefs, {
    bool syncPrivacy = false,
  }) async {
    if (syncPrivacy) {
      final opEpoch = ++_widgetPrivacyOpEpoch;
      final ok = await _pushHomeWidget(
        prefs: prefs,
        privacy: prefs.defaultPrivacy,
        syncPrivacy: true,
        syncThumbnails: false,
      );
      if (!ok) return false;
      if (!_disposed && opEpoch == _widgetPrivacyOpEpoch) {
        // Merge only privacy into the latest preferences so concurrent theme
        // or carousel pool edits made while awaiting native sync are preserved.
        final merged = _repo.widgetPreferences.copyWith(
          defaultPrivacy: prefs.defaultPrivacy,
        );
        try {
          await _repo.saveWidgetPreferences(merged);
        } catch (_) {
          // Android DuwuWidgetStore is authoritative once native write succeeds.
        }
        _safeNotifyListeners();
      }
      return true;
    }
    final merged = prefs.copyWith(
      defaultPrivacy: _repo.widgetPreferences.defaultPrivacy,
    );
    await _repo.saveWidgetPreferences(merged);
    return _pushHomeWidget(
      prefs: merged,
      privacy: merged.defaultPrivacy,
      syncPrivacy: false,
      notifyAfterPayload: true,
    );
  }

  void _syncLocalReminders() {
    final settings = _repo.reminderSettings;
    final reminders = buildScheduledReminders(
      enabled: settings.enabled,
      warrantyAlerts: settings.warrantyAlerts,
      wishAlerts: settings.wishAlerts,
      maintenanceAlerts: settings.maintenanceAlerts,
      inUseItems: inUseItems,
      wishes: wishes,
    );
    NativeBridgeService.instance.syncReminders(reminders);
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
    if (kItemCategories.contains(clean) ||
        _repo.customCategories.contains(clean)) {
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
    _widgetPrivacyOpEpoch++;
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

  Future<ServerBindPlan> prepareServerBind(ServerConfig cfg) {
    return _repo.prepareServerBind(cfg);
  }

  Future<void> recoverOriginalServerCredentials(
    ServerConfig cfg, {
    bool confirmed = false,
  }) async {
    _syncing = true;
    _lastSyncError = null;
    _widgetSyncGeneration++;
    notifyListeners();
    try {
      await _repo.recoverOriginalServerCredentials(cfg, confirmed: confirmed);
      ProductPhotoStage.setActiveServerConfig(
        _repo.serverConfig,
        forceRefresh: true,
      );
      _pushNativeIntegrations();
    } catch (e) {
      ProductPhotoStage.setActiveServerConfig(_repo.serverConfig);
      _lastSyncError = formatUserFriendlyError(
        e,
        fallback: '恢复原服务器连接失败，已保留本机记录与待同步内容',
      );
      rethrow;
    } finally {
      _syncing = false;
      notifyListeners();
    }
  }

  Future<ServerBindCommitResult> commitServerBind(
    ServerBindPlan plan, {
    bool confirmSameServerHttpsUpgrade = false,
  }) async {
    _syncing = true;
    _lastSyncError = null;
    _widgetSyncGeneration++;
    notifyListeners();
    try {
      final result = await _repo.commitServerBind(
        plan,
        confirmSameServerHttpsUpgrade: confirmSameServerHttpsUpgrade,
      );
      if (result.followUpSyncError != null) {
        _lastSyncError = formatUserFriendlyError(
          result.followUpSyncError!,
          fallback: '同步失败，请检查网络连接与服务器配置',
        );
      }
      ProductPhotoStage.setActiveServerConfig(
        _repo.serverConfig,
        forceRefresh: true,
      );
      _pushNativeIntegrations();
      return result;
    } catch (e) {
      ProductPhotoStage.setActiveServerConfig(_repo.serverConfig);
      _lastSyncError = formatUserFriendlyError(
        e,
        fallback: '服务器绑定失败，已保留本地数据与原有配置',
      );
      rethrow;
    } finally {
      _syncing = false;
      notifyListeners();
    }
  }

  Future<ServerBindCommitResult> verifyAndBindServer(
    ServerConfig cfg, {
    bool confirmInitialMerge = false,
    bool confirmServerSwitch = false,
    bool confirmSameServerHttpsUpgrade = false,
  }) async {
    final plan = await prepareServerBind(cfg);
    if (plan.hasConflicts) {
      throw DuwuSyncException(
        ServerBindErrorCode.conflict,
        plan.buildConflictSummary(),
      );
    }
    if (plan.mode == ServerBindMode.initialMerge && !confirmInitialMerge) {
      throw const DuwuSyncException(
        ServerBindErrorCode.confirmationRequired,
        '检测到本地存在未同步记录，请先确认合并方案后再执行绑定',
      );
    }
    if (plan.mode == ServerBindMode.serverSwitch && !confirmServerSwitch) {
      throw const DuwuSyncException(
        ServerBindErrorCode.confirmationRequired,
        '切换服务器会替换手机本地缓存，请先确认后再继续',
      );
    }
    if (plan.mode == ServerBindMode.sameServerHttpsUpgrade &&
        !confirmSameServerHttpsUpgrade) {
      throw const DuwuSyncException(
        ServerBindErrorCode.confirmationRequired,
        '升级旧公网 HTTP 到同一台服务器的 HTTPS 前，请先明确确认原新地址、待同步内容及数据目录一致后再继续',
      );
    }
    return commitServerBind(
      plan,
      confirmSameServerHttpsUpgrade: confirmSameServerHttpsUpgrade,
    );
  }

  Future<bool> syncNow() {
    if (_disposed || !_repo.serverConfig.isConfigured) {
      return Future.value(false);
    }
    final existing = _inFlightSyncNow;
    if (existing != null) return existing;

    final completer = Completer<bool>();
    final future = completer.future;
    _inFlightSyncNow = future;
    completer.complete(_runSyncNow(future));
    return future;
  }

  Future<bool> _runSyncNow(Future<bool> currentSync) async {
    try {
      if (_disposed) return false;
      _syncing = true;
      _lastSyncError = null;
      _safeNotifyListeners();
      await _repo.syncWithServer();
      if (_disposed) return false;
      ProductPhotoStage.setActiveServerConfig(
        _repo.serverConfig,
        forceRefresh: true,
      );
      _pushNativeIntegrations();
      return true;
    } catch (e) {
      if (!_disposed) {
        _lastSyncError = formatUserFriendlyError(
          e,
          fallback: '同步失败，请检查网络连接与服务器配置',
        );
      }
      return false;
    } finally {
      if (identical(_inFlightSyncNow, currentSync)) {
        _inFlightSyncNow = null;
      }
      _syncing = false;
      _safeNotifyListeners();
    }
  }

  Future<AiConfigStatus> getAiConfig() => _repo.getAiConfig();

  Future<AiConfigStatus> saveAiConfig({
    String? apiKey,
    String? imageModel,
    String? visionModel,
  }) => _repo.saveAiConfig(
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
  }) => _repo.parseEcommerceLink(text, generateSticker: generateSticker);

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
  }) => _repo.generateSticker(name: name, brand: brand, category: category);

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
    final next = it.status == ItemStatus.idle
        ? ItemStatus.active
        : ItemStatus.idle;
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

  Future<void> retireItem(
    String itemId,
    double recovered,
    String reason,
  ) async {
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
      it.copyWith(
        status: ItemStatus.active,
        retiredDate: '',
        retiredReason: '',
      ),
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

  void _notifyWishPriceTargetHit(WishItem wish) {
    final settings = _repo.reminderSettings;
    if (!settings.enabled || !settings.wishAlerts || !wish.isTargetReached) {
      return;
    }
    NativeBridgeService.instance.showLocalNotification(
      id: ('price_${wish.id}'.hashCode) & 0x3fffffff,
      title: '心愿已达心理价位 · ${wish.name}',
      body:
          '当前 ¥${wish.currentPrice.toStringAsFixed(0)}（目标 ¥${wish.targetPrice.toStringAsFixed(0)}），'
          '${wish.isReady() ? '冷静期也已满，可以考虑入手了。' : '建议等冷静期满再决定。'}',
    );
  }

  Future<WishItem?> addWishPriceRecord(
    String wishId, {
    required double price,
    String note = '',
  }) async {
    final prevHit =
        wishes.where((w) => w.id == wishId).firstOrNull?.isTargetReached ??
        false;
    final updated = await _repo.addWishPriceRecord(
      wishId,
      WishPricePoint(
        id: 'wp_${DateTime.now().microsecondsSinceEpoch}',
        wishId: wishId,
        price: price,
        source: WishPriceSource.manual,
        note: note.trim(),
        recordedAt: DateTime.now().toUtc().toIso8601String(),
      ),
    );
    if (updated != null && !prevHit && updated.isTargetReached) {
      _notifyWishPriceTargetHit(updated);
    }
    _pushNativeIntegrations();
    notifyListeners();
    return updated;
  }

  Future<WishItem?> deleteWishPriceRecord(
    String wishId,
    String recordId,
  ) async {
    final updated = await _repo.deleteWishPriceRecord(wishId, recordId);
    _pushNativeIntegrations();
    notifyListeners();
    return updated;
  }

  Future<WishItem?> updateWishMonitorConfig(
    String wishId, {
    double? targetPrice,
    bool? monitorEnabled,
    int? monitorIntervalHours,
    String? sourceUrl,
  }) async {
    final updated = await _repo.updateWishMonitorConfig(
      wishId,
      targetPrice: targetPrice,
      monitorEnabled: monitorEnabled,
      monitorIntervalHours: monitorIntervalHours,
      sourceUrl: sourceUrl,
    );
    _pushNativeIntegrations();
    notifyListeners();
    return updated;
  }

  Future<WishPriceCheckOutcome> checkWishPrice(String wishId) async {
    final outcome = await _repo.checkWishPrice(wishId);
    if (outcome.targetReached) {
      _notifyWishPriceTargetHit(outcome.wish);
    }
    _pushNativeIntegrations();
    notifyListeners();
    return outcome;
  }

  Future<BatchWishPriceCheckOutcome> checkAllWishPrices({
    bool includeAll = false,
  }) async {
    final outcome = await _repo.checkAllWishPrices(includeAll: includeAll);
    final settings = _repo.reminderSettings;
    if (outcome.hitCount > 0 && settings.enabled && settings.wishAlerts) {
      NativeBridgeService.instance.showLocalNotification(
        id: 900102,
        title: '心愿价格巡检 · ${outcome.hitCount} 件已达心理价位',
        body: '共巡检 ${outcome.checkedCount} 件，打开渡物心愿单查看走势详情。',
      );
    }
    _pushNativeIntegrations();
    notifyListeners();
    return outcome;
  }

  Future<void> abandonWish(String wishId) async {
    await _repo.abandonWish(wishId);
    _pushNativeIntegrations();
    notifyListeners();
  }

  Future<void> restoreWish(String wishId) async {
    await _repo.restoreWish(wishId);
    _pushNativeIntegrations();
    notifyListeners();
  }

  Future<void> fulfillWish(String wishId) async {
    await _repo.fulfillWish(wishId, formatTodayIso());
    _pushNativeIntegrations();
    notifyListeners();
  }

  Future<void> fulfillWishWithItem(
    String wishId,
    AssetItem confirmedItem,
  ) async {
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
    final wasLocked = _repo.isServerCredentialsLocked;
    _widgetSyncGeneration++;
    await _repo.clearAllLocalData();
    if (wasLocked) {
      _lastSyncError = null;
    }
    ProductPhotoStage.setActiveServerConfig(
      _repo.serverConfig,
      forceRefresh: wasLocked,
    );
    unawaited(ProductPhotoStage.clearDiskCache());
    _pushNativeIntegrations();
    notifyListeners();
  }
}
