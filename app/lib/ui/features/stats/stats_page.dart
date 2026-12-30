import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';

import '../../../domain/models/item.dart';
import '../../core/formatters.dart';
import '../../core/form_validation.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../app_view_model.dart';
import '../items/item_detail_page.dart';
import '../share/share_poster_page.dart';

part 'stats_trend_section.dart';

const List<FontFeature> _kTabularFigures = [FontFeature.tabularFigures()];

double _measureSingleLineWidth(
  String text,
  TextStyle style,
  TextScaler textScaler,
  TextDirection textDirection,
) {
  return _measureSingleLineSize(text, style, textScaler, textDirection).width;
}

Size _measureSingleLineSize(
  String text,
  TextStyle style,
  TextScaler textScaler,
  TextDirection textDirection,
) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    maxLines: 1,
    textDirection: textDirection,
    textScaler: textScaler,
  )..layout();
  final size = painter.size;
  painter.dispose();
  return size;
}

class _CategoryStat {
  const _CategoryStat({
    required this.name,
    required this.totalValue,
    required this.count,
  });

  final String name;
  final double totalValue;
  final int count;
}

class StatsPage extends StatelessWidget {
  const StatsPage({super.key, required this.vm});
  final AppViewModel vm;

  List<_CategoryStat> _computeCategories(
    List<AssetItem> inUse, {
    required bool privacy,
  }) {
    final values = <String, double>{};
    final counts = <String, int>{};
    for (final it in inUse) {
      final key = it.category.trim().isEmpty ? '未分类' : it.category.trim();
      values[key] = (values[key] ?? 0.0) + it.totalInvested;
      counts[key] = (counts[key] ?? 0) + 1;
    }

    final list = values.keys
        .map(
          (k) =>
              _CategoryStat(name: k, totalValue: values[k]!, count: counts[k]!),
        )
        .toList();

    if (privacy) {
      // Sort strictly by non-sensitive item count when privacy mode is active.
      list.sort((a, b) {
        final byCount = b.count.compareTo(a.count);
        return byCount != 0 ? byCount : a.name.compareTo(b.name);
      });
    } else {
      list.sort((a, b) {
        final byValue = b.totalValue.compareTo(a.totalValue);
        if (byValue != 0) return byValue;
        final byCount = b.count.compareTo(a.count);
        return byCount != 0 ? byCount : a.name.compareTo(b.name);
      });
    }
    return list;
  }

  List<(AssetItem, String)> _computeMilestones(
    List<AssetItem> inUse, {
    required bool privacy,
  }) {
    final res = <(AssetItem, String)>[];
    for (final it in inUse) {
      final days = it.heldDays();
      final daily = it.dailyCost();
      if (days >= 1000) {
        res.add((it, '已跨越千日陪伴 · $days 天'));
      } else if (days >= 365) {
        res.add((it, '已满一周年 · 陪伴 $days 天'));
      } else if (!privacy && daily < 1.0 && it.totalInvested >= 100) {
        res.add((it, '日均已低于 ¥1 · 现 ${formatMoney(daily, decimals: 2)}/天'));
      } else if (days >= 100) {
        res.add((it, '百日相伴达成 · $days 天'));
      }
    }
    res.sort((a, b) => b.$1.heldDays().compareTo(a.$1.heldDays()));
    return res.take(4).toList();
  }

  String _alertSubtitle(AssetItem item) {
    final parts = <String>[];
    if (item.isMaintenanceDue()) {
      final left = item.maintenanceDaysLeft() ?? 0;
      if (left < 0) {
        parts.add('保养 / 耗材已逾期 ${-left} 天');
      } else if (left == 0) {
        parts.add('保养 / 耗材今日到期');
      } else {
        parts.add('保养 / 耗材剩余 $left 天');
      }
    }
    final warrantyLeft = item.warrantyDaysLeft();
    if (warrantyLeft != null &&
        warrantyLeft >= 0 &&
        warrantyLeft <= 45 &&
        warrantyLeft != 99999) {
      parts.add(warrantyLeft == 0 ? '保修今日到期' : '保修剩余 $warrantyLeft 天');
    }
    if (item.status == ItemStatus.idle) {
      parts.add('闲置中 · 已持有 ${item.heldDays()} 天');
    }
    return parts.isEmpty ? '需要关注' : parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final c = context.g;

    return ListenableBuilder(
      listenable: vm,
      builder: (context, _) {
        final privacy = vm.privacyMode;
        final inUse = vm.inUseItems;
        final categories = _computeCategories(inUse, privacy: privacy);

        final activeOnly = inUse
            .where((i) => i.status == ItemStatus.active)
            .toList();

        final List<AssetItem> topBest;
        final List<AssetItem> topHighestDaily;
        final List<AssetItem> longestHeld;
        if (privacy) {
          topBest = const [];
          topHighestDaily = const [];
          final byDays = List<AssetItem>.from(activeOnly)
            ..sort((a, b) {
              final cmp = b.heldDays().compareTo(a.heldDays());
              return cmp != 0 ? cmp : a.name.compareTo(b.name);
            });
          longestHeld = byDays.take(3).toList();
        } else {
          final best = List<AssetItem>.from(activeOnly)
            ..sort((a, b) => a.dailyCost().compareTo(b.dailyCost()));
          topBest = best.take(math.min(3, (best.length + 1) ~/ 2)).toList();

          topHighestDaily = best.reversed
              .take(math.min(3, best.length ~/ 2))
              .toList();
          longestHeld = const [];
        }

        final milestones = _computeMilestones(inUse, privacy: privacy);
        final alerts = inUse.where((i) => i.needsAttention()).toList();

        return SafeArea(
          bottom: false,
          child: CustomScrollView(
            physics: const BouncingScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
                  child: SizedBox(
                    width: double.infinity,
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 12,
                      runSpacing: 8,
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
                        Semantics(
                          hint: '打开年度报告长图',
                          child: TextButton.icon(
                            style: TextButton.styleFrom(
                              backgroundColor: c.surfaceSubtle,
                              foregroundColor: c.ink,
                              minimumSize: const Size(48, 44),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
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
                            icon: const Icon(
                              Icons.auto_stories_outlined,
                              size: 15,
                            ),
                            label: const Text(
                              '年度报告',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                sliver: SliverList.list(
                  children: [
                    _OverviewMetricsCard(
                      thirtyDayCost: vm.totalDailyCost * 30,
                      totalRecovered: vm.totalRecovered,
                      inUseCount: inUse.length,
                      retiredCount: vm.retiredCount,
                      privacy: privacy,
                    ),
                    const SizedBox(height: 16),

                    _TrendSectionCard(items: vm.allItems, privacy: privacy),
                    const SizedBox(height: 16),

                    _CategoryBreakdownCard(
                      categories: categories,
                      totalActiveValue: vm.totalActiveValue,
                      inUseCount: inUse.length,
                      privacy: privacy,
                    ),
                    const SizedBox(height: 22),

                    if (privacy && longestHeld.isNotEmpty) ...[
                      const _SectionHeader(title: '长期陪伴'),
                      const SizedBox(height: 8),
                      HairlineCard(
                        radius: 18,
                        child: Column(
                          children: [
                            for (var i = 0; i < longestHeld.length; i++)
                              _itemTile(
                                context,
                                longestHeld[i],
                                subtitle: '已陪伴 ${longestHeld[i].heldDays()} 天',
                                showDivider: i > 0,
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 22),
                    ],

                    if (!privacy && topBest.isNotEmpty) ...[
                      const _SectionHeader(title: '低成本长伴'),
                      const SizedBox(height: 8),
                      HairlineCard(
                        radius: 18,
                        child: Column(
                          children: [
                            for (var i = 0; i < topBest.length; i++)
                              _itemTile(
                                context,
                                topBest[i],
                                subtitle: '已陪伴 ${topBest[i].heldDays()} 天',
                                trailing:
                                    '${formatMoney(topBest[i].dailyCost(), decimals: 2)}/天',
                                trailingColor: c.sage,
                                showDivider: i > 0,
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 22),
                    ],

                    if (!privacy && topHighestDaily.isNotEmpty) ...[
                      const _SectionHeader(title: '日均较高'),
                      const SizedBox(height: 8),
                      HairlineCard(
                        radius: 18,
                        child: Column(
                          children: [
                            for (var i = 0; i < topHighestDaily.length; i++)
                              _itemTile(
                                context,
                                topHighestDaily[i],
                                subtitle: _highDailySubtitle(
                                  topHighestDaily[i],
                                ),
                                trailing:
                                    '${formatMoney(topHighestDaily[i].dailyCost(), decimals: 1)}/天',
                                trailingColor: c.ochre,
                                showDivider: i > 0,
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 22),
                    ],

                    if (milestones.isNotEmpty) ...[
                      _SectionHeader(title: '陪伴里程碑'),
                      const SizedBox(height: 8),
                      HairlineCard(
                        radius: 18,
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
                      const _SectionHeader(title: '闲置、保修与保养提醒'),
                      const SizedBox(height: 8),
                      HairlineCard(
                        radius: 18,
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
          ),
        );
      },
    );
  }

  String _highDailySubtitle(AssetItem item) {
    final date = item.purchaseDate.trim();
    final net = '净投入 ${formatMoney(item.netCost)}';
    return date.isNotEmpty ? '购于 $date · $net' : net;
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
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => Navigator.of(context).push(
          CupertinoPageRoute(
            builder: (_) => ItemDetailPage(vm: vm, itemId: item.id),
          ),
        ),
        child: Container(
          decoration: showDivider
              ? BoxDecoration(
                  border: Border(
                    top: BorderSide(color: c.hairline, width: 0.6),
                  ),
                )
              : null,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final textScaler = MediaQuery.textScalerOf(context);
              final textDirection = Directionality.of(context);
              final trailingStyle = TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: trailingColor ?? c.ink,
                fontFeatures: _kTabularFigures,
              );
              const photoSize = 42.0;
              const photoGap = 12.0;
              final contentWidth = math.max(
                0.0,
                constraints.maxWidth - photoSize - photoGap,
              );
              final trailingWidth = trailing == null
                  ? 0.0
                  : _measureSingleLineWidth(
                      trailing,
                      trailingStyle,
                      textScaler,
                      textDirection,
                    );
              final stackTrailing =
                  trailing != null &&
                  (trailingWidth > contentWidth * 0.48 ||
                      contentWidth - trailingWidth - 10.0 < 100.0);

              return Row(
                crossAxisAlignment: stackTrailing
                    ? CrossAxisAlignment.start
                    : CrossAxisAlignment.center,
                children: [
                  SizedBox(
                    width: photoSize,
                    height: photoSize,
                    child: ProductPhotoStage(
                      imageUrl: item.imageUrl,
                      serverBaseUrl: vm.serverConfig.baseUrl,
                      category: item.category,
                      compact: true,
                      thumbnailWidth: 240,
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  const SizedBox(width: photoGap),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            height: 1.3,
                            fontWeight: FontWeight.w500,
                            color: c.ink,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          subtitle,
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.35,
                            color: subtitleColor ?? c.inkTertiary,
                            fontFeatures: _kTabularFigures,
                          ),
                        ),
                        if (stackTrailing) ...[
                          const SizedBox(height: 4),
                          _SingleLineAmount(trailing, style: trailingStyle),
                        ],
                      ],
                    ),
                  ),
                  if (trailing != null && !stackTrailing) ...[
                    const SizedBox(width: 10),
                    Text(
                      trailing,
                      maxLines: 1,
                      softWrap: false,
                      style: trailingStyle,
                    ),
                  ] else if (trailing == null) ...[
                    const SizedBox(width: 8),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: c.inkTertiary,
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _OverviewMetricsCard extends StatelessWidget {
  const _OverviewMetricsCard({
    required this.thirtyDayCost,
    required this.totalRecovered,
    required this.inUseCount,
    required this.retiredCount,
    required this.privacy,
  });

  final double thirtyDayCost;
  final double totalRecovered;
  final int inUseCount;
  final int retiredCount;
  final bool privacy;

  void _explain(BuildContext context) {
    final c = context.g;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: c.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 0, 22, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SheetHandle(),
              Text(
                '月均持有成本',
                style: TextStyle(
                  color: c.ink,
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '每件在役物品的净投入除以持有天数，得到日均成本。把 $inUseCount 件在役物品的日均成本相加，再乘以 30，估算一个月的持有成本。',
                style: TextStyle(
                  color: c.inkSecondary,
                  fontSize: 14,
                  height: 1.6,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '新买的物品持有时间短，可能暂时拉高这个数字。它不代表本月的实际支出。',
                style: TextStyle(
                  color: c.inkSecondary,
                  fontSize: 14,
                  height: 1.6,
                ),
              ),
              const SizedBox(height: 24),
              Text(
                '累计回血',
                style: TextStyle(
                  color: c.ink,
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '所有物品已收回的金额之和，包含历年记录。当前共退役 $retiredCount 件物品。',
                style: TextStyle(
                  color: c.inkSecondary,
                  fontSize: 14,
                  height: 1.6,
                ),
              ),
              const SizedBox(height: 16),
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(
                  '知道了',
                  style: TextStyle(color: c.ink, fontSize: 15),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    const leftTitle = '月均持有成本';
    const rightTitle = '累计回血';
    final left = formatMoney(thirtyDayCost, privacy: privacy);
    final right = formatMoney(totalRecovered, privacy: privacy);
    final title = TextStyle(fontSize: 13, height: 1.35, color: c.inkSecondary);
    const value = TextStyle(
      fontSize: 22,
      height: 1.2,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.35,
      fontFeatures: _kTabularFigures,
    );
    Widget metric(
      String label,
      String amount,
      Color color, {
      bool info = false,
    }) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Flexible(child: Text(label, style: title)),
              if (info) ...[
                const SizedBox(width: 4),
                Icon(
                  Icons.info_outline_rounded,
                  size: 14,
                  color: c.inkTertiary,
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          _SingleLineAmount(amount, style: value.copyWith(color: color)),
        ],
      );
    }

    return Semantics(
      button: true,
      hint: '查看统计口径',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _explain(context),
        child: HairlineCard(
          radius: 20,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 19),
          child: LayoutBuilder(
            builder: (context, box) {
              final scaler = MediaQuery.textScalerOf(context);
              final direction = Directionality.of(context);
              double width(String s, TextStyle style) =>
                  _measureSingleLineWidth(s, style, scaler, direction);
              final leftMin = math.max(
                width(leftTitle, title) + 20,
                width(left, value),
              );
              final rightMin = math.max(
                width(rightTitle, title),
                width(right, value),
              );
              final a = metric(leftTitle, left, c.ink, info: true);
              final b = metric(rightTitle, right, c.sage);
              const gap = 16.0;
              final available = box.maxWidth - 2 * gap - 1;
              // Let either amount borrow spare width before stacking. A shared
              // baseline makes cents and currency signs easy to scan together.
              if (leftMin + rightMin + 4 > available) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    a,
                    Divider(color: c.hairline, height: 29),
                    b,
                  ],
                );
              }
              final leftWidth = (available / 2)
                  .clamp(leftMin + 2, available - rightMin - 2)
                  .toDouble();
              return IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(width: leftWidth, child: a),
                    VerticalDivider(
                      width: 2 * gap + 1,
                      thickness: 1,
                      color: c.hairline,
                    ),
                    Expanded(child: b),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _CategoryBreakdownCard extends StatelessWidget {
  const _CategoryBreakdownCard({
    required this.categories,
    required this.totalActiveValue,
    required this.inUseCount,
    required this.privacy,
  });

  final List<_CategoryStat> categories;
  final double totalActiveValue;
  final int inUseCount;
  final bool privacy;

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    return HairlineCard(
      radius: 18,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 4,
            children: [
              Text(
                '品类构成',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: c.ink,
                ),
              ),
              Text(
                privacy ? '共 $inUseCount 件' : formatMoney(totalActiveValue),
                style: TextStyle(
                  fontSize: 12.5,
                  color: c.inkTertiary,
                  fontFeatures: _kTabularFigures,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (categories.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                '暂无在用物品',
                style: TextStyle(fontSize: 13, color: c.inkTertiary),
              ),
            )
          else if (privacy) ...[
            Text(
              '按在役件数排列',
              style: TextStyle(fontSize: 12, color: c.inkTertiary),
            ),
            const SizedBox(height: 10),
            for (var i = 0; i < categories.length; i++)
              _buildPrivacyCategoryRow(c, categories[i], showDivider: i > 0),
          ] else
            LayoutBuilder(
              builder: (context, constraints) {
                final textScaler = MediaQuery.textScalerOf(context);
                final textDirection = Directionality.of(context);
                final nameStyle = TextStyle(
                  fontSize: 13.5,
                  height: 1.3,
                  color: c.ink,
                );
                final amountStyle = TextStyle(
                  fontSize: 13,
                  height: 1.3,
                  fontWeight: FontWeight.w500,
                  color: c.inkSecondary,
                  fontFeatures: _kTabularFigures,
                );
                final pctStyle = TextStyle(
                  fontSize: 12,
                  height: 1.3,
                  color: c.inkTertiary,
                  fontFeatures: _kTabularFigures,
                );
                final pctColWidth =
                    _measureSingleLineWidth(
                      '100%',
                      pctStyle,
                      textScaler,
                      textDirection,
                    ) +
                    4.0;

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < categories.length; i++)
                      _buildCategoryRow(
                        c: c,
                        stat: categories[i],
                        index: i,
                        maxWidth: constraints.maxWidth,
                        nameStyle: nameStyle,
                        amountStyle: amountStyle,
                        pctStyle: pctStyle,
                        pctColWidth: pctColWidth,
                        textScaler: textScaler,
                        textDirection: textDirection,
                      ),
                  ],
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildPrivacyCategoryRow(
    DuwuColors c,
    _CategoryStat stat, {
    required bool showDivider,
  }) {
    return Container(
      decoration: showDivider
          ? BoxDecoration(
              border: Border(top: BorderSide(color: c.hairline, width: 0.6)),
            )
          : null,
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              stat.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13.5, height: 1.3, color: c.ink),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            '${stat.count} 件',
            maxLines: 1,
            softWrap: false,
            style: TextStyle(
              fontSize: 13,
              height: 1.3,
              color: c.inkSecondary,
              fontFeatures: _kTabularFigures,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryRow({
    required DuwuColors c,
    required _CategoryStat stat,
    required int index,
    required double maxWidth,
    required TextStyle nameStyle,
    required TextStyle amountStyle,
    required TextStyle pctStyle,
    required double pctColWidth,
    required TextScaler textScaler,
    required TextDirection textDirection,
  }) {
    final amountText = formatMoney(stat.totalValue);
    final hasInvestment = totalActiveValue > 0 && stat.totalValue > 0;
    final ratio = hasInvestment
        ? (stat.totalValue / totalActiveValue).clamp(0.0, 1.0)
        : 0.0;
    final String pctText;
    if (!hasInvestment) {
      pctText = '0%';
    } else {
      final rounded = (ratio * 100).round();
      pctText = rounded == 0 ? '<1%' : '$rounded%';
    }

    final amountWidth = _measureSingleLineWidth(
      amountText,
      amountStyle,
      textScaler,
      textDirection,
    );
    final rightWidth = amountWidth + 8.0 + pctColWidth;
    final stackRow = maxWidth - rightWidth - 12.0 < 84.0;

    return Padding(
      padding: EdgeInsets.only(top: index == 0 ? 0 : 12),
      child: MergeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!stackRow)
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Expanded(
                    child: Text(
                      stat.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: nameStyle,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    amountText,
                    maxLines: 1,
                    softWrap: false,
                    style: amountStyle,
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: pctColWidth,
                    child: Text(
                      pctText,
                      maxLines: 1,
                      softWrap: false,
                      textAlign: TextAlign.right,
                      style: pctStyle,
                    ),
                  ),
                ],
              )
            else ...[
              Text(
                stat.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: nameStyle,
              ),
              const SizedBox(height: 3),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Flexible(
                    child: _SingleLineAmount(
                      amountText,
                      style: amountStyle,
                      alignment: Alignment.centerRight,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(pctText, maxLines: 1, softWrap: false, style: pctStyle),
                ],
              ),
            ],
            const SizedBox(height: 6),
            // Draw only the subtle empty track when investment is zero.
            SizedBox(
              height: 4,
              width: double.infinity,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: c.surfaceSubtle,
                  borderRadius: BorderRadius.circular(2),
                ),
                child: hasInvestment
                    ? Align(
                        alignment: Alignment.centerLeft,
                        child: Container(
                          key: ValueKey<String>(
                            'category_bar_fill_${stat.name}',
                          ),
                          width: math.max(2.0, maxWidth * ratio),
                          height: 4,
                          decoration: BoxDecoration(
                            color: index == 0
                                ? c.ink.withValues(alpha: 0.78)
                                : c.ink.withValues(alpha: 0.42),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      )
                    : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title});
  final String title;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(
      title,
      style: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: context.g.ink,
      ),
    ),
  );
}

/// Renders a single-line tabular amount that never wraps or truncates;
/// scales down only when horizontal space is exhausted.
class _SingleLineAmount extends StatelessWidget {
  const _SingleLineAmount(
    this.text, {
    required this.style,
    this.alignment = Alignment.centerLeft,
  });

  final String text;
  final TextStyle style;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: alignment,
      child: Text(text, maxLines: 1, softWrap: false, style: style),
    );
  }
}
