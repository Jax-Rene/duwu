part of 'stats_page.dart';

class _TrendBucket {
  _TrendBucket(this.date, this.yearly);
  final DateTime date;
  final bool yearly;

  String get label => yearly ? '${date.year}' : '${date.month}月';
  String get fullLabel =>
      yearly ? '${date.year}年' : '${date.year}年${date.month}月';
  double spend = 0;
  double recovered = 0;
  int purchased = 0;
  int retired = 0;
}

// Keep the purchase cohort definition shared by the annual report. A retired
// item can be counted in a different period from the original purchase.
List<_TrendBucket> _periods(
  List<AssetItem> items,
  bool yearly,
  DateTime today,
) {
  final byDate = <DateTime, _TrendBucket>{};
  if (!yearly) {
    for (var i = 11; i >= 0; i--) {
      final date = DateTime(today.year, today.month - i);
      byDate[date] = _TrendBucket(date, false);
    }
  }
  _TrendBucket? period(String raw) {
    final date = DateTime.tryParse(raw.trim());
    if (date == null ||
        date.year < kPurchaseDateMin.year ||
        date.year > today.year) {
      return null;
    }
    if (!yearly) return byDate[DateTime(date.year, date.month)];
    final year = DateTime(date.year);
    return byDate.putIfAbsent(year, () => _TrendBucket(year, true));
  }

  for (final item in items) {
    final purchase = period(item.purchaseDate);
    if (purchase != null) {
      purchase.spend += item.totalInvested;
      purchase.purchased++;
    }
    if (item.status != ItemStatus.retired) continue;
    final retirement = period(item.retiredDate);
    if (retirement != null) {
      retirement.recovered += item.recovered;
      retirement.retired++;
    }
  }
  final result = byDate.values.toList();
  if (yearly) result.sort((a, b) => a.date.compareTo(b.date));
  return result;
}

typedef _TrendLayoutMetrics = ({
  double headingWidth,
  double headingHeight,
  double maxReadoutPairWidth,
  double readoutItemMinHeight,
});

class _TrendSectionCard extends StatefulWidget {
  const _TrendSectionCard({required this.items, required this.privacy});
  final List<AssetItem> items;
  final bool privacy;

  @override
  State<_TrendSectionCard> createState() => _TrendSectionCardState();
}

class _TrendSectionCardState extends State<_TrendSectionCard>
    with AutomaticKeepAliveClientMixin {
  bool yearly = false;
  DateTime? selected;
  DateTime? _yearWindowStart;
  bool _periodsSheetOpen = false;
  Route<dynamic>? _periodsSheetRoute;
  _TrendLayoutMetrics? _metricsCache;
  (int, double, TextScaler, TextDirection, TextStyle)? _metricsKey;
  late List<_TrendBucket> periods;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    periods = _periods(widget.items, yearly, DateTime.now());
  }

  @override
  void dispose() {
    _periodsSheetOpen = false;
    _periodsSheetRoute = null;
    _metricsCache = null;
    super.dispose();
  }

  // Keep the visible six-year slice anchored while scrubbing inside it.
  int _windowStartIndex(List<_TrendBucket> list, int selectedIndex) {
    if (!yearly || list.length <= 6) return 0;
    final maxStart = list.length - 6;
    if (selectedIndex < 0) return maxStart;
    final anchor = _yearWindowStart;
    if (anchor == null) return math.min(maxStart, selectedIndex);
    var start = list.indexWhere((b) => !b.date.isBefore(anchor));
    if (start < 0 || start > maxStart) start = maxStart;
    if (selectedIndex < start) {
      start = selectedIndex;
    } else if (selectedIndex >= start + 6) {
      start = math.min(maxStart, selectedIndex - 5);
    }
    return start;
  }

  void _dismissPeriodsSheetIfOpen() {
    final route = _periodsSheetRoute;
    if (route == null || !route.isActive) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.privacy || !route.isActive) return;
      route.navigator?.removeRoute(route);
    });
  }

  @override
  void didUpdateWidget(covariant _TrendSectionCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    periods = _periods(widget.items, yearly, DateTime.now());
    _metricsCache = null;
    final selectedIdx = periods.indexWhere((b) => b.date == selected);
    if (widget.privacy || selectedIdx < 0) {
      selected = null;
      _yearWindowStart = null;
    } else if (yearly && _yearWindowStart != null) {
      final start = _windowStartIndex(periods, selectedIdx);
      _yearWindowStart = periods[start].date;
    }
    if (widget.privacy) {
      _dismissPeriodsSheetIfOpen();
    }
  }

  void _switch(bool next) {
    setState(() {
      selected = null;
      _yearWindowStart = null;
      _metricsCache = null;
      yearly = next;
      periods = _periods(widget.items, yearly, DateTime.now());
    });
  }

  Future<void> _showPeriods() async {
    if (_periodsSheetOpen || widget.privacy) return;
    _periodsSheetOpen = true;
    final c = context.g;
    final sheetYearly = yearly;
    final all = periods.reversed.toList();
    final DateTime? chosen;
    try {
      chosen = await showModalBottomSheet<DateTime>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: c.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        builder: (ctx) {
          _periodsSheetRoute = ModalRoute.of(ctx);
          return FractionallySizedBox(
            heightFactor: 0.78,
            child: SafeArea(
              top: false,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                children: [
                  const SheetHandle(),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          sheetYearly ? '年度明细' : '月度明细',
                          style: TextStyle(
                            color: c.ink,
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(ctx),
                        icon: Icon(Icons.close_rounded, color: c.ink),
                        tooltip: '关闭',
                      ),
                    ],
                  ),
                  Text(
                    '购入按购买日期汇总，包含后续追加费用。回血按退役日期汇总。',
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.5,
                      color: c.inkSecondary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  for (final p in all)
                    Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: () => Navigator.pop(ctx, p.date),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          decoration: BoxDecoration(
                            border: Border(
                              top: BorderSide(width: 0.7, color: c.hairline),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                p.fullLabel,
                                style: TextStyle(
                                  fontSize: 14,
                                  color: c.ink,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 5),
                              _readout(c, p.spend, p.recovered),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      );
    } finally {
      _periodsSheetOpen = false;
      _periodsSheetRoute = null;
    }
    if (chosen != null && mounted && !widget.privacy && yearly == sheetYearly) {
      final idx = periods.indexWhere((p) => p.date == chosen);
      if (idx >= 0) {
        setState(() {
          selected = chosen;
          if (yearly) {
            final start = math.min(math.max(0, periods.length - 6), idx);
            _yearWindowStart = periods[start].date;
          } else {
            _yearWindowStart = null;
          }
        });
      }
    }
  }

  // Keep the same layout while the selection moves. The dataset is replaced
  // and the cache cleared in didUpdateWidget and _switch.
  _TrendLayoutMetrics _layoutMetrics(
    BuildContext context,
    double cardWidth,
    List<_TrendBucket> shown,
    double spend,
    double rec,
    int start,
    bool canOpen,
  ) {
    final textScaler = MediaQuery.textScalerOf(context);
    final textDirection = Directionality.of(context);
    final defaultStyle = DefaultTextStyle.of(context).style;
    final key = (start, cardWidth, textScaler, textDirection, defaultStyle);
    final cached = _metricsCache;
    if (cached != null && _metricsKey == key) return cached;

    final headingStyle = defaultStyle.merge(
      const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600),
    );
    final iconWidth = canOpen ? 21.0 : 0.0;
    final titleSpace = math.max(1.0, cardWidth - iconWidth);
    var headingWidth = 0.0;
    var headingHeight = 48.0;
    for (final label in [
      '购入与回血',
      if (canOpen)
        for (final b in shown) b.fullLabel,
    ]) {
      final painter = TextPainter(
        text: TextSpan(text: label, style: headingStyle),
        textDirection: textDirection,
        textScaler: textScaler,
      )..layout(maxWidth: titleSpace);
      headingWidth = math.max(
        headingWidth,
        painter.maxIntrinsicWidth + iconWidth,
      );
      headingHeight = math.max(headingHeight, painter.height);
      painter.dispose();
    }

    var maxReadoutPairWidth = 0.0;
    var readoutItemMinHeight = 0.0;
    if (canOpen) {
      final labelStyle = defaultStyle.merge(const TextStyle(fontSize: 12));
      final valueStyle = defaultStyle.merge(
        const TextStyle(
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
          fontFeatures: _kTabularFigures,
        ),
      );
      final buyLabelSize = _measureSingleLineSize(
        '购入',
        labelStyle,
        textScaler,
        textDirection,
      );
      final recLabelSize = _measureSingleLineSize(
        '回血',
        labelStyle,
        textScaler,
        textDirection,
      );
      final valueHeight = _measureSingleLineSize(
        '¥0',
        valueStyle,
        textScaler,
        textDirection,
      ).height;
      readoutItemMinHeight = math.max(
        7.0,
        math.max(
          math.max(buyLabelSize.height, recLabelSize.height),
          valueHeight,
        ),
      );

      // Dot (7) + gap (6) + label + gap (5).
      final buyPrefix = 18.0 + buyLabelSize.width;
      final recPrefix = 18.0 + recLabelSize.width;
      final amountWidths = <String, double>{};
      double amountWidth(double v) {
        final formatted = formatMoney(v);
        return amountWidths.putIfAbsent(
          formatted,
          () => _measureSingleLineWidth(
            formatted,
            valueStyle,
            textScaler,
            textDirection,
          ),
        );
      }

      double pairWidth(double s, double r) {
        final left = (buyPrefix + amountWidth(s)).ceilToDouble();
        final right = (recPrefix + amountWidth(r)).ceilToDouble();
        return left + 18.0 + right;
      }

      maxReadoutPairWidth = pairWidth(spend, rec);
      for (final b in shown) {
        final w = pairWidth(b.spend, b.recovered);
        if (w > maxReadoutPairWidth) maxReadoutPairWidth = w;
      }
    }

    _metricsKey = key;
    return _metricsCache = (
      headingWidth: math.min(cardWidth, headingWidth.ceilToDouble()),
      headingHeight: headingHeight,
      maxReadoutPairWidth: maxReadoutPairWidth,
      readoutItemMinHeight: readoutItemMinHeight,
    );
  }

  Widget _readout(
    DuwuColors c,
    double bought,
    double recovered, {
    double? maxWidth,
    bool stacked = false,
    double? minItemHeight,
  }) {
    Widget buildWrap(double width) => Wrap(
      direction: stacked ? Axis.vertical : Axis.horizontal,
      spacing: stacked ? 5 : 18,
      runSpacing: 5,
      children: [
        _InlineLegendValue(
          dotColor: c.ink,
          label: '购入',
          value: formatMoney(bought),
          valueColor: c.ink,
          maxWidth: width,
          minHeight: minItemHeight,
        ),
        _InlineLegendValue(
          dotColor: c.sage,
          label: '回血',
          value: formatMoney(recovered),
          valueColor: c.sage,
          maxWidth: width,
          minHeight: minItemHeight,
        ),
      ],
    );
    if (maxWidth != null) return buildWrap(maxWidth);
    return LayoutBuilder(builder: (context, box) => buildWrap(box.maxWidth));
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final c = context.g;
    // Keep up to six years legible. An earlier year picked from the detail
    // list anchors its six-year window until selection is cleared.
    final index = periods.indexWhere((b) => b.date == selected);
    final active = index < 0 ? null : periods[index];
    final start = _windowStartIndex(periods, index);
    final shown = yearly ? periods.skip(start).take(6).toList() : periods;
    final spend = shown.fold(0.0, (s, b) => s + b.spend);
    final rec = shown.fold(0.0, (s, b) => s + b.recovered);
    final hasData = shown.any((b) => b.purchased + b.retired > 0);
    final canOpen =
        !widget.privacy && (hasData || yearly && periods.isNotEmpty);
    final heading = active?.fullLabel ?? '购入与回血';
    return HairlineCard(
      radius: 20,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
      child: LayoutBuilder(
        builder: (context, box) {
          final cardWidth = box.maxWidth;
          final metrics = _layoutMetrics(
            context,
            cardWidth,
            shown,
            spend,
            rec,
            start,
            canOpen,
          );
          final stackedReadout = metrics.maxReadoutPairWidth > cardWidth;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 2,
                children: [
                  Semantics(
                    button: canOpen,
                    hint: canOpen ? (active == null ? '查看所有明细' : '返回合计') : null,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: !canOpen
                          ? null
                          : active == null
                          ? _showPeriods
                          : () => setState(() {
                              selected = null;
                              _yearWindowStart = null;
                            }),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minWidth: metrics.headingWidth,
                          minHeight: metrics.headingHeight,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                heading,
                                style: TextStyle(
                                  color: c.ink,
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (canOpen) ...[
                              const SizedBox(width: 4),
                              Icon(
                                active == null
                                    ? Icons.chevron_right_rounded
                                    : Icons.close_rounded,
                                size: 17,
                                color: c.inkTertiary,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                  _TrendPeriodToggle(yearly: yearly, onChanged: _switch),
                ],
              ),
              const SizedBox(height: 4),
              if (yearly && periods.length > shown.length) ...[
                Text(
                  active == null
                      ? '${shown.first.date.year}–${shown.last.date.year} 年合计'
                      : '${shown.first.date.year}–${shown.last.date.year} 年',
                  style: TextStyle(fontSize: 12, color: c.inkSecondary),
                ),
                const SizedBox(height: 5),
              ],
              if (!hasData)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  child: Text(
                    yearly ? '暂无购入或回血记录' : '近12个月暂无购入或回血记录',
                    style: TextStyle(fontSize: 13, color: c.inkTertiary),
                  ),
                )
              else if (widget.privacy)
                Text(
                  '新增购入 ${shown.fold(0, (s, b) => s + b.purchased)} 件  ·  退役 ${shown.fold(0, (s, b) => s + b.retired)} 件',
                  style: TextStyle(fontSize: 14, color: c.inkSecondary),
                )
              else ...[
                Semantics(
                  liveRegion: true,
                  label: active == null
                      ? (yearly
                            ? '${shown.first.date.year} 至 ${shown.last.date.year} 年合计'
                            : '近12月合计')
                      : active.fullLabel,
                  child: _readout(
                    c,
                    active?.spend ?? spend,
                    active?.recovered ?? rec,
                    maxWidth: cardWidth,
                    stacked: stackedReadout,
                    minItemHeight: metrics.readoutItemMinHeight,
                  ),
                ),
                if (spend > 0 || rec > 0) ...[
                  const SizedBox(height: 14),
                  _SpendRecoveryChart(
                    buckets: shown,
                    selectedIndex: active == null ? null : index - start,
                    spendColor: c.ink,
                    recoveredColor: c.sage,
                    gridColor: c.ink.withValues(alpha: c.isDark ? 0.12 : 0.08),
                    baselineColor: c.ink.withValues(
                      alpha: c.isDark ? 0.24 : 0.16,
                    ),
                    highlightColor: c.ink.withValues(
                      alpha: c.isDark ? 0.10 : 0.055,
                    ),
                    labelColor: c.inkTertiary,
                    activeLabelColor: c.ink,
                    onSelectIndex: (i) {
                      if (i == null) {
                        if (selected != null || _yearWindowStart != null) {
                          setState(() {
                            selected = null;
                            _yearWindowStart = null;
                          });
                        }
                        return;
                      }
                      if (i < 0 || i >= shown.length) return;
                      final next = shown[i].date;
                      final nextAnchor = yearly
                          ? (_yearWindowStart ?? shown.first.date)
                          : null;
                      if (next != selected || nextAnchor != _yearWindowStart) {
                        setState(() {
                          selected = next;
                          _yearWindowStart = nextAnchor;
                        });
                      }
                    },
                  ),
                ],
              ],
            ],
          );
        },
      ),
    );
  }
}

class _TrendPeriodToggle extends StatelessWidget {
  const _TrendPeriodToggle({required this.yearly, required this.onChanged});

  final bool yearly;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildOption(
          c: c,
          label: '近12月',
          selected: !yearly,
          isLeading: true,
          onTap: () => onChanged(false),
        ),
        _buildOption(
          c: c,
          label: '按年',
          selected: yearly,
          isLeading: false,
          onTap: () => onChanged(true),
        ),
      ],
    );
  }

  Widget _buildOption({
    required DuwuColors c,
    required String label,
    required bool selected,
    required bool isLeading,
    required VoidCallback onTap,
  }) {
    final outerRadius = isLeading
        ? const BorderRadius.horizontal(left: Radius.circular(10))
        : const BorderRadius.horizontal(right: Radius.circular(10));
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: outerRadius,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 52, minHeight: 48),
            child: Center(
              child: Container(
                padding: EdgeInsets.fromLTRB(
                  isLeading ? 3 : 2,
                  3,
                  isLeading ? 2 : 3,
                  3,
                ),
                decoration: BoxDecoration(
                  color: c.surfaceSubtle,
                  borderRadius: outerRadius,
                ),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: selected ? c.surface : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                    border: selected
                        ? Border.all(color: c.hairline, width: 0.6)
                        : null,
                  ),
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                      color: selected ? c.ink : c.inkTertiary,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _InlineLegendValue extends StatelessWidget {
  const _InlineLegendValue({
    required this.dotColor,
    required this.label,
    required this.value,
    required this.valueColor,
    required this.maxWidth,
    this.minHeight,
  });

  final Color dotColor;
  final String label;
  final String value;
  final Color valueColor;
  final double maxWidth;
  final double? minHeight;

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: maxWidth,
        minHeight: minHeight ?? 0,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: dotColor,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 6),
          Text(label, style: TextStyle(fontSize: 12, color: c.inkTertiary)),
          const SizedBox(width: 5),
          Flexible(
            child: _SingleLineAmount(
              value,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: valueColor,
                fontFeatures: _kTabularFigures,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SpendRecoveryChart extends StatelessWidget {
  const _SpendRecoveryChart({
    required this.buckets,
    required this.selectedIndex,
    required this.spendColor,
    required this.recoveredColor,
    required this.gridColor,
    required this.baselineColor,
    required this.highlightColor,
    required this.labelColor,
    required this.activeLabelColor,
    required this.onSelectIndex,
  });

  final List<_TrendBucket> buckets;
  final int? selectedIndex;
  final Color spendColor;
  final Color recoveredColor;
  final Color gridColor;
  final Color baselineColor;
  final Color highlightColor;
  final Color labelColor;
  final Color activeLabelColor;
  final ValueChanged<int?> onSelectIndex;

  // Choose a round ceiling without changing the exact amounts in the readout.
  double get _axisMax {
    final peak = buckets.fold(
      0.0,
      (m, b) => math.max(m, math.max(b.spend, b.recovered)),
    );
    if (peak <= 0 || !peak.isFinite) return 1;
    final unit =
        math.pow(10, (math.log(peak) / math.ln10).floor()).toDouble() / 2;
    if (unit == 0) return peak;
    final limit = (peak / unit).ceil() * unit;
    return limit.isFinite ? limit : peak;
  }

  String _tick(double v) {
    final factor = v >= 100000000
        ? 100000000
        : v >= 10000
        ? 10000
        : 1;
    final label = factor == 1 ? '' : (factor == 10000 ? '万' : '亿');
    final scaled = v / factor;
    final amount = formatMoney(
      scaled,
      decimals: scaled < 0.1 && scaled > 0 ? 3 : null,
    ).replaceFirst('¥', '');
    final trimmed = amount.contains('.')
        ? amount.replaceFirst(RegExp(r'\.?0+$'), '')
        : amount;
    return '$trimmed$label';
  }

  int _indexForDx(double dx, double width) {
    if (buckets.isEmpty || width <= 0) return 0;
    final slotWidth = width / buckets.length;
    return (dx / slotWidth).floor().clamp(0, buckets.length - 1);
  }

  @override
  Widget build(BuildContext context) {
    final textScaler = MediaQuery.textScalerOf(context);
    final textDirection = Directionality.of(context);
    final axisStyle = DefaultTextStyle.of(context).style.merge(
      TextStyle(
        fontSize: buckets.length > 8 ? 10.5 : 11.5,
        color: labelColor,
        fontFeatures: _kTabularFigures,
      ),
    );
    final activeAxisStyle = axisStyle.copyWith(
      color: activeLabelColor,
      fontWeight: FontWeight.w600,
    );
    final ceiling = _axisMax;
    final ticks = [_tick(ceiling), _tick(ceiling / 2), '0'];
    final tickLabelHeight = ticks
        .map(
          (label) => _measureSingleLineSize(
            label,
            axisStyle,
            textScaler,
            textDirection,
          ).height,
        )
        .reduce(math.max);
    final sampleLabel = buckets.isNotEmpty ? buckets.last.label : '12月';
    final xAxisLabelHeight = math.max(
      _measureSingleLineSize(
        sampleLabel,
        axisStyle,
        textScaler,
        textDirection,
      ).height,
      _measureSingleLineSize(
        sampleLabel,
        activeAxisStyle,
        textScaler,
        textDirection,
      ).height,
    );
    const plotHeight = 112.0;
    final topPadding = math.max(8.0, tickLabelHeight * .55);
    final tickWidth =
        ticks
            .map(
              (label) => _measureSingleLineWidth(
                label,
                axisStyle,
                textScaler,
                textDirection,
              ),
            )
            .reduce(math.max)
            .ceilToDouble() +
        2;
    const axisGap = 8.0;
    final totalHeight =
        topPadding + plotHeight + axisGap + xAxisLabelHeight + 2.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final showTicks = tickWidth + 8 <= constraints.maxWidth * .26;
        final chartWidth =
            constraints.maxWidth - (showTicks ? tickWidth + 8 : 0.0);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (showTicks) ...[
              ExcludeSemantics(
                child: SizedBox(
                  width: tickWidth,
                  height: totalHeight,
                  child: Stack(
                    children: [
                      for (var i = 0; i < ticks.length; i++)
                        Positioned(
                          top:
                              topPadding +
                              (plotHeight * i / 2) -
                              tickLabelHeight / 2,
                          left: 0,
                          right: 0,
                          child: Text(
                            ticks[i],
                            textAlign: TextAlign.right,
                            maxLines: 1,
                            style: axisStyle,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
            ],
            SizedBox(
              key: const ValueKey<String>('stats_trend_chart'),
              height: totalHeight,
              width: chartWidth,
              child: GestureDetector(
                excludeFromSemantics: true,
                dragStartBehavior: DragStartBehavior.down,
                behavior: HitTestBehavior.opaque,
                onTapUp: (details) {
                  if (buckets.isEmpty) return;
                  final idx = _indexForDx(details.localPosition.dx, chartWidth);
                  onSelectIndex(idx == selectedIndex ? null : idx);
                },
                onHorizontalDragStart: (details) {
                  if (buckets.isEmpty) return;
                  final idx = _indexForDx(details.localPosition.dx, chartWidth);
                  if (idx != selectedIndex) onSelectIndex(idx);
                },
                onHorizontalDragUpdate: (details) {
                  if (buckets.isEmpty) return;
                  final idx = _indexForDx(details.localPosition.dx, chartWidth);
                  if (idx != selectedIndex) onSelectIndex(idx);
                },
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ExcludeSemantics(
                      child: CustomPaint(
                        painter: _SpendRecoveryPainter(
                          ceiling: ceiling,
                          buckets: buckets,
                          selectedIndex: selectedIndex,
                          spendColor: spendColor,
                          recoveredColor: recoveredColor,
                          gridColor: gridColor,
                          baselineColor: baselineColor,
                          highlightColor: highlightColor,
                          labelColor: labelColor,
                          activeLabelColor: activeLabelColor,
                          axisStyle: axisStyle,
                          topPadding: topPadding,
                          plotHeight: plotHeight,
                          axisGap: axisGap,
                          textScaler: textScaler,
                          textDirection: textDirection,
                        ),
                      ),
                    ),
                    // Per-bucket semantic regions so screen readers can step through
                    // exact figures for every month or year.
                    Row(
                      children: [
                        for (var i = 0; i < buckets.length; i++)
                          Expanded(
                            child: Semantics(
                              button: true,
                              selected: selectedIndex == i,
                              label:
                                  '${buckets[i].fullLabel}，购入 ${formatMoney(buckets[i].spend)}，回血 ${formatMoney(buckets[i].recovered)}',
                              hint: selectedIndex == i ? '再次点击取消选择' : '点击查看详情',
                              onTap: () =>
                                  onSelectIndex(selectedIndex == i ? null : i),
                              child: const SizedBox.expand(),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _SpendRecoveryPainter extends CustomPainter {
  final double ceiling;
  const _SpendRecoveryPainter({
    required this.ceiling,
    required this.buckets,
    required this.selectedIndex,
    required this.spendColor,
    required this.recoveredColor,
    required this.gridColor,
    required this.baselineColor,
    required this.highlightColor,
    required this.labelColor,
    required this.activeLabelColor,
    required this.axisStyle,
    required this.topPadding,
    required this.plotHeight,
    required this.axisGap,
    required this.textScaler,
    required this.textDirection,
  });

  final List<_TrendBucket> buckets;
  final int? selectedIndex;
  final Color spendColor;
  final Color recoveredColor;
  final Color gridColor;
  final Color baselineColor;
  final Color highlightColor;
  final Color labelColor;
  final Color activeLabelColor;
  final TextStyle axisStyle;
  final double topPadding;
  final double plotHeight;
  final double axisGap;
  final TextScaler textScaler;
  final TextDirection textDirection;

  @override
  void paint(Canvas canvas, Size size) {
    if (buckets.isEmpty || size.width <= 0) return;

    final baselineY = topPadding + plotHeight;
    final midY = topPadding + plotHeight * 0.5;

    // Light horizontal reference lines.
    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 0.8;
    canvas.drawLine(
      Offset(0, topPadding),
      Offset(size.width, topPadding),
      gridPaint,
    );
    canvas.drawLine(Offset(0, midY), Offset(size.width, midY), gridPaint);

    final basePaint = Paint()
      ..color = baselineColor
      ..strokeWidth = 0.9;
    canvas.drawLine(
      Offset(0, baselineY),
      Offset(size.width, baselineY),
      basePaint,
    );

    final slotWidth = size.width / buckets.length;

    // Subtle column highlight behind the selected month/year.
    if (selectedIndex != null &&
        selectedIndex! >= 0 &&
        selectedIndex! < buckets.length) {
      final selLeft = selectedIndex! * slotWidth + 1.0;
      final selRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(
          selLeft,
          topPadding - 2,
          math.max(0.0, slotWidth - 2.0),
          plotHeight + 2,
        ),
        const Radius.circular(6),
      );
      canvas.drawRRect(selRect, Paint()..color = highlightColor);
    }

    final paired = buckets.any((b) => b.spend > 0 && b.recovered > 0);
    final gap = slotWidth >= 28 ? 3.0 : 2.0;
    final barWidth = paired
        ? ((slotWidth * .82 - gap) / 2).clamp(3.0, 16.0)
        : (slotWidth * .50).clamp(4.0, 20.0);
    final radius = Radius.circular(math.min(4.0, barWidth / 2));

    for (var i = 0; i < buckets.length; i++) {
      final item = buckets[i];
      final x = (i + .5) * slotWidth;
      final offset = item.spend > 0 && item.recovered > 0
          ? (barWidth + gap) / 2
          : 0.0;
      void bar(double center, double value, Color color) {
        if (value <= 0 || !value.isFinite) return;
        final height = (value / ceiling * plotHeight).clamp(1.5, plotHeight);
        final rect = RRect.fromRectAndCorners(
          Rect.fromLTWH(
            center - barWidth / 2,
            baselineY - height,
            barWidth,
            height,
          ),
          topLeft: radius,
          topRight: radius,
        );
        final muted = selectedIndex != null && selectedIndex != i;
        canvas.drawRRect(
          rect,
          Paint()..color = muted ? color.withValues(alpha: .28) : color,
        );
      }

      bar(x - offset, item.spend, spendColor);
      bar(x + offset, item.recovered, recoveredColor);
    }

    // Compute adaptive X-axis label stride so labels never overlap even at 2x text.
    var widestLabel = 0.0;
    for (final b in buckets) {
      final w = _measureSingleLineWidth(
        b.label,
        axisStyle.copyWith(fontWeight: FontWeight.w600),
        textScaler,
        textDirection,
      );
      if (w > widestLabel) widestLabel = w;
    }

    var step = 1;
    while (step < buckets.length && widestLabel + 6.0 > slotWidth * step) {
      step++;
    }

    final labelY = baselineY + axisGap;
    final drawnRanges = <(double left, double right)>[];

    void drawAxisLabel(int index, {required bool active}) {
      final tp = TextPainter(
        text: TextSpan(
          text: buckets[index].label,
          style: axisStyle.copyWith(
            color: active ? activeLabelColor : labelColor,
            fontWeight: active ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
        maxLines: 1,
        textDirection: textDirection,
        textScaler: textScaler,
      )..layout();
      final centerX = index * slotWidth + slotWidth / 2;
      final dx = (centerX - tp.width / 2).clamp(
        0.0,
        math.max(0.0, size.width - tp.width),
      );
      final left = dx - 3.0;
      final right = dx + tp.width + 3.0;
      final collides = drawnRanges.any((r) => left < r.$2 && right > r.$1);
      if (!collides) {
        tp.paint(canvas, Offset(dx.toDouble(), labelY));
        drawnRanges.add((left, right));
      }
      tp.dispose();
    }

    // Prioritize the selected label so it stays legible during scrubbing.
    if (selectedIndex != null &&
        selectedIndex! >= 0 &&
        selectedIndex! < buckets.length) {
      drawAxisLabel(selectedIndex!, active: true);
    }

    for (var i = buckets.length - 1; i >= 0; i -= step) {
      if (i == selectedIndex) continue;
      drawAxisLabel(i, active: false);
    }
  }

  @override
  bool shouldRepaint(covariant _SpendRecoveryPainter oldDelegate) {
    return oldDelegate.ceiling != ceiling ||
        oldDelegate.buckets != buckets ||
        oldDelegate.selectedIndex != selectedIndex ||
        oldDelegate.spendColor != spendColor ||
        oldDelegate.recoveredColor != recoveredColor ||
        oldDelegate.gridColor != gridColor ||
        oldDelegate.baselineColor != baselineColor ||
        oldDelegate.highlightColor != highlightColor ||
        oldDelegate.labelColor != labelColor ||
        oldDelegate.activeLabelColor != activeLabelColor ||
        oldDelegate.axisStyle != axisStyle ||
        oldDelegate.topPadding != topPadding ||
        oldDelegate.plotHeight != plotHeight ||
        oldDelegate.axisGap != axisGap ||
        oldDelegate.textScaler != textScaler ||
        oldDelegate.textDirection != textDirection;
  }
}
