import 'package:flutter/material.dart';

import '../../../domain/models/wish.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../app_view_model.dart';

class WishPage extends StatelessWidget {
  const WishPage({super.key, required this.vm});

  final AppViewModel vm;

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    return ListenableBuilder(
      listenable: vm,
      builder: (context, _) {
        final list = vm.wishes;
        return CustomScrollView(
          physics: const BouncingScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('心愿',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.4,
                            color: c.ink,
                          )),
                      const SizedBox(height: 10),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('理性放弃 ${vm.resistedCount} 件，已省下',
                              style: TextStyle(fontSize: 12.5, color: c.inkTertiary)),
                          Text(
                            formatMoney(vm.savedAmount, privacy: vm.privacyMode),
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: c.sage,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (list.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Text('心愿单为空，点击右下角添加',
                      style: TextStyle(fontSize: 13.5, color: c.inkTertiary)),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 108),
                sliver: SliverList.separated(
                  itemCount: list.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (context, idx) => _wishCard(context, list[idx]),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _wishCard(BuildContext context, WishItem w) {
    final c = context.g;
    final waited = w.waitedDays();
    final ready = w.isReady();
    final progress = w.progress();

    return HairlineCard(
      radius: 20,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 54,
                height: 54,
                child: ProductPhotoStage(
                  imageUrl: w.imageUrl.isEmpty
                      ? 'asset:assets/samples/camera_360.jpg'
                      : w.imageUrl,
                  serverBaseUrl: vm.serverConfig.baseUrl,
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(w.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w500,
                                  color: c.ink)),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          formatMoney(w.price, privacy: vm.privacyMode),
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: c.ink,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                    if (w.reason.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        w.reason,
                        style: TextStyle(
                            fontSize: 12.5, height: 1.45, color: c.inkSecondary),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                ready ? '已满 ${w.coolDays} 天冷静期' : '冷静中 · $waited / ${w.coolDays} 天',
                style: TextStyle(
                  fontSize: 12,
                  color: ready ? c.sage : c.inkTertiary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              Text(
                '按 1 年估 ${formatMoney(w.estimatedDailyCost, decimals: 1, privacy: vm.privacyMode)}/天',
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
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => vm.abandonWish(w.id),
                child: Text('放弃购买', style: TextStyle(fontSize: 13, color: c.inkTertiary)),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: () => vm.fulfillWish(w.id),
                child: Text('已购入 →',
                    style: TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w600, color: c.ink)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

Future<void> showAddWishSheet(BuildContext context, AppViewModel vm) {
  final c = context.g;
  final nameCtrl = TextEditingController();
  final priceCtrl = TextEditingController();
  final reasonCtrl = TextEditingController();
  var coolDays = 14;

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: c.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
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
                const Text('添加心愿', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
                TextButton(
                  onPressed: () async {
                    final name = nameCtrl.text.trim();
                    final price = double.tryParse(priceCtrl.text.trim()) ?? 0;
                    if (name.isEmpty) return;
                    await vm.addWish(
                      WishItem(
                        id: 'ws_${DateTime.now().millisecondsSinceEpoch}',
                        name: name,
                        brand: '心愿',
                        category: '数码',
                        price: price,
                        createdDate: formatTodayIso(),
                        coolDays: coolDays,
                        reason: reasonCtrl.text.trim(),
                        imageUrl: 'asset:assets/samples/camera_360.jpg',
                      ),
                    );
                    if (ctx.mounted) Navigator.pop(ctx);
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
                hintText: '心仪物品名称',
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
              controller: priceCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                hintText: '预算价格 (¥)',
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
              controller: reasonCtrl,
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
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [7, 14, 30]
                  .map(
                    (d) => Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: ChoiceChip(
                        label: Text('冷静 $d 天'),
                        selected: coolDays == d,
                        onSelected: (_) => setModalState(() => coolDays = d),
                      ),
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
