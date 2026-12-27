import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../data/services/api_client.dart';
import '../../../data/services/media_integrity.dart';
import '../../../domain/models/item.dart';
import '../../core/clipboard.dart';
import '../../core/formatters.dart';
import '../../core/sheet_resource_scope.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../app_view_model.dart';
import 'add_item_sheet.dart';
import 'private_catalog_route.dart';

/// Formats the warranty status line for [item] at [reference].
String formatWarrantyStatusText(AssetItem item, [DateTime? reference]) {
  final wl = item.warrantyDaysLeft(reference);
  if (wl == 99999) return '终身质保';
  if (wl == null) return '无记录';
  if (wl > 0) return '${item.warrantyEnd}（剩 $wl 天）';
  if (wl == 0) return '${item.warrantyEnd}（今日到期）';
  return '已过保（${item.warrantyEnd}）';
}

/// Returns whether the warranty row should be highlighted as needing attention.
bool shouldHighlightWarranty(AssetItem item, [DateTime? reference]) {
  if (item.status == ItemStatus.retired) return false;
  final wl = item.warrantyDaysLeft(reference);
  return wl != null && wl >= 0 && wl <= 45;
}

/// Formats the maintenance cycle status line for [item] at [reference].
String formatMaintenanceStatusText(AssetItem item, [DateTime? reference]) {
  final maintLeft = item.maintenanceDaysLeft(reference);
  if (maintLeft == null) return '';
  if (maintLeft > 0) return '每 ${item.maintenanceDays} 天 · 剩 $maintLeft 天';
  if (maintLeft == 0) return '每 ${item.maintenanceDays} 天 · 今日到期';
  return '每 ${item.maintenanceDays} 天 · 已到期 ${-maintLeft} 天';
}

class ItemDetailPage extends StatefulWidget {
  const ItemDetailPage({super.key, required this.vm, required this.itemId});

  final AppViewModel vm;
  final String itemId;

  @override
  State<ItemDetailPage> createState() => _ItemDetailPageState();
}

class _ItemDetailPageState extends State<ItemDetailPage> {
  ModalRoute<dynamic>? _route;
  bool _closeScheduled = false;

  AppViewModel get vm => widget.vm;
  String get itemId => widget.itemId;

  bool _canCloseRoute(ModalRoute<dynamic>? route) =>
      route != null && route.isActive && route.isCurrent && !route.isFirst;

  AssetItem? _readableItem(String id) {
    if (!mounted) return null;
    final latest = vm.findItemById(id);
    if (latest == null || (latest.hidden && !isPrivateCatalogRoute(context))) {
      return null;
    }
    return latest;
  }

  void _scheduleCloseIfNeeded(ModalRoute<dynamic>? route) {
    if (_closeScheduled || !_canCloseRoute(route)) return;
    _closeScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _closeScheduled = false;
      if (!mounted) return;
      final currentRoute = _route;
      final latest = vm.findItemById(itemId);
      if (latest == null || !latest.hidden || isPrivateCatalogRoute(context)) {
        return;
      }
      if (currentRoute == null || !_canCloseRoute(currentRoute)) return;
      final navigator = currentRoute.navigator;
      if (navigator == null || !navigator.mounted) return;
      navigator.removeRoute(currentRoute);
    });
  }

  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context);
    _route = route;
    ShortcutNavigationGuard.markPoppableRoute(route);
    final c = context.g;
    final allowHidden = isPrivateCatalogRoute(context);

    return ListenableBuilder(
      listenable: vm,
      builder: (context, _) {
        final item = vm.findItemById(itemId);
        if (item == null) {
          return Scaffold(
            backgroundColor: c.canvas,
            appBar: AppBar(),
            body: const Center(child: Text('物品已删除')),
          );
        }
        if (item.hidden && !allowHidden) {
          // Never render hidden item data on a non-private route; wait until
          // any upper modal/sheet leaves before closing only this detail route.
          _scheduleCloseIfNeeded(route);
          return Scaffold(backgroundColor: c.canvas);
        }

        final now = DateTime.now();
        final daily = item.dailyCost(now);
        final days = item.heldDays(now);
        final warrantyText = formatWarrantyStatusText(item, now);
        final maintText = formatMaintenanceStatusText(item, now);

        return Scaffold(
          backgroundColor: c.canvas,
          appBar: AppBar(
            backgroundColor: c.canvas,
            leading: IconButton(
              tooltip: MaterialLocalizations.of(context).backButtonTooltip,
              icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 19),
              onPressed: () => Navigator.pop(context),
            ),
            actions: [
              TextButton(
                onPressed: () =>
                    showAddItemSheet(context, vm, initialItem: item),
                child: Text(
                  '编辑',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w500,
                    color: c.ink,
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.more_horiz_rounded),
                onPressed: () => _openMenuSheet(context, item),
              ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 36),
            physics: const BouncingScrollPhysics(),
            children: [
              // Studio Product Photo Stage or Compact Category Fallback
              if (ProductPhotoStage.hasPhotoSource(
                item.imageUrl,
                serverBaseUrl: vm.serverConfig.baseUrl,
              ))
                AspectRatio(
                  aspectRatio: 4 / 3,
                  child: ProductPhotoStage(
                    imageUrl: item.imageUrl,
                    serverBaseUrl: vm.serverConfig.baseUrl,
                    category: item.category,
                    fit: BoxFit.contain,
                    borderRadius: BorderRadius.circular(22),
                  ),
                )
              else
                _CompactNoPhotoCard(
                  category: item.category,
                  onAddPhoto: () =>
                      showAddItemSheet(context, vm, initialItem: item),
                ),
              const SizedBox(height: 20),

              // Quiet Brand / Category / Status
              Row(
                children: [
                  Text(
                    '${item.brand} · ${item.category}',
                    style: TextStyle(fontSize: 12.5, color: c.inkTertiary),
                  ),
                  if (item.status == ItemStatus.idle)
                    Text(
                      ' · 闲置中',
                      style: TextStyle(fontSize: 12.5, color: c.ochre),
                    )
                  else if (item.status == ItemStatus.retired)
                    Text(
                      ' · 已退役',
                      style: TextStyle(fontSize: 12.5, color: c.inkSecondary),
                    ),
                  if (item.hidden)
                    Text(
                      ' · 已隐藏',
                      style: TextStyle(fontSize: 12.5, color: c.inkSecondary),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                item.name,
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.4,
                  color: c.ink,
                ),
              ),
              const SizedBox(height: 20),

              // 3-Column Hairline Metric Strip
              Container(
                padding: const EdgeInsets.symmetric(vertical: 14),
                decoration: BoxDecoration(
                  border: Border.symmetric(
                    horizontal: BorderSide(color: c.hairline, width: 0.6),
                  ),
                ),
                child: Row(
                  children: [
                    _metricCol(
                      c,
                      '日均成本',
                      formatMoney(
                        daily,
                        decimals: daily < 10 ? 2 : 1,
                        privacy: vm.privacyMode,
                      ),
                    ),
                    _vLine(c),
                    _metricCol(
                      c,
                      '净投入',
                      formatMoney(item.netCost, privacy: vm.privacyMode),
                    ),
                    _vLine(c),
                    _metricCol(c, '陪伴天数', '$days 天'),
                  ],
                ),
              ),

              if (item.status == ItemStatus.idle) ...[
                const SizedBox(height: 16),
                HairlineCard(
                  radius: 16,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  onTap: () => _openResaleCopySheet(context, item),
                  child: Row(
                    children: [
                      Icon(
                        Icons.auto_awesome_outlined,
                        size: 18,
                        color: c.ochre,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '这件物品正在闲置，准备出回血吗？',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w500,
                                color: c.ink,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'AI 一键生成闲鱼 / 转转出物文案与建议回血价',
                              style: TextStyle(
                                fontSize: 12,
                                color: c.inkTertiary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: c.inkTertiary,
                      ),
                    ],
                  ),
                ),
              ],

              const SizedBox(height: 24),

              // Quiet Cost Decay Sparkline
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '日均折旧曲线',
                    style: TextStyle(fontSize: 12.5, color: c.inkTertiary),
                  ),
                  Text(
                    '按持有天数自动摊薄',
                    style: TextStyle(fontSize: 12, color: c.inkTertiary),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              HairlineCard(
                radius: 16,
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Column(
                  children: [
                    CostSparkline(netCost: item.netCost, heldDays: days),
                    const SizedBox(height: 6),
                    SizedBox(
                      width: double.infinity,
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          Text(
                            item.purchaseDate,
                            style: TextStyle(
                              fontSize: 12,
                              color: c.inkTertiary,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          Text(
                            '当前 ${formatMoney(daily, decimals: 2, privacy: vm.privacyMode)}/天',
                            style: TextStyle(
                              fontSize: 12,
                              color: c.inkTertiary,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // Grouped Spec Table
              HairlineCard(
                radius: 18,
                child: Column(
                  children: [
                    SpecRow(
                      label: '存放位置',
                      value: item.container.isEmpty
                          ? item.room
                          : '${item.room} · ${item.container}',
                      showDivider: false,
                    ),
                    SpecRow(
                      label: '原始价格',
                      value: formatMoney(item.price, privacy: vm.privacyMode),
                    ),
                    SpecRow(
                      label: '附加费用',
                      value: item.extrasTotal > 0
                          ? formatMoney(
                              item.extrasTotal,
                              privacy: vm.privacyMode,
                            )
                          : '无',
                      actionLabel: item.status != ItemStatus.retired
                          ? '追加'
                          : null,
                      onTap: item.status != ItemStatus.retired
                          ? () => _openAddExtraSheet(context, item)
                          : null,
                    ),
                    if (item.status == ItemStatus.retired)
                      SpecRow(
                        label: '退役回血',
                        value:
                            '${formatMoney(item.recovered, privacy: vm.privacyMode)}（${item.retiredReason}）',
                        valueColor: c.sage,
                      ),
                    SpecRow(
                      label: '保修期限',
                      value: warrantyText,
                      valueColor: shouldHighlightWarranty(item, now)
                          ? c.ochre
                          : null,
                    ),
                    if (item.maintenanceDays > 0 &&
                        item.status != ItemStatus.retired)
                      SpecRow(
                        label: '保养 / 耗材',
                        value: maintText,
                        valueColor: item.isMaintenanceDue(now) ? c.ochre : null,
                        actionLabel: '打卡',
                        onTap: () async {
                          try {
                            await vm.markMaintained(item.id);
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('已记录今日保养 / 换新打卡'),
                                  duration: Duration(seconds: 1),
                                ),
                              );
                            }
                          } catch (e) {
                            if (context.mounted) {
                              _showErrorSnackBar(
                                context,
                                formatItemSaveError(
                                  e,
                                  fallback: '保养打卡保存失败，请稍后重试',
                                ),
                              );
                            }
                          }
                        },
                      ),
                    SpecRow(
                      label: '购入渠道',
                      value: item.channel.isEmpty ? '—' : item.channel,
                    ),
                    SpecRow(
                      label: '序列号',
                      value: item.serialNumber.isEmpty
                          ? '—'
                          : item.serialNumber,
                      onTap: item.serialNumber.isEmpty
                          ? null
                          : () async {
                              await copyTextWithFeedback(
                                context,
                                text: item.serialNumber,
                                successMessage: '已复制序列号',
                                failureMessage: '未能复制序列号，请重试',
                                successDuration: const Duration(seconds: 1),
                                sensitive: true,
                              );
                            },
                    ),
                  ],
                ),
              ),

              if (item.extras.isNotEmpty) ...[
                const SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '附加支出明细',
                      style: TextStyle(fontSize: 12.5, color: c.inkTertiary),
                    ),
                    Text(
                      '点击条目可编辑或删除',
                      style: TextStyle(fontSize: 11.5, color: c.inkTertiary),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                HairlineCard(
                  radius: 16,
                  child: Column(
                    children: [
                      for (var i = 0; i < item.extras.length; i++)
                        SpecRow(
                          label: item.extras[i].date.isNotEmpty
                              ? '${item.extras[i].name} · ${item.extras[i].date}'
                              : item.extras[i].name,
                          value:
                              '+${formatMoney(item.extras[i].amount, privacy: vm.privacyMode)}',
                          showDivider: i > 0,
                          onTap: () => _openEditExtraSheet(
                            context,
                            item,
                            item.extras[i],
                          ),
                        ),
                    ],
                  ),
                ),
              ],

              // Multi-Photo Receipts / Invoices / Warranty Cards
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '凭证与发票（${item.receiptUrls.length}）',
                    style: TextStyle(fontSize: 12.5, color: c.inkTertiary),
                  ),
                  GestureDetector(
                    onTap: () => _pickAndAddReceipt(context, item),
                    child: Text(
                      '+ 添加凭证',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: c.inkSecondary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (item.receiptUrls.isEmpty)
                HairlineCard(
                  radius: 16,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 14,
                  ),
                  onTap: () => _pickAndAddReceipt(context, item),
                  child: Row(
                    children: [
                      Icon(
                        Icons.receipt_long_outlined,
                        size: 18,
                        color: c.inkTertiary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '可存放电子发票、订单截图、保修卡或序列号铭牌照',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: c.inkTertiary,
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              else
                SizedBox(
                  height: 84,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: item.receiptUrls.length + 1,
                    separatorBuilder: (_, _) => const SizedBox(width: 10),
                    itemBuilder: (context, idx) {
                      if (idx == item.receiptUrls.length) {
                        return GestureDetector(
                          onTap: () => _pickAndAddReceipt(context, item),
                          child: Container(
                            width: 84,
                            height: 84,
                            decoration: BoxDecoration(
                              color: c.surfaceSubtle,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: c.hairline, width: 0.6),
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.add_photo_alternate_outlined,
                                  size: 22,
                                  color: c.inkTertiary,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '添加',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: c.inkTertiary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      }
                      final url = item.receiptUrls[idx];
                      return GestureDetector(
                        onTap: () => _openReceiptViewer(context, item, url),
                        child: SizedBox(
                          width: 84,
                          height: 84,
                          child: ProductPhotoStage(
                            imageUrl: url,
                            serverBaseUrl: vm.serverConfig.baseUrl,
                            fit: BoxFit.cover,
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      );
                    },
                  ),
                ),

              if (item.note.isNotEmpty) ...[
                const SizedBox(height: 20),
                Text(
                  '物志随笔',
                  style: TextStyle(fontSize: 12.5, color: c.inkTertiary),
                ),
                const SizedBox(height: 6),
                Text(
                  item.note,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.6,
                    color: c.inkSecondary,
                  ),
                ),
              ],
            ],
          ),
          bottomNavigationBar: item.status == ItemStatus.retired
              ? null
              : SafeArea(
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
                    decoration: BoxDecoration(
                      color: c.canvas,
                      border: Border(
                        top: BorderSide(color: c.hairline, width: 0.6),
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 46),
                            child: FilledButton.tonal(
                              style: FilledButton.styleFrom(
                                backgroundColor: c.surfaceSubtle,
                                foregroundColor: c.ink,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 12,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(13),
                                ),
                              ),
                              onPressed: () =>
                                  _openAddExtraSheet(context, item),
                              child: const Text('追加配件 / 维修'),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 46),
                            child: FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: c.actionBg,
                                foregroundColor: c.actionFg,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 12,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(13),
                                ),
                              ),
                              onPressed: () => _openRetireSheet(context, item),
                              child: const Text('退役 / 转卖结算'),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
        );
      },
    );
  }

  void _showErrorSnackBar(BuildContext context, String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _sheetErrorBanner(DuwuColors c, String message) {
    return _sheetFeedbackBanner(c, message, isSuccess: false);
  }

  Widget _sheetFeedbackBanner(
    DuwuColors c,
    String message, {
    required bool isSuccess,
  }) {
    final accent = isSuccess ? c.sage : c.crimson;
    final icon = isSuccess
        ? Icons.check_circle_outline_rounded
        : Icons.error_outline_rounded;
    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: c.isDark ? 0.16 : 0.08),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: accent.withValues(alpha: c.isDark ? 0.38 : 0.28),
            width: 0.8,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Icon(icon, size: 16, color: accent),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                message,
                style: TextStyle(fontSize: 12.5, height: 1.35, color: c.ink),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickAndAddReceipt(BuildContext context, AssetItem item) async {
    final c = context.g;
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: c.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SheetHandle(),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.photo_library_outlined, color: c.ink),
                title: const Text('从相册选取发票 / 订单截图'),
                onTap: () => Navigator.pop(ctx, ImageSource.gallery),
              ),
              Divider(height: 1, color: c.hairline),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.photo_camera_outlined, color: c.ink),
                title: const Text('拍照留存保修卡 / 序列号'),
                onTap: () => Navigator.pop(ctx, ImageSource.camera),
              ),
            ],
          ),
        ),
      ),
    );
    if (source == null || !context.mounted) return;
    XFile? picked;
    try {
      final picker = ImagePicker();
      picked = await withCatalogPicker(
        context,
        () =>
            picker.pickImage(source: source, maxWidth: 1800, imageQuality: 88),
      );
    } catch (e) {
      if (context.mounted) {
        _showErrorSnackBar(
          context,
          formatItemSaveError(e, fallback: '未能打开相册或相机，请检查权限后重试'),
        );
      }
      return;
    }
    if (picked == null || !context.mounted) return;
    final beforeCount =
        vm.findItemById(item.id)?.receiptUrls.length ?? item.receiptUrls.length;
    try {
      final file = File(picked.path);
      await inspectLocalImage(file);
      await vm.addReceiptPhoto(item.id, file);
      if (!context.mounted) return;
      final afterCount = vm.findItemById(item.id)?.receiptUrls.length;
      if (afterCount != null && afterCount <= beforeCount) {
        _showErrorSnackBar(context, '未能添加凭证，请检查图片或存储空间后重试');
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已添加凭证'), duration: Duration(seconds: 1)),
      );
    } catch (e) {
      if (context.mounted) {
        _showErrorSnackBar(
          context,
          formatItemSaveError(e, fallback: '添加凭证失败，请重新选择图片或稍后重试'),
        );
      }
    }
  }

  void _openReceiptViewer(BuildContext context, AssetItem item, String url) {
    var deleting = false;
    showDialog<void>(
      context: context,
      barrierColor: Colors.black87,
      builder: (_) => ScaffoldMessenger(
        child: StatefulBuilder(
          builder: (ctx, setDialogState) => Scaffold(
            backgroundColor: Colors.black,
            appBar: AppBar(
              backgroundColor: Colors.black,
              foregroundColor: Colors.white,
              title: const Text('凭证预览', style: TextStyle(fontSize: 15)),
              actions: [
                IconButton(
                  icon: const Icon(Icons.delete_outline_rounded),
                  tooltip: '删除此凭证',
                  onPressed: deleting
                      ? null
                      : () async {
                          setDialogState(() => deleting = true);
                          try {
                            await vm.removeReceiptPhoto(item.id, url);
                            if (ctx.mounted) finishCatalogRoute(ctx);
                          } catch (e) {
                            if (!ctx.mounted) return;
                            setDialogState(() => deleting = false);
                            _showErrorSnackBar(
                              ctx,
                              formatItemSaveError(e, fallback: '删除凭证失败，请稍后重试'),
                            );
                          }
                        },
                ),
              ],
            ),
            body: Center(
              child: InteractiveViewer(
                minScale: 0.8,
                maxScale: 4.0,
                child: ProductPhotoStage(
                  imageUrl: url,
                  serverBaseUrl: vm.serverConfig.baseUrl,
                  fit: BoxFit.contain,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _metricCol(DuwuColors c, String label, String value) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontSize: 12, color: c.inkSecondary)),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: c.ink,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _vLine(DuwuColors c) => Container(
    width: 0.6,
    height: 36,
    margin: const EdgeInsets.only(right: 16),
    color: c.hairline,
  );

  void _openMenuSheet(BuildContext context, AssetItem item) {
    final c = context.g;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: c.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SheetHandle(),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('编辑物品信息'),
                onTap: () {
                  Navigator.pop(ctx);
                  final latest = _readableItem(item.id);
                  if (latest != null) {
                    showAddItemSheet(context, vm, initialItem: latest);
                  }
                },
              ),
              Divider(height: 1, color: c.hairline),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('AI 生成闲鱼 / 转转出物文案'),
                trailing: Icon(
                  Icons.auto_awesome_outlined,
                  size: 18,
                  color: c.ochre,
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  final latest = _readableItem(item.id);
                  if (latest != null) {
                    _openResaleCopySheet(context, latest);
                  }
                },
              ),
              Divider(height: 1, color: c.hairline),
              if (item.status != ItemStatus.retired) ...[
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    item.status == ItemStatus.idle ? '恢复为服役中' : '标记为闲置',
                  ),
                  onTap: () async {
                    Navigator.pop(ctx);
                    try {
                      await vm.toggleIdle(item.id);
                    } catch (e) {
                      if (context.mounted) {
                        _showErrorSnackBar(
                          context,
                          formatItemSaveError(e, fallback: '更新物品状态失败，请稍后重试'),
                        );
                      }
                    }
                  },
                ),
              ] else ...[
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('恢复为在役物品'),
                  onTap: () async {
                    Navigator.pop(ctx);
                    try {
                      await vm.restoreItem(item.id);
                    } catch (e) {
                      if (context.mounted) {
                        _showErrorSnackBar(
                          context,
                          formatItemSaveError(e, fallback: '恢复物品状态失败，请稍后重试'),
                        );
                      }
                    }
                  },
                ),
              ],
              Divider(height: 1, color: c.hairline),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(item.hidden ? '取消隐藏（恢复至主页）' : '隐藏此物品'),
                trailing: Icon(
                  item.hidden
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  size: 18,
                  color: c.inkSecondary,
                ),
                onTap: () async {
                  final wasHidden = item.hidden;
                  Navigator.pop(ctx);
                  final latest = vm.findItemById(item.id);
                  if (latest == null) return;
                  if (latest.hidden != wasHidden) {
                    if (context.mounted && isPrivateCatalogRoute(context)) {
                      finishCatalogRoute(context);
                    }
                    return;
                  }
                  try {
                    await vm.toggleHidden(item.id);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            wasHidden
                                ? '已恢复至主页显示'
                                : '已隐藏，可在首页右上角「设置」中打开「显示隐藏物品」',
                          ),
                        ),
                      );
                      finishCatalogRoute(context);
                    }
                  } catch (e) {
                    if (context.mounted) {
                      _showErrorSnackBar(
                        context,
                        formatItemSaveError(e, fallback: '更新隐藏状态失败，请稍后重试'),
                      );
                    }
                  }
                },
              ),
              Divider(height: 1, color: c.hairline),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('删除这条记录', style: TextStyle(color: c.crimson)),
                onTap: () async {
                  Navigator.pop(ctx);
                  try {
                    await vm.deleteItem(item.id);
                    if (context.mounted) finishCatalogRoute(context);
                  } catch (e) {
                    if (context.mounted) {
                      _showErrorSnackBar(
                        context,
                        formatItemSaveError(e, fallback: '删除物品失败，请稍后重试'),
                      );
                    }
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openResaleCopySheet(BuildContext context, AssetItem item) {
    final c = context.g;
    String platform = '闲鱼';
    String condition = '95新，功能完好';
    bool loading = false;
    bool copying = false;
    bool staleNotice = false;
    ResaleCopyResult? result;
    String? errorMsg;
    String? copyFeedbackMsg;
    bool copyFeedbackSuccess = false;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: c.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final busy = loading || copying;

          // Clear stale results on real option changes so old copy/price cannot be reused.
          void selectOption({String? nextPlatform, String? nextCondition}) {
            if (loading || copying) return;
            final changed =
                (nextPlatform != null && nextPlatform != platform) ||
                (nextCondition != null && nextCondition != condition);
            if (!changed) return;
            setModalState(() {
              if (nextPlatform != null) platform = nextPlatform;
              if (nextCondition != null) condition = nextCondition;
              if (result != null) staleNotice = true;
              result = null;
              errorMsg = null;
              copyFeedbackMsg = null;
            });
          }

          Future<void> generate() async {
            if (loading || copying) return;
            setModalState(() {
              loading = true;
              errorMsg = null;
              copyFeedbackMsg = null;
              staleNotice = false;
            });
            try {
              final r = await vm.generateResaleCopy(
                item,
                platform: platform,
                condition: condition,
              );
              if (!ctx.mounted) return;
              setModalState(() {
                result = r;
                loading = false;
              });
            } catch (e) {
              if (!ctx.mounted) return;
              setModalState(() {
                errorMsg = isMissingAiKeyError(e)
                    ? '请先在设置中填入 Gemini API Key'
                    : formatItemSaveError(e, fallback: '生成出物文案失败，请稍后重试');
                loading = false;
              });
            }
          }

          // Renders clipboard feedback pinned below the sheet handle so it
          // stays visible above the modal and Android's bottom clipboard overlay.
          Future<void> copyResaleText() async {
            final current = result;
            if (current == null || copying || loading) return;
            setModalState(() {
              copying = true;
              copyFeedbackMsg = null;
            });
            final ok = await copyTextToClipboard(
              text: '${current.title}\n\n${current.body}',
              sensitive: true,
            );
            if (!ctx.mounted) return;
            setModalState(() {
              copying = false;
              copyFeedbackSuccess = ok;
              copyFeedbackMsg = ok ? '已复制标题与正文到剪贴板' : '未能复制出物文案，请重试';
            });
          }

          void retireAtSuggestedPrice() {
            // A selection change can invalidate the old callback before the next frame.
            final current = result;
            if (!ctx.mounted ||
                current == null ||
                loading ||
                copying ||
                ModalRoute.of(ctx)?.isCurrent != true) {
              return;
            }
            final mid = ((current.suggestedMin + current.suggestedMax) / 2)
                .roundToDouble();
            Navigator.pop(ctx);
            final latest = _readableItem(item.id);
            if (latest != null) {
              _openRetireSheet(context, latest, initialRecovered: mid);
            }
          }

          final scrollableBody = SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'AI 二手出物文案 · ${item.name}',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: c.ink,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '结合购入日期、渠道、附加配件与成色，生成真诚好卖的个人闲置文案',
                  style: TextStyle(fontSize: 12, color: c.inkTertiary),
                ),
                const SizedBox(height: 14),
                Text(
                  '发布平台',
                  style: TextStyle(fontSize: 12, color: c.inkTertiary),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: ['闲鱼', '转转', '朋友圈']
                      .map(
                        (p) => ChoiceChip(
                          label: Text(p),
                          selected: platform == p,
                          onSelected: busy
                              ? null
                              : (_) => selectOption(nextPlatform: p),
                        ),
                      )
                      .toList(),
                ),
                const SizedBox(height: 10),
                Text(
                  '物品成色',
                  style: TextStyle(fontSize: 12, color: c.inkTertiary),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: ['99新，几乎未用', '95新，功能完好', '轻微使用痕迹', '箱说全，正常使用']
                      .map(
                        (cond) => ChoiceChip(
                          label: Text(cond),
                          selected: condition == cond,
                          onSelected: busy
                              ? null
                              : (_) => selectOption(nextCondition: cond),
                        ),
                      )
                      .toList(),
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
                    onPressed: busy ? null : generate,
                    child: Text(
                      loading
                          ? 'AI 正在结合行情撰写...'
                          : (result == null ? '生成出物文案与估价' : '重新生成'),
                    ),
                  ),
                ),
                if (errorMsg != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    errorMsg!,
                    style: TextStyle(fontSize: 12.5, color: c.crimson),
                  ),
                ] else if (staleNotice) ...[
                  const SizedBox(height: 10),
                  Text(
                    '平台或成色已变更，请重新生成文案与估价',
                    style: TextStyle(fontSize: 12.5, color: c.inkSecondary),
                  ),
                ],
                if (result != null) ...[
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: c.surfaceSubtle,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              '建议回血区间',
                              style: TextStyle(
                                fontSize: 12,
                                color: c.inkTertiary,
                              ),
                            ),
                            Text(
                              '${formatMoney(result!.suggestedMin)} ~ ${formatMoney(result!.suggestedMax)}',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: c.sage,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                        if (result!.suggestedReason.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            result!.suggestedReason,
                            style: TextStyle(
                              fontSize: 12,
                              color: c.inkSecondary,
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),
                        SelectableText(
                          result!.title,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                            color: c.ink,
                          ),
                        ),
                        const SizedBox(height: 8),
                        SelectableText(
                          result!.body,
                          style: TextStyle(
                            fontSize: 13.5,
                            height: 1.55,
                            color: c.inkSecondary,
                          ),
                        ),
                        if (result!.highlights.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: result!.highlights
                                .map(
                                  (h) => Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: c.surface,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      '# $h',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: c.inkSecondary,
                                      ),
                                    ),
                                  ),
                                )
                                .toList(),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 42,
                          child: FilledButton.tonal(
                            style: FilledButton.styleFrom(
                              backgroundColor: c.surfaceSubtle,
                              foregroundColor: c.ink,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            onPressed: busy ? null : copyResaleText,
                            child: const Text('复制全部文案'),
                          ),
                        ),
                      ),
                      if (item.status != ItemStatus.retired) ...[
                        const SizedBox(width: 10),
                        Expanded(
                          child: SizedBox(
                            height: 42,
                            child: FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: c.actionBg,
                                foregroundColor: c.actionFg,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              onPressed: busy ? null : retireAtSuggestedPrice,
                              child: const Text('按建议价退役'),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ],
            ),
          );

          return SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                0,
                20,
                MediaQuery.of(ctx).viewInsets.bottom + 20,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SheetHandle(),
                  if (copyFeedbackMsg != null) ...[
                    _sheetFeedbackBanner(
                      c,
                      copyFeedbackMsg!,
                      isSuccess: copyFeedbackSuccess,
                    ),
                    const SizedBox(height: 12),
                  ],
                  Flexible(fit: FlexFit.loose, child: scrollableBody),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _openAddExtraSheet(BuildContext context, AssetItem item) {
    final c = context.g;
    final nameCtrl = TextEditingController();
    final amtCtrl = TextEditingController();
    final nameFocus = FocusNode();
    final amtFocus = FocusNode();
    String? nameError;
    String? amtError;
    String? saveError;
    var saving = false;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: c.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SheetResourceScope(
        disposables: [nameCtrl, amtCtrl, nameFocus, amtFocus],
        child: StatefulBuilder(
          builder: (ctx, setModalState) => Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              0,
              20,
              MediaQuery.of(ctx).viewInsets.bottom + 20,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SheetHandle(),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: Text(
                          '取消',
                          style: TextStyle(color: c.inkSecondary),
                        ),
                      ),
                      const Text(
                        '追加费用',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      TextButton(
                        onPressed: saving
                            ? null
                            : () async {
                                final name = nameCtrl.text.trim();
                                final parsed = parseItemPriceInput(
                                  amtCtrl.text,
                                );
                                final nextNameErr = name.isEmpty
                                    ? '请填写项目名称'
                                    : null;
                                final nextAmtErr = !parsed.isValid
                                    ? parsed.error
                                    : (parsed.value! <= 0
                                          ? '请输入大于 0 的金额'
                                          : null);
                                if (nextNameErr != null || nextAmtErr != null) {
                                  setModalState(() {
                                    nameError = nextNameErr;
                                    amtError = nextAmtErr;
                                    saveError = null;
                                  });
                                  if (nextNameErr != null) {
                                    nameFocus.requestFocus();
                                  } else {
                                    amtFocus.requestFocus();
                                  }
                                  return;
                                }
                                setModalState(() {
                                  nameError = null;
                                  amtError = null;
                                  saveError = null;
                                  saving = true;
                                });
                                try {
                                  await vm.addExtra(
                                    item.id,
                                    name,
                                    parsed.value!,
                                  );
                                  if (ctx.mounted) finishCatalogRoute(ctx);
                                } catch (e) {
                                  if (ctx.mounted) {
                                    setModalState(() {
                                      saving = false;
                                      saveError = formatItemSaveError(e);
                                    });
                                  }
                                }
                              },
                        child: Text(
                          saving ? '保存中' : '保存',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: saving ? c.inkTertiary : c.ink,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (saveError != null) ...[
                    const SizedBox(height: 6),
                    _sheetErrorBanner(c, saveError!),
                  ],
                  const SizedBox(height: 8),
                  TextField(
                    controller: nameCtrl,
                    focusNode: nameFocus,
                    enabled: !saving,
                    autofocus: true,
                    onChanged: (v) {
                      if (nameError != null && v.trim().isNotEmpty) {
                        setModalState(() => nameError = null);
                      }
                    },
                    decoration: InputDecoration(
                      hintText: '项目（如：保护壳、换电池、维修）',
                      hintStyle: TextStyle(color: c.inkTertiary),
                      errorText: nameError,
                      errorStyle: TextStyle(color: c.crimson, fontSize: 12),
                      filled: true,
                      fillColor: c.surfaceSubtle,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: amtCtrl,
                    focusNode: amtFocus,
                    enabled: !saving,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (v) {
                      if (amtError != null) {
                        final res = parseItemPriceInput(v);
                        if (res.isValid && res.value! > 0) {
                          setModalState(() => amtError = null);
                        }
                      }
                    },
                    decoration: InputDecoration(
                      hintText: '金额 (¥)',
                      hintStyle: TextStyle(color: c.inkTertiary),
                      errorText: amtError,
                      errorStyle: TextStyle(color: c.crimson, fontSize: 12),
                      filled: true,
                      fillColor: c.surfaceSubtle,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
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

  void _openEditExtraSheet(
    BuildContext context,
    AssetItem item,
    ItemExtra extra,
  ) {
    final c = context.g;
    final nameCtrl = TextEditingController(text: extra.name);
    final amtCtrl = TextEditingController(
      text: extra.amount.isFinite
          ? (extra.amount == extra.amount.roundToDouble()
                ? extra.amount.round().toString()
                : extra.amount.toStringAsFixed(2))
          : '',
    );
    final nameFocus = FocusNode();
    final amtFocus = FocusNode();
    String? nameError;
    String? amtError;
    String? actionError;
    var saving = false;
    var deleting = false;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: c.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SheetResourceScope(
        disposables: [nameCtrl, amtCtrl, nameFocus, amtFocus],
        child: StatefulBuilder(
          builder: (ctx, setModalState) {
            final busy = saving || deleting;
            return Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                0,
                20,
                MediaQuery.of(ctx).viewInsets.bottom + 20,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SheetHandle(),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        TextButton(
                          onPressed: busy
                              ? null
                              : () async {
                                  setModalState(() {
                                    deleting = true;
                                    actionError = null;
                                  });
                                  try {
                                    await vm.deleteExtra(item.id, extra.id);
                                    if (ctx.mounted) finishCatalogRoute(ctx);
                                  } catch (e) {
                                    if (ctx.mounted) {
                                      setModalState(() {
                                        deleting = false;
                                        actionError = formatItemSaveError(
                                          e,
                                          fallback: '删除附加费用失败，请稍后重试',
                                        );
                                      });
                                    }
                                  }
                                },
                          child: Text(
                            deleting ? '删除中' : '删除',
                            style: TextStyle(
                              color: busy ? c.inkTertiary : c.crimson,
                            ),
                          ),
                        ),
                        const Text(
                          '编辑附加费用',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        TextButton(
                          onPressed: busy
                              ? null
                              : () async {
                                  final name = nameCtrl.text.trim();
                                  final parsed = parseItemPriceInput(
                                    amtCtrl.text,
                                  );
                                  final nextNameErr = name.isEmpty
                                      ? '请填写项目名称'
                                      : null;
                                  final nextAmtErr = !parsed.isValid
                                      ? parsed.error
                                      : (parsed.value! <= 0
                                            ? '请输入大于 0 的金额'
                                            : null);
                                  if (nextNameErr != null ||
                                      nextAmtErr != null) {
                                    setModalState(() {
                                      nameError = nextNameErr;
                                      amtError = nextAmtErr;
                                      actionError = null;
                                    });
                                    if (nextNameErr != null) {
                                      nameFocus.requestFocus();
                                    } else {
                                      amtFocus.requestFocus();
                                    }
                                    return;
                                  }
                                  setModalState(() {
                                    nameError = null;
                                    amtError = null;
                                    actionError = null;
                                    saving = true;
                                  });
                                  try {
                                    await vm.updateExtra(
                                      item.id,
                                      extra.copyWith(
                                        name: name,
                                        amount: parsed.value!,
                                      ),
                                    );
                                    if (ctx.mounted) finishCatalogRoute(ctx);
                                  } catch (e) {
                                    if (ctx.mounted) {
                                      setModalState(() {
                                        saving = false;
                                        actionError = formatItemSaveError(e);
                                      });
                                    }
                                  }
                                },
                          child: Text(
                            saving ? '保存中' : '保存',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: busy ? c.inkTertiary : c.ink,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (actionError != null) ...[
                      const SizedBox(height: 6),
                      _sheetErrorBanner(c, actionError!),
                    ],
                    const SizedBox(height: 8),
                    TextField(
                      controller: nameCtrl,
                      focusNode: nameFocus,
                      enabled: !busy,
                      onChanged: (v) {
                        if (nameError != null && v.trim().isNotEmpty) {
                          setModalState(() => nameError = null);
                        }
                      },
                      decoration: InputDecoration(
                        hintText: '项目名称',
                        hintStyle: TextStyle(color: c.inkTertiary),
                        errorText: nameError,
                        errorStyle: TextStyle(color: c.crimson, fontSize: 12),
                        filled: true,
                        fillColor: c.surfaceSubtle,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: amtCtrl,
                      focusNode: amtFocus,
                      enabled: !busy,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      onChanged: (v) {
                        if (amtError != null) {
                          final res = parseItemPriceInput(v);
                          if (res.isValid && res.value! > 0) {
                            setModalState(() => amtError = null);
                          }
                        }
                      },
                      decoration: InputDecoration(
                        hintText: '金额 (¥)',
                        hintStyle: TextStyle(color: c.inkTertiary),
                        errorText: amtError,
                        errorStyle: TextStyle(color: c.crimson, fontSize: 12),
                        filled: true,
                        fillColor: c.surfaceSubtle,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  void _openRetireSheet(
    BuildContext context,
    AssetItem item, {
    double? initialRecovered,
  }) {
    final c = context.g;
    final defaultRec = initialRecovered ?? (item.price * 0.4);
    final recCtrl = TextEditingController(
      text: (defaultRec.isFinite && defaultRec >= 0)
          ? defaultRec.round().toString()
          : '0',
    );
    final recFocus = FocusNode();
    var reason = '二手转卖';
    String? recError;
    String? saveError;
    var saving = false;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: c.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SheetResourceScope(
        disposables: [recCtrl, recFocus],
        child: StatefulBuilder(
          builder: (ctx, setModalState) => Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              0,
              20,
              MediaQuery.of(ctx).viewInsets.bottom + 24,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SheetHandle(),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: Text(
                          '取消',
                          style: TextStyle(color: c.inkSecondary),
                        ),
                      ),
                      const Text(
                        '退役结算',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      TextButton(
                        onPressed: saving
                            ? null
                            : () async {
                                final parsed = parseItemPriceInput(
                                  recCtrl.text,
                                );
                                if (!parsed.isValid) {
                                  setModalState(() {
                                    recError = parsed.error;
                                    saveError = null;
                                  });
                                  recFocus.requestFocus();
                                  return;
                                }
                                setModalState(() {
                                  recError = null;
                                  saveError = null;
                                  saving = true;
                                });
                                try {
                                  await vm.retireItem(
                                    item.id,
                                    parsed.value!,
                                    reason,
                                  );
                                  if (ctx.mounted) finishCatalogRoute(ctx);
                                } catch (e) {
                                  if (ctx.mounted) {
                                    setModalState(() {
                                      saving = false;
                                      saveError = formatItemSaveError(
                                        e,
                                        fallback:
                                            '退役结算保存失败，草稿已保留，请检查存储空间或网络后重试',
                                      );
                                    });
                                  }
                                }
                              },
                        child: Text(
                          saving ? '保存中' : '确认',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: saving ? c.inkTertiary : c.ink,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (saveError != null) ...[
                    const SizedBox(height: 6),
                    _sheetErrorBanner(c, saveError!),
                  ],
                  const SizedBox(height: 8),
                  Text(
                    '转卖或置换回收金额',
                    style: TextStyle(fontSize: 12.5, color: c.inkSecondary),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        '¥ ',
                        style: TextStyle(
                          fontSize: 22,
                          color: recError != null ? c.crimson : c.inkSecondary,
                        ),
                      ),
                      SizedBox(
                        width: 140,
                        child: TextField(
                          controller: recCtrl,
                          focusNode: recFocus,
                          enabled: !saving,
                          textAlign: TextAlign.center,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          onChanged: (v) {
                            if (recError != null &&
                                parseItemPriceInput(v).isValid) {
                              setModalState(() => recError = null);
                            }
                          },
                          style: TextStyle(
                            fontSize: 32,
                            fontWeight: FontWeight.w600,
                            color: c.ink,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                          decoration: InputDecoration(
                            hintText: '0',
                            hintStyle: TextStyle(color: c.inkTertiary),
                            border: InputBorder.none,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (recError != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      recError!,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: c.crimson,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    children: ['二手转卖', '赠送亲友', '以旧换新', '自然报废']
                        .map(
                          (r) => ChoiceChip(
                            label: Text(r),
                            selected: reason == r,
                            onSelected: saving
                                ? null
                                : (_) => setModalState(() => reason = r),
                          ),
                        )
                        .toList(),
                  ),
                  const SizedBox(height: 12),
                  TextButton.icon(
                    onPressed: saving
                        ? null
                        : () {
                            Navigator.pop(ctx);
                            final latest = _readableItem(item.id);
                            if (latest != null) {
                              _openResaleCopySheet(context, latest);
                            }
                          },
                    icon: Icon(
                      Icons.auto_awesome_outlined,
                      size: 16,
                      color: c.ochre,
                    ),
                    label: Text(
                      '还没挂出？先用 AI 生成闲鱼出物文案',
                      style: TextStyle(fontSize: 12.5, color: c.inkSecondary),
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

/// Compact category-specific fallback header rendered when an item has no photo,
/// replacing a large empty 4:3 box while keeping the archival minimalist aesthetic.
class _CompactNoPhotoCard extends StatelessWidget {
  const _CompactNoPhotoCard({required this.category, required this.onAddPhoto});

  final String category;
  final VoidCallback onAddPhoto;

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    final style = categoryFallbackStyleFor(category, c);

    return Material(
      color: style.surface,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onAddPhoto,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: c.hairline, width: 0.6),
          ),
          child: Row(
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: style.badgeSurface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: style.accentLine, width: 0.7),
                ),
                alignment: Alignment.center,
                child: Icon(style.icon, size: 26, color: style.iconColor),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '暂无物品图片',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: c.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '添加照片或手绘贴图',
                      style: TextStyle(fontSize: 12.5, color: c.inkSecondary),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: c.inkSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
