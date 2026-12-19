import 'dart:io';

import 'package:flutter/material.dart';

import '../../data/repositories/duwu_repository.dart';
import '../../data/services/api_client.dart';
import '../../domain/models/item.dart';
import '../../domain/models/wish.dart';
import '../core/formatters.dart';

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

  List<AssetItem> get allItems => _repo.snapshot.items;
  List<WishItem> get wishes => _repo.snapshot.wishes;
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
        final hay =
            '${it.name} ${it.brand} ${it.room} ${it.container} ${it.category}'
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
    for (final it in allItems) {
      if (it.id == id) return it;
    }
    return null;
  }

  Future<void> init() async {
    await _repo.init();
    _initialized = true;
    notifyListeners();
    if (_repo.serverConfig.isConfigured) {
      await syncNow();
    }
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

  Future<String> generateSticker({
    required String name,
    String brand = '',
    String category = '',
  }) =>
      _repo.generateSticker(name: name, brand: brand, category: category);

  Future<String?> uploadPhoto(File file) => _repo.uploadPhoto(file);

  Future<void> saveItem(AssetItem item) async {
    await _repo.upsertItem(item);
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
    notifyListeners();
  }

  Future<void> toggleIdle(String itemId) async {
    final it = findItemById(itemId);
    if (it == null) return;
    final next = it.status == ItemStatus.idle ? ItemStatus.active : ItemStatus.idle;
    await _repo.upsertItem(it.copyWith(status: next));
    notifyListeners();
  }

  Future<void> retireItem(String itemId, double recovered, String reason) async {
    await _repo.retireItem(
      itemId,
      recovered: recovered,
      reason: reason,
      retiredDate: formatTodayIso(),
    );
    notifyListeners();
  }

  Future<void> restoreItem(String itemId) async {
    final it = findItemById(itemId);
    if (it == null) return;
    await _repo.upsertItem(
      it.copyWith(status: ItemStatus.active, retiredDate: '', retiredReason: ''),
    );
    notifyListeners();
  }

  Future<void> deleteItem(String itemId) async {
    await _repo.deleteItem(itemId);
    notifyListeners();
  }

  Future<void> addWish(WishItem wish) async {
    await _repo.addWish(wish);
    notifyListeners();
  }

  Future<void> abandonWish(String wishId) async {
    await _repo.abandonWish(wishId);
    notifyListeners();
  }

  Future<void> fulfillWish(String wishId) async {
    await _repo.fulfillWish(wishId, formatTodayIso());
    notifyListeners();
  }

  String exportBackupJson() => _repo.exportBackupJson();

  Future<void> importBackupJson(String raw) async {
    await _repo.importBackupJson(raw);
    notifyListeners();
  }

  Future<void> clearLocalData() async {
    await _repo.clearAllLocalData();
    notifyListeners();
  }
}
