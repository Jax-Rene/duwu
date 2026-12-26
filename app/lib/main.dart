import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'data/repositories/duwu_repository.dart';
import 'data/services/api_client.dart';
import 'data/services/local_storage.dart';
import 'ui/core/theme.dart';
import 'ui/features/app_view_model.dart';
import 'ui/features/recovery/local_recovery_screen.dart';
import 'ui/features/shell/home_shell.dart';

Future<AppViewModel> _initAppViewModel(LocalStorageService storage) async {
  final vm = AppViewModel(
    repository: DuwuRepository(storage: storage, apiClient: ApiClient()),
  );
  await vm.init(awaitServerSync: false);
  return vm;
}

Future<ThemeMode> _loadSafeThemeMode(LocalStorageService storage) async {
  try {
    return switch (await storage.loadThemeMode()) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
  } catch (_) {
    return ThemeMode.system;
  }
}

MaterialApp _buildMaterialApp({
  required ThemeMode themeMode,
  required Widget home,
}) => MaterialApp(
  title: '渡物',
  debugShowCheckedModeBanner: false,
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
  darkTheme: DuwuTheme.build(true),
  themeMode: themeMode,
  builder: (ctx, child) {
    final isDark = Theme.of(ctx).brightness == Brightness.dark;
    SystemChrome.setSystemUIOverlayStyle(
      SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
        statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarDividerColor: Colors.transparent,
        systemNavigationBarIconBrightness: isDark
            ? Brightness.light
            : Brightness.dark,
        systemNavigationBarContrastEnforced: false,
      ),
    );
    return child ?? const SizedBox.shrink();
  },
  home: home,
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

  final storage = LocalStorageService();
  try {
    runApp(DuwuApp(vm: await _initAppViewModel(storage)));
  } on LocalStorageRecoveryException catch (error) {
    runApp(
      _DuwuRecoveryApp(
        storage: storage,
        initialMessage: error.userMessage,
        themeMode: await _loadSafeThemeMode(storage),
      ),
    );
  }
}

class _DuwuRecoveryApp extends StatefulWidget {
  const _DuwuRecoveryApp({
    required this.storage,
    required this.initialMessage,
    required this.themeMode,
  });
  final LocalStorageService storage;
  final String initialMessage;
  final ThemeMode themeMode;

  @override
  State<_DuwuRecoveryApp> createState() => _DuwuRecoveryAppState();
}

class _DuwuRecoveryAppState extends State<_DuwuRecoveryApp> {
  AppViewModel? _vm;

  @override
  Widget build(BuildContext context) => _vm != null
      ? DuwuApp(vm: _vm!)
      : _buildMaterialApp(
          themeMode: widget.themeMode,
          home: LocalRecoveryScreen(
            initialMessage: widget.initialMessage,
            onBuildBackup: widget.storage.buildRecoveryBackupJson,
            onRetry: () async {
              final vm = await _initAppViewModel(widget.storage);
              if (mounted) setState(() => _vm = vm);
            },
          ),
        );
}

class DuwuApp extends StatelessWidget {
  const DuwuApp({super.key, required this.vm});
  final AppViewModel vm;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: vm,
    builder: (context, _) => _buildMaterialApp(
      themeMode: vm.themeMode,
      home: HomeShell(vm: vm),
    ),
  );
}
