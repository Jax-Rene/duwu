import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../domain/models/item.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../app_view_model.dart';
import '../settings/settings_page.dart';
import '../share/share_poster_page.dart';
import 'hidden_items_page.dart';
import 'item_detail_page.dart';
import 'order_import_page.dart';

class ItemsPage extends StatefulWidget {
  const ItemsPage({
    super.key,
    required this.vm,
    this.searchTrigger,
  });

  final AppViewModel vm;
  final ValueListenable<int>? searchTrigger;

  @override
  State<ItemsPage> createState() => _ItemsPageState();
}

class _ItemsPageState extends State<ItemsPage> {
  bool _searching = false;
  final _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    widget.searchTrigger?.addListener(_onSearchTriggered);
  }

  @override
  void didUpdateWidget(covariant ItemsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.searchTrigger != widget.searchTrigger) {
      oldWidget.searchTrigger?.removeListener(_onSearchTriggered);
      widget.searchTrigger?.addListener(_onSearchTriggered);
    }
  }

  void _onSearchTriggered() {
    if (!mounted) return;
    setState(() => _searching = true);
  }

  @override
  void dispose() {
    widget.searchTrigger?.removeListener(_onSearchTriggered);
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    final vm = widget.vm;

    return ListenableBuilder(
      listenable: vm,
      builder: (context, _) {
        final items = vm.filteredItems;
        return RefreshIndicator(
          color: c.ink,
          backgroundColor: c.surface,
          onRefresh: () async {
            if (vm.serverConfig.isConfigured) {
              await vm.syncNow();
            }
          },
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics(),
            ),
            slivers: [
              // Clean Native Header
              SliverToBoxAdapter(
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
                    child: _searching ? _buildSearchBar(c, vm) : _buildTopBar(c, vm),
                  ),
                ),
              ),

              // Editorial Typography-Only Asset Summary (No heavy hero box)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            '在役总资产 · ${vm.inUseItems.length} 件',
                            style: TextStyle(fontSize: 12.5, color: c.inkSecondary),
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
                          if (vm.syncing) ...[
                            const Spacer(),
                            SizedBox(
                              width: 12,
                              height: 12,
                              child: CircularProgressIndicator(
                                strokeWidth: 1.5,
                                color: c.inkTertiary,
                              ),
                            ),
                          ] else ...[
                            const Spacer(),
                            GestureDetector(
                              onTap: () {
                                if (vm.serverConfig.isConfigured &&
                                    (vm.pendingSyncCount > 0 || vm.lastSyncError != null)) {
                                  vm.syncNow();
                                } else {
                                  Navigator.of(context).push(
                                    CupertinoPageRoute(
                                      builder: (_) => SettingsPage(vm: vm),
                                    ),
                                  );
                                }
                              },
                              behavior: HitTestBehavior.opaque,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 6,
                                    height: 6,
                                    decoration: BoxDecoration(
                                      color: !vm.serverConfig.isConfigured
                                          ? c.ochre
                                          : (vm.lastSyncError != null
                                              ? c.crimson
                                              : (vm.pendingSyncCount > 0
                                                  ? c.ochre
                                                  : c.sage)),
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    !vm.serverConfig.isConfigured
                                        ? '未连服务器 · 点击绑定'
                                        : (vm.pendingSyncCount > 0
                                            ? '待同步 ${vm.pendingSyncCount} 条 · 点击重试'
                                            : (vm.lastSyncError != null
                                                ? '同步异常 · 点击重试'
                                                : '云端已同步')),
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: (!vm.serverConfig.isConfigured ||
                                              vm.pendingSyncCount > 0)
                                          ? c.ochre
                                          : (vm.lastSyncError != null
                                              ? c.crimson
                                              : c.inkTertiary),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        formatMoney(vm.totalActiveValue, privacy: vm.privacyMode),
                        style: TextStyle(
                          fontSize: 34,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.9,
                          height: 1.05,
                          color: c.ink,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          _scopeButton(
                            context,
                            label:
                                '日均 ${formatMoney(vm.totalDailyCost, decimals: 1, privacy: vm.privacyMode)}',
                            selected: vm.scope == StatusScope.active,
                            onTap: () => vm.setScope(StatusScope.active),
                          ),
                          _dotDivider(c),
                          _scopeButton(
                            context,
                            label: '闲置 ${vm.idleCount}',
                            selected: vm.scope == StatusScope.idle,
                            highlightColor: c.ochre,
                            onTap: () => vm.setScope(
                              vm.scope == StatusScope.idle
                                  ? StatusScope.active
                                  : StatusScope.idle,
                            ),
                          ),
                          _dotDivider(c),
                          _scopeButton(
                            context,
                            label: '已退役 ${vm.retiredCount}',
                            selected: vm.scope == StatusScope.retired,
                            onTap: () => vm.setScope(
                              vm.scope == StatusScope.retired
                                  ? StatusScope.active
                                  : StatusScope.retired,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),

              // Understated Horizontal Text Category Tabs
              SliverToBoxAdapter(
                child: Container(
                  decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: c.hairline, width: 0.6)),
                  ),
                  height: 36,
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    scrollDirection: Axis.horizontal,
                    itemCount: vm.allCategoryTabs.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 22),
                    itemBuilder: (context, idx) {
                      final cat = vm.allCategoryTabs[idx];
                      final selected = vm.category == cat;
                      return GestureDetector(
                        onTap: () => vm.setCategory(cat),
                        behavior: HitTestBehavior.opaque,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              cat,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight:
                                    selected ? FontWeight.w600 : FontWeight.w400,
                                color: selected ? c.ink : c.inkTertiary,
                              ),
                            ),
                            Container(
                              width: 16,
                              height: 2,
                              decoration: BoxDecoration(
                                color: selected ? c.ink : Colors.transparent,
                                borderRadius: BorderRadius.circular(1),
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

              // Empty or Catalog
              if (items.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            vm.allItems.isEmpty ? '万物有归处' : '暂无符合筛选的物品',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                              color: c.inkSecondary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            vm.allItems.isEmpty
                                ? '点击右下角 + 记录你的第一件真实物品'
                                : '试试切换上方的分类或状态筛选',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 12.5, color: c.inkTertiary),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else if (vm.gridLayout)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 108),
                  sliver: SliverGrid(
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                      childAspectRatio: 0.78,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (context, i) => _GridItemCard(
                        item: items[i],
                        vm: vm,
                        onTap: () => _openDetail(items[i].id),
                      ),
                      childCount: items.length,
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 108),
                  sliver: SliverToBoxAdapter(
                    child: HairlineCard(
                      radius: 20,
                      child: Column(
                        children: [
                          for (var i = 0; i < items.length; i++)
                            _ListItemRow(
                              item: items[i],
                              vm: vm,
                              showDivider: i > 0,
                              onTap: () => _openDetail(items[i].id),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildTopBar(DuwuColors c, AppViewModel vm) {
    return Row(
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onLongPress: () {
            HapticFeedback.mediumImpact();
            Navigator.of(context).push(
              CupertinoPageRoute(
                builder: (_) => HiddenItemsPage(vm: vm),
              ),
            );
          },
          child: Text(
            '渡物',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.4,
              color: c.ink,
            ),
          ),
        ),
        const Spacer(),
        IconButton(
          icon: Icon(Icons.link_rounded, size: 20, color: c.inkSecondary),
          visualDensity: VisualDensity.compact,
          onPressed: () => Navigator.of(context).push(
            CupertinoPageRoute(
              builder: (_) => OrderImportPage(vm: vm),
            ),
          ),
          tooltip: '电商链接导入',
        ),
        IconButton(
          icon: Icon(Icons.search_rounded, size: 21, color: c.inkSecondary),
          visualDensity: VisualDensity.compact,
          onPressed: () => setState(() => _searching = true),
          tooltip: '搜索',
        ),
        IconButton(
          icon: Icon(Icons.ios_share_rounded, size: 19, color: c.inkSecondary),
          visualDensity: VisualDensity.compact,
          onPressed: () => Navigator.of(context).push(
            CupertinoPageRoute(
              builder: (_) => SharePosterPage(vm: vm),
            ),
          ),
          tooltip: '长图分享',
        ),
        IconButton(
          icon: Icon(
            vm.gridLayout
                ? Icons.view_agenda_outlined
                : Icons.grid_view_rounded,
            size: 20,
            color: c.inkSecondary,
          ),
          visualDensity: VisualDensity.compact,
          onPressed: vm.toggleLayout,
          tooltip: '切换视图',
        ),
        IconButton(
          icon: Icon(Icons.tune_rounded, size: 20, color: c.inkSecondary),
          visualDensity: VisualDensity.compact,
          onPressed: () => _showSortSheet(context, vm),
          tooltip: '排序与设置',
        ),
      ],
    );
  }

  Widget _buildSearchBar(DuwuColors c, AppViewModel vm) {
    return Row(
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
                      hintText: '搜名称、品牌、房间、渠道、序列号或备注',
                      hintStyle: TextStyle(fontSize: 13.5, color: c.inkTertiary),
                      border: InputBorder.none,
                      isDense: true,
                    ),
                    onChanged: vm.setSearchQuery,
                  ),
                ),
              ],
            ),
          ),
        ),
        TextButton(
          onPressed: () {
            _searchCtrl.clear();
            vm.setSearchQuery('');
            setState(() => _searching = false);
          },
          child: Text('取消', style: TextStyle(fontSize: 13.5, color: c.inkSecondary)),
        ),
      ],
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

  void _openDetail(String itemId) {
    Navigator.of(context).push(
      CupertinoPageRoute(
        builder: (_) => ItemDetailPage(vm: widget.vm, itemId: itemId),
      ),
    );
  }

  void _showSortSheet(BuildContext context, AppViewModel vm) {
    final c = context.g;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: c.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        final opts = [
          (AssetSortMode.newest, '按购入时间（最新优先）'),
          (AssetSortMode.priceDesc, '按物品总价（从高到低）'),
          (AssetSortMode.dailyDesc, '按日均成本（从高到低）'),
          (AssetSortMode.dailyAsc, '按日均成本（从低到高）'),
        ];
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SheetHandle(),
                Padding(
                  padding: const EdgeInsets.only(top: 6, bottom: 8),
                  child: Text('排序方式',
                      style: TextStyle(fontSize: 12.5, color: c.inkTertiary)),
                ),
                for (final (mode, label) in opts)
                  InkWell(
                    onTap: () {
                      vm.setSortMode(mode);
                      Navigator.pop(ctx);
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      decoration: BoxDecoration(
                        border: Border(top: BorderSide(color: c.hairline, width: 0.6)),
                      ),
                      child: Row(
                        children: [
                          Text(
                            label,
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: vm.sortMode == mode
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                              color: c.ink,
                            ),
                          ),
                          const Spacer(),
                          if (vm.sortMode == mode)
                            Icon(Icons.check_rounded, size: 18, color: c.ink),
                        ],
                      ),
                    ),
                  ),
                Container(
                  padding: const EdgeInsets.only(top: 12),
                  decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: c.hairline, width: 0.6)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      TextButton(
                        onPressed: () {
                          Navigator.pop(ctx);
                          Navigator.of(context).push(
                            CupertinoPageRoute(
                              builder: (_) => SettingsPage(vm: vm),
                            ),
                          );
                        },
                        child: Text('自托管服务器与备份',
                            style: TextStyle(fontSize: 13.5, color: c.ink)),
                      ),
                      TextButton(
                        onPressed: () {
                          vm.cycleThemeMode();
                          Navigator.pop(ctx);
                        },
                        child: Text(
                          '外观：${vm.themeModeLabel}',
                          style: TextStyle(fontSize: 13.5, color: c.inkSecondary),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _GridItemCard extends StatelessWidget {
  const _GridItemCard({
    required this.item,
    required this.vm,
    required this.onTap,
  });

  final AssetItem item;
  final AppViewModel vm;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    final daily = item.dailyCost();
    final days = item.heldDays();
    final warn = item.needsAttention();

    return HairlineCard(
      radius: 18,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Padding(
              padding: c.isDark
                  ? const EdgeInsets.fromLTRB(8, 8, 8, 0)
                  : EdgeInsets.zero,
              child: ProductPhotoStage(
                imageUrl: item.imageUrl,
                serverBaseUrl: vm.serverConfig.baseUrl,
                borderRadius: BorderRadius.circular(c.isDark ? 12 : 0),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        item.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          color: c.ink,
                        ),
                      ),
                    ),
                    if (warn) ...[
                      const SizedBox(width: 5),
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: c.ochre,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '$days 天',
                      style: TextStyle(
                        fontSize: 12,
                        color: c.inkTertiary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    Text(
                      '${formatMoney(daily, decimals: daily < 10 ? 2 : 1, privacy: vm.privacyMode)}/天',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: c.inkSecondary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ListItemRow extends StatelessWidget {
  const _ListItemRow({
    required this.item,
    required this.vm,
    required this.showDivider,
    required this.onTap,
  });

  final AssetItem item;
  final AppViewModel vm;
  final bool showDivider;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    final daily = item.dailyCost();
    final days = item.heldDays();

    return InkWell(
      onTap: onTap,
      child: Container(
        decoration: showDivider
            ? BoxDecoration(border: Border(top: BorderSide(color: c.hairline, width: 0.6)))
            : null,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            SizedBox(
              width: 54,
              height: 54,
              child: ProductPhotoStage(
                imageUrl: item.imageUrl,
                serverBaseUrl: vm.serverConfig.baseUrl,
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          item.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: c.ink,
                          ),
                        ),
                      ),
                      if (item.needsAttention()) ...[
                        const SizedBox(width: 6),
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: c.ochre,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    item.container.isEmpty
                        ? item.room
                        : '${item.room} · ${item.container}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: c.inkTertiary),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '${formatMoney(daily, decimals: daily < 10 ? 2 : 1, privacy: vm.privacyMode)}/天',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    color: c.ink,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '$days 天',
                  style: TextStyle(
                    fontSize: 12,
                    color: c.inkTertiary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
