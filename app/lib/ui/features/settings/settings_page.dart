import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../data/services/api_client.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../app_view_model.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.vm});

  final AppViewModel vm;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final TextEditingController _urlCtrl;
  late final TextEditingController _tokenCtrl;
  String? _statusMsg;
  bool _testing = false;

  @override
  void initState() {
    super.initState();
    _urlCtrl = TextEditingController(text: widget.vm.serverConfig.baseUrl);
    _tokenCtrl = TextEditingController(text: widget.vm.serverConfig.apiToken);
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _tokenCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveAndTest() async {
    setState(() {
      _testing = true;
      _statusMsg = null;
    });
    final cfg = ServerConfig(
      baseUrl: _urlCtrl.text.trim(),
      apiToken: _tokenCtrl.text.trim(),
    );
    try {
      final ok = await widget.vm.testServer(cfg);
      if (ok) {
        await widget.vm.saveServerConfig(cfg);
        setState(() => _statusMsg = '连接成功并已同步');
      } else {
        setState(() => _statusMsg = '服务未响应，请检查地址与端口');
      }
    } catch (e) {
      setState(() => _statusMsg = '连接失败：$e');
    } finally {
      if (mounted) setState(() => _testing = false);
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
        title: const Text('自托管与数据', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
        centerTitle: true,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
        children: [
          Text('个人服务器同步（Go + SQLite）',
              style: TextStyle(fontSize: 12.5, color: c.inkTertiary)),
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
                    hintText: 'https://guiwu.yourdomain.com 或 http://192.168.1.10:8080',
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
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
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
                    onPressed: _testing ? null : _saveAndTest,
                    child: Text(_testing ? '正在连接...' : '保存并立即同步'),
                  ),
                ),
                if (_statusMsg != null) ...[
                  const SizedBox(height: 10),
                  Text(_statusMsg!,
                      style: TextStyle(fontSize: 12.5, color: c.inkSecondary)),
                ],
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
                  label: '恢复初始示例数据',
                  value: '重置',
                  valueColor: c.crimson,
                  onTap: () async {
                    await vm.resetSamples();
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('已恢复示例数据')),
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
