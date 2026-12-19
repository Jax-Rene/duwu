import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../../data/services/share_service.dart';
import '../../../domain/models/item.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../app_view_model.dart';

enum SharePosterStyle { paperGrid, obsidianArchive, stickerWall }

enum SharePosterSort { longestDays, priceDesc, newest }

class SharePosterPage extends StatefulWidget {
  const SharePosterPage({
    super.key,
    required this.vm,
    this.initialRoom,
  });

  final AppViewModel vm;
  final String? initialRoom;

  @override
  State<SharePosterPage> createState() => _SharePosterPageState();
}

class _SharePosterPageState extends State<SharePosterPage> {
  final _posterKey = GlobalKey();
  final _shareService = NativeShareService();

  SharePosterStyle _style = SharePosterStyle.paperGrid;
  SharePosterSort _sort = SharePosterSort.longestDays;

  /// Scope key format: `all`, `room:<name>`, or `cat:<name>`
  late String _scopeKey;
  late bool _hidePrice;
  bool _showHeroCard = true;
  bool _exporting = false;

  @override
  void initState() {
    super.initState();
    _scopeKey = (widget.initialRoom != null && widget.initialRoom!.isNotEmpty)
        ? 'room:${widget.initialRoom}'
        : 'all';
    _hidePrice = widget.vm.privacyMode;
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

    list.sort((a, b) {
      switch (_sort) {
        case SharePosterSort.longestDays:
          return b.heldDays().compareTo(a.heldDays());
        case SharePosterSort.priceDesc:
          return b.totalInvested.compareTo(a.totalInvested);
        case SharePosterSort.newest:
          return b.purchaseDate.compareTo(a.purchaseDate);
      }
    });
    return list;
  }

  Future<Uint8List?> _capturePosterPng() async {
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return null;
    final ctx = _posterKey.currentContext;
    if (ctx == null) return null;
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
    if (_exporting || _filteredItems.isEmpty) return;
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
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('高清长图已保存到 $loc')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('保存失败：$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _shareSystem() async {
    if (_exporting || _filteredItems.isEmpty) return;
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
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('调起分享失败：$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    final items = _filteredItems;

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
          _buildControlPanel(c),
          Expanded(
            child: items.isEmpty
                ? Center(
                    child: Text(
                      '当前筛选下暂无物品可生成长图',
                      style: TextStyle(fontSize: 13.5, color: c.inkTertiary),
                    ),
                  )
                : SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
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
                                color: Colors.black.withValues(alpha: c.isDark ? 0.35 : 0.08),
                                blurRadius: 24,
                                offset: const Offset(0, 8),
                              ),
                            ],
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(18),
                            child: RepaintBoundary(
                              key: _posterKey,
                              child: _buildPoster(items),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
          ),
          _buildBottomActions(c, items.isEmpty),
        ],
      ),
    );
  }

  Widget _buildControlPanel(DuwuColors c) {
    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(bottom: BorderSide(color: c.hairline, width: 0.6)),
      ),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. Style 3-way segmented selector
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: c.surfaceSubtle,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                _styleTab(c, SharePosterStyle.paperGrid, '暖白画册'),
                _styleTab(c, SharePosterStyle.obsidianArchive, '墨黑档案'),
                _styleTab(c, SharePosterStyle.stickerWall, '手账贴纸墙'),
              ],
            ),
          ),
          const SizedBox(height: 10),

          // 2. Scope filter chips (All / Rooms / Categories)
          SizedBox(
            height: 30,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                _scopeChip(c, 'all', '全部在用'),
                for (final r in _rooms) _scopeChip(c, 'room:$r', r),
                for (final cat in _categories) _scopeChip(c, 'cat:$cat', '#$cat'),
              ],
            ),
          ),
          const SizedBox(height: 10),

          // 3. Compact toggles row (Privacy hide price + Hero toggle + Sort)
          Row(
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
              if (_style == SharePosterStyle.paperGrid) ...[
                const SizedBox(width: 8),
                _miniSwitchPill(
                  c,
                  label: '老伙计大卡',
                  icon: Icons.auto_awesome_mosaic_outlined,
                  active: _showHeroCard,
                  onTap: () => setState(() => _showHeroCard = !_showHeroCard),
                ),
              ],
              const Spacer(),
              GestureDetector(
                onTap: () {
                  setState(() {
                    _sort = switch (_sort) {
                      SharePosterSort.longestDays => SharePosterSort.priceDesc,
                      SharePosterSort.priceDesc => SharePosterSort.newest,
                      SharePosterSort.newest => SharePosterSort.longestDays,
                    };
                  });
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: c.surfaceSubtle,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.swap_vert_rounded, size: 14, color: c.inkSecondary),
                      const SizedBox(width: 4),
                      Text(
                        switch (_sort) {
                          SharePosterSort.longestDays => '陪伴最久',
                          SharePosterSort.priceDesc => '价值最高',
                          SharePosterSort.newest => '最新购入',
                        },
                        style: TextStyle(fontSize: 11.5, color: c.inkSecondary),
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
      child: GestureDetector(
        onTap: () {
          setState(() {
            _style = style;
            if (style == SharePosterStyle.stickerWall) {
              _hidePrice = true;
            }
          });
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(vertical: 7),
          decoration: BoxDecoration(
            color: active ? c.surface : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
            boxShadow: active
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: c.isDark ? 0.25 : 0.05),
                      blurRadius: 6,
                      offset: const Offset(0, 1),
                    ),
                  ]
                : null,
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: active ? FontWeight.w600 : FontWeight.w400,
              color: active ? c.ink : c.inkSecondary,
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
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: active ? c.sage.withValues(alpha: 0.14) : c.surfaceSubtle,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: active ? c.sage.withValues(alpha: 0.35) : Colors.transparent,
            width: 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 13.5, color: active ? c.sage : c.inkTertiary),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                color: active ? c.sage : c.inkSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomActions(DuwuColors c, bool disabled) {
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
      child: Row(
        children: [
          Expanded(
            child: SizedBox(
              height: 46,
              child: FilledButton.tonalIcon(
                style: FilledButton.styleFrom(
                  backgroundColor: c.surfaceSubtle,
                  foregroundColor: c.ink,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(13),
                  ),
                ),
                onPressed: (disabled || _exporting) ? null : _saveToGallery,
                icon: const Icon(Icons.download_rounded, size: 18),
                label: Text(
                  _exporting ? '生成中...' : '保存到相册',
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: SizedBox(
              height: 46,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: c.actionBg,
                  foregroundColor: c.actionFg,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(13),
                  ),
                ),
                onPressed: (disabled || _exporting) ? null : _shareSystem,
                icon: const Icon(Icons.ios_share_rounded, size: 17),
                label: Text(
                  _exporting ? '生成中...' : '立即分享长图',
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ),
        ],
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
    final maxDays =
        items.fold(0, (m, i) => i.heldDays() > m ? i.heldDays() : m);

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
                          _hidePrice ? '${items.length} 件' : formatMoney(totalVal),
                          ink,
                          mute,
                        ),
                        const VerticalDivider(color: line, width: 1, thickness: 0.8),
                        _paperStatCell(
                          _hidePrice ? '累计陪伴' : '合计日均',
                          _hidePrice
                              ? '$totalDays 天'
                              : '${formatMoney(totalDaily, decimals: 1)}/天',
                          ink,
                          mute,
                        ),
                        const VerticalDivider(color: line, width: 1, thickness: 0.8),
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
                                style: const TextStyle(fontSize: 10, color: sub),
                              ),
                              const SizedBox(height: 8),
                              if (_hidePrice)
                                Text(
                                  '已陪伴 ${hero.heldDays()} 天',
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: sage,
                                  ),
                                )
                              else
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.baseline,
                                  textBaseline: TextBaseline.alphabetic,
                                  children: [
                                    Text(
                                      formatMoney(hero.dailyCost(), decimals: 2),
                                      style: const TextStyle(
                                        fontSize: 15.5,
                                        fontWeight: FontWeight.w700,
                                        color: sage,
                                      ),
                                    ),
                                    Text(
                                      '/天 · 陪伴 ${hero.heldDays()} 天',
                                      style: const TextStyle(
                                        fontSize: 10,
                                        color: sub,
                                      ),
                                    ),
                                  ],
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

  Widget _paperStatCell(String label, String value, Color ink, Color mute) {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: TextStyle(fontSize: 9.5, color: mute)),
            const SizedBox(height: 4),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: ink,
                fontFeatures: const [FontFeature.tabularFigures()],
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
                    serverBaseUrl: widget.vm.serverConfig.baseUrl,
                    fit: BoxFit.contain,
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
              Positioned(
                top: 6,
                left: 6,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.9),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    badge,
                    style: const TextStyle(fontSize: 9, color: sub),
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
          Text(
            '${it.room} · 陪伴 ${it.heldDays()} 天',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 9.5, color: mute),
          ),
          if (!_hidePrice) ...[
            const SizedBox(height: 8),
            const Divider(color: line, height: 1, thickness: 0.6),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  formatMoney(it.totalInvested),
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: ink,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                Text(
                  '${formatMoney(it.dailyCost(), decimals: 2)}/天',
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: sage,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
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
    final maxDays =
        items.fold(0, (m, i) => i.heldDays() > m ? i.heldDays() : m);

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
                  const VerticalDivider(color: border, width: 1, thickness: 0.8),
                  _darkStatCell(
                    _hidePrice ? 'LONGEST' : 'TOTAL VALUE',
                    _hidePrice ? '$maxDays 天' : formatMoney(totalVal),
                    gold,
                    mute,
                  ),
                  const VerticalDivider(color: border, width: 1, thickness: 0.8),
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
                        Row(
                          children: [
                            Text(
                              (i + 1).toString().padLeft(2, '0'),
                              style: const TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w600,
                                color: mute,
                              ),
                            ),
                            const SizedBox(width: 6),
                            _darkBadge(items[i].category, const Color(0xFF2A2C32), sub),
                            if (items[i].channel.isNotEmpty) ...[
                              const SizedBox(width: 5),
                              _darkBadge(items[i].channel, const Color(0xFF253530), sage),
                            ],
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
                        Text(
                          '${items[i].room} · ${items[i].container}  ·  陪伴 ${items[i].heldDays()} 天',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 10, color: sub),
                        ),
                        if (!_hidePrice) ...[
                          const SizedBox(height: 5),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                formatMoney(items[i].totalInvested),
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: ink,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                              Text(
                                '日均 ${formatMoney(items[i].dailyCost(), decimals: 2)}',
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  color: sage,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                            ],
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
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: valColor,
                fontFeatures: const [FontFeature.tabularFigures()],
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
      child: Text(text, style: TextStyle(fontSize: 9, color: fg)),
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
                _scopeKey == 'all'
                    ? '我的渡物手账墙'
                    : '$_scopeTitle · 渡物手账墙',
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

  Widget _stickerWallTile(
    AssetItem it,
    double tiltRad,
    Color ink,
    Color line,
  ) {
    final label = _hidePrice
        ? '${it.name} · ${it.heldDays()}天'
        : '${it.name} · ${formatMoney(it.totalInvested)}';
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
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: ink,
            ),
          ),
        ),
      ],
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
