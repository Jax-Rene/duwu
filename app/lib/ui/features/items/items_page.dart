import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../data/services/server_bind_policy.dart';
import '../../../domain/models/item.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../app_view_model.dart';
import '../settings/settings_page.dart';
import '../share/share_poster_page.dart';
import 'add_item_sheet.dart';
import 'hidden_items_page.dart';
import 'item_detail_page.dart';

class ItemsPage extends StatefulWidget {
  const ItemsPage({
    super.key,
    required this.vm,
    this.searchTrigger,
    this.onOpenSettings,
    this.isActiveTab = true,
  });

  final AppViewModel vm;
  final ValueListenable<int>? searchTrigger;
  final VoidCallback? onOpenSettings;
  final bool isActiveTab;

  @override
  State<ItemsPage> createState() => _ItemsPageState();
}

class _ItemsPageState extends State<ItemsPage> with WidgetsBindingObserver {
  bool _searching = false;
  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode();
  bool _pendingKeyboardShow = false;
  bool _cycleFocusForKeyboard = false;
  int _focusRequestEpoch = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.searchTrigger?.addListener(_onSearchTriggered);
  }

  @override
  void didUpdateWidget(covariant ItemsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.searchTrigger != widget.searchTrigger) {
      oldWidget.searchTrigger?.removeListener(_onSearchTriggered);
      widget.searchTrigger?.addListener(_onSearchTriggered);
    }
    if (oldWidget.isActiveTab && !widget.isActiveTab) {
      _cancelPendingSearchFocus();
      if (_searchFocus.hasFocus) {
        _searchFocus.unfocus();
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _pendingKeyboardShow) {
      _scheduleSearchKeyboardActivation(_focusRequestEpoch);
    }
  }

  bool get _canFocusSearch {
    if (!mounted || !_searching || !widget.isActiveTab) return false;
    if (ShortcutNavigationGuard.hasActiveBlocker) return false;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return false;
    return true;
  }

  void _cancelPendingSearchFocus() {
    _pendingKeyboardShow = false;
    _cycleFocusForKeyboard = false;
    _focusRequestEpoch++;
  }

  void _openSearchFromUserTap() {
    if (_searchCtrl.text != widget.vm.searchQuery) {
      _searchCtrl.text = widget.vm.searchQuery;
    }
    final epoch = ++_focusRequestEpoch;
    _pendingKeyboardShow = true;
    _cycleFocusForKeyboard = _searchFocus.hasFocus;
    if (!_searching) {
      setState(() => _searching = true);
    }
    _scheduleSearchKeyboardActivation(epoch);
  }

  void _onSearchTriggered() {
    if (!mounted || !widget.isActiveTab) return;
    if (ShortcutNavigationGuard.hasActiveBlocker) return;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;

    // Preserve any existing search query when reopening from a widget shortcut.
    if (_searchCtrl.text != widget.vm.searchQuery) {
      _searchCtrl.text = widget.vm.searchQuery;
    }

    final wasAlreadyFocused = _searchFocus.hasFocus;
    final epoch = ++_focusRequestEpoch;
    _pendingKeyboardShow = true;
    _cycleFocusForKeyboard = wasAlreadyFocused;

    if (!_searching) {
      setState(() => _searching = true);
    } else if (wasAlreadyFocused) {
      // Drop any stale pre-background input connection so Android 13 reopens IME.
      _searchFocus.unfocus();
      _cycleFocusForKeyboard = false;
    }

    final lifecycle = WidgetsBinding.instance.lifecycleState;
    final isResumed =
        lifecycle == null || lifecycle == AppLifecycleState.resumed;
    if (isResumed) {
      _scheduleSearchKeyboardActivation(epoch);
    }
  }

  void _scheduleSearchKeyboardActivation(int epoch) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _activateSearchKeyboard(epoch);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _activateSearchKeyboard(int epoch) {
    if (epoch != _focusRequestEpoch) return;
    if (!_canFocusSearch) {
      _cancelPendingSearchFocus();
      return;
    }
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) {
      // Keep pending until Android 13 transitions back to resumed with focus.
      return;
    }
    if (_cycleFocusForKeyboard && _searchFocus.hasFocus) {
      _cycleFocusForKeyboard = false;
      _searchFocus.unfocus();
      _scheduleSearchKeyboardActivation(epoch);
      return;
    }
    _pendingKeyboardShow = false;
    _cycleFocusForKeyboard = false;
    if (!_searchCtrl.selection.isValid) {
      _searchCtrl.selection = TextSelection.collapsed(
        offset: _searchCtrl.text.length,
      );
    }
    _searchFocus.requestFocus();
    unawaited(_showSoftKeyboard());
  }

  Future<void> _showSoftKeyboard() async {
    try {
      await SystemChannels.textInput.invokeMethod<void>('TextInput.show');
    } catch (_) {
      // Ignore if platform text input is unavailable in this environment.
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.searchTrigger?.removeListener(_onSearchTriggered);
    _cancelPendingSearchFocus();
    _searchFocus.dispose();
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
        final serverNotice = _resolveServerStatusNotice(vm);
        return RefreshIndicator(
          color: c.ink,
          backgroundColor: c.surface,
          onRefresh: () async {
            if (vm.serverConfig.isConfigured &&
                !(serverNotice?.replacesSyncStatus ?? false)) {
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
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildAssetStatus(c, vm, serverNotice),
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
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        runSpacing: 6,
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
                      if (serverNotice != null)
                        _buildServerNoticeBanner(c, vm, serverNotice),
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
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (var idx = 0; idx < vm.allCategoryTabs.length; idx++) ...[
                          if (idx > 0) const SizedBox(width: 22),
                          _buildCategoryTab(c, vm, vm.allCategoryTabs[idx]),
                        ],
                      ],
                    ),
                  ),
                ),
              ),

              const SliverToBoxAdapter(child: SizedBox(height: 16)),

              // Empty or Catalog
              if (items.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _buildEmptyState(context, c, vm),
                )
              else if (vm.gridLayout)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 124),
                  sliver: SliverGrid(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                      childAspectRatio: (MediaQuery.sizeOf(context).width < 350 ||
                              MediaQuery.textScalerOf(context).scale(12) > 14)
                          ? 0.60
                          : 0.78,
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
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 124),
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

  void _openSettings(AppViewModel vm) {
    final override = widget.onOpenSettings;
    if (override != null) {
      override();
      return;
    }
    Navigator.of(context).push(
      CupertinoPageRoute(builder: (_) => SettingsPage(vm: vm)),
    );
  }

  _ServerStatusNotice? _resolveServerStatusNotice(AppViewModel vm) {
    final cfg = vm.serverConfig;
    final bound = cfg.isConfigured;
    final warning = vm.serverConfigWarning?.trim();
    final hasWarning = warning != null && warning.isNotEmpty;

    if (!bound) {
      if (hasWarning) {
        return _ServerStatusNotice(
          chipLabel: '凭证受限 · 设置',
          bannerMessage: warning,
          icon: Icons.lock_outline_rounded,
          replacesSyncStatus: true,
        );
      }
      return null;
    }

    final validation = validateServerUrl(
      cfg.baseUrl,
      allowInsecureLanHttp: cfg.allowInsecureLanHttp,
    );
    if (!validation.isAllowed) {
      final pending = vm.pendingSyncCount;
      switch (validation.status) {
        case ServerUrlStatus.requiresLanHttpConfirmation:
          return _ServerStatusNotice(
            chipLabel: '需确认 · 设置',
            bannerMessage: pending > 0
                ? '局域网 HTTP 同步需先确认风险（$pending 条待同步）'
                : '局域网 HTTP 同步需先在设置中确认风险',
            icon: Icons.warning_amber_rounded,
            replacesSyncStatus: true,
          );
        case ServerUrlStatus.publicHttpRejected:
          return const _ServerStatusNotice(
            chipLabel: '需改用 HTTPS',
            bannerMessage: '公网服务器须改用 HTTPS 才能同步',
            icon: Icons.warning_amber_rounded,
            replacesSyncStatus: true,
          );
        default:
          return const _ServerStatusNotice(
            chipLabel: '配置需更新',
            bannerMessage: '服务器地址无效，请在设置中更新',
            icon: Icons.warning_amber_rounded,
            replacesSyncStatus: true,
          );
      }
    }

    if (hasWarning) {
      return _ServerStatusNotice(
        chipLabel: '凭证提醒 · 设置',
        bannerMessage: warning,
        icon: Icons.warning_amber_rounded,
        replacesSyncStatus: false,
      );
    }

    return null;
  }

  Widget _buildServerNoticeBanner(
    DuwuColors c,
    AppViewModel vm,
    _ServerStatusNotice notice,
  ) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Semantics(
        button: true,
        hint: '打开自托管设置',
        child: Material(
          color: c.ochre.withValues(alpha: c.isDark ? 0.14 : 0.10),
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => _openSettings(vm),
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: c.ochre.withValues(alpha: c.isDark ? 0.38 : 0.30),
                  width: 0.8,
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Icon(notice.icon, size: 16, color: c.ochre),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      notice.bannerMessage,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.35,
                        color: c.ink,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '去设置',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: c.ochre,
                        ),
                      ),
                      const SizedBox(width: 1),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 15,
                        color: c.ochre,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAssetStatus(
    DuwuColors c,
    AppViewModel vm,
    _ServerStatusNotice? notice,
  ) {
    final bound = vm.serverConfig.isConfigured;
    final pending = vm.pendingSyncCount;
    final failed = vm.lastSyncError != null;
    final statusReplaced = notice != null && notice.replacesSyncStatus;
    final retry = !statusReplaced && bound && (pending > 0 || failed);
    final status = statusReplaced
        ? notice.chipLabel
        : !bound
        ? '仅存本机 · 绑定'
        : pending > 0
        ? '待同步 $pending 条 · 重试'
        : failed
        ? '同步失败 · 重试'
        : '云端已同步';
    final marker = statusReplaced
        ? c.ochre
        : !bound
        ? c.inkTertiary
        : failed
        ? c.crimson
        : pending > 0
        ? c.ochre
        : c.sage;
    final statusColor = statusReplaced
        ? c.ochre
        : (failed && bound ? c.crimson : c.inkSecondary);

    return Row(
      children: [
        Flexible(
          child: Semantics(
            button: true,
            hint: vm.privacyMode ? '显示金额' : '隐藏金额',
            child: GestureDetector(
              onTap: vm.togglePrivacy,
              behavior: HitTestBehavior.opaque,
              child: SizedBox(
                height: 44,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        '在役总资产 · ${vm.inUseItems.length} 件',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, color: c.inkSecondary),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Icon(
                      vm.privacyMode
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      size: 16,
                      color: c.inkTertiary,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Flexible(
          child: Align(
            alignment: Alignment.centerRight,
            child: vm.syncing
                ? SizedBox.square(
                    dimension: 13,
                    child: CircularProgressIndicator(
                      semanticsLabel: '正在同步',
                      strokeWidth: 1.5,
                      color: c.inkTertiary,
                    ),
                  )
                : Semantics(
                    button: true,
                    hint: retry ? '重试同步' : '打开自托管设置',
                    child: GestureDetector(
                      onTap: () {
                        if (retry) {
                          vm.syncNow();
                          return;
                        }
                        _openSettings(vm);
                      },
                      behavior: HitTestBehavior.opaque,
                      child: SizedBox(
                        height: 44,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (statusReplaced)
                              Icon(notice.icon, size: 14, color: marker)
                            else if (bound)
                              Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  color: marker,
                                  shape: BoxShape.circle,
                                ),
                              )
                            else
                              Icon(Icons.smartphone_rounded, size: 14, color: marker),
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                status,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: statusColor,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildCategoryTab(DuwuColors c, AppViewModel vm, String cat) {
    final selected = vm.category == cat;
    return GestureDetector(
      onTap: () => vm.setCategory(cat),
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              cat,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: selected ? c.ink : c.inkTertiary,
              ),
            ),
            const SizedBox(height: 9),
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
      ),
    );
  }

  Widget _buildEmptyState(
    BuildContext context,
    DuwuColors c,
    AppViewModel vm,
  ) {
    final query = vm.searchQuery.trim();
    final isTrueEmptyAll = vm.allItems.isEmpty &&
        query.isEmpty &&
        vm.category == '全部' &&
        vm.scope == StatusScope.active;

    if (isTrueEmptyAll) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(32, 20, 32, 116),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: c.surfaceSubtle,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: c.hairline, width: 0.7),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    Icons.layers_outlined,
                    size: 24,
                    color: c.inkSecondary,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  '万物有归处',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.2,
                    color: c.ink,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '记下价格和购入日期，看看每天花了多少钱。',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.55,
                    color: c.inkSecondary,
                  ),
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: c.actionBg,
                    foregroundColor: c.actionFg,
                    elevation: 0,
                    minimumSize: const Size(168, 48),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 12,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: () => showAddItemSheet(context, vm),
                  icon: const Icon(Icons.add_rounded, size: 19),
                  label: const Text(
                    '手动添加',
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  '点右下角 + 也可以拍照或导入链接',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: c.inkTertiary),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final String title;
    final String subtitle;
    final String actionLabel;
    final VoidCallback onAction;

    if (query.isNotEmpty) {
      title = '未找到「$query」';
      subtitle = '试试换个名称、品牌或房间关键词，或清空搜索查看全部物品';
      actionLabel = '清空搜索';
      onAction = () {
        _cancelPendingSearchFocus();
        _searchFocus.unfocus();
        _searchCtrl.clear();
        vm.setSearchQuery('');
        setState(() => _searching = false);
      };
    } else if (vm.category != '全部') {
      final scopeNoun = vm.scope == StatusScope.idle
          ? '闲置物品'
          : (vm.scope == StatusScope.retired ? '已退役物品' : '物品');
      title = '「${vm.category}」分类下暂无$scopeNoun';
      subtitle = vm.allItems.isEmpty
          ? '目前还没有记录任何物品，返回全部可开始记录'
          : '试试切换到其他分类，或查看全部物品';
      if (vm.scope != StatusScope.active) {
        actionLabel = '重置筛选';
        onAction = () {
          vm.setCategory('全部');
          vm.setScope(StatusScope.active);
        };
      } else {
        actionLabel = '查看全部分类';
        onAction = () => vm.setCategory('全部');
      }
    } else if (vm.scope == StatusScope.idle) {
      title = '暂无闲置物品';
      subtitle = '当前没有标记为闲置的物品';
      actionLabel = '返回在役物品';
      onAction = () => vm.setScope(StatusScope.active);
    } else if (vm.scope == StatusScope.retired) {
      title = '暂无已退役物品';
      subtitle = '物品在详情页完成退役或转卖结算后会归档在这里';
      actionLabel = '返回在役物品';
      onAction = () => vm.setScope(StatusScope.active);
    } else {
      title = '当前没有在役物品';
      subtitle = '已记录的 ${vm.retiredCount} 件物品均已退役';
      actionLabel = '查看已退役';
      onAction = () => vm.setScope(StatusScope.retired);
    }

    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(32, 20, 32, 116),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w600,
                  color: c.ink,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.5,
                  color: c.inkSecondary,
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.tonal(
                style: FilledButton.styleFrom(
                  backgroundColor: c.surfaceSubtle,
                  foregroundColor: c.ink,
                  elevation: 0,
                  minimumSize: const Size(128, 42),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 10,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: onAction,
                child: Text(
                  actionLabel,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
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
          icon: Icon(Icons.search_rounded, size: 21, color: c.inkSecondary),
          visualDensity: VisualDensity.compact,
          onPressed: _openSearchFromUserTap,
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
            constraints: const BoxConstraints(minHeight: 40),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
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
                    focusNode: _searchFocus,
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
            _cancelPendingSearchFocus();
            _searchFocus.unfocus();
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
        settings: const RouteSettings(
          name: ShortcutNavigationGuard.itemDetailRouteName,
        ),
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
                          _openSettings(vm);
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

class _ServerStatusNotice {
  const _ServerStatusNotice({
    required this.chipLabel,
    required this.bannerMessage,
    required this.icon,
    required this.replacesSyncStatus,
  });

  final String chipLabel;
  final String bannerMessage;
  final IconData icon;

  /// When true, the top-right status links to settings instead of exposing an
  /// unworkable sync retry or a misleading local-only label.
  final bool replacesSyncStatus;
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
                category: item.category,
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
                        maxLines: 2,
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
                SizedBox(
                  width: double.infinity,
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 6,
                    runSpacing: 2,
                    children: [
                      Text(
                        '$days 天',
                        style: TextStyle(
                          fontSize: 12,
                          color: c.inkTertiary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '${formatMoney(daily, decimals: daily < 10 ? 2 : 1, privacy: vm.privacyMode)}/天',
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: c.inkSecondary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                  ),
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
                category: item.category,
                compact: true,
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
