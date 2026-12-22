import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'theme.dart';

/// Crisp native surface card with subtle 0.5px hairline border and feather shadow.
class HairlineCard extends StatelessWidget {
  const HairlineCard({
    super.key,
    required this.child,
    this.radius = 18,
    this.padding,
    this.onTap,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry? padding;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    final box = Container(
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: c.hairline, width: 0.6),
        boxShadow: c.isDark
            ? null
            : const [
                BoxShadow(
                  color: Color(0x07000000),
                  blurRadius: 6,
                  offset: Offset(0, 1),
                ),
              ],
      ),
      clipBehavior: Clip.antiAlias,
      child: padding != null ? Padding(padding: padding!, child: child) : child,
    );

    if (onTap == null) return box;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(radius),
        onTap: onTap,
        child: box,
      ),
    );
  }
}

/// Renders bundled studio sample assets, self-hosted server uploads, or local picked files.
class ProductPhotoStage extends StatelessWidget {
  static String activeApiToken = '';

  const ProductPhotoStage({
    super.key,
    required this.imageUrl,
    this.serverBaseUrl = '',
    this.fit = BoxFit.cover,
    this.borderRadius = BorderRadius.zero,
  });

  final String imageUrl;
  final String serverBaseUrl;
  final BoxFit fit;
  final BorderRadius borderRadius;

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    Widget content;

    if (imageUrl.startsWith('asset:')) {
      content = Image.asset(
        imageUrl.substring(6),
        fit: fit,
        errorBuilder: (_, _, _) => _placeholder(c),
      );
    } else if (imageUrl.startsWith('file:')) {
      content = Image.file(
        File(imageUrl.substring(5)),
        fit: fit,
        errorBuilder: (_, _, _) => _placeholder(c),
      );
    } else if (imageUrl.startsWith('http://') || imageUrl.startsWith('https://')) {
      content = Image.network(
        imageUrl,
        fit: fit,
        errorBuilder: (_, _, _) => _placeholder(c),
      );
    } else if (imageUrl.startsWith('/uploads/') && serverBaseUrl.isNotEmpty) {
      final base = serverBaseUrl.endsWith('/')
          ? serverBaseUrl.substring(0, serverBaseUrl.length - 1)
          : serverBaseUrl;
      final token = activeApiToken.trim();
      content = Image.network(
        '$base$imageUrl',
        headers: token.isNotEmpty ? {'Authorization': 'Bearer $token'} : null,
        fit: fit,
        errorBuilder: (_, _, _) => _placeholder(c),
      );
    } else {
      content = _placeholder(c);
    }

    return ClipRRect(
      borderRadius: borderRadius,
      child: ColoredBox(
        color: c.photoStage,
        child: content,
      ),
    );
  }

  Widget _placeholder(DuwuColors c) {
    return Center(
      child: Icon(
        Icons.inventory_2_outlined,
        size: 28,
        color: c.inkTertiary.withValues(alpha: 0.6),
      ),
    );
  }
}

/// Minimalist 1.6px depreciation curve painter (no loud gradients or grids).
class CostSparkline extends StatelessWidget {
  const CostSparkline({
    super.key,
    required this.netCost,
    required this.heldDays,
  });

  final double netCost;
  final int heldDays;

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    return SizedBox(
      height: 54,
      width: double.infinity,
      child: CustomPaint(
        painter: _CostSparklinePainter(
          netCost: netCost,
          heldDays: math.max(1, heldDays),
          strokeColor: c.ink,
          baselineColor: c.hairline,
        ),
      ),
    );
  }
}

class _CostSparklinePainter extends CustomPainter {
  _CostSparklinePainter({
    required this.netCost,
    required this.heldDays,
    required this.strokeColor,
    required this.baselineColor,
  });

  final double netCost;
  final int heldDays;
  final Color strokeColor;
  final Color baselineColor;

  @override
  void paint(Canvas canvas, Size size) {
    final basePaint = Paint()
      ..color = baselineColor
      ..strokeWidth = 1;
    canvas.drawLine(
      Offset(0, size.height - 6),
      Offset(size.width, size.height - 6),
      basePaint,
    );

    const steps = 16;
    final minDay = math.max(1, (heldDays * 0.1).floor());
    final values = List<double>.generate(steps + 1, (i) {
      final d = math.max(1, (minDay + (heldDays - minDay) * (i / steps)).round());
      return netCost / d;
    });

    final hi = values.first;
    final lo = values.last * 0.9;
    final span = math.max(1.0, hi - lo);

    final path = Path();
    for (var i = 0; i <= steps; i++) {
      final x = 4 + (size.width - 8) * (i / steps);
      final y = 6 + (size.height - 14) * (1 - (values[i] - lo) / span);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }

    final linePaint = Paint()
      ..color = strokeColor
      ..strokeWidth = 1.6
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, linePaint);
  }

  @override
  bool shouldRepaint(covariant _CostSparklinePainter old) =>
      old.netCost != netCost ||
      old.heldDays != heldDays ||
      old.strokeColor != strokeColor;
}

class SpecRow extends StatelessWidget {
  const SpecRow({
    super.key,
    required this.label,
    required this.value,
    this.showDivider = true,
    this.valueColor,
    this.actionLabel,
    this.onTap,
  });

  final String label;
  final String value;
  final bool showDivider;
  final Color? valueColor;
  final String? actionLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    final row = Container(
      decoration: showDivider
          ? BoxDecoration(border: Border(top: BorderSide(color: c.hairline, width: 0.6)))
          : null,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          Text(label, style: TextStyle(fontSize: 13.5, color: c.inkTertiary)),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              actionLabel != null ? '$value  ·  $actionLabel' : value,
              textAlign: TextAlign.right,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13.5,
                color: valueColor ?? c.ink,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return row;
    return InkWell(onTap: onTap, child: row);
  }
}

class SheetHandle extends StatelessWidget {
  const SheetHandle({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 6),
      child: Center(
        child: Container(
          width: 36,
          height: 4,
          decoration: BoxDecoration(
            color: context.g.ink.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      ),
    );
  }
}
