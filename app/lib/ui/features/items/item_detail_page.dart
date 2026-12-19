import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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

              // 3-Column Hairline Metric Strip (Zero Maintenance Daily Model)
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
                Text('附加支出明细',
                    style: TextStyle(fontSize: 12.5, color: c.inkTertiary)),
                const SizedBox(height: 8),
                HairlineCard(
                  radius: 16,
                  child: Column(
                    children: [
                      for (var i = 0; i < item.extras.length; i++)
                        SpecRow(
                          label: item.extras[i].name,
                          value:
                              '+${formatMoney(item.extras[i].amount, privacy: vm.privacyMode)}',
                          showDivider: i > 0,
                        ),
                    ],
                  ),
                ),
              ],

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

  void _openRetireSheet(BuildContext context, AssetItem item) {
    final c = context.g;
    final recCtrl = TextEditingController(
      text: (item.price * 0.4).round().toString(),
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
            ],
          ),
        ),
      ),
    );
  }
}
