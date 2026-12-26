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

/// Translucent Liquid Glass container with saturation-boosted backdrop blur,
/// crystal-clear meniscus fill, curved upper specular glare, lower caustic
/// bounce, and crisp double-rim edge refraction.
class LiquidGlassSurface extends StatelessWidget {
  const LiquidGlassSurface({
    super.key,
    required this.child,
    this.borderRadius = 29,
    this.padding,
    this.blurSigma = 20,
    this.isCircle = false,
    this.prominent = false,
  });

  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final double blurSigma;
  final bool isCircle;

  /// Slightly stronger frosted backing for high-legibility floating menu pills.
  final bool prominent;

  // ~1.35x saturation boost so colors refracting behind the glass stay vivid
  // rather than turning muddy gray.
  static const List<double> _saturationMatrix = <double>[
    1.275, -0.250, -0.025, 0, 0,
    -0.075, 1.100, -0.025, 0, 0,
    -0.075, -0.250, 1.325, 0, 0,
    0, 0, 0, 1, 0,
  ];

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    final dark = c.isDark;
    final br = isCircle
        ? BorderRadius.circular(999)
        : BorderRadius.circular(borderRadius);

    final List<Color> bodyColors;
    if (prominent) {
      bodyColors = dark
          ? const [Color(0xCC1E1F24), Color(0xD416171B), Color(0xDA111216)]
          : const [Color(0xB4FFFFFF), Color(0x86FAFBF8), Color(0xA0FFFFFF)];
    } else {
      bodyColors = dark
          ? const [Color(0x7423242A), Color(0x7E17181C), Color(0x86111216)]
          : const [Color(0x66FFFFFF), Color(0x28FFFFFF), Color(0x44FFFFFF)];
    }

    return CustomPaint(
      painter: _LiquidGlassOuterShadowPainter(
        radius: isCircle ? -1 : borderRadius,
        dark: dark,
      ),
      child: ClipRRect(
        borderRadius: br,
        child: BackdropFilter(
          filter: ui.ImageFilter.compose(
            outer: ui.ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
            inner: const ColorFilter.matrix(_saturationMatrix),
          ),
          child: CustomPaint(
            painter: _LiquidGlassUnderGlowPainter(
              radius: isCircle ? -1 : borderRadius,
              dark: dark,
            ),
            foregroundPainter: _LiquidGlassRimPainter(
              radius: isCircle ? -1 : borderRadius,
              dark: dark,
              isCircle: isCircle,
            ),
            child: Container(
              padding: padding,
              decoration: BoxDecoration(
                borderRadius: br,
                gradient: LinearGradient(
                  begin: dark ? Alignment.topCenter : Alignment.topLeft,
                  end: dark ? Alignment.bottomCenter : Alignment.bottomRight,
                  colors: bodyColors,
                  stops: const [0.0, 0.50, 1.0],
                ),
              ),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

/// Paints soft ambient & contact shadows strictly OUTSIDE the glass silhouette
/// so [BackdropFilter] never blurs a dark self-shadow through the crystal body.
class _LiquidGlassOuterShadowPainter extends CustomPainter {
  const _LiquidGlassOuterShadowPainter({
    required this.radius,
    required this.dark,
  });

  final double radius;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final r = radius < 0 ? math.min(size.width, size.height) / 2 : radius;
    final shape = Path()
      ..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(r)));

    canvas.save();
    // Clip out the interior of the glass so shadows fall ONLY outside the rim
    final outerBounds = Path()..addRect(rect.inflate(48));
    final outsideOnly =
        Path.combine(PathOperation.difference, outerBounds, shape);
    canvas.clipPath(outsideOnly);

    canvas.drawPath(
      shape.shift(Offset(0, dark ? 5 : 6)),
      Paint()
        ..color = (dark ? Colors.black : const Color(0xFF141B19))
            .withValues(alpha: dark ? 0.34 : 0.11)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, dark ? 12 : 13),
    );
    canvas.drawPath(
      shape.shift(const Offset(0, 2)),
      Paint()
        ..color = (dark ? Colors.black : const Color(0xFF141B19))
            .withValues(alpha: dark ? 0.22 : 0.06)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _LiquidGlassOuterShadowPainter old) =>
      old.radius != radius || old.dark != dark;
}

/// Paints soft internal optical depth & prismatic glass whisper behind content.
class _LiquidGlassUnderGlowPainter extends CustomPainter {
  const _LiquidGlassUnderGlowPainter({
    required this.radius,
    required this.dark,
  });

  final double radius;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    if (dark) {
      // Dark obsidian glass: whisper-subtle cool optical sheen only, zero milky fog
      canvas.drawRect(
        rect,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0x0BFFFFFF),
              Colors.transparent,
              Color(0x06D4E4FF),
            ],
            stops: [0.0, 0.42, 1.0],
          ).createShader(rect),
      );
      return;
    }

    // Light crystal glass: delicate prismatic dispersion + lower bevel bounce
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0x1ADDF0EC),
            Colors.transparent,
            Color(0x16D8E6F8),
          ],
        ).createShader(rect),
    );
    final bottomGlow =
        Rect.fromLTWH(0, size.height * 0.72, size.width, size.height * 0.28);
    canvas.drawRect(
      bottomGlow,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: 0.0),
            Colors.white.withValues(alpha: 0.34),
          ],
        ).createShader(bottomGlow),
    );
  }

  @override
  bool shouldRepaint(covariant _LiquidGlassUnderGlowPainter old) =>
      old.radius != radius || old.dark != dark;
}

/// Paints seamless upper curved-lens sheen + inner refraction bevel + crisp edge.
class _LiquidGlassRimPainter extends CustomPainter {
  const _LiquidGlassRimPainter({
    required this.radius,
    required this.dark,
    required this.isCircle,
  });

  final double radius;
  final bool dark;
  final bool isCircle;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final r = radius < 0 ? math.min(size.width, size.height) / 2 : radius;

    if (dark) {
      // 1. Hair-thin wet-obsidian top meniscus luster (never turns the body gray)
      final topGlint = Rect.fromLTWH(0, 0, size.width, size.height * 0.18);
      canvas.drawRect(
        topGlint,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.white.withValues(alpha: 0.075),
              Colors.white.withValues(alpha: 0.0),
            ],
          ).createShader(topGlint),
      );

      // 2. Single surgical specular rim catching light at top-left & bottom-right
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          rect.deflate(0.95),
          Radius.circular(math.max(0, r - 0.7)),
        ),
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Colors.white.withValues(alpha: 0.32),
              Colors.white.withValues(alpha: 0.07),
              Colors.white.withValues(alpha: 0.05),
              Colors.white.withValues(alpha: 0.16),
            ],
            stops: const [0.0, 0.30, 0.72, 1.0],
          ).createShader(rect)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0,
      );

      // 3. Precision dark outer contour so smoked glass separates cleanly over bright cards
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect.deflate(0.25), Radius.circular(r)),
        Paint()
          ..color = Colors.black.withValues(alpha: 0.55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.75,
      );
      return;
    }

    // Light crystal mode
    // 1. Soft upper meniscus gloss hugging the top curvature
    final topSheenRect = Rect.fromLTWH(0, 0, size.width, size.height * 0.42);
    canvas.drawRect(
      topSheenRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: 0.48),
            Colors.white.withValues(alpha: 0.10),
            Colors.white.withValues(alpha: 0.0),
          ],
          stops: const [0.0, 0.50, 1.0],
        ).createShader(topSheenRect),
    );

    // 2. Soft interior refractive thickness halo (inner bevel ring)
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        rect.deflate(2.2),
        Radius.circular(math.max(0, r - 2.0)),
      ),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: 0.78),
            Colors.white.withValues(alpha: 0.10),
            Colors.white.withValues(alpha: 0.56),
          ],
        ).createShader(rect)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.4),
    );

    // 3. Sharp directional specular rim (top-left & bottom-right chamfered edge light)
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        rect.deflate(0.95),
        Radius.circular(math.max(0, r - 0.6)),
      ),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: 0.98),
            Colors.white.withValues(alpha: 0.34),
            Colors.white.withValues(alpha: 0.28),
            Colors.white.withValues(alpha: 0.88),
          ],
          stops: const [0.0, 0.36, 0.66, 1.0],
        ).createShader(rect)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.35,
    );

    // 4. Razor-crisp outer defining hairline so glass contour stays crisp on any background
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect.deflate(0.35), Radius.circular(r)),
      Paint()
        ..color = const Color(0x22171A19)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.75,
    );
  }

  @override
  bool shouldRepaint(covariant _LiquidGlassRimPainter old) =>
      old.radius != radius || old.dark != dark || old.isCircle != isCircle;
}

/// Action entry displayed inside [LiquidGlassSpeedDialOverlay].
class LiquidGlassActionItem {
  const LiquidGlassActionItem({
    required this.icon,
    required this.label,
    required this.subtitle,
    required this.onTap,
    this.primary = false,
  });

  final IconData icon;
  final String label;
  final String subtitle;
  final VoidCallback onTap;
  final bool primary;
}

/// Detached circular Liquid Glass "+" button with tactile press compression
/// and smooth 45-degree spring rotation to "×" when [isOpen] is true.
class LiquidGlassAddButton extends StatefulWidget {
  const LiquidGlassAddButton({
    super.key,
    required this.onPressed,
    this.isOpen = false,
    this.tooltip = '添加物品',
    this.size = 58,
  });

  final VoidCallback onPressed;
  final bool isOpen;
  final String tooltip;
  final double size;

  @override
  State<LiquidGlassAddButton> createState() => _LiquidGlassAddButtonState();
}

class _LiquidGlassAddButtonState extends State<LiquidGlassAddButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    return Semantics(
      button: true,
      label: widget.isOpen ? '关闭菜单' : widget.tooltip,
      child: Tooltip(
        message: widget.isOpen ? '关闭' : widget.tooltip,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _pressed = true),
          onTapUp: (_) => setState(() => _pressed = false),
          onTapCancel: () => setState(() => _pressed = false),
          onTap: () {
            HapticFeedback.lightImpact();
            widget.onPressed();
          },
          child: AnimatedScale(
            scale: _pressed ? 0.90 : 1.0,
            duration: Duration(milliseconds: _pressed ? 100 : 240),
            curve: _pressed ? Curves.easeOutCubic : Curves.easeOutBack,
            child: SizedBox(
              width: widget.size,
              height: widget.size,
              child: LiquidGlassSurface(
                isCircle: true,
                child: Center(
                  child: AnimatedRotation(
                    turns: widget.isOpen ? 0.125 : 0.0, // 45 deg
                    duration: const Duration(milliseconds: 300),
                    curve: Curves.easeOutBack,
                    child: Icon(
                      Icons.add_rounded,
                      size: 25,
                      color: c.ink,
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

/// Frosted scrim + staggered spring-animated Liquid Glass action pills that fan
/// upward cleanly above [LiquidGlassAddButton].
class LiquidGlassSpeedDialOverlay extends StatefulWidget {
  const LiquidGlassSpeedDialOverlay({
    super.key,
    required this.isOpen,
    required this.actions,
    required this.onDismiss,
    this.bottomOffset = 94,
    this.rightOffset = 16,
  });

  final bool isOpen;
  final List<LiquidGlassActionItem> actions;
  final VoidCallback onDismiss;
  final double bottomOffset;
  final double rightOffset;

  @override
  State<LiquidGlassSpeedDialOverlay> createState() =>
      _LiquidGlassSpeedDialOverlayState();
}

class _LiquidGlassSpeedDialOverlayState
    extends State<LiquidGlassSpeedDialOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
      reverseDuration: const Duration(milliseconds: 190),
      value: widget.isOpen ? 1.0 : 0.0,
    );
  }

  @override
  void didUpdateWidget(covariant LiquidGlassSpeedDialOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isOpen != oldWidget.isOpen) {
      if (widget.isOpen) {
        _ctrl.forward();
      } else {
        _ctrl.reverse();
      }
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        final v = _ctrl.value;
        if (v <= 0.001 && !widget.isOpen) {
          return const IgnorePointer(child: SizedBox.shrink());
        }
        final scrimAlpha =
            (v * (c.isDark ? 0.58 : 0.68)).clamp(0.0, 0.72);
        final blur = (v * (c.isDark ? 10.0 : 6.0)).clamp(0.0, 10.0);

        return SizedBox.expand(
          child: Stack(
            children: [
              // Frosted dismiss scrim
              Positioned.fill(
                child: ClipRect(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onDismiss,
                    child: BackdropFilter(
                      filter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
                      child: ColoredBox(
                        color: (c.isDark ? Colors.black : c.canvas)
                            .withValues(alpha: scrimAlpha),
                      ),
                    ),
                  ),
                ),
              ),

              // Staggered spring action pills anchored above the "+" button
              Positioned(
                right: widget.rightOffset,
                bottom: widget.bottomOffset,
                child: IgnorePointer(
                  ignoring: !widget.isOpen,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      for (var i = 0; i < widget.actions.length; i++)
                        _buildStaggeredPill(
                          c,
                          widget.actions[i],
                          indexFromBottom: widget.actions.length - 1 - i,
                          total: widget.actions.length,
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildStaggeredPill(
    DuwuColors c,
    LiquidGlassActionItem item, {
    required int indexFromBottom,
    required int total,
  }) {
    final start = (indexFromBottom * 0.11).clamp(0.0, 0.45);
    final end = (start + 0.58).clamp(start + 0.1, 1.0);
    final t = Curves.easeOutBack.transform(
      ((_ctrl.value - start) / (end - start)).clamp(0.0, 1.0),
    );
    final opacity =
        ((_ctrl.value - start) / ((end - start) * 0.65)).clamp(0.0, 1.0);

    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Opacity(
        opacity: opacity,
        child: Transform.translate(
          offset: Offset(0, (1.0 - t) * 20),
          child: Transform.scale(
            scale: 0.86 + t * 0.14,
            alignment: Alignment.centerRight,
            child: _LiquidGlassActionPill(
              item: item,
              onTap: () {
                HapticFeedback.lightImpact();
                widget.onDismiss();
                item.onTap();
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _LiquidGlassActionPill extends StatefulWidget {
  const _LiquidGlassActionPill({
    required this.item,
    required this.onTap,
  });

  final LiquidGlassActionItem item;
  final VoidCallback onTap;

  @override
  State<_LiquidGlassActionPill> createState() => _LiquidGlassActionPillState();
}

class _LiquidGlassActionPillState extends State<_LiquidGlassActionPill> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    final item = widget.item;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _pressed ? 0.94 : 1.0,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOutCubic,
        child: LiquidGlassSurface(
          borderRadius: 18,
          blurSigma: 18,
          prominent: true,
          padding: const EdgeInsets.fromLTRB(12, 10, 16, 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: item.primary
                      ? c.actionBg
                      : (c.isDark
                          ? Colors.white.withValues(alpha: 0.09)
                          : c.surfaceSubtle),
                  borderRadius: BorderRadius.circular(11),
                  border: !item.primary && c.isDark
                      ? Border.all(
                          color: Colors.white.withValues(alpha: 0.10),
                          width: 0.6,
                        )
                      : null,
                ),
                alignment: Alignment.center,
                child: Icon(
                  item.icon,
                  size: 18,
                  color: item.primary ? c.actionFg : c.ink,
                ),
              ),
              const SizedBox(width: 11),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.label,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: c.ink,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    item.subtitle,
                    style: TextStyle(
                      fontSize: 11,
                      color: c.isDark ? c.inkSecondary : c.inkTertiary,
                      height: 1.2,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
