import 'dart:async';
import 'dart:io';

import 'package:duwu_app/data/services/update_service.dart';
import 'package:duwu_app/ui/core/theme.dart';
import 'package:duwu_app/ui/features/settings/update_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeUpdateService extends UpdateService {
  _FakeUpdateService({required this.onDownload, required this.onInstall});

  final Future<String> Function(
    AppReleaseAsset asset,
    void Function(int received, int total) onProgress,
    bool forceRefresh,
  )
  onDownload;
  final Future<String> Function(String filePath) onInstall;

  @override
  Future<String> downloadApk(
    AppReleaseAsset asset, {
    required void Function(int received, int total) onProgress,
    bool forceRefresh = false,
  }) => onDownload(asset, onProgress, forceRefresh);

  @override
  Future<String> installApk(String filePath) => onInstall(filePath);
}

const _sampleInfo = AppUpdateInfo(
  version: '0.8.7',
  tagName: 'v0.8.7',
  title: '渡物 v0.8.7',
  notes: '优化升级体验',
  asset: AppReleaseAsset(
    name: 'duwu-v0.8.7-arm64-v8a.apk',
    size: 1024 * 1024,
    downloadUrl:
        'https://github.com/$kOfficialGitHubRepo/releases/download/v0.8.7/duwu-v0.8.7-arm64-v8a.apk',
  ),
);

Future<void> _openUpdateSheet(
  WidgetTester tester,
  UpdateService service, {
  String keyLabel = 'sheet',
  AppUpdateInfo info = _sampleInfo,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      key: ValueKey<String>(keyLabel),
      theme: DuwuTheme.build(false),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => showAppUpdateSheet(
                context,
                info: info,
                updateService: service,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('update fits narrow screens with larger system text', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 600);
    tester.platformDispatcher.textScaleFactorTestValue = 1.8;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final service = _FakeUpdateService(
      onDownload: (_, _, _) async => '/cache/updates/demo.apk',
      onInstall: (_) async => 'NEED_PERMISSION',
    );
    await _openUpdateSheet(tester, service);
    expect(tester.takeException(), isNull);

    // Primary CTA occupies its own row above secondary actions on narrow scaled viewports.
    final primaryRect = tester.getRect(
      find.widgetWithText(FilledButton, '立即更新'),
    );
    final skipRect = tester.getRect(find.widgetWithText(TextButton, '跳过此版'));
    final laterRect = tester.getRect(find.widgetWithText(TextButton, '稍后'));
    expect(primaryRect.left, greaterThanOrEqualTo(0));
    expect(primaryRect.right, lessThanOrEqualTo(320));
    expect(primaryRect.bottom, lessThanOrEqualTo(skipRect.top));
    expect(primaryRect.bottom, lessThanOrEqualTo(laterRect.top));
    expect((skipRect.center.dy - laterRect.center.dy).abs(), lessThan(2.0));

    await tester.ensureVisible(find.text('立即更新'));
    await tester.tap(find.text('立即更新'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('立即安装'), findsOneWidget);
    expect(find.text('请允许来自渡物的安装请求。已授权但未弹出安装页时，可再点「立即安装」。'), findsOneWidget);
  });

  testWidgets(
    'scrolls long notes and fits download progress on narrow scaled screens',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 600);
      tester.platformDispatcher.textScaleFactorTestValue = 1.8;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final downloadGate = Completer<String>();
      void Function(int received, int total)? reportProgress;
      final service = _FakeUpdateService(
        onDownload: (asset, onProgress, forceRefresh) {
          reportProgress = onProgress;
          return downloadGate.future;
        },
        onInstall: (_) async => 'NEED_PERMISSION',
      );
      final longNotesInfo = AppUpdateInfo(
        version: _sampleInfo.version,
        tagName: _sampleInfo.tagName,
        title: _sampleInfo.title,
        notes: List<String>.filled(
          10,
          '本次更新优化升级弹窗在大字号与窄屏下的排版与滚动体验。',
        ).join('\n'),
        asset: _sampleInfo.asset,
      );

      await _openUpdateSheet(tester, service, info: longNotesInfo);
      expect(tester.takeException(), isNull);

      await tester.ensureVisible(find.text('立即更新'));
      await tester.tap(find.text('立即更新'));
      await tester.pump();

      reportProgress?.call(512 * 1024, 1024 * 1024);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('正在下载安装包...'), findsOneWidget);
      expect(find.text('0.5 / 1.0 MB · 50%'), findsOneWidget);

      downloadGate.complete('/cache/updates/demo.apk');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.ensureVisible(find.text('立即安装'));
      expect(find.text('立即安装'), findsOneWidget);
      await tester.ensureVisible(find.text('跳过此版'));
      expect(find.text('跳过此版'), findsOneWidget);
      await tester.ensureVisible(find.text('稍后'));
      await tester.tap(find.text('稍后'));
      await tester.pumpAndSettle();
      expect(find.text('发现新版本 v0.8.7'), findsNothing);
    },
  );

  testWidgets('keeps compact single-row action layout on normal screens', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    tester.platformDispatcher.textScaleFactorTestValue = 1.0;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final service = _FakeUpdateService(
      onDownload: (_, _, _) async => '/cache/updates/demo.apk',
      onInstall: (_) async => 'LAUNCHED',
    );
    await _openUpdateSheet(tester, service);
    expect(tester.takeException(), isNull);

    final primaryRect = tester.getRect(
      find.widgetWithText(FilledButton, '立即更新'),
    );
    final skipRect = tester.getRect(find.widgetWithText(TextButton, '跳过此版'));
    final laterRect = tester.getRect(find.widgetWithText(TextButton, '稍后'));
    expect((primaryRect.center.dy - skipRect.center.dy).abs(), lessThan(2.0));
    expect((primaryRect.center.dy - laterRect.center.dy).abs(), lessThan(2.0));
    expect(skipRect.right, lessThanOrEqualTo(laterRect.left + 0.1));
    expect(laterRect.right, lessThan(primaryRect.left));
  });

  testWidgets(
    'hides raw exception and local path on download error and allows retry',
    (tester) async {
      var downloadCalls = 0;
      var installCalls = 0;
      final service = _FakeUpdateService(
        onDownload: (asset, onProgress, forceRefresh) async {
          downloadCalls++;
          if (downloadCalls == 1) {
            throw const FileSystemException(
              'Socket closed',
              '/data/user/0/com.duwu.app/cache/duwu-v0.8.7-arm64-v8a.apk',
            );
          }
          onProgress(asset.size, asset.size);
          return '/data/user/0/com.duwu.app/cache/duwu-v0.8.7-arm64-v8a.apk';
        },
        onInstall: (_) async {
          installCalls++;
          return 'LAUNCHED';
        },
      );

      await _openUpdateSheet(tester, service);

      await tester.tap(find.text('立即更新'));
      await tester.pumpAndSettle();

      expect(find.text('下载中断，请检查网络后重试。'), findsOneWidget);
      expect(find.textContaining('/data/user/0'), findsNothing);
      expect(find.textContaining('Socket closed'), findsNothing);
      expect(find.textContaining('FileSystemException'), findsNothing);

      // Retry succeeds and launches installer.
      await tester.tap(find.text('立即更新'));
      await tester.pumpAndSettle();
      expect(downloadCalls, 2);
      expect(installCalls, 1);
    },
  );

  testWidgets('clears ready state on INVALID_APK and forces redownload', (
    tester,
  ) async {
    final forceRefreshArgs = <bool>[];
    var installCalls = 0;
    final service = _FakeUpdateService(
      onDownload: (asset, onProgress, forceRefresh) async {
        forceRefreshArgs.add(forceRefresh);
        onProgress(asset.size, asset.size);
        return '/cache/updates/duwu-v0.8.7-arm64-v8a.apk';
      },
      onInstall: (_) async {
        installCalls++;
        if (installCalls == 1) {
          throw PlatformException(
            code: 'INVALID_APK',
            message:
                'Verification failed for /cache/updates/duwu-v0.8.7-arm64-v8a.apk',
          );
        }
        return 'LAUNCHED';
      },
    );

    await _openUpdateSheet(tester, service, keyLabel: 'INVALID_APK');
    await tester.tap(find.text('立即更新'));
    await tester.pumpAndSettle();

    expect(find.text('安装包校验失败，请重新下载。'), findsOneWidget);
    expect(find.textContaining('/cache/updates'), findsNothing);
    expect(find.textContaining('INVALID_APK'), findsNothing);
    expect(find.text('重新下载'), findsOneWidget);

    // Tapping again must re-download with forceRefresh=true rather than reusing stale ready path.
    await tester.tap(find.text('重新下载'));
    await tester.pumpAndSettle();
    expect(forceRefreshArgs, equals(<bool>[false, true]));
    expect(installCalls, 2);
  });

  testWidgets(
    'preserves ready APK for retry on transient install errors without redownload',
    (tester) async {
      const apkPath = '/cache/updates/duwu-v0.8.7-arm64-v8a.apk';
      const transientMessages = <String, String>{
        'NOT_RESUMED': '安装包已就绪，点「立即安装」继续。',
        'INSTALL_IN_PROGRESS': '安装请求正在处理中，请稍后再点「立即安装」。',
        'INSTALL_FAILED': '暂时无法启动安装，请稍后再点「立即安装」。',
      };

      for (final entry in transientMessages.entries) {
        final errorCode = entry.key;
        final expectedMessage = entry.value;
        var downloadCalls = 0;
        final installedPaths = <String>[];
        final service = _FakeUpdateService(
          onDownload: (asset, onProgress, forceRefresh) async {
            downloadCalls++;
            onProgress(asset.size, asset.size);
            return apkPath;
          },
          onInstall: (path) async {
            installedPaths.add(path);
            if (installedPaths.length == 1) {
              throw PlatformException(
                code: errorCode,
                message: 'Transient failure for $apkPath',
              );
            }
            return 'LAUNCHED';
          },
        );

        await _openUpdateSheet(tester, service, keyLabel: errorCode);
        await tester.tap(find.text('立即更新'));
        await tester.pumpAndSettle();

        expect(find.text(expectedMessage), findsOneWidget);
        expect(find.text('安装包校验失败，请重新下载。'), findsNothing);
        expect(find.textContaining('/cache/updates'), findsNothing);
        expect(find.textContaining(errorCode), findsNothing);
        expect(find.text('立即安装'), findsOneWidget);
        expect(find.text('重新下载'), findsNothing);

        // Retrying uses the same prepared APK without downloading again.
        await tester.tap(find.text('立即安装'));
        await tester.pumpAndSettle();
        expect(downloadCalls, 1);
        expect(installedPaths, equals(<String>[apkPath, apkPath]));
        expect(find.text('发现新版本 v0.8.7'), findsNothing);
      }
    },
  );

  testWidgets(
    'preserves NEED_PERMISSION and prevents duplicate install triggers',
    (tester) async {
      var downloadCalls = 0;
      var installCalls = 0;
      final installGate = Completer<String>();

      final service = _FakeUpdateService(
        onDownload: (asset, onProgress, forceRefresh) async {
          downloadCalls++;
          onProgress(asset.size, asset.size);
          return '/cache/updates/duwu-v0.8.7-arm64-v8a.apk';
        },
        onInstall: (_) {
          installCalls++;
          if (installCalls == 1) {
            return Future<String>.value('NEED_PERMISSION');
          }
          return installGate.future;
        },
      );

      await _openUpdateSheet(tester, service);
      await tester.tap(find.text('立即更新'));
      await tester.pumpAndSettle();

      expect(downloadCalls, 1);
      expect(installCalls, 1);
      expect(find.text('请允许来自渡物的安装请求。已授权但未弹出安装页时，可再点「立即安装」。'), findsOneWidget);
      expect(find.text('立即安装'), findsOneWidget);

      // Tapping "立即安装" twice rapidly while install is in flight triggers only once.
      await tester.tap(find.text('立即安装'));
      await tester.pump();
      expect(find.text('正在启动安装...'), findsOneWidget);
      await tester.tap(find.text('正在启动安装...'));
      await tester.pump();

      expect(downloadCalls, 1);
      expect(installCalls, 2);

      installGate.complete('LAUNCHED');
      await tester.pumpAndSettle();
    },
  );
}
