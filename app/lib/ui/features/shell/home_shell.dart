import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../../data/services/native_bridge.dart';
import '../../../data/services/update_service.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../app_view_model.dart';
import '../items/add_item_sheet.dart';
import '../items/items_page.dart';
import '../items/order_import_page.dart';
import '../settings/update_sheet.dart';
import '../spaces/spaces_page.dart';
import '../stats/stats_page.dart';
import '../wish/wish_page.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.vm});

  final AppViewModel vm;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;
  final _updateService = UpdateService();
  StreamSubscription<IncomingSharePayload>? _shareSub;

  @override
  void initState() {
    super.initState();
    NativeBridgeService.instance.init();
    _shareSub =
        NativeBridgeService.instance.onShareReceived.listen(_handleSharePayload);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _silentCheckUpdate();
      _consumeInitialShare();
    });
  }

  @override
  void dispose() {
    _shareSub?.cancel();
    super.dispose();
  }

  Future<void> _consumeInitialShare() async {
    final initial = await NativeBridgeService.instance.consumeInitialShare();
    if (initial != null && mounted) {
      _handleSharePayload(initial);
    }
  }

  void _handleSharePayload(IncomingSharePayload payload) {
    if (!mounted) return;
    if (payload.type == 'quick_add') {
      setState(() => _index = 0);
      showAddItemSheet(context, widget.vm);
      return;
    }
    if (payload.type == 'text' && payload.text.trim().isNotEmpty) {
      _showSharedTextActionSheet(payload.text.trim());
      return;
    }
    if (payload.type == 'image' && payload.path.isNotEmpty) {
      final file = File(payload.path);
      if (!file.existsSync()) return;
      _showSharedImageActionSheet(file);
    }
  }

  void _showSharedTextActionSheet(String text) {
    final c = context.g;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: c.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SheetHandle(),
              Text(
                '收到商品分享链接，如何处理？',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: c.ink,
                ),
              ),
              const SizedBox(height: 12),
              HairlineCard(
                radius: 16,
                child: Column(
                  children: [
                    ListTile(
                      leading: Icon(Icons.shopping_bag_outlined, color: c.ink),
                      title: const Text('电商平台导入为已有物品'),
                      subtitle: Text(
                        '直接抓取商品信息并渲染卡片入库',
                        style: TextStyle(fontSize: 12, color: c.inkTertiary),
                      ),
                      onTap: () {
                        Navigator.pop(ctx);
                        Navigator.of(context).push(
                          CupertinoPageRoute(
                            builder: (_) => OrderImportPage(
                              vm: widget.vm,
                              initialShareText: text,
                            ),
                          ),
                        );
                      },
                    ),
                    Divider(height: 1, color: c.hairline),
                    ListTile(
                      leading: Icon(Icons.favorite_border_rounded, color: c.ink),
                      title: const Text('加入冷静期心愿单'),
                      subtitle: Text(
                        '先冷静几天再决定是否入手',
                        style: TextStyle(fontSize: 12, color: c.inkTertiary),
                      ),
                      onTap: () {
                        Navigator.pop(ctx);
                        setState(() => _index = 3);
                        showAddWishSheet(
                          context,
                          widget.vm,
                          initialLinkText: text,
                        );
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showSharedImageActionSheet(File file) {
    final c = context.g;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: c.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SheetHandle(),
              Text(
                '收到分享图片，如何处理？',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: c.ink,
                ),
              ),
              const SizedBox(height: 12),
              HairlineCard(
                radius: 16,
                child: Column(
                  children: [
                    ListTile(
                      leading: Icon(Icons.auto_awesome_outlined, color: c.ink),
                      title: const Text('AI 识物并绘制贴图入库'),
                      subtitle: Text('适合单件实物照片或商品详情截图',
                          style: TextStyle(fontSize: 12, color: c.inkTertiary)),
                      onTap: () {
                        Navigator.pop(ctx);
                        setState(() => _index = 0);
                        showAddItemSheet(
                          context,
                          widget.vm,
                          initialPhotoFile: file,
                        );
                      },
                    ),
                    Divider(height: 1, color: c.hairline),
                    ListTile(
                      leading: Icon(Icons.shopping_bag_outlined, color: c.ink),
                      title: const Text('电商平台导入（商品 / 订单截图）'),
                      subtitle: Text('适合京东 / 淘宝 / 得物 / 拼多多 / 抖音商城截图',
                          style: TextStyle(fontSize: 12, color: c.inkTertiary)),
                      onTap: () {
                        Navigator.pop(ctx);
                        Navigator.of(context).push(
                          CupertinoPageRoute(
                            builder: (_) => OrderImportPage(
                              vm: widget.vm,
                              initialImageFile: file,
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _silentCheckUpdate() async {
    final update = await _updateService.checkForUpdate(
      configuredServerUrl: widget.vm.serverConfig.baseUrl,
    );
    if (update != null && mounted) {
      await showAppUpdateSheet(
        context,
        info: update,
        updateService: _updateService,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    final pages = [
      ItemsPage(vm: widget.vm),
      SpacesPage(vm: widget.vm),
      StatsPage(vm: widget.vm),
      WishPage(vm: widget.vm),
    ];

    return Scaffold(
      backgroundColor: c.canvas,
      body: IndexedStack(index: _index, children: pages),
      floatingActionButton: (_index == 0 || _index == 3)
          ? SizedBox(
              width: 52,
              height: 52,
              child: FloatingActionButton(
                elevation: 3,
                backgroundColor: c.actionBg,
                foregroundColor: c.actionFg,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                onPressed: () {
                  if (_index == 3) {
                    showAddWishSheet(context, widget.vm);
                  } else {
                    showAddItemSheet(context, widget.vm);
                  }
                },
                child: const Icon(Icons.add_rounded, size: 24),
              ),
            )
          : null,
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: c.canvas,
          border: Border(top: BorderSide(color: c.hairline, width: 0.6)),
        ),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 60,
            child: Row(
              children: [
                _navItem(0, Icons.grid_view_outlined, Icons.grid_view_rounded, '物品'),
                _navItem(1, Icons.home_outlined, Icons.home_rounded, '空间'),
                _navItem(2, Icons.bar_chart_outlined, Icons.bar_chart_rounded, '统计'),
                _navItem(3, Icons.favorite_border_rounded, Icons.favorite_rounded, '心愿'),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _navItem(int idx, IconData icon, IconData activeIcon, String label) {
    final c = context.g;
    final selected = _index == idx;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _index = idx),
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              selected ? activeIcon : icon,
              size: 21,
              color: selected ? c.ink : c.inkTertiary,
            ),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: selected ? c.ink : c.inkTertiary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
