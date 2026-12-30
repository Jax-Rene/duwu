import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';

import '../../../domain/models/item.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../app_view_model.dart';

const double _kDefaultHorizontalPadding = 20.0;
const double _kMediumHorizontalPadding = 16.0;
const double _kCompactHorizontalPadding = 12.0;
const double _kDefaultGridSpacing = 12.0;
const double _kCompactGridSpacing = 10.0;
const double _kCompactTileThreshold = 145.0;
const double _kTightTileThreshold = 138.0;
const double _kPhotoAspectRatio = 1.0;
const double _kNoPhotoAspectRatio = 4 / 3;
const double _kListCardRadius = 20.0;

double _defaultTileWidth(double width, int columns) {
  if (columns <= 1) return width - _kDefaultHorizontalPadding * 2;
  return (width -
          _kDefaultHorizontalPadding * 2 -
          (columns - 1) * _kDefaultGridSpacing) /
      columns;
}

double _horizontalPaddingFor(double width, int columns) {
  if (!width.isFinite) return _kDefaultHorizontalPadding;
  if (width < 320) return _kCompactHorizontalPadding;
  if (columns > 1) {
    final defaultTile = _defaultTileWidth(width, columns);
    if (defaultTile < _kTightTileThreshold) {
      return _kCompactHorizontalPadding;
    }
    if (defaultTile < _kCompactTileThreshold) {
      return _kMediumHorizontalPadding;
    }
  }
  return _kDefaultHorizontalPadding;
}

double _gridSpacingFor(double width, int columns) {
  if (!width.isFinite || columns <= 1) return _kDefaultGridSpacing;
  return _defaultTileWidth(width, columns) < _kCompactTileThreshold
      ? _kCompactGridSpacing
      : _kDefaultGridSpacing;
}

double _tileWidthFor(double width, int columns) {
  final hPad = _horizontalPaddingFor(width, columns);
  final spacing = _gridSpacingFor(width, columns);
  return (width - hPad * 2 - (columns - 1) * spacing) / columns;
}

double _effectiveTextScale(TextScaler textScaler) {
  final bodyScale = textScaler.scale(13.5) / 13.5;
  final captionScale = textScaler.scale(12.0) / 12.0;
  final raw = math.max(bodyScale, captionScale);
  if (!raw.isFinite || raw <= 1.0) return 1.0;
  return raw;
}

/// Computes the responsive masonry column count for [width] and [textScaler].
///
/// Under normal text scaling:
/// - `< 320`: 1 column (ultra-narrow fallback)
/// - `320..499`: 2 columns (phones)
/// - `500..599`: 3 columns
/// - `600..999`: 4 columns (foldable inner screens & iPad portrait)
/// - `1000..1199`: 5 columns
/// - `>= 1200`: 6 columns (max)
///
/// Under large accessibility text scales, density steps down so card text and
/// single-line daily cost stay legible without overflow.
int catalogColumns(double width, TextScaler textScaler) {
  if (width.isNaN || width <= 0) return 1;
  if (width.isInfinite) return 6;

  final int baseColumns;
  if (width < 320) {
    baseColumns = 1;
  } else if (width < 500) {
    baseColumns = 2;
  } else if (width < 600) {
    baseColumns = 3;
  } else if (width < 1000) {
    baseColumns = 4;
  } else if (width < 1200) {
    baseColumns = 5;
  } else {
    baseColumns = 6;
  }

  final scale = _effectiveTextScale(textScaler);
  if (scale <= 1.15 || baseColumns <= 1) return baseColumns;

  final minTileWidth = 120.0 * scale;
  var columns = baseColumns;
  while (columns > 1 && _tileWidthFor(width, columns) < minTileWidth) {
    columns--;
  }
  return columns;
}

/// Shared lazy catalog sliver used by both the home items page and hidden items
/// page inside a [CustomScrollView].
///
/// Renders either a responsive masonry waterfall grid ([SliverMasonryGrid]) or
/// a grouped hairline lazy list ([SliverList]) according to [AppViewModel.gridLayout].
class ItemCatalog extends StatelessWidget {
  const ItemCatalog({
    super.key,
    required this.vm,
    required this.items,
    required this.onOpen,
    required this.bottomPadding,
  });

  final AppViewModel vm;
  final List<AssetItem> items;
  final ValueChanged<String> onOpen;
  final double bottomPadding;

  @override
  Widget build(BuildContext context) {
    final safeBottom = bottomPadding.isFinite && bottomPadding > 0
        ? bottomPadding
        : 0.0;

    if (items.isEmpty) {
      return SliverPadding(
        padding: EdgeInsets.only(bottom: safeBottom),
        sliver: const SliverToBoxAdapter(child: SizedBox.shrink()),
      );
    }

    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.crossAxisExtent;
        final textScaler = MediaQuery.textScalerOf(context);

        if (vm.gridLayout) {
          final columns = catalogColumns(width, textScaler);
          final hPad = _horizontalPaddingFor(width, columns);
          final spacing = _gridSpacingFor(width, columns);
          final tileWidth = _tileWidthFor(width, columns);
          final compactCard = tileWidth < 148.0;

          return SliverPadding(
            padding: EdgeInsets.fromLTRB(hPad, 0, hPad, safeBottom),
            sliver: SliverMasonryGrid.count(
              crossAxisCount: columns,
              mainAxisSpacing: spacing,
              crossAxisSpacing: spacing,
              childCount: items.length,
              itemBuilder: (context, index) {
                final item = items[index];
                return _CatalogGridCard(
                  item: item,
                  vm: vm,
                  compact: compactCard,
                  onTap: () => onOpen(item.id),
                );
              },
            ),
          );
        }

        final listHPad = width.isFinite && width < 320
            ? _kCompactHorizontalPadding
            : _kDefaultHorizontalPadding;

        return SliverPadding(
          padding: EdgeInsets.fromLTRB(listHPad, 0, listHPad, safeBottom),
          sliver: SliverList.builder(
            itemCount: items.length,
            itemBuilder: (context, index) {
              final item = items[index];
              return _CatalogListRow(
                item: item,
                vm: vm,
                isFirst: index == 0,
                isLast: index == items.length - 1,
                onTap: () => onOpen(item.id),
              );
            },
          ),
        );
      },
    );
  }
}

String _formatDailyText(double daily, {required bool privacy}) {
  return '${formatMoney(daily, decimals: daily < 10 ? 2 : 1, privacy: privacy)}/天';
}

String _formatLocation(AssetItem item) {
  final room = item.room.trim();
  final container = item.container.trim();
  if (room.isNotEmpty && container.isNotEmpty) {
    return '$room · $container';
  }
  return room.isNotEmpty ? room : container;
}

String _attentionSemanticLabel(AssetItem item) {
  final reasons = <String>[];
  if (item.status == ItemStatus.idle) {
    reasons.add('闲置');
  }
  final warrantyLeft = item.warrantyDaysLeft();
  if (warrantyLeft != null && warrantyLeft >= 0 && warrantyLeft <= 45) {
    reasons.add('保修临期');
  }
  if (item.isMaintenanceDue()) {
    reasons.add('保养到期');
  }
  return reasons.isEmpty ? '需要关注' : '需要关注：${reasons.join('、')}';
}

class _CatalogGridCard extends StatelessWidget {
  const _CatalogGridCard({
    required this.item,
    required this.vm,
    required this.compact,
    required this.onTap,
  });

  final AssetItem item;
  final AppViewModel vm;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    final daily = item.dailyCost();
    final days = item.heldDays();
    final warn = item.needsAttention();
    final serverBaseUrl = vm.serverConfig.baseUrl;
    final hasPhoto = ProductPhotoStage.hasPhotoSource(
      item.imageUrl,
      serverBaseUrl: serverBaseUrl,
    );
    final dailyText = _formatDailyText(daily, privacy: vm.privacyMode);
    final daysText = '$days 天';

    final darkInset = compact ? 6.0 : 8.0;
    final photoPadding = c.isDark
        ? EdgeInsets.fromLTRB(darkInset, darkInset, darkInset, 0)
        : EdgeInsets.zero;

    return HairlineCard(
      radius: 18,
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: photoPadding,
            child: AspectRatio(
              aspectRatio: hasPhoto ? _kPhotoAspectRatio : _kNoPhotoAspectRatio,
              child: ProductPhotoStage(
                imageUrl: item.imageUrl,
                serverBaseUrl: serverBaseUrl,
                fit: BoxFit.contain,
                category: item.category,
                thumbnailWidth: 480,
                borderRadius: BorderRadius.circular(c.isDark ? 12 : 0),
              ),
            ),
          ),
          Padding(
            padding: compact
                ? const EdgeInsets.fromLTRB(10, 8, 10, 10)
                : const EdgeInsets.fromLTRB(12, 10, 12, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (item.hidden) ...[
                  const _HiddenTag(),
                  const SizedBox(height: 5),
                ],
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        item.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          height: 1.3,
                          color: c.ink,
                        ),
                      ),
                    ),
                    if (warn) ...[
                      const SizedBox(width: 5),
                      Padding(
                        padding: const EdgeInsets.only(top: 5),
                        child: _AttentionDot(
                          label: _attentionSemanticLabel(item),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 5),
                SizedBox(
                  width: double.infinity,
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 6,
                    runSpacing: 2,
                    children: [
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          daysText,
                          maxLines: 1,
                          softWrap: false,
                          style: TextStyle(
                            fontSize: 12,
                            color: c.inkTertiary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          dailyText,
                          maxLines: 1,
                          softWrap: false,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: c.inkSecondary,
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
        ],
      ),
    );
  }
}

class _CatalogListRow extends StatelessWidget {
  const _CatalogListRow({
    required this.item,
    required this.vm,
    required this.isFirst,
    required this.isLast,
    required this.onTap,
  });

  final AssetItem item;
  final AppViewModel vm;
  final bool isFirst;
  final bool isLast;
  final VoidCallback onTap;

  double _measureSingleLineWidth(
    BuildContext context,
    String text,
    TextStyle style,
  ) {
    final merged = DefaultTextStyle.of(context).style.merge(style);
    final effective = MediaQuery.boldTextOf(context)
        ? merged.copyWith(fontWeight: FontWeight.bold)
        : merged;
    return TextPainter.computeWidth(
      text: TextSpan(text: text, style: effective),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      locale: Localizations.maybeLocaleOf(context),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    final daily = item.dailyCost();
    final days = item.heldDays();
    final warn = item.needsAttention();
    final location = _formatLocation(item);
    final dailyText = _formatDailyText(daily, privacy: vm.privacyMode);
    final daysText = '$days 天';

    final dailyStyle = TextStyle(
      fontSize: 13.5,
      fontWeight: FontWeight.w500,
      color: c.ink,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final daysStyle = TextStyle(
      fontSize: 12,
      color: c.inkTertiary,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    final borderRadius = BorderRadius.vertical(
      top: isFirst ? const Radius.circular(_kListCardRadius) : Radius.zero,
      bottom: isLast ? const Radius.circular(_kListCardRadius) : Radius.zero,
    );

    return Material(
      color: c.surface,
      borderRadius: borderRadius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: borderRadius,
        child: CustomPaint(
          foregroundPainter: _ListRowBorderPainter(
            color: c.hairline,
            radius: _kListCardRadius,
            isFirst: isFirst,
            isLast: isLast,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final textScaler = MediaQuery.textScalerOf(context);
                final scale = _effectiveTextScale(textScaler);
                final dailyWidth = _measureSingleLineWidth(
                  context,
                  dailyText,
                  dailyStyle,
                );
                final daysWidth = _measureSingleLineWidth(
                  context,
                  daysText,
                  daysStyle,
                );
                final trailingWidth = math.max(dailyWidth, daysWidth);
                const thumbAndGaps = 54.0 + 14.0 + 10.0;
                final shouldStack =
                    !constraints.hasBoundedWidth ||
                    (constraints.maxWidth - thumbAndGaps - trailingWidth) <
                        112.0 * scale;

                final thumbnail = SizedBox(
                  width: 54,
                  height: 54,
                  child: ProductPhotoStage(
                    imageUrl: item.imageUrl,
                    serverBaseUrl: vm.serverConfig.baseUrl,
                    fit: BoxFit.contain,
                    category: item.category,
                    compact: true,
                    thumbnailWidth: 240,
                    borderRadius: BorderRadius.circular(12),
                  ),
                );

                final infoColumn = Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Flexible(
                          child: Text(
                            item.name,
                            maxLines: shouldStack ? 3 : 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              height: 1.3,
                              color: c.ink,
                            ),
                          ),
                        ),
                        if (warn) ...[
                          const SizedBox(width: 6),
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: _AttentionDot(
                              label: _attentionSemanticLabel(item),
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (item.hidden || location.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (item.hidden) const _HiddenTag(),
                          if (location.isNotEmpty)
                            Text(
                              location,
                              maxLines: shouldStack ? 2 : 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                height: 1.25,
                                color: c.inkTertiary,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                );

                if (shouldStack) {
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          thumbnail,
                          const SizedBox(width: 14),
                          Expanded(child: infoColumn),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 10,
                        runSpacing: 4,
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              dailyText,
                              maxLines: 1,
                              softWrap: false,
                              style: dailyStyle,
                            ),
                          ),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              daysText,
                              maxLines: 1,
                              softWrap: false,
                              style: daysStyle,
                            ),
                          ),
                        ],
                      ),
                    ],
                  );
                }

                return Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    thumbnail,
                    const SizedBox(width: 14),
                    Expanded(child: infoColumn),
                    const SizedBox(width: 10),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Text(
                            dailyText,
                            maxLines: 1,
                            softWrap: false,
                            style: dailyStyle,
                          ),
                        ),
                        const SizedBox(height: 3),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Text(
                            daysText,
                            maxLines: 1,
                            softWrap: false,
                            style: daysStyle,
                          ),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _HiddenTag extends StatelessWidget {
  const _HiddenTag();

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: c.surfaceSubtle,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: c.hairline, width: 0.6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.visibility_off_outlined, size: 11, color: c.inkTertiary),
          const SizedBox(width: 3),
          Flexible(
            child: Text(
              '已隐藏',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w500,
                height: 1.2,
                color: c.inkSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AttentionDot extends StatelessWidget {
  const _AttentionDot({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      child: Container(
        width: 6,
        height: 6,
        decoration: BoxDecoration(
          color: context.g.ochre,
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}

/// Paints the unified outer hairline frame and 0.6px inter-row dividers across
/// lazily built [SliverList] rows without double-stroking adjacent borders.
class _ListRowBorderPainter extends CustomPainter {
  const _ListRowBorderPainter({
    required this.color,
    required this.radius,
    required this.isFirst,
    required this.isLast,
  });

  final Color color;
  final double radius;
  final bool isFirst;
  final bool isLast;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    const strokeWidth = 0.6;
    const inset = strokeWidth / 2;
    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke;

    final left = inset;
    final right = size.width - inset;
    final top = inset;
    final bottom = size.height - inset;
    final r = math.min(radius, math.min(size.width, size.height) / 2);

    if (isFirst && isLast) {
      canvas.drawRRect(
        RRect.fromLTRBR(left, top, right, bottom, Radius.circular(r)),
        paint,
      );
      return;
    }

    if (isFirst) {
      final path = Path()
        ..moveTo(left, size.height)
        ..lineTo(left, top + r)
        ..arcToPoint(Offset(left + r, top), radius: Radius.circular(r))
        ..lineTo(right - r, top)
        ..arcToPoint(Offset(right, top + r), radius: Radius.circular(r))
        ..lineTo(right, size.height);
      canvas.drawPath(path, paint);
      return;
    }

    // Inter-row divider at top of non-first rows.
    canvas.drawLine(Offset(left, top), Offset(right, top), paint);

    if (isLast) {
      final path = Path()
        ..moveTo(left, 0)
        ..lineTo(left, bottom - r)
        ..arcToPoint(
          Offset(left + r, bottom),
          radius: Radius.circular(r),
          clockwise: false,
        )
        ..lineTo(right - r, bottom)
        ..arcToPoint(
          Offset(right, bottom - r),
          radius: Radius.circular(r),
          clockwise: false,
        )
        ..lineTo(right, 0);
      canvas.drawPath(path, paint);
      return;
    }

    canvas.drawLine(Offset(left, 0), Offset(left, size.height), paint);
    canvas.drawLine(Offset(right, 0), Offset(right, size.height), paint);
  }

  @override
  bool shouldRepaint(covariant _ListRowBorderPainter old) =>
      old.color != color ||
      old.radius != radius ||
      old.isFirst != isFirst ||
      old.isLast != isLast;
}
