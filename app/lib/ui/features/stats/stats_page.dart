import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../../domain/models/item.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../app_view_model.dart';
import '../items/item_detail_page.dart';
import '../share/share_poster_page.dart';

class _TrendBucket {
  const _TrendBucket({
    required this.label,
    required this.spend,
    required this.recovered,
  });

  final String label;
  final double spend;
  final double recovered;
}

class StatsPage extends StatefulWidget {
  const StatsPage({super.key, required this.vm});

  final AppViewModel vm;

  @override
  State<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends State<StatsPage> {
  bool _yearlyTrend = false;

  AppViewModel get vm => widget.vm;

  List<_TrendBucket> _computeTrendBuckets() {
    final now = DateTime.now();
    if (_yearlyTrend) {
      final map = <int, (double spend, double rec)>{};
      for (final it in vm.allItems) {
        final py = int.tryParse(it.purchaseDate.length >= 4
            ? it.purchaseDate.substring(0, 4)
            : '');
        if (py != null && py >= 2000) {
          final cur = map[py] ?? (0.0, 0.0);
          map[py] = (cur.$1 + it.totalInvested, cur.$2);
        }
        if (it.status == ItemStatus.retired && it.recovered > 0) {
          final ry = int.tryParse(it.retiredDate.length >= 4
              ? it.retiredDate.substring(0, 4)
              : '');
          if (ry != null && ry >= 2000) {
            final cur = map[ry] ?? (0.0, 0.0);
            map[ry] = (cur.$1, cur.$2 + it.recovered);
          }
        }
      }
      if (map.isEmpty) {
        map[now.year] = (0, 0);
      }
      final years = map.keys.toList()..sort();
      final tail = years.length > 6 ? years.sublist(years.length - 6) : years;
      return tail
          .map((y) => _TrendBucket(
                label: '$y',
                spend: map[y]!.$1,
                recovered: map[y]!.$2,
              ))
          .toList();
    }

    // Last 12 months
    final buckets = <String, (double spend, double rec)>{};
    final keys = <String>[];
    for (var i = 11; i >= 0; i--) {
      final d = DateTime(now.year, now.month - i, 1);
      final k = '${d.year}-${d.month.toString().padLeft(2, '0')}';
      keys.add(k);
      buckets[k] = (0.0, 0.0);
    }
    for (final it in vm.allItems) {
      if (it.purchaseDate.length >= 7) {
        final k = it.purchaseDate.substring(0, 7);
        if (buckets.containsKey(k)) {
          final cur = buckets[k]!;
          buckets[k] = (cur.$1 + it.totalInvested, cur.$2);
        }
      }
      if (it.status == ItemStatus.retired &&
          it.recovered > 0 &&
          it.retiredDate.length >= 7) {
        final k = it.retiredDate.substring(0, 7);
        if (buckets.containsKey(k)) {
          final cur = buckets[k]!;
          buckets[k] = (cur.$1, cur.$2 + it.recovered);
        }
      }
    }
    return keys
        .map((k) => _TrendBucket(
              label: '${int.parse(k.substring(5))}月',
              spend: buckets[k]!.$1,
              recovered: buckets[k]!.$2,
            ))
        .toList();
  }

  List<(AssetItem, String)> _computeMilestones(List<AssetItem> inUse) {
    final res = <(AssetItem, String)>[];
    for (final it in inUse) {
      final days = it.heldDays();
      final daily = it.dailyCost();
      if (days >= 1000) {
        res.add((it, '已跨越千日陪伴 · $days 天'));
      } else if (days >= 365) {
        res.add((it, '已满一周年 · 陪伴 $days 天'));
      } else if (daily < 1.0 && it.totalInvested >= 100) {
        res.add((it, '日均已跌破 ¥1 · 现 ${formatMoney(daily, decimals: 2, privacy: vm.privacyMode)}/天'));
      } else if (days >= 100) {
        res.add((it, '百日相伴达成 · $days 天'));
      }
    }
    res.sort((a, b) => b.$1.heldDays().compareTo(a.$1.heldDays()));
    return res.take(4).toList();
  }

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

        final activeOnly =
            inUse.where((i) => i.status == ItemStatus.active).toList();
        final best = List<AssetItem>.from(activeOnly)
          ..sort((a, b) => a.dailyCost().compareTo(b.dailyCost()));
        final topBest = best.take(3).toList();

        final pressure = List<AssetItem>.from(activeOnly)
          ..sort((a, b) => b.dailyCost().compareTo(a.dailyCost()));
        final topPressure = pressure.take(3).toList();

        final milestones = _computeMilestones(inUse);
        final alerts = inUse.where((i) => i.needsAttention()).toList();
        final trendBuckets = _computeTrendBuckets();
        final trendSpend = trendBuckets.fold(0.0, (s, b) => s + b.spend);
        final trendRec = trendBuckets.fold(0.0, (s, b) => s + b.recovered);

        return CustomScrollView(
          physics: const BouncingScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 16, 16),
                  child: Row(
                    children: [
                      Text(
                        '统计',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.4,
                          color: c.ink,
                        ),
                      ),
                      const Spacer(),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          backgroundColor: c.surfaceSubtle,
                          foregroundColor: c.ink,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 6),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(18),
                          ),
                        ),
                        onPressed: () => Navigator.of(context).push(
                          CupertinoPageRoute(
                            builder: (_) => SharePosterPage(
                              vm: vm,
                              initialStyle: SharePosterStyle.annualReport,
                            ),
                          ),
                        ),
                        icon: const Icon(Icons.auto_stories_outlined, size: 15),
                        label: const Text('年度报告长图', style: TextStyle(fontSize: 12.5)),
                      ),
                    ],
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
                  const SizedBox(height: 16),

                  // Spending vs Recovery Trend Chart
                  HairlineCard(
                    radius: 20,
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '购入与回血趋势',
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w500,
                                      color: c.ink,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '投入 ${formatMoney(trendSpend, privacy: vm.privacyMode)} · 回血 ${formatMoney(trendRec, privacy: vm.privacyMode)}',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: c.inkTertiary,
                                      fontFeatures: const [FontFeature.tabularFigures()],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.all(2),
                              decoration: BoxDecoration(
                                color: c.surfaceSubtle,
                                borderRadius: BorderRadius.circular(9),
                              ),
                              child: Row(
                                children: [
                                  _miniSeg(c, '近12月', !_yearlyTrend,
                                      () => setState(() => _yearlyTrend = false)),
                                  _miniSeg(c, '按年', _yearlyTrend,
                                      () => setState(() => _yearlyTrend = true)),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        SizedBox(
                          height: 126,
                          child: _SpendRecoveryChart(
                            buckets: trendBuckets,
                            spendColor: c.ink,
                            recoveredColor: c.sage,
                            gridColor: c.hairline,
                            labelColor: c.inkTertiary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            _legendDot(c.ink, '新增购入', c.inkTertiary),
                            const SizedBox(width: 14),
                            _legendDot(c.sage, '退役回血', c.inkTertiary),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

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

                  if (topPressure.isNotEmpty) ...[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('回本压力榜（日均最高）',
                            style: TextStyle(fontSize: 12.5, color: c.inkTertiary)),
                        Text('多用或趁早出闲置',
                            style: TextStyle(fontSize: 11.5, color: c.inkTertiary)),
                      ],
                    ),
                    const SizedBox(height: 8),
                    HairlineCard(
                      radius: 20,
                      child: Column(
                        children: [
                          for (var i = 0; i < topPressure.length; i++)
                            _itemTile(
                              context,
                              topPressure[i],
                              subtitle:
                                  '购于 ${topPressure[i].purchaseDate} · 净投入 ${formatMoney(topPressure[i].netCost, privacy: vm.privacyMode)}',
                              trailing:
                                  '${formatMoney(topPressure[i].dailyCost(), decimals: 1, privacy: vm.privacyMode)}/天',
                              trailingColor: c.ochre,
                              showDivider: i > 0,
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 22),
                  ],

                  if (milestones.isNotEmpty) ...[
                    Text('陪伴里程碑',
                        style: TextStyle(fontSize: 12.5, color: c.inkTertiary)),
                    const SizedBox(height: 8),
                    HairlineCard(
                      radius: 20,
                      child: Column(
                        children: [
                          for (var i = 0; i < milestones.length; i++)
                            _itemTile(
                              context,
                              milestones[i].$1,
                              subtitle: milestones[i].$2,
                              subtitleColor: c.sage,
                              showDivider: i > 0,
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 22),
                  ],

                  if (alerts.isNotEmpty) ...[
                    Text('闲置、保修与保养提醒',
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
                              subtitle: _alertSubtitle(alerts[i]),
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

  String _alertSubtitle(AssetItem item) {
    if (item.isMaintenanceDue()) {
      final left = item.maintenanceDaysLeft() ?? 0;
      return left <= 0
          ? '保养 / 耗材已到期 ${-left} 天'
          : '保养 / 耗材剩余 $left 天';
    }
    if (item.status == ItemStatus.idle) {
      return '闲置中 · 已持有 ${item.heldDays()} 天';
    }
    return '保修剩余 ${item.warrantyDaysLeft()} 天';
  }

  Widget _miniSeg(DuwuColors c, String label, bool active, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: active ? c.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(7),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: active ? FontWeight.w600 : FontWeight.w400,
            color: active ? c.ink : c.inkTertiary,
          ),
        ),
      ),
    );
  }

  Widget _legendDot(Color dot, String label, Color textColor) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(label, style: TextStyle(fontSize: 11, color: textColor)),
      ],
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

class _SpendRecoveryChart extends StatelessWidget {
  const _SpendRecoveryChart({
    required this.buckets,
    required this.spendColor,
    required this.recoveredColor,
    required this.gridColor,
    required this.labelColor,
  });

  final List<_TrendBucket> buckets;
  final Color spendColor;
  final Color recoveredColor;
  final Color gridColor;
  final Color labelColor;

  @override
  Widget build(BuildContext context) {
    final maxVal = buckets.fold(
      1.0,
      (m, b) => math.max(m, math.max(b.spend, b.recovered)),
    );

    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (final b in buckets)
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Container(
                          width: buckets.length > 8 ? 6 : 12,
                          height: math.max(
                            b.spend > 0 ? 4.0 : 2.0,
                            (b.spend / maxVal) * 94.0,
                          ),
                          decoration: BoxDecoration(
                            color: b.spend > 0
                                ? spendColor.withValues(alpha: 0.85)
                                : gridColor,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                        if (b.recovered > 0) ...[
                          const SizedBox(width: 2),
                          Container(
                            width: buckets.length > 8 ? 5 : 10,
                            height: math.max(4.0, (b.recovered / maxVal) * 94.0),
                            decoration: BoxDecoration(
                              color: recoveredColor,
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  b.label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: buckets.length > 8 ? 9.5 : 11,
                    color: labelColor,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
