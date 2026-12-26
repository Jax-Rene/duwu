import 'dart:async';

import 'package:duwu_app/data/services/api_client.dart';
import 'package:duwu_app/data/services/local_storage.dart';
import 'package:duwu_app/data/services/native_bridge.dart';
import 'package:duwu_app/domain/models/item.dart';
import 'package:duwu_app/domain/models/wish.dart';
import 'package:duwu_app/ui/core/clipboard.dart';
import 'package:duwu_app/ui/core/formatters.dart';
import 'package:duwu_app/ui/core/theme.dart';
import 'package:duwu_app/ui/features/app_view_model.dart';
import 'package:duwu_app/ui/features/items/item_detail_page.dart';
import 'package:duwu_app/ui/features/settings/settings_page.dart';
import 'package:duwu_app/ui/features/wish/wish_page.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

const _resaleFixture = ResaleCopyResult(
  title: '出闲置富士相机',
  body: '成色很新，箱说全',
  suggestedMin: 8000,
  suggestedMax: 9000,
  suggestedReason: '成色较新',
  highlights: ['箱说全'],
);

class _FakeClipboardAppViewModel extends ChangeNotifier
    implements AppViewModel {
  _FakeClipboardAppViewModel({
    List<AssetItem>? initialItems,
    List<WishItem>? initialWishes,
    ServerConfig? serverConfig,
    this.onExportBackupJson,
    this.onGenerateResaleCopy,
  }) : _items = List<AssetItem>.from(initialItems ?? const []),
       _wishes = List<WishItem>.from(initialWishes ?? const []),
       _serverConfig = serverConfig ?? const ServerConfig();

  final List<AssetItem> _items;
  final List<WishItem> _wishes;
  final ServerConfig _serverConfig;
  String Function()? onExportBackupJson;
  Future<ResaleCopyResult> Function(
    AssetItem item, {
    String platform,
    String condition,
  })?
  onGenerateResaleCopy;

  @override
  bool get initialized => true;

  @override
  bool get syncing => false;

  @override
  String? get lastSyncError => null;

  @override
  String? get serverConfigWarning => null;

  @override
  bool get isServerCredentialsLocked => false;

  @override
  int get pendingSyncCount => 0;

  @override
  int get unuploadedLocalMediaCount => 0;

  @override
  ReminderSettings get reminderSettings =>
      const ReminderSettings(enabled: false);

  @override
  ThemeMode get themeMode => ThemeMode.light;

  @override
  ServerConfig get serverConfig => _serverConfig;

  @override
  bool get privacyMode => false;

  @override
  List<String> get customCategories => const [];

  @override
  List<String> get itemCategories => List<String>.from(kItemCategories);

  @override
  List<AssetItem> get rawAllItems => List.unmodifiable(_items);

  @override
  List<AssetItem> get allItems => _items.where((i) => !i.hidden).toList();

  @override
  List<WishItem> get wishes => List.unmodifiable(_wishes);

  @override
  List<WishItem> get archivedWishes => const [];

  @override
  double get savedAmount => 0.0;

  @override
  int get resistedCount => 0;

  @override
  AssetItem? findItemById(String id) {
    for (final it in _items) {
      if (it.id == id) return it;
    }
    return null;
  }

  @override
  Future<AiConfigStatus> getAiConfig() async => const AiConfigStatus();

  @override
  String exportBackupJson() {
    if (onExportBackupJson != null) {
      return onExportBackupJson!();
    }
    return '{"items":[],"wishes":[]}';
  }

  @override
  Future<ResaleCopyResult> generateResaleCopy(
    AssetItem item, {
    String platform = '闲鱼',
    String condition = '95新，功能完好',
  }) async {
    if (onGenerateResaleCopy != null) {
      return onGenerateResaleCopy!(
        item,
        platform: platform,
        condition: condition,
      );
    }
    return _resaleFixture;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ClipboardChannelHarness {
  static const _nativeChannel = MethodChannel(NativeBridgeService.channelName);

  int readCalls = 0;
  final List<String?> writtenTexts = <String?>[];
  final List<({String? text, bool? sensitive})> nativeWrittenClips =
      <({String? text, bool? sensitive})>[];
  final List<String> nativeMethodsCalled = <String>[];
  Future<void> Function(String? text)? onSetData;
  Future<void> Function(String? text, bool? sensitive)? onNativeSetClipboard;

  void install() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      // Flutter can check whether paste is available without reading the text.
      if (call.method == 'Clipboard.hasStrings') return {'value': false};
      if (call.method == 'Clipboard.getData') {
        readCalls++;
        return null;
      }
      if (call.method == 'Clipboard.setData') {
        final args = call.arguments as Map<Object?, Object?>?;
        final text = args?['text'] as String?;
        writtenTexts.add(text);
        if (onSetData != null) {
          await onSetData!(text);
        }
        return null;
      }
      return null;
    });
    messenger.setMockMethodCallHandler(_nativeChannel, (call) async {
      nativeMethodsCalled.add(call.method);
      if (call.method == 'setClipboardText') {
        final args = call.arguments as Map<Object?, Object?>?;
        final text = args?['text'] as String?;
        final sensitive = args?['sensitive'] as bool?;
        nativeWrittenClips.add((text: text, sensitive: sensitive));
        if (onNativeSetClipboard != null) {
          await onNativeSetClipboard!(text, sensitive);
        }
        return true;
      }
      return null;
    });
  }

  void simulateMissingChannel() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          _nativeChannel,
          (_) async => throw MissingPluginException(),
        );
  }

  void uninstall() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    messenger.setMockMethodCallHandler(_nativeChannel, null);
  }
}

Future<void> _withTargetPlatform(
  TargetPlatform platform,
  Future<void> Function() body,
) async {
  final previous = debugDefaultTargetPlatformOverride;
  debugDefaultTargetPlatformOverride = platform;
  try {
    await body();
  } finally {
    debugDefaultTargetPlatformOverride = previous;
  }
}

Widget _wrapApp(Widget home) {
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
    theme: DuwuTheme.build(false),
    home: home,
  );
}

void main() {
  testWidgets(
    'copyTextWithFeedback awaits platform write, handles errors without leaking secrets, and guards unmounted context',
    (tester) async {
      final clipboard = _ClipboardChannelHarness()..install();
      addTearDown(clipboard.uninstall);

      Future<bool>? pendingResult;
      Widget buildTrigger() => _wrapApp(
        Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: FilledButton(
                onPressed: () {
                  pendingResult = copyTextWithFeedback(
                    ctx,
                    text: 'super-secret-payload-42',
                    successMessage: '已复制测试内容',
                    failureMessage: '未能复制测试内容，请重试',
                  );
                },
                child: const Text('复制'),
              ),
            ),
          ),
        ),
      );

      // 1. Success SnackBar must wait until Clipboard.setData completes.
      final writeGate = Completer<void>();
      clipboard.onSetData = (_) => writeGate.future;
      await tester.pumpWidget(buildTrigger());
      await tester.pumpAndSettle();

      await tester.tap(find.text('复制'));
      await tester.pump();
      expect(find.text('已复制测试内容'), findsNothing);
      expect(find.text('未能复制测试内容，请重试'), findsNothing);

      writeGate.complete();
      await tester.pumpAndSettle();
      expect(await pendingResult, isTrue);
      expect(find.text('已复制测试内容'), findsOneWidget);
      expect(clipboard.writtenTexts, ['super-secret-payload-42']);
      expect(clipboard.readCalls, 0);

      // 2. PlatformException shows failure message only and never echoes secret/error.
      clipboard.onSetData = (_) async => throw PlatformException(
        code: 'clipboard_denied',
        message: 'raw-secret-exception-token',
      );
      await tester.tap(find.text('复制'));
      await tester.pumpAndSettle();
      expect(await pendingResult, isFalse);
      expect(find.text('已复制测试内容'), findsNothing);
      expect(find.text('未能复制测试内容，请重试'), findsOneWidget);
      expect(find.textContaining('super-secret-payload-42'), findsNothing);
      expect(find.textContaining('raw-secret-exception-token'), findsNothing);
      expect(clipboard.readCalls, 0);
      expect(tester.takeException(), isNull);

      // 3. Unmounting while write is in flight does not throw on success or failure.
      final unmountSuccessGate = Completer<void>();
      clipboard.onSetData = (_) => unmountSuccessGate.future;
      await tester.tap(find.text('复制'));
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      unmountSuccessGate.complete();
      await tester.pumpAndSettle();
      expect(await pendingResult, isTrue);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(buildTrigger());
      await tester.pumpAndSettle();
      final unmountFailGate = Completer<void>();
      clipboard.onSetData = (_) => unmountFailGate.future;
      await tester.tap(find.text('复制'));
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      unmountFailGate.completeError(
        PlatformException(code: 'denied', message: 'denied'),
      );
      await tester.pumpAndSettle();
      expect(await pendingResult, isFalse);
      expect(clipboard.readCalls, 0);
      expect(clipboard.nativeMethodsCalled, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'copyTextWithFeedback routes sensitive writes to native channel on Android without plaintext fallback and uses Flutter on non-Android',
    (tester) async {
      final clipboard = _ClipboardChannelHarness()..install();
      addTearDown(clipboard.uninstall);

      Future<bool>? pendingResult;
      Widget buildTrigger({bool avoidBottomOverlay = false}) => _wrapApp(
        Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: FilledButton(
                onPressed: () {
                  pendingResult = copyTextWithFeedback(
                    ctx,
                    text: 'android-sensitive-secret-77',
                    successMessage: '已受保护复制',
                    failureMessage: '受保护复制失败',
                    sensitive: true,
                    avoidBottomSystemOverlay: avoidBottomOverlay,
                  );
                },
                child: const Text('受保护复制'),
              ),
            ),
          ),
        ),
      );

      await _withTargetPlatform(TargetPlatform.android, () async {
        // 1. Android sensitive write awaits native MethodChannel with sensitive=true.
        final nativeGate = Completer<void>();
        clipboard.onNativeSetClipboard = (_, _) => nativeGate.future;
        await tester.pumpWidget(buildTrigger(avoidBottomOverlay: true));
        await tester.pumpAndSettle();

        await tester.tap(find.text('受保护复制'));
        await tester.pump();
        expect(find.text('已受保护复制'), findsNothing);
        expect(find.text('受保护复制失败'), findsNothing);

        nativeGate.complete();
        await tester.pumpAndSettle();
        expect(await pendingResult, isTrue);
        expect(find.text('已受保护复制'), findsOneWidget);
        expect(clipboard.nativeWrittenClips, [
          (text: 'android-sensitive-secret-77', sensitive: true),
        ]);
        expect(clipboard.writtenTexts, isEmpty);
        expect(clipboard.readCalls, 0);
        final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
        expect(snackBar.behavior, SnackBarBehavior.floating);
        expect(
          (snackBar.margin as EdgeInsets).bottom,
          greaterThanOrEqualTo(100),
        );

        // 2. Native PlatformException must NOT fall back to unprotected Clipboard.setData.
        await tester.pumpWidget(buildTrigger());
        await tester.pumpAndSettle();
        clipboard.onNativeSetClipboard = (_, _) async =>
            throw PlatformException(
              code: 'CLIPBOARD_WRITE_FAILED',
              message: 'raw-native-secret-msg',
            );
        await tester.tap(find.text('受保护复制'));
        await tester.pumpAndSettle();
        expect(await pendingResult, isFalse);
        expect(find.text('已受保护复制'), findsNothing);
        expect(find.text('受保护复制失败'), findsOneWidget);
        expect(
          find.textContaining('android-sensitive-secret-77'),
          findsNothing,
        );
        expect(find.textContaining('raw-native-secret-msg'), findsNothing);
        expect(clipboard.writtenTexts, isEmpty);
        expect(clipboard.readCalls, 0);

        // 3. MissingPluginException on Android also must NOT fall back to plaintext Clipboard.
        ScaffoldMessenger.of(
          tester.element(find.text('受保护复制')),
        ).clearSnackBars();
        await tester.pumpAndSettle();
        clipboard.simulateMissingChannel();
        await tester.tap(find.text('受保护复制'));
        await tester.pumpAndSettle();
        expect(await pendingResult, isFalse);
        expect(find.text('受保护复制失败'), findsOneWidget);
        expect(clipboard.writtenTexts, isEmpty);
        expect(clipboard.readCalls, 0);

        // 4. Unmounting while native write is in flight does not throw.
        clipboard.install();
        final unmountGate = Completer<void>();
        clipboard.onNativeSetClipboard = (_, _) => unmountGate.future;
        await tester.pumpWidget(buildTrigger());
        await tester.pumpAndSettle();
        await tester.tap(find.text('受保护复制'));
        await tester.pump();
        await tester.pumpWidget(const SizedBox.shrink());
        unmountGate.completeError(
          PlatformException(code: 'CLIPBOARD_WRITE_FAILED', message: 'denied'),
        );
        await tester.pumpAndSettle();
        expect(await pendingResult, isFalse);
        expect(clipboard.writtenTexts, isEmpty);
        expect(clipboard.readCalls, 0);
        expect(tester.takeException(), isNull);
      });

      // 5. Non-Android platforms keep using Flutter's Clipboard.setData even when sensitive=true.
      clipboard.onNativeSetClipboard = null;
      clipboard.onSetData = null;
      final nativeCallsBeforeIos = clipboard.nativeMethodsCalled.length;
      await _withTargetPlatform(TargetPlatform.iOS, () async {
        await tester.pumpWidget(buildTrigger());
        await tester.pumpAndSettle();
        await tester.tap(find.text('受保护复制'));
        await tester.pumpAndSettle();
        expect(await pendingResult, isTrue);
        expect(find.text('已受保护复制'), findsOneWidget);
        expect(clipboard.writtenTexts, ['android-sensitive-secret-77']);
        expect(clipboard.nativeMethodsCalled.length, nativeCallsBeforeIos);
        expect(clipboard.readCalls, 0);
        expect(tester.takeException(), isNull);
      });
    },
  );

  testWidgets(
    'SettingsPage JSON backup and Web console copy use protected Android channel, avoid bottom overlay for backup feedback, and warn on failure without plaintext fallback',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final clipboard = _ClipboardChannelHarness()..install();
      addTearDown(clipboard.uninstall);

      void expectTokenPrivate() {
        const token = 'secret-api-token-99';
        expect(
          find.byWidgetPredicate(
            (w) =>
                w is EditableText &&
                w.controller.text.contains(token) &&
                !w.obscureText,
          ),
          findsNothing,
        );
        expect(
          find.byWidgetPredicate(
            (w) =>
                w is Text &&
                (w.data ?? w.textSpan?.toPlainText() ?? '').contains(token),
          ),
          findsNothing,
        );
        expect(
          clipboard.writtenTexts.whereType<String>().any(
            (s) => s.contains(token),
          ),
          isFalse,
        );
        expect(
          clipboard.nativeWrittenClips
              .map((c) => c.text)
              .whereType<String>()
              .any((s) => s.contains(token)),
          isFalse,
        );
      }

      const backupPayload = '{"items":[],"wishes":[],"marker":"backup-secret"}';
      var throwOnExport = false;
      final vm = _FakeClipboardAppViewModel(
        serverConfig: const ServerConfig(
          baseUrl: 'https://duwu.example.invalid',
          apiToken: 'secret-api-token-99',
        ),
        onExportBackupJson: () {
          if (throwOnExport) {
            throw StateError('export-secret-stack-detail');
          }
          return backupPayload;
        },
      );

      await _withTargetPlatform(TargetPlatform.android, () async {
        await tester.pumpWidget(_wrapApp(SettingsPage(vm: vm)));
        await tester.pumpAndSettle();

        // 1. Web console URL copy: native failure (no plaintext fallback) then success.
        clipboard.onNativeSetClipboard = (_, _) async =>
            throw PlatformException(
              code: 'CLIPBOARD_WRITE_FAILED',
              message: 'secret-url-error',
            );
        await tester.tap(find.text('复制地址'));
        await tester.pumpAndSettle();
        expect(find.text('已复制 Web 控制台地址'), findsNothing);
        expect(find.text('未能复制 Web 控制台地址，请重试'), findsOneWidget);
        expect(find.textContaining('secret-url-error'), findsNothing);
        expect(clipboard.writtenTexts, isEmpty);
        expectTokenPrivate();

        clipboard.onNativeSetClipboard = null;
        await tester.tap(find.text('复制地址'));
        await tester.pumpAndSettle();
        expect(find.text('已复制 Web 控制台地址'), findsOneWidget);
        expect(clipboard.nativeWrittenClips.last, (
          text: 'https://duwu.example.invalid',
          sensitive: true,
        ));
        expect(clipboard.writtenTexts, isEmpty);
        expect(
          tester.widget<SnackBar>(find.byType(SnackBar)).behavior,
          isNot(SnackBarBehavior.floating),
        );

        // 2. JSON backup copy: does not claim success while pending, warns on failure without plaintext fallback.
        await tester.scrollUntilVisible(
          find.text('外观模式'),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(find.text('复制全量 JSON 备份'));
        await tester.pumpAndSettle();
        ScaffoldMessenger.of(
          tester.element(find.byType(SettingsPage)),
        ).clearSnackBars();
        await tester.pumpAndSettle();

        final backupGate = Completer<void>();
        clipboard.onNativeSetClipboard = (_, _) => backupGate.future;
        await tester.tap(find.text('复制全量 JSON 备份'));
        await tester.pump();
        expect(find.textContaining('需粘贴到安全位置保存'), findsNothing);

        backupGate.completeError(
          PlatformException(
            code: 'CLIPBOARD_WRITE_FAILED',
            message: 'binder-transaction-secret',
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('未能复制全量 JSON 备份，请勿清空数据'), findsOneWidget);
        expect(find.textContaining('需粘贴到安全位置保存'), findsNothing);
        expect(find.textContaining('binder-transaction-secret'), findsNothing);
        expect(find.textContaining('backup-secret'), findsNothing);
        expect(clipboard.writtenTexts, isEmpty);
        expectTokenPrivate();

        // 3. Export serialization throw also warns not to clear data.
        ScaffoldMessenger.of(
          tester.element(find.byType(SettingsPage)),
        ).clearSnackBars();
        await tester.pumpAndSettle();
        throwOnExport = true;
        clipboard.onNativeSetClipboard = null;
        final nativeWritesBeforeExportErr = clipboard.nativeWrittenClips.length;
        await tester.tap(find.text('复制全量 JSON 备份'));
        await tester.pumpAndSettle();
        expect(
          clipboard.nativeWrittenClips.length,
          nativeWritesBeforeExportErr,
        );
        expect(clipboard.writtenTexts, isEmpty);
        expect(find.text('未能复制全量 JSON 备份，请勿清空数据'), findsOneWidget);
        expect(find.textContaining('export-secret-stack-detail'), findsNothing);

        // 4. JSON backup success tags sensitive, reminds user to paste safely, and floats above bottom preview overlay.
        ScaffoldMessenger.of(
          tester.element(find.byType(SettingsPage)),
        ).clearSnackBars();
        await tester.pumpAndSettle();
        throwOnExport = false;
        await tester.tap(find.text('复制全量 JSON 备份'));
        await tester.pumpAndSettle();
        expect(clipboard.nativeWrittenClips.last, (
          text: backupPayload,
          sensitive: true,
        ));
        expect(clipboard.writtenTexts, isEmpty);
        final backupSuccessFinder = find.text(
          '已复制全量 JSON 备份，需粘贴到安全位置保存，不含图片文件',
        );
        expect(backupSuccessFinder, findsOneWidget);
        final backupSnackBar = tester.widget<SnackBar>(find.byType(SnackBar));
        expect(backupSnackBar.behavior, SnackBarBehavior.floating);
        expect(
          (backupSnackBar.margin as EdgeInsets).bottom,
          greaterThanOrEqualTo(120),
        );
        expect(
          tester.getBottomLeft(backupSuccessFinder).dy,
          lessThanOrEqualTo(844 - 120),
        );

        // 5. Unmounting SettingsPage while backup write is pending does not throw.
        ScaffoldMessenger.of(
          tester.element(find.byType(SettingsPage)),
        ).clearSnackBars();
        await tester.pumpAndSettle();
        final unmountGate = Completer<void>();
        clipboard.onNativeSetClipboard = (_, _) => unmountGate.future;
        await tester.tap(find.text('复制全量 JSON 备份'));
        await tester.pump();
        await tester.pumpWidget(const SizedBox.shrink());
        unmountGate.completeError(
          PlatformException(code: 'CLIPBOARD_WRITE_FAILED', message: 'denied'),
        );
        await tester.pumpAndSettle();
        expect(clipboard.writtenTexts, isEmpty);
        expect(clipboard.readCalls, 0);
        expect(
          clipboard.nativeMethodsCalled.every((m) => m == 'setClipboardText'),
          isTrue,
        );
        expect(tester.takeException(), isNull);
      });
    },
  );

  testWidgets(
    'WishPage link copy awaits write and distinguishes clipboard failure from success',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final clipboard = _ClipboardChannelHarness()..install();
      addTearDown(clipboard.uninstall);

      const wish = WishItem(
        id: 'ws_1',
        name: '理光 GR3',
        brand: 'Ricoh',
        category: '摄影',
        price: 6599,
        createdDate: '2026-06-01',
        coolDays: 14,
        reason: '随身记录 https://item.m.jd.com/product/12345.html',
      );
      final vm = _FakeClipboardAppViewModel(initialWishes: const [wish]);

      await tester.pumpWidget(_wrapApp(Scaffold(body: WishPage(vm: vm))));
      await tester.pumpAndSettle();

      clipboard.onSetData = (_) async => throw PlatformException(
        code: 'denied',
        message: 'wish-clipboard-err',
      );
      await tester.tap(find.text('复制链接'));
      await tester.pumpAndSettle();
      expect(find.text('已复制原商品链接'), findsNothing);
      expect(find.text('未能复制原商品链接，请重试'), findsOneWidget);
      expect(find.textContaining('wish-clipboard-err'), findsNothing);

      clipboard.onSetData = null;
      await tester.tap(find.text('复制链接'));
      await tester.pumpAndSettle();
      expect(
        clipboard.writtenTexts.last,
        'https://item.m.jd.com/product/12345.html',
      );
      expect(clipboard.nativeMethodsCalled, isEmpty);
      expect(find.text('已复制原商品链接'), findsOneWidget);
      expect(clipboard.readCalls, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ItemDetailPage serial number and resale copy actions use protected Android channel without plaintext fallback',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final clipboard = _ClipboardChannelHarness()..install();
      addTearDown(clipboard.uninstall);

      const item = AssetItem(
        id: 'it_idle',
        name: '富士 X100VI',
        brand: 'Fujifilm',
        category: '摄影',
        price: 11390,
        purchaseDate: '2026-01-10',
        status: ItemStatus.idle,
        room: '书房',
        container: '防潮箱',
        serialNumber: 'SN-SECRET-8899',
      );
      final generateRequests = <({String platform, String condition})>[];
      Completer<ResaleCopyResult>? pendingGenerate;
      Object? nextGenerateError;
      ResaleCopyResult resaleResultFor(String platform, String condition) {
        if (platform == '闲鱼' && condition == '95新，功能完好') {
          return _resaleFixture;
        }
        return ResaleCopyResult(
          title: '$platform·$condition 富士相机',
          body: '按 $platform / $condition 重新生成',
          suggestedMin: 8200,
          suggestedMax: 9200,
          suggestedReason: '$condition 估价',
          highlights: const ['箱说全'],
        );
      }

      final vm = _FakeClipboardAppViewModel(
        initialItems: const [item],
        onGenerateResaleCopy: (_, {platform = '闲鱼', condition = ''}) async {
          generateRequests.add((platform: platform, condition: condition));
          if (pendingGenerate != null) {
            final gate = pendingGenerate!;
            pendingGenerate = null;
            return gate.future;
          }
          if (nextGenerateError != null) {
            final err = nextGenerateError!;
            nextGenerateError = null;
            throw err;
          }
          return resaleResultFor(platform, condition);
        },
      );

      await _withTargetPlatform(TargetPlatform.android, () async {
        await tester.pumpWidget(
          _wrapApp(ItemDetailPage(vm: vm, itemId: item.id)),
        );
        await tester.pumpAndSettle();

        // 1. Serial number copy: native failure (no plaintext fallback) then success.
        await tester.scrollUntilVisible(
          find.text('凭证与发票（0）'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(find.text('序列号'));
        await tester.pumpAndSettle();

        clipboard.onNativeSetClipboard = (_, _) async =>
            throw PlatformException(
              code: 'CLIPBOARD_WRITE_FAILED',
              message: 'serial-clipboard-err',
            );
        await tester.tap(find.text('序列号'));
        await tester.pumpAndSettle();
        expect(find.text('已复制序列号'), findsNothing);
        expect(find.text('未能复制序列号，请重试'), findsOneWidget);
        expect(find.textContaining('serial-clipboard-err'), findsNothing);
        expect(clipboard.writtenTexts, isEmpty);

        ScaffoldMessenger.of(
          tester.element(find.byType(ItemDetailPage)),
        ).clearSnackBars();
        await tester.pumpAndSettle();

        clipboard.onNativeSetClipboard = null;
        await tester.tap(find.text('序列号'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(clipboard.nativeWrittenClips.last, (
          text: 'SN-SECRET-8899',
          sensitive: true,
        ));
        expect(clipboard.writtenTexts, isEmpty);
        expect(find.text('已复制序列号'), findsOneWidget);

        // 2. AI resale copy sheet: inline feedback inside the modal sheet, no SnackBar/Dialog,
        //    protected Android channel without plaintext fallback, busy-state option locking,
        //    stale-result invalidation on option switch (without auto-regenerating),
        //    preserved result on same-option regenerate failure, and safe unmount.
        ScaffoldMessenger.of(
          tester.element(find.byType(ItemDetailPage)),
        ).clearSnackBars();
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.text('这件物品正在闲置，准备出回血吗？'),
          -200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('这件物品正在闲置，准备出回血吗？'));
        await tester.pumpAndSettle();

        final sheetFinder = find.byType(BottomSheet);
        expect(sheetFinder, findsOneWidget);

        Finder inSheet(String text) =>
            find.descendant(of: sheetFinder, matching: find.text(text));

        Future<void> tapInSheet(String text, {bool settle = true}) async {
          final target = inSheet(text);
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
          await tester.tap(target);
          if (settle) {
            await tester.pumpAndSettle();
          } else {
            await tester.pump();
          }
        }

        void expectBusyControlsDisabled({
          required String generateLabel,
          bool checkResultActions = false,
        }) {
          expect(
            tester
                .widget<ChoiceChip>(
                  find.ancestor(
                    of: inSheet('转转'),
                    matching: find.byType(ChoiceChip),
                  ),
                )
                .onSelected,
            isNull,
          );
          expect(
            tester
                .widget<ChoiceChip>(
                  find.ancestor(
                    of: inSheet('99新，几乎未用'),
                    matching: find.byType(ChoiceChip),
                  ),
                )
                .onSelected,
            isNull,
          );
          expect(
            tester
                .widget<FilledButton>(
                  find.ancestor(
                    of: inSheet(generateLabel),
                    matching: find.byType(FilledButton),
                  ),
                )
                .onPressed,
            isNull,
          );
          if (checkResultActions) {
            expect(
              tester
                  .widget<FilledButton>(
                    find.ancestor(
                      of: inSheet('复制全部文案'),
                      matching: find.byType(FilledButton),
                    ),
                  )
                  .onPressed,
              isNull,
            );
            expect(
              tester
                  .widget<FilledButton>(
                    find.ancestor(
                      of: inSheet('按建议价退役'),
                      matching: find.byType(FilledButton),
                    ),
                  )
                  .onPressed,
              isNull,
            );
          }
        }

        void expectPinnedFeedbackInSheet(Finder feedbackFinder) {
          expect(feedbackFinder, findsOneWidget);
          final liveRegion = find.ancestor(
            of: feedbackFinder,
            matching: find.byWidgetPredicate(
              (w) => w is Semantics && w.properties.liveRegion == true,
            ),
          );
          expect(liveRegion, findsOneWidget);
          // Feedback stays pinned above the scroll area so Android's bottom
          // clipboard overlay cannot obscure it.
          expect(
            find.descendant(
              of: sheetFinder,
              matching: find.byType(SingleChildScrollView),
            ),
            findsOneWidget,
          );
          expect(
            find.ancestor(
              of: feedbackFinder,
              matching: find.byType(SingleChildScrollView),
            ),
            findsNothing,
          );
          final viewportHeight =
              tester.view.physicalSize.height / tester.view.devicePixelRatio;
          expect(
            viewportHeight - tester.getBottomLeft(liveRegion).dy,
            greaterThan(120),
          );
        }

        void expectStaleResultCleared({required String oldTitle}) {
          expect(sheetFinder, findsOneWidget);
          expect(inSheet(oldTitle), findsNothing);
          expect(inSheet('复制全部文案'), findsNothing);
          expect(inSheet('按建议价退役'), findsNothing);
          expect(find.text('已复制标题与正文到剪贴板'), findsNothing);
          expect(inSheet('生成出物文案失败，请稍后重试'), findsNothing);
          expect(inSheet('平台或成色已变更，请重新生成文案与估价'), findsOneWidget);
          expect(inSheet('生成出物文案与估价'), findsOneWidget);
        }

        await tapInSheet('生成出物文案与估价');
        expect(generateRequests, [(platform: '闲鱼', condition: '95新，功能完好')]);
        expect(inSheet(_resaleFixture.title), findsOneWidget);

        clipboard.onNativeSetClipboard = (_, _) async =>
            throw PlatformException(
              code: 'CLIPBOARD_WRITE_FAILED',
              message: 'resale-clipboard-err',
            );
        await tapInSheet('复制全部文案');
        expect(sheetFinder, findsOneWidget);
        expect(find.text('已复制标题与正文到剪贴板'), findsNothing);
        final failureInSheet = inSheet('未能复制出物文案，请重试');
        expectPinnedFeedbackInSheet(failureInSheet);
        expect(find.byType(SnackBar), findsNothing);
        expect(find.byType(Dialog), findsNothing);
        expect(find.textContaining('resale-clipboard-err'), findsNothing);
        expect(
          find.descendant(
            of: sheetFinder,
            matching: find.textContaining('SN-SECRET-8899'),
          ),
          findsNothing,
        );
        expect(clipboard.writtenTexts, isEmpty);

        // Pending copy disables option/generate/action controls, blocks duplicate clicks,
        // and waits for platform write to settle.
        final copyGate = Completer<void>();
        clipboard.onNativeSetClipboard = (_, _) => copyGate.future;
        final callsBeforeSuccess = clipboard.nativeWrittenClips.length;
        await tapInSheet('复制全部文案', settle: false);
        expect(clipboard.nativeWrittenClips.length, callsBeforeSuccess + 1);
        expect(find.text('未能复制出物文案，请重试'), findsNothing);
        expect(find.text('已复制标题与正文到剪贴板'), findsNothing);
        expectBusyControlsDisabled(
          generateLabel: '重新生成',
          checkResultActions: true,
        );

        // Second tap while write is in flight is ignored.
        await tester.tap(inSheet('复制全部文案'));
        await tester.pump();
        expect(clipboard.nativeWrittenClips.length, callsBeforeSuccess + 1);

        copyGate.complete();
        await tester.pumpAndSettle();
        expect(sheetFinder, findsOneWidget);
        expect(clipboard.nativeWrittenClips.last, (
          text: '出闲置富士相机\n\n成色很新，箱说全',
          sensitive: true,
        ));
        expect(clipboard.writtenTexts, isEmpty);
        final successInSheet = inSheet('已复制标题与正文到剪贴板');
        expectPinnedFeedbackInSheet(successInSheet);
        expect(find.byType(SnackBar), findsNothing);
        expect(find.byType(Dialog), findsNothing);
        expect(
          find.descendant(
            of: sheetFinder,
            matching: find.textContaining('SN-SECRET-8899'),
          ),
          findsNothing,
        );

        // Re-tapping the already-selected chip is a no-op and preserves result & feedback.
        final currentPlatform = find.ancestor(
          of: inSheet('闲鱼'),
          matching: find.byType(ChoiceChip),
        );
        await tester.ensureVisible(currentPlatform);
        await tester.pumpAndSettle();
        expect(currentPlatform.hitTestable(), findsOneWidget);
        expect(tester.widget<ChoiceChip>(currentPlatform).selected, isTrue);
        await tester.tap(currentPlatform);
        await tester.pumpAndSettle();
        expect(inSheet(_resaleFixture.title), findsOneWidget);
        expect(successInSheet, findsOneWidget);
        expect(generateRequests.length, 1);

        // Switching platform clears stale result/actions/feedback without auto-regenerating.
        clipboard.onNativeSetClipboard = null;
        final oldRetireAction = tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '按建议价退役'))
            .onPressed!;
        await tester.ensureVisible(inSheet('转转'));
        await tester.pumpAndSettle();
        await tester.tap(inSheet('转转'));
        // A second pointer can finish a tap before the sheet rebuilds.
        oldRetireAction();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expectStaleResultCleared(oldTitle: _resaleFixture.title);
        expect(generateRequests.length, 1);

        // Manual regeneration locks options while in flight, then allows copying new result.
        final genGate = Completer<ResaleCopyResult>();
        pendingGenerate = genGate;
        await tapInSheet('生成出物文案与估价', settle: false);
        expect(generateRequests.length, 2);
        expect(generateRequests.last, (platform: '转转', condition: '95新，功能完好'));
        expect(inSheet('平台或成色已变更，请重新生成文案与估价'), findsNothing);
        expectBusyControlsDisabled(generateLabel: 'AI 正在结合行情撰写...');

        final zhuanzhuanResult = resaleResultFor('转转', '95新，功能完好');
        genGate.complete(zhuanzhuanResult);
        await tester.pumpAndSettle();
        expect(inSheet(zhuanzhuanResult.title), findsOneWidget);
        expect(find.text('已复制标题与正文到剪贴板'), findsNothing);

        await tapInSheet('复制全部文案');
        expect(clipboard.nativeWrittenClips.last, (
          text: '${zhuanzhuanResult.title}\n\n${zhuanzhuanResult.body}',
          sensitive: true,
        ));
        expect(successInSheet, findsOneWidget);

        // Switching condition clears stale result/actions/feedback; user must regenerate manually.
        await tapInSheet('99新，几乎未用');
        expectStaleResultCleared(oldTitle: zhuanzhuanResult.title);
        expect(generateRequests.length, 2);

        await tapInSheet('生成出物文案与估价');
        expect(generateRequests.length, 3);
        expect(generateRequests.last, (platform: '转转', condition: '99新，几乎未用'));
        final mintResult = resaleResultFor('转转', '99新，几乎未用');
        expect(inSheet(mintResult.title), findsOneWidget);
        expect(find.text('已复制标题与正文到剪贴板'), findsNothing);

        await tapInSheet('复制全部文案');
        expect(clipboard.nativeWrittenClips.last, (
          text: '${mintResult.title}\n\n${mintResult.body}',
          sensitive: true,
        ));
        expect(successInSheet, findsOneWidget);

        // Regenerating same selection on failure clears copy feedback but keeps existing result.
        nextGenerateError = StateError('boom');
        await tapInSheet('重新生成');
        expect(generateRequests.length, 4);
        expect(find.text('已复制标题与正文到剪贴板'), findsNothing);
        expect(inSheet('生成出物文案失败，请稍后重试'), findsOneWidget);
        expect(inSheet(mintResult.title), findsOneWidget);
        expect(inSheet('复制全部文案'), findsOneWidget);

        // Switching option after a failed regenerate clears both the old result and error.
        await tapInSheet('朋友圈');
        expectStaleResultCleared(oldTitle: mintResult.title);
        expect(generateRequests.length, 4);

        await tapInSheet('生成出物文案与估价');
        expect(generateRequests.length, 5);
        final momentsResult = resaleResultFor('朋友圈', '99新，几乎未用');
        expect(inSheet(momentsResult.title), findsOneWidget);

        await tapInSheet('复制全部文案');
        expect(successInSheet, findsOneWidget);

        // Successful same-selection regenerate clears previous copy feedback.
        await tapInSheet('重新生成');
        expect(generateRequests.length, 6);
        expect(find.text('已复制标题与正文到剪贴板'), findsNothing);
        expect(sheetFinder, findsOneWidget);
        expect(inSheet(momentsResult.title), findsOneWidget);

        // Dismissing the sheet while clipboard write is pending guards mounted state safely.
        final dismissGate = Completer<void>();
        clipboard.onNativeSetClipboard = (_, _) => dismissGate.future;
        await tapInSheet('复制全部文案', settle: false);
        Navigator.of(tester.element(sheetFinder)).pop();
        await tester.pumpAndSettle();
        expect(sheetFinder, findsNothing);
        dismissGate.completeError(
          PlatformException(
            code: 'CLIPBOARD_WRITE_FAILED',
            message: 'dismissed-resale-err',
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(SnackBar), findsNothing);
        expect(find.text('未能复制出物文案，请重试'), findsNothing);
        expect(find.textContaining('dismissed-resale-err'), findsNothing);

        expect(clipboard.readCalls, 0);
        expect(
          clipboard.nativeMethodsCalled.every((m) => m == 'setClipboardText'),
          isTrue,
        );
        expect(tester.takeException(), isNull);
      });
    },
  );
}
