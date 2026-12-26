import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'data/repositories/duwu_repository.dart';
import 'data/services/api_client.dart';
import 'data/services/local_storage.dart';
import 'ui/core/theme.dart';
import 'ui/features/app_view_model.dart';
import 'ui/features/shell/home_shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

  final repo = DuwuRepository(
    storage: LocalStorageService(),
    apiClient: ApiClient(),
  );
  final vm = AppViewModel(repository: repo);
  await vm.init();

  runApp(DuwuApp(vm: vm));
}

class DuwuApp extends StatelessWidget {
  const DuwuApp({super.key, required this.vm});

  final AppViewModel vm;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: vm,
      builder: (context, _) {
        final mode = vm.themeMode;
        return MaterialApp(
          title: '渡物',
          debugShowCheckedModeBanner: false,
          theme: DuwuTheme.build(false),
          darkTheme: DuwuTheme.build(true),
          themeMode: mode,
          builder: (ctx, child) {
            final isDark = Theme.of(ctx).brightness == Brightness.dark;
            SystemChrome.setSystemUIOverlayStyle(
              SystemUiOverlayStyle(
                statusBarColor: Colors.transparent,
                statusBarIconBrightness:
                    isDark ? Brightness.light : Brightness.dark,
                statusBarBrightness:
                    isDark ? Brightness.dark : Brightness.light,
                systemNavigationBarColor: Colors.transparent,
                systemNavigationBarDividerColor: Colors.transparent,
                systemNavigationBarIconBrightness:
                    isDark ? Brightness.light : Brightness.dark,
                systemNavigationBarContrastEnforced: false,
              ),
            );
            return child ?? const SizedBox.shrink();
          },
          home: HomeShell(vm: vm),
        );
      },
    );
  }
}
