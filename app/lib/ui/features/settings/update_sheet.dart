import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../data/services/update_service.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';

Future<void> showAppUpdateSheet(
  BuildContext context, {
  required AppUpdateInfo info,
  required UpdateService updateService,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isDismissible: false,
    enableDrag: false,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: context.g.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
    ),
    builder: (_) => _UpdateSheetBody(info: info, service: updateService),
  );
}

class _UpdateSheetBody extends StatefulWidget {
  const _UpdateSheetBody({required this.info, required this.service});

  final AppUpdateInfo info;
  final UpdateService service;

  @override
  State<_UpdateSheetBody> createState() => _UpdateSheetBodyState();
}

class _UpdateSheetBodyState extends State<_UpdateSheetBody> {
  bool _downloading = false;
  bool _installing = false;
  bool _skipping = false;
  bool _forceRedownload = false;
  int _received = 0;
  int _total = 0;
  String? _readyApkPath;
  String? _hintMsg;

  bool get _busy => _downloading || _installing || _skipping;

  Future<void> _startUpdate() async {
    if (_busy) return;

    if (_readyApkPath != null) {
      await _triggerInstall(_readyApkPath!);
      return;
    }

    final forceRefresh = _forceRedownload;
    setState(() {
      _downloading = true;
      _hintMsg = null;
      _received = 0;
      _total = widget.info.asset.size;
    });

    try {
      final path = await widget.service.downloadApk(
        widget.info.asset,
        forceRefresh: forceRefresh,
        onProgress: (rec, tot) {
          if (mounted) {
            setState(() {
              _received = rec;
              _total = tot;
            });
          }
        },
      );
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _readyApkPath = path;
        _forceRedownload = false;
      });
      await _triggerInstall(path);
    } on UpdateException catch (e) {
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _hintMsg = _downloadErrorMessage(e.code);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _hintMsg = '下载中断，请检查网络后重试。';
      });
    }
  }

  Future<void> _triggerInstall(String path) async {
    if (_installing) return;
    setState(() {
      _installing = true;
      _hintMsg = null;
    });
    try {
      final status = await widget.service.installApk(path);
      if (!mounted) return;
      if (status == 'NEED_PERMISSION') {
        setState(() {
          _installing = false;
          _hintMsg = '请允许来自渡物的安装请求。已授权但未弹出安装页时，可再点「立即安装」。';
        });
      } else if (status == 'LAUNCHED') {
        setState(() => _installing = false);
        Navigator.pop(context);
      } else {
        setState(() {
          _installing = false;
          _hintMsg = '当前环境不支持应用内安装。';
        });
      }
    } on PlatformException catch (e) {
      if (!mounted) return;
      // Only INVALID_APK discards the prepared APK and forces a fresh download.
      final invalidApk = e.code == 'INVALID_APK';
      setState(() {
        _installing = false;
        if (invalidApk) {
          _readyApkPath = null;
          _forceRedownload = true;
        }
        _hintMsg = _installErrorMessage(e.code);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _installing = false;
        _hintMsg = _installErrorMessage('INSTALL_FAILED');
      });
    }
  }

  Future<void> _handleSkip() async {
    if (_busy) return;
    setState(() => _skipping = true);
    try {
      await widget.service.skipVersion(widget.info.version);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _skipping = false;
        _hintMsg = '操作失败，请重试。';
      });
    }
  }

  String _installErrorMessage(String code) {
    switch (code) {
      case 'INVALID_APK':
        return '安装包校验失败，请重新下载。';
      case 'NOT_RESUMED':
        return '安装包已就绪，点「立即安装」继续。';
      case 'INSTALL_IN_PROGRESS':
        return '安装请求正在处理中，请稍后再点「立即安装」。';
      case 'INSTALL_FAILED':
      default:
        return '暂时无法启动安装，请稍后再点「立即安装」。';
    }
  }

  String _downloadErrorMessage(UpdateErrorCode code) {
    switch (code) {
      case UpdateErrorCode.integrityMismatch:
      case UpdateErrorCode.sizeMismatch:
      case UpdateErrorCode.sizeLimitExceeded:
      case UpdateErrorCode.emptyDownload:
      case UpdateErrorCode.truncatedDownload:
      case UpdateErrorCode.invalidMetadata:
      case UpdateErrorCode.invalidFileName:
      case UpdateErrorCode.invalidUrl:
        return '安装包校验失败，请重新下载。';
      case UpdateErrorCode.timeout:
        return '下载超时，请检查网络后重试。';
      case UpdateErrorCode.unsafePath:
        return '本地更新目录不可用，请稍后重试。';
      case UpdateErrorCode.networkError:
      case UpdateErrorCode.httpError:
        return '下载中断，请检查网络后重试。';
    }
  }

  Widget _buildActions(
    DuwuColors c,
    String primaryLabel, {
    required bool stacked,
  }) {
    final secondaryStyle = TextButton.styleFrom(
      minimumSize: const Size(48, 44),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    );
    final skipButton = TextButton(
      style: secondaryStyle,
      onPressed: _busy ? null : _handleSkip,
      child: Text('跳过此版', style: TextStyle(fontSize: 13, color: c.inkTertiary)),
    );
    final laterButton = TextButton(
      style: secondaryStyle,
      onPressed: _busy ? null : () => Navigator.pop(context),
      child: Text('稍后', style: TextStyle(fontSize: 13, color: c.inkSecondary)),
    );
    final primaryButton = FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: c.actionBg,
        foregroundColor: c.actionFg,
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
      ),
      onPressed: _busy ? null : _startUpdate,
      child: Text(primaryLabel, textAlign: TextAlign.center),
    );

    if (stacked) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          primaryButton,
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            runSpacing: 4,
            children: [skipButton, laterButton],
          ),
        ],
      );
    }

    return Row(
      children: [
        skipButton,
        laterButton,
        const SizedBox(width: 8),
        Expanded(child: primaryButton),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    final pct = (_total > 0) ? (_received / _total).clamp(0.0, 1.0) : 0.0;
    final recMb = (_received / (1024 * 1024)).toStringAsFixed(1);
    final totMb = (_total / (1024 * 1024)).toStringAsFixed(1);
    final primaryLabel = _installing
        ? '正在启动安装...'
        : (_readyApkPath != null
              ? '立即安装'
              : (_forceRedownload ? '重新下载' : '立即更新'));
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;

    return SafeArea(
      top: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Leave top breathing room within the safe area while allowing the
          // entire body and actions to scroll on compact or scaled viewports.
          final maxSheetHeight = constraints.maxHeight.isFinite
              ? constraints.maxHeight * 0.9
              : MediaQuery.sizeOf(context).height * 0.85;
          final contentWidth = (constraints.maxWidth - 44).clamp(
            0.0,
            double.infinity,
          );
          final stackActions =
              contentWidth < 300 ||
              textScale >= 1.25 ||
              contentWidth < 310 * textScale;

          return ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxSheetHeight),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 22),
                  child: SheetHandle(),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(22, 10, 22, 22),
                    child: SizedBox(
                      width: double.infinity,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: double.infinity,
                            child: Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 12,
                              runSpacing: 4,
                              children: [
                                Text(
                                  '发现新版本 v${widget.info.version}',
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w600,
                                    color: c.ink,
                                  ),
                                ),
                                if (widget.info.formattedSize.isNotEmpty)
                                  Text(
                                    widget.info.formattedSize,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: c.inkTertiary,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (widget.info.notes.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            Text(
                              widget.info.notes,
                              style: TextStyle(
                                fontSize: 13.5,
                                height: 1.55,
                                color: c.inkSecondary,
                              ),
                            ),
                          ],
                          const SizedBox(height: 20),
                          if (_downloading) ...[
                            SizedBox(
                              width: double.infinity,
                              child: Wrap(
                                alignment: WrapAlignment.spaceBetween,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 12,
                                runSpacing: 4,
                                children: [
                                  Text(
                                    '正在下载安装包...',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: c.inkSecondary,
                                    ),
                                  ),
                                  Text(
                                    _total > 0
                                        ? '$recMb / $totMb MB · ${(pct * 100).round()}%'
                                        : '$recMb MB',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w500,
                                      color: c.ink,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 8),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(2),
                              child: LinearProgressIndicator(
                                value: _total > 0 ? pct : null,
                                minHeight: 3.5,
                                backgroundColor: c.surfaceSubtle,
                                valueColor: AlwaysStoppedAnimation(c.ink),
                              ),
                            ),
                            const SizedBox(height: 8),
                          ] else ...[
                            if (_hintMsg != null) ...[
                              Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: Text(
                                  _hintMsg!,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    height: 1.45,
                                    color: c.ochre,
                                  ),
                                ),
                              ),
                            ],
                            _buildActions(
                              c,
                              primaryLabel,
                              stacked: stackActions,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
