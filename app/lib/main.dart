import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'data/repositories/guiwu_repository.dart';
import 'data/services/api_client.dart';
import 'data/services/local_storage.dart';
import 'ui/core/theme.dart';
import 'ui/features/app_view_model.dart';
import 'ui/features/shell/home_shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final repo = GuiwuRepository(
    storage: LocalStorageService(),
    apiClient: ApiClient(),
  );
  final vm = AppViewModel(repository: repo);
  await vm.init();

  runApp(GuiwuApp(vm: vm));
}

class GuiwuApp extends StatelessWidget {
  const GuiwuApp({super.key, required this.vm});

  final AppViewModel vm;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: vm,
      builder: (context, _) {
        final isDark = vm.darkMode;
        SystemChrome.setSystemUIOverlayStyle(
          isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
        );
        return MaterialApp(
          title: '归物',
          debugShowCheckedModeBanner: false,
          theme: GuiwuTheme.build(false),
          darkTheme: GuiwuTheme.build(true),
          themeMode: isDark ? ThemeMode.dark : ThemeMode.light,
          home: HomeShell(vm: vm),
        );
      },
    );
  }
}
