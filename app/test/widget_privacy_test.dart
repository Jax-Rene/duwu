import 'dart:async';
import 'dart:io';

import 'package:duwu_app/data/repositories/duwu_repository.dart';
import 'package:duwu_app/data/services/api_client.dart';
import 'package:duwu_app/data/services/local_storage.dart';
import 'package:duwu_app/data/services/media_integrity.dart';
import 'package:duwu_app/data/services/native_bridge.dart';
import 'package:duwu_app/domain/models/item.dart';
import 'package:duwu_app/domain/models/wish.dart';
import 'package:duwu_app/ui/core/formatters.dart';
import 'package:duwu_app/ui/core/theme.dart';
import 'package:duwu_app/ui/features/app_view_model.dart';
import 'package:duwu_app/ui/features/settings/widget_studio_page.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _InMemoryStorage extends LocalStorageService {
  _InMemoryStorage({
    DuwuSnapshot? initialSnapshot,
    WidgetPreferences? initialWidgetPrefs,
  }) : _snapshot =
           initialSnapshot ??
           DuwuSnapshot(
             items: [
               AssetItem(
                 id: 'it_1',
                 name: '相机',
                 brand: 'Ricoh',
                 category: '摄影',
                 price: 1000,
                 purchaseDate: formatTodayIso(),
                 status: ItemStatus.active,
                 room: '书房',
                 container: '桌面',
               ),
             ],
             wishes: const [],
             archivedWishes: const [],
             savedAmount: 0,
             resistedCount: 0,
           ),
       _widgetPreferences = initialWidgetPrefs ?? const WidgetPreferences();

  DuwuSnapshot _snapshot;
  ServerConfig _config = const ServerConfig();
  List<PendingSyncOp> _pendingOps = [];
  String _themeMode = 'system';
  List<String> _customCategories = [];
  ReminderSettings _reminderSettings = const ReminderSettings();
  WidgetPreferences _widgetPreferences;

  WidgetPreferences get persistedWidgetPreferences => _widgetPreferences;

  @override
  Future<DuwuSnapshot> loadSnapshot() async => _snapshot;

  @override
  Future<void> saveLocalData(
    DuwuSnapshot snapshot,
    List<PendingSyncOp> ops,
  ) async {
    _snapshot = snapshot;
    _pendingOps = List<PendingSyncOp>.from(ops);
  }

  @override
  Future<void> saveSnapshot(DuwuSnapshot snapshot) async {
    _snapshot = snapshot;
  }

  @override
  Future<List<PendingSyncOp>> loadPendingOps() async =>
      List<PendingSyncOp>.from(_pendingOps);

  @override
  Future<void> savePendingOps(List<PendingSyncOp> ops) async {
    _pendingOps = List<PendingSyncOp>.from(ops);
  }

  @override
  Future<List<String>> loadCustomCategories() async =>
      List<String>.from(_customCategories);

  @override
  Future<void> saveCustomCategories(List<String> categories) async {
    _customCategories = List<String>.from(categories);
  }

  @override
  Future<ReminderSettings> loadReminderSettings() async => _reminderSettings;

  @override
  Future<void> saveReminderSettings(ReminderSettings settings) async {
    _reminderSettings = settings;
  }

  @override
  Future<WidgetPreferences> loadWidgetPreferences() async => _widgetPreferences;

  @override
  Future<void> saveWidgetPreferences(WidgetPreferences widgetPrefs) async {
    _widgetPreferences = widgetPrefs;
  }

  @override
  Future<ServerConfig> loadServerConfig() async => _config;

  @override
  Future<void> saveServerBinding(
    ServerConfig config,
    DuwuSnapshot snapshot,
    List<PendingSyncOp> operations,
  ) async {
    await saveServerConfig(config);
    await saveSnapshot(snapshot);
    await savePendingOps(operations);
  }

  @override
  Future<void> saveServerConfig(ServerConfig config) async {
    _config = config;
  }

  @override
  Future<String> loadThemeMode() async => _themeMode;

  @override
  Future<void> saveThemeMode(String mode) async {
    _themeMode = mode;
  }
}

class _RecordedSyncCall {
  const _RecordedSyncCall({
    required this.theme,
    required this.privacy,
    required this.syncPrivacy,
  });

  final String theme;
  final bool privacy;
  final bool syncPrivacy;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const nativeChannel = MethodChannel(NativeBridgeService.channelName);

  void setNativeHandler(Future<dynamic>? Function(MethodCall call)? handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(nativeChannel, handler);
  }

  Future<void> dispatchNativePrivacyPush(bool masked) async {
    final data = const StandardMethodCodec().encodeMethodCall(
      MethodCall('onWidgetStateChanged', {'privacy': masked}),
    );
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(NativeBridgeService.channelName, data, (_) {});
  }

  Future<({AppViewModel vm, _InMemoryStorage storage})> createVm({
    WidgetPreferences widgetPrefs = const WidgetPreferences(),
  }) async {
    final storage = _InMemoryStorage(initialWidgetPrefs: widgetPrefs);
    final repo = DuwuRepository(
      storage: storage,
      apiClient: ApiClient(),
      mediaStore: LocalMediaStore(
        documentsDirProvider: () async => Directory.systemTemp,
      ),
    );
    await repo.init();
    return (vm: AppViewModel(repository: repo), storage: storage);
  }

  Widget wrapStudio(AppViewModel vm) {
    return MaterialApp(
      theme: DuwuTheme.build(false),
      home: WidgetStudioPage(vm: vm),
    );
  }

  tearDown(() {
    setNativeHandler(null);
    debugDefaultTargetPlatformOverride = null;
  });

  group('NativeBridgeService widget privacy contract', () {
    test(
      'distinguishes authoritative Android privacy from fallback false and surfaces write failures',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          setNativeHandler((call) async {
            if (call.method == 'getWidgetState') {
              return {
                'thumbsDir': '',
                'theme': 'auto',
                'privacy': false,
                'canPin': true,
              };
            }
            if (call.method == 'syncHomeWidgets') {
              return true;
            }
            return null;
          });

          final okState = await NativeBridgeService.instance.getWidgetState();
          expect(okState.available, isTrue);
          expect(okState.privacyAuthoritative, isTrue);
          expect(okState.knownPrivacy, isFalse);
          expect(
            await NativeBridgeService.instance.syncHomeWidgets(
              payloadJson: '{}',
              theme: 'auto',
              privacy: true,
              syncPrivacy: true,
            ),
            isTrue,
          );

          // Missing or non-bool privacy must not be treated as authoritative false.
          setNativeHandler((call) async {
            if (call.method == 'getWidgetState') {
              return {'thumbsDir': '', 'theme': 'auto', 'canPin': true};
            }
            if (call.method == 'syncHomeWidgets') {
              return false;
            }
            return null;
          });
          final missingPrivacy = await NativeBridgeService.instance
              .getWidgetState();
          expect(missingPrivacy.privacyAuthoritative, isFalse);
          expect(missingPrivacy.knownPrivacy, isNull);
          expect(
            await NativeBridgeService.instance.syncHomeWidgets(
              payloadJson: '{}',
              theme: 'auto',
              privacy: true,
              syncPrivacy: true,
            ),
            isFalse,
          );

          // Platform exceptions must not be treated as false truth or write success.
          setNativeHandler((call) async {
            throw PlatformException(code: 'ERR', message: 'boom');
          });
          final errorState = await NativeBridgeService.instance
              .getWidgetState();
          expect(errorState.available, isFalse);
          expect(errorState.privacyAuthoritative, isFalse);
          expect(errorState.knownPrivacy, isNull);
          expect(
            await NativeBridgeService.instance.syncHomeWidgets(
              payloadJson: '{}',
              theme: 'auto',
              privacy: true,
              syncPrivacy: true,
            ),
            isFalse,
          );

          // Unsupported platforms must not report authoritative false or write success.
          debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
          final iosState = await NativeBridgeService.instance.getWidgetState();
          expect(iosState.available, isFalse);
          expect(iosState.privacyAuthoritative, isFalse);
          expect(iosState.knownPrivacy, isNull);
          expect(
            await NativeBridgeService.instance.syncHomeWidgets(
              payloadJson: '{}',
              theme: 'auto',
              privacy: true,
              syncPrivacy: true,
            ),
            isFalse,
          );
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  });

  group('WidgetStudioPage privacy sync and safety', () {
    testWidgets(
      'reads authoritative Android privacy on enter/resume/push without flashing masked amounts or rewriting desktop',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          var nativePrivacy = false; // Toggled to plaintext on desktop
          final firstRead = Completer<Map<String, Object>>();
          final resumeRead = Completer<Map<String, Object>>();
          var readCount = 0;
          final syncCalls = <_RecordedSyncCall>[];

          setNativeHandler((call) async {
            if (call.method == 'getWidgetState') {
              readCount++;
              if (readCount == 1) return firstRead.future;
              if (readCount == 2) return resumeRead.future;
              return {
                'thumbsDir': '',
                'theme': 'auto',
                'privacy': nativePrivacy,
                'canPin': true,
              };
            }
            if (call.method == 'syncHomeWidgets') {
              final args = Map<String, dynamic>.from(call.arguments as Map);
              syncCalls.add(
                _RecordedSyncCall(
                  theme: args['theme'] as String,
                  privacy: args['privacy'] as bool,
                  syncPrivacy: args['syncPrivacy'] as bool,
                ),
              );
              return true;
            }
            return null;
          });

          // Cached preference still says true (masked), while desktop is false.
          final env = await createVm(
            widgetPrefs: const WidgetPreferences(defaultPrivacy: true),
          );

          await tester.pumpWidget(wrapStudio(env.vm));
          // While loading, preview stays conservatively masked and switch is disabled.
          expect(find.text('¥ •••'), findsOneWidget);
          expect(find.text('¥1,000.0'), findsNothing);
          expect(
            tester
                .widget<SwitchListTile>(find.byType(SwitchListTile))
                .onChanged,
            isNull,
          );

          // First native read returns desktop's real false (unmasked).
          firstRead.complete({
            'thumbsDir': '',
            'theme': 'auto',
            'privacy': nativePrivacy,
            'canPin': true,
          });
          await tester.pumpAndSettle();

          expect(find.text('¥1,000.0'), findsOneWidget);
          expect(find.text('¥ •••'), findsNothing);
          expect(
            tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
            isFalse,
          );
          // Entering studio must never overwrite desktop choice.
          expect(syncCalls, isEmpty);

          // Desktop toggles to masked while app is in background.
          nativePrivacy = true;
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.paused,
          );
          await tester.pump();
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await tester.pump();

          // Before resume read completes, amounts are masked (no plaintext flash).
          expect(find.text('¥ •••'), findsOneWidget);

          resumeRead.complete({
            'thumbsDir': '',
            'theme': 'auto',
            'privacy': true,
            'canPin': true,
          });
          await tester.pumpAndSettle();

          expect(find.text('¥ •••'), findsOneWidget);
          expect(
            tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
            isTrue,
          );
          expect(syncCalls, isEmpty);

          // Live native push from desktop toggle updates preview and switch.
          await dispatchNativePrivacyPush(false);
          await tester.pumpAndSettle();
          expect(find.text('¥1,000.0'), findsOneWidget);
          expect(
            tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
            isFalse,
          );
          expect(syncCalls, isEmpty);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );

    testWidgets(
      'preview tap and switch share the same native save action and persist to Android',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          var nativePrivacy = false;
          final syncCalls = <_RecordedSyncCall>[];

          setNativeHandler((call) async {
            if (call.method == 'getWidgetState') {
              return {
                'thumbsDir': '',
                'theme': 'auto',
                'privacy': nativePrivacy,
                'canPin': true,
              };
            }
            if (call.method == 'syncHomeWidgets') {
              final args = Map<String, dynamic>.from(call.arguments as Map);
              final syncPrivacy = args['syncPrivacy'] as bool;
              final privacy = args['privacy'] as bool;
              if (syncPrivacy) nativePrivacy = privacy;
              syncCalls.add(
                _RecordedSyncCall(
                  theme: args['theme'] as String,
                  privacy: privacy,
                  syncPrivacy: syncPrivacy,
                ),
              );
              return true;
            }
            return null;
          });

          final env = await createVm();
          await tester.pumpWidget(wrapStudio(env.vm));
          await tester.pumpAndSettle();

          expect(find.text('¥1,000.0'), findsOneWidget);
          expect(
            tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
            isFalse,
          );

          // Tapping daily preview must actually write syncPrivacy: true to native.
          await tester.tap(find.text('今日日均'));
          await tester.pumpAndSettle();

          expect(nativePrivacy, isTrue);
          expect(syncCalls.length, 1);
          expect(syncCalls.single.syncPrivacy, isTrue);
          expect(syncCalls.single.privacy, isTrue);
          expect(find.text('¥ •••'), findsOneWidget);
          expect(
            tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
            isTrue,
          );
          expect(env.storage.persistedWidgetPreferences.defaultPrivacy, isTrue);

          // Tapping the switch uses the same native save path to unmask.
          final switchFinder = find.byType(SwitchListTile);
          await tester.ensureVisible(switchFinder);
          await tester.pump();
          await tester.tap(switchFinder);
          await tester.pumpAndSettle();

          expect(nativePrivacy, isFalse);
          expect(syncCalls.length, 2);
          expect(syncCalls.last.syncPrivacy, isTrue);
          expect(syncCalls.last.privacy, isFalse);
          expect(find.text('¥1,000.0'), findsOneWidget);
          expect(tester.widget<SwitchListTile>(switchFinder).value, isFalse);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );

    testWidgets(
      'save failure conservatively masks preview, warns user to check desktop, and never falsely reports hidden',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          setNativeHandler((call) async {
            if (call.method == 'getWidgetState') {
              return {
                'thumbsDir': '',
                'theme': 'auto',
                'privacy': false,
                'canPin': true,
              };
            }
            if (call.method == 'syncHomeWidgets') {
              throw PlatformException(
                code: 'WIDGET_SYNC_FAILED',
                message: 'write failed',
              );
            }
            return null;
          });

          final env = await createVm(
            widgetPrefs: const WidgetPreferences(defaultPrivacy: false),
          );
          await tester.pumpWidget(wrapStudio(env.vm));
          await tester.pumpAndSettle();

          expect(find.text('¥1,000.0'), findsOneWidget);

          await tester.tap(find.text('今日日均'));
          await tester.pumpAndSettle();

          // Preview is conservatively masked, switch does NOT falsely claim hidden,
          // stored preference is not flipped to true, and user is warned.
          expect(find.text('¥ •••'), findsOneWidget);
          expect(find.text('¥1,000.0'), findsNothing);
          expect(
            tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
            isFalse,
          );
          expect(
            env.storage.persistedWidgetPreferences.defaultPrivacy,
            isFalse,
          );
          expect(find.textContaining('请返回桌面核对实际显示'), findsWidgets);
          expect(find.text('重新读取'), findsOneWidget);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );

    testWidgets(
      'unsupported platform and read failure conservatively mask preview and prevent fake preview toggles',
      (tester) async {
        // Unsupported platform (iOS): no fake toggle on preview, switch disabled, masked.
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        try {
          final iosEnv = await createVm(
            widgetPrefs: const WidgetPreferences(defaultPrivacy: false),
          );
          await tester.pumpWidget(wrapStudio(iosEnv.vm));
          await tester.pumpAndSettle();

          expect(find.text('¥ •••'), findsOneWidget);
          expect(find.text('¥1,000.0'), findsNothing);
          expect(
            tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
            isFalse,
          );
          expect(
            tester
                .widget<SwitchListTile>(find.byType(SwitchListTile))
                .onChanged,
            isNull,
          );

          await tester.tap(find.text('今日日均'));
          await tester.pumpAndSettle();
          expect(find.text('¥ •••'), findsOneWidget);
          expect(
            tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
            isFalse,
          );
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }

        // Android read failure: conservatively masked, no fake toggle, retry recovers.
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          var failRead = true;
          var syncCount = 0;
          setNativeHandler((call) async {
            if (call.method == 'getWidgetState') {
              if (failRead) {
                throw PlatformException(code: 'READ_ERR', message: 'failed');
              }
              return {
                'thumbsDir': '',
                'theme': 'auto',
                'privacy': false,
                'canPin': true,
              };
            }
            if (call.method == 'syncHomeWidgets') {
              syncCount++;
              return true;
            }
            return null;
          });

          final androidEnv = await createVm(
            widgetPrefs: const WidgetPreferences(defaultPrivacy: false),
          );
          await tester.pumpWidget(wrapStudio(androidEnv.vm));
          await tester.pumpAndSettle();

          expect(find.text('¥ •••'), findsOneWidget);
          expect(
            tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
            isFalse,
          );
          expect(
            tester
                .widget<SwitchListTile>(find.byType(SwitchListTile))
                .onChanged,
            isNull,
          );
          await tester.tap(find.text('今日日均'));
          await tester.pumpAndSettle();
          expect(syncCount, 0);

          // Recover via retry button.
          failRead = false;
          final retryFinder = find.text('重新读取');
          await tester.ensureVisible(retryFinder);
          await tester.pump();
          await tester.tap(retryFinder);
          await tester.pumpAndSettle();

          expect(find.text('¥1,000.0'), findsOneWidget);
          expect(
            tester
                .widget<SwitchListTile>(find.byType(SwitchListTile))
                .onChanged,
            isNotNull,
          );
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );

    testWidgets(
      'serializes rapid clicks, discards late native reads, and handles page disposal safely',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          final writeCompleters = <Completer<bool>>[];
          final writtenTargets = <bool>[];
          final staleResumeRead = Completer<Map<String, Object>>();
          final disposeRead = Completer<Map<String, Object>>();
          var readCount = 0;

          setNativeHandler((call) async {
            if (call.method == 'getWidgetState') {
              readCount++;
              if (readCount == 1) {
                return {
                  'thumbsDir': '',
                  'theme': 'auto',
                  'privacy': false,
                  'canPin': true,
                };
              }
              if (readCount == 2) return staleResumeRead.future;
              return disposeRead.future;
            }
            if (call.method == 'syncHomeWidgets') {
              final args = Map<String, dynamic>.from(call.arguments as Map);
              writtenTargets.add(args['privacy'] as bool);
              final c = Completer<bool>();
              writeCompleters.add(c);
              return c.future;
            }
            return null;
          });

          final env = await createVm();
          await tester.pumpWidget(wrapStudio(env.vm));
          await tester.pumpAndSettle();

          // Rapid clicks: false -> true (in flight) -> false (queued).
          await tester.tap(find.text('今日日均'));
          await tester.pump();
          expect(writtenTargets, [true]);
          expect(find.text('¥ •••'), findsOneWidget);

          await tester.tap(find.text('今日日均'));
          await tester.pump();
          // Must not issue an overlapping parallel write before first completes.
          expect(writtenTargets, [true]);

          // Complete first write; queued second write runs sequentially.
          writeCompleters[0].complete(true);
          await tester.pump();
          expect(writtenTargets, [true, false]);

          writeCompleters[1].complete(true);
          await tester.pumpAndSettle();
          expect(find.text('¥1,000.0'), findsOneWidget);
          expect(
            tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
            isFalse,
          );

          // A stale read started on resume must be discarded if a newer native
          // update arrives first while the page is still mounted.
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await tester.pump();
          await dispatchNativePrivacyPush(false);
          await tester.pumpAndSettle();
          expect(find.text('¥1,000.0'), findsOneWidget);

          staleResumeRead.complete({
            'thumbsDir': '',
            'theme': 'auto',
            'privacy': true,
            'canPin': true,
          });
          await tester.pumpAndSettle();
          expect(find.text('¥1,000.0'), findsOneWidget);
          expect(
            tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
            isFalse,
          );

          // Dispose while a write is still in flight.
          await tester.tap(find.text('今日日均'));
          await tester.pump();
          expect(writtenTargets, [true, false, true]);

          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await tester.pump();
          await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
          await tester.pump();

          writeCompleters[2].complete(false);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          // Also verify disposal while an initial getWidgetState() read is in flight.
          await tester.pumpWidget(wrapStudio(env.vm));
          await tester.pump();
          await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
          await tester.pump();

          disposeRead.complete({
            'thumbsDir': '',
            'theme': 'auto',
            'privacy': true,
            'canPin': true,
          });
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );

    testWidgets(
      'preserves home privacy toggle semantics and keeps regular data sync from overwriting desktop privacy',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          var nativePrivacy = false;
          final syncCalls = <_RecordedSyncCall>[];

          setNativeHandler((call) async {
            if (call.method == 'getWidgetState') {
              return {
                'thumbsDir': '',
                'theme': 'auto',
                'privacy': nativePrivacy,
                'canPin': true,
              };
            }
            if (call.method == 'syncHomeWidgets') {
              final args = Map<String, dynamic>.from(call.arguments as Map);
              final syncPrivacy = args['syncPrivacy'] as bool;
              final privacy = args['privacy'] as bool;
              if (syncPrivacy) nativePrivacy = privacy;
              syncCalls.add(
                _RecordedSyncCall(
                  theme: args['theme'] as String,
                  privacy: privacy,
                  syncPrivacy: syncPrivacy,
                ),
              );
              return true;
            }
            return null;
          });

          final env = await createVm();
          // Home privacy toggle pushes privacy=true to desktop.
          env.vm.togglePrivacy();
          await tester.pump();
          expect(env.vm.privacyMode, isTrue);
          expect(nativePrivacy, isTrue);
          expect(syncCalls.last.syncPrivacy, isTrue);
          expect(syncCalls.last.privacy, isTrue);

          // User toggles desktop widget back to plaintext (false).
          nativePrivacy = false;

          // Opening WidgetStudioPage reflects desktop's false, but must NOT
          // cancel the home page's enabled privacyMode.
          await tester.pumpWidget(wrapStudio(env.vm));
          await tester.pumpAndSettle();
          expect(find.text('¥1,000.0'), findsOneWidget);
          expect(
            tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
            isFalse,
          );
          expect(env.vm.privacyMode, isTrue);

          // Regular data sync and theme/pool updates must not write desktop privacy.
          syncCalls.clear();
          await env.vm.saveItem(
            AssetItem(
              id: 'it_2',
              name: '键盘',
              brand: 'HHKB',
              category: '数码',
              price: 1500,
              purchaseDate: formatTodayIso(),
              status: ItemStatus.active,
              room: '书房',
              container: '桌面',
            ),
          );
          await env.vm.updateWidgetPreferences(
            env.vm.widgetPreferences.copyWith(theme: 'dark'),
          );
          await tester.pumpAndSettle();

          expect(syncCalls, isNotEmpty);
          expect(syncCalls.every((c) => !c.syncPrivacy), isTrue);
          expect(nativePrivacy, isFalse);
          expect(env.vm.privacyMode, isTrue);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );

    test(
      'delayed syncPrivacy callback merges privacy without overwriting newer theme or poolMode',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          final privacyCallStarted = Completer<void>();
          final privacySyncCompleter = Completer<bool>();
          final syncCalls = <_RecordedSyncCall>[];

          setNativeHandler((call) async {
            if (call.method == 'getWidgetState') {
              return {'thumbsDir': '', 'theme': 'dark', 'canPin': true};
            }
            if (call.method == 'syncHomeWidgets') {
              final args = Map<String, dynamic>.from(call.arguments as Map);
              final syncPrivacy = args['syncPrivacy'] as bool;
              syncCalls.add(
                _RecordedSyncCall(
                  theme: args['theme'] as String,
                  privacy: args['privacy'] as bool,
                  syncPrivacy: syncPrivacy,
                ),
              );
              if (syncPrivacy) {
                if (!privacyCallStarted.isCompleted) {
                  privacyCallStarted.complete();
                }
                return privacySyncCompleter.future;
              }
              return true;
            }
            return null;
          });

          final env = await createVm(
            widgetPrefs: const WidgetPreferences(defaultPrivacy: false),
          );
          final updatedTheme = env.vm.widgetPreferences.theme == 'dark'
              ? 'frost'
              : 'dark';
          final updatedPoolMode = env.vm.widgetPreferences.poolMode == 'recent'
              ? 'all'
              : 'recent';

          final privacyFuture = env.vm.setWidgetPrivacy(true);
          await privacyCallStarted.future;

          // While syncPrivacy=true waits on the native queue, user changes theme and pool.
          final styleSaved = await env.vm.updateWidgetPreferences(
            env.vm.widgetPreferences.copyWith(
              theme: updatedTheme,
              poolMode: updatedPoolMode,
            ),
          );
          expect(styleSaved, isTrue);
          expect(env.vm.widgetPreferences.theme, updatedTheme);
          expect(env.vm.widgetPreferences.poolMode, updatedPoolMode);
          expect(env.vm.widgetPreferences.defaultPrivacy, isFalse);

          // Native privacy write completes after the theme/pool update.
          privacySyncCompleter.complete(true);
          expect(await privacyFuture, isTrue);

          expect(env.vm.widgetPreferences.defaultPrivacy, isTrue);
          expect(env.vm.widgetPreferences.theme, updatedTheme);
          expect(env.vm.widgetPreferences.poolMode, updatedPoolMode);
          expect(env.storage.persistedWidgetPreferences.defaultPrivacy, isTrue);
          expect(env.storage.persistedWidgetPreferences.theme, updatedTheme);
          expect(
            env.storage.persistedWidgetPreferences.poolMode,
            updatedPoolMode,
          );
          expect(syncCalls.length, 2);
          expect(syncCalls.first.syncPrivacy, isTrue);
          expect(syncCalls.last.syncPrivacy, isFalse);
          expect(syncCalls.last.theme, updatedTheme);
          env.vm.dispose();
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );

    test(
      'readNativeWidgetState preserves thumbsDir when privacy is omitted and recovers once confirmed',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          var privacyConfirmed = false;
          setNativeHandler((call) async {
            if (call.method == 'getWidgetState') {
              return <String, Object>{
                'thumbsDir': '/tmp/widget_thumbs',
                'theme': 'dark',
                'canPin': true,
                if (privacyConfirmed) 'privacy': false,
              };
            }
            return null;
          });

          final env = await createVm(
            widgetPrefs: const WidgetPreferences(defaultPrivacy: true),
          );

          final unconfirmed = await env.vm.readNativeWidgetState();
          expect(unconfirmed.available, isTrue);
          expect(unconfirmed.thumbsDir, '/tmp/widget_thumbs');
          expect(unconfirmed.privacyAuthoritative, isFalse);
          expect(unconfirmed.knownPrivacy, isNull);
          expect(env.vm.widgetPreferences.defaultPrivacy, isTrue);
          expect(env.storage.persistedWidgetPreferences.defaultPrivacy, isTrue);

          privacyConfirmed = true;
          final recovered = await env.vm.readNativeWidgetState();
          expect(recovered.available, isTrue);
          expect(recovered.thumbsDir, '/tmp/widget_thumbs');
          expect(recovered.privacyAuthoritative, isTrue);
          expect(recovered.knownPrivacy, isFalse);
          expect(env.vm.widgetPreferences.defaultPrivacy, isFalse);
          expect(
            env.storage.persistedWidgetPreferences.defaultPrivacy,
            isFalse,
          );
          env.vm.dispose();
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  });
}
