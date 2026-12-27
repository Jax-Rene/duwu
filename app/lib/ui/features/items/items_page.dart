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
import 'catalog_settings.dart';
import 'hidden_items_page.dart';
import 'item_catalog.dart';
import 'item_detail_page.dart';
import 'private_catalog_route.dart';

class ItemsPage extends StatefulWidget {
  const ItemsPage({
    super.key,
    required this.vm,
    this.searchTrigger,
    this.onOpenSettings,
    this.isActiveTab = true,
    this.navigationEpoch = 0,
  });

  final AppViewModel vm;
  final ValueListenable<int>? searchTrigger;
  final VoidCallback? onOpenSettings;
  final bool isActiveTab;
  final int navigationEpoch;

  @override
  State<ItemsPage> createState() => _ItemsPageState();
}

class _ItemsPageState extends State<ItemsPage> with WidgetsBindingObserver {
  final _scroll = ScrollController();

  // Preview filters never enter the shared model or its public search history.
  final _preview = ValueNotifier(false);
  StatusScope _previewScope = StatusScope.active;
  String _previewCategory = '全部';
  String _previewQuery = '';
  StatusScope get _scope => _preview.value ? _previewScope : widget.vm.scope;
  String get _category =>
      _preview.value ? _previewCategory : widget.vm.category;
  String get _query => _preview.value ? _previewQuery : widget.vm.searchQuery;

  void _setScope(StatusScope scope) {
    if (!_preview.value) return widget.vm.setScope(scope);
    setState(() => _previewScope = scope);
  }

  void _setCategory(String category) {
    if (!_preview.value) return widget.vm.setCategory(category);
    setState(() => _previewCategory = category);
  }

  void _setQuery(String query) {
    if (!_preview.value) return widget.vm.setSearchQuery(query);
    setState(() => _previewQuery = query);
  }

  void _setPreview(bool enabled) {
    if (!mounted || _preview.value == enabled) return;
    _cancelPendingSearchFocus();
    _searchFocus.unfocus();
    if (_scroll.hasClients && _scroll.offset > 0) _scroll.jumpTo(0);
    setState(() {
      _searching = false;
      _previewQuery = '';
      _previewCategory = '全部';
      final hidden = enabled ? widget.vm.hiddenItems : const <AssetItem>[];
      _previewScope =
          hidden.isNotEmpty &&
              hidden.every((i) => i.status == ItemStatus.retired)
          ? StatusScope.retired
          : StatusScope.active;
      _preview.value = enabled;
      _searchCtrl.text = _query;
    });
  }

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
    if (widget.navigationEpoch != oldWidget.navigationEpoch) {
      _setPreview(false);
    }
    if (oldWidget.isActiveTab && !widget.isActiveTab) {
      _setPreview(false);
      _cancelPendingSearchFocus();
      if (_searchFocus.hasFocus) {
        _searchFocus.unfocus();
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _setPreview(false);
    }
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
    if (_searchCtrl.text != _query) {
      _searchCtrl.text = _query;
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

    _setPreview(false);
    // Preserve any existing search query when reopening from a widget shortcut.
    if (_searchCtrl.text != _query) {
      _searchCtrl.text = _query;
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
    _scroll.dispose();
    _preview.dispose();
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
        final preview = _preview.value;
        final tabs = preview
            ? <String>{
                ...vm.allCategoryTabs,
                for (final item in vm.hiddenItems)
                  if (item.category.trim().isNotEmpty) item.category.trim(),
              }.toList()
            : vm.allCategoryTabs;
        if (preview && !tabs.contains(_previewCategory)) {
          _previewCategory = '全部';
        }
        final items = preview
            ? filterCatalogItems(
                vm.rawAllItems,
                scope: _scope,
                category: _category,
                query: _query,
                sortMode: vm.sortMode,
              )
            : vm.filteredItems;
        final serverNotice = _resolveServerStatusNotice(vm);
        return SafeArea(
          bottom: false,
          child: RefreshIndicator(
            color: c.ink,
            backgroundColor: c.surface,
            onRefresh: () async {
              if (vm.serverConfig.isConfigured &&
                  !(serverNotice?.replacesSyncStatus ?? false)) {
                await vm.syncNow();
              }
            },
            child: CustomScrollView(
              controller: _scroll,
              physics: const AlwaysScrollableScrollPhysics(
                parent: BouncingScrollPhysics(),
              ),
              slivers: [
                // Clean Native Header
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
                    child: _searching
                        ? _buildSearchBar(c, vm)
                        : _buildTopBar(c, vm),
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
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            formatMoney(
                              vm.totalActiveValue,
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
                          runSpacing: 6,
                          children: [
                            _scopeButton(
                              context,
                              label:
                                  '日均 ${formatMoney(vm.totalDailyCost, decimals: 1, privacy: vm.privacyMode)}',
                              selected: _scope == StatusScope.active,
                              onTap: () => _setScope(StatusScope.active),
                            ),
                            _dotDivider(c),
                            _scopeButton(
                              context,
                              label:
                                  '闲置 ${vm.idleCount + (preview ? vm.hiddenIdleCount : 0)}',
                              selected: _scope == StatusScope.idle,
                              highlightColor: c.ochre,
                              onTap: () => _setScope(
                                _scope == StatusScope.idle
                                    ? StatusScope.active
                                    : StatusScope.idle,
                              ),
                            ),
                            _dotDivider(c),
                            _scopeButton(
                              context,
                              label:
                                  '已退役 ${vm.retiredCount + (_preview.value ? vm.hiddenRetiredCount : 0)}',
                              selected: _scope == StatusScope.retired,
                              onTap: () => _setScope(
                                _scope == StatusScope.retired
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

                if (preview)
                  PinnedHeaderSliver(
                    child: ColoredBox(
                      color: c.canvas,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                        child: Material(
                          color: c.sage.withValues(alpha: 0.09),
                          borderRadius: BorderRadius.circular(14),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () => _setPreview(false),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 12,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.visibility_outlined,
                                    size: 17,
                                    color: c.sage,
                                  ),
                                  const SizedBox(width: 9),
                                  Expanded(
                                    child: Text(
                                      vm.hiddenItems.isEmpty
                                          ? '还没有隐藏物品'
                                          : '已显示隐藏物品',
                                      style: TextStyle(
                                        color: c.sage,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    '收起',
                                    style: TextStyle(
                                      color: c.sage,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Icon(
                                    Icons.expand_less_rounded,
                                    size: 18,
                                    color: c.sage,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                // Understated Horizontal Text Category Tabs
                SliverToBoxAdapter(
                  child: Container(
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(color: c.hairline, width: 0.6),
                      ),
                    ),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (var idx = 0; idx < tabs.length; idx++) ...[
                            if (idx > 0) const SizedBox(width: 22),
                            _buildCategoryTab(c, vm, tabs[idx]),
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
                else
                  ItemCatalog(
                    vm: vm,
                    items: items,
                    onOpen: _openDetail,
                    bottomPadding: MediaQuery.paddingOf(context).bottom + 104,
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _openSettings(AppViewModel vm) {
    _setPreview(false);
    final override = widget.onOpenSettings;
    if (override != null) {
      override();
      return;
    }
    Navigator.of(
      context,
    ).push(CupertinoPageRoute(builder: (_) => SettingsPage(vm: vm)));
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
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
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
                              Icon(
                                Icons.smartphone_rounded,
                                size: 14,
                                color: marker,
                              ),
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
    final selected = _category == cat;
    return GestureDetector(
      onTap: () => _setCategory(cat),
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

  Widget _buildEmptyState(BuildContext context, DuwuColors c, AppViewModel vm) {
    final query = _query.trim();
    final isTrueEmptyAll =
        (_preview.value ? vm.rawAllItems : vm.allItems).isEmpty &&
        query.isEmpty &&
        _category == '全部' &&
        _scope == StatusScope.active;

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
        _setQuery('');
        setState(() => _searching = false);
      };
    } else if (_category != '全部') {
      final scopeNoun = _scope == StatusScope.idle
          ? '闲置物品'
          : (_scope == StatusScope.retired ? '已退役物品' : '物品');
      title = '「$_category」分类下暂无$scopeNoun';
      subtitle = (_preview.value ? vm.rawAllItems : vm.allItems).isEmpty
          ? '目前还没有记录任何物品，返回全部可开始记录'
          : '试试切换到其他分类，或查看全部物品';
      if (_scope != StatusScope.active) {
        actionLabel = '重置筛选';
        onAction = () {
          _setCategory('全部');
          _setScope(StatusScope.active);
        };
      } else {
        actionLabel = '查看全部分类';
        onAction = () => _setCategory('全部');
      }
    } else if (_scope == StatusScope.idle) {
      title = '暂无闲置物品';
      subtitle = '当前没有标记为闲置的物品';
      actionLabel = '返回在役物品';
      onAction = () => _setScope(StatusScope.active);
    } else if (_scope == StatusScope.retired) {
      title = '暂无已退役物品';
      subtitle = '物品在详情页完成退役或转卖结算后会归档在这里';
      actionLabel = '返回在役物品';
      onAction = () => _setScope(StatusScope.active);
    } else {
      title = '当前没有在役物品';
      subtitle =
          '已记录的 ${vm.retiredCount + (_preview.value ? vm.hiddenRetiredCount : 0)} 件物品均已退役';
      actionLabel = '查看已退役';
      onAction = () => _setScope(StatusScope.retired);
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
    final compact =
        MediaQuery.sizeOf(context).width < 350 ||
        MediaQuery.textScalerOf(context).scale(14) > 19;
    return Row(
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onLongPress: () {
            HapticFeedback.mediumImpact();
            _openHiddenManager();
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
          onPressed: () {
            _setPreview(false);
            Navigator.of(
              context,
            ).push(CupertinoPageRoute(builder: (_) => SharePosterPage(vm: vm)));
          },
          tooltip: '长图分享',
        ),
        if (!compact)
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
        const SizedBox(width: 4),
        Tooltip(
          message: '排序与设置',
          child: TextButton.icon(
            onPressed: _openCatalogSettings,
            style: TextButton.styleFrom(
              backgroundColor: c.surfaceSubtle,
              foregroundColor: c.ink,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              minimumSize: const Size(0, 38),
              shape: const StadiumBorder(),
            ),
            icon: Icon(
              Icons.tune_rounded,
              size: 18,
              color: _preview.value ? c.sage : c.ink,
            ),
            label: const Text(
              '设置',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
            ),
          ),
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
                      hintStyle: TextStyle(
                        fontSize: 13.5,
                        color: c.inkTertiary,
                      ),
                      border: InputBorder.none,
                      isDense: true,
                    ),
                    onChanged: _setQuery,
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
            _setQuery('');
            setState(() => _searching = false);
          },
          child: Text(
            '取消',
            style: TextStyle(fontSize: 13.5, color: c.inkSecondary),
          ),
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
    const settings = RouteSettings(
      name: ShortcutNavigationGuard.itemDetailRouteName,
    );
    Widget buildDetail(BuildContext context) =>
        ItemDetailPage(vm: widget.vm, itemId: itemId);
    if (_preview.value && widget.vm.findItemById(itemId)?.hidden == true) {
      unawaited(
        openPrivateCatalogPage(context, buildDetail, settings: settings),
      );
    } else {
      Navigator.of(
        context,
      ).push(CupertinoPageRoute(settings: settings, builder: buildDetail));
    }
  }

  Future<void> _openCatalogSettings() async {
    final destination = await showCatalogSettings(
      context,
      vm: widget.vm,
      showingHidden: _preview,
      onShowHidden: _setPreview,
    );
    if (!mounted || !widget.isActiveTab) return;
    switch (destination) {
      case CatalogDestination.server:
        _openSettings(widget.vm);
      case CatalogDestination.hidden:
        _openHiddenManager();
      case null:
        break;
    }
  }

  void _openHiddenManager() {
    _setPreview(false);
    unawaited(
      openPrivateCatalogPage(context, (_) => HiddenItemsPage(vm: widget.vm)),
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
