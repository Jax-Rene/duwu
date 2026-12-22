import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../../data/services/api_client.dart';
import '../../../domain/models/item.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../app_view_model.dart';
import 'add_item_sheet.dart';

class ItemDetailPage extends StatelessWidget {
  const ItemDetailPage({
    super.key,
    required this.vm,
    required this.itemId,
  });

  final AppViewModel vm;
  final String itemId;

  @override
  Widget build(BuildContext context) {
    final c = context.g;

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

        final daily = item.dailyCost();
        final days = item.heldDays();
        final wl = item.warrantyDaysLeft();
        final warrantyText = wl == 99999
            ? '终身质保'
            : wl == null
                ? '无记录'
                : wl > 0
                    ? '${item.warrantyEnd}（剩 $wl 天）'
                    : '已过保（${item.warrantyEnd}）';

        final maintLeft = item.maintenanceDaysLeft();
        final maintText = maintLeft == null
            ? ''
            : maintLeft <= 0
                ? '每 ${item.maintenanceDays} 天 · 已到期 ${-maintLeft} 天'
                : '每 ${item.maintenanceDays} 天 · 剩 $maintLeft 天';

        return Scaffold(
          backgroundColor: c.canvas,
          appBar: AppBar(
            backgroundColor: c.canvas,
            leading: IconButton(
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
              // Studio Product Photo Stage
              AspectRatio(
                aspectRatio: 4 / 3,
                child: ProductPhotoStage(
                  imageUrl: item.imageUrl,
                  serverBaseUrl: vm.serverConfig.baseUrl,
                  fit: BoxFit.contain,
                  borderRadius: BorderRadius.circular(22),
                ),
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
                    Text(' · 闲置中',
                        style: TextStyle(fontSize: 12.5, color: c.ochre))
                  else if (item.status == ItemStatus.retired)
                    Text(' · 已退役',
                        style: TextStyle(fontSize: 12.5, color: c.inkSecondary)),
                  if (item.hidden)
                    Text(' · 已隐藏',
                        style: TextStyle(fontSize: 12.5, color: c.inkSecondary)),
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
                      formatMoney(daily, decimals: daily < 10 ? 2 : 1, privacy: vm.privacyMode),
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
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  onTap: () => _openResaleCopySheet(context, item),
                  child: Row(
                    children: [
                      Icon(Icons.auto_awesome_outlined, size: 18, color: c.ochre),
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
                              style: TextStyle(fontSize: 12, color: c.inkTertiary),
                            ),
                          ],
                        ),
                      ),
                      Icon(Icons.chevron_right_rounded, size: 18, color: c.inkTertiary),
                    ],
                  ),
                ),
              ],

              const SizedBox(height: 24),

              // Quiet Cost Decay Sparkline
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('日均折旧曲线',
                      style: TextStyle(fontSize: 12.5, color: c.inkTertiary)),
                  Text('按持有天数自动摊薄',
                      style: TextStyle(fontSize: 12, color: c.inkTertiary)),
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
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          item.purchaseDate,
                          style: TextStyle(
                            fontSize: 12,
                            color: c.inkTertiary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        Text(
                          '当前 ${formatMoney(daily, decimals: 2, privacy: vm.privacyMode)}/天',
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
                          ? formatMoney(item.extrasTotal, privacy: vm.privacyMode)
                          : '无',
                      actionLabel: item.status != ItemStatus.retired ? '追加' : null,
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
                      valueColor: (wl != null && wl > 0 && wl <= 45) ? c.ochre : null,
                    ),
                    if (item.maintenanceDays > 0 && item.status != ItemStatus.retired)
                      SpecRow(
                        label: '保养 / 耗材',
                        value: maintText,
                        valueColor: item.isMaintenanceDue() ? c.ochre : null,
                        actionLabel: '打卡',
                        onTap: () async {
                          await vm.markMaintained(item.id);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('已记录今日保养 / 换新打卡'),
                                duration: Duration(seconds: 1),
                              ),
                            );
                          }
                        },
                      ),
                    SpecRow(
                      label: '购入渠道',
                      value: item.channel.isEmpty ? '—' : item.channel,
                    ),
                    SpecRow(
                      label: '序列号',
                      value: item.serialNumber.isEmpty ? '—' : item.serialNumber,
                      onTap: item.serialNumber.isEmpty
                          ? null
                          : () {
                              Clipboard.setData(
                                  ClipboardData(text: item.serialNumber));
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('已复制序列号'),
                                  duration: Duration(seconds: 1),
                                ),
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
                    Text('附加支出明细',
                        style: TextStyle(fontSize: 12.5, color: c.inkTertiary)),
                    Text('点击条目可编辑或删除',
                        style: TextStyle(fontSize: 11.5, color: c.inkTertiary)),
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
                          onTap: () => _openEditExtraSheet(context, item, item.extras[i]),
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
                  Text('凭证与发票（${item.receiptUrls.length}）',
                      style: TextStyle(fontSize: 12.5, color: c.inkTertiary)),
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
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                  onTap: () => _pickAndAddReceipt(context, item),
                  child: Row(
                    children: [
                      Icon(Icons.receipt_long_outlined, size: 18, color: c.inkTertiary),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '可存放电子发票、订单截图、保修卡或序列号铭牌照',
                          style: TextStyle(fontSize: 12.5, color: c.inkTertiary),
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
                                Icon(Icons.add_photo_alternate_outlined,
                                    size: 22, color: c.inkTertiary),
                                const SizedBox(height: 4),
                                Text('添加',
                                    style: TextStyle(fontSize: 11, color: c.inkTertiary)),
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
                Text('物志随笔',
                    style: TextStyle(fontSize: 12.5, color: c.inkTertiary)),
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
                      border: Border(top: BorderSide(color: c.hairline, width: 0.6)),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: SizedBox(
                            height: 46,
                            child: FilledButton.tonal(
                              style: FilledButton.styleFrom(
                                backgroundColor: c.surfaceSubtle,
                                foregroundColor: c.ink,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(13),
                                ),
                              ),
                              onPressed: () => _openAddExtraSheet(context, item),
                              child: const Text('追加配件 / 维修'),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: SizedBox(
                            height: 46,
                            child: FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: c.actionBg,
                                foregroundColor: c.actionFg,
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
    if (source == null) return;
    final picker = ImagePicker();
    final picked = await picker.pickImage(
      source: source,
      maxWidth: 1800,
      imageQuality: 88,
    );
    if (picked == null) return;
    await vm.addReceiptPhoto(item.id, File(picked.path));
  }

  void _openReceiptViewer(BuildContext context, AssetItem item, String url) {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black87,
      builder: (ctx) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          title: const Text('凭证预览', style: TextStyle(fontSize: 15)),
          actions: [
            IconButton(
              icon: const Icon(Icons.delete_outline_rounded),
              tooltip: '删除此凭证',
              onPressed: () async {
                Navigator.pop(ctx);
                await vm.removeReceiptPhoto(item.id, url);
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
    );
  }

  Widget _metricCol(DuwuColors c, String label, String value) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontSize: 12, color: c.inkTertiary)),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              color: c.ink,
              fontFeatures: const [FontFeature.tabularFigures()],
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
                  showAddItemSheet(context, vm, initialItem: item);
                },
              ),
              Divider(height: 1, color: c.hairline),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('AI 生成闲鱼 / 转转出物文案'),
                trailing: Icon(Icons.auto_awesome_outlined, size: 18, color: c.ochre),
                onTap: () {
                  Navigator.pop(ctx);
                  _openResaleCopySheet(context, item);
                },
              ),
              Divider(height: 1, color: c.hairline),
              if (item.status != ItemStatus.retired) ...[
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(item.status == ItemStatus.idle ? '恢复为服役中' : '标记为闲置'),
                  onTap: () {
                    vm.toggleIdle(item.id);
                    Navigator.pop(ctx);
                  },
                ),
              ] else ...[
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('恢复为在役物品'),
                  onTap: () {
                    vm.restoreItem(item.id);
                    Navigator.pop(ctx);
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
                  await vm.toggleHidden(item.id);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          wasHidden
                              ? '已恢复至主页显示'
                              : '已移入隐藏物件，长按首页「渡物」标题可查看',
                        ),
                      ),
                    );
                    Navigator.pop(context);
                  }
                },
              ),
              Divider(height: 1, color: c.hairline),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('删除这条记录', style: TextStyle(color: c.crimson)),
                onTap: () async {
                  Navigator.pop(ctx);
                  await vm.deleteItem(item.id);
                  if (context.mounted) Navigator.pop(context);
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
    ResaleCopyResult? result;
    String? errorMsg;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: c.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          Future<void> generate() async {
            setModalState(() {
              loading = true;
              errorMsg = null;
            });
            try {
              final r = await vm.generateResaleCopy(
                item,
                platform: platform,
                condition: condition,
              );
              setModalState(() {
                result = r;
                loading = false;
              });
            } catch (e) {
              setModalState(() {
                errorMsg = e.toString();
                loading = false;
              });
            }
          }

          return SafeArea(
            child: Padding(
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
                    Text('发布平台', style: TextStyle(fontSize: 12, color: c.inkTertiary)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      children: ['闲鱼', '转转', '朋友圈']
                          .map((p) => ChoiceChip(
                                label: Text(p),
                                selected: platform == p,
                                onSelected: (_) => setModalState(() => platform = p),
                              ))
                          .toList(),
                    ),
                    const SizedBox(height: 10),
                    Text('物品成色', style: TextStyle(fontSize: 12, color: c.inkTertiary)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      children: [
                        '99新，几乎未用',
                        '95新，功能完好',
                        '轻微使用痕迹',
                        '箱说全，正常使用',
                      ]
                          .map((cond) => ChoiceChip(
                                label: Text(cond),
                                selected: condition == cond,
                                onSelected: (_) => setModalState(() => condition = cond),
                              ))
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
                        onPressed: loading ? null : generate,
                        child: Text(
                          loading
                              ? 'AI 正在结合行情撰写...'
                              : (result == null ? '生成出物文案与估价' : '重新生成'),
                        ),
                      ),
                    ),
                    if (errorMsg != null) ...[
                      const SizedBox(height: 10),
                      Text(errorMsg!, style: TextStyle(fontSize: 12.5, color: c.crimson)),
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
                                Text('建议回血区间',
                                    style: TextStyle(fontSize: 12, color: c.inkTertiary)),
                                Text(
                                  '${formatMoney(result!.suggestedMin)} ~ ${formatMoney(result!.suggestedMax)}',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: c.sage,
                                    fontFeatures: const [FontFeature.tabularFigures()],
                                  ),
                                ),
                              ],
                            ),
                            if (result!.suggestedReason.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                result!.suggestedReason,
                                style: TextStyle(fontSize: 12, color: c.inkSecondary),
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
                                    .map((h) => Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 8, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: c.surface,
                                            borderRadius: BorderRadius.circular(8),
                                          ),
                                          child: Text('# $h',
                                              style: TextStyle(
                                                  fontSize: 11.5, color: c.inkSecondary)),
                                        ))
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
                                onPressed: () {
                                  final full = '${result!.title}\n\n${result!.body}';
                                  Clipboard.setData(ClipboardData(text: full));
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('已复制标题与正文到剪贴板')),
                                  );
                                },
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
                                  onPressed: () {
                                    final mid = ((result!.suggestedMin +
                                                result!.suggestedMax) /
                                            2)
                                        .roundToDouble();
                                    Navigator.pop(ctx);
                                    _openRetireSheet(
                                      context,
                                      item,
                                      initialRecovered: mid,
                                    );
                                  },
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

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: c.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          0,
          20,
          MediaQuery.of(ctx).viewInsets.bottom + 20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SheetHandle(),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text('取消', style: TextStyle(color: c.inkSecondary)),
                ),
                const Text('追加费用', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
                TextButton(
                  onPressed: () {
                    final name = nameCtrl.text.trim();
                    final amt = double.tryParse(amtCtrl.text.trim()) ?? 0;
                    if (name.isEmpty || amt <= 0) return;
                    vm.addExtra(item.id, name, amt);
                    Navigator.pop(ctx);
                  },
                  child: Text('保存', style: TextStyle(fontWeight: FontWeight.w600, color: c.ink)),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: nameCtrl,
              autofocus: true,
              decoration: InputDecoration(
                hintText: '项目（如：保护壳、换电池、维修）',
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
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                hintText: '金额 (¥)',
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
  }

  void _openEditExtraSheet(BuildContext context, AssetItem item, ItemExtra extra) {
    final c = context.g;
    final nameCtrl = TextEditingController(text: extra.name);
    final amtCtrl = TextEditingController(
      text: extra.amount == extra.amount.roundToDouble()
          ? extra.amount.round().toString()
          : extra.amount.toStringAsFixed(2),
    );

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: c.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          0,
          20,
          MediaQuery.of(ctx).viewInsets.bottom + 20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SheetHandle(),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                TextButton(
                  onPressed: () async {
                    Navigator.pop(ctx);
                    await vm.deleteExtra(item.id, extra.id);
                  },
                  child: Text('删除', style: TextStyle(color: c.crimson)),
                ),
                const Text('编辑附加费用', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
                TextButton(
                  onPressed: () async {
                    final name = nameCtrl.text.trim();
                    final amt = double.tryParse(amtCtrl.text.trim()) ?? 0;
                    if (name.isEmpty || amt <= 0) return;
                    Navigator.pop(ctx);
                    await vm.updateExtra(
                      item.id,
                      extra.copyWith(name: name, amount: amt),
                    );
                  },
                  child: Text('保存', style: TextStyle(fontWeight: FontWeight.w600, color: c.ink)),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: nameCtrl,
              decoration: InputDecoration(
                hintText: '项目名称',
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
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                hintText: '金额 (¥)',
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
  }

  void _openRetireSheet(
    BuildContext context,
    AssetItem item, {
    double? initialRecovered,
  }) {
    final c = context.g;
    final recCtrl = TextEditingController(
      text: (initialRecovered ?? (item.price * 0.4)).round().toString(),
    );
    var reason = '二手转卖';

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: c.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            0,
            20,
            MediaQuery.of(ctx).viewInsets.bottom + 24,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SheetHandle(),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: Text('取消', style: TextStyle(color: c.inkSecondary)),
                  ),
                  const Text('退役结算', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
                  TextButton(
                    onPressed: () async {
                      final rec = double.tryParse(recCtrl.text.trim()) ?? 0;
                      Navigator.pop(ctx);
                      await vm.retireItem(item.id, rec, reason);
                    },
                    child: Text('确认', style: TextStyle(fontWeight: FontWeight.w600, color: c.ink)),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text('转卖或置换回收金额', style: TextStyle(fontSize: 12, color: c.inkTertiary)),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text('¥ ', style: TextStyle(fontSize: 22, color: c.inkTertiary)),
                  SizedBox(
                    width: 140,
                    child: TextField(
                      controller: recCtrl,
                      textAlign: TextAlign.center,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      style: TextStyle(
                        fontSize: 32,
                        fontWeight: FontWeight.w600,
                        color: c.ink,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                      decoration: const InputDecoration(border: InputBorder.none),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: ['二手转卖', '赠送亲友', '以旧换新', '自然报废']
                    .map(
                      (r) => ChoiceChip(
                        label: Text(r),
                        selected: reason == r,
                        onSelected: (_) => setModalState(() => reason = r),
                      ),
                    )
                    .toList(),
              ),
              const SizedBox(height: 12),
              TextButton.icon(
                onPressed: () {
                  Navigator.pop(ctx);
                  _openResaleCopySheet(context, item);
                },
                icon: Icon(Icons.auto_awesome_outlined, size: 16, color: c.ochre),
                label: Text(
                  '还没挂出？先用 AI 生成闲鱼出物文案',
                  style: TextStyle(fontSize: 12.5, color: c.inkSecondary),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
