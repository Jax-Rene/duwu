import 'dart:convert';
import 'dart:typed_data';

import 'package:duwu_app/data/services/file_export.dart';
import 'package:duwu_app/data/services/local_storage.dart';
import 'package:duwu_app/ui/core/theme.dart';
import 'package:duwu_app/ui/features/recovery/local_recovery_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  Widget wrapScreen(Widget child, {required bool dark}) {
    return MaterialApp(
      theme: DuwuTheme.build(false),
      darkTheme: DuwuTheme.build(true),
      themeMode: dark ? ThemeMode.dark : ThemeMode.light,
      home: child,
    );
  }

  group('LocalRecoveryScreen', () {
    testWidgets(
      'renders in light and dark themes, scrolls in tight viewport, and omits destructive reset',
      (tester) async {
        tester.view.physicalSize = const Size(320, 320);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        for (final dark in [false, true]) {
          await tester.pumpWidget(
            wrapScreen(
              LocalRecoveryScreen(
                initialMessage: '本机物品记录格式异常，已暂停启动与同步以保护原有数据。',
                onRetry: () async {},
                onBuildBackup: () async => '{}',
              ),
              dark: dark,
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('本机记录暂无法读取'), findsOneWidget);
          await tester.ensureVisible(find.text('导出本机记录'));
          await tester.pumpAndSettle();
          expect(find.text('重试'), findsOneWidget);
          expect(find.text('导出本机记录'), findsOneWidget);
          expect(find.textContaining('重置'), findsNothing);
          expect(find.textContaining('清空'), findsNothing);
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets('retry calls handler and does not leak raw exception details', (
      tester,
    ) async {
      var retryCount = 0;
      await tester.pumpWidget(
        wrapScreen(
          LocalRecoveryScreen(
            initialMessage: '本机物品记录格式异常，已暂停启动与同步以保护原有数据。',
            onRetry: () async {
              retryCount++;
              throw Exception('LEAKED_INTERNAL_TOKEN_123');
            },
            onBuildBackup: () async => '{}',
          ),
          dark: false,
        ),
      );

      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();

      expect(retryCount, 1);
      expect(find.textContaining('重试未成功'), findsOneWidget);
      expect(find.textContaining('LEAKED_INTERNAL_TOKEN_123'), findsNothing);
    });

    testWidgets(
      'export requires privacy confirmation, writes active raw backup without credentials, and hides save exceptions',
      (tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          'duwu_snapshot_v1': '{"items":[BROKEN',
          'duwu_api_token': 'secret-token-must-not-export',
          'duwu_server_url': 'https://secret.local',
        });
        final storage = LocalStorageService();

        Uint8List? savedBytes;
        String? savedFileName;
        String? savedMimeType;
        var saveCalls = 0;
        var failSave = false;
        var cancelSave = false;

        await tester.pumpWidget(
          wrapScreen(
            LocalRecoveryScreen(
              initialMessage: '本机物品记录格式异常，已暂停启动与同步以保护原有数据。',
              onRetry: () async {},
              onBuildBackup: storage.buildRecoveryBackupJson,
              onSaveFile:
                  ({
                    required bytes,
                    required fileName,
                    required mimeType,
                  }) async {
                    saveCalls++;
                    if (cancelSave) throw const ExportCancelled();
                    if (failSave) throw Exception('RAW_SAVE_FAILURE_SECRET');
                    savedBytes = bytes;
                    savedFileName = fileName;
                    savedMimeType = mimeType;
                    return '下载/$fileName';
                  },
            ),
            dark: true,
          ),
        );

        // Cancel in confirmation dialog must not trigger export.
        await tester.tap(find.text('导出本机记录'));
        await tester.pumpAndSettle();
        expect(find.text('确认导出本机原始记录'), findsOneWidget);
        expect(find.textContaining('明文'), findsOneWidget);
        expect(find.textContaining('不包含服务器地址、访问令牌'), findsOneWidget);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(saveCalls, 0);

        // Confirm triggers export of raw active data only.
        await tester.tap(find.text('导出本机记录'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('确认导出'));
        await tester.pumpAndSettle();

        expect(saveCalls, 1);
        expect(savedMimeType, 'application/json');
        expect(savedFileName, startsWith('duwu_local_recovery_'));
        expect(savedFileName, endsWith('.json'));
        final exportedText = utf8.decode(savedBytes!);
        final backup = jsonDecode(exportedText) as Map<String, dynamic>;
        expect(backup['snapshot']['raw'], '{"items":[BROKEN');
        expect(exportedText, isNot(contains('secret-token-must-not-export')));
        expect(exportedText, isNot(contains('https://secret.local')));
        expect(find.textContaining('已导出本机原始记录'), findsOneWidget);

        cancelSave = true;
        await tester.tap(find.text('导出本机记录'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('确认导出'));
        await tester.pumpAndSettle();
        expect(find.textContaining('已取消导出'), findsOneWidget);
        expect(find.textContaining('已导出本机原始记录'), findsNothing);
        expect(find.textContaining('导出失败'), findsNothing);
        cancelSave = false;

        // Save error must not leak internal exception details.
        failSave = true;
        await tester.tap(find.text('导出本机记录'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('确认导出'));
        await tester.pumpAndSettle();

        expect(find.textContaining('导出失败'), findsOneWidget);
        expect(find.textContaining('RAW_SAVE_FAILURE_SECRET'), findsNothing);
      },
    );
  });
}
