import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../domain/models/item.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../app_view_model.dart';
import 'add_item_sheet.dart';
import 'item_catalog.dart';
import 'item_detail_page.dart';
import 'order_import_page.dart';
import 'private_catalog_route.dart';

class HiddenItemsPage extends StatefulWidget {
  const HiddenItemsPage({super.key, required this.vm});

  final AppViewModel vm;

  @override
  State<HiddenItemsPage> createState() => _HiddenItemsPageState();
}

class _HiddenItemsPageState extends State<HiddenItemsPage> {
  StatusScope? _scope;
  String _category = '全部';
  bool _searching = false;
  bool _dialOpen = false;
  String _searchQuery = '';
  final _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<String> _categoryTabs(List<AssetItem> hiddenAll) {
    final cats = <String>{};
    for (final it in hiddenAll) {
      final c = it.category.trim();
      if (c.isNotEmpty) cats.add(c);
    }
    return ['全部', ...cats];
  }

  void _openDetail(String itemId) {
    openPrivateCatalogPage(
      context,
      (_) => ItemDetailPage(vm: widget.vm, itemId: itemId),
    );
  }

  Future<void> _pickAndAddHidden(ImageSource source) async {
    final picker = ImagePicker();
    final XFile? xfile;
    try {
      xfile = await withCatalogPicker(
        context,
        () =>
            picker.pickImage(source: source, maxWidth: 1600, imageQuality: 88),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('未能打开相册或相机，请检查权限后重试')));
      }
      return;
    }
    if (xfile == null || !mounted) return;
    showAddItemSheet(
      context,
      widget.vm,
      initialPhotoFile: File(xfile.path),
      initialHidden: true,
    );
  }

  List<LiquidGlassActionItem> _buildHiddenDialActions() {
    return [
      LiquidGlassActionItem(
        icon: Icons.edit_outlined,
        label: '手动记一物',
        subtitle: '直接记入隐藏物件',
        onTap: () => showAddItemSheet(context, widget.vm, initialHidden: true),
      ),
      LiquidGlassActionItem(
        icon: Icons.link_rounded,
        label: '电商链接导入',
        subtitle: '小红书 / 淘宝 / 京东 / 闲鱼',
        onTap: () => Navigator.of(context).push(
          CupertinoPageRoute(
            builder: (_) => OrderImportPage(vm: widget.vm, initialHidden: true),
          ),
        ),
      ),
      LiquidGlassActionItem(
        icon: Icons.photo_library_outlined,
        label: '从相册选图',
        subtitle: '先预览，可选 AI 识物',
        onTap: () => _pickAndAddHidden(ImageSource.gallery),
      ),
      LiquidGlassActionItem(
        icon: Icons.photo_camera_outlined,
        label: '拍照添加',
        subtitle: '先预览，可生成手绘贴纸',
        primary: true,
        onTap: () => _pickAndAddHidden(ImageSource.camera),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    final vm = widget.vm;

    return ListenableBuilder(
      listenable: vm,
      builder: (context, _) {
        final hiddenAll = vm.hiddenItems;
        final tabs = _categoryTabs(hiddenAll);
        if (!tabs.contains(_category)) {
          _category = '全部';
        }
        final items = filterCatalogItems(
          hiddenAll,
          scope: _scope,
          category: _category,
          query: _searchQuery,
          sortMode: vm.sortMode,
        );

        final bottomPad = MediaQuery.paddingOf(context).bottom;
        final fabBottom = bottomPad + 16.0;

        return PopScope(
          canPop: !_dialOpen,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && _dialOpen) setState(() => _dialOpen = false);
          },
          child: Scaffold(
            backgroundColor: c.canvas,
            body: Stack(
              children: [
                SafeArea(
                  bottom: false,
                  child: CustomScrollView(
                    physics: const AlwaysScrollableScrollPhysics(
                      parent: BouncingScrollPhysics(),
                    ),
                    slivers: [
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(8, 8, 12, 6),
                          child: _searching
                              ? _buildSearchBar(c)
                              : _buildTopBar(c, vm),
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(20, 8, 20, 18),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                crossAxisAlignment: WrapCrossAlignment.center,
                                runSpacing: 5,
                                children: [
                                  Text(
                                    '隐藏在役 · ${vm.hiddenInUseItems.length} 件',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: c.inkSecondary,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  GestureDetector(
                                    onTap: vm.togglePrivacy,
                                    child: Icon(
                                      vm.privacyMode
                                          ? Icons.visibility_off_outlined
                                          : Icons.visibility_outlined,
                                      size: 15,
                                      color: c.inkTertiary,
                                    ),
                                  ),
                                  const SizedBox(width: 16),
                                  Text(
                                    '不计入主页 · 统计 · 分享',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: c.inkTertiary,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  formatMoney(
                                    vm.hiddenActiveValue,
                                    privacy: vm.privacyMode,
                                  ),
                                  style: TextStyle(
                                    fontSize: 34,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: -0.9,
                                    height: 1.05,
                                    color: c.ink,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: 10),
                              Wrap(
                                crossAxisAlignment: WrapCrossAlignment.center,
                                runSpacing: 5,
                                children: [
                                  _scopeButton(
                                    context,
                                    label: '全部 ${hiddenAll.length}',
                                    selected: _scope == null,
                                    onTap: () => setState(() => _scope = null),
                                  ),
                                  _dotDivider(c),
                                  _scopeButton(
                                    context,
                                    label:
                                        '日均 ${formatMoney(vm.hiddenDailyCost, decimals: 1, privacy: vm.privacyMode)}',
                                    selected: _scope == StatusScope.active,
                                    onTap: () => setState(
                                      () => _scope = StatusScope.active,
                                    ),
                                  ),
                                  _dotDivider(c),
                                  _scopeButton(
                                    context,
                                    label: '闲置 ${vm.hiddenIdleCount}',
                                    selected: _scope == StatusScope.idle,
                                    highlightColor: c.ochre,
                                    onTap: () => setState(() {
                                      _scope = _scope == StatusScope.idle
                                          ? null
                                          : StatusScope.idle;
                                    }),
                                  ),
                                  _dotDivider(c),
                                  _scopeButton(
                                    context,
                                    label: '已退役 ${vm.hiddenRetiredCount}',
                                    selected: _scope == StatusScope.retired,
                                    onTap: () => setState(() {
                                      _scope = _scope == StatusScope.retired
                                          ? null
                                          : StatusScope.retired;
                                    }),
                                  ),
                                ],
                              ),
                              if (hiddenAll.isNotEmpty) ...[
                                const SizedBox(height: 10),
                                Text(
                                  '含主页全量总资产 ${formatMoney(vm.combinedActiveValue, privacy: vm.privacyMode)} · 合计日均 ${formatMoney(vm.combinedDailyCost, decimals: 1, privacy: vm.privacyMode)}/天',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: c.inkTertiary,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      if (tabs.length > 2)
                        SliverToBoxAdapter(
                          child: Container(
                            decoration: BoxDecoration(
                              border: Border(
                                bottom: BorderSide(
                                  color: c.hairline,
                                  width: 0.6,
                                ),
                              ),
                            ),
                            height:
                                (MediaQuery.textScalerOf(context).scale(13.5) *
                                            1.5 +
                                        16)
                                    .clamp(44.0, double.infinity),
                            child: ListView.separated(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                              ),
                              scrollDirection: Axis.horizontal,
                              itemCount: tabs.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(width: 22),
                              itemBuilder: (context, idx) {
                                final cat = tabs[idx];
                                final selected = _category == cat;
                                return GestureDetector(
                                  onTap: () => setState(() => _category = cat),
                                  behavior: HitTestBehavior.opaque,
                                  child: Column(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(
                                        cat,
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: selected
                                              ? FontWeight.w600
                                              : FontWeight.w400,
                                          color: selected
                                              ? c.ink
                                              : c.inkTertiary,
                                        ),
                                      ),
                                      Container(
                                        width: 16,
                                        height: 2,
                                        decoration: BoxDecoration(
                                          color: selected
                                              ? c.ink
                                              : Colors.transparent,
                                          borderRadius: BorderRadius.circular(
                                            1,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      const SliverToBoxAdapter(child: SizedBox(height: 16)),
                      if (items.isEmpty)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: Center(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 36,
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    hiddenAll.isEmpty
                                        ? '暂无隐藏物件'
                                        : '暂无符合筛选的隐藏物件',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w500,
                                      color: c.inkSecondary,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    hiddenAll.isEmpty
                                        ? '在物品详情右上角「···」中选择隐藏，或点右下角 + 直接录入。首页可临时查看，空间、统计和分享长图会排除隐藏物品。'
                                        : '试试切换上方的状态或分类筛选',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      height: 1.5,
                                      color: c.inkTertiary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        )
                      else
                        ItemCatalog(
                          vm: vm,
                          items: items,
                          onOpen: _openDetail,
                          bottomPadding: fabBottom + 96,
                        ),
                    ],
                  ),
                ),
                Positioned.fill(
                  child: LiquidGlassSpeedDialOverlay(
                    isOpen: _dialOpen,
                    actions: _buildHiddenDialActions(),
                    onDismiss: () => setState(() => _dialOpen = false),
                    bottomOffset: fabBottom + 68,
                    rightOffset: 16,
                  ),
                ),
                Positioned(
                  right: 16,
                  bottom: fabBottom,
                  child: LiquidGlassAddButton(
                    isOpen: _dialOpen,
                    tooltip: '添加隐藏物品',
                    onPressed: () => setState(() => _dialOpen = !_dialOpen),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildTopBar(DuwuColors c, AppViewModel vm) {
    return Row(
      children: [
        IconButton(
          icon: Icon(Icons.arrow_back_ios_new_rounded, size: 19, color: c.ink),
          onPressed: () => Navigator.pop(context),
          tooltip: '返回',
        ),
        Expanded(
          child: Text(
            '隐藏物件',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.3,
              color: c.ink,
            ),
          ),
        ),
        IconButton(
          icon: Icon(Icons.search_rounded, size: 21, color: c.inkSecondary),
          onPressed: () => setState(() => _searching = true),
          tooltip: '搜索隐藏物件',
        ),
        IconButton(
          icon: Icon(
            vm.gridLayout
                ? Icons.view_agenda_outlined
                : Icons.grid_view_rounded,
            size: 20,
            color: c.inkSecondary,
          ),
          onPressed: vm.toggleLayout,
          tooltip: '切换视图',
        ),
      ],
    );
  }

  Widget _buildSearchBar(DuwuColors c) {
    return Padding(
      padding: const EdgeInsets.only(left: 12),
      child: Row(
        children: [
          Expanded(
            child: Container(
              height: 38,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: c.surfaceSubtle,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Icon(Icons.search_rounded, size: 17, color: c.inkTertiary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      autofocus: true,
                      style: TextStyle(fontSize: 13.5, color: c.ink),
                      decoration: InputDecoration(
                        hintText: '搜索隐藏物件的名称、品牌、位置或备注',
                        hintStyle: TextStyle(
                          fontSize: 13.5,
                          color: c.inkTertiary,
                        ),
                        border: InputBorder.none,
                        isDense: true,
                      ),
                      onChanged: (v) => setState(() => _searchQuery = v),
                    ),
                  ),
                ],
              ),
            ),
          ),
          TextButton(
            onPressed: () {
              _searchCtrl.clear();
              setState(() {
                _searchQuery = '';
                _searching = false;
              });
            },
            child: Text(
              '取消',
              style: TextStyle(fontSize: 13.5, color: c.inkSecondary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _scopeButton(
    BuildContext context, {
    required String label,
    required bool selected,
    required VoidCallback onTap,
    Color? highlightColor,
  }) {
    final c = context.g;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          color: selected ? (highlightColor ?? c.ink) : c.inkSecondary,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }

  Widget _dotDivider(DuwuColors c) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 10),
    child: Container(width: 1, height: 11, color: c.hairline),
  );
}
