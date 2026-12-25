import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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

/// Tactile die-cut peel-corner vinyl sticker FAB matching Duwu's hand-drawn
/// gouache sticker aesthetic (thick white die-cut rim, subtle hand-placed tilt,
/// cel-shaded archival ink & celadon-sage "+" artwork, and spring press-flat
/// micro-interaction).
class StickerAddButton extends StatefulWidget {
  const StickerAddButton({
    super.key,
    required this.onPressed,
    this.tooltip = '添加物品',
    this.size = 62,
  });

  final VoidCallback onPressed;
  final String tooltip;
  final double size;

  @override
  State<StickerAddButton> createState() => _StickerAddButtonState();
}

class _StickerAddButtonState extends State<StickerAddButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 110),
      reverseDuration: const Duration(milliseconds: 240),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _handleTapDown(TapDownDetails _) {
    _controller.animateTo(1.0, curve: Curves.easeOutCubic);
  }

  void _handleTapUp(TapUpDetails _) {
    _controller.animateBack(0.0, curve: Curves.easeOutBack);
  }

  void _handleTapCancel() {
    _controller.animateBack(0.0, curve: Curves.easeOutCubic);
  }

  void _handleTap() {
    HapticFeedback.lightImpact();
    widget.onPressed();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.g.isDark;
    return Semantics(
      button: true,
      label: widget.tooltip,
      child: Tooltip(
        message: widget.tooltip,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: _handleTapDown,
          onTapUp: _handleTapUp,
          onTapCancel: _handleTapCancel,
          onTap: _handleTap,
          child: SizedBox(
            width: widget.size,
            height: widget.size,
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, _) => CustomPaint(
                painter: StickerAddPainter(
                  isDark: isDark,
                  pressT: _controller.value,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Custom painter for [StickerAddButton] using a normalized 100×100 coordinate
/// space so the die-cut vinyl border, peeled corner, and hand-drawn "+" scale
/// crisply at any device pixel ratio.
class StickerAddPainter extends CustomPainter {
  const StickerAddPainter({
    required this.isDark,
    this.pressT = 0.0,
  });

  final bool isDark;
  final double pressT;

  static Path _buildOrganicPlus(Offset c) {
    final cx = c.dx;
    final cy = c.dy;
    const w = 4.6;
    const r = 17.2;
    const cr = 4.2;
    const f = 2.6;

    return Path()
      ..moveTo(cx - w, cy - w - f)
      ..lineTo(cx - w, cy - r + cr)
      ..quadraticBezierTo(cx - w, cy - r, cx - w + cr, cy - r)
      ..quadraticBezierTo(cx, cy - r - 0.5, cx + w - cr, cy - r)
      ..quadraticBezierTo(cx + w, cy - r, cx + w, cy - r + cr)
      ..lineTo(cx + w, cy - w - f)
      ..quadraticBezierTo(cx + w, cy - w, cx + w + f, cy - w)
      ..lineTo(cx + r - cr, cy - w)
      ..quadraticBezierTo(cx + r, cy - w, cx + r, cy - w + cr)
      ..quadraticBezierTo(cx + r + 0.5, cy, cx + r, cy + w - cr)
      ..quadraticBezierTo(cx + r, cy + w, cx + r - cr, cy + w)
      ..lineTo(cx + w + f, cy + w)
      ..quadraticBezierTo(cx + w, cy + w, cx + w, cy + w + f)
      ..lineTo(cx + w, cy + r - cr)
      ..quadraticBezierTo(cx + w, cy + r, cx + w - cr, cy + r)
      ..quadraticBezierTo(cx, cy + r + 0.5, cx - w + cr, cy + r)
      ..quadraticBezierTo(cx - w, cy + r, cx - w, cy + r - cr)
      ..lineTo(cx - w, cy + w + f)
      ..quadraticBezierTo(cx - w, cy + w, cx - w - f, cy + w)
      ..lineTo(cx - r + cr, cy + w)
      ..quadraticBezierTo(cx - r, cy + w, cx - r, cy + w - cr)
      ..quadraticBezierTo(cx - r - 0.5, cy, cx - r, cy - w + cr)
      ..quadraticBezierTo(cx - r, cy - w, cx - r + cr, cy - w)
      ..lineTo(cx - w - f, cy - w)
      ..quadraticBezierTo(cx - w, cy - w, cx - w, cy - w - f)
      ..close();
  }

  /// Intersects the diagonal peel fold `x + y = foldSum` with the bottom-right
  /// rounded corner of `[outerMin, outerMax]` (`radius = cornerR`) so the curled
  /// peel flap aligns seamlessly with the outer sticker edge at every frame.
  static (Offset, Offset) _peelEdgeIntersections({
    required double outerMax,
    required double cornerR,
    required double foldSum,
  }) {
    final centerCoord = outerMax - cornerR;
    final d = foldSum - 2 * centerCoord;
    if (d <= cornerR) {
      final sideCoord = foldSum - outerMax;
      return (Offset(outerMax, sideCoord), Offset(sideCoord, outerMax));
    }
    final disc = math.max(0.0, 2 * cornerR * cornerR - d * d);
    final root = math.sqrt(disc);
    final hi = centerCoord + (d + root) / 2.0;
    final lo = centerCoord + (d - root) / 2.0;
    return (Offset(hi, lo), Offset(lo, hi));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final t = pressT.clamp(0.0, 1.0);
    final sx = size.width / 100.0;
    final sy = size.height / 100.0;
    canvas.save();
    canvas.scale(sx, sy);

    // Allow subtle elastic spring overshoot on scale & tilt while clamping
    // geometry/blur values to [0, 1].
    final scale = ui.lerpDouble(1.0, 0.935, pressT)!.clamp(0.88, 1.04);
    final tilt = ui.lerpDouble(-0.072, -0.022, pressT)!;
    final peelDepth = ui.lerpDouble(23.5, 16.5, t)!;

    canvas.translate(50, 50);
    canvas.scale(scale);
    canvas.rotate(tilt);
    canvas.translate(-50, -50);

    const outerMin = 11.5;
    const outerMax = 88.5;
    const cornerR = 26.0;
    final foldSum = 2 * outerMax - peelDepth;

    final (pTopRight, pBottomLeft) = _peelEdgeIntersections(
      outerMax: outerMax,
      cornerR: cornerR,
      foldSum: foldSum,
    );

    final fullOuter = Path()
      ..addRRect(
        RRect.fromLTRBR(
          outerMin,
          outerMin,
          outerMax,
          outerMax,
          const Radius.circular(cornerR),
        ),
      );
    final peelCut = Path()
      ..moveTo(outerMax + 6, foldSum - (outerMax + 6))
      ..lineTo(foldSum - (outerMax + 6), outerMax + 6)
      ..lineTo(outerMax + 6, outerMax + 6)
      ..close();
    final stickerOuter =
        Path.combine(PathOperation.difference, fullOuter, peelCut);

    // 1. Multi-layer tactile peel-and-stick drop shadow
    final liftY = ui.lerpDouble(5.4, 2.2, t)!;
    final liftBlur = ui.lerpDouble(5.5, 2.6, t)!;
    final contactY = ui.lerpDouble(1.8, 0.8, t)!;
    final shadowBase = isDark ? Colors.black : const Color(0xFF1A221E);

    canvas.drawPath(
      stickerOuter.shift(Offset(0.7, liftY)),
      Paint()
        ..color = shadowBase.withValues(alpha: isDark ? 0.58 : 0.17)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, liftBlur),
    );
    canvas.drawPath(
      stickerOuter.shift(Offset(0.2, contactY)),
      Paint()
        ..color = shadowBase.withValues(alpha: isDark ? 0.36 : 0.11)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.5),
    );

    // 2. Thick crisp pure-white die-cut vinyl backing
    canvas.drawPath(stickerOuter, Paint()..color = const Color(0xFFFFFFFF));

    // Curled-up corner flap geometry aligned exactly to [pTopRight] & [pBottomLeft]
    final midDiag = Offset(
      (pTopRight.dx + pBottomLeft.dx) / 2.0,
      (pTopRight.dy + pBottomLeft.dy) / 2.0,
    );
    final curlDepth = (pTopRight.dx - pBottomLeft.dx) * 0.44;
    final flapApex = Offset(
      midDiag.dx - curlDepth * 0.72,
      midDiag.dy - curlDepth * 0.72,
    );
    final flapPath = Path()
      ..moveTo(pTopRight.dx, pTopRight.dy)
      ..lineTo(pBottomLeft.dx, pBottomLeft.dy)
      ..quadraticBezierTo(
        pBottomLeft.dx + (flapApex.dx - pBottomLeft.dx) * 0.16,
        flapApex.dy + (pBottomLeft.dy - flapApex.dy) * 0.24,
        flapApex.dx,
        flapApex.dy,
      )
      ..quadraticBezierTo(
        flapApex.dx + (pTopRight.dx - flapApex.dx) * 0.24,
        pTopRight.dy + (flapApex.dy - pTopRight.dy) * 0.16,
        pTopRight.dx,
        pTopRight.dy,
      )
      ..close();

    // 3. Hand-inked cel-shaded gouache artwork clipped cleanly inside vinyl rim
    canvas.save();
    canvas.clipPath(stickerOuter);

    final innerPath = Path()
      ..addRRect(
        RRect.fromLTRBR(
          19.0,
          19.0,
          81.0,
          81.0,
          const Radius.circular(18.5),
        ),
      );

    // Warm matte archival charcoal gouache body
    canvas.drawPath(innerPath, Paint()..color = const Color(0xFF252522));

    canvas.save();
    canvas.clipPath(innerPath);
    // Top-left cel-shaded gouache highlight rim
    canvas.drawPath(
      Path.combine(
        PathOperation.difference,
        innerPath,
        innerPath.shift(const Offset(3.0, 3.0)),
      ),
      Paint()..color = const Color(0xFF3E3E39),
    );
    // Bottom-right subtle cel-shaded depth
    canvas.drawPath(
      Path.combine(
        PathOperation.difference,
        innerPath,
        innerPath.shift(const Offset(-2.5, -2.5)),
      ),
      Paint()..color = const Color(0xFF191917),
    );
    // Delicate top-left hand-drawn gouache specular dash
    final cornerHighlight = Path()
      ..moveTo(25.5, 31.5)
      ..quadraticBezierTo(25.5, 25.5, 31.5, 25.5);
    canvas.drawPath(
      cornerHighlight,
      Paint()
        ..color = const Color(0x52FAF8F3)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round,
    );
    // Subtle vinyl diagonal sheen
    final gloss = Path()
      ..moveTo(14, 42)
      ..lineTo(72, 12)
      ..lineTo(83, 24)
      ..lineTo(25, 54)
      ..close();
    canvas.drawPath(
      gloss,
      Paint()..color = Colors.white.withValues(alpha: 0.055),
    );
    canvas.restore();

    // Crisp dark hand-inked outline around the gouache block
    canvas.drawPath(
      innerPath,
      Paint()
        ..color = const Color(0xFF151513)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.9
        ..strokeJoin = StrokeJoin.round,
    );

    // Plump hand-drawn "+" with celadon-sage 3D offset accent
    canvas.drawPath(
      _buildOrganicPlus(const Offset(51.4, 51.6)),
      Paint()..color = const Color(0xFF5D8B79),
    );
    canvas.drawPath(
      _buildOrganicPlus(const Offset(49.2, 49.0)),
      Paint()..color = const Color(0xFFFAF8F3),
    );

    // Cast shadow onto the sticker surface underneath the curled peel corner
    canvas.drawPath(
      flapPath.shift(const Offset(-2.4, -2.4)),
      Paint()
        ..color = Color.fromRGBO(18, 22, 20, ui.lerpDouble(0.32, 0.18, t)!)
        ..maskFilter = MaskFilter.blur(
          BlurStyle.normal,
          ui.lerpDouble(3.0, 1.8, t)!,
        ),
    );
    canvas.restore();

    // 4. Crisp subtle vinyl cut hairline around entire sticker edge
    canvas.drawPath(
      stickerOuter,
      Paint()
        ..color = isDark ? const Color(0x40FFFFFF) : const Color(0x2B2C302B)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..strokeJoin = StrokeJoin.round,
    );

    // 5. Curled-up matte vinyl peel corner flap
    final flapBounds = flapPath.getBounds();
    canvas.drawPath(
      flapPath,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFFFFFFF), Color(0xFFE6E2D7)],
        ).createShader(flapBounds),
    );
    canvas.drawPath(
      flapPath,
      Paint()
        ..color = isDark ? const Color(0x52FFFFFF) : const Color(0x3D2C302B)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..strokeJoin = StrokeJoin.round,
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant StickerAddPainter oldDelegate) =>
      oldDelegate.isDark != isDark || oldDelegate.pressT != pressT;
}
