import 'dart:async';
import 'dart:io';

import 'package:duwu_app/data/services/api_client.dart';
import 'package:duwu_app/data/services/local_storage.dart';
import 'package:duwu_app/data/services/native_bridge.dart';
import 'package:duwu_app/domain/models/item.dart';
import 'package:duwu_app/domain/models/wish.dart';
import 'package:duwu_app/ui/core/formatters.dart';
import 'package:duwu_app/ui/core/theme.dart';
import 'package:duwu_app/ui/core/widgets.dart';
import 'package:duwu_app/ui/features/app_view_model.dart';
import 'package:duwu_app/ui/features/items/add_item_sheet.dart';
import 'package:duwu_app/ui/features/items/item_detail_page.dart';
import 'package:duwu_app/ui/features/items/items_page.dart';
import 'package:duwu_app/ui/features/items/order_import_page.dart';
import 'package:duwu_app/ui/features/settings/settings_page.dart';
import 'package:duwu_app/ui/features/shell/home_shell.dart';
import 'package:duwu_app/ui/features/stats/stats_page.dart';
import 'package:duwu_app/ui/features/wish/wish_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAppViewModel extends ChangeNotifier implements AppViewModel {
  _FakeAppViewModel({
    List<AssetItem>? initialItems,
    List<WishItem>? initialWishes,
    List<WishItem>? initialArchivedWishes,
    bool serverConfigured = false,
    ServerConfig? serverConfig,
    this.reminderSettings = const ReminderSettings(enabled: false),
    this.lastSyncError,
    this.serverConfigWarning,
    this.pendingSyncCount = 0,
    this.recognizeResponse,
    this.onSaveItem,
    this.onRecognizePhoto,
    this.onUploadPhoto,
    this.onGenerateSticker,
    this.onParseEcommerceLink,
    this.onAddExtra,
    this.onUpdateExtra,
    this.onDeleteExtra,
    this.onRetireItem,
    this.onToggleHidden,
    this.onDeleteItem,
    this.onMarkMaintained,
    this.onRemoveReceiptPhoto,
    this.onAbandonWish,
    this.onDeleteWish,
  }) : _items = List<AssetItem>.from(initialItems ?? const []),
       _wishes = List<WishItem>.from(initialWishes ?? const []),
       _archivedWishes = List<WishItem>.from(initialArchivedWishes ?? const []),
       _serverConfig =
           serverConfig ??
           (serverConfigured
               ? const ServerConfig(
                   baseUrl: 'https://example.invalid',
                   apiToken: 'test-only',
                 )
               : const ServerConfig());

  final List<AssetItem> _items;
  final List<WishItem> _wishes;
  final List<WishItem> _archivedWishes;
  final ServerConfig _serverConfig;
  final List<AssetItem> savedItems = [];
  final List<WishItem> savedWishes = [];
  final List<String> parsedLinkTexts = [];
  final Future<void> Function(AssetItem item)? onSaveItem;
  final Future<AiRecognizeResult> Function(File file)? onRecognizePhoto;
  final Future<String?> Function(File file)? onUploadPhoto;
  final Future<String> Function({
    required String name,
    String brand,
    String category,
  })?
  onGenerateSticker;
  final Future<ParsedLinkItem> Function(String text, {bool generateSticker})?
  onParseEcommerceLink;
  final Future<void> Function(String itemId, String name, double amount)?
  onAddExtra;
  final Future<void> Function(String itemId, ItemExtra extra)? onUpdateExtra;
  final Future<void> Function(String itemId, String extraId)? onDeleteExtra;
  final Future<void> Function(String itemId, double recovered, String reason)?
  onRetireItem;
  final Future<void> Function(String itemId)? onToggleHidden;
  final Future<void> Function(String itemId)? onDeleteItem;
  final Future<void> Function(String itemId)? onMarkMaintained;
  final Future<void> Function(String itemId, String url)? onRemoveReceiptPhoto;
  final Future<void> Function(String wishId)? onAbandonWish;
  final Future<void> Function(String wishId)? onDeleteWish;
  AiRecognizeResult? recognizeResponse;
  int recognizeCalls = 0;
  int uploadCalls = 0;
  int generateStickerCalls = 0;
  int parseLinkCalls = 0;
  int syncCalls = 0;
  int addExtraCalls = 0;
  int updateExtraCalls = 0;
  int deleteExtraCalls = 0;
  int retireCalls = 0;
  int toggleHiddenCalls = 0;
  int deleteItemCalls = 0;
  int markMaintainedCalls = 0;
  int removeReceiptCalls = 0;
  int abandonWishCalls = 0;
  int deleteWishCalls = 0;

  StatusScope _scope = StatusScope.active;
  String _category = '全部';
  String _searchQuery = '';
  bool _gridLayout = true;
  bool _privacyMode = false;
  AssetSortMode _sortMode = AssetSortMode.newest;

  @override
  bool get initialized => true;

  @override
  bool syncing = false;

  int clearCalls = 0;
  @override
  Future<void> clearLocalData() async {
    clearCalls++;
  }

  @override
  final String? lastSyncError;

  @override
  final String? serverConfigWarning;

  @override
  bool get isServerCredentialsLocked =>
      serverConfigWarning != null && !serverConfig.isConfigured;

  @override
  final int pendingSyncCount;

  @override
  int get unuploadedLocalMediaCount => 0;

  @override
  final ReminderSettings reminderSettings;

  @override
  ThemeMode get themeMode => ThemeMode.light;

  @override
  ServerConfig get serverConfig => _serverConfig;

  @override
  bool get privacyMode => _privacyMode;

  @override
  bool get gridLayout => _gridLayout;

  @override
  StatusScope get scope => _scope;

  @override
  String get category => _category;

  @override
  String get searchQuery => _searchQuery;

  @override
  AssetSortMode get sortMode => _sortMode;

  @override
  String get themeModeLabel => '浅色纸感';

  @override
  List<String> get customCategories => const [];

  @override
  List<String> get itemCategories {
    final set = <String>{...kItemCategories};
    for (final it in allItems) {
      if (it.category.trim().isNotEmpty) set.add(it.category.trim());
    }
    return set.toList();
  }

  @override
  List<String> get allCategoryTabs => ['全部', ...itemCategories];

  @override
  List<AssetItem> get rawAllItems => List.unmodifiable(_items);

  @override
  List<AssetItem> get allItems => _items.where((i) => !i.hidden).toList();

  @override
  List<AssetItem> get inUseItems =>
      allItems.where((i) => i.status != ItemStatus.retired).toList();

  @override
  int get idleCount =>
      allItems.where((i) => i.status == ItemStatus.idle).length;

  @override
  int get retiredCount =>
      allItems.where((i) => i.status == ItemStatus.retired).length;

  @override
  double get totalActiveValue =>
      inUseItems.fold(0.0, (s, i) => s + i.totalInvested);

  @override
  double get totalDailyCost =>
      inUseItems.fold(0.0, (s, i) => s + i.dailyCost());

  @override
  double get totalRecovered => allItems.fold(0.0, (s, i) => s + i.recovered);

  @override
  List<WishItem> get wishes => List.unmodifiable(_wishes);

  @override
  List<WishItem> get archivedWishes => List.unmodifiable(_archivedWishes);

  @override
  double get savedAmount => 0.0;

  @override
  int get resistedCount => 0;

  @override
  List<AssetItem> get filteredItems {
    final q = _searchQuery.trim().toLowerCase();
    return allItems.where((it) {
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
            '${it.name} ${it.brand} ${it.room} ${it.container} ${it.category} '
                    '${it.channel} ${it.serialNumber} ${it.note}'
                .toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList();
  }

  @override
  AssetItem? findItemById(String id) {
    for (final it in _items) {
      if (it.id == id) return it;
    }
    return null;
  }

  @override
  void togglePrivacy() {
    _privacyMode = !_privacyMode;
    notifyListeners();
  }

  @override
  void toggleLayout() {
    _gridLayout = !_gridLayout;
    notifyListeners();
  }

  @override
  void setScope(StatusScope scope) {
    _scope = scope;
    notifyListeners();
  }

  @override
  void setCategory(String cat) {
    _category = cat;
    notifyListeners();
  }

  @override
  void setSearchQuery(String q) {
    _searchQuery = q;
    notifyListeners();
  }

  @override
  void setSortMode(AssetSortMode mode) {
    _sortMode = mode;
    notifyListeners();
  }

  @override
  Future<bool> syncNow() async {
    syncCalls++;
    return true;
  }

  @override
  Future<AiRecognizeResult> recognizePhoto(File file) async {
    recognizeCalls++;
    if (onRecognizePhoto != null) {
      return onRecognizePhoto!(file);
    }
    return recognizeResponse ?? AiRecognizeResult.fromJson(const {});
  }

  @override
  Future<String?> uploadPhoto(File file) async {
    uploadCalls++;
    if (onUploadPhoto != null) {
      return onUploadPhoto!(file);
    }
    return null;
  }

  @override
  Future<String> generateSticker({
    required String name,
    String brand = '',
    String category = '',
  }) async {
    generateStickerCalls++;
    if (onGenerateSticker != null) {
      return onGenerateSticker!(name: name, brand: brand, category: category);
    }
    return '';
  }

  @override
  Future<ParsedLinkItem> parseEcommerceLink(
    String text, {
    bool generateSticker = true,
  }) async {
    parseLinkCalls++;
    parsedLinkTexts.add(text);
    if (onParseEcommerceLink != null) {
      return onParseEcommerceLink!(text, generateSticker: generateSticker);
    }
    return const ParsedLinkItem(
      name: '示例商品',
      brand: '测试品牌',
      category: '数码',
      price: 299,
      platform: '京东',
      reason: '解析理由',
      sourceUrl: 'https://item.m.jd.com/product/10001234.html',
    );
  }

  @override
  Future<AiConfigStatus> getAiConfig() async => const AiConfigStatus();

  @override
  Future<void> addWish(WishItem wish) async {
    savedWishes.add(wish);
    final idx = _wishes.indexWhere((w) => w.id == wish.id);
    if (idx >= 0) {
      _wishes[idx] = wish;
    } else {
      _wishes.insert(0, wish);
    }
    notifyListeners();
  }

  @override
  Future<void> abandonWish(String wishId) async {
    abandonWishCalls++;
    if (onAbandonWish != null) {
      await onAbandonWish!(wishId);
    }
    final idx = _wishes.indexWhere((w) => w.id == wishId);
    if (idx >= 0) {
      final wish = _wishes.removeAt(idx);
      _archivedWishes.insert(0, wish.copyWith(status: WishStatus.abandoned));
      notifyListeners();
    }
  }

  @override
  Future<void> deleteWish(String wishId) async {
    deleteWishCalls++;
    if (onDeleteWish != null) {
      await onDeleteWish!(wishId);
    }
    _wishes.removeWhere((w) => w.id == wishId);
    _archivedWishes.removeWhere((w) => w.id == wishId);
    notifyListeners();
  }

  @override
  Future<void> saveItem(AssetItem item) async {
    if (onSaveItem != null) {
      await onSaveItem!(item);
    }
    savedItems.add(item);
    upsertLocalItem(item);
    notifyListeners();
  }

  void upsertLocalItem(AssetItem item) {
    final idx = _items.indexWhere((e) => e.id == item.id);
    if (idx >= 0) {
      _items[idx] = item;
    } else {
      _items.add(item);
    }
  }

  @override
  Future<void> addExtra(String itemId, String name, double amount) async {
    addExtraCalls++;
    if (onAddExtra != null) {
      await onAddExtra!(itemId, name, amount);
    }
  }

  @override
  Future<void> updateExtra(String itemId, ItemExtra extra) async {
    updateExtraCalls++;
    if (onUpdateExtra != null) {
      await onUpdateExtra!(itemId, extra);
    }
  }

  @override
  Future<void> deleteExtra(String itemId, String extraId) async {
    deleteExtraCalls++;
    if (onDeleteExtra != null) {
      await onDeleteExtra!(itemId, extraId);
    }
  }

  @override
  Future<void> retireItem(
    String itemId,
    double recovered,
    String reason,
  ) async {
    retireCalls++;
    if (onRetireItem != null) {
      await onRetireItem!(itemId, recovered, reason);
    }
  }

  @override
  Future<void> toggleHidden(String itemId) async {
    toggleHiddenCalls++;
    if (onToggleHidden != null) {
      await onToggleHidden!(itemId);
    }
  }

  @override
  Future<void> deleteItem(String itemId) async {
    deleteItemCalls++;
    if (onDeleteItem != null) {
      await onDeleteItem!(itemId);
    }
  }

  @override
  Future<void> markMaintained(String itemId) async {
    markMaintainedCalls++;
    if (onMarkMaintained != null) {
      await onMarkMaintained!(itemId);
    }
  }

  @override
  Future<void> removeReceiptPhoto(String itemId, String url) async {
    removeReceiptCalls++;
    if (onRemoveReceiptPhoto != null) {
      await onRemoveReceiptPhoto!(itemId, url);
    }
  }

  @override
  Future<Uint8List> downloadBackupZip() async =>
      Uint8List.fromList([80, 75, 3, 4]);

  @override
  Future<Uint8List> downloadExportCsv() async =>
      Uint8List.fromList('name,price'.codeUnits);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _wrapLocalizedApp(
  Widget home, {
  bool dark = false,
  double textScale = 1.0,
}) {
  return MaterialApp(
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [
      Locale('zh', 'CN'),
      Locale('zh'),
      Locale('en', 'US'),
    ],
    localizationsDelegates: const [
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    theme: DuwuTheme.build(dark),
    builder: (context, child) {
      final media = MediaQuery.of(context);
      return MediaQuery(
        data: media.copyWith(textScaler: TextScaler.linear(textScale)),
        child: child ?? const SizedBox.shrink(),
      );
    },
    home: home,
  );
}

// Minimal valid 1x1 transparent PNG so Image.file decodes cleanly in tests.
const List<int> _kTinyPngBytes = <int>[
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x06,
  0x00,
  0x00,
  0x00,
  0x1F,
  0x15,
  0xC4,
  0x89,
  0x00,
  0x00,
  0x00,
  0x0A,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0x9C,
  0x63,
  0x00,
  0x01,
  0x00,
  0x00,
  0x05,
  0x00,
  0x01,
  0x0D,
  0x0A,
  0x2D,
  0xB4,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
];

void main() {
  testWidgets('stats rows scroll above the floating dock and system inset', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(bottom: 32);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPadding);
    final vm = _FakeAppViewModel();
    await tester.pumpWidget(
      _wrapLocalizedApp(HomeShell(vm: vm), textScale: 1.2),
    );
    await tester.pumpAndSettle();
    final dock = find.ancestor(
      of: find.text('空间'),
      matching: find.byType(LiquidGlassSurface),
    );
    await tester.tap(find.descendant(of: dock, matching: find.text('统计')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    final viewport = find.descendant(
      of: find.byType(StatsPage),
      matching: find.byType(CustomScrollView),
    );
    expect(viewport, findsOneWidget);
    final bottom = tester.getBottomLeft(viewport).dy;
    expect(bottom, lessThanOrEqualTo(tester.getTopLeft(dock).dy - 6));
    expect(
      bottom,
      lessThanOrEqualTo(
        tester.getTopLeft(find.byType(LiquidGlassAddButton)).dy - 6,
      ),
    );
    expect(tester.takeException(), isNull);
  });

  group('Launcher shortcuts', () {
    Future<_FakeAppViewModel> openShell(WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(390, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final vm = _FakeAppViewModel();
      await tester.pumpWidget(_wrapLocalizedApp(HomeShell(vm: vm)));
      await tester.pumpAndSettle();
      // Let both mocked update responses finish cancelling their streams.
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      return vm;
    }

    Future<void> launch(
      WidgetTester tester,
      String action, {
      String id = '',
    }) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'com.duwu.app/native',
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('onShareReceived', {'type': action, 'text': id}),
        ),
        (_) {},
      );
      await tester.pumpAndSettle();
    }

    final name = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.hintText == '输入物品名称（必填）',
    );
    final search = find.byWidgetPredicate(
      (w) =>
          w is TextField && w.decoration?.hintText?.startsWith('搜名称') == true,
    );

    testWidgets('a second shortcut never discards an item draft', (
      tester,
    ) async {
      final vm = await openShell(tester);
      await launch(tester, 'quick_add');
      await tester.enterText(name, 'CameraDraft');
      final original = tester.widget<TextField>(name).controller;
      for (final action in ['search', 'quick_add', 'wish', 'home', 'item']) {
        await launch(tester, action);
        expect(name, findsOneWidget, reason: action);
        expect(tester.widget<TextField>(name).controller, same(original));
        expect(original!.text, 'CameraDraft');
        expect(vm.savedItems, isEmpty);
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets(
      'saving outside search results offers a route to the saved item',
      (tester) async {
        final vm = await openShell(tester);
        await launch(tester, 'search');
        await tester.enterText(search, 'Lens');
        await tester.pumpAndSettle();
        await launch(tester, 'quick_add');
        await tester.enterText(name, 'CameraTest');
        await tester.tap(find.text('保存').last);
        await tester.pumpAndSettle();
        expect(vm.savedItems.single.name, 'CameraTest');
        expect(vm.searchQuery, 'Lens');
        expect(vm.filteredItems, isEmpty);
        expect(find.textContaining('已保存'), findsOneWidget);
        await tester.tap(find.text('查看'));
        await tester.pumpAndSettle();
        expect(find.byType(ItemDetailPage), findsOneWidget);
        expect(find.text('CameraTest'), findsWidgets);
        await tester.tap(find.byIcon(Icons.arrow_back_ios_new_rounded));
        await tester.pumpAndSettle();
        expect(find.byType(ItemDetailPage), findsNothing);
        expect(search, findsOneWidget);
        await tester.pumpAndSettle();
        expect(vm.searchQuery, 'Lens');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('an item hidden after the widget was drawn stays hidden', (
      tester,
    ) async {
      final vm = await openShell(tester);
      vm.upsertLocalItem(
        const AssetItem(
          id: 'widget-item',
          name: 'Private collection',
          brand: '',
          category: '数码',
          price: 50,
          purchaseDate: '2026-01-01',
          status: ItemStatus.active,
          room: '书房',
          container: '桌面',
          hidden: true,
        ),
      );
      await tester.pumpAndSettle();
      await launch(tester, 'item', id: 'widget-item');
      expect(find.byType(ItemDetailPage), findsNothing);
      expect(find.text('Private collection'), findsNothing);
      expect(tester.takeException(), isNull);
      vm.upsertLocalItem(vm.rawAllItems.single.copyWith(hidden: false));
      await tester.pumpAndSettle();
      await launch(tester, 'item', id: 'widget-item');
      expect(find.byType(ItemDetailPage), findsOneWidget);
      expect(find.text('Private collection'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a second shortcut keeps a pending wishlist edit', (
      tester,
    ) async {
      await openShell(tester);
      await launch(tester, 'wish');
      await tester.tap(find.byType(LiquidGlassAddButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('手动记一个心愿'));
      await tester.pumpAndSettle();
      final field = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == '心仪物品名称',
      );
      await tester.enterText(field, 'Film camera');
      await launch(tester, 'quick_add');
      expect(field, findsOneWidget);
      expect(tester.widget<TextField>(field).controller?.text, 'Film camera');
      expect(name, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('launching search closes the quick action menu', (
      tester,
    ) async {
      await openShell(tester);
      await tester.tap(find.byType(LiquidGlassAddButton));
      await tester.pumpAndSettle();
      expect(find.text('拍照添加'), findsOneWidget);
      await launch(tester, 'search');
      expect(search, findsOneWidget);
      expect(find.text('拍照添加'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'relaunching search while open restores focus and TextInput.show across lifecycle transitions',
      (tester) async {
        addTearDown(
          () => tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          ),
        );
        int textInputShowCount() => tester.testTextInput.log
            .where((call) => call.method == 'TextInput.show')
            .length;

        final vm = await openShell(tester);
        await launch(tester, 'search');
        expect(search, findsOneWidget);
        await tester.enterText(search, 'Lens');
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(search).focusNode?.hasFocus, isTrue);

        // Hot-relaunch while already open and resumed.
        final showsBeforeResumedRelaunch = textInputShowCount();
        await launch(tester, 'search');
        expect(search, findsOneWidget);
        expect(vm.searchQuery, 'Lens');
        expect(tester.widget<TextField>(search).controller?.text, 'Lens');
        expect(tester.widget<TextField>(search).focusNode?.hasFocus, isTrue);
        expect(textInputShowCount(), greaterThan(showsBeforeResumedRelaunch));
        expect(tester.testTextInput.isVisible, isTrue);

        // Hot-relaunch while inactive defers IME until resumed.
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump();
        final showsWhileInactive = textInputShowCount();
        await launch(tester, 'search');
        expect(search, findsOneWidget);
        expect(tester.widget<TextField>(search).focusNode?.hasFocus, isFalse);
        expect(textInputShowCount(), showsWhileInactive);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(search, findsOneWidget);
        expect(vm.searchQuery, 'Lens');
        expect(tester.widget<TextField>(search).controller?.text, 'Lens');
        expect(tester.widget<TextField>(search).focusNode?.hasFocus, isTrue);
        expect(textInputShowCount(), greaterThan(showsWhileInactive));
        expect(tester.testTextInput.isVisible, isTrue);

        // Hot-relaunch while paused restores focus and IME upon resume.
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        final showsWhilePaused = textInputShowCount();
        await launch(tester, 'search');
        expect(textInputShowCount(), showsWhilePaused);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(search, findsOneWidget);
        expect(vm.searchQuery, 'Lens');
        expect(tester.widget<TextField>(search).controller?.text, 'Lens');
        expect(tester.widget<TextField>(search).focusNode?.hasFocus, isTrue);
        expect(textInputShowCount(), greaterThan(showsWhilePaused));
        expect(tester.testTextInput.isVisible, isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'unknown top route shows neutral guidance without popping while active blocker keeps editing notice and read-only detail closes safely',
      (tester) async {
        final vm = await openShell(tester);
        vm.upsertLocalItem(
          const AssetItem(
            id: 'detail-item',
            name: 'Desk Lamp',
            brand: '',
            category: '家居',
            price: 199,
            purchaseDate: '2026-01-01',
            status: ItemStatus.active,
            room: '书房',
            container: '桌面',
          ),
        );
        await tester.pumpAndSettle();

        // Non-allowlisted top route stays open with neutral guidance.
        final nav = Navigator.of(tester.element(find.byType(HomeShell)));
        nav.push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Center(child: Text('未知二级页'))),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('未知二级页'), findsOneWidget);

        await launch(tester, 'quick_add');
        expect(find.text('未知二级页'), findsOneWidget);
        expect(name, findsNothing);
        expect(find.text('请先返回首页，再使用桌面快捷入口'), findsOneWidget);
        expect(find.textContaining('未完成的编辑'), findsNothing);

        // Registered draft/work blocker preserves the existing editing message.
        final unregister = ShortcutNavigationGuard.registerBlocker(() => true);
        addTearDown(unregister);
        await launch(tester, 'quick_add');
        expect(find.text('未知二级页'), findsOneWidget);
        expect(name, findsNothing);
        expect(find.text('当前有未完成的编辑，请先保存或返回后再切换'), findsOneWidget);
        expect(find.text('请先返回首页，再使用桌面快捷入口'), findsNothing);
        unregister();

        nav.pop();
        await tester.pumpAndSettle();
        expect(find.text('未知二级页'), findsNothing);

        // Read-only detail page without blockers closes safely on shortcut.
        await launch(tester, 'item', id: 'detail-item');
        expect(find.byType(ItemDetailPage), findsOneWidget);
        expect(find.text('Desk Lamp'), findsWidgets);

        await launch(tester, 'search');
        expect(find.byType(ItemDetailPage), findsNothing);
        expect(search, findsOneWidget);
        expect(tester.widget<TextField>(search).focusNode?.hasFocus, isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  });

  testWidgets(
    'ItemsPage shows direct 手动添加 button only in true empty all-items view and differentiates category/search empty states',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final vm = _FakeAppViewModel();
      await tester.pumpWidget(
        _wrapLocalizedApp(Scaffold(body: ItemsPage(vm: vm))),
      );

      // True empty all-items view shows primary direct manual add CTA
      expect(find.text('万物有归处'), findsOneWidget);
      expect(find.text('仅存本机 · 绑定'), findsOneWidget);
      expect(vm.privacyMode, isFalse);
      await tester.tap(find.text('在役总资产 · 0 件'));
      await tester.pump();
      expect(vm.privacyMode, isTrue);
      await tester.tap(find.byIcon(Icons.visibility_off_outlined));
      await tester.pump();
      expect(vm.privacyMode, isFalse);
      expect(find.text('手动添加'), findsOneWidget);

      // Category empty state hides first-item manual add CTA and shows category reset
      await tester.tap(find.text('摄影'));
      await tester.pumpAndSettle();
      expect(find.text('「摄影」分类下暂无物品'), findsOneWidget);
      expect(find.text('查看全部分类'), findsOneWidget);
      expect(find.text('手动添加'), findsNothing);

      // Returning to all restores the true empty all-items CTA
      await tester.tap(find.text('查看全部分类'));
      await tester.pumpAndSettle();
      expect(find.text('手动添加'), findsOneWidget);

      // Search empty state differentiates from category/all empty states
      vm.setSearchQuery('不存在的镜头');
      await tester.pumpAndSettle();
      expect(find.text('未找到「不存在的镜头」'), findsOneWidget);
      expect(find.text('清空搜索'), findsOneWidget);
      expect(find.text('手动添加'), findsNothing);

      await tester.tap(find.text('清空搜索'));
      await tester.pumpAndSettle();
      expect(find.text('手动添加'), findsOneWidget);

      // Tapping 手动添加 directly opens the manual add sheet
      await tester.tap(find.text('手动添加'));
      await tester.pumpAndSettle();
      expect(find.text('新物品'), findsOneWidget);
      expect(find.text('购入日期'), findsOneWidget);
    },
  );

  testWidgets(
    'AddItemSheet shows adjacent name/price errors, clears on correction, blocks invalid amounts, and allows free/blank save',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final vm = _FakeAppViewModel();
      await tester.pumpWidget(
        _wrapLocalizedApp(
          Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: FilledButton(
                  onPressed: () => showAddItemSheet(
                    ctx,
                    vm,
                    nowProvider: () => DateTime(2026, 6, 15),
                  ),
                  child: const Text('打开'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();

      // Saving without name shows inline name error instead of old unanchored AI notice
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('请填写物品名称'), findsOneWidget);
      expect(find.textContaining('请填写物品名称，或先拍照'), findsNothing);
      expect(vm.savedItems, isEmpty);

      // Typing a valid name immediately clears the name error
      final nameField = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == '输入物品名称（必填）',
      );
      await tester.enterText(nameField, '理光 GR3');
      await tester.pumpAndSettle();
      expect(find.text('请填写物品名称'), findsNothing);

      // Entering a negative price blocks saving and shows adjacent error
      final priceField = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == '0',
      );
      await tester.enterText(priceField, '-99');
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('价格不能为负数'), findsOneWidget);
      expect(vm.savedItems, isEmpty);

      // Entering non-finite text blocks saving
      await tester.enterText(priceField, 'Infinity');
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('请输入有效的非负金额（留空或 0 表示免费）'), findsOneWidget);
      expect(vm.savedItems, isEmpty);

      // Clearing price (blank = legitimate free) clears error and saves cleanly
      await tester.enterText(priceField, '');
      await tester.pumpAndSettle();
      expect(find.text('请输入有效的非负金额（留空或 0 表示免费）'), findsNothing);

      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(vm.savedItems, hasLength(1));
      expect(vm.savedItems.single.name, '理光 GR3');
      expect(vm.savedItems.single.price, 0.0);
      expect(vm.savedItems.single.purchaseDate, '2026-06-15');
    },
  );

  testWidgets(
    'AddItemSheet labels 购入日期, opens Chinese date picker, disallows future date, and clamps out-of-range stored data',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final fixedToday = DateTime(2026, 6, 15);
      const futureStoredItem = AssetItem(
        id: 'it_future',
        name: '富士 X100VI',
        brand: 'Fujifilm',
        category: '摄影',
        price: 11390,
        purchaseDate: '2029-12-31',
        status: ItemStatus.active,
        room: '书房',
        container: '防潮箱',
      );
      final vm = _FakeAppViewModel(initialItems: [futureStoredItem]);

      await tester.pumpWidget(
        _wrapLocalizedApp(
          Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: FilledButton(
                  onPressed: () => showAddItemSheet(
                    ctx,
                    vm,
                    initialItem: futureStoredItem,
                    nowProvider: () => fixedToday,
                  ),
                  child: const Text('编辑'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('编辑'));
      await tester.pumpAndSettle();

      expect(find.text('购入日期'), findsOneWidget);
      expect(find.text('日期'), findsNothing);
      // Out-of-range future stored date is clamped to today
      expect(find.text('2026-06-15'), findsOneWidget);

      await tester.ensureVisible(find.text('购入日期'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('购入日期'));
      await tester.pumpAndSettle();

      // Chinese Material date picker opens cleanly without crashing
      final picker = find.byType(DatePickerDialog);
      expect(picker, findsOneWidget);
      expect(
        find.descendant(of: picker, matching: find.text('选择购入日期')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: picker, matching: find.text('Select date')),
        findsNothing,
      );
      expect(
        find.descendant(of: picker, matching: find.text('取消')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: picker, matching: find.text('确定')),
        findsOneWidget,
      );

      final dialog = tester.widget<DatePickerDialog>(picker);
      expect(dialog.firstDate, kPurchaseDateMin);
      expect(dialog.lastDate, DateTime(2026, 6, 15));
      expect(dialog.initialDate, DateTime(2026, 6, 15));
    },
  );

  testWidgets(
    'No-photo camera item renders category fallback in grid and compact header in detail under large text in both themes',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const cameraItem = AssetItem(
        id: 'it_cam',
        name: '富士 X100VI',
        brand: 'Fujifilm',
        category: '摄影',
        price: 11390,
        purchaseDate: '2026-01-10',
        status: ItemStatus.active,
        room: '书房',
        container: '防潮箱',
        imageUrl: '',
      );

      for (final dark in [false, true]) {
        final vm = _FakeAppViewModel(initialItems: const [cameraItem]);

        // Grid view: camera-specific fallback instead of generic archive box
        await tester.pumpWidget(
          _wrapLocalizedApp(
            Scaffold(body: ItemsPage(vm: vm)),
            dark: dark,
            textScale: 1.35,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byIcon(Icons.photo_camera_outlined), findsOneWidget);
        expect(find.byIcon(Icons.inventory_2_outlined), findsNothing);
        expect(tester.takeException(), isNull);

        // Detail view: compact category fallback instead of giant 4:3 empty box
        await tester.pumpWidget(
          _wrapLocalizedApp(
            ItemDetailPage(vm: vm, itemId: cameraItem.id),
            dark: dark,
            textScale: 1.35,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byIcon(Icons.photo_camera_outlined), findsOneWidget);
        expect(find.text('暂无物品图片'), findsOneWidget);
        expect(find.byIcon(Icons.inventory_2_outlined), findsNothing);
        expect(find.byType(AspectRatio), findsNothing);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'AddItemSheet initial photo preview does not auto-recognize or upload, shows quiet optional AI when bound and neutral status when unbound, and preserves manual fields',
    (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('duwu_preview_test_');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final photoFile = File('${tempDir.path}/sample.png')
        ..writeAsBytesSync(_kTinyPngBytes);

      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // Unbound server: preview only, neutral status, no warning or settings CTA.
      final unboundVm = _FakeAppViewModel(serverConfigured: false);
      await tester.pumpWidget(
        _wrapLocalizedApp(
          Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: FilledButton(
                  onPressed: () => showAddItemSheet(
                    ctx,
                    unboundVm,
                    initialPhotoFile: photoFile,
                  ),
                  child: const Text('打开未绑定'),
                ),
              ),
            ),
          ),
          textScale: 1.3,
        ),
      );

      await tester.tap(find.text('打开未绑定'));
      await tester.pumpAndSettle();

      expect(unboundVm.recognizeCalls, 0);
      expect(unboundVm.uploadCalls, 0);
      expect(find.text('照片已选好，可手动填写'), findsOneWidget);
      expect(find.text('AI 识物'), findsNothing);
      expect(find.text('去配置 →'), findsNothing);
      expect(find.textContaining('Gemini API Key'), findsNothing);
      expect(tester.takeException(), isNull);

      final unboundName = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == '输入物品名称（必填）',
      );
      await tester.ensureVisible(unboundName);
      await tester.enterText(unboundName, '随身相机');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      expect(unboundVm.recognizeCalls, 0);
      expect(unboundVm.uploadCalls, 0);
      expect(unboundVm.savedItems, hasLength(1));
      expect(unboundVm.savedItems.single.imageUrl, 'file:${photoFile.path}');

      // Bound server: preview only until user explicitly invokes optional AI 识物.
      final boundVm = _FakeAppViewModel(
        serverConfigured: true,
        recognizeResponse: const AiRecognizeResult(
          container: '',
          note: '',
          stickerUrl: '',
          originalUrl: '',
          name: 'AI 识别名称',
          brand: 'Ricoh',
          category: '摄影',
          estimatedPrice: 6999,
          room: '卧室',
        ),
      );
      await tester.pumpWidget(
        _wrapLocalizedApp(
          Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: FilledButton(
                  onPressed: () => showAddItemSheet(
                    ctx,
                    boundVm,
                    initialPhotoFile: photoFile,
                  ),
                  child: const Text('打开已绑定'),
                ),
              ),
            ),
          ),
          textScale: 1.3,
        ),
      );

      await tester.tap(find.text('打开已绑定'));
      await tester.pumpAndSettle();

      expect(boundVm.recognizeCalls, 0);
      expect(boundVm.uploadCalls, 0);
      expect(find.text('AI 识物'), findsOneWidget);
      expect(find.textContaining('Gemini'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Manual non-empty inputs must be preserved when optional AI runs.
      final boundPrice = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == '0',
      );
      final boundName = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == '请输入物品名称',
      );
      await tester.ensureVisible(boundPrice);
      await tester.enterText(boundPrice, '5200');
      await tester.ensureVisible(boundName);
      await tester.enterText(boundName, '我的 GR3');
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('AI 识物'));
      await tester.tap(find.text('AI 识物'));
      await tester.pumpAndSettle();

      expect(boundVm.recognizeCalls, 1);
      expect(tester.widget<TextField>(boundName).controller?.text, '我的 GR3');
      expect(tester.widget<TextField>(boundPrice).controller?.text, '5200');
      final brandField = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == '自动识别或选填',
      );
      expect(tester.widget<TextField>(brandField).controller?.text, 'Ricoh');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Large-text photo preview waits for explicit AI consent before recognition',
    (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('duwu_auto_ai_test_');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final photoFile = File('${tempDir.path}/sample.png')
        ..writeAsBytesSync(_kTinyPngBytes);

      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final vm = _FakeAppViewModel(
        serverConfigured: true,
        recognizeResponse: const AiRecognizeResult(
          container: '',
          note: '',
          stickerUrl: '',
          originalUrl: '',
          name: '富士 X100VI',
          brand: 'Fujifilm',
          category: '摄影',
          estimatedPrice: 11390,
          room: '',
        ),
      );
      await tester.pumpWidget(
        _wrapLocalizedApp(
          Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: FilledButton(
                  onPressed: () =>
                      showAddItemSheet(ctx, vm, initialPhotoFile: photoFile),
                  child: const Text('选择照片'),
                ),
              ),
            ),
          ),
          textScale: 1.3,
        ),
      );

      await tester.tap(find.text('选择照片'));
      await tester.pumpAndSettle();
      expect(vm.recognizeCalls, 0);
      expect(find.textContaining('Gemini'), findsOneWidget);
      await tester.tap(find.text('AI 识物'));
      await tester.pumpAndSettle();
      expect(vm.recognizeCalls, 1);
      final nameField = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == '请输入物品名称',
      );
      expect(tester.widget<TextField>(nameField).controller?.text, '富士 X100VI');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ItemsPage shows compact amber settings actions for unconfirmed LAN HTTP and locked secure store at 360dp 1.3x, while keeping retry for genuine network errors',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      for (final dark in [false, true]) {
        // 1. Old HTTP LAN upgrade without allowInsecureLanHttp=true
        var settingsOpens = 0;
        final lanVm = _FakeAppViewModel(
          serverConfig: const ServerConfig(
            baseUrl: 'http://192.168.1.20:8080',
            apiToken: 'tok',
            allowInsecureLanHttp: false,
          ),
          lastSyncError: '局域网明文 HTTP 连接需要明确确认风险后才能启用',
          pendingSyncCount: 2,
        );
        await tester.pumpWidget(
          _wrapLocalizedApp(
            Scaffold(
              body: ItemsPage(vm: lanVm, onOpenSettings: () => settingsOpens++),
            ),
            dark: dark,
            textScale: 1.3,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('同步失败 · 重试'), findsNothing);
        expect(find.textContaining('待同步 2 条 · 重试'), findsNothing);
        expect(find.text('需确认 · 设置'), findsOneWidget);
        expect(find.text('局域网 HTTP 同步需先确认风险（2 条待同步）'), findsOneWidget);
        expect(find.text('去设置'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('需确认 · 设置'));
        await tester.pump();
        await tester.tap(find.text('去设置'));
        await tester.pump();
        expect(lanVm.syncCalls, 0);
        expect(settingsOpens, 2);

        // 2. Secure store locked (serverConfigWarning != null while unbound)
        settingsOpens = 0;
        const lockWarning = '暂时无法读取服务器凭证。已保留本机记录，请解锁设备后重启应用。';
        final lockedVm = _FakeAppViewModel(
          serverConfig: const ServerConfig(),
          serverConfigWarning: lockWarning,
        );
        await tester.pumpWidget(
          _wrapLocalizedApp(
            Scaffold(
              body: ItemsPage(
                vm: lockedVm,
                onOpenSettings: () => settingsOpens++,
              ),
            ),
            dark: dark,
            textScale: 1.3,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('仅存本机 · 绑定'), findsNothing);
        expect(find.text('凭证受限 · 设置'), findsOneWidget);
        expect(find.text(lockWarning), findsOneWidget);
        expect(find.text('去设置'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('去设置'));
        await tester.pump();
        expect(lockedVm.syncCalls, 0);
        expect(settingsOpens, 1);

        // 3. Genuine network error on valid HTTPS keeps standard retry action
        settingsOpens = 0;
        final netErrVm = _FakeAppViewModel(
          serverConfig: const ServerConfig(
            baseUrl: 'https://example.invalid',
            apiToken: 'tok',
          ),
          lastSyncError: '无法连接到服务器，请检查网络连接与服务器地址',
        );
        await tester.pumpWidget(
          _wrapLocalizedApp(
            Scaffold(
              body: ItemsPage(
                vm: netErrVm,
                onOpenSettings: () => settingsOpens++,
              ),
            ),
            dark: dark,
            textScale: 1.3,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('同步失败 · 重试'), findsOneWidget);
        expect(find.text('去设置'), findsNothing);
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('同步失败 · 重试'));
        await tester.pump();
        expect(netErrVm.syncCalls, 1);
        expect(settingsOpens, 0);

        // 4. Explicitly confirmed LAN HTTP with genuine network error still allows retry
        settingsOpens = 0;
        final confirmedLanVm = _FakeAppViewModel(
          serverConfig: const ServerConfig(
            baseUrl: 'http://192.168.1.20:8080',
            apiToken: 'tok',
            allowInsecureLanHttp: true,
          ),
          lastSyncError: '连接超时，请检查网络或确认服务器已正常启动',
        );
        await tester.pumpWidget(
          _wrapLocalizedApp(
            Scaffold(
              body: ItemsPage(
                vm: confirmedLanVm,
                onOpenSettings: () => settingsOpens++,
              ),
            ),
            dark: dark,
            textScale: 1.3,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('同步失败 · 重试'), findsOneWidget);
        expect(find.text('去设置'), findsNothing);
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('同步失败 · 重试'));
        await tester.pump();
        expect(confirmedLanVm.syncCalls, 1);
        expect(settingsOpens, 0);
      }
    },
  );

  testWidgets(
    'AddItemSheet recovers from save failure, retains draft, shows sanitized error, and reuses item ID on retry without duplicates',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var tick = 0;
      DateTime advancingNow() => DateTime(2026, 6, 15, 12, 0, tick++);

      final attemptedIds = <String>[];
      late final _FakeAppViewModel vm;
      var attempt = 0;
      vm = _FakeAppViewModel(
        onSaveItem: (item) async {
          attempt++;
          attemptedIds.add(item.id);
          if (attempt == 1) {
            // Simulate partial local mutation before persistence fails.
            vm.upsertLocalItem(item);
            throw const FileSystemException(
              'Cannot write snapshot',
              '/private/var/duwu/snapshot.json',
              OSError('No space left on device', 28),
            );
          }
          if (attempt == 2) {
            throw const DuwuSyncException(
              ServerBindErrorCode.syncFailed,
              '待同步记录写入失败，请稍后重试',
            );
          }
        },
      );

      await tester.pumpWidget(
        _wrapLocalizedApp(
          Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: FilledButton(
                  onPressed: () =>
                      showAddItemSheet(ctx, vm, nowProvider: advancingNow),
                  child: const Text('打开'),
                ),
              ),
            ),
          ),
          textScale: 1.3,
        ),
      );

      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();

      final priceField = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == '0',
      );
      final nameField = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == '输入物品名称（必填）',
      );
      await tester.ensureVisible(priceField);
      await tester.enterText(priceField, '399');
      await tester.ensureVisible(nameField);
      await tester.enterText(nameField, '降噪耳机');
      await tester.pumpAndSettle();

      // Attempt 1: raw FileSystemException is sanitized; CTA recovers; draft stays
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      expect(find.text('新物品'), findsOneWidget);
      expect(find.text('未能保存到本机，请检查设备剩余空间后重试'), findsOneWidget);
      expect(find.textContaining('/private/var'), findsNothing);
      expect(find.text('重试'), findsOneWidget);
      expect(tester.widget<TextField>(nameField).controller?.text, '降噪耳机');
      expect(tester.widget<TextField>(priceField).controller?.text, '399');
      expect(tester.takeException(), isNull);

      // Attempt 2 via inline 重试: DuwuSyncException message shown, same ID reused
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();

      expect(find.text('新物品'), findsOneWidget);
      expect(find.text('待同步记录写入失败，请稍后重试'), findsOneWidget);
      expect(tester.widget<TextField>(nameField).controller?.text, '降噪耳机');

      // Attempt 3 via top-right 保存: succeeds, pops sheet, single item with same ID
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      expect(find.text('新物品'), findsNothing);
      expect(attemptedIds, hasLength(3));
      expect(attemptedIds.toSet(), hasLength(1));
      expect(vm.rawAllItems, hasLength(1));
      expect(vm.rawAllItems.single.id, attemptedIds.first);
      expect(vm.rawAllItems.single.name, '降噪耳机');
      expect(vm.rawAllItems.single.price, 399.0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ItemDetailPage bottom sheets dispose controllers and focus nodes on unmount without early disposal during exit transition',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final item = AssetItem(
        id: 'it_cam',
        name: '富士 X100VI',
        brand: 'Fujifilm',
        category: '摄影',
        price: 11390,
        purchaseDate: '2026-01-10',
        status: ItemStatus.active,
        room: '书房',
        container: '防潮箱',
        extras: [
          ItemExtra(
            id: 'ex_1',
            itemId: 'it_cam',
            name: 'UV 滤镜',
            amount: 180,
            date: '2026-02-01',
          ),
        ],
      );
      final vm = _FakeAppViewModel(initialItems: [item]);

      await tester.pumpWidget(
        _wrapLocalizedApp(ItemDetailPage(vm: vm, itemId: item.id)),
      );
      await tester.pumpAndSettle();

      Future<void> verifySheetLifecycle({
        required Finder openTrigger,
        required Finder closeTrigger,
        required int expectedFieldCount,
      }) async {
        await tester.tap(openTrigger);
        await tester.pumpAndSettle();

        final fields = tester
            .widgetList<TextField>(find.byType(TextField))
            .toList();
        expect(fields, hasLength(expectedFieldCount));
        final resources = <ChangeNotifier>[
          for (final f in fields) ...[f.controller!, f.focusNode!],
        ];

        await tester.tap(closeTrigger);
        // Halfway through the modal exit transition, resources must still be alive.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull);
        for (final r in resources) {
          expect(ChangeNotifier.debugAssertNotDisposed(r), isTrue);
        }

        // After exit transition completes and sheet unmounts, all resources are disposed.
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        for (final r in resources) {
          expect(
            () => ChangeNotifier.debugAssertNotDisposed(r),
            throwsFlutterError,
          );
        }
      }

      // 1. Add extra sheet
      await verifySheetLifecycle(
        openTrigger: find.text('追加配件 / 维修'),
        closeTrigger: find.text('取消'),
        expectedFieldCount: 2,
      );

      // 2. Edit extra sheet
      await tester.scrollUntilVisible(find.text('UV 滤镜 · 2026-02-01'), 200);
      await tester.pumpAndSettle();
      await verifySheetLifecycle(
        openTrigger: find.text('UV 滤镜 · 2026-02-01'),
        closeTrigger: find.text('保存'),
        expectedFieldCount: 2,
      );
      expect(vm.updateExtraCalls, 1);

      // 3. Retire sheet
      await verifySheetLifecycle(
        openTrigger: find.text('退役 / 转卖结算'),
        closeTrigger: find.text('取消'),
        expectedFieldCount: 1,
      );
    },
  );

  testWidgets(
    'AddItemSheet redacts AI errors, preserves 412 settings action, and allows one-tap photo retry without auto-running AI',
    (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('duwu_ai_err_test_');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final photoFile = File('${tempDir.path}/sample.png')
        ..writeAsBytesSync(_kTinyPngBytes);

      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var recognizeAttempt = 0;
      var stickerAttempt = 0;
      final vm = _FakeAppViewModel(
        serverConfigured: true,
        onRecognizePhoto: (_) async {
          recognizeAttempt++;
          if (recognizeAttempt == 1) {
            throw ApiHttpException(
              502,
              'Server error 502',
              responseBody: 'upstream secret detail',
              uri: Uri.parse(
                'https://private.lan.invalid:8443/api/v1/ai/recognize',
              ),
            );
          }
          if (recognizeAttempt == 2) {
            throw ApiHttpException(
              412,
              'Server error 412',
              responseBody: '{"error":"GEMINI_API_KEY missing"}',
              uri: Uri.parse(
                'https://private.lan.invalid:8443/api/v1/ai/recognize',
              ),
            );
          }
          return const AiRecognizeResult(
            name: '理光 GR3',
            brand: 'Ricoh',
            category: '摄影',
            estimatedPrice: 6599,
            room: '书房',
            container: '防潮箱',
            note: '',
            stickerUrl: '',
            originalUrl: '',
          );
        },
        onUploadPhoto: (_) async {
          if (recognizeAttempt == 1) {
            throw const SocketException(
              'Failed host lookup: private.lan.invalid',
            );
          }
          return null;
        },
        onGenerateSticker: ({required name, brand = '', category = ''}) async {
          stickerAttempt++;
          if (stickerAttempt == 1) {
            throw ApiHttpException(
              500,
              'Server error 500',
              uri: Uri.parse(
                'https://private.lan.invalid:8443/api/v1/ai/sticker',
              ),
            );
          }
          throw ApiHttpException(
            412,
            'Server error 412',
            responseBody: 'GEMINI_API_KEY',
            uri: Uri.parse(
              'https://private.lan.invalid:8443/api/v1/ai/sticker',
            ),
          );
        },
      );

      await tester.pumpWidget(
        _wrapLocalizedApp(
          Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: FilledButton(
                  onPressed: () =>
                      showAddItemSheet(ctx, vm, initialPhotoFile: photoFile),
                  child: const Text('打开'),
                ),
              ),
            ),
          ),
          textScale: 1.3,
        ),
      );

      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();

      // AI must never auto-run for a selected photo.
      expect(vm.recognizeCalls, 0);
      expect(find.text('AI 识物'), findsOneWidget);

      // 1. Transient 502 error + failed fallback upload: redacted + one-tap retry.
      await tester.ensureVisible(find.text('AI 识物'));
      await tester.tap(find.text('AI 识物'));
      await tester.pumpAndSettle();

      expect(vm.recognizeCalls, 1);
      expect(find.textContaining('服务器内部异常（502）'), findsOneWidget);
      expect(find.textContaining('private.lan.invalid'), findsNothing);
      expect(find.textContaining('8443'), findsNothing);
      expect(find.textContaining('HttpException'), findsNothing);
      expect(find.textContaining('Server error'), findsNothing);
      expect(find.textContaining('upstream secret'), findsNothing);
      expect(find.text('重试 AI 识物'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 2. Retry hits 412: keeps special Gemini API Key CTA, hides raw URL, keeps retry.
      await tester.ensureVisible(find.text('重试 AI 识物'));
      await tester.tap(find.text('重试 AI 识物'));
      await tester.pumpAndSettle();

      expect(vm.recognizeCalls, 2);
      expect(
        find.text('尚未配置 Gemini API Key，先在设置中填入即可开启 AI 识物与手绘'),
        findsOneWidget,
      );
      expect(find.text('去配置 →'), findsOneWidget);
      expect(find.textContaining('private.lan.invalid'), findsNothing);
      expect(find.text('重试 AI 识物'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 3. One-tap retry succeeds: fills form and clears retry CTA.
      await tester.ensureVisible(find.text('重试 AI 识物'));
      await tester.tap(find.text('重试 AI 识物'));
      await tester.pumpAndSettle();

      expect(vm.recognizeCalls, 3);
      final nameField = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == '请输入物品名称',
      );
      expect(tester.widget<TextField>(nameField).controller?.text, '理光 GR3');
      expect(find.text('重试 AI 识物'), findsNothing);
      expect(tester.takeException(), isNull);

      // 4. Redraw from text: redacts 500 error and preserves 412 special case.
      await tester.ensureVisible(find.text('手绘'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('手绘'));
      await tester.pumpAndSettle();

      expect(vm.generateStickerCalls, 1);
      expect(find.textContaining('生成手绘贴图失败：服务器内部异常（500）'), findsOneWidget);
      expect(find.textContaining('private.lan.invalid'), findsNothing);
      expect(find.textContaining('HttpException'), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.ensureVisible(find.text('手绘'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('手绘'));
      await tester.pumpAndSettle();

      expect(vm.generateStickerCalls, 2);
      expect(find.text('请先在设置中填入 Gemini API Key'), findsOneWidget);
      expect(find.text('去配置 →'), findsOneWidget);
      expect(find.textContaining('private.lan.invalid'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ItemDetailPage expense and retire sheets preserve drafts on persistence failure and succeed on retry',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const item = AssetItem(
        id: 'it_cam',
        name: '富士 X100VI',
        brand: 'Fujifilm',
        category: '摄影',
        price: 11390,
        purchaseDate: '2026-01-10',
        status: ItemStatus.active,
        room: '书房',
        container: '防潮箱',
        extras: [
          ItemExtra(
            id: 'ex_1',
            itemId: 'it_cam',
            name: 'UV 滤镜',
            amount: 180,
            date: '2026-02-01',
          ),
        ],
      );

      var addAttempt = 0;
      var updateAttempt = 0;
      var deleteAttempt = 0;
      var retireAttempt = 0;
      final vm = _FakeAppViewModel(
        initialItems: const [item],
        onAddExtra: (_, _, _) async {
          addAttempt++;
          if (addAttempt == 1) {
            throw const FileSystemException(
              'Disk full',
              '/private/var/duwu/snapshot.json',
              OSError('No space left on device', 28),
            );
          }
        },
        onUpdateExtra: (_, _) async {
          updateAttempt++;
          if (updateAttempt == 1) {
            throw const DuwuSyncException(
              ServerBindErrorCode.syncFailed,
              '待同步记录写入失败，请稍后重试',
            );
          }
        },
        onDeleteExtra: (_, _) async {
          deleteAttempt++;
          if (deleteAttempt == 1) {
            throw const FileSystemException(
              'Read-only fs',
              '/private/var/duwu/snapshot.json',
            );
          }
        },
        onRetireItem: (_, _, _) async {
          retireAttempt++;
          if (retireAttempt == 1) {
            throw const FileSystemException(
              'Cannot write',
              '/private/var/duwu/snapshot.json',
            );
          }
        },
      );

      await tester.pumpWidget(
        _wrapLocalizedApp(
          ItemDetailPage(vm: vm, itemId: item.id),
          textScale: 1.2,
        ),
      );
      await tester.pumpAndSettle();

      // 1. Add extra: keeps draft and shows sanitized error, then succeeds on retry.
      await tester.tap(find.text('追加配件 / 维修'));
      await tester.pumpAndSettle();

      final addNameField = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == '项目（如：保护壳、换电池、维修）',
      );
      final addAmtField = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == '金额 (¥)',
      );
      await tester.enterText(addNameField, '原装电池');
      await tester.enterText(addAmtField, '299');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      expect(find.text('追加费用'), findsOneWidget);
      expect(find.text('未能保存到本机，请检查设备剩余空间后重试'), findsOneWidget);
      expect(find.textContaining('/private/var'), findsNothing);
      expect(tester.widget<TextField>(addNameField).controller?.text, '原装电池');
      expect(tester.widget<TextField>(addAmtField).controller?.text, '299');

      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('追加费用'), findsNothing);
      expect(vm.addExtraCalls, 2);

      // 2. Edit extra save: keeps draft on failure and succeeds on retry.
      await tester.scrollUntilVisible(
        find.text('UV 滤镜 · 2026-02-01'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('UV 滤镜 · 2026-02-01'));
      await tester.pumpAndSettle();

      final editNameField = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == '项目名称',
      );
      await tester.enterText(editNameField, '多层镀膜滤镜');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      expect(find.text('编辑附加费用'), findsOneWidget);
      expect(find.text('待同步记录写入失败，请稍后重试'), findsOneWidget);
      expect(
        tester.widget<TextField>(editNameField).controller?.text,
        '多层镀膜滤镜',
      );

      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('编辑附加费用'), findsNothing);
      expect(vm.updateExtraCalls, 2);

      // 3. Delete extra: keeps sheet open with error on failure and succeeds on retry.
      await tester.tap(find.text('UV 滤镜 · 2026-02-01'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();

      expect(find.text('编辑附加费用'), findsOneWidget);
      expect(find.text('未能保存到本机，请检查设备剩余空间后重试'), findsOneWidget);
      expect(find.textContaining('/private/var'), findsNothing);

      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(find.text('编辑附加费用'), findsNothing);
      expect(vm.deleteExtraCalls, 2);

      // 4. Retire sheet: preserves entered amount on failure and succeeds on retry.
      await tester.tap(find.text('退役 / 转卖结算'));
      await tester.pumpAndSettle();

      final recField = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == '0',
      );
      await tester.enterText(recField, '8800');
      await tester.tap(find.text('确认'));
      await tester.pumpAndSettle();

      expect(find.text('退役结算'), findsOneWidget);
      expect(find.text('未能保存到本机，请检查设备剩余空间后重试'), findsOneWidget);
      expect(find.textContaining('/private/var'), findsNothing);
      expect(tester.widget<TextField>(recField).controller?.text, '8800');

      await tester.tap(find.text('确认'));
      await tester.pumpAndSettle();
      expect(find.text('退役结算'), findsNothing);
      expect(vm.retireCalls, 2);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ItemDetailPage maintenance, hide, delete, and receipt removal avoid false success or popping on failure',
    (tester) async {
      final tempDir = Directory.systemTemp.createTempSync(
        'duwu_detail_err_test_',
      );
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final receiptFile = File('${tempDir.path}/receipt.png')
        ..writeAsBytesSync(_kTinyPngBytes);

      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final item = AssetItem(
        id: 'it_cam',
        name: '富士 X100VI',
        brand: 'Fujifilm',
        category: '摄影',
        price: 11390,
        purchaseDate: '2026-01-10',
        status: ItemStatus.active,
        room: '书房',
        container: '防潮箱',
        maintenanceDays: 30,
        lastMaintainedDate: '2026-01-01',
        receiptUrls: ['file:${receiptFile.path}'],
      );

      final vm = _FakeAppViewModel(
        initialItems: [item],
        onMarkMaintained: (_) async {
          throw const FileSystemException(
            'IO error',
            '/data/user/0/duwu/snapshot.json',
          );
        },
        onToggleHidden: (_) async {
          throw const FileSystemException(
            'IO error',
            '/data/user/0/duwu/snapshot.json',
          );
        },
        onDeleteItem: (_) async {
          throw const DuwuSyncException(
            ServerBindErrorCode.syncFailed,
            '删除写入失败，请稍后重试',
          );
        },
        onRemoveReceiptPhoto: (_, _) async {
          throw const FileSystemException(
            'IO error',
            '/data/user/0/duwu/snapshot.json',
          );
        },
      );

      await tester.pumpWidget(
        _wrapLocalizedApp(
          Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: FilledButton(
                  onPressed: () => Navigator.of(ctx).push(
                    MaterialPageRoute<void>(
                      builder: (_) => ItemDetailPage(vm: vm, itemId: item.id),
                    ),
                  ),
                  child: const Text('进入详情'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('进入详情'));
      await tester.pumpAndSettle();

      // 1. Maintenance check-in failure must not show success snackbar.
      await tester.scrollUntilVisible(
        find.textContaining('·  打卡'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('·  打卡'));
      await tester.pumpAndSettle();

      expect(vm.markMaintainedCalls, 1);
      expect(find.text('已记录今日保养 / 换新打卡'), findsNothing);
      expect(find.text('未能保存到本机，请检查设备剩余空间后重试'), findsOneWidget);
      expect(find.textContaining('/data/user/0'), findsNothing);

      // 2. Hide failure must not show success snackbar or pop detail page.
      await tester.tap(find.byIcon(Icons.more_horiz_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.text('隐藏此物品'));
      await tester.pumpAndSettle();

      expect(vm.toggleHiddenCalls, 1);
      expect(find.byType(ItemDetailPage), findsOneWidget);
      expect(find.textContaining('已移入隐藏物件'), findsNothing);
      expect(find.text('未能保存到本机，请检查设备剩余空间后重试'), findsOneWidget);

      // 3. Delete failure must not pop detail page.
      await tester.tap(find.byIcon(Icons.more_horiz_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除这条记录'));
      await tester.pumpAndSettle();

      expect(vm.deleteItemCalls, 1);
      expect(find.byType(ItemDetailPage), findsOneWidget);
      expect(find.text('删除写入失败，请稍后重试'), findsOneWidget);

      // 4. Receipt deletion failure keeps viewer open and shows sanitized error.
      final receiptThumb = find.byWidgetPredicate(
        (w) =>
            w is ProductPhotoStage && w.imageUrl == 'file:${receiptFile.path}',
      );
      await tester.scrollUntilVisible(
        receiptThumb,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(receiptThumb);
      await tester.pumpAndSettle();

      expect(find.text('凭证预览'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.delete_outline_rounded));
      await tester.pumpAndSettle();

      expect(vm.removeReceiptCalls, 1);
      expect(find.text('凭证预览'), findsOneWidget);
      expect(find.text('未能保存到本机，请检查设备剩余空间后重试'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'clearing an unbound list needs explicit input and rechecks sync before clearing',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final vm = _FakeAppViewModel();
      await tester.pumpWidget(_wrapLocalizedApp(SettingsPage(vm: vm)));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('清空本地数据'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('清空本地数据'));
      await tester.pumpAndSettle();
      expect(find.textContaining('唯一副本'), findsOneWidget);
      final action = find.widgetWithText(TextButton, '永久清空');
      expect(tester.widget<TextButton>(action).onPressed, isNull);
      final input = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(input, '清空');
      await tester.pumpAndSettle();
      expect(tester.widget<TextButton>(action).onPressed, isNotNull);
      vm.syncing = true;
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(vm.clearCalls, 0);
      expect(find.textContaining('数据状态已变化'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'SettingsPage JSON import sheet scopes controller disposal to SheetResourceScope through exit transition',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var clipboardReads = 0;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') {
          clipboardReads++;
          return {'text': clipboardReads == 1 ? 'unrelated' : '{"items": []}'};
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final vm = _FakeAppViewModel();
      await tester.pumpWidget(_wrapLocalizedApp(SettingsPage(vm: vm)));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('从 JSON 备份恢复数据'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('从 JSON 备份恢复数据'));
      await tester.pumpAndSettle();

      expect(find.text('导入 JSON 备份'), findsOneWidget);
      final jsonField = find.byWidgetPredicate(
        (w) =>
            w is TextField &&
            w.decoration?.hintText == '{"items": [...], "wishes": [...]}',
      );
      expect(jsonField, findsOneWidget);
      final ctrl = tester.widget<TextField>(jsonField).controller!;

      expect(clipboardReads, 0);
      expect(ctrl.text, isEmpty);
      await tester.tap(find.byTooltip('粘贴备份'));
      await tester.pumpAndSettle();
      expect(clipboardReads, 1);
      expect(ctrl.text, isEmpty);
      expect(find.textContaining('没有 JSON 备份'), findsOneWidget);
      await tester.tap(find.byTooltip('粘贴备份'));
      await tester.pumpAndSettle();
      expect(ctrl.text, '{"items": []}');
      expect(find.textContaining('没有 JSON 备份'), findsNothing);
      expect(clipboardReads, 2);

      Navigator.of(tester.element(find.text('导入 JSON 备份'))).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
      expect(ChangeNotifier.debugAssertNotDisposed(ctrl), isTrue);

      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        () => ChangeNotifier.debugAssertNotDisposed(ctrl),
        throwsFlutterError,
      );
    },
  );

  testWidgets(
    'OrderImportPage never reads clipboard or parses on open/prefill/paste, handles clipboard errors, and parses only on explicit action',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var clipboardReadCalls = 0;
      String? clipboardText = 'https://item.m.jd.com/product/10001234.html';
      PlatformException? clipboardError;

      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.getData') {
            clipboardReadCalls++;
            if (clipboardError != null) throw clipboardError;
            return clipboardText == null
                ? null
                : <String, dynamic>{'text': clipboardText};
          }
          return null;
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
      });

      final vm = _FakeAppViewModel(
        serverConfigured: true,
        onParseEcommerceLink: (text, {bool generateSticker = true}) async =>
            const ParsedLinkItem(
              name: '索尼降噪耳机',
              brand: 'Sony',
              category: '数码',
              price: 1899,
              platform: '京东',
              reason: '通勤降噪',
              sourceUrl: 'https://item.m.jd.com/product/9999.html',
            ),
      );

      // 1. Normal open: zero clipboard reads, zero network parse calls.
      await tester.pumpWidget(
        _wrapLocalizedApp(OrderImportPage(vm: vm), textScale: 1.3),
      );
      await tester.pumpAndSettle();

      expect(clipboardReadCalls, 0);
      expect(vm.parseLinkCalls, 0);
      expect(find.text('粘贴'), findsOneWidget);
      expect(find.text('解析商品'), findsOneWidget);
      expect(find.text('读取剪贴板'), findsNothing);
      expect(find.text('抓取渲染'), findsNothing);
      expect(find.textContaining('发往你的服务器并经 Gemini 解析'), findsOneWidget);
      expect(tester.takeException(), isNull);

      final linkField = find.byWidgetPredicate(
        (w) =>
            w is TextField &&
            (w.decoration?.hintText?.contains('分享链接或口令') ?? false),
      );

      // 2. Explicit paste only fills the box and never triggers parse.
      await tester.tap(find.text('粘贴'));
      await tester.pumpAndSettle();

      expect(clipboardReadCalls, 1);
      expect(vm.parseLinkCalls, 0);
      expect(
        tester.widget<TextField>(linkField).controller?.text,
        'https://item.m.jd.com/product/10001234.html',
      );
      expect(tester.takeException(), isNull);

      // 3. Explicit paste of sensitive/non-ecommerce clipboard stays local.
      clipboardText = '验证码 981204 请勿泄露';
      await tester.tap(find.text('粘贴'));
      await tester.pumpAndSettle();

      expect(clipboardReadCalls, 2);
      expect(vm.parseLinkCalls, 0);
      expect(
        tester.widget<TextField>(linkField).controller?.text,
        '验证码 981204 请勿泄露',
      );
      expect(find.textContaining('请确认为商品链接或口令'), findsOneWidget);

      // 4. Clipboard read exception surfaces a safe Chinese notice.
      clipboardError = PlatformException(
        code: 'clipboard_denied',
        message: 'denied',
      );
      await tester.tap(find.text('粘贴'));
      await tester.pumpAndSettle();

      expect(clipboardReadCalls, 3);
      expect(vm.parseLinkCalls, 0);
      expect(find.textContaining('无法读取剪贴板'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 5. Manual edit + explicit 解析商品 triggers parse with edited text.
      clipboardError = null;
      await tester.enterText(
        linkField,
        'https://item.m.jd.com/product/9999.html',
      );
      await tester.pumpAndSettle();
      expect(vm.parseLinkCalls, 0);

      await tester.tap(find.text('解析商品'));
      await tester.pumpAndSettle();

      expect(vm.parseLinkCalls, 1);
      expect(vm.parsedLinkTexts, ['https://item.m.jd.com/product/9999.html']);
      expect(find.text('索尼降噪耳机'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 6. Initial share prefill: prefills only, zero clipboard/parse calls.
      final shareVm = _FakeAppViewModel(serverConfigured: true);
      final readsBeforeShare = clipboardReadCalls;
      await tester.pumpWidget(
        _wrapLocalizedApp(
          OrderImportPage(
            key: const ValueKey('share_order_import'),
            vm: shareVm,
            initialShareText: 'https://xhslink.com/m/prefill123',
          ),
          textScale: 1.3,
        ),
      );
      await tester.pumpAndSettle();

      expect(clipboardReadCalls, readsBeforeShare);
      expect(shareVm.parseLinkCalls, 0);
      expect(
        tester.widget<TextField>(linkField).controller?.text,
        'https://xhslink.com/m/prefill123',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'AddWishSheet never reads clipboard on open, never submits empty field from clipboard, separates paste and parse, and prefills without auto-parse',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var clipboardReadCalls = 0;
      const clipboardText = '密码: secret-token-99';
      PlatformException? clipboardError;

      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.getData') {
            clipboardReadCalls++;
            if (clipboardError != null) throw clipboardError;
            return <String, dynamic>{'text': clipboardText};
          }
          return null;
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
      });

      final vm = _FakeAppViewModel(
        serverConfigured: true,
        onParseEcommerceLink: (text, {bool generateSticker = true}) async =>
            const ParsedLinkItem(
              name: '富士 X100VI',
              brand: 'Fujifilm',
              category: '摄影',
              price: 11390,
              platform: '闲鱼',
              reason: '随身街拍',
              sourceUrl: 'https://m.tb.cn/h.abc123',
            ),
      );

      await tester.pumpWidget(
        _wrapLocalizedApp(
          Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FilledButton(
                      onPressed: () => showAddWishSheet(ctx, vm),
                      child: const Text('手动打开心愿'),
                    ),
                    FilledButton(
                      onPressed: () => showAddWishSheet(
                        ctx,
                        vm,
                        initialLinkText: 'https://dw4.co/t/A/12345',
                      ),
                      child: const Text('预填打开心愿'),
                    ),
                  ],
                ),
              ),
            ),
          ),
          textScale: 1.3,
        ),
      );

      // 1. Normal manual open: zero clipboard reads, zero parse calls, no auto banner.
      await tester.tap(find.text('手动打开心愿'));
      await tester.pumpAndSettle();

      expect(clipboardReadCalls, 0);
      expect(vm.parseLinkCalls, 0);
      expect(find.textContaining('检测到剪贴板里的'), findsNothing);
      expect(find.text('粘贴并解析'), findsNothing);
      expect(find.text('粘贴'), findsOneWidget);
      expect(find.text('解析商品'), findsOneWidget);
      expect(find.textContaining('发往你的服务器并经 Gemini 解析'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 2. Clicking 解析商品 on empty field must NOT read or submit sensitive clipboard.
      await tester.tap(find.text('解析商品'));
      await tester.pumpAndSettle();

      expect(clipboardReadCalls, 0);
      expect(vm.parseLinkCalls, 0);
      expect(find.textContaining('请先粘贴或输入'), findsOneWidget);

      final linkField = find.byWidgetPredicate(
        (w) =>
            w is TextField &&
            (w.decoration?.hintText?.contains('分享口令或链接') ?? false),
      );

      // 3. Explicit 粘贴 fills sensitive text locally only; never submits.
      await tester.tap(find.text('粘贴'));
      await tester.pumpAndSettle();

      expect(clipboardReadCalls, 1);
      expect(vm.parseLinkCalls, 0);
      expect(
        tester.widget<TextField>(linkField).controller?.text,
        '密码: secret-token-99',
      );
      expect(find.textContaining('请确认为商品链接或口令'), findsOneWidget);

      // 4. Clipboard exception shows safe Chinese error without crashing.
      clipboardError = PlatformException(code: 'denied', message: 'denied');
      await tester.tap(find.text('粘贴'));
      await tester.pumpAndSettle();

      expect(clipboardReadCalls, 2);
      expect(vm.parseLinkCalls, 0);
      expect(find.textContaining('无法读取剪贴板'), findsOneWidget);

      // 5. Manual edit + explicit 解析商品 submits edited copy and fills fields.
      clipboardError = null;
      await tester.enterText(linkField, '【闲鱼】https://m.tb.cn/h.abc123 富士相机');
      await tester.pumpAndSettle();
      await tester.tap(find.text('解析商品'));
      await tester.pumpAndSettle();

      expect(vm.parseLinkCalls, 1);
      expect(vm.parsedLinkTexts, ['【闲鱼】https://m.tb.cn/h.abc123 富士相机']);
      final nameField = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == '心仪物品名称',
      );
      expect(tester.widget<TextField>(nameField).controller?.text, '富士 X100VI');
      expect(tester.takeException(), isNull);

      // Close sheet, then verify initialLinkText prefill does not auto-parse.
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      final readsBeforePrefill = clipboardReadCalls;
      await tester.tap(find.text('预填打开心愿'));
      await tester.pumpAndSettle();

      expect(clipboardReadCalls, readsBeforePrefill);
      expect(vm.parseLinkCalls, 1);
      expect(
        tester.widget<TextField>(linkField).controller?.text,
        'https://dw4.co/t/A/12345',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'HomeShell quick actions and incoming text shares prefill only without silent clipboard reads or auto-parsing',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var clipboardReadCalls = 0;
      const clipboardText = 'https://item.m.jd.com/product/5566.html';
      PlatformException? clipboardError;

      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.getData') {
            clipboardReadCalls++;
            if (clipboardError != null) throw clipboardError;
            return <String, dynamic>{'text': clipboardText};
          }
          return null;
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
      });

      final vm = _FakeAppViewModel(serverConfigured: true);
      await tester.pumpWidget(
        _wrapLocalizedApp(HomeShell(vm: vm), textScale: 1.2),
      );
      await tester.pumpAndSettle();

      expect(clipboardReadCalls, 0);
      expect(vm.parseLinkCalls, 0);

      // 1. Switch to Wish tab -> 手动记一个心愿 must not read clipboard or parse.
      await tester.tap(
        find.descendant(
          of: find.byType(LiquidGlassSurface),
          matching: find.text('心愿'),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(LiquidGlassAddButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('手动记一个心愿'));
      await tester.pumpAndSettle();

      expect(find.text('添加心愿'), findsOneWidget);
      expect(clipboardReadCalls, 0);
      expect(vm.parseLinkCalls, 0);

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      // 2. Quick action 粘贴链接加心愿 reads clipboard once and prefills only.
      await tester.tap(find.byType(LiquidGlassAddButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('粘贴链接加心愿'));
      await tester.pumpAndSettle();

      expect(clipboardReadCalls, 1);
      expect(vm.parseLinkCalls, 0);
      final wishLinkField = find.byWidgetPredicate(
        (w) =>
            w is TextField &&
            (w.decoration?.hintText?.contains('分享口令或链接') ?? false),
      );
      expect(
        tester.widget<TextField>(wishLinkField).controller?.text,
        'https://item.m.jd.com/product/5566.html',
      );
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      // 3. Quick action handles clipboard failure cleanly without parsing.
      clipboardError = PlatformException(code: 'denied', message: 'denied');
      await tester.tap(find.byType(LiquidGlassAddButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('粘贴链接加心愿'));
      await tester.pumpAndSettle();

      expect(clipboardReadCalls, 2);
      expect(vm.parseLinkCalls, 0);
      expect(find.textContaining('无法读取剪贴板'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      // 4. Incoming share text -> OrderImportPage prefills only, no clipboard/parse.
      clipboardError = null;
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'com.duwu.app/native',
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('onShareReceived', {
            'type': 'text',
            'text': 'https://xhslink.com/m/share123',
          }),
        ),
        (_) {},
      );
      await tester.pumpAndSettle();

      expect(find.text('收到分享内容，如何处理？'), findsOneWidget);
      await tester.tap(find.text('电商链接导入为已有物品'));
      await tester.pumpAndSettle();

      expect(find.byType(OrderImportPage), findsOneWidget);
      expect(clipboardReadCalls, 2);
      expect(vm.parseLinkCalls, 0);
      final orderLinkField = find.byWidgetPredicate(
        (w) =>
            w is TextField &&
            (w.decoration?.hintText?.contains('分享链接或口令') ?? false),
      );
      expect(
        tester.widget<TextField>(orderLinkField).controller?.text,
        'https://xhslink.com/m/share123',
      );
      expect(tester.takeException(), isNull);

      Navigator.of(tester.element(find.byType(OrderImportPage))).pop();
      await tester.pumpAndSettle();

      // 5. Incoming share text -> Wish sheet prefills only, no clipboard/parse.
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'com.duwu.app/native',
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('onShareReceived', {
            'type': 'text',
            'text': 'https://xhslink.com/m/share456',
          }),
        ),
        (_) {},
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('加入冷静期心愿单'));
      await tester.pumpAndSettle();

      expect(find.text('添加心愿'), findsOneWidget);
      expect(clipboardReadCalls, 2);
      expect(vm.parseLinkCalls, 0);
      expect(
        tester.widget<TextField>(wishLinkField).controller?.text,
        'https://xhslink.com/m/share456',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'WishPage guards duplicate taps and shows safe errors without losing wishes on abandon/delete failure',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const activeWish = WishItem(
        id: 'ws_active',
        reason: 'https://item.jd.com/10001234.html',
        name: '富士 23mm 镜头',
        brand: 'Fujifilm',
        category: '摄影',
        price: 2899,
        createdDate: '2026-06-01',
        coolDays: 14,
      );
      const archivedWish = WishItem(
        id: 'ws_arch',
        name: '头戴降噪耳机',
        brand: 'Sony',
        category: '数码',
        price: 1899,
        createdDate: '2026-05-01',
        coolDays: 14,
        status: WishStatus.abandoned,
      );

      final abandonGate = Completer<void>();
      final deleteGate = Completer<void>();
      var abandonAttempt = 0;
      var deleteAttempt = 0;
      final vm = _FakeAppViewModel(
        initialWishes: const [activeWish],
        initialArchivedWishes: const [archivedWish],
        onAbandonWish: (_) async {
          abandonAttempt++;
          if (abandonAttempt == 1) {
            await abandonGate.future;
            throw const FileSystemException(
              'Disk full',
              '/private/var/duwu/snapshot.json',
              OSError('No space left on device', 28),
            );
          }
        },
        onDeleteWish: (_) async {
          deleteAttempt++;
          if (deleteAttempt == 1) {
            await deleteGate.future;
            throw const DuwuSyncException(
              ServerBindErrorCode.bindInProgress,
              '正在执行服务器绑定，请稍候',
            );
          }
        },
      );

      await tester.pumpWidget(
        _wrapLocalizedApp(Scaffold(body: WishPage(vm: vm)), textScale: 1.3),
      );
      await tester.pumpAndSettle();

      expect(find.text('复制链接'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 1. Rapid double-tap on 放弃购买 only submits once; failure keeps wish intact.
      await tester.tap(find.text('放弃购买'));
      await tester.pump();
      await tester.tap(find.text('放弃购买'));
      await tester.pump();
      expect(vm.abandonWishCalls, 1);

      abandonGate.complete();
      await tester.pumpAndSettle();

      expect(find.text('富士 23mm 镜头'), findsOneWidget);
      expect(find.text('未能保存到本机，请检查设备剩余空间后重试'), findsOneWidget);
      expect(find.textContaining('/private/var'), findsNothing);
      expect(tester.takeException(), isNull);

      // Retry succeeds and moves wish into archive.
      await tester.tap(find.text('放弃购买'));
      await tester.pumpAndSettle();
      expect(vm.abandonWishCalls, 2);
      expect(vm.wishes, isEmpty);
      expect(find.text('历史心愿归档（2）'), findsOneWidget);

      // 2. Expand archive: rapid double-tap on 删除归档记录 submits once; failure keeps record.
      await tester.tap(find.text('历史心愿归档（2）'));
      await tester.pumpAndSettle();

      final deleteBtn = find.byTooltip('删除归档记录').first;
      await tester.ensureVisible(deleteBtn);
      await tester.tap(deleteBtn);
      await tester.pump();
      await tester.tap(deleteBtn);
      await tester.pump();
      expect(vm.deleteWishCalls, 1);

      deleteGate.complete();
      await tester.pumpAndSettle();

      expect(find.text('历史心愿归档（2）'), findsOneWidget);
      expect(find.text('正在执行服务器绑定，请稍候'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Retry succeeds and removes the archived record.
      await tester.tap(find.byTooltip('删除归档记录').first);
      await tester.pumpAndSettle();
      expect(vm.deleteWishCalls, 2);
      expect(find.text('历史心愿归档（1）'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'SettingsPage paste handlers catch clipboard errors without leaking secrets and guard mounted races',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      Future<Map<String, dynamic>?> Function()? clipboardHandler;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') {
          return clipboardHandler?.call();
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      final vm = _FakeAppViewModel();
      await tester.pumpWidget(_wrapLocalizedApp(SettingsPage(vm: vm)));
      await tester.pumpAndSettle();

      // 1. Server config paste handles PlatformException safely without leaking details.
      clipboardHandler = () async => throw PlatformException(
        code: 'clipboard_denied',
        message: 'secret-server-token-99',
      );
      await tester.tap(find.text('粘贴配置'));
      await tester.pumpAndSettle();

      expect(find.text('无法读取剪贴板，请检查系统权限或在输入框中手动粘贴'), findsOneWidget);
      expect(find.textContaining('secret-server-token-99'), findsNothing);
      expect(tester.takeException(), isNull);

      // 2. Gemini key paste handles PlatformException safely, then pastes without echoing key.
      final geminiPasteBtn = find.byTooltip('粘贴剪贴板 Key');
      await tester.scrollUntilVisible(
        geminiPasteBtn,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      await tester.tap(geminiPasteBtn);
      await tester.pumpAndSettle();

      final aiCard = find.ancestor(
        of: geminiPasteBtn,
        matching: find.byType(HairlineCard),
      );
      expect(
        find.descendant(
          of: aiCard,
          matching: find.text('无法读取剪贴板，请检查系统权限或在输入框中手动粘贴'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('secret-server-token-99'), findsNothing);
      expect(tester.takeException(), isNull);

      const secretGeminiKey = 'AIza-secret-test-key-123';
      clipboardHandler = () async => {'text': secretGeminiKey};
      await tester.tap(geminiPasteBtn);
      await tester.pumpAndSettle();

      final geminiField = find.byWidgetPredicate(
        (w) =>
            w is TextField &&
            (w.decoration?.labelText?.contains('Gemini API Key') ?? false),
      );
      expect(
        tester.widget<TextField>(geminiField).controller?.text,
        secretGeminiKey,
      );
      expect(find.text('已粘贴 Gemini API Key，请点击「保存 AI 配置到服务器」'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (w) => w is Text && (w.data?.contains(secretGeminiKey) ?? false),
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);

      // 3. Unmounting while clipboard reads are in flight does not throw after dispose.
      final pendingGemini = Completer<Map<String, dynamic>?>();
      clipboardHandler = () => pendingGemini.future;
      await tester.tap(geminiPasteBtn);
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      pendingGemini.complete({'text': 'AIza-after-dispose'});
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Repeat mounted race for server config paste completing with an error.
      await tester.pumpWidget(_wrapLocalizedApp(SettingsPage(vm: vm)));
      await tester.pumpAndSettle();
      final pendingServer = Completer<Map<String, dynamic>?>();
      clipboardHandler = () => pendingServer.future;
      await tester.tap(find.text('粘贴配置'));
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      pendingServer.completeError(
        PlatformException(code: 'denied', message: 'denied'),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'SettingsPage surfaces unconfirmed LAN HTTP and blocked public HTTP status/guidance even with zero pending sync, while preserving locked credentials UI',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 1. Legacy unconfirmed LAN HTTP with zero pending sync items
      final unconfirmedLanVm = _FakeAppViewModel(
        serverConfig: const ServerConfig(
          baseUrl: 'http://192.168.1.20:8080',
          apiToken: 'tok',
          allowInsecureLanHttp: false,
        ),
        pendingSyncCount: 0,
      );
      await tester.pumpWidget(
        _wrapLocalizedApp(
          SettingsPage(
            key: const ValueKey('unconfirmed_lan'),
            vm: unconfirmedLanVm,
          ),
          textScale: 1.3,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('已绑定'), findsNothing);
      expect(find.text('需确认风险'), findsOneWidget);
      expect(
        find.text('局域网明文 HTTP 已暂停同步，请点击「保存并同步」确认风险，或改用 HTTPS。'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      // 2. Legacy public HTTP with zero pending sync items
      final publicHttpVm = _FakeAppViewModel(
        serverConfig: const ServerConfig(
          baseUrl: 'http://duwu.example.com',
          apiToken: 'tok',
          allowInsecureLanHttp: false,
        ),
        pendingSyncCount: 0,
      );
      await tester.pumpWidget(
        _wrapLocalizedApp(
          SettingsPage(key: const ValueKey('public_http'), vm: publicHttpVm),
          textScale: 1.3,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('已绑定'), findsNothing);
      expect(find.text('需改用 HTTPS'), findsOneWidget);
      expect(
        find.text(
          '公网 HTTP 已暂停同步。如果原服务器已支持 HTTPS，请把开头改为 https:// 并重新填写 API Token，再点击「保存并同步」。',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      // 3. Locked credentials UI and recovery CTA remain intact
      const lockWarning = '暂时无法读取服务器凭证。已保留本机记录，请解锁设备后重启应用。';
      final lockedVm = _FakeAppViewModel(
        serverConfig: const ServerConfig(),
        serverConfigWarning: lockWarning,
      );
      await tester.pumpWidget(
        _wrapLocalizedApp(
          SettingsPage(key: const ValueKey('locked_creds'), vm: lockedVm),
          textScale: 1.3,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('已绑定'), findsNothing);
      expect(find.text('凭证受限'), findsOneWidget);
      expect(find.text(lockWarning), findsOneWidget);
      expect(find.text('恢复原服务器连接'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'SettingsPage clear local data guards sync-disabled HTTP configs and keeps cache-only clear for valid HTTPS',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const sampleItem = AssetItem(
        id: 'it_local',
        name: '咖啡磨豆机',
        brand: 'Comandante',
        category: '生活',
        price: 1800,
        purchaseDate: '2026-01-10',
        status: ItemStatus.active,
        room: '厨房',
        container: '吧台',
      );
      final cases = <(String, ServerConfig, bool, String)>[
        (
          'clear_public_http',
          const ServerConfig(
            baseUrl: 'http://duwu.example.com:8080',
            apiToken: 'tok',
          ),
          false,
          '当前公网 HTTP 已暂停同步，清空后无法下拉刷新恢复',
        ),
        (
          'clear_unconfirmed_lan',
          const ServerConfig(
            baseUrl: 'http://192.168.1.20:8080',
            apiToken: 'tok',
          ),
          false,
          '局域网明文 HTTP 尚未确认，当前已暂停同步，清空后无法直接下拉刷新恢复',
        ),
        (
          'clear_valid_https',
          const ServerConfig(
            baseUrl: 'https://duwu.example.com',
            apiToken: 'tok',
          ),
          true,
          '清空后可下拉刷新，重新获取服务器数据',
        ),
      ];
      for (final (key, cfg, isCacheOnly, expectedHint) in cases) {
        final vm = _FakeAppViewModel(
          initialItems: const [sampleItem],
          serverConfig: cfg,
        );
        await tester.pumpWidget(
          _wrapLocalizedApp(SettingsPage(key: ValueKey(key), vm: vm)),
        );
        await tester.pumpAndSettle();
        final rowLabel = isCacheOnly ? '清空本地缓存' : '清空本地数据';
        await tester.scrollUntilVisible(
          find.text(rowLabel),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text(rowLabel));
        await tester.pumpAndSettle();
        final dialog = find.byType(AlertDialog);
        expect(
          find.descendant(
            of: dialog,
            matching: find.text(isCacheOnly ? '清空本地缓存？' : '永久清空本机记录？'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: dialog,
            matching: find.textContaining(expectedHint),
          ),
          findsOneWidget,
        );
        if (!isCacheOnly) {
          expect(
            find.descendant(
              of: dialog,
              matching: find.textContaining('清空后可下拉刷新'),
            ),
            findsNothing,
          );
        }
        final confirmBtn = find.widgetWithText(
          TextButton,
          isCacheOnly ? '确认清空' : '永久清空',
        );
        expect(
          tester.widget<TextButton>(confirmBtn).onPressed,
          isCacheOnly ? isNotNull : isNull,
        );
        await tester.tap(
          find.descendant(of: dialog, matching: find.text('取消')),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    },
  );

  for (final row in const [
    (label: '下载完整备份包（.zip 含全部图片）', busy: '打包中...', type: 'application/zip'),
    (label: '导出物品清单表格（.csv）', busy: '导出中...', type: 'text/csv'),
  ]) {
    testWidgets('SettingsPage allows retry after cancelling ${row.type}', (
      t,
    ) async {
      const channel = MethodChannel(NativeBridgeService.channelName);
      final messenger = t.binding.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      final picker = Completer<void>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'saveFileToDownloads') return null;
        calls.add(call);
        if (calls.length == 1) {
          await picker.future;
          throw PlatformException(code: 'SAVE_CANCELLED');
        }
        return '所选位置';
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final vm = _FakeAppViewModel(
        serverConfig: const ServerConfig(
          baseUrl: 'https://duwu.example.com',
          apiToken: 'tok',
        ),
      );
      await t.pumpWidget(_wrapLocalizedApp(SettingsPage(vm: vm)));
      await t.pumpAndSettle();
      final button = find.text(row.label);
      await t.scrollUntilVisible(
        button,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await t.ensureVisible(button);
      await t.pumpAndSettle();
      await t.tap(button);
      await t.pump();
      expect(find.text(row.busy), findsOneWidget);
      await t.tap(button);
      await t.pump();
      expect(calls.single.arguments['mimeType'], row.type);
      picker.complete();
      await t.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
      expect(find.text(row.busy), findsNothing);
      await t.tap(button);
      await t.pumpAndSettle();
      expect(calls, hasLength(2));
      expect(find.textContaining('已保存到所选位置'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  for (final run in const [
    (allowed: false, posted: false, feedback: '未获得通知权限'),
    (allowed: true, posted: false, feedback: '通知未发出'),
    (allowed: true, posted: true, feedback: '已发送测试通知'),
  ]) {
    testWidgets('test notification feedback: ${run.feedback}', (t) async {
      const channel = MethodChannel(NativeBridgeService.channelName);
      final messenger = t.binding.defaultBinaryMessenger;
      var permissionCalls = 0;
      var sends = 0;
      final permission = Completer<bool>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'requestNotificationPermission') {
          permissionCalls++;
          return permission.future;
        }
        if (call.method == 'showNotificationNow') {
          sends++;
          return run.posted;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final vm = _FakeAppViewModel(
        reminderSettings: const ReminderSettings(enabled: true),
      );
      await t.pumpWidget(_wrapLocalizedApp(SettingsPage(vm: vm)));
      await t.pumpAndSettle();
      final button = find.text('测试提醒');
      await t.scrollUntilVisible(
        button,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await t.ensureVisible(button);
      await t.pumpAndSettle();
      await t.tap(button);
      await t.pump();
      await t.tap(button);
      await t.pump();
      expect(permissionCalls, 1);
      expect(sends, 0);
      permission.complete(run.allowed);
      await t.pumpAndSettle();
      expect(sends, run.allowed ? 1 : 0);
      expect(find.textContaining(run.feedback), findsOneWidget);
      expect(find.text('发送中...'), findsNothing);
      expect(t.takeException(), isNull);
    });
  }
}
