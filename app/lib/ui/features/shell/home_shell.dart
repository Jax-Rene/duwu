import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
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

enum _ShortcutBlockReason { none, activeWork, unmanagedRoute }

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.vm});

  final AppViewModel vm;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;
  bool _dialOpen = false;
  bool _readingWishClipboard = false;
  bool _pickingItemPhoto = false;
  int _shortcutNavEpoch = 0;
  final _updateService = UpdateService();
  final _searchTrigger = ValueNotifier<int>(0);
  final _shareGate = IncomingShareGate();
  StreamSubscription<IncomingSharePayload>? _shareSub;

  @override
  void initState() {
    super.initState();
    NativeBridgeService.instance.init();
    _shareSub = NativeBridgeService.instance.onShareReceived.listen(
      _onLiveShareReceived,
    );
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

  void _onLiveShareReceived(IncomingSharePayload payload) {
    _shareGate.markLiveShare();
    _handleSharePayload(payload);
  }

  Future<void> _consumeInitialShare() async {
    final initial = await NativeBridgeService.instance.consumeInitialShare();
    if (initial != null && mounted && _shareGate.tryConsumeInitialShare()) {
      _handleSharePayload(initial);
    }
  }

  bool get _hasProtectedWork =>
      _pickingItemPhoto ||
      _readingWishClipboard ||
      ShortcutNavigationGuard.hasActiveBlocker;

  ({Route<dynamic>? topRoute, _ShortcutBlockReason reason})
  _inspectNavigationGuard(NavigatorState navigator) {
    final topRoute = ShortcutNavigationGuard.peekTopRoute(navigator);
    final reason = _hasProtectedWork
        ? _ShortcutBlockReason.activeWork
        : ShortcutNavigationGuard.isPoppableRoute(topRoute)
        ? _ShortcutBlockReason.none
        : _ShortcutBlockReason.unmanagedRoute;
    return (topRoute: topRoute, reason: reason);
  }

  void _showProtectedFlowNotice(
    Route<dynamic>? topRoute, {
    required _ShortcutBlockReason reason,
    required String payloadType,
  }) {
    // Avoid burying a snackbar behind a modal bottom sheet or dialog scrim.
    if (!mounted || topRoute is PopupRoute) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    final message = switch (reason) {
      _ShortcutBlockReason.activeWork => '当前有未完成的编辑，请先保存或返回后再切换',
      _ShortcutBlockReason.unmanagedRoute =>
        (payloadType == 'text' || payloadType == 'image')
            ? '请先返回首页，再继续处理分享内容'
            : '请先返回首页，再使用桌面快捷入口',
      _ShortcutBlockReason.none => '',
    };
    if (message.isEmpty) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          margin: EdgeInsets.fromLTRB(
            16,
            0,
            16,
            MediaQuery.paddingOf(context).bottom + 24,
          ),
          duration: const Duration(seconds: 2),
        ),
      );
  }

  void _prepareRootNavigation(
    NavigatorState navigator,
    Route<dynamic>? topRoute,
  ) {
    _shortcutNavEpoch++;
    ShortcutNavigationGuard.bumpSavedItemNoticeEpoch();
    ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    if (topRoute != null && !topRoute.isFirst) {
      navigator.popUntil((route) => route.isFirst);
    }
  }

  void _handleSharePayload(IncomingSharePayload payload) {
    if (!mounted) return;
    final type = payload.type;
    if (type == 'image_error') {
      _showShareErrorNotice(payload.text);
      return;
    }

    // Reject invalid or stale widget targets before changing routes or focus.
    final text = payload.text.trim();
    File? image;
    switch (type) {
      case 'item':
        if (text.isEmpty || widget.vm.findItemById(text)?.hidden != false) {
          return;
        }
      case 'image':
        final path = payload.path.trim();
        if (path.isEmpty || !File(path).existsSync()) {
          _showShareErrorNotice(kDefaultShareImageErrorMessage);
          return;
        }
        image = File(path);
      case 'text':
        if (text.isEmpty) return;
      case 'home':
      case 'quick_add':
      case 'search':
      case 'wish':
        break;
      default:
        return;
    }

    final navigator = Navigator.of(context);
    final guard = _inspectNavigationGuard(navigator);
    if (guard.reason != _ShortcutBlockReason.none) {
      _showProtectedFlowNotice(
        guard.topRoute,
        reason: guard.reason,
        payloadType: type,
      );
      return;
    }
    _prepareRootNavigation(navigator, guard.topRoute);
    final targetIndex = switch (type) {
      'wish' => 3,
      'text' => _index,
      _ => 0,
    };
    // An external share or launcher intent can arrive while split-screen
    // keeps this tab resumed. End its private preview even on the same tab.
    setState(() {
      _index = targetIndex;
      _dialOpen = false;
    });

    switch (type) {
      case 'item':
        navigator.push(
          CupertinoPageRoute(
            settings: const RouteSettings(
              name: ShortcutNavigationGuard.itemDetailRouteName,
            ),
            builder: (_) => ItemDetailPage(vm: widget.vm, itemId: text),
          ),
        );
      case 'quick_add':
      case 'image':
        showAddItemSheet(context, widget.vm, initialPhotoFile: image);
      case 'text':
        _showSharedTextActionSheet(text);
      case 'search':
        final navEpoch = _shortcutNavEpoch;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || navEpoch != _shortcutNavEpoch || _index != 0) return;
          final postGuard = _inspectNavigationGuard(Navigator.of(context));
          if (postGuard.reason != _ShortcutBlockReason.none ||
              postGuard.topRoute?.isFirst == false) {
            return;
          }
          _searchTrigger.value++;
        });
        WidgetsBinding.instance.scheduleFrame();
    }
  }

  void _showShareErrorNotice(String rawMessage) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    final message = sanitizeShareErrorMessage(rawMessage);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          margin: EdgeInsets.fromLTRB(
            16,
            0,
            16,
            MediaQuery.paddingOf(context).bottom + 78,
          ),
          duration: const Duration(seconds: 4),
        ),
      );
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
                '收到分享内容，如何处理？',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: c.ink,
                ),
              ),
              const SizedBox(height: 12),
              HairlineCard(
                radius: 16,
                child: Material(
                  type: MaterialType.transparency,
                  child: Column(
                    children: [
                      ListTile(
                        leading: Icon(Icons.link_rounded, color: c.ink),
                        title: const Text('电商链接导入为已有物品'),
                        subtitle: Text(
                          '预填到导入页，确认后再解析入库',
                          style: TextStyle(fontSize: 12, color: c.inkTertiary),
                        ),
                        onTap: () {
                          Navigator.pop(ctx);
                          if (!mounted) return;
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
                        leading: Icon(
                          Icons.favorite_border_rounded,
                          color: c.ink,
                        ),
                        title: const Text('加入冷静期心愿单'),
                        subtitle: Text(
                          '预填到心愿单，确认后再解析或手动保存',
                          style: TextStyle(fontSize: 12, color: c.inkTertiary),
                        ),
                        onTap: () {
                          Navigator.pop(ctx);
                          if (!mounted) return;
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
              ),
            ],
          ),
        ),
      ),
    );
  }

  bool _canPresentSilentUpdate() {
    if (_dialOpen || _hasProtectedWork) return false;
    // HomeShell is the root of the app navigator. A pushed page, dialog or
    // sheet makes it non-current even when that route has no active editor.
    final route = ModalRoute.of(context);
    return route != null && route.isFirst && route.isCurrent;
  }

  Future<void> _silentCheckUpdate() async {
    final update = await _updateService.checkForUpdate(
      configuredServerUrl: widget.vm.serverConfig.baseUrl,
      allowInsecureLanHttp: widget.vm.serverConfig.allowInsecureLanHttp,
    );
    if (update != null && mounted && _canPresentSilentUpdate()) {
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
    if (!_dialOpen) {
      _shortcutNavEpoch++;
      ShortcutNavigationGuard.bumpSavedItemNoticeEpoch();
      ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    }
    setState(() {
      _dialOpen = !_dialOpen;
    });
  }

  Future<void> _pickAndAddItem(ImageSource source) async {
    if (_pickingItemPhoto) return;
    _pickingItemPhoto = true;
    try {
      final picker = ImagePicker();
      final xfile = await picker.pickImage(
        source: source,
        maxWidth: 1600,
        imageQuality: 88,
      );
      if (xfile == null || !mounted) return;
      final topRoute = ShortcutNavigationGuard.peekTopRoute(
        Navigator.of(context),
      );
      if (ShortcutNavigationGuard.hasActiveBlocker ||
          (topRoute != null && !topRoute.isFirst)) {
        return;
      }
      showAddItemSheet(context, widget.vm, initialPhotoFile: File(xfile.path));
    } finally {
      _pickingItemPhoto = false;
    }
  }

  Future<void> _pasteLinkForWish() async {
    if (_readingWishClipboard) return;
    _readingWishClipboard = true;
    String? raw;
    String? notice;
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text?.trim() ?? '';
      if (text.isNotEmpty) {
        raw = text;
      } else {
        notice = '剪贴板为空，请先复制商品分享口令或链接，或直接手动输入';
      }
    } catch (_) {
      notice = '无法读取剪贴板，请检查系统权限或在输入框中手动粘贴';
    } finally {
      _readingWishClipboard = false;
    }
    if (!mounted) return;
    final topRoute = ShortcutNavigationGuard.peekTopRoute(
      Navigator.of(context),
    );
    if (ShortcutNavigationGuard.hasActiveBlocker ||
        (topRoute != null && !topRoute.isFirst)) {
      return;
    }
    // Prefill only; parsing happens strictly after explicit confirmation in sheet.
    showAddWishSheet(
      context,
      widget.vm,
      initialLinkText: raw,
      initialNotice: notice,
    );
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
          subtitle: '先预填剪贴板，确认后解析',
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
        subtitle: '手动粘贴，确认后解析',
        onTap: () => Navigator.of(context).push(
          CupertinoPageRoute(builder: (_) => OrderImportPage(vm: widget.vm)),
        ),
      ),
      LiquidGlassActionItem(
        icon: Icons.photo_library_outlined,
        label: '从相册选图',
        subtitle: '先预览，可选 AI 识物',
        onTap: () => _pickAndAddItem(ImageSource.gallery),
      ),
      LiquidGlassActionItem(
        icon: Icons.photo_camera_outlined,
        label: '拍照添加',
        subtitle: '先预览，可生成手绘贴纸',
        primary: true,
        onTap: () => _pickAndAddItem(ImageSource.camera),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    const dockHeight = 58.0;
    final dockInset = ((MediaQuery.sizeOf(context).width - 480) / 2).clamp(16.0, double.infinity);
    final dockBottom = bottomPad + 12.0;
    final pages = [
      ItemsPage(
        vm: widget.vm,
        searchTrigger: _searchTrigger,
        navigationEpoch: _shortcutNavEpoch,
        isActiveTab: _index == 0,
      ),
      SpacesPage(vm: widget.vm),
      // Keep every row of figures above the controls throughout a scroll.
      Padding(
        padding: EdgeInsets.only(bottom: dockBottom + dockHeight + 8),
        child: StatsPage(vm: widget.vm),
      ),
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
            // Each tab owns its scroll viewport.
            IndexedStack(index: _index, children: pages),

            // Frosted scrim + staggered spring Speed Dial pills
            Positioned.fill(
              child: LiquidGlassSpeedDialOverlay(
                isOpen: _dialOpen,
                actions: _buildDialActions(),
                onDismiss: _closeDial,
                bottomOffset: dockBottom + 68,
                rightOffset: dockInset,
              ),
            ),

            // Split Floating Liquid Glass Archipelago Dock + Detached "+" Button
            Positioned(
              left: dockInset,
              right: dockInset,
              bottom: dockBottom,
              child: Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: dockHeight,
                      child: LiquidGlassSurface(
                        borderRadius: 29,
                        padding: const EdgeInsets.symmetric(horizontal: 6),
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
                    size: dockHeight,
                    isOpen: _dialOpen,
                    tooltip: _index == 3 ? '添加心愿' : '添加物品',
                    onPressed: _toggleDial,
                  ),
                ],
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
    final inactiveColor = c.isDark
        ? Colors.white.withValues(alpha: 0.54)
        : c.inkTertiary;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (_index != idx || _dialOpen) {
            _shortcutNavEpoch++;
            ShortcutNavigationGuard.bumpSavedItemNoticeEpoch();
            ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
            HapticFeedback.selectionClick();
            setState(() {
              _index = idx;
              _dialOpen = false;
            });
          }
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          height: 48,
          decoration: selected
              ? BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: c.isDark
                        ? [
                            Colors.white.withValues(alpha: 0.16),
                            Colors.white.withValues(alpha: 0.08),
                          ]
                        : [
                            Colors.white.withValues(alpha: 0.78),
                            Colors.white.withValues(alpha: 0.42),
                          ],
                  ),
                  borderRadius: BorderRadius.circular(23),
                  border: Border.all(
                    color: c.isDark
                        ? Colors.white.withValues(alpha: 0.14)
                        : Colors.white.withValues(alpha: 0.92),
                    width: c.isDark ? 0.65 : 0.85,
                  ),
                  boxShadow: c.isDark
                      ? null
                      : [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.06),
                            blurRadius: 8,
                            offset: const Offset(0, 2),
                          ),
                        ],
                )
              : BoxDecoration(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(23),
                ),
          child: Semantics(
            button: true,
            selected: selected,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    selected ? activeIcon : icon,
                    size: 20,
                    color: selected ? c.ink : inactiveColor,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                      color: selected ? c.ink : inactiveColor,
                      height: 1.1,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
