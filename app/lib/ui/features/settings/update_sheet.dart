import 'package:flutter/material.dart';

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
    backgroundColor: context.g.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
    ),
    builder: (_) => _UpdateSheetBody(info: info, service: updateService),
  );
}

class _UpdateSheetBody extends StatefulWidget {
  const _UpdateSheetBody({
    required this.info,
    required this.service,
  });

  final AppUpdateInfo info;
  final UpdateService service;

  @override
  State<_UpdateSheetBody> createState() => _UpdateSheetBodyState();
}

class _UpdateSheetBodyState extends State<_UpdateSheetBody> {
  bool _downloading = false;
  int _received = 0;
  int _total = 0;
  String? _readyApkPath;
  String? _hintMsg;

  Future<void> _startUpdate() async {
    if (_readyApkPath != null) {
      await _triggerInstall(_readyApkPath!);
      return;
    }

    setState(() {
      _downloading = true;
      _hintMsg = null;
      _received = 0;
      _total = widget.info.asset.size;
    });

    try {
      final path = await widget.service.downloadApk(
        widget.info.asset,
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
      });
      await _triggerInstall(path);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _hintMsg = '下载中断，请重试（$e）';
      });
    }
  }

  Future<void> _triggerInstall(String path) async {
    final status = await widget.service.installApk(path);
    if (!mounted) return;
    if (status == 'NEED_PERMISSION') {
      setState(() {
        _hintMsg = '请在系统设置中开启「允许安装此来源应用」，返回后将自动弹出安装。';
      });
    } else if (status == 'LAUNCHED') {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    final pct = (_total > 0) ? (_received / _total).clamp(0.0, 1.0) : 0.0;
    final recMb = (_received / (1024 * 1024)).toStringAsFixed(1);
    final totMb = (_total / (1024 * 1024)).toStringAsFixed(1);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 0, 22, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SheetHandle(),
            const SizedBox(height: 10),
            Row(
              children: [
                Text(
                  '发现新版本 v${widget.info.version}',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    color: c.ink,
                  ),
                ),
                const Spacer(),
                if (widget.info.formattedSize.isNotEmpty)
                  Text(
                    widget.info.formattedSize,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: c.inkTertiary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
              ],
            ),
            if (widget.info.notes.isNotEmpty) ...[
              const SizedBox(height: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 160),
                child: SingleChildScrollView(
                  child: Text(
                    widget.info.notes,
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.55,
                      color: c.inkSecondary,
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 20),

            if (_downloading) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '正在下载安装包...',
                    style: TextStyle(fontSize: 12.5, color: c.inkSecondary),
                  ),
                  Text(
                    _total > 0
                        ? '$recMb / $totMb MB · ${(pct * 100).round()}%'
                        : '$recMb MB',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: c.ink,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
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
                    style: TextStyle(fontSize: 12.5, color: c.ochre),
                  ),
                ),
              ],
              Row(
                children: [
                  TextButton(
                    onPressed: () async {
                      await widget.service.skipVersion(widget.info.version);
                      if (context.mounted) Navigator.pop(context);
                    },
                    child: Text('跳过此版',
                        style: TextStyle(fontSize: 13, color: c.inkTertiary)),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text('稍后',
                        style: TextStyle(fontSize: 13, color: c.inkSecondary)),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SizedBox(
                      height: 44,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: c.actionBg,
                          foregroundColor: c.actionFg,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(13),
                          ),
                        ),
                        onPressed: _startUpdate,
                        child: Text(_readyApkPath != null ? '立即安装' : '立即更新'),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
