import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../app_view_model.dart';

enum CatalogDestination { server, hidden }

/// The route reads the live preview flag from the page. No hidden-item
/// visibility preference is persisted in the shared view model.
Future<CatalogDestination?> showCatalogSettings(
  BuildContext context, {
  required AppViewModel vm,
  required ValueListenable<bool> showingHidden,
  required ValueChanged<bool> onShowHidden,
}) {
  final panel = _CatalogSettings(
    vm: vm,
    showingHidden: showingHidden,
    onShowHidden: onShowHidden,
  );
  if (MediaQuery.sizeOf(context).width >= 600) {
    return showDialog<CatalogDestination>(
      context: context,
      barrierColor: Colors.black26,
      useSafeArea: true,
      builder: (ctx) => Dialog(
        alignment: Alignment.topRight,
        insetPadding: const EdgeInsets.all(16),
        constraints: const BoxConstraints(maxWidth: 400),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        clipBehavior: Clip.antiAlias,
        backgroundColor: ctx.g.canvas,
        child: panel,
      ),
    );
  }
  return showModalBottomSheet<CatalogDestination>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    clipBehavior: Clip.antiAlias,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
    ),
    builder: (ctx) => ColoredBox(
      key: const Key('catalog_sheet_background'),
      color: ctx.g.canvas,
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * .90,
          ),
          child: panel,
        ),
      ),
    ),
  );
}

class _CatalogSettings extends StatelessWidget {
  const _CatalogSettings({
    required this.vm,
    required this.showingHidden,
    required this.onShowHidden,
  });

  final AppViewModel vm;
  final ValueListenable<bool> showingHidden;
  final ValueChanged<bool> onShowHidden;

  static const _sortLabels = {
    AssetSortMode.newest: '最近购入',
    AssetSortMode.priceDesc: '总价从高到低',
    AssetSortMode.dailyDesc: '日均成本从高到低',
    AssetSortMode.dailyAsc: '日均成本从低到高',
  };

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    final nav = Navigator.of(context);
    Widget group(List<Widget> rows) => Material(
      color: c.surface,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (index, row) in rows.indexed) ...[
            if (index > 0)
              Divider(color: c.hairline, height: 1, indent: 48, endIndent: 14),
            row,
          ],
        ],
      ),
    );
    Widget row(
      IconData icon,
      String title, {
      String? subtitle,
      String? value,
      Widget? trailing,
      VoidCallback? onTap,
    }) {
      final compact =
          MediaQuery.textScalerOf(context).scale(14) > 17 ||
          MediaQuery.sizeOf(context).width < 370;
      final detail = subtitle ?? (compact ? value : null);
      return InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 54),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Icon(icon, color: c.inkSecondary, size: 20),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          color: c.ink,
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if (detail != null) ...[
                        const SizedBox(height: 3),
                        Text(
                          detail,
                          style: TextStyle(
                            color: c.inkTertiary,
                            fontSize: 12,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (value != null && !compact)
                  Text(
                    value,
                    style: TextStyle(color: c.inkSecondary, fontSize: 13),
                  ),
                trailing ??
                    Icon(
                      Icons.chevron_right_rounded,
                      color: c.inkTertiary,
                      size: 19,
                    ),
              ],
            ),
          ),
        ),
      );
    }

    Widget toggle(
      IconData icon,
      String title,
      bool value,
      ValueChanged<bool> change, {
      String? subtitle,
    }) {
      return MergeSemantics(
        child: row(
          icon,
          title,
          subtitle: subtitle,
          onTap: () => change(!value),
          trailing: CupertinoSwitch(
            activeTrackColor: c.sage,
            value: value,
            onChanged: change,
          ),
        ),
      );
    }

    return ListenableBuilder(
      listenable: Listenable.merge([vm, showingHidden]),
      builder: (context, _) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 10, 10, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '设置',
                    style: TextStyle(
                      color: c.ink,
                      fontWeight: FontWeight.w600,
                      fontSize: 21,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '关闭设置',
                  onPressed: () => nav.pop(),
                  icon: Icon(
                    Icons.close_rounded,
                    color: c.inkSecondary,
                    size: 21,
                  ),
                ),
              ],
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  group([
                    toggle(
                      Icons.inventory_2_outlined,
                      '显示隐藏物品',
                      showingHidden.value,
                      onShowHidden,
                      subtitle: '仅本次查看，不计入总额和统计',
                    ),
                    toggle(
                      Icons.visibility_off_outlined,
                      '隐藏金额',
                      vm.privacyMode,
                      (_) => vm.togglePrivacy(),
                    ),
                  ]),
                  const SizedBox(height: 14),
                  group([
                    if (MediaQuery.textScalerOf(context).scale(14) > 18)
                      row(
                        Icons.dashboard_outlined,
                        '视图',
                        value: vm.gridLayout ? '瀑布流' : '列表',
                        onTap: vm.toggleLayout,
                        trailing: Icon(
                          Icons.swap_horiz_rounded,
                          color: c.inkTertiary,
                          size: 20,
                        ),
                      )
                    else
                      row(
                        Icons.dashboard_outlined,
                        '视图',
                        trailing: CupertinoSlidingSegmentedControl<bool>(
                          groupValue: vm.gridLayout,
                          backgroundColor: c.surfaceSubtle,
                          thumbColor: c.surface,
                          onValueChanged: (grid) {
                            if (grid != null && grid != vm.gridLayout) {
                              vm.toggleLayout();
                            }
                          },
                          children: {
                            for (final grid in [true, false])
                              grid: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 6,
                                ),
                                child: Text(
                                  grid ? '瀑布流' : '列表',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: vm.gridLayout == grid
                                        ? c.ink
                                        : c.inkSecondary,
                                  ),
                                ),
                              ),
                          },
                        ),
                      ),
                    PopupMenuButton<AssetSortMode>(
                      tooltip: '选择排序方式',
                      initialValue: vm.sortMode,
                      onSelected: vm.setSortMode,
                      color: c.surface,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      itemBuilder: (_) => [
                        for (final entry in _sortLabels.entries)
                          CheckedPopupMenuItem(
                            value: entry.key,
                            checked: vm.sortMode == entry.key,
                            child: Text(
                              entry.value,
                              style: TextStyle(color: c.ink),
                            ),
                          ),
                      ],
                      child: row(
                        Icons.sort_rounded,
                        '排序',
                        value: _sortLabels[vm.sortMode],
                        trailing: Icon(
                          Icons.unfold_more_rounded,
                          size: 19,
                          color: c.inkTertiary,
                        ),
                      ),
                    ),
                    row(
                      Icons.contrast_rounded,
                      '外观',
                      value: vm.themeModeLabel,
                      onTap: vm.cycleThemeMode,
                      trailing: Icon(
                        Icons.sync_rounded,
                        color: c.inkTertiary,
                        size: 18,
                      ),
                    ),
                  ]),
                  const SizedBox(height: 14),
                  group([
                    row(
                      Icons.folder_outlined,
                      '管理隐藏物品',
                      onTap: () => nav.pop(CatalogDestination.hidden),
                    ),
                    row(
                      Icons.dns_outlined,
                      '自托管服务器与备份',
                      onTap: () => nav.pop(CatalogDestination.server),
                    ),
                  ]),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
