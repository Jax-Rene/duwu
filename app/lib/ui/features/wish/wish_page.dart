import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../domain/models/wish.dart';
import '../../core/clipboard.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../app_view_model.dart';
import '../items/add_item_sheet.dart';
import '../items/order_import_page.dart';
import '../settings/settings_page.dart';
import 'wish_price_widgets.dart';

final _reUrl = RegExp(r'https?://[^\s\u4e00-\u9fff「」【】<>"]+');

String? _extractUrlFromReason(String reason) {
  final m = _reUrl.firstMatch(reason);
  if (m == null) return null;
  return m.group(0)?.replaceAll(RegExp(r'[.,;!?)\]}]+$'), '');
}

String _displayReasonWithoutUrl(String reason) {
  return reason.replaceAll(_reUrl, '').replaceAll(RegExp(r'\s+'), ' ').trim();
}

String? _detectEcommercePlatform(String raw) {
  return detectEcommerceSharePlatform(raw) ??
      (_reUrl.hasMatch(raw) ? '电商' : null);
}

/// Validates wish name and price using shared non-negative finite price rules.
({String? nameError, PriceValidationResult price}) validateWishInput(
  String name,
  String priceRaw,
) => (
  nameError: name.trim().isEmpty ? '请填写物品名称' : null,
  price: parseItemPriceInput(priceRaw),
);

class WishPage extends StatefulWidget {
  const WishPage({super.key, required this.vm});

  final AppViewModel vm;

  @override
  State<WishPage> createState() => _WishPageState();
}

enum _WishFilter { all, hit, dropping, ready }

class _WishPageState extends State<WishPage> {
  bool _showArchive = false;
  bool _checkingAll = false;
  _WishFilter _filter = _WishFilter.all;
  final Set<String> _busyWishIds = <String>{};

  AppViewModel get vm => widget.vm;

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _showErrorSnackBar(String message) => _showSnack(message);

  Future<void> _checkAllPrices() async {
    if (_checkingAll) return;
    setState(() => _checkingAll = true);
    try {
      final outcome = await vm.checkAllWishPrices(includeAll: true);
      if (!mounted) return;
      _showSnack(
        '已巡检 ${outcome.checkedCount} 件 · 更新 ${outcome.updatedCount} 条报价'
        '${outcome.hitCount > 0 ? ' · ${outcome.hitCount} 件已达心理价位' : ''}',
      );
    } catch (e) {
      _showErrorSnackBar(
        formatItemSaveError(e, fallback: '批量查价暂未成功，请稍后重试'),
      );
    } finally {
      if (mounted) setState(() => _checkingAll = false);
    }
  }

  List<WishItem> _applyFilter(List<WishItem> list) {
    return switch (_filter) {
      _WishFilter.all => list,
      _WishFilter.hit => list.where((w) => w.isTargetReached).toList(),
      _WishFilter.dropping =>
        list.where((w) => w.priceHistory.length > 1 && w.priceDelta < 0).toList(),
      _WishFilter.ready => list.where((w) => w.isReady()).toList(),
    };
  }

  Future<void> _runWishAction(
    String wishId,
    Future<void> Function() action, {
    required String fallbackError,
  }) async {
    // Prevent duplicate submissions while a local persistence write is in flight.
    if (!_busyWishIds.add(wishId)) return;
    setState(() {});
    try {
      await action();
    } catch (e) {
      _showErrorSnackBar(formatItemSaveError(e, fallback: fallbackError));
    } finally {
      _busyWishIds.remove(wishId);
      if (mounted) setState(() {});
    }
  }

  Future<void> _abandonWish(String wishId) => _runWishAction(
    wishId,
    () => vm.abandonWish(wishId),
    fallbackError: '放弃心愿失败，请稍后重试',
  );

  Future<void> _restoreWish(String wishId) => _runWishAction(
    wishId,
    () async {
      await vm.restoreWish(wishId);
      _showSnack('已恢复到心愿单');
    },
    fallbackError: '恢复心愿失败，请稍后重试',
  );

  Future<void> _deleteWish(String wishId) => _runWishAction(
    wishId,
    () => vm.deleteWish(wishId),
    fallbackError: '删除归档记录失败，请稍后重试',
  );

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    return ListenableBuilder(
      listenable: vm,
      builder: (context, _) {
        final list = vm.wishes;
        final filtered = _applyFilter(list);
        final archived = vm.archivedWishes;
        return CustomScrollView(
          physics: const BouncingScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '心愿',
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w600,
                                letterSpacing: -0.4,
                                color: c.ink,
                              ),
                            ),
                          ),
                          if (list.isNotEmpty)
                            TextButton.icon(
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                                minimumSize: const Size(0, 32),
                                backgroundColor: c.surfaceSubtle,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              onPressed: _checkingAll ? null : _checkAllPrices,
                              icon: _checkingAll
                                  ? SizedBox(
                                      width: 12,
                                      height: 12,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 1.8,
                                        color: c.ink,
                                      ),
                                    )
                                  : Icon(
                                      Icons.refresh_rounded,
                                      size: 14,
                                      color: c.inkSecondary,
                                    ),
                              label: Text(
                                _checkingAll ? '巡检中' : '巡检价格',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: c.inkSecondary,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            '理性放弃 ${vm.resistedCount} 件，已省下',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: c.inkTertiary,
                            ),
                          ),
                          Text(
                            formatMoney(
                              vm.savedAmount,
                              privacy: vm.privacyMode,
                            ),
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: c.sage,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (list.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              for (final f in const [
                                (_WishFilter.all, '全部'),
                                (_WishFilter.hit, '已达好价'),
                                (_WishFilter.dropping, '降价中'),
                                (_WishFilter.ready, '冷静期满'),
                              ])
                                Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: ChoiceChip(
                                    label: Text(f.$2),
                                    selected: _filter == f.$1,
                                    onSelected: (_) =>
                                        setState(() => _filter = f.$1),
                                    selectedColor: c.actionBg,
                                    backgroundColor: c.surfaceSubtle,
                                    labelStyle: TextStyle(
                                      fontSize: 12,
                                      color: _filter == f.$1
                                          ? c.actionFg
                                          : c.inkSecondary,
                                    ),
                                    side: BorderSide.none,
                                    showCheckmark: false,
                                    visualDensity: VisualDensity.compact,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            if (list.isEmpty && archived.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Text(
                    '心愿单为空，点击右下角添加或粘贴商品链接',
                    style: TextStyle(fontSize: 13.5, color: c.inkTertiary),
                  ),
                ),
              )
            else ...[
              if (list.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 24, 20, 16),
                    child: Center(
                      child: Text(
                        '当前没有等待冷静的心愿',
                        style: TextStyle(fontSize: 13.5, color: c.inkTertiary),
                      ),
                    ),
                  ),
                )
              else if (filtered.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 24, 20, 16),
                    child: Center(
                      child: Text(
                        '当前筛选下暂无心愿',
                        style: TextStyle(fontSize: 13.5, color: c.inkTertiary),
                      ),
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                  sliver: SliverList.separated(
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (context, idx) =>
                        _wishCard(context, filtered[idx]),
                  ),
                ),
              if (archived.isNotEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 124),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () =>
                              setState(() => _showArchive = !_showArchive),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Row(
                              children: [
                                Text(
                                  '历史心愿归档（${archived.length}）',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w500,
                                    color: c.inkTertiary,
                                  ),
                                ),
                                const Spacer(),
                                Icon(
                                  _showArchive
                                      ? Icons.keyboard_arrow_up_rounded
                                      : Icons.keyboard_arrow_down_rounded,
                                  size: 18,
                                  color: c.inkTertiary,
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (_showArchive) ...[
                          const SizedBox(height: 6),
                          HairlineCard(
                            radius: 18,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                for (var i = 0; i < archived.length; i++)
                                  _archivedWishTile(
                                    context,
                                    archived[i],
                                    i > 0,
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                )
              else
                const SliverToBoxAdapter(child: SizedBox(height: 118)),
            ],
          ],
        );
      },
    );
  }

  Widget _archivedWishTile(BuildContext context, WishItem w, bool divider) {
    final c = context.g;
    final abandoned = w.status == WishStatus.abandoned;
    final busy = _busyWishIds.contains(w.id);
    return Container(
      decoration: divider
          ? BoxDecoration(
              border: Border(top: BorderSide(color: c.hairline, width: 0.6)),
            )
          : null,
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  w.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    height: 1.35,
                    color: c.inkSecondary,
                    decoration: abandoned ? TextDecoration.lineThrough : null,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                formatMoney(w.currentPrice, privacy: vm.privacyMode),
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: abandoned ? c.sage : c.ink,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: abandoned
                            ? c.sage.withValues(alpha: 0.12)
                            : c.surfaceSubtle,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        abandoned ? '已拔草省下' : '已入手',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w500,
                          color: abandoned ? c.sage : c.inkTertiary,
                        ),
                      ),
                    ),
                    Text(
                      '${w.createdDate} · ${w.category}',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: c.inkTertiary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  minimumSize: const Size(0, 30),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: busy ? null : () => _restoreWish(w.id),
                child: Text(
                  '恢复',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: busy
                        ? c.inkSecondary.withValues(alpha: 0.45)
                        : c.inkSecondary,
                  ),
                ),
              ),
              const SizedBox(width: 2),
              IconButton(
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 30,
                  height: 30,
                ),
                style: IconButton.styleFrom(
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: Icon(
                  Icons.close_rounded,
                  size: 16,
                  color: busy
                      ? c.inkTertiary.withValues(alpha: 0.45)
                      : c.inkTertiary,
                ),
                tooltip: '删除归档记录',
                onPressed: busy ? null : () => _deleteWish(w.id),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _wishCard(BuildContext context, WishItem w) {
    final c = context.g;
    final busy = _busyWishIds.contains(w.id);
    final waited = w.waitedDays();
    final ready = w.isReady();
    final progress = w.progress();
    final savedUrl = w.effectiveSourceUrl.isNotEmpty
        ? w.effectiveSourceUrl
        : _extractUrlFromReason(w.reason);
    final cleanReason = _displayReasonWithoutUrl(w.reason);
    final privacy = vm.privacyMode;
    final showPriceRow =
        w.monitorEnabled || w.hasTargetPrice || w.priceHistory.length > 1;
    final (Color badgeColor, String badgeText) = w.isDualReady()
        ? (c.sage, '双达标 · 可入手')
        : w.isTargetReached
        ? (c.ochre, '好价 · 冷静中')
        : w.lastCheckStatus == 'blocked'
        ? (c.ochre, '链接受限 · 可补价')
        : w.lastCheckStatus == 'ai_fallback'
        ? (c.ochre, 'AI 参考价')
        : w.hasTargetPrice
        ? (c.inkSecondary, '目标 ${formatMoney(w.targetPrice, privacy: privacy)}')
        : (c.inkSecondary, '价格监控中');

    return HairlineCard(
      radius: 20,
      padding: EdgeInsets.zero,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: busy ? null : () => showWishPriceDetailSheet(context, vm, w.id),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 58,
                    height: 58,
                    child: ProductPhotoStage(
                      imageUrl: w.imageUrl.isEmpty
                          ? 'asset:assets/samples/camera_360.jpg'
                          : w.imageUrl,
                      serverBaseUrl: vm.serverConfig.baseUrl,
                      fit: BoxFit.contain,
                      thumbnailWidth: 240,
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Text(
                                w.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w500,
                                  color: c.ink,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  formatMoney(w.currentPrice, privacy: privacy),
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    color: c.ink,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                                if (!privacy &&
                                    w.priceHistory.length > 1 &&
                                    w.priceDelta != 0)
                                  Text(
                                    w.priceDelta < 0
                                        ? '↓${formatMoney(w.priceDelta.abs())} (${w.priceDeltaPercent.toStringAsFixed(0)}%)'
                                        : '↑${formatMoney(w.priceDelta)}',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w500,
                                      color: w.priceDelta < 0
                                          ? c.sage
                                          : c.crimson,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                        if (cleanReason.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            cleanReason,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              height: 1.45,
                              color: c.inkSecondary,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              if (showPriceRow) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    Flexible(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: badgeColor.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          badgeText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            color: badgeColor,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (!privacy && w.priceHistory.length >= 2)
                      WishPriceSparkline(
                        points: w.priceHistory,
                        targetPrice: w.targetPrice,
                        isHit: w.isTargetReached,
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 8,
                runSpacing: 4,
                children: [
                  Text(
                    ready
                        ? '已满 ${w.coolDays} 天冷静期'
                        : '冷静中 · $waited / ${w.coolDays} 天',
                    style: TextStyle(
                      fontSize: 12,
                      color: ready ? c.sage : c.inkTertiary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  Text(
                    '按 1 年估 ${formatMoney(w.estimatedDailyCost, decimals: 1, privacy: privacy)}/天',
                    style: TextStyle(
                      fontSize: 12,
                      color: c.inkTertiary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 2.5,
                  backgroundColor: c.surfaceSubtle,
                  valueColor: AlwaysStoppedAnimation(ready ? c.sage : c.ink),
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 2,
                children: [
                  if (savedUrl != null)
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: const Size(0, 34),
                      ),
                      onPressed: () async {
                        await copyTextWithFeedback(
                          context,
                          text: savedUrl,
                          successMessage: '已复制原商品链接',
                          failureMessage: '未能复制原商品链接，请重试',
                        );
                      },
                      icon: Icon(
                        Icons.link_rounded,
                        size: 15,
                        color: c.inkTertiary,
                      ),
                      label: Text(
                        '复制链接',
                        style: TextStyle(fontSize: 12, color: c.inkTertiary),
                      ),
                    ),
                  TextButton(
                    onPressed: busy
                        ? null
                        : () => showWishPriceDetailSheet(context, vm, w.id),
                    child: Text(
                      '走势',
                      style: TextStyle(
                        fontSize: 13,
                        color: busy
                            ? c.inkSecondary.withValues(alpha: 0.45)
                            : c.inkSecondary,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: busy
                        ? null
                        : () => showAddWishSheet(context, vm, initialWish: w),
                    child: Text(
                      '编辑',
                      style: TextStyle(
                        fontSize: 13,
                        color: busy
                            ? c.inkSecondary.withValues(alpha: 0.45)
                            : c.inkSecondary,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: busy ? null : () => _abandonWish(w.id),
                    child: Text(
                      '放弃购买',
                      style: TextStyle(
                        fontSize: 13,
                        color: busy
                            ? c.inkTertiary.withValues(alpha: 0.45)
                            : c.inkTertiary,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: busy
                        ? null
                        : () =>
                              showAddItemSheet(context, vm, fulfillingWish: w),
                    child: Text(
                      '已购入 →',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: busy ? c.ink.withValues(alpha: 0.45) : c.ink,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> showAddWishSheet(
  BuildContext context,
  AppViewModel vm, {
  WishItem? initialWish,
  String? initialLinkText,
  String? initialNotice,
}) async {
  ShortcutNavigationGuard.bumpSavedItemNoticeEpoch();
  ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
  var sheetActive = true;
  final unregisterBlocker = ShortcutNavigationGuard.registerBlocker(
    () => sheetActive && context.mounted,
  );
  try {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.g.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (_) => _AddWishSheetBody(
        vm: vm,
        initialWish: initialWish,
        initialLinkText: initialLinkText,
        initialNotice: initialNotice,
        onDispose: unregisterBlocker,
      ),
    );
  } finally {
    sheetActive = false;
    unregisterBlocker();
  }
}

class _AddWishSheetBody extends StatefulWidget {
  const _AddWishSheetBody({
    required this.vm,
    this.initialWish,
    this.initialLinkText,
    this.initialNotice,
    this.onDispose,
  });

  final AppViewModel vm;
  final WishItem? initialWish;
  final String? initialLinkText;
  final String? initialNotice;
  final VoidCallback? onDispose;

  @override
  State<_AddWishSheetBody> createState() => _AddWishSheetBodyState();
}

class _AddWishSheetBodyState extends State<_AddWishSheetBody> {
  final _linkCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  final _priceCtrl = TextEditingController();
  final _targetPriceCtrl = TextEditingController();
  final _reasonCtrl = TextEditingController();

  String _brand = '心愿';
  String _category = '数码';
  String _platform = '';
  String _sourceUrl = '';
  String _imageUrl = '';
  int _coolDays = 14;
  bool _monitorEnabled = false;
  int _monitorIntervalHours = 24;

  bool _parsing = false;
  bool _drawingSticker = false;
  bool _saving = false;
  String? _notice, _nameError, _priceError, _saveError, _draftWishId;
  bool _needsKey = false;

  bool get _isEditing => widget.initialWish != null;

  @override
  void initState() {
    super.initState();
    final w = widget.initialWish;
    final initialLink = widget.initialLinkText?.trim() ?? '';
    if (w != null) {
      _nameCtrl.text = w.name;
      _priceCtrl.text = formatPriceInput(w.price);
      if (w.targetPrice > 0) {
        _targetPriceCtrl.text = formatPriceInput(w.targetPrice);
      }
      _brand = w.brand.isEmpty ? '心愿' : w.brand;
      if (widget.vm.itemCategories.contains(w.category)) _category = w.category;
      _coolDays = w.coolDays;
      _monitorEnabled = w.monitorEnabled;
      _monitorIntervalHours = w.monitorIntervalHours;
      _imageUrl = w.imageUrl;
      final url = w.effectiveSourceUrl.isNotEmpty
          ? w.effectiveSourceUrl
          : _extractUrlFromReason(w.reason);
      if (url != null && url.isNotEmpty) _sourceUrl = url;
      _reasonCtrl.text = _displayReasonWithoutUrl(w.reason);
    } else if (initialLink.isNotEmpty) {
      // Prefill only; never auto-submit link text before explicit user action.
      _linkCtrl.text = initialLink;
      _platform = _detectEcommercePlatform(initialLink) ?? '';
      _notice =
          widget.initialNotice ??
          (_platform.isNotEmpty
              ? '已预填「$_platform」分享内容，核对后点「解析商品」'
              : '已预填内容，请确认为商品链接或口令后再点「解析商品」');
    } else if (widget.initialNotice != null &&
        widget.initialNotice!.trim().isNotEmpty) {
      _notice = widget.initialNotice!.trim();
    }
  }

  @override
  void dispose() {
    widget.onDispose?.call();
    _linkCtrl.dispose();
    _nameCtrl.dispose();
    _priceCtrl.dispose();
    _targetPriceCtrl.dispose();
    _reasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _pasteLinkFromClipboard() async {
    if (_parsing || _drawingSticker || _saving) return;
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      if (!mounted) return;
      final raw = data?.text?.trim() ?? '';
      if (raw.isEmpty) {
        setState(() {
          _needsKey = false;
          _notice = '剪贴板为空，请先复制商品分享口令或链接，或直接手动输入';
        });
        return;
      }
      final plat = _detectEcommercePlatform(raw);
      setState(() {
        _linkCtrl.text = raw;
        _linkCtrl.selection = TextSelection.collapsed(offset: raw.length);
        _platform = plat ?? '';
        _needsKey = false;
        _notice = plat != null
            ? '已粘贴「$plat」分享内容，核对后点「解析商品」'
            : '已粘贴剪贴板内容，请确认为商品链接或口令后再点「解析商品」';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _needsKey = false;
        _notice = '无法读取剪贴板，请检查系统权限或在输入框中手动粘贴';
      });
    }
  }

  Future<void> _parseLink() async {
    if (_parsing || _drawingSticker || _saving) return;
    final raw = _linkCtrl.text.trim();
    if (raw.isEmpty) {
      setState(() {
        _needsKey = false;
        _notice = '请先粘贴或输入商品分享口令或链接，再点「解析商品」';
      });
      return;
    }

    if (!widget.vm.serverConfig.isConfigured) {
      setState(() {
        _needsKey = true;
        _notice = '请先绑定个人服务器并配置 Gemini API Key，才能将链接发往服务器解析';
      });
      return;
    }

    setState(() {
      _parsing = true;
      _notice = null;
      _needsKey = false;
    });

    try {
      final res = await widget.vm.parseEcommerceLink(
        raw,
        generateSticker: true,
      );
      if (!mounted) return;
      setState(() {
        if (res.name.isNotEmpty) {
          _nameCtrl.text = res.name;
          _nameError = null;
        }
        final priceText = formatPriceInput(res.price);
        if (priceText.isNotEmpty) {
          _priceCtrl.text = priceText;
          _priceError = null;
        }
        if (res.brand.isNotEmpty) _brand = res.brand;
        if (widget.vm.itemCategories.contains(res.category)) {
          _category = res.category;
        }
        _platform = res.platform;
        _sourceUrl = res.sourceUrl;
        if (res.sourceUrl.isNotEmpty && !_monitorEnabled) {
          _monitorEnabled = true;
        }
        if (res.stickerUrl.isNotEmpty) {
          _imageUrl = res.stickerUrl;
        } else if (res.imageUrl.isNotEmpty) {
          _imageUrl = res.imageUrl;
        }

        final reasonParts = <String>[];
        if (res.platform.isNotEmpty && res.platform != '其他') {
          reasonParts.add('【${res.platform}】');
        }
        if (res.reason.isNotEmpty) {
          reasonParts.add(res.reason);
        }
        _reasonCtrl.text = reasonParts.join();
        _notice = res.warning.isNotEmpty
            ? res.warning
            : (res.contentFetched && res.imageFetched
                  ? '已解析${res.platform}商品页图文与实拍图，并生成同款手绘贴纸'
                  : '已从${res.platform}链接填好信息并绘制手绘贴纸');
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _needsKey = isMissingAiKeyError(e);
        _notice = _needsKey
            ? '尚未配置 Gemini API Key，先在设置中填入即可解析链接'
            : formatItemSaveError(e, fallback: '链接解析暂未成功，请检查链接或稍后重试');
      });
    } finally {
      if (mounted) setState(() => _parsing = false);
    }
  }

  Future<void> _drawStickerForWish() async {
    if (_drawingSticker || _saving) return;
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _notice = '先输入心仪物品名称，再生成手绘贴纸');
      return;
    }
    setState(() {
      _drawingSticker = true;
      _notice = null;
    });
    try {
      final url = await widget.vm.generateSticker(
        name: name,
        brand: _brand == '心愿' ? '' : _brand,
        category: _category,
      );
      if (mounted && url.isNotEmpty) {
        setState(() {
          _imageUrl = url;
          _notice = '手绘贴纸已生成';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => _notice = formatItemSaveError(e, fallback: '生成手绘贴纸失败，请稍后重试'),
        );
      }
    } finally {
      if (mounted) setState(() => _drawingSticker = false);
    }
  }

  Future<void> _save() async {
    if (_saving || _parsing || _drawingSticker) return;
    final v = validateWishInput(_nameCtrl.text, _priceCtrl.text);
    if (v.nameError != null || !v.price.isValid) {
      setState(() {
        _nameError = v.nameError;
        _priceError = v.price.error;
        _saveError = null;
      });
      return;
    }
    final name = _nameCtrl.text.trim();
    var reason = _reasonCtrl.text.trim();
    if (_sourceUrl.isNotEmpty && !reason.contains(_sourceUrl)) {
      reason = reason.isEmpty ? _sourceUrl : '$reason $_sourceUrl';
    }
    final parsedTarget = parseItemPriceInput(_targetPriceCtrl.text);
    final targetPrice = parsedTarget.isValid ? (parsedTarget.value ?? 0) : 0.0;
    final existing = widget.initialWish;
    // Reuse the same generated ID across retries to avoid duplicate wishes.
    final wishId =
        existing?.id ??
        (_draftWishId ??= 'ws_${DateTime.now().millisecondsSinceEpoch}');
    setState(() {
      _nameError = _priceError = _saveError = null;
      _saving = true;
    });
    var saved = false;
    try {
      await widget.vm.addWish(
        existing != null
            ? existing.copyWith(
                name: name,
                brand: _brand.isEmpty ? '心愿' : _brand,
                category: _category,
                price: v.price.value!,
                coolDays: _coolDays,
                reason: reason,
                imageUrl: _imageUrl,
                targetPrice: targetPrice,
                sourceUrl: _sourceUrl,
                monitorEnabled: _monitorEnabled,
                monitorIntervalHours: _monitorIntervalHours,
              )
            : WishItem(
                id: wishId,
                name: name,
                brand: _brand.isEmpty ? '心愿' : _brand,
                category: _category,
                price: v.price.value!,
                createdDate: formatTodayIso(),
                coolDays: _coolDays,
                reason: reason,
                imageUrl: _imageUrl,
                targetPrice: targetPrice,
                sourceUrl: _sourceUrl,
                monitorEnabled: _monitorEnabled,
                monitorIntervalHours: _monitorIntervalHours,
              ),
      );
      saved = true;
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => _saveError = formatItemSaveError(e));
    } finally {
      if (!saved && mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    final busy = _parsing || _drawingSticker || _saving;

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHandle(),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text('取消', style: TextStyle(color: c.inkSecondary)),
              ),
              Flexible(
                child: Text(
                  _isEditing ? '编辑心愿' : '添加心愿',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: c.ink,
                  ),
                ),
              ),
              TextButton(
                onPressed: busy ? null : _save,
                child: Text(
                  _saving ? '保存中' : '保存',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: busy ? c.inkTertiary : c.ink,
                  ),
                ),
              ),
            ],
          ),
          if (_saveError != null)
            Row(
              children: [
                Expanded(
                  child: Text(
                    _saveError!,
                    style: TextStyle(fontSize: 12, color: c.crimson),
                  ),
                ),
                TextButton(
                  onPressed: busy ? null : _save,
                  child: Text(
                    '重试',
                    style: TextStyle(fontSize: 12, color: c.crimson),
                  ),
                ),
              ],
            ),
          const SizedBox(height: 6),

          // E-commerce Link / Share Copy Import Box
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: c.surfaceSubtle,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _linkCtrl,
                  minLines: 1,
                  maxLines: 3,
                  onChanged: (v) {
                    final next = _detectEcommercePlatform(v) ?? '';
                    if (next != _platform) {
                      setState(() => _platform = next);
                    }
                  },
                  style: TextStyle(fontSize: 13, color: c.ink),
                  decoration: InputDecoration(
                    hintText: '粘贴或输入小红书 / 得物 / 抖音 / 闲鱼 / 京东 / 淘宝 / 转转分享口令或链接',
                    hintStyle: TextStyle(fontSize: 12.5, color: c.inkTertiary),
                    isDense: true,
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 4,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  _platform.isNotEmpty
                      ? '已识别来源：$_platform · 仅在点「解析商品」时发往你的服务器并经 Gemini 解析'
                      : '仅在点「解析商品」时将输入框内容发往你的服务器并经 Gemini 解析',
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.35,
                    color: c.inkTertiary,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: c.ink,
                          backgroundColor: c.surface,
                          side: BorderSide(color: c.hairline, width: 0.8),
                          minimumSize: const Size(0, 34),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(9),
                          ),
                        ),
                        onPressed: busy ? null : _pasteLinkFromClipboard,
                        icon: const Icon(Icons.content_paste_rounded, size: 14),
                        label: const Text(
                          '粘贴',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: c.actionBg,
                          foregroundColor: c.actionFg,
                          minimumSize: const Size(0, 34),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(9),
                          ),
                        ),
                        onPressed: busy ? null : _parseLink,
                        icon: const Icon(Icons.auto_awesome_outlined, size: 14),
                        label: Text(
                          _parsing ? '解析中...' : '解析商品',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          if (busy) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                minHeight: 2.5,
                backgroundColor: c.surfaceSubtle,
                valueColor: AlwaysStoppedAnimation(c.ink),
              ),
            ),
          ],

          if (_notice != null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    _notice!,
                    style: TextStyle(
                      fontSize: 12,
                      color: _needsKey ? c.ochre : c.inkSecondary,
                    ),
                  ),
                ),
                if (_needsKey) ...[
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: () {
                      Navigator.pop(context);
                      Navigator.of(context).push(
                        CupertinoPageRoute(
                          builder: (_) => SettingsPage(vm: widget.vm),
                        ),
                      );
                    },
                    child: Text(
                      '去配置 →',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: c.ink,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],

          const SizedBox(height: 12),

          // Sticker preview + Name input
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GestureDetector(
                onTap: busy ? null : _drawStickerForWish,
                child: SizedBox(
                  width: 60,
                  height: 60,
                  child: _imageUrl.isNotEmpty
                      ? ProductPhotoStage(
                          imageUrl: _imageUrl,
                          serverBaseUrl: widget.vm.serverConfig.baseUrl,
                          fit: BoxFit.contain,
                          thumbnailWidth: 240,
                          borderRadius: BorderRadius.circular(14),
                        )
                      : Container(
                          decoration: BoxDecoration(
                            color: c.surfaceSubtle,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.brush_outlined,
                                size: 18,
                                color: c.inkTertiary,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '手绘',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  color: c.inkTertiary,
                                ),
                              ),
                            ],
                          ),
                        ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _nameCtrl,
                  onChanged: (v) {
                    if (_nameError != null && v.trim().isNotEmpty) {
                      setState(() => _nameError = null);
                    }
                  },
                  style: TextStyle(fontSize: 14.5, color: c.ink),
                  decoration: InputDecoration(
                    hintText: '心仪物品名称',
                    errorText: _nameError,
                    filled: true,
                    fillColor: c.surfaceSubtle,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _priceCtrl,
            onChanged: (v) {
              if (_priceError != null && parseItemPriceInput(v).isValid) {
                setState(() => _priceError = null);
              }
            },
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: TextStyle(fontSize: 14.5, color: c.ink),
            decoration: InputDecoration(
              hintText: '预算价格 (¥)',
              errorText: _priceError,
              filled: true,
              fillColor: c.surfaceSubtle,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _targetPriceCtrl,
                  onChanged: (v) {
                    final parsed = parseItemPriceInput(v);
                    if (parsed.isValid &&
                        (parsed.value ?? 0) > 0 &&
                        !_monitorEnabled) {
                      setState(() => _monitorEnabled = true);
                    }
                  },
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  style: TextStyle(fontSize: 14, color: c.ink),
                  decoration: InputDecoration(
                    hintText: '心理目标价位 (¥，可选)',
                    filled: true,
                    fillColor: c.surfaceSubtle,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ActionChip(
                label: const Text('-10%'),
                labelStyle: TextStyle(fontSize: 12, color: c.inkSecondary),
                backgroundColor: c.surfaceSubtle,
                side: BorderSide.none,
                onPressed: () {
                  final parsed = parseItemPriceInput(_priceCtrl.text);
                  final base = parsed.value ?? 0;
                  if (base <= 0) return;
                  final preset = ((base * 0.9) / 10).round() * 10;
                  setState(() {
                    _targetPriceCtrl.text = (preset > 0 ? preset : 1)
                        .toString();
                    _monitorEnabled = true;
                  });
                },
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(
                  '开启价格监控提醒',
                  style: TextStyle(fontSize: 13, color: c.inkSecondary),
                ),
              ),
              Switch.adaptive(
                value: _monitorEnabled,
                onChanged: (v) => setState(() => _monitorEnabled = v),
              ),
            ],
          ),
          if (_monitorEnabled)
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final entry in const [
                  (24, '每天巡检'),
                  (72, '每 3 天'),
                  (0, '仅手动'),
                ])
                  ChoiceChip(
                    label: Text(entry.$2),
                    selected: _monitorIntervalHours == entry.$1,
                    onSelected: (_) =>
                        setState(() => _monitorIntervalHours = entry.$1),
                    selectedColor: c.actionBg,
                    backgroundColor: c.surfaceSubtle,
                    labelStyle: TextStyle(
                      fontSize: 12,
                      color: _monitorIntervalHours == entry.$1
                          ? c.actionFg
                          : c.inkSecondary,
                    ),
                    side: BorderSide.none,
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
          const SizedBox(height: 10),
          TextField(
            controller: _reasonCtrl,
            style: TextStyle(fontSize: 14, color: c.ink),
            decoration: InputDecoration(
              hintText: '为什么需要它？（帮助理性决策）',
              filled: true,
              fillColor: c.surfaceSubtle,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: widget.vm.itemCategories.map((cat) {
              final active = cat == _category;
              return ChoiceChip(
                label: Text(cat),
                selected: active,
                onSelected: (_) => setState(() => _category = cat),
                selectedColor: c.actionBg,
                backgroundColor: c.surfaceSubtle,
                labelStyle: TextStyle(
                  fontSize: 12,
                  color: active ? c.actionFg : c.inkSecondary,
                ),
                side: BorderSide.none,
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
              );
            }).toList(),
          ),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 6,
            children: [7, 14, 30]
                .map(
                  (d) => ChoiceChip(
                    label: Text('冷静 $d 天'),
                    selected: _coolDays == d,
                    onSelected: (_) => setState(() => _coolDays = d),
                  ),
                )
                .toList(),
          ),
        ],
      ),
    );
  }
}
