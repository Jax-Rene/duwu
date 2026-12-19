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
        final isDark = vm.darkMode;
        SystemChrome.setSystemUIOverlayStyle(
          isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
        );
        return MaterialApp(
          title: '渡物',
          debugShowCheckedModeBanner: false,
          theme: DuwuTheme.build(false),
          darkTheme: DuwuTheme.build(true),
          themeMode: isDark ? ThemeMode.dark : ThemeMode.light,
          home: HomeShell(vm: vm),
        );
      },
    );
  }
}
