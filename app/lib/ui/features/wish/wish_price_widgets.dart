import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../domain/models/wish.dart';
import '../../core/clipboard.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../app_view_model.dart';
import '../items/add_item_sheet.dart';

/// Compact inline sparkline used on wish cards to visualize recent price drops.
class WishPriceSparkline extends StatelessWidget {
  const WishPriceSparkline({
    super.key,
    required this.points,
    this.targetPrice = 0,
    this.isHit = false,
    this.width = 88,
    this.height = 28,
  });

  final List<WishPricePoint> points;
  final double targetPrice;
  final bool isHit;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    if (points.length < 2) return const SizedBox.shrink();
    final c = context.g;
    return SizedBox(
      width: width,
      height: height,
      child: CustomPaint(
        painter: _SparklinePainter(
          points: points,
          targetPrice: targetPrice,
          lineColor: isHit ? c.sage : c.ink,
          targetColor: c.ochre,
        ),
      ),
    );
  }
}

class _SparklinePainter extends CustomPainter {
  _SparklinePainter({
    required this.points,
    required this.targetPrice,
    required this.lineColor,
    required this.targetColor,
  });

  final List<WishPricePoint> points;
  final double targetPrice;
  final Color lineColor;
  final Color targetColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;
    const padX = 3.0;
    const padY = 4.0;
    final drawW = size.width - padX * 2;
    final drawH = size.height - padY * 2;

    var minVal = points.first.price;
    var maxVal = points.first.price;
    for (final p in points) {
      if (p.price < minVal) minVal = p.price;
      if (p.price > maxVal) maxVal = p.price;
    }
    if (targetPrice > 0) {
      if (targetPrice < minVal) minVal = targetPrice;
      if (targetPrice > maxVal) maxVal = targetPrice;
    }
    final span = math.max(1.0, maxVal - minVal);

    double xAt(int i) => padX + (i / (points.length - 1)) * drawW;
    double yAt(double v) => padY + (1 - (v - minVal) / span) * drawH;

    if (targetPrice > 0) {
      final ty = yAt(targetPrice);
      final dashPaint = Paint()
        ..color = targetColor.withValues(alpha: 0.72)
        ..strokeWidth = 1.0;
      const dashW = 3.5;
      const gap = 3.0;
      for (double x = padX; x < size.width - padX; x += dashW + gap) {
        canvas.drawLine(
          Offset(x, ty),
          Offset(math.min(x + dashW, size.width - padX), ty),
          dashPaint,
        );
      }
    }

    final path = Path();
    for (var i = 0; i < points.length; i++) {
      final pt = Offset(xAt(i), yAt(points[i].price));
      if (i == 0) {
        path.moveTo(pt.dx, pt.dy);
      } else {
        path.lineTo(pt.dx, pt.dy);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = lineColor
        ..strokeWidth = 1.8
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    final last = Offset(xAt(points.length - 1), yAt(points.last.price));
    canvas.drawCircle(last, 2.6, Paint()..color = lineColor);
  }

  @override
  bool shouldRepaint(covariant _SparklinePainter old) {
    return old.points != points ||
        old.targetPrice != targetPrice ||
        old.lineColor != lineColor ||
        old.targetColor != targetColor;
  }
}

/// Interactive price history chart with target reference line and touch selection.
class WishPriceChart extends StatefulWidget {
  const WishPriceChart({
    super.key,
    required this.wish,
    required this.privacy,
  });

  final WishItem wish;
  final bool privacy;

  @override
  State<WishPriceChart> createState() => _WishPriceChartState();
}

class _WishPriceChartState extends State<WishPriceChart> {
  int? _selectedIndex;

  List<WishPricePoint> get _points => widget.wish.priceHistory;

  int _effectiveIndex() {
    if (_points.isEmpty) return -1;
    final idx = _selectedIndex;
    if (idx == null || idx < 0 || idx >= _points.length) {
      return _points.length - 1;
    }
    return idx;
  }

  void _selectByLocalX(double dx, double width) {
    if (_points.isEmpty) return;
    const padLeft = 56.0;
    const padRight = 14.0;
    final plotW = math.max(1.0, width - padLeft - padRight);
    if (_points.length == 1) {
      setState(() => _selectedIndex = 0);
      return;
    }
    final ratio = ((dx - padLeft) / plotW).clamp(0.0, 1.0);
    final idx = (ratio * (_points.length - 1)).round();
    if (idx != _selectedIndex) {
      setState(() => _selectedIndex = idx);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    if (widget.privacy) {
      return Container(
        height: 150,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: c.surfaceSubtle,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(
          '隐私模式已隐藏价格走势',
          style: TextStyle(fontSize: 12.5, color: c.inkTertiary),
        ),
      );
    }
    if (_points.isEmpty) {
      return Container(
        height: 120,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: c.surfaceSubtle,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(
          '暂无价格记录，查价或手动记一笔即可绘制走势',
          style: TextStyle(fontSize: 12.5, color: c.inkTertiary),
        ),
      );
    }

    final idx = _effectiveIndex();
    final active = _points[idx];
    final sourceColor = active.source == WishPriceSource.ai
        ? c.ochre
        : (active.source == WishPriceSource.direct ||
                  active.source == WishPriceSource.webview
              ? c.sage
              : c.inkSecondary);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final chartW = constraints.maxWidth;
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => _selectByLocalX(d.localPosition.dx, chartW),
              onHorizontalDragUpdate: (d) =>
                  _selectByLocalX(d.localPosition.dx, chartW),
              child: Container(
                height: 170,
                decoration: BoxDecoration(
                  color: c.surfaceSubtle,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: CustomPaint(
                  size: Size(chartW, 170),
                  painter: _DetailChartPainter(
                    points: _points,
                    targetPrice: widget.wish.targetPrice,
                    selectedIndex: idx,
                    lineColor: widget.wish.isTargetReached ? c.sage : c.ink,
                    targetColor: c.ochre,
                    gridColor: c.hairline,
                    labelColor: c.inkTertiary,
                    nodeFill: c.surface,
                  ),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: c.surfaceSubtle,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 6,
                runSpacing: 4,
                children: [
                  Text(
                    '${active.shortDateLabel} · ${formatMoney(active.price, privacy: widget.privacy)}',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: c.ink,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1.5,
                    ),
                    decoration: BoxDecoration(
                      color: sourceColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      active.source.label,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: sourceColor,
                      ),
                    ),
                  ),
                ],
              ),
              if (active.note.isNotEmpty)
                Text(
                  active.note,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: c.inkTertiary),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DetailChartPainter extends CustomPainter {
  _DetailChartPainter({
    required this.points,
    required this.targetPrice,
    required this.selectedIndex,
    required this.lineColor,
    required this.targetColor,
    required this.gridColor,
    required this.labelColor,
    required this.nodeFill,
  });

  final List<WishPricePoint> points;
  final double targetPrice;
  final int selectedIndex;
  final Color lineColor;
  final Color targetColor;
  final Color gridColor;
  final Color labelColor;
  final Color nodeFill;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;
    const padLeft = 56.0;
    const padRight = 14.0;
    const padTop = 18.0;
    const padBottom = 26.0;
    final plotW = math.max(1.0, size.width - padLeft - padRight);
    final plotH = math.max(1.0, size.height - padTop - padBottom);

    var rawMin = points.first.price;
    var rawMax = points.first.price;
    for (final p in points) {
      if (p.price < rawMin) rawMin = p.price;
      if (p.price > rawMax) rawMax = p.price;
    }
    if (targetPrice > 0) {
      if (targetPrice < rawMin) rawMin = targetPrice;
      if (targetPrice > rawMax) rawMax = targetPrice;
    }
    final baseSpan = math.max(20.0, rawMax - rawMin);
    final minVal = math.max(0.0, rawMin - baseSpan * 0.14);
    final maxVal = rawMax + baseSpan * 0.14;
    final span = math.max(1.0, maxVal - minVal);

    double xAt(int i) => points.length == 1
        ? padLeft + plotW / 2
        : padLeft + (i / (points.length - 1)) * plotW;
    double yAt(double v) => padTop + (1 - (v - minVal) / span) * plotH;

    void drawText(String text, Offset pos, Color color, {bool right = false}) {
      final tp = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontSize: 10.5,
            color: color,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: 64);
      final dx = right ? pos.dx - tp.width : pos.dx;
      tp.paint(canvas, Offset(dx, pos.dy));
    }

    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 0.8;
    for (final val in [maxVal, (maxVal + minVal) / 2, minVal]) {
      final y = yAt(val);
      canvas.drawLine(Offset(padLeft, y), Offset(size.width - padRight, y), gridPaint);
      drawText(
        '¥${val.round()}',
        Offset(padLeft - 6, y - 6.5),
        labelColor,
        right: true,
      );
    }

    if (targetPrice > 0) {
      final ty = yAt(targetPrice);
      final dashPaint = Paint()
        ..color = targetColor.withValues(alpha: 0.85)
        ..strokeWidth = 1.2;
      const dashW = 4.5;
      const gap = 3.5;
      for (double x = padLeft; x < size.width - padRight; x += dashW + gap) {
        canvas.drawLine(
          Offset(x, ty),
          Offset(math.min(x + dashW, size.width - padRight), ty),
          dashPaint,
        );
      }
      final labelY = ty < padTop + 14 ? ty + 3 : ty - 14;
      drawText(
        '目标 ¥${targetPrice.round()}',
        Offset(size.width - padRight, labelY),
        targetColor,
        right: true,
      );
    }

    final linePath = Path();
    final areaPath = Path();
    for (var i = 0; i < points.length; i++) {
      final pt = Offset(xAt(i), yAt(points[i].price));
      if (i == 0) {
        linePath.moveTo(pt.dx, pt.dy);
        areaPath.moveTo(pt.dx, padTop + plotH);
        areaPath.lineTo(pt.dx, pt.dy);
      } else {
        linePath.lineTo(pt.dx, pt.dy);
        areaPath.lineTo(pt.dx, pt.dy);
      }
    }
    areaPath.lineTo(xAt(points.length - 1), padTop + plotH);
    areaPath.close();

    canvas.drawPath(
      areaPath,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            lineColor.withValues(alpha: 0.2),
            lineColor.withValues(alpha: 0.01),
          ],
        ).createShader(Rect.fromLTWH(padLeft, padTop, plotW, plotH)),
    );

    canvas.drawPath(
      linePath,
      Paint()
        ..color = lineColor
        ..strokeWidth = 2.2
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    for (var i = 0; i < points.length; i++) {
      final p = points[i];
      final center = Offset(xAt(i), yAt(p.price));
      final isSel = i == selectedIndex;
      final dotColor = p.source == WishPriceSource.ai
          ? targetColor
          : (targetPrice > 0 && p.price <= targetPrice ? lineColor : lineColor);
      if (isSel) {
        canvas.drawCircle(
          center,
          7.5,
          Paint()..color = dotColor.withValues(alpha: 0.2),
        );
      }
      canvas.drawCircle(center, isSel ? 4.4 : 3.2, Paint()..color = nodeFill);
      canvas.drawCircle(
        center,
        isSel ? 4.4 : 3.2,
        Paint()
          ..color = dotColor
          ..strokeWidth = 2.0
          ..style = PaintingStyle.stroke,
      );
    }

    drawText(
      points.first.shortDateLabel,
      Offset(padLeft, size.height - 19),
      labelColor,
    );
    if (points.length > 1) {
      drawText(
        points.last.shortDateLabel,
        Offset(size.width - padRight, size.height - 19),
        labelColor,
        right: true,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _DetailChartPainter old) {
    return old.points != points ||
        old.targetPrice != targetPrice ||
        old.selectedIndex != selectedIndex ||
        old.lineColor != lineColor ||
        old.targetColor != targetColor;
  }
}

Future<void> showWishPriceDetailSheet(
  BuildContext context,
  AppViewModel vm,
  String wishId,
) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: context.g.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
    ),
    builder: (_) => _WishPriceDetailSheetBody(vm: vm, wishId: wishId),
  );
}

class _WishPriceDetailSheetBody extends StatefulWidget {
  const _WishPriceDetailSheetBody({required this.vm, required this.wishId});

  final AppViewModel vm;
  final String wishId;

  @override
  State<_WishPriceDetailSheetBody> createState() =>
      _WishPriceDetailSheetBodyState();
}

class _WishPriceDetailSheetBodyState extends State<_WishPriceDetailSheetBody> {
  final _targetCtrl = TextEditingController();
  final _manualPriceCtrl = TextEditingController();
  final _manualNoteCtrl = TextEditingController();

  bool _checking = false;
  bool _savingConfig = false;
  bool _loggingPrice = false;
  String? _statusNotice;
  bool _statusWarning = false;

  bool _monitorEnabled = false;
  int _intervalHours = 24;
  bool _initialized = false;

  WishItem? _findWish() =>
      widget.vm.wishes.where((w) => w.id == widget.wishId).firstOrNull;

  void _syncInitialControls(WishItem w) {
    if (_initialized) return;
    _initialized = true;
    _monitorEnabled = w.monitorEnabled;
    _intervalHours = w.monitorIntervalHours > 0 ? w.monitorIntervalHours : 24;
    if (w.targetPrice > 0) {
      _targetCtrl.text = formatPriceInput(w.targetPrice);
    }
  }

  @override
  void dispose() {
    _targetCtrl.dispose();
    _manualPriceCtrl.dispose();
    _manualNoteCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveMonitorConfig(WishItem wish) async {
    if (_savingConfig) return;
    final parsedTarget = parseItemPriceInput(_targetCtrl.text);
    if (!parsedTarget.isValid) {
      setState(() {
        _statusNotice = parsedTarget.error ?? '目标价位格式不正确';
        _statusWarning = true;
      });
      return;
    }
    setState(() {
      _savingConfig = true;
      _statusNotice = null;
    });
    try {
      await widget.vm.updateWishMonitorConfig(
        wish.id,
        targetPrice: parsedTarget.value ?? 0,
        monitorEnabled: _monitorEnabled,
        monitorIntervalHours: _intervalHours,
      );
      if (mounted) {
        setState(() {
          _statusNotice = '监控设置已保存';
          _statusWarning = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _statusNotice = formatItemSaveError(e, fallback: '保存监控设置失败');
          _statusWarning = true;
        });
      }
    } finally {
      if (mounted) setState(() => _savingConfig = false);
    }
  }

  Future<void> _checkPriceNow(WishItem wish) async {
    if (_checking) return;
    setState(() {
      _checking = true;
      _statusNotice = '正在检查价格（公开直抓 → 必要时 AI 联网参考价）…';
      _statusWarning = false;
    });
    try {
      final outcome = await widget.vm.checkWishPrice(wish.id);
      if (!mounted) return;
      setState(() {
        _statusNotice = outcome.message.isNotEmpty
            ? outcome.message
            : '已完成本次价格检查';
        _statusWarning =
            outcome.status == 'blocked' ||
            outcome.status == 'error' ||
            outcome.status == 'ai_fallback';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusNotice = formatItemSaveError(
          e,
          fallback: '查价暂未成功，可先手动记一笔报价',
        );
        _statusWarning = true;
      });
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _logManualPrice(WishItem wish) async {
    if (_loggingPrice) return;
    final raw = _manualPriceCtrl.text.trim();
    final parsed = parseItemPriceInput(raw);
    final val = parsed.value ?? 0;
    if (!parsed.isValid || val <= 0) {
      setState(() {
        _statusNotice = '请输入大于 0 的报价金额';
        _statusWarning = true;
      });
      return;
    }
    setState(() {
      _loggingPrice = true;
      _statusNotice = null;
    });
    try {
      final note = _manualNoteCtrl.text.trim();
      await widget.vm.addWishPriceRecord(
        wish.id,
        price: val,
        note: note.isEmpty ? '手动记录报价' : note,
      );
      if (mounted) {
        _manualPriceCtrl.clear();
        _manualNoteCtrl.clear();
        setState(() {
          _statusNotice = '已记录报价 ${formatMoney(val, privacy: widget.vm.privacyMode)}';
          _statusWarning = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _statusNotice = formatItemSaveError(e, fallback: '记录报价失败，请重试');
          _statusWarning = true;
        });
      }
    } finally {
      if (mounted) setState(() => _loggingPrice = false);
    }
  }

  Future<void> _deleteRecord(WishItem wish, String recordId) async {
    try {
      await widget.vm.deleteWishPriceRecord(wish.id, recordId);
    } catch (e) {
      if (mounted) {
        setState(() {
          _statusNotice = formatItemSaveError(e, fallback: '删除记录失败');
          _statusWarning = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    return ListenableBuilder(
      listenable: widget.vm,
      builder: (context, _) {
        final wish = _findWish();
        if (wish == null) {
          return Padding(
            padding: const EdgeInsets.all(24),
            child: Center(
              child: Text(
                '该心愿已归档或删除',
                style: TextStyle(fontSize: 13.5, color: c.inkTertiary),
              ),
            ),
          );
        }
        _syncInitialControls(wish);

        final privacy = widget.vm.privacyMode;
        final ready = wish.isReady();
        final hit = wish.isTargetReached;
        final blocked = wish.lastCheckStatus == 'blocked';
        final delta = wish.priceDelta;
        final reversedHistory = wish.priceHistory.reversed.toList();
        final sourceUrl = wish.effectiveSourceUrl;

        final (Color bannerColor, String bannerTitle, String bannerDesc) =
            switch ((hit, ready, blocked)) {
              (true, true, _) => (
                c.sage,
                '双信号达标，可以考虑理性入手',
                '已满 ${wish.coolDays} 天冷静期，且当前价已进入心理价位区间。',
              ),
              (true, false, _) => (
                c.ochre,
                '已达好价，但建议再冷静 ${wish.remainingCoolDays()} 天',
                '价格已触达心理价位，但冷静期尚未结束，别被好价推着冲动下单。',
              ),
              (false, _, true) => (
                c.ochre,
                '原商品页触发登录或验证拦截',
                wish.lastCheckMessage.isNotEmpty
                    ? wish.lastCheckMessage
                    : '已停止直抓，可点「立即查价」走 AI 参考价，或手动记一笔实价。',
              ),
              _ => (
                c.inkSecondary,
                wish.hasTargetPrice
                    ? '距心理价位差 ${formatMoney(math.max(0, wish.currentPrice - wish.targetPrice), privacy: privacy)}'
                    : '尚未设置心理目标价位',
                ready
                    ? '冷静期已满，设置心理价位后达到时将通过本地通知提醒你。'
                    : '冷静中（${wish.waitedDays()} / ${wish.coolDays} 天），同时记录价格走势。',
              ),
            };

        return DraggableScrollableSheet(
          initialChildSize: 0.86,
          minChildSize: 0.55,
          maxChildSize: 0.95,
          expand: false,
          builder: (context, scrollCtrl) {
            return ListView(
              controller: scrollCtrl,
              padding: EdgeInsets.fromLTRB(
                20,
                0,
                20,
                MediaQuery.of(context).viewInsets.bottom + 24,
              ),
              children: [
                const SheetHandle(),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        wish.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w600,
                          color: c.ink,
                        ),
                      ),
                    ),
                    if (sourceUrl.isNotEmpty)
                      IconButton(
                        tooltip: '复制商品链接',
                        icon: Icon(
                          Icons.link_rounded,
                          size: 19,
                          color: c.inkSecondary,
                        ),
                        onPressed: () => copyTextWithFeedback(
                          context,
                          text: sourceUrl,
                          successMessage: '已复制原商品链接',
                          failureMessage: '未能复制原商品链接，请重试',
                        ),
                      ),
                    IconButton(
                      tooltip: '关闭',
                      icon: Icon(
                        Icons.close_rounded,
                        size: 20,
                        color: c.inkSecondary,
                      ),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: bannerColor.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: bannerColor.withValues(alpha: 0.25),
                      width: 0.8,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        bannerTitle,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: bannerColor,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        bannerDesc,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.4,
                          color: c.inkSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                // 4 compact stat tiles
                Row(
                  children: [
                    _statTile(
                      context,
                      '当前价',
                      formatMoney(wish.currentPrice, privacy: privacy),
                      c.ink,
                    ),
                    const SizedBox(width: 8),
                    _statTile(
                      context,
                      '历史最低',
                      formatMoney(wish.lowestPrice, privacy: privacy),
                      c.sage,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    _statTile(
                      context,
                      '首次记录',
                      formatMoney(wish.initialPrice, privacy: privacy),
                      c.inkSecondary,
                    ),
                    const SizedBox(width: 8),
                    _statTile(
                      context,
                      '累计变动',
                      privacy
                          ? '••••'
                          : (delta < 0
                                ? '-${formatMoney(delta.abs())}'
                                : delta > 0
                                ? '+${formatMoney(delta)}'
                                : '¥0'),
                      delta < 0
                          ? c.sage
                          : delta > 0
                          ? c.crimson
                          : c.inkSecondary,
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  '价格走势',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: c.ink,
                  ),
                ),
                const SizedBox(height: 8),
                WishPriceChart(wish: wish, privacy: privacy),
                const SizedBox(height: 14),
                // Action: Check now + manual log
                HairlineCard(
                  radius: 16,
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '价格更新',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: c.ink,
                              ),
                            ),
                          ),
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: c.actionBg,
                              foregroundColor: c.actionFg,
                              minimumSize: const Size(0, 34),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            onPressed: _checking
                                ? null
                                : () => _checkPriceNow(wish),
                            icon: _checking
                                ? SizedBox(
                                    width: 13,
                                    height: 13,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 1.8,
                                      color: c.actionFg,
                                    ),
                                  )
                                : const Icon(Icons.refresh_rounded, size: 15),
                            label: Text(
                              _checking ? '查价中' : '立即查价',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                      if (_statusNotice != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          _statusNotice!,
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.35,
                            color: _statusWarning ? c.ochre : c.sage,
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            flex: 4,
                            child: TextField(
                              controller: _manualPriceCtrl,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              style: TextStyle(fontSize: 13, color: c.ink),
                              decoration: InputDecoration(
                                hintText: '手动报价 ¥',
                                isDense: true,
                                filled: true,
                                fillColor: c.surfaceSubtle,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: BorderSide.none,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            flex: 5,
                            child: TextField(
                              controller: _manualNoteCtrl,
                              style: TextStyle(fontSize: 13, color: c.ink),
                              decoration: InputDecoration(
                                hintText: '渠道/备注',
                                isDense: true,
                                filled: true,
                                fillColor: c.surfaceSubtle,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: BorderSide.none,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: c.ink,
                              side: BorderSide(color: c.hairline, width: 0.9),
                              minimumSize: const Size(0, 38),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            onPressed: _loggingPrice
                                ? null
                                : () => _logManualPrice(wish),
                            child: const Text(
                              '记一笔',
                              style: TextStyle(fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                // Target price & monitor settings
                HairlineCard(
                  radius: 16,
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '心理价位与后台监控',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: c.ink,
                              ),
                            ),
                          ),
                          Switch.adaptive(
                            value: _monitorEnabled,
                            onChanged: (v) =>
                                setState(() => _monitorEnabled = v),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _targetCtrl,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              style: TextStyle(fontSize: 13.5, color: c.ink),
                              decoration: InputDecoration(
                                hintText: '心理目标价位 (¥)',
                                isDense: true,
                                filled: true,
                                fillColor: c.surfaceSubtle,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: BorderSide.none,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton(
                            style: FilledButton.styleFrom(
                              backgroundColor: c.actionBg,
                              foregroundColor: c.actionFg,
                              minimumSize: const Size(0, 38),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            onPressed: _savingConfig
                                ? null
                                : () => _saveMonitorConfig(wish),
                            child: Text(
                              _savingConfig ? '保存中' : '保存',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final pct in const [5, 10, 15])
                            ActionChip(
                              label: Text('-$pct%'),
                              labelStyle: TextStyle(
                                fontSize: 11.5,
                                color: c.inkSecondary,
                              ),
                              visualDensity: VisualDensity.compact,
                              side: BorderSide.none,
                              backgroundColor: c.surfaceSubtle,
                              onPressed: () {
                                final base = wish.initialPrice > 0
                                    ? wish.initialPrice
                                    : wish.currentPrice;
                                if (base <= 0) return;
                                final preset =
                                    ((base * (1 - pct / 100)) / 10).round() *
                                    10;
                                _targetCtrl.text = (preset > 0 ? preset : 1)
                                    .toString();
                                setState(() => _monitorEnabled = true);
                              },
                            ),
                          for (final entry in const [
                            (24, '每天巡检'),
                            (72, '每 3 天'),
                            (0, '仅手动'),
                          ])
                            ChoiceChip(
                              label: Text(entry.$2),
                              selected: _intervalHours == entry.$1,
                              selectedColor: c.actionBg,
                              backgroundColor: c.surfaceSubtle,
                              showCheckmark: false,
                              side: BorderSide.none,
                              visualDensity: VisualDensity.compact,
                              labelStyle: TextStyle(
                                fontSize: 11.5,
                                color: _intervalHours == entry.$1
                                    ? c.actionFg
                                    : c.inkSecondary,
                              ),
                              onSelected: (_) =>
                                  setState(() => _intervalHours = entry.$1),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  '历史调价记录（${reversedHistory.length}）',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: c.ink,
                  ),
                ),
                const SizedBox(height: 8),
                if (reversedHistory.isEmpty)
                  Text(
                    '暂无记录',
                    style: TextStyle(fontSize: 12.5, color: c.inkTertiary),
                  )
                else
                  HairlineCard(
                    radius: 16,
                    child: Column(
                      children: [
                        for (var i = 0; i < reversedHistory.length; i++)
                          _historyRow(
                            context,
                            wish,
                            reversedHistory[i],
                            i + 1 < reversedHistory.length
                                ? reversedHistory[i + 1]
                                : null,
                            i > 0,
                            privacy,
                          ),
                      ],
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _statTile(
    BuildContext context,
    String label,
    String value,
    Color valueColor,
  ) {
    final c = context.g;
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: c.surfaceSubtle,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: TextStyle(fontSize: 11.5, color: c.inkTertiary),
            ),
            const SizedBox(height: 2),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
                color: valueColor,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _historyRow(
    BuildContext context,
    WishItem wish,
    WishPricePoint pt,
    WishPricePoint? prev,
    bool divider,
    bool privacy,
  ) {
    final c = context.g;
    final delta = prev == null ? 0.0 : pt.price - prev.price;
    final badgeColor = pt.source == WishPriceSource.ai
        ? c.ochre
        : (pt.source == WishPriceSource.direct ||
                  pt.source == WishPriceSource.webview
              ? c.sage
              : c.inkSecondary);
    return Container(
      decoration: divider
          ? BoxDecoration(
              border: Border(top: BorderSide(color: c.hairline, width: 0.6)),
            )
          : null,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          Text(
            pt.shortDateLabel,
            style: TextStyle(
              fontSize: 11.5,
              color: c.inkTertiary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
            decoration: BoxDecoration(
              color: badgeColor.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              pt.source.label,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w500,
                color: badgeColor,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              pt.note,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, color: c.inkSecondary),
            ),
          ),
          const SizedBox(width: 6),
          if (!privacy && prev != null && delta != 0)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Text(
                delta < 0
                    ? '↓${formatMoney(delta.abs())}'
                    : '↑${formatMoney(delta)}',
                style: TextStyle(
                  fontSize: 11,
                  color: delta < 0 ? c.sage : c.crimson,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          Text(
            formatMoney(pt.price, privacy: privacy),
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: c.ink,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          if (pt.source != WishPriceSource.initial ||
              wish.priceHistory.length > 1)
            IconButton(
              icon: Icon(Icons.close_rounded, size: 15, color: c.inkTertiary),
              visualDensity: VisualDensity.compact,
              tooltip: '删除记录',
              onPressed: () => _deleteRecord(wish, pt.id),
            ),
        ],
      ),
    );
  }
}
