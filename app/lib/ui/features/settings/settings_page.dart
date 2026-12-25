import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../data/services/api_client.dart';
import '../../../data/services/native_bridge.dart';
import '../../../data/services/update_service.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../app_view_model.dart';
import '../items/hidden_items_page.dart';
import '../items/order_import_page.dart';
import '../share/share_poster_page.dart';
import 'update_sheet.dart';
import 'widget_studio_page.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.vm});

  final AppViewModel vm;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final TextEditingController _urlCtrl;
  late final TextEditingController _tokenCtrl;
  final _geminiKeyCtrl = TextEditingController();
  final _updateService = UpdateService();

  String? _statusMsg;
  bool _isError = false;
  bool _testing = false;

  AiConfigStatus _aiStatus = const AiConfigStatus();
  String _selectedImageModel = 'gemini-nano-banana-3';
  bool _savingAi = false;
  String? _aiMsg;
  bool _aiError = false;

  bool _checkingUpdate = false;
  bool _exportingBackup = false;
  bool _cleaningUploads = false;
  String _currentVersion = kFallbackAppVersion;

  static const _imageModelOptions = [
    ('gemini-nano-banana-3', 'Nano Banana 3（推荐 · 最高精度）'),
    ('gemini-nano-banana-2.1', 'Nano Banana 2.1（高效通用）'),
    ('gemini-3.1-flash-lite-image', 'Nano Banana 2 Lite（极速轻量）'),
  ];

  @override
  void initState() {
    super.initState();
    final initialUrl = widget.vm.serverConfig.baseUrl.isEmpty
        ? kDefaultUpdateServer
        : widget.vm.serverConfig.baseUrl;
    _urlCtrl = TextEditingController(text: initialUrl);
    _tokenCtrl = TextEditingController(text: widget.vm.serverConfig.apiToken);
    _loadMetaAndAi();
  }

  Future<void> _loadMetaAndAi() async {
    final meta = await _updateService.getAppMeta();
    if (mounted) {
      setState(() => _currentVersion = meta.version);
    }
    if (widget.vm.serverConfig.isConfigured) {
      try {
        final ai = await widget.vm.getAiConfig();
        if (mounted) {
          setState(() {
            _aiStatus = ai;
            if (_imageModelOptions.any((e) => e.$1 == ai.imageModel)) {
              _selectedImageModel = ai.imageModel;
            }
          });
        }
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _tokenCtrl.dispose();
    _geminiKeyCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveAndTest() async {
    final url = _urlCtrl.text.trim();
    final token = _tokenCtrl.text.trim();
    if (url.isEmpty || token.isEmpty) {
      setState(() {
        _isError = true;
        _statusMsg = '请同时填写服务器地址与 API Token';
      });
      return;
    }

    setState(() {
      _testing = true;
      _statusMsg = null;
      _isError = false;
    });
    final cfg = ServerConfig(baseUrl: url, apiToken: token);
    try {
      await widget.vm.verifyAndBindServer(cfg);
      await _loadMetaAndAi();
      if (mounted) {
        setState(() {
          _isError = false;
          _statusMsg =
              '已连上个人服务器并完成同步（当前库内 ${widget.vm.allItems.length} 件物品）';
        });
      }
    } catch (e) {
      final msg = e.toString();
      if (mounted) {
        setState(() {
          _isError = true;
          _statusMsg = msg.contains('401')
              ? '鉴权失败（401）：API Token 不正确'
              : '连接失败：$msg';
        });
      }
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _smartPasteAndConnect() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = data?.text?.trim() ?? '';
    if (raw.isEmpty) {
      setState(() {
        _isError = true;
        _statusMsg = '剪贴板为空，请先复制 Token 或连接口令';
      });
      return;
    }

    if (raw.startsWith('http://') || raw.startsWith('https://')) {
      final parts = raw.split('#');
      setState(() {
        _urlCtrl.text = parts.first.trim();
        if (parts.length > 1 && parts[1].trim().isNotEmpty) {
          _tokenCtrl.text = parts[1].trim();
        }
      });
    } else {
      setState(() => _tokenCtrl.text = raw);
    }

    if (_urlCtrl.text.trim().isNotEmpty && _tokenCtrl.text.trim().isNotEmpty) {
      await _saveAndTest();
    }
  }

  Future<void> _pasteGeminiKey() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = data?.text?.trim() ?? '';
    if (raw.isNotEmpty) {
      setState(() => _geminiKeyCtrl.text = raw);
    }
  }

  Future<void> _saveAiConfig() async {
    setState(() {
      _savingAi = true;
      _aiMsg = null;
      _aiError = false;
    });
    try {
      final updated = await widget.vm.saveAiConfig(
        apiKey: _geminiKeyCtrl.text.trim().isEmpty
            ? null
            : _geminiKeyCtrl.text.trim(),
        imageModel: _selectedImageModel,
      );
      if (mounted) {
        _geminiKeyCtrl.clear();
        setState(() {
          _aiStatus = updated;
          _aiError = false;
          _aiMsg = updated.configured
              ? '已保存至个人服务器（${updated.maskedKey}），拍照识物与手绘已就绪'
              : '模型偏好已保存，请填入 Gemini API Key 启用';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _aiError = true;
          _aiMsg = '保存失败：$e';
        });
      }
    } finally {
      if (mounted) setState(() => _savingAi = false);
    }
  }

  Future<void> _manualCheckUpdate() async {
    if (_checkingUpdate) return;
    setState(() => _checkingUpdate = true);
    try {
      final update = await _updateService.checkForUpdate(
        configuredServerUrl: widget.vm.serverConfig.baseUrl,
        ignoreSkipped: true,
      );
      if (!mounted) return;
      if (update == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('当前已是最新版本 v$_currentVersion')),
        );
      } else {
        await showAppUpdateSheet(
          context,
          info: update,
          updateService: _updateService,
        );
      }
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
    }
  }

  Future<void> _openImportJsonDialog() async {
    final c = context.g;
    final ctrl = TextEditingController();
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    final clipText = clip?.text?.trim() ?? '';
    if (clipText.startsWith('{') && clipText.contains('"items"')) {
      ctrl.text = clipText;
    }

    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: c.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          0,
          20,
          MediaQuery.of(ctx).viewInsets.bottom + 20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetHandle(),
            Text(
              '导入 JSON 备份',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: c.ink),
            ),
            const SizedBox(height: 6),
            Text(
              '粘贴此前导出的全量 JSON 快照，导入后会同步更新到本地与已绑定的服务器。',
              style: TextStyle(fontSize: 12, color: c.inkTertiary),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              maxLines: 6,
              style: TextStyle(fontSize: 12.5, color: c.ink),
              decoration: InputDecoration(
                hintText: '{"items": [...], "wishes": [...]}',
                filled: true,
                fillColor: c.surfaceSubtle,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 44,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: c.actionBg,
                  foregroundColor: c.actionFg,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: () async {
                  final raw = ctrl.text.trim();
                  if (raw.isEmpty) return;
                  try {
                    await widget.vm.importBackupJson(raw);
                    if (ctx.mounted) Navigator.pop(ctx);
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            '导入成功（当前库内 ${widget.vm.allItems.length} 件物品）',
                          ),
                        ),
                      );
                    }
                  } catch (e) {
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('JSON 格式不正确或导入失败：$e')),
                      );
                    }
                  }
                },
                child: const Text('确认导入恢复'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _downloadZipBackup() async {
    if (_exportingBackup) return;
    setState(() => _exportingBackup = true);
    try {
      final bytes = await widget.vm.downloadBackupZip();
      final name = 'duwu-backup-${formatTodayIso()}.zip';
      final loc = await NativeBridgeService.instance.saveFileToDownloads(
        bytes: bytes,
        fileName: name,
        mimeType: 'application/zip',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('完整 ZIP 备份（含图片）已保存到 $loc')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('导出 ZIP 失败：$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _exportingBackup = false);
    }
  }

  Future<void> _downloadCsvExport() async {
    if (_exportingBackup) return;
    setState(() => _exportingBackup = true);
    try {
      final bytes = await widget.vm.downloadExportCsv();
      final name = 'duwu-items-${formatTodayIso()}.csv';
      final loc = await NativeBridgeService.instance.saveFileToDownloads(
        bytes: bytes,
        fileName: name,
        mimeType: 'text/csv',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('CSV 表格已保存到 $loc')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('导出 CSV 失败：$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _exportingBackup = false);
    }
  }

  Future<void> _cleanupOrphanUploads() async {
    if (_cleaningUploads) return;
    final c = context.g;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.surface,
        title: const Text('清理服务器孤儿图片', style: TextStyle(fontSize: 16)),
        content: Text(
          '将扫描服务器 uploads/ 目录，删除未被任何物品封面、凭证或心愿单引用的冗余图片。',
          style: TextStyle(fontSize: 13.5, color: c.inkSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('取消', style: TextStyle(color: c.inkSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('开始清理', style: TextStyle(color: c.ink, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _cleaningUploads = true);
    try {
      final res = await widget.vm.cleanupOrphanUploads();
      final kb = (res.freedBytes / 1024).round();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '已清理 ${res.deletedCount} 个孤儿图片（释放 ${kb}KB，保留 ${res.remainingCount} 张）',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('清理失败：$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _cleaningUploads = false);
    }
  }

  Future<void> _confirmClearLocalData() async {
    final c = context.g;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.surface,
        title: const Text('确认清空本地缓存？', style: TextStyle(fontSize: 16)),
        content: Text(
          widget.vm.pendingSyncCount > 0
              ? '当前还有 ${widget.vm.pendingSyncCount} 条尚未同步到服务器的离线变更，清空后这些本地记录将丢失。'
              : '仅清除手机本地缓存，不会删除自托管服务器上的数据；下拉刷新可重新拉取。',
          style: TextStyle(fontSize: 13.5, color: c.inkSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('取消', style: TextStyle(color: c.inkSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('确认清空',
                style: TextStyle(color: c.crimson, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await widget.vm.clearLocalData();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已清空本地缓存')),
      );
    }
  }

  Future<void> _addCustomCategoryDialog() async {
    final c = context.g;
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.surface,
        title: const Text('新增自定义分类', style: TextStyle(fontSize: 16)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(
            hintText: '如：乐器 / 运动 / 书籍 / 厨具',
            filled: true,
            fillColor: c.surfaceSubtle,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('取消', style: TextStyle(color: c.inkSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: Text('添加', style: TextStyle(color: c.ink, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
    if (name != null && name.isNotEmpty) {
      await widget.vm.addCustomCategory(name);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    final vm = widget.vm;

    return ListenableBuilder(
      listenable: vm,
      builder: (context, _) {
        final reminders = vm.reminderSettings;
        return Scaffold(
          backgroundColor: c.canvas,
          appBar: AppBar(
            backgroundColor: c.canvas,
            title: const Text(
              '自托管与数据',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
            ),
            centerTitle: true,
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 44),
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '个人服务器同步（Go + SQLite）',
                    style: TextStyle(fontSize: 12.5, color: c.inkTertiary),
                  ),
                  Text(
                    vm.serverConfig.isConfigured
                        ? (vm.pendingSyncCount > 0
                            ? '待同步 ${vm.pendingSyncCount} 条'
                            : '已绑定')
                        : '未绑定',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: vm.serverConfig.isConfigured && vm.pendingSyncCount == 0
                          ? c.sage
                          : c.ochre,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              HairlineCard(
                radius: 18,
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _urlCtrl,
                      decoration: InputDecoration(
                        labelText: '服务器地址',
                        hintText: 'https://duwu.jaxrene.dev',
                        filled: true,
                        fillColor: c.surfaceSubtle,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _tokenCtrl,
                      obscureText: true,
                      decoration: InputDecoration(
                        labelText: 'API Token (DUWU_API_TOKEN)',
                        filled: true,
                        fillColor: c.surfaceSubtle,
                        suffixIcon: IconButton(
                          icon: Icon(Icons.content_paste_rounded,
                              size: 18, color: c.inkSecondary),
                          tooltip: '从剪贴板一键粘贴并绑定',
                          onPressed: _smartPasteAndConnect,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: SizedBox(
                            height: 44,
                            child: FilledButton.tonal(
                              style: FilledButton.styleFrom(
                                backgroundColor: c.surfaceSubtle,
                                foregroundColor: c.ink,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              onPressed: _testing ? null : _smartPasteAndConnect,
                              child: const Text('粘贴剪贴板一键绑定'),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: SizedBox(
                            height: 44,
                            child: FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: c.actionBg,
                                foregroundColor: c.actionFg,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              onPressed: _testing ? null : _saveAndTest,
                              child: Text(_testing ? '正在校验...' : '保存并同步'),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (vm.serverConfig.isConfigured) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '电脑端可直接访问 ${vm.serverConfig.normalizedBaseUrl} 打开内置 Web 控制台',
                              style: TextStyle(fontSize: 11.5, color: c.inkTertiary),
                            ),
                          ),
                          TextButton(
                            onPressed: () {
                              Clipboard.setData(ClipboardData(
                                  text: vm.serverConfig.normalizedBaseUrl));
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('已复制 Web 控制台地址')),
                              );
                            },
                            child: Text('复制地址',
                                style: TextStyle(fontSize: 12, color: c.inkSecondary)),
                          ),
                        ],
                      ),
                    ],
                    if (_statusMsg != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        _statusMsg!,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: _isError ? c.crimson : c.sage,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 24),

              // Gemini + Nano Banana AI Config Section
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'AI 识物与手绘贴图（Gemini / Nano Banana）',
                    style: TextStyle(fontSize: 12.5, color: c.inkTertiary),
                  ),
                  Text(
                    _aiStatus.configured ? '已就绪 (${_aiStatus.maskedKey})' : '未配置',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: _aiStatus.configured ? c.sage : c.ochre,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              HairlineCard(
                radius: 18,
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _geminiKeyCtrl,
                      obscureText: true,
                      decoration: InputDecoration(
                        labelText: _aiStatus.configured
                            ? '更换 Gemini API Key（留空保持当前 Key）'
                            : 'Gemini API Key（AIza...）',
                        filled: true,
                        fillColor: c.surfaceSubtle,
                        suffixIcon: IconButton(
                          icon: Icon(Icons.content_paste_rounded,
                              size: 18, color: c.inkSecondary),
                          tooltip: '粘贴剪贴板 Key',
                          onPressed: _pasteGeminiKey,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: c.surfaceSubtle,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: _selectedImageModel,
                          isExpanded: true,
                          dropdownColor: c.surface,
                          style: TextStyle(fontSize: 13.5, color: c.ink),
                          items: _imageModelOptions
                              .map((opt) => DropdownMenuItem(
                                    value: opt.$1,
                                    child: Text(opt.$2),
                                  ))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) setState(() => _selectedImageModel = v);
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 44,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: c.actionBg,
                          foregroundColor: c.actionFg,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: _savingAi ? null : _saveAiConfig,
                        child: Text(_savingAi ? '正在保存...' : '保存 AI 配置到服务器'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '支持拍照识物、订单批量导入、电商口令解析、手绘贴图与闲置出物文案；Key 仅保存在你的个人服务器。',
                      style: TextStyle(fontSize: 11.5, height: 1.45, color: c.inkTertiary),
                    ),
                    if (_aiMsg != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        _aiMsg!,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: _aiError ? c.crimson : c.sage,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 24),

              // Custom Categories
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('自定义物品分类',
                      style: TextStyle(fontSize: 12.5, color: c.inkTertiary)),
                  GestureDetector(
                    onTap: _addCustomCategoryDialog,
                    child: Text(
                      '+ 新增分类',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: c.inkSecondary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              HairlineCard(
                radius: 18,
                padding: const EdgeInsets.all(14),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final builtIn in kItemCategories)
                      Chip(
                        label: Text(builtIn, style: const TextStyle(fontSize: 12.5)),
                        backgroundColor: c.surfaceSubtle,
                        side: BorderSide.none,
                        visualDensity: VisualDensity.compact,
                      ),
                    for (final custom in vm.customCategories)
                      InputChip(
                        label: Text(custom, style: const TextStyle(fontSize: 12.5)),
                        backgroundColor: c.surfaceSubtle,
                        side: BorderSide(color: c.hairline, width: 0.6),
                        visualDensity: VisualDensity.compact,
                        onDeleted: () => vm.removeCustomCategory(custom),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              // Local Reminder Notifications
              Text('本地轻提醒（不打扰，仅关键节点）',
                  style: TextStyle(fontSize: 12.5, color: c.inkTertiary)),
              const SizedBox(height: 8),
              HairlineCard(
                radius: 18,
                child: Column(
                  children: [
                    SwitchListTile.adaptive(
                      title: Text('开启本地通知提醒',
                          style: TextStyle(fontSize: 14, color: c.ink)),
                      subtitle: Text('保修到期前 30/7 天、冷静期满、保养周期到期',
                          style: TextStyle(fontSize: 12, color: c.inkTertiary)),
                      value: reminders.enabled,
                      activeTrackColor: c.actionBg,
                      onChanged: (v) =>
                          vm.updateReminderSettings(reminders.copyWith(enabled: v)),
                    ),
                    if (reminders.enabled) ...[
                      Divider(height: 1, color: c.hairline),
                      SwitchListTile.adaptive(
                        dense: true,
                        title: Text('保修临期提醒',
                            style: TextStyle(fontSize: 13.5, color: c.inkSecondary)),
                        value: reminders.warrantyAlerts,
                        activeTrackColor: c.actionBg,
                        onChanged: (v) => vm.updateReminderSettings(
                          reminders.copyWith(warrantyAlerts: v),
                        ),
                      ),
                      SwitchListTile.adaptive(
                        dense: true,
                        title: Text('心愿冷静期满提醒',
                            style: TextStyle(fontSize: 13.5, color: c.inkSecondary)),
                        value: reminders.wishAlerts,
                        activeTrackColor: c.actionBg,
                        onChanged: (v) => vm.updateReminderSettings(
                          reminders.copyWith(wishAlerts: v),
                        ),
                      ),
                      SwitchListTile.adaptive(
                        dense: true,
                        title: Text('耗材 / 保养周期提醒',
                            style: TextStyle(fontSize: 13.5, color: c.inkSecondary)),
                        value: reminders.maintenanceAlerts,
                        activeTrackColor: c.actionBg,
                        onChanged: (v) => vm.updateReminderSettings(
                          reminders.copyWith(maintenanceAlerts: v),
                        ),
                      ),
                      SpecRow(
                        label: '发送一条测试提醒',
                        value: '测试',
                        onTap: () async {
                          await NativeBridgeService.instance
                              .requestNotificationPermission();
                          await NativeBridgeService.instance
                              .showTestNotification();
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('已发送测试通知')),
                            );
                          }
                        },
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 24),

              Text('版本与更新', style: TextStyle(fontSize: 12.5, color: c.inkTertiary)),
              const SizedBox(height: 8),
              HairlineCard(
                radius: 18,
                child: Column(
                  children: [
                    SpecRow(
                      label: '当前版本',
                      value: 'v$_currentVersion',
                      showDivider: false,
                    ),
                    SpecRow(
                      label: '检查更新（自动加速下载安装）',
                      value: _checkingUpdate ? '正在检查...' : '立即检查',
                      onTap: _manualCheckUpdate,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              Text('数据主权与外观', style: TextStyle(fontSize: 12.5, color: c.inkTertiary)),
              const SizedBox(height: 8),
              HairlineCard(
                radius: 18,
                child: Column(
                  children: [
                    SpecRow(
                      label: '电商链接导入（自动读取剪贴板）',
                      value: '去导入',
                      showDivider: false,
                      onTap: () {
                        Navigator.of(context).push(
                          CupertinoPageRoute(
                            builder: (_) => OrderImportPage(vm: vm),
                          ),
                        );
                      },
                    ),
                    SpecRow(
                      label: '桌面小组件（2×2 静物 · 4×2 日均 · 4×2 心愿）',
                      value: '去配置',
                      onTap: () {
                        Navigator.of(context).push(
                          CupertinoPageRoute(
                            builder: (_) => WidgetStudioPage(vm: vm),
                          ),
                        );
                      },
                    ),
                    SpecRow(
                      label: '生成藏品与年度长图分享（4 套风格）',
                      value: '去生成',
                      onTap: () {
                        Navigator.of(context).push(
                          CupertinoPageRoute(
                            builder: (_) => SharePosterPage(vm: vm),
                          ),
                        );
                      },
                    ),
                    SpecRow(
                      label: '复制全量 JSON 备份',
                      value: '导出',
                      onTap: () {
                        Clipboard.setData(ClipboardData(text: vm.exportBackupJson()));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('已复制全量 JSON 备份到剪贴板')),
                        );
                      },
                    ),
                    SpecRow(
                      label: '从 JSON 备份恢复数据',
                      value: '导入',
                      onTap: _openImportJsonDialog,
                    ),
                    if (vm.serverConfig.isConfigured) ...[
                      SpecRow(
                        label: '下载完整备份包（.zip 含全部图片）',
                        value: _exportingBackup ? '打包中...' : '下载',
                        onTap: _downloadZipBackup,
                      ),
                      SpecRow(
                        label: '导出物品清单表格（.csv）',
                        value: _exportingBackup ? '导出中...' : '下载',
                        onTap: _downloadCsvExport,
                      ),
                      SpecRow(
                        label: '清理服务器未引用孤儿图片',
                        value: _cleaningUploads ? '扫描中...' : '清理',
                        onTap: _cleanupOrphanUploads,
                      ),
                    ],
                    Container(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                      decoration: BoxDecoration(
                        border: Border(top: BorderSide(color: c.hairline, width: 0.6)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '外观模式',
                            style: TextStyle(fontSize: 14, color: c.ink),
                          ),
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(
                              color: c.surfaceSubtle,
                              borderRadius: BorderRadius.circular(11),
                            ),
                            child: Row(
                              children: [
                                for (final opt in [
                                  (ThemeMode.system, '跟随系统'),
                                  (ThemeMode.light, '浅色纸感'),
                                  (ThemeMode.dark, '深色墨黑'),
                                ])
                                  Expanded(
                                    child: GestureDetector(
                                      onTap: () async {
                                        await vm.setThemeMode(opt.$1);
                                        if (mounted) setState(() {});
                                      },
                                      child: AnimatedContainer(
                                        duration: const Duration(milliseconds: 160),
                                        padding: const EdgeInsets.symmetric(vertical: 7),
                                        decoration: BoxDecoration(
                                          color: vm.themeMode == opt.$1
                                              ? c.surface
                                              : Colors.transparent,
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                        alignment: Alignment.center,
                                        child: Text(
                                          opt.$2,
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: vm.themeMode == opt.$1
                                                ? FontWeight.w600
                                                : FontWeight.w400,
                                            color: vm.themeMode == opt.$1
                                                ? c.ink
                                                : c.inkSecondary,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    SpecRow(
                      label: '隐藏物件管理（也可长按首页「渡物」进入）',
                      value: '查看',
                      onTap: () {
                        Navigator.of(context).push(
                          CupertinoPageRoute(
                            builder: (_) => HiddenItemsPage(vm: vm),
                          ),
                        );
                      },
                    ),
                    SpecRow(
                      label: '清空本地缓存数据',
                      value: '清空',
                      valueColor: c.crimson,
                      onTap: _confirmClearLocalData,
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
