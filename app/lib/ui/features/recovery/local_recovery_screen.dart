import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../data/services/file_export.dart';
import '../../../data/services/local_storage.dart';
import '../../../data/services/native_bridge.dart';
import '../../core/theme.dart';

typedef RecoveryFileSaver =
    Future<String> Function({
      required Uint8List bytes,
      required String fileName,
      required String mimeType,
    });

/// Fail-closed startup recovery screen that preserves local data on corruption.
class LocalRecoveryScreen extends StatefulWidget {
  const LocalRecoveryScreen({
    super.key,
    required this.initialMessage,
    required this.onRetry,
    required this.onBuildBackup,
    this.onSaveFile,
  });

  final String initialMessage;
  final Future<void> Function() onRetry;
  final Future<String> Function() onBuildBackup;
  final RecoveryFileSaver? onSaveFile;

  @override
  State<LocalRecoveryScreen> createState() => _LocalRecoveryScreenState();
}

class _LocalRecoveryScreenState extends State<LocalRecoveryScreen> {
  late String _message = widget.initialMessage;
  String? _notice;
  bool _isError = false, _busy = false;

  void _setFeedback(String text, {bool error = true, String? message}) {
    if (!mounted) return;
    setState(() {
      if (message != null) _message = message;
      _notice = text;
      _isError = error;
    });
  }

  Future<void> _retry() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      await widget.onRetry();
    } on LocalStorageRecoveryException catch (e) {
      _setFeedback('仍无法读取，请先导出记录。', message: e.userMessage);
    } catch (_) {
      _setFeedback('重试未成功，原有本机记录保持不变。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _export() async {
    if (_busy) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ctx.g.surface,
        title: const Text('确认导出本机原始记录'),
        content: SingleChildScrollView(
          child: Text(
            '文件会以明文保存在「下载」目录或你选择的位置，包含物品、心愿和待同步的修改。请妥善保管，避免公开分享。\n\n'
            '文件不包含服务器地址、访问令牌或图片文件。',
            style: TextStyle(color: ctx.g.inkSecondary, height: 1.5),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认导出'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      final rawJson = await widget.onBuildBackup();
      final t = DateTime.now();
      String p(int n) => n.toString().padLeft(2, '0');
      final file =
          'duwu_local_recovery_${t.year}${p(t.month)}${p(t.day)}_${p(t.hour)}${p(t.minute)}${p(t.second)}.json';
      final save =
          widget.onSaveFile ?? NativeBridgeService.instance.saveFileToDownloads;
      final loc = await save(
        bytes: Uint8List.fromList(utf8.encode(rawJson)),
        fileName: file,
        mimeType: 'application/json',
      );
      if (loc.trim().isEmpty) throw const FormatException();
      _setFeedback('已导出本机原始记录，保存在$loc', error: false);
    } on ExportCancelled {
      _setFeedback('已取消导出，本机记录保持不变。', error: false);
    } on LocalStorageRecoveryException catch (e) {
      _setFeedback(e.userMessage);
    } on UnsupportedError {
      _setFeedback('当前设备暂不支持直接导出。');
    } catch (_) {
      _setFeedback('导出失败，请检查可用空间或换个位置重试。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final g = context.g;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: g.surface,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: g.hairline),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: g.surfaceSubtle,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(Icons.shield_outlined, color: g.ochre),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        '本机记录暂无法读取',
                        style: TextStyle(
                          color: g.ink,
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '$_message\n同步已暂停，本机记录仍保留。请先导出记录，暂时不要卸载应用。',
                        style: TextStyle(color: g.inkSecondary, height: 1.55),
                      ),
                      if (_notice != null) ...[
                        const SizedBox(height: 14),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: g.surfaceSubtle,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: g.hairline),
                          ),
                          child: Text(
                            _notice!,
                            style: TextStyle(
                              color: _isError ? g.crimson : g.sage,
                              fontSize: 13,
                              height: 1.45,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 20),
                      FilledButton(
                        onPressed: _busy ? null : _retry,
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(46),
                        ),
                        child: _busy
                            ? SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: g.actionFg,
                                ),
                              )
                            : const Text('重试'),
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton(
                        onPressed: _busy ? null : _export,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: g.ink,
                          side: BorderSide(color: g.hairline),
                          minimumSize: const Size.fromHeight(44),
                        ),
                        child: const Text('导出本机记录'),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '文件用于排查和恢复，不会更改本机记录。',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: g.inkTertiary, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
