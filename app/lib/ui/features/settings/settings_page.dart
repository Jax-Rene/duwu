import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../data/services/api_client.dart';
import '../../../data/services/update_service.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../app_view_model.dart';
import '../items/order_import_page.dart';
import '../share/share_poster_page.dart';
import 'update_sheet.dart';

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

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    final vm = widget.vm;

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
                vm.serverConfig.isConfigured ? '已绑定' : '未绑定',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: vm.serverConfig.isConfigured ? c.sage : c.ochre,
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
                if (_statusMsg != null) ...[
                  const SizedBox(height: 10),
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
                  '识物默认使用 Gemini 4 Hydrogen，手绘贴图支持 Nano Banana 自动降级兜底；Key 仅加密权限保存在你的个人服务器（可在 aistudio.google.com/apikey 获取）。',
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
                  label: '平台订单截图批量导入（京东 / 转转…）',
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
                  label: '生成藏品长图分享（3 套风格）',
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
                  label: '清空本地缓存数据',
                  value: '清空',
                  valueColor: c.crimson,
                  onTap: () async {
                    await vm.clearLocalData();
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('已清空本地缓存')),
                      );
                    }
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
