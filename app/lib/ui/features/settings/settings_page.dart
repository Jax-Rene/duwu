import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../data/services/api_client.dart';
import '../../../data/services/update_service.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../app_view_model.dart';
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
  final _updateService = UpdateService();

  String? _statusMsg;
  bool _isError = false;
  bool _testing = false;
  bool _checkingUpdate = false;
  String _currentVersion = kFallbackAppVersion;

  @override
  void initState() {
    super.initState();
    final initialUrl = widget.vm.serverConfig.baseUrl.isEmpty
        ? kDefaultUpdateServer
        : widget.vm.serverConfig.baseUrl;
    _urlCtrl = TextEditingController(text: initialUrl);
    _tokenCtrl = TextEditingController(text: widget.vm.serverConfig.apiToken);
    _loadMeta();
  }

  Future<void> _loadMeta() async {
    final meta = await _updateService.getAppMeta();
    if (mounted) {
      setState(() => _currentVersion = meta.version);
    }
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _tokenCtrl.dispose();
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

  /// Smart paste: supports either raw token (`0bb795...`) or `https://host#token`.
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
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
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
                    hintText: 'https://guiwu.jaxrene.dev',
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
                    labelText: 'API Token (GUIWU_API_TOKEN)',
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
                  label: '复制全量 JSON 备份',
                  value: '导出',
                  showDivider: false,
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: vm.exportBackupJson()));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('已复制全量 JSON 备份到剪贴板')),
                    );
                  },
                ),
                SpecRow(
                  label: '外观模式',
                  value: vm.darkMode ? '深色墨黑' : '浅色纸感',
                  onTap: vm.toggleDarkMode,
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
