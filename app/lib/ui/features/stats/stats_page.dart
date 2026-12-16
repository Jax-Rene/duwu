import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../../domain/models/item.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../app_view_model.dart';
import '../items/item_detail_page.dart';

class StatsPage extends StatelessWidget {
  const StatsPage({super.key, required this.vm});

  final AppViewModel vm;

  @override
  Widget build(BuildContext context) {
    final c = context.g;

    return ListenableBuilder(
      listenable: vm,
      builder: (context, _) {
        final inUse = vm.inUseItems;
        final totalVal = vm.totalActiveValue <= 0 ? 1.0 : vm.totalActiveValue;

        final catTotals = <String, double>{};
        for (final it in inUse) {
          catTotals[it.category] = (catTotals[it.category] ?? 0) + it.totalInvested;
        }
        final cats = catTotals.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value));

        final best = inUse.where((i) => i.status == ItemStatus.active).toList()
          ..sort((a, b) => a.dailyCost().compareTo(b.dailyCost()));
        final topBest = best.take(3).toList();
        final alerts = inUse.where((i) => i.needsAttention()).toList();

        return CustomScrollView(
          physics: const BouncingScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
                  child: Text(
                    '统计',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.4,
                      color: c.ink,
                    ),
                  ),
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 108),
              sliver: SliverList.list(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: HairlineCard(
                          radius: 18,
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('月均折旧成本',
                                  style: TextStyle(fontSize: 12, color: c.inkTertiary)),
                              const SizedBox(height: 6),
                              Text(
                                formatMoney(vm.totalDailyCost * 30, privacy: vm.privacyMode),
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w600,
                                  color: c.ink,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: HairlineCard(
                          radius: 18,
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('退役累计回血',
                                  style: TextStyle(fontSize: 12, color: c.inkTertiary)),
                              const SizedBox(height: 6),
                              Text(
                                formatMoney(vm.totalRecovered, privacy: vm.privacyMode),
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w600,
                                  color: c.sage,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),

                  // Monochrome Category Proportion Bar
                  HairlineCard(
                    radius: 20,
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text('品类构成',
                                style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w500,
                                    color: c.ink)),
                            Text(
                              formatMoney(vm.totalActiveValue, privacy: vm.privacyMode),
                              style: TextStyle(
                                fontSize: 12.5,
                                color: c.inkTertiary,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(5),
                          child: SizedBox(
                            height: 10,
                            child: Row(
                              children: [
                                for (var i = 0; i < cats.length; i++)
                                  Expanded(
                                    flex: (cats[i].value / totalVal * 1000).round().clamp(1, 1000),
                                    child: Container(
                                      margin: EdgeInsets.only(right: i < cats.length - 1 ? 2 : 0),
                                      color: c.chartBars[i % c.chartBars.length],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        for (var i = 0; i < cats.length; i++)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 5),
                            child: Row(
                              children: [
                                Container(
                                  width: 8,
                                  height: 8,
                                  decoration: BoxDecoration(
                                    color: c.chartBars[i % c.chartBars.length],
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Text(cats[i].key,
                                    style: TextStyle(fontSize: 13.5, color: c.ink)),
                                const Spacer(),
                                Text(
                                  formatMoney(cats[i].value, privacy: vm.privacyMode),
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: c.inkSecondary,
                                    fontFeatures: const [FontFeature.tabularFigures()],
                                  ),
                                ),
                                SizedBox(
                                  width: 42,
                                  child: Text(
                                    '${(cats[i].value / totalVal * 100).round()}%',
                                    textAlign: TextAlign.right,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: c.inkTertiary,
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
                  const SizedBox(height: 22),

                  if (topBest.isNotEmpty) ...[
                    Text('低成本长伴',
                        style: TextStyle(fontSize: 12.5, color: c.inkTertiary)),
                    const SizedBox(height: 8),
                    HairlineCard(
                      radius: 20,
                      child: Column(
                        children: [
                          for (var i = 0; i < topBest.length; i++)
                            _itemTile(
                              context,
                              topBest[i],
                              subtitle: '已陪伴 ${topBest[i].heldDays()} 天',
                              trailing:
                                  '${formatMoney(topBest[i].dailyCost(), decimals: 2, privacy: vm.privacyMode)}/天',
                              trailingColor: c.sage,
                              showDivider: i > 0,
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 22),
                  ],

                  if (alerts.isNotEmpty) ...[
                    Text('闲置与保修提醒',
                        style: TextStyle(fontSize: 12.5, color: c.inkTertiary)),
                    const SizedBox(height: 8),
                    HairlineCard(
                      radius: 20,
                      child: Column(
                        children: [
                          for (var i = 0; i < alerts.length; i++)
                            _itemTile(
                              context,
                              alerts[i],
                              subtitle: alerts[i].status == ItemStatus.idle
                                  ? '闲置中 · 已持有 ${alerts[i].heldDays()} 天'
                                  : '保修剩余 ${alerts[i].warrantyDaysLeft()} 天',
                              subtitleColor: c.ochre,
                              showDivider: i > 0,
                            ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _itemTile(
    BuildContext context,
    AssetItem item, {
    required String subtitle,
    String? trailing,
    Color? trailingColor,
    Color? subtitleColor,
    required bool showDivider,
  }) {
    final c = context.g;
    return InkWell(
      onTap: () => Navigator.of(context).push(
        CupertinoPageRoute(builder: (_) => ItemDetailPage(vm: vm, itemId: item.id)),
      ),
      child: Container(
        decoration: showDivider
            ? BoxDecoration(border: Border(top: BorderSide(color: c.hairline, width: 0.6)))
            : null,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            SizedBox(
              width: 42,
              height: 42,
              child: ProductPhotoStage(
                imageUrl: item.imageUrl,
                serverBaseUrl: vm.serverConfig.baseUrl,
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(item.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: c.ink)),
                  const SizedBox(height: 2),
                  Text(subtitle,
                      style: TextStyle(fontSize: 12, color: subtitleColor ?? c.inkTertiary)),
                ],
              ),
            ),
            if (trailing != null)
              Text(
                trailing,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: trailingColor ?? c.ink,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              )
            else
              Icon(Icons.chevron_right_rounded, size: 18, color: c.inkTertiary),
          ],
        ),
      ),
    );
  }
}
