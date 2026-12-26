import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../../data/services/native_bridge.dart';
import '../../../data/services/update_service.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../app_view_model.dart';
import '../items/add_item_sheet.dart';
import '../items/item_detail_page.dart';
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
  bool _dialOpen = false;
  bool _dockHidden = false;
  final _updateService = UpdateService();
  final _searchTrigger = ValueNotifier<int>(0);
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
    _searchTrigger.dispose();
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
    if (const {'quick_add', 'search', 'wish', 'home', 'item'}
        .contains(payload.type)) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
    if (payload.type == 'quick_add') {
      setState(() {
        _index = 0;
        _dialOpen = false;
        _dockHidden = false;
      });
      showAddItemSheet(context, widget.vm);
      return;
    }
    if (payload.type == 'search') {
      setState(() => _index = 0);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchTrigger.value++;
      });
      return;
    }
    if (payload.type == 'wish') {
      setState(() => _index = 3);
      return;
    }
    if (payload.type == 'home') {
      setState(() => _index = 0);
      return;
    }
    if (payload.type == 'item' && payload.text.trim().isNotEmpty) {
      final item = widget.vm.findItemById(payload.text.trim());
      if (item != null && !item.hidden) {
        setState(() => _index = 0);
        Navigator.of(context).push(
          CupertinoPageRoute(
            builder: (_) => ItemDetailPage(vm: widget.vm, itemId: item.id),
          ),
        );
      }
      return;
    }
    if (payload.type == 'text' && payload.text.trim().isNotEmpty) {
      _showSharedTextActionSheet(payload.text.trim());
      return;
    }
    if (payload.type == 'image' && payload.path.isNotEmpty) {
      final file = File(payload.path);
      if (!file.existsSync()) return;
      setState(() => _index = 0);
      showAddItemSheet(
        context,
        widget.vm,
        initialPhotoFile: file,
      );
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
                      leading: Icon(Icons.link_rounded, color: c.ink),
                      title: const Text('电商链接导入为已有物品'),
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

  void _closeDial() {
    if (_dialOpen) {
      setState(() => _dialOpen = false);
    }
  }

  void _toggleDial() {
    setState(() {
      _dialOpen = !_dialOpen;
      if (_dialOpen) _dockHidden = false;
    });
  }

  Future<void> _pickAndAddItem(ImageSource source) async {
    final picker = ImagePicker();
    final xfile = await picker.pickImage(
      source: source,
      maxWidth: 1600,
      imageQuality: 88,
    );
    if (xfile == null || !mounted) return;
    showAddItemSheet(
      context,
      widget.vm,
      initialPhotoFile: File(xfile.path),
    );
  }

  Future<void> _pasteLinkForWish() async {
    String? raw;
    try {
      final data = await Clipboard.getData('text/plain');
      final text = data?.text?.trim() ?? '';
      if (text.isNotEmpty) raw = text;
    } catch (_) {}
    if (!mounted) return;
    showAddWishSheet(
      context,
      widget.vm,
      initialLinkText: raw,
    );
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical || _dialOpen) {
      return false;
    }
    if (notification is UserScrollNotification) {
      if (notification.direction == ScrollDirection.reverse &&
          notification.metrics.pixels > 48) {
        if (!_dockHidden) setState(() => _dockHidden = true);
      } else if (notification.direction == ScrollDirection.forward) {
        if (_dockHidden) setState(() => _dockHidden = false);
      }
    } else if (notification is ScrollUpdateNotification &&
        notification.metrics.pixels <= 16 &&
        _dockHidden) {
      setState(() => _dockHidden = false);
    }
    return false;
  }

  List<LiquidGlassActionItem> _buildDialActions() {
    if (_index == 3) {
      return [
        LiquidGlassActionItem(
          icon: Icons.edit_outlined,
          label: '手动记一个心愿',
          subtitle: '开启冷静期防冲动',
          onTap: () => showAddWishSheet(context, widget.vm),
        ),
        LiquidGlassActionItem(
          icon: Icons.link_rounded,
          label: '粘贴链接加心愿',
          subtitle: '小红书 / 淘宝 / 京东 / 闲鱼',
          primary: true,
          onTap: _pasteLinkForWish,
        ),
      ];
    }
    return [
      LiquidGlassActionItem(
        icon: Icons.edit_outlined,
        label: '手动记一物',
        subtitle: '极简表单录入',
        onTap: () => showAddItemSheet(context, widget.vm),
      ),
      LiquidGlassActionItem(
        icon: Icons.link_rounded,
        label: '电商链接导入',
        subtitle: '小红书 / 淘宝 / 京东 / 闲鱼',
        onTap: () => Navigator.of(context).push(
          CupertinoPageRoute(
            builder: (_) => OrderImportPage(vm: widget.vm),
          ),
        ),
      ),
      LiquidGlassActionItem(
        icon: Icons.photo_library_outlined,
        label: '相册图片识别',
        subtitle: '选图自动识物',
        onTap: () => _pickAndAddItem(ImageSource.gallery),
      ),
      LiquidGlassActionItem(
        icon: Icons.photo_camera_outlined,
        label: '拍照识物手绘',
        subtitle: '一键生成手绘贴纸',
        primary: true,
        onTap: () => _pickAndAddItem(ImageSource.camera),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final dockBottom = bottomPad + 12.0;
    final pages = [
      ItemsPage(vm: widget.vm, searchTrigger: _searchTrigger),
      SpacesPage(vm: widget.vm),
      StatsPage(vm: widget.vm),
      WishPage(vm: widget.vm),
    ];

    return PopScope(
      canPop: !_dialOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _dialOpen) _closeDial();
      },
      child: Scaffold(
        backgroundColor: c.canvas,
        body: Stack(
          children: [
            // Full-bleed scrollable pages flowing cleanly behind Liquid Glass dock
            NotificationListener<ScrollNotification>(
              onNotification: _handleScrollNotification,
              child: IndexedStack(index: _index, children: pages),
            ),

            // Soft edge fade so floating Liquid Glass dock reads effortlessly
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: dockBottom + 78,
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _dockHidden ? 0.0 : 1.0,
                  duration: const Duration(milliseconds: 240),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          c.canvas.withValues(alpha: 0.0),
                          c.canvas.withValues(alpha: 0.88),
                        ],
                        stops: const [0.0, 0.82],
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // Frosted scrim + staggered spring Speed Dial pills
            Positioned.fill(
              child: LiquidGlassSpeedDialOverlay(
                isOpen: _dialOpen,
                actions: _buildDialActions(),
                onDismiss: _closeDial,
                bottomOffset: dockBottom + 68,
                rightOffset: 16,
              ),
            ),

            // Split Floating Liquid Glass Archipelago Dock + Detached "+" Button
            Positioned(
              left: 16,
              right: 16,
              bottom: dockBottom,
              child: AnimatedSlide(
                offset: _dockHidden ? const Offset(0, 1.45) : Offset.zero,
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeOutCubic,
                child: AnimatedOpacity(
                  opacity: _dockHidden ? 0.0 : 1.0,
                  duration: const Duration(milliseconds: 220),
                  child: IgnorePointer(
                    ignoring: _dockHidden,
                    child: Row(
                      children: [
                        Expanded(
                          child: SizedBox(
                            height: 58,
                            child: LiquidGlassSurface(
                              borderRadius: 29,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 6),
                              child: Row(
                                children: [
                                  _navItem(
                                    0,
                                    Icons.grid_view_outlined,
                                    Icons.grid_view_rounded,
                                    '物品',
                                  ),
                                  _navItem(
                                    1,
                                    Icons.home_outlined,
                                    Icons.home_rounded,
                                    '空间',
                                  ),
                                  _navItem(
                                    2,
                                    Icons.bar_chart_outlined,
                                    Icons.bar_chart_rounded,
                                    '统计',
                                  ),
                                  _navItem(
                                    3,
                                    Icons.favorite_border_rounded,
                                    Icons.favorite_rounded,
                                    '心愿',
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        LiquidGlassAddButton(
                          isOpen: _dialOpen,
                          tooltip: _index == 3 ? '添加心愿' : '添加物品',
                          onPressed: _toggleDial,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _navItem(int idx, IconData icon, IconData activeIcon, String label) {
    final c = context.g;
    final selected = _index == idx;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (_index != idx || _dialOpen) {
            HapticFeedback.selectionClick();
            setState(() {
              _index = idx;
              _dialOpen = false;
              _dockHidden = false;
            });
          }
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          height: 46,
          decoration: BoxDecoration(
            color: selected
                ? (c.isDark
                    ? Colors.white.withValues(alpha: 0.11)
                    : c.ink.withValues(alpha: 0.065))
                : Colors.transparent,
            borderRadius: BorderRadius.circular(23),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                selected ? activeIcon : icon,
                size: 20,
                color: selected ? c.ink : c.inkTertiary,
              ),
              const SizedBox(height: 2),
              Text(
                label,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  color: selected ? c.ink : c.inkTertiary,
                  height: 1.1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
