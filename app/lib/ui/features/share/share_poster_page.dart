import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../../data/services/file_export.dart';
import '../../../data/services/share_service.dart';
import '../../../domain/models/item.dart';
import '../../core/formatters.dart';
import '../../core/form_validation.dart' show kPurchaseDateMin;
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../app_view_model.dart';

enum SharePosterStyle { paperGrid, obsidianArchive, stickerWall, annualReport }

enum SharePosterSort { longestDays, priceDesc, newest }

class SharePosterPage extends StatefulWidget {
  const SharePosterPage({
    super.key,
    required this.vm,
    this.initialRoom,
    this.initialStyle,
  });

  final AppViewModel vm;
  final String? initialRoom;
  final SharePosterStyle? initialStyle;

  @override
  State<SharePosterPage> createState() => _SharePosterPageState();
}

class _SharePosterPageState extends State<SharePosterPage> {
  final _posterKey = GlobalKey();
  final _shareService = NativeShareService();

  late SharePosterStyle _style;
  SharePosterSort _sort = SharePosterSort.longestDays;

  /// Scope key format: `all`, `room:<name>`, or `cat:<name>`
  late String _scopeKey;

  late bool _hidePrice;
  bool _showHeroCard = true;
  bool _exporting = false;
  late int _reportYear;

  SharePosterSort get _effectiveSort =>
      (_hidePrice && _sort == SharePosterSort.priceDesc)
      ? SharePosterSort.longestDays
      : _sort;

  @override
  void initState() {
    super.initState();
    _style = widget.initialStyle ?? SharePosterStyle.paperGrid;
    _scopeKey = (widget.initialRoom != null && widget.initialRoom!.isNotEmpty)
        ? 'room:${widget.initialRoom}'
        : 'all';
    _hidePrice =
        widget.vm.privacyMode || _style == SharePosterStyle.stickerWall;
    final years = _availableYears;
    _reportYear = years.isNotEmpty ? years.first : DateTime.now().year;
  }

  List<int> get _availableYears {
    final set = <int>{DateTime.now().year};
    void addYear(String isoDate) {
      final trimmed = isoDate.trim();
      if (trimmed.length >= 4) {
        final y = int.tryParse(trimmed.substring(0, 4));
        if (y != null &&
            y >= kPurchaseDateMin.year &&
            y <= DateTime.now().year) {
          set.add(y);
        }
      }
    }

    for (final it in widget.vm.allItems) {
      addYear(it.purchaseDate);
      if (it.status == ItemStatus.retired) {
        addYear(it.retiredDate);
      }
    }
    final list = set.toList()..sort((a, b) => b.compareTo(a));
    return list;
  }

  List<String> get _rooms {
    final set = <String>{};
    for (final it in widget.vm.inUseItems) {
      if (it.room.trim().isNotEmpty) set.add(it.room.trim());
    }
    return set.toList();
  }

  List<String> get _categories {
    final set = <String>{};
    for (final it in widget.vm.inUseItems) {
      if (it.category.trim().isNotEmpty) set.add(it.category.trim());
    }
    return set.toList();
  }

  String get _scopeTitle {
    if (_scopeKey.startsWith('room:')) {
      return _scopeKey.substring(5);
    }
    if (_scopeKey.startsWith('cat:')) {
      return _scopeKey.substring(4);
    }
    return '全部在用';
  }

  List<AssetItem> get _filteredItems {
    var list = List<AssetItem>.from(widget.vm.inUseItems);
    if (_scopeKey.startsWith('room:')) {
      final room = _scopeKey.substring(5);
      list = list.where((i) => i.room == room).toList();
    } else if (_scopeKey.startsWith('cat:')) {
      final cat = _scopeKey.substring(4);
      list = list.where((i) => i.category == cat).toList();
    }

    final activeSort = _effectiveSort;
    list.sort((a, b) {
      switch (activeSort) {
        case SharePosterSort.longestDays:
          final byDays = b.heldDays().compareTo(a.heldDays());
          if (byDays != 0) return byDays;
          final byDate = a.purchaseDate.compareTo(b.purchaseDate);
          if (byDate != 0) return byDate;
          return a.id.compareTo(b.id);
        case SharePosterSort.priceDesc:
          final byPrice = b.totalInvested.compareTo(a.totalInvested);
          if (byPrice != 0) return byPrice;
          return a.id.compareTo(b.id);
        case SharePosterSort.newest:
          final byDate = b.purchaseDate.compareTo(a.purchaseDate);
          if (byDate != 0) return byDate;
          final byName = a.name.compareTo(b.name);
          if (byName != 0) return byName;
          return a.id.compareTo(b.id);
      }
    });
    return list;
  }

  Future<Uint8List?> _capturePosterPng() async {
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return null;
    final ctx = _posterKey.currentContext;
    if (ctx == null || !ctx.mounted) return null;
    final boundary = ctx.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return null;

    // Target ~1080px width on 380 logical px poster, capped safely for very tall posters
    final logicalH = boundary.size.height;
    var pixelRatio = 2.8;
    if (logicalH * pixelRatio > 9600) {
      pixelRatio = (9600 / logicalH).clamp(1.6, 2.8);
    }

    final ui.Image image = await boundary.toImage(pixelRatio: pixelRatio);
    try {
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      return byteData?.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  Future<void> _saveToGallery() async {
    final hasContent = _style == SharePosterStyle.annualReport
        ? widget.vm.allItems.isNotEmpty
        : _filteredItems.isNotEmpty;
    if (_exporting || !hasContent) return;
    setState(() => _exporting = true);
    try {
      final bytes = await _capturePosterPng();
      if (bytes == null) throw Exception('无法渲染长图，请重试');
      final ts = DateTime.now().millisecondsSinceEpoch;
      final loc = await _shareService.saveImageToGallery(
        bytes,
        'duwu_${_style.name}_$ts.png',
      );
      if (mounted) {
        final message = loc.startsWith('相册/') ? '已存至相册/Duwu' : '长图已保存';
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
    } on ExportCancelled {
      // The user intentionally closed the picker. Keep the preview open.
      return;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('长图未保存。请检查可用空间或换个位置重试。')));
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _shareSystem() async {
    final hasContent = _style == SharePosterStyle.annualReport
        ? widget.vm.allItems.isNotEmpty
        : _filteredItems.isNotEmpty;
    if (_exporting || !hasContent) return;
    setState(() => _exporting = true);
    try {
      final bytes = await _capturePosterPng();
      if (bytes == null) throw Exception('无法渲染长图，请重试');
      final ts = DateTime.now().millisecondsSinceEpoch;
      await _shareService.shareImage(
        bytes,
        fileName: 'duwu_${_style.name}_$ts.png',
        title: '分享渡物长图',
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('暂时无法分享，可以先保存长图。')));
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    final items = _filteredItems;
    final isEmpty = _style == SharePosterStyle.annualReport
        ? widget.vm.allItems.isEmpty
        : items.isEmpty;

    return Scaffold(
      backgroundColor: c.canvas,
      appBar: AppBar(
        backgroundColor: c.canvas,
        surfaceTintColor: Colors.transparent,
        title: Text(
          '长图分享',
          style: TextStyle(
            fontSize: 16.5,
            fontWeight: FontWeight.w600,
            color: c.ink,
          ),
        ),
        centerTitle: true,
      ),
      body: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AbsorbPointer(
                    absorbing: _exporting,
                    child: _buildControlPanel(c),
                  ),
                  isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 24,
                              vertical: 64,
                            ),
                            child: Text(
                              '当前筛选下暂无物品可生成长图',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13.5,
                                color: c.inkTertiary,
                              ),
                            ),
                          ),
                        )
                      : Padding(
                          padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
                          child: Center(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.topCenter,
                              child: Container(
                                width: 380,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(18),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(
                                        alpha: c.isDark ? 0.35 : 0.08,
                                      ),
                                      blurRadius: 24,
                                      offset: const Offset(0, 8),
                                    ),
                                  ],
                                ),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(18),
                                  child: RepaintBoundary(
                                    key: _posterKey,
                                    // Keep fixed typography scale inside the 380px export canvas.
                                    child: MediaQuery(
                                      data: MediaQuery.of(context).copyWith(
                                        textScaler: TextScaler.noScaling,
                                      ),
                                      child: _buildPoster(items),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                ],
              ),
            ),
          ),
          _buildBottomActions(c, isEmpty),
        ],
      ),
    );
  }

  Widget _buildControlPanel(DuwuColors c) {
    final compact =
        MediaQuery.textScalerOf(context).scale(12.5) * 4 + 10 >
        (MediaQuery.sizeOf(context).width - 38) / 4;
    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(bottom: BorderSide(color: c.hairline, width: 0.6)),
      ),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. Style segmented selector
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: c.surfaceSubtle,
              borderRadius: BorderRadius.circular(12),
            ),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _styleTab(
                    c,
                    SharePosterStyle.paperGrid,
                    compact ? '暖白' : '暖白画册',
                  ),
                  _styleTab(
                    c,
                    SharePosterStyle.obsidianArchive,
                    compact ? '墨黑' : '墨黑档案',
                  ),
                  _styleTab(
                    c,
                    SharePosterStyle.stickerWall,
                    compact ? '贴纸' : '贴纸墙',
                  ),
                  _styleTab(
                    c,
                    SharePosterStyle.annualReport,
                    compact ? '年度' : '年度报告',
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),

          // 2. Scope or Year filter chips
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: _style == SharePosterStyle.annualReport
                  ? [
                      for (final y in _availableYears)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: GestureDetector(
                            onTap: () => setState(() => _reportYear = y),
                            child: Container(
                              constraints: const BoxConstraints(minHeight: 30),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: _reportYear == y
                                    ? c.actionBg
                                    : c.surfaceSubtle,
                                borderRadius: BorderRadius.circular(15),
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                '$y 年',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: _reportYear == y
                                      ? FontWeight.w500
                                      : FontWeight.w400,
                                  color: _reportYear == y
                                      ? c.actionFg
                                      : c.inkSecondary,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ]
                  : [
                      _scopeChip(c, 'all', '全部在用'),
                      for (final r in _rooms) _scopeChip(c, 'room:$r', r),
                      for (final cat in _categories)
                        _scopeChip(c, 'cat:$cat', '#$cat'),
                    ],
            ),
          ),
          const SizedBox(height: 10),

          // 3. Compact toggles row (Privacy hide price + Hero toggle + Sort)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _miniSwitchPill(
                    c,
                    label: '隐藏价格',
                    icon: _hidePrice
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                    active: _hidePrice,
                    onTap: () => setState(() => _hidePrice = !_hidePrice),
                  ),
                  if (_style == SharePosterStyle.paperGrid)
                    _miniSwitchPill(
                      c,
                      label: '老伙计大卡',
                      icon: Icons.auto_awesome_mosaic_outlined,
                      active: _showHeroCard,
                      onTap: () =>
                          setState(() => _showHeroCard = !_showHeroCard),
                    ),
                ],
              ),
              if (_style != SharePosterStyle.annualReport)
                GestureDetector(
                  onTap: () {
                    setState(() {
                      if (_hidePrice) {
                        _sort = _effectiveSort == SharePosterSort.longestDays
                            ? SharePosterSort.newest
                            : SharePosterSort.longestDays;
                      } else {
                        _sort = switch (_sort) {
                          SharePosterSort.longestDays =>
                            SharePosterSort.priceDesc,
                          SharePosterSort.priceDesc => SharePosterSort.newest,
                          SharePosterSort.newest => SharePosterSort.longestDays,
                        };
                      }
                    });
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: c.surfaceSubtle,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.swap_vert_rounded,
                          size: 14,
                          color: c.inkSecondary,
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            switch (_effectiveSort) {
                              SharePosterSort.longestDays => '陪伴最久',
                              SharePosterSort.priceDesc => '价值最高',
                              SharePosterSort.newest => '最新购入',
                            },
                            style: TextStyle(
                              fontSize: 11.5,
                              color: c.inkSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _styleTab(DuwuColors c, SharePosterStyle style, String label) {
    final active = _style == style;
    return Expanded(
      child: Semantics(
        button: true,
        selected: active,
        child: GestureDetector(
          onTap: () {
            setState(() {
              _style = style;
              if (style == SharePosterStyle.stickerWall) _hidePrice = true;
            });
          },
          child: AnimatedContainer(
            constraints: const BoxConstraints(minHeight: 38),
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 7),
            decoration: BoxDecoration(
              color: active ? c.surface : Colors.transparent,
              borderRadius: BorderRadius.circular(9),
              boxShadow: active
                  ? [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: c.isDark ? 0.25 : 0.05,
                        ),
                        blurRadius: 6,
                        offset: const Offset(0, 1),
                      ),
                    ]
                  : null,
            ),
            alignment: Alignment.center,
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                color: active ? c.ink : c.inkSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _scopeChip(DuwuColors c, String key, String label) {
    final active = _scopeKey == key;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: GestureDetector(
        onTap: () => setState(() => _scopeKey = key),
        child: Container(
          constraints: const BoxConstraints(minHeight: 30),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
          decoration: BoxDecoration(
            color: active ? c.actionBg : c.surfaceSubtle,
            borderRadius: BorderRadius.circular(15),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: active ? FontWeight.w500 : FontWeight.w400,
              color: active ? c.actionFg : c.inkSecondary,
            ),
          ),
        ),
      ),
    );
  }

  Widget _miniSwitchPill(
    DuwuColors c, {
    required String label,
    required IconData icon,
    required bool active,
    required VoidCallback onTap,
  }) {
    return Semantics(
      toggled: active,
      button: true,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 40),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: active ? c.sage.withValues(alpha: 0.14) : c.surfaceSubtle,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: active
                  ? c.sage.withValues(alpha: 0.35)
                  : Colors.transparent,
              width: 0.8,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13.5, color: active ? c.sage : c.inkTertiary),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                    color: active ? c.sage : c.inkSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBottomActions(DuwuColors c, bool disabled) {
    final compact =
        MediaQuery.textScalerOf(context).scale(14) * 5 + 52 >
        (MediaQuery.sizeOf(context).width - 42) / 2;
    return Container(
      padding: EdgeInsets.fromLTRB(
        16,
        12,
        16,
        MediaQuery.of(context).padding.bottom + 14,
      ),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.hairline, width: 0.6)),
      ),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: FilledButton.tonalIcon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 46),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  backgroundColor: c.surfaceSubtle,
                  foregroundColor: c.ink,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(13),
                  ),
                ),
                onPressed: (disabled || _exporting) ? null : _saveToGallery,
                icon: const Icon(Icons.download_rounded, size: 18),
                label: Text(
                  _exporting ? '生成中' : (compact ? '保存' : '保存长图'),
                  semanticsLabel: _exporting ? '生成中' : '保存长图',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 46),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  backgroundColor: c.actionBg,
                  foregroundColor: c.actionFg,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(13),
                  ),
                ),
                onPressed: (disabled || _exporting) ? null : _shareSystem,
                icon: const Icon(Icons.ios_share_rounded, size: 17),
                label: Text(
                  _exporting ? '生成中' : (compact ? '分享' : '分享长图'),
                  semanticsLabel: _exporting ? '生成中' : '分享长图',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ===========================================================================
  // POSTER DISPATCHER
  // ===========================================================================
  Widget _buildPoster(List<AssetItem> items) {
    switch (_style) {
      case SharePosterStyle.paperGrid:
        return _buildStyleAPaperGrid(items);
      case SharePosterStyle.obsidianArchive:
        return _buildStyleBObsidianArchive(items);
      case SharePosterStyle.stickerWall:
        return _buildStyleCStickerWall(items);
      case SharePosterStyle.annualReport:
        return _buildStyleDAnnualReport();
    }
  }

  String get _ymLabel {
    final now = DateTime.now();
    return '${now.year}.${now.month.toString().padLeft(2, '0')}';
  }

  // ===========================================================================
  // STYLE A · 暖白宣纸画册长图
  // ===========================================================================
  Widget _buildStyleAPaperGrid(List<AssetItem> items) {
    const bg = Color(0xFFF4F1EA);
    const card = Color(0xFFFFFFFD);
    const stage = Color(0xFFF3F2EE);
    const ink = Color(0xFF1A1A18);
    const sub = Color(0xFF6E6C66);
    const mute = Color(0xFF9E9B94);
    const line = Color(0xFFE5E0D5);
    const sage = Color(0xFF5B8275);
    const sageBg = Color(0xFFEAF1EE);

    final totalVal = items.fold(0.0, (s, i) => s + i.totalInvested);
    final totalDaily = items.fold(0.0, (s, i) => s + i.dailyCost());
    final totalDays = items.fold(0, (s, i) => s + i.heldDays());

    // Find longest companion for hero card
    AssetItem? hero;
    List<AssetItem> gridItems = items;
    if (_showHeroCard && items.length >= 3) {
      hero = items.reduce((a, b) => a.heldDays() >= b.heldDays() ? a : b);
      gridItems = items.where((i) => i.id != hero!.id).toList();
    }
    final maxDays = items.fold(
      0,
      (m, i) => i.heldDays() > m ? i.heldDays() : m,
    );

    final rows = <List<AssetItem>>[];
    for (var i = 0; i < gridItems.length; i += 2) {
      rows.add(gridItems.sublist(i, math.min(i + 2, gridItems.length)));
    }

    return Container(
      width: 380,
      color: bg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(height: 3.5, color: sage),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header
                Row(
                  children: [
                    Image.asset(
                      'assets/brand/duwu_boat_light.png',
                      width: 34,
                      fit: BoxFit.contain,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _scopeKey == 'all'
                                ? '渡物 · 个人器物志'
                                : '渡物 · $_scopeTitle志',
                            style: const TextStyle(
                              fontSize: 16.5,
                              fontWeight: FontWeight.w700,
                              color: ink,
                              letterSpacing: -0.2,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'DUWU COLLECTION · $_ymLabel',
                            style: const TextStyle(fontSize: 9.5, color: mute),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: sageBg,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '${items.length} 件',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: sage,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Summary bar
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  decoration: BoxDecoration(
                    color: card,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: line, width: 0.8),
                  ),
                  child: IntrinsicHeight(
                    child: Row(
                      children: [
                        _paperStatCell(
                          _hidePrice ? '收纳件数' : '藏品总值',
                          _hidePrice
                              ? '${items.length} 件'
                              : formatMoney(totalVal),
                          ink,
                          mute,
                        ),
                        const VerticalDivider(
                          color: line,
                          width: 1,
                          thickness: 0.8,
                        ),
                        _paperStatCell(
                          _hidePrice ? '累计陪伴' : '合计日均',
                          _hidePrice
                              ? '$totalDays 天'
                              : '${formatMoney(totalDaily, decimals: 1)}/天',
                          ink,
                          mute,
                        ),
                        const VerticalDivider(
                          color: line,
                          width: 1,
                          thickness: 0.8,
                        ),
                        _paperStatCell('最长陪伴', '$maxDays 天', ink, mute),
                      ],
                    ),
                  ),
                ),

                // Featured Hero Card
                if (hero != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: card,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: line, width: 0.8),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 92,
                          height: 92,
                          decoration: BoxDecoration(
                            color: stage,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          padding: const EdgeInsets.all(4),
                          child: ProductPhotoStage(
                            imageUrl: hero.imageUrl,
                            category: hero.category,
                            serverBaseUrl: widget.vm.serverConfig.baseUrl,
                            fit: BoxFit.contain,
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: sageBg,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: const Text(
                                  '最长陪伴 · 长期主义',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w600,
                                    color: sage,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                hero.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: ink,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                '${hero.room} · ${hero.container}  |  ${hero.purchaseDate}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 10,
                                  color: sub,
                                ),
                              ),
                              const SizedBox(height: 8),
                              if (_hidePrice)
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    '已陪伴 ${hero.heldDays()} 天',
                                    maxLines: 1,
                                    softWrap: false,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: sage,
                                      fontFeatures: [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                )
                              else
                                _posterMetricPair(
                                  spacing: 8,
                                  crossAxisAlignment: WrapCrossAlignment.end,
                                  primary: Text.rich(
                                    TextSpan(
                                      children: [
                                        TextSpan(
                                          text: formatMoney(
                                            hero.dailyCost(),
                                            decimals: 2,
                                          ),
                                          style: const TextStyle(
                                            fontSize: 15.5,
                                            fontWeight: FontWeight.w700,
                                            color: sage,
                                            fontFeatures: [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                        const TextSpan(
                                          text: '/天',
                                          style: TextStyle(
                                            fontSize: 10,
                                            color: sub,
                                          ),
                                        ),
                                      ],
                                    ),
                                    maxLines: 1,
                                    softWrap: false,
                                  ),
                                  secondary: Text(
                                    '陪伴 ${hero.heldDays()} 天',
                                    maxLines: 1,
                                    softWrap: false,
                                    style: const TextStyle(
                                      fontSize: 10,
                                      color: sub,
                                      fontFeatures: [
                                        FontFeature.tabularFigures(),
                                      ],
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

                // 2-Column Grid
                const SizedBox(height: 12),
                for (var r = 0; r < rows.length; r++) ...[
                  if (r > 0) const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: _paperGridCard(rows[r][0])),
                      const SizedBox(width: 10),
                      if (rows[r].length > 1)
                        Expanded(child: _paperGridCard(rows[r][1]))
                      else
                        const Expanded(child: SizedBox.shrink()),
                    ],
                  ),
                ],

                // Footer
                const SizedBox(height: 18),
                const Divider(color: line, height: 1, thickness: 0.8),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Image.asset(
                      'assets/brand/duwu_boat_light.png',
                      width: 26,
                      fit: BoxFit.contain,
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '一舟载物，相伴渡过光阴',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: ink,
                            ),
                          ),
                          SizedBox(height: 1),
                          Text(
                            '由 渡物 Duwu 生成 · 全按天零维护个人器物志',
                            style: TextStyle(fontSize: 9.5, color: mute),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Keeps a metric pair on one row when space permits, wraps the secondary
  /// item onto the next line before shrinking text, and scales down a single
  /// item only when it alone exceeds the available width.
  Widget _posterMetricPair({
    required Widget primary,
    required Widget secondary,
    double spacing = 6,
    double runSpacing = 2,
    WrapCrossAlignment crossAxisAlignment = WrapCrossAlignment.center,
  }) {
    return SizedBox(
      width: double.infinity,
      child: Wrap(
        spacing: spacing,
        runSpacing: runSpacing,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: crossAxisAlignment,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: primary,
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: secondary,
          ),
        ],
      ),
    );
  }

  Widget _paperStatCell(String label, String value, Color ink, Color mute) {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: TextStyle(fontSize: 9.5, color: mute)),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: ink,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _paperGridCard(AssetItem it) {
    const card = Color(0xFFFFFFFD);
    const stage = Color(0xFFF3F2EE);
    const ink = Color(0xFF1A1A18);
    const mute = Color(0xFF9E9B94);
    const sub = Color(0xFF6E6C66);
    const line = Color(0xFFE5E0D5);
    const sage = Color(0xFF5B8275);
    final badge = it.channel.isNotEmpty ? it.channel : it.category;

    return Container(
      decoration: BoxDecoration(
        color: card,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: line, width: 0.8),
      ),
      padding: const EdgeInsets.all(9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Stack(
            children: [
              AspectRatio(
                aspectRatio: 1.08,
                child: Container(
                  decoration: BoxDecoration(
                    color: stage,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  padding: const EdgeInsets.all(4),
                  child: ProductPhotoStage(
                    imageUrl: it.imageUrl,
                    category: it.category,
                    serverBaseUrl: widget.vm.serverConfig.baseUrl,
                    fit: BoxFit.contain,
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
              Positioned(
                top: 6,
                left: 6,
                right: 6,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.9),
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      badge,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 9, color: sub),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            it.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: ink,
            ),
          ),
          const SizedBox(height: 3),
          Row(
            children: [
              Flexible(
                child: Text(
                  it.room,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 9.5, color: mute),
                ),
              ),
              Text(
                ' · 陪伴 ${it.heldDays()} 天',
                maxLines: 1,
                softWrap: false,
                style: const TextStyle(
                  fontSize: 9.5,
                  color: mute,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          if (!_hidePrice) ...[
            const SizedBox(height: 8),
            const Divider(color: line, height: 1, thickness: 0.6),
            const SizedBox(height: 6),
            _posterMetricPair(
              primary: Text(
                formatMoney(it.totalInvested),
                maxLines: 1,
                softWrap: false,
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: ink,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              secondary: Text(
                '${formatMoney(it.dailyCost(), decimals: 2)}/天',
                maxLines: 1,
                softWrap: false,
                style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: sage,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ===========================================================================
  // STYLE B · 墨黑极客陈列长图
  // ===========================================================================
  Widget _buildStyleBObsidianArchive(List<AssetItem> items) {
    const bg = Color(0xFF101113);
    const card = Color(0xFF1A1B1E);
    const border = Color(0xFF2E3036);
    const ink = Color(0xFFF3F0EA);
    const sub = Color(0xFF9A9A96);
    const mute = Color(0xFF68696E);
    const gold = Color(0xFFD6AE66);
    const sage = Color(0xFF80B0A2);
    const stage = Color(0xFFF0EFEB);

    final totalVal = items.fold(0.0, (s, i) => s + i.totalInvested);
    final totalDaily = items.fold(0.0, (s, i) => s + i.dailyCost());
    final maxDays = items.fold(
      0,
      (m, i) => i.heldDays() > m ? i.heldDays() : m,
    );

    return Container(
      width: 380,
      color: bg,
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Image.asset(
                'assets/brand/duwu_boat_dark.png',
                width: 34,
                fit: BoxFit.contain,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _scopeKey == 'all'
                          ? '渡物 · ARCHIVE'
                          : '渡物 · $_scopeTitle ARCHIVE',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'PERSONAL BELONGINGS INDEX / $_ymLabel',
                      style: const TextStyle(fontSize: 9, color: mute),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Stat capsule
          Container(
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(
              color: card,
              borderRadius: BorderRadius.circular(13),
              border: Border.all(color: border, width: 0.8),
            ),
            child: IntrinsicHeight(
              child: Row(
                children: [
                  _darkStatCell('ITEMS', '${items.length} 件', ink, mute),
                  const VerticalDivider(
                    color: border,
                    width: 1,
                    thickness: 0.8,
                  ),
                  _darkStatCell(
                    _hidePrice ? 'LONGEST' : 'TOTAL VALUE',
                    _hidePrice ? '$maxDays 天' : formatMoney(totalVal),
                    gold,
                    mute,
                  ),
                  const VerticalDivider(
                    color: border,
                    width: 1,
                    thickness: 0.8,
                  ),
                  _darkStatCell(
                    _hidePrice ? 'MODE' : 'DAILY COST',
                    _hidePrice
                        ? '隐私模式'
                        : '${formatMoney(totalDaily, decimals: 1)}/天',
                    ink,
                    mute,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const SizedBox(height: 9),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: card,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: border, width: 0.8),
              ),
              child: Row(
                children: [
                  Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      color: stage,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    padding: const EdgeInsets.all(3),
                    child: ProductPhotoStage(
                      imageUrl: items[i].imageUrl,
                      category: items[i].category,
                      serverBaseUrl: widget.vm.serverConfig.baseUrl,
                      fit: BoxFit.contain,
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 5,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              (i + 1).toString().padLeft(2, '0'),
                              style: const TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w600,
                                color: mute,
                              ),
                            ),
                            _darkBadge(
                              items[i].category,
                              const Color(0xFF2A2C32),
                              sub,
                            ),
                            if (items[i].channel.isNotEmpty)
                              _darkBadge(
                                items[i].channel,
                                const Color(0xFF253530),
                                sage,
                              ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          items[i].name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: ink,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                '${items[i].room} · ${items[i].container}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 10,
                                  color: sub,
                                ),
                              ),
                            ),
                            Text(
                              '  ·  陪伴 ${items[i].heldDays()} 天',
                              maxLines: 1,
                              softWrap: false,
                              style: const TextStyle(
                                fontSize: 10,
                                color: sub,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                        if (!_hidePrice) ...[
                          const SizedBox(height: 5),
                          _posterMetricPair(
                            primary: Text(
                              formatMoney(items[i].totalInvested),
                              maxLines: 1,
                              softWrap: false,
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: ink,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                            secondary: Text(
                              '日均 ${formatMoney(items[i].dailyCost(), decimals: 2)}',
                              maxLines: 1,
                              softWrap: false,
                              style: const TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: sage,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 18),
          const Divider(color: border, height: 1, thickness: 0.8),
          const SizedBox(height: 12),
          Row(
            children: [
              Image.asset(
                'assets/brand/duwu_boat_dark.png',
                width: 24,
                fit: BoxFit.contain,
              ),
              const SizedBox(width: 8),
              const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '渡物 Duwu · 器物档案',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: ink,
                    ),
                  ),
                  Text(
                    '一舟载物，相伴渡过光阴',
                    style: TextStyle(fontSize: 9.5, color: mute),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _darkStatCell(String label, String value, Color valColor, Color mute) {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: TextStyle(fontSize: 8.5, color: mute)),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: valColor,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _darkBadge(String text, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 9, color: fg),
      ),
    );
  }

  // ===========================================================================
  // STYLE C · 手账贴纸收藏墙（点阵手账纸 + 错落倾角）
  // ===========================================================================
  Widget _buildStyleCStickerWall(List<AssetItem> items) {
    const bg = Color(0xFFF6F3EC);
    const ink = Color(0xFF22211E);
    const sub = Color(0xFF706C64);
    const line = Color(0xFFE0DBD0);

    final rows = <List<AssetItem>>[];
    for (var i = 0; i < items.length; i += 2) {
      rows.add(items.sublist(i, math.min(i + 2, items.length)));
    }
    const tilts = [-0.04, 0.045, 0.035, -0.035, -0.025, 0.04];

    return Container(
      width: 380,
      color: bg,
      child: CustomPaint(
        painter: _DotGridPainter(),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 26, 20, 24),
          child: Column(
            children: [
              Image.asset(
                'assets/brand/duwu_boat_light.png',
                width: 36,
                fit: BoxFit.contain,
              ),
              const SizedBox(height: 8),
              Text(
                _scopeKey == 'all' ? '我的渡物手账墙' : '$_scopeTitle · 渡物手账墙',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: ink,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '${items.length} 件心爱之物 · ${_hidePrice ? "无价签模式" : "器物陪伴志"} · $_ymLabel',
                style: const TextStyle(fontSize: 10.5, color: sub),
              ),
              const SizedBox(height: 18),

              for (var r = 0; r < rows.length; r++) ...[
                if (r > 0) const SizedBox(height: 14),
                if (rows[r].length == 1)
                  Center(
                    child: SizedBox(
                      width: 165,
                      child: _stickerWallTile(
                        rows[r][0],
                        tilts[(r * 2) % tilts.length],
                        ink,
                        line,
                      ),
                    ),
                  )
                else
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _stickerWallTile(
                          rows[r][0],
                          tilts[(r * 2) % tilts.length],
                          ink,
                          line,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 14),
                          child: _stickerWallTile(
                            rows[r][1],
                            tilts[(r * 2 + 1) % tilts.length],
                            ink,
                            line,
                          ),
                        ),
                      ),
                    ],
                  ),
              ],

              const SizedBox(height: 22),
              const Text(
                '一舟载物，相伴渡过光阴 · 渡物 Duwu',
                style: TextStyle(fontSize: 10, color: sub),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _stickerWallTile(AssetItem it, double tiltRad, Color ink, Color line) {
    final metric = _hidePrice
        ? '${it.heldDays()}天'
        : formatMoney(it.totalInvested);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Transform.rotate(
          angle: tiltRad,
          child: Container(
            width: 144,
            height: 144,
            decoration: BoxDecoration(
              color: const Color(0xFFF3F3F1),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: Colors.white, width: 3.5),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF1E1C18).withValues(alpha: 0.10),
                  blurRadius: 12,
                  offset: const Offset(0, 5),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: ProductPhotoStage(
                imageUrl: it.imageUrl,
                category: it.category,
                serverBaseUrl: widget.vm.serverConfig.baseUrl,
                fit: BoxFit.contain,
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
          decoration: BoxDecoration(
            color: const Color(0xFFFFFFFD).withValues(alpha: 0.94),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: line, width: 0.7),
          ),
          child: Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 5,
            runSpacing: 1,
            children: [
              Text(
                it.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: ink,
                ),
              ),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  metric,
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: ink,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ===========================================================================
  // STYLE D · 年度渡物总结长图
  // ===========================================================================
  Widget _buildStyleDAnnualReport() {
    const bg = Color(0xFFF5F2EB);
    const card = Color(0xFFFFFFFD);
    const ink = Color(0xFF1B1A17);
    const ink2 = Color(0xFF5A554E);
    const ink3 = Color(0xFF8C867C);
    const line = Color(0xFFE5E0D5);
    const sage = Color(0xFF3D6B59);

    final prefix = '$_reportYear-';
    final yearBought = widget.vm.allItems
        .where((i) => i.purchaseDate.trim().startsWith(prefix))
        .toList();
    if (_hidePrice) {
      // Order representative items by purchase date when hiding prices.
      yearBought.sort((a, b) {
        final byDate = b.purchaseDate.compareTo(a.purchaseDate);
        if (byDate != 0) return byDate;
        final byName = a.name.compareTo(b.name);
        if (byName != 0) return byName;
        return a.id.compareTo(b.id);
      });
    } else {
      yearBought.sort((a, b) {
        final byInvested = b.totalInvested.compareTo(a.totalInvested);
        if (byInvested != 0) return byInvested;
        final byDate = b.purchaseDate.compareTo(a.purchaseDate);
        if (byDate != 0) return byDate;
        return a.id.compareTo(b.id);
      });
    }
    final yearRetired = widget.vm.allItems
        .where(
          (i) =>
              i.status == ItemStatus.retired &&
              i.retiredDate.trim().startsWith(prefix),
        )
        .toList();

    final boughtSpend = yearBought.fold(0.0, (s, i) => s + i.totalInvested);
    final retiredRecover = yearRetired.fold(0.0, (s, i) => s + i.recovered);

    final activeSortedDays = List<AssetItem>.from(widget.vm.inUseItems)
      ..sort((a, b) {
        final byDays = b.heldDays().compareTo(a.heldDays());
        if (byDays != 0) return byDays;
        final byDate = a.purchaseDate.compareTo(b.purchaseDate);
        if (byDate != 0) return byDate;
        return a.id.compareTo(b.id);
      });

    final longest = activeSortedDays.isNotEmpty ? activeSortedDays.first : null;
    // Do not compute or show the price-selected cheapest-daily card when hiding prices.
    AssetItem? cheapest;
    if (!_hidePrice && widget.vm.inUseItems.isNotEmpty) {
      final activeSortedDaily = List<AssetItem>.from(widget.vm.inUseItems)
        ..sort((a, b) {
          final byDaily = a.dailyCost().compareTo(b.dailyCost());
          if (byDaily != 0) return byDaily;
          final byDays = b.heldDays().compareTo(a.heldDays());
          if (byDays != 0) return byDays;
          return a.id.compareTo(b.id);
        });
      if (activeSortedDaily.first.id != longest?.id) {
        cheapest = activeSortedDaily.first;
      }
    }

    final hasYearPurchases = yearBought.isNotEmpty;
    final catSource = hasYearPurchases ? yearBought : widget.vm.inUseItems;
    final catMap = <String, double>{};
    for (final it in catSource) {
      final cat = it.category.trim().isEmpty ? '未分类' : it.category.trim();
      final weight = _hidePrice ? 1.0 : it.totalInvested;
      catMap[cat] = (catMap[cat] ?? 0) + weight;
    }
    final cats = catMap.entries.toList()
      ..sort((a, b) {
        final byWeight = b.value.compareTo(a.value);
        if (byWeight != 0) return byWeight;
        return a.key.compareTo(b.key);
      });
    final catTotal = cats.fold(0.0, (s, e) => s + e.value);

    // Include the tail so a five-row poster still accounts for every category.
    final shownCategories = cats.length <= 5
        ? cats
        : [
            ...cats.take(4),
            MapEntry(
              '其余 ${cats.length - 4} 类',
              cats.skip(4).fold(0.0, (s, e) => s + e.value),
            ),
          ];

    final showcase = yearBought.take(6).toList();

    return Container(
      width: 380,
      color: bg,
      padding: const EdgeInsets.fromLTRB(22, 26, 22, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'DUWU ANNUAL REPORT',
                style: TextStyle(
                  fontSize: 10,
                  letterSpacing: 1.6,
                  fontWeight: FontWeight.w600,
                  color: ink3,
                ),
              ),
              Text('渡物 · Duwu', style: TextStyle(fontSize: 11, color: ink2)),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            '$_reportYear · 渡物年鉴',
            style: const TextStyle(
              fontSize: 25,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.6,
              color: ink,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            hasYearPurchases
                ? '这一年，添了 ${yearBought.length} 件物品，分属 ${cats.length} 个品类。'
                : '这一年，没有新添物品。',
            style: TextStyle(fontSize: 12, color: ink3),
          ),
          const SizedBox(height: 18),

          // Annual KPI Grid
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: card,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: line, width: 0.8),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _annualKpi(
                        '本年购入',
                        '${yearBought.length} 件',
                        _hidePrice
                            ? '${yearBought.length} 件'
                            : formatMoney(boughtSpend),
                        ink,
                        ink3,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Container(width: 0.7, height: 42, color: line),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _annualKpi(
                        _hidePrice ? '本年退役' : '本年回血',
                        '${yearRetired.length} 件',
                        _hidePrice
                            ? '${yearRetired.length} 件'
                            : formatMoney(retiredRecover),
                        sage,
                        ink3,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(height: 0.7, color: line),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: _annualKpi(
                        _hidePrice ? '当前在役' : '当前在役日均',
                        '${widget.vm.inUseItems.length} 件在役',
                        _hidePrice
                            ? '${widget.vm.inUseItems.length} 件'
                            : '${formatMoney(widget.vm.totalDailyCost, decimals: 1)}/天',
                        ink,
                        ink3,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Container(width: 0.7, height: 42, color: line),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _annualKpi(
                        _hidePrice ? '累计放弃心愿' : '心愿累计省下',
                        '放弃 ${widget.vm.resistedCount} 件',
                        _hidePrice
                            ? '${widget.vm.resistedCount} 件'
                            : formatMoney(widget.vm.savedAmount),
                        sage,
                        ink3,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          if (longest != null || cheapest != null) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                if (longest != null)
                  Expanded(
                    child: _annualHighlightCard(
                      label: '最长情老伙计',
                      item: longest,
                      metric: '已陪伴 ${longest.heldDays()} 天',
                      card: card,
                      line: line,
                      ink: ink,
                      ink3: ink3,
                    ),
                  ),
                if (longest != null && cheapest != null)
                  const SizedBox(width: 10),
                if (cheapest != null)
                  Expanded(
                    child: _annualHighlightCard(
                      label: '日均成本最低',
                      item: cheapest,
                      metric:
                          '${formatMoney(cheapest.dailyCost(), decimals: 2)}/天',
                      card: card,
                      line: line,
                      ink: ink,
                      ink3: ink3,
                    ),
                  ),
              ],
            ),
          ],

          if (cats.isNotEmpty && catTotal > 0) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: card,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: line, width: 0.8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    hasYearPurchases
                        ? (_hidePrice
                              ? '$_reportYear 购入品类分布（按件数）'
                              : '$_reportYear 购入品类分布')
                        : (_hidePrice ? '当前在役品类（按件数）' : '当前在役品类（按投入）'),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: ink,
                    ),
                  ),
                  if (!hasYearPurchases) ...[
                    const SizedBox(height: 3),
                    Text(
                      '$_reportYear 年没有新购物品，以下汇总目前的在役物品。',
                      style: const TextStyle(fontSize: 10.5, color: ink3),
                    ),
                  ],
                  const SizedBox(height: 10),
                  for (final e in shownCategories) ...[
                    Row(
                      children: [
                        SizedBox(
                          width: 72,
                          child: Text(
                            e.key,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            softWrap: false,
                            style: const TextStyle(fontSize: 11.5, color: ink2),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: (e.value / catTotal).clamp(0.0, 1.0),
                              minHeight: 7,
                              backgroundColor: const Color(0xFFEDEAE2),
                              valueColor: const AlwaysStoppedAnimation(ink),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            minWidth: _hidePrice ? 42 : 34,
                            maxWidth: _hidePrice ? 72 : 48,
                          ),
                          child: Align(
                            alignment: Alignment.centerRight,
                            widthFactor: 1,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerRight,
                              child: Text(
                                _hidePrice
                                    ? '${e.value.round()} 件'
                                    : '${(e.value / catTotal * 100).round()}%',
                                maxLines: 1,
                                softWrap: false,
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: ink3,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                  ],
                ],
              ),
            ),
          ],

          if (showcase.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              _hidePrice ? '本年新物 · 最近购入' : '本年新物 · 按投入排序',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: ink,
              ),
            ),
            const SizedBox(height: 8),
            GridView.builder(
              padding: EdgeInsets.zero,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                childAspectRatio: 0.86,
              ),
              itemCount: showcase.length,
              itemBuilder: (_, i) {
                final it = showcase[i];
                return Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: card,
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(color: line, width: 0.7),
                  ),
                  child: Column(
                    children: [
                      Expanded(
                        child: ProductPhotoStage(
                          imageUrl: it.imageUrl,
                          category: it.category,
                          serverBaseUrl: widget.vm.serverConfig.baseUrl,
                          fit: BoxFit.contain,
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        it.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w500,
                          color: ink,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ],

          const SizedBox(height: 18),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '渡物 · Duwu',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: ink2,
                ),
              ),
              Text(
                '生成于 $_ymLabel',
                style: TextStyle(fontSize: 10.5, color: ink3),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _annualKpi(
    String title,
    String sub,
    String value,
    Color valColor,
    Color subColor,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: TextStyle(fontSize: 11, color: subColor)),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            maxLines: 1,
            softWrap: false,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: valColor,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
        if (!_hidePrice) ...[
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              sub,
              maxLines: 1,
              softWrap: false,
              style: TextStyle(fontSize: 10.5, color: subColor),
            ),
          ),
        ],
      ],
    );
  }

  Widget _annualHighlightCard({
    required String label,
    required AssetItem item,
    required String metric,
    required Color card,
    required Color line,
    required Color ink,
    required Color ink3,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: line, width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontSize: 10.5, color: ink3)),
          const SizedBox(height: 6),
          Text(
            item.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: ink,
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              metric,
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                fontSize: 11.5,
                color: ink3,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DotGridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = const Color(0xFFE0DBD0);
    const step = 15.0;
    for (var x = 14.0; x < size.width - 6; x += step) {
      for (var y = 14.0; y < size.height - 6; y += step) {
        canvas.drawCircle(Offset(x, y), 0.75, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
