import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../domain/models/wish.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../app_view_model.dart';
import '../items/add_item_sheet.dart';
import '../settings/settings_page.dart';

final _reUrl = RegExp(r'https?://[^\s\u4e00-\u9fff「」【】<>"]+');

String? _extractUrlFromReason(String reason) {
  final m = _reUrl.firstMatch(reason);
  if (m == null) return null;
  return m.group(0)?.replaceAll(RegExp(r'[.,;!?)\]}]+$'), '');
}

String _displayReasonWithoutUrl(String reason) {
  return reason
      .replaceAll(_reUrl, '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

String? _detectEcommercePlatform(String raw) {
  final lower = raw.toLowerCase();
  if (lower.contains('闲鱼') || lower.contains('goofish') || lower.contains('2.taobao')) {
    return '闲鱼';
  }
  if (lower.contains('转转') || lower.contains('zhuanzhuan')) {
    return '转转';
  }
  if (lower.contains('抖音') || lower.contains('douyin') || lower.contains('iesdouyin')) {
    return '抖音';
  }
  if (lower.contains('京东') || lower.contains('jd.com') || lower.contains('3.cn')) {
    return '京东';
  }
  if (lower.contains('淘宝') ||
      lower.contains('天猫') ||
      lower.contains('taobao') ||
      lower.contains('tmall') ||
      lower.contains('tb.cn')) {
    return '淘宝';
  }
  if (lower.contains('拼多多') || lower.contains('yangkeduo') || lower.contains('pinduoduo')) {
    return '拼多多';
  }
  if (_reUrl.hasMatch(raw)) {
    return '电商';
  }
  return null;
}

class WishPage extends StatefulWidget {
  const WishPage({super.key, required this.vm});

  final AppViewModel vm;

  @override
  State<WishPage> createState() => _WishPageState();
}

class _WishPageState extends State<WishPage> {
  bool _showArchive = false;

  AppViewModel get vm => widget.vm;

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    return ListenableBuilder(
      listenable: vm,
      builder: (context, _) {
        final list = vm.wishes;
        final archived = vm.archivedWishes;
        return CustomScrollView(
          physics: const BouncingScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('心愿',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.4,
                            color: c.ink,
                          )),
                      const SizedBox(height: 10),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('理性放弃 ${vm.resistedCount} 件，已省下',
                              style: TextStyle(fontSize: 12.5, color: c.inkTertiary)),
                          Text(
                            formatMoney(vm.savedAmount, privacy: vm.privacyMode),
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: c.sage,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (list.isEmpty && archived.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Text('心愿单为空，点击右下角添加或粘贴商品链接',
                      style: TextStyle(fontSize: 13.5, color: c.inkTertiary)),
                ),
              )
            else ...[
              if (list.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 24, 20, 16),
                    child: Center(
                      child: Text('当前没有等待冷静的心愿',
                          style: TextStyle(fontSize: 13.5, color: c.inkTertiary)),
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                  sliver: SliverList.separated(
                    itemCount: list.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (context, idx) => _wishCard(context, list[idx]),
                  ),
                ),
              if (archived.isNotEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 108),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () => setState(() => _showArchive = !_showArchive),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Row(
                              children: [
                                Text(
                                  '历史心愿归档（${archived.length}）',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w500,
                                    color: c.inkTertiary,
                                  ),
                                ),
                                const Spacer(),
                                Icon(
                                  _showArchive
                                      ? Icons.keyboard_arrow_up_rounded
                                      : Icons.keyboard_arrow_down_rounded,
                                  size: 18,
                                  color: c.inkTertiary,
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (_showArchive) ...[
                          const SizedBox(height: 6),
                          HairlineCard(
                            radius: 18,
                            child: Column(
                              children: [
                                for (var i = 0; i < archived.length; i++)
                                  _archivedWishTile(context, archived[i], i > 0),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                )
              else
                const SliverToBoxAdapter(child: SizedBox(height: 92)),
            ],
          ],
        );
      },
    );
  }

  Widget _archivedWishTile(BuildContext context, WishItem w, bool divider) {
    final c = context.g;
    final abandoned = w.status == WishStatus.abandoned;
    return Container(
      decoration: divider
          ? BoxDecoration(border: Border(top: BorderSide(color: c.hairline, width: 0.6)))
          : null,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        w.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          color: c.inkSecondary,
                          decoration: abandoned ? TextDecoration.lineThrough : null,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                      decoration: BoxDecoration(
                        color: c.surfaceSubtle,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        abandoned ? '已拔草省下' : '已入手',
                        style: TextStyle(
                          fontSize: 10.5,
                          color: abandoned ? c.sage : c.inkTertiary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  '${w.createdDate} · ${w.category}',
                  style: TextStyle(fontSize: 11.5, color: c.inkTertiary),
                ),
              ],
            ),
          ),
          Text(
            formatMoney(w.price, privacy: vm.privacyMode),
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: abandoned ? c.sage : c.inkSecondary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          IconButton(
            icon: Icon(Icons.close_rounded, size: 16, color: c.inkTertiary),
            visualDensity: VisualDensity.compact,
            tooltip: '删除归档记录',
            onPressed: () => vm.deleteWish(w.id),
          ),
        ],
      ),
    );
  }

  Widget _wishCard(BuildContext context, WishItem w) {
    final c = context.g;
    final waited = w.waitedDays();
    final ready = w.isReady();
    final progress = w.progress();
    final savedUrl = _extractUrlFromReason(w.reason);
    final cleanReason = _displayReasonWithoutUrl(w.reason);

    return HairlineCard(
      radius: 20,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 58,
                height: 58,
                child: ProductPhotoStage(
                  imageUrl: w.imageUrl.isEmpty
                      ? 'asset:assets/samples/camera_360.jpg'
                      : w.imageUrl,
                  serverBaseUrl: vm.serverConfig.baseUrl,
                  fit: BoxFit.contain,
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(w.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w500,
                                  color: c.ink)),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          formatMoney(w.price, privacy: vm.privacyMode),
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: c.ink,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                    if (cleanReason.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        cleanReason,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 12.5, height: 1.45, color: c.inkSecondary),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                ready ? '已满 ${w.coolDays} 天冷静期' : '冷静中 · $waited / ${w.coolDays} 天',
                style: TextStyle(
                  fontSize: 12,
                  color: ready ? c.sage : c.inkTertiary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              Text(
                '按 1 年估 ${formatMoney(w.estimatedDailyCost, decimals: 1, privacy: vm.privacyMode)}/天',
                style: TextStyle(
                  fontSize: 12,
                  color: c.inkTertiary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 2.5,
              backgroundColor: c.surfaceSubtle,
              valueColor: AlwaysStoppedAnimation(ready ? c.sage : c.ink),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              if (savedUrl != null)
                TextButton.icon(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 34),
                  ),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: savedUrl));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('已复制原商品链接')),
                    );
                  },
                  icon: Icon(Icons.link_rounded, size: 15, color: c.inkTertiary),
                  label: Text('复制链接',
                      style: TextStyle(fontSize: 12, color: c.inkTertiary)),
                ),
              const Spacer(),
              TextButton(
                onPressed: () => showAddWishSheet(context, vm, initialWish: w),
                child: Text('编辑', style: TextStyle(fontSize: 13, color: c.inkSecondary)),
              ),
              TextButton(
                onPressed: () => vm.abandonWish(w.id),
                child: Text('放弃购买', style: TextStyle(fontSize: 13, color: c.inkTertiary)),
              ),
              const SizedBox(width: 6),
              TextButton(
                onPressed: () => showAddItemSheet(context, vm, fulfillingWish: w),
                child: Text('已购入 →',
                    style: TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w600, color: c.ink)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

Future<void> showAddWishSheet(
  BuildContext context,
  AppViewModel vm, {
  WishItem? initialWish,
  String? initialLinkText,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: context.g.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
    ),
    builder: (_) => _AddWishSheetBody(
      vm: vm,
      initialWish: initialWish,
      initialLinkText: initialLinkText,
    ),
  );
}

class _AddWishSheetBody extends StatefulWidget {
  const _AddWishSheetBody({
    required this.vm,
    this.initialWish,
    this.initialLinkText,
  });

  final AppViewModel vm;
  final WishItem? initialWish;
  final String? initialLinkText;

  @override
  State<_AddWishSheetBody> createState() => _AddWishSheetBodyState();
}

class _AddWishSheetBodyState extends State<_AddWishSheetBody> {
  final _linkCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  final _priceCtrl = TextEditingController();
  final _reasonCtrl = TextEditingController();

  String _brand = '心愿';
  String _category = '数码';
  String _platform = '';
  String _sourceUrl = '';
  String _imageUrl = '';
  int _coolDays = 14;

  bool _parsing = false;
  bool _drawingSticker = false;
  String? _notice;
  bool _needsKey = false;
  String? _clipboardShareText;
  String? _clipboardPlatform;

  bool get _isEditing => widget.initialWish != null;

  @override
  void initState() {
    super.initState();
    final w = widget.initialWish;
    if (w != null) {
      _nameCtrl.text = w.name;
      if (w.price > 0) {
        _priceCtrl.text = w.price == w.price.roundToDouble()
            ? w.price.round().toString()
            : w.price.toStringAsFixed(2);
      }
      _brand = w.brand.isEmpty ? '心愿' : w.brand;
      if (widget.vm.itemCategories.contains(w.category)) _category = w.category;
      _coolDays = w.coolDays;
      _imageUrl = w.imageUrl;
      final url = _extractUrlFromReason(w.reason);
      if (url != null) _sourceUrl = url;
      _reasonCtrl.text = _displayReasonWithoutUrl(w.reason);
    } else if (widget.initialLinkText != null &&
        widget.initialLinkText!.trim().isNotEmpty) {
      _linkCtrl.text = widget.initialLinkText!.trim();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _pasteAndParse(widget.initialLinkText!.trim());
      });
    } else {
      _checkClipboard();
    }
  }

  @override
  void dispose() {
    _linkCtrl.dispose();
    _nameCtrl.dispose();
    _priceCtrl.dispose();
    _reasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _checkClipboard() async {
    try {
      final data = await Clipboard.getData('text/plain');
      final raw = data?.text?.trim() ?? '';
      if (raw.isEmpty || raw.length > 600) return;
      final plat = _detectEcommercePlatform(raw);
      if (plat != null && mounted) {
        setState(() {
          _clipboardShareText = raw;
          _clipboardPlatform = plat;
        });
      }
    } catch (_) {}
  }

  Future<void> _pasteAndParse([String? overrideText]) async {
    String raw = (overrideText ?? _linkCtrl.text).trim();
    if (raw.isEmpty) {
      final data = await Clipboard.getData('text/plain');
      raw = data?.text?.trim() ?? '';
      if (raw.isEmpty) {
        setState(() => _notice = '剪贴板为空，请先去抖音/闲鱼/京东/淘宝/转转复制商品分享口令或链接');
        return;
      }
    }
    _linkCtrl.text = raw;

    if (!widget.vm.serverConfig.isConfigured) {
      setState(() {
        _needsKey = true;
        _notice = '请先绑定个人服务器并配置 Gemini API Key，即可自动解析电商链接';
      });
      return;
    }

    setState(() {
      _parsing = true;
      _notice = null;
      _needsKey = false;
      _clipboardShareText = null;
    });

    try {
      final res = await widget.vm.parseEcommerceLink(raw, generateSticker: true);
      if (!mounted) return;
      setState(() {
        if (res.name.isNotEmpty) _nameCtrl.text = res.name;
        if (res.price > 0) _priceCtrl.text = res.price.round().toString();
        if (res.brand.isNotEmpty) _brand = res.brand;
        if (kItemCategories.contains(res.category)) _category = res.category;
        _platform = res.platform;
        _sourceUrl = res.sourceUrl;
        if (res.stickerUrl.isNotEmpty) _imageUrl = res.stickerUrl;

        final reasonParts = <String>[];
        if (res.platform.isNotEmpty && res.platform != '其他') {
          reasonParts.add('【${res.platform}】');
        }
        if (res.reason.isNotEmpty) {
          reasonParts.add(res.reason);
        }
        _reasonCtrl.text = reasonParts.join();
        _notice = res.warning.isNotEmpty
            ? res.warning
            : '已从${res.platform}链接自动填好信息并绘制手绘贴纸';
      });
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString();
      setState(() {
        _needsKey = msg.contains('412') || msg.contains('GEMINI_API_KEY');
        _notice = _needsKey
            ? '尚未配置 Gemini API Key，先在设置中填入即可解析链接'
            : '链接解析暂未成功：$msg';
      });
    } finally {
      if (mounted) setState(() => _parsing = false);
    }
  }

  Future<void> _drawStickerForWish() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _notice = '先输入心仪物品名称，再生成手绘贴纸');
      return;
    }
    setState(() {
      _drawingSticker = true;
      _notice = null;
    });
    try {
      final url = await widget.vm.generateSticker(
        name: name,
        brand: _brand == '心愿' ? '' : _brand,
        category: _category,
      );
      if (mounted && url.isNotEmpty) {
        setState(() {
          _imageUrl = url;
          _notice = '手绘贴纸已生成';
        });
      }
    } catch (e) {
      if (mounted) setState(() => _notice = '生成贴纸失败：$e');
    } finally {
      if (mounted) setState(() => _drawingSticker = false);
    }
  }

  Future<void> _save() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) return;
    final price = double.tryParse(_priceCtrl.text.trim()) ?? 0;
    var reason = _reasonCtrl.text.trim();
    if (_sourceUrl.isNotEmpty && !reason.contains(_sourceUrl)) {
      reason = reason.isEmpty ? _sourceUrl : '$reason $_sourceUrl';
    }
    final existing = widget.initialWish;
    await widget.vm.addWish(
      existing != null
          ? existing.copyWith(
              name: name,
              brand: _brand.isEmpty ? '心愿' : _brand,
              category: _category,
              price: price,
              coolDays: _coolDays,
              reason: reason,
              imageUrl: _imageUrl,
            )
          : WishItem(
              id: 'ws_${DateTime.now().millisecondsSinceEpoch}',
              name: name,
              brand: _brand.isEmpty ? '心愿' : _brand,
              category: _category,
              price: price,
              createdDate: formatTodayIso(),
              coolDays: _coolDays,
              reason: reason,
              imageUrl: _imageUrl,
            ),
    );
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    final busy = _parsing || _drawingSticker;

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHandle(),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text('取消', style: TextStyle(color: c.inkSecondary)),
              ),
              Text(_isEditing ? '编辑心愿' : '添加心愿',
                  style: TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w600, color: c.ink)),
              TextButton(
                onPressed: busy ? null : _save,
                child: Text('保存',
                    style: TextStyle(fontWeight: FontWeight.w600, color: c.ink)),
              ),
            ],
          ),
          const SizedBox(height: 6),

          // Auto-detected clipboard banner
          if (_clipboardShareText != null && !busy) ...[
            GestureDetector(
              onTap: () => _pasteAndParse(_clipboardShareText),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: c.sage.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Icon(Icons.content_paste_go_rounded, size: 16, color: c.sage),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '检测到剪贴板里的「$_clipboardPlatform」商品链接 · 点此一键解析',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: c.sage,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],

          // E-commerce Link / Share Copy Import Box
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: c.surfaceSubtle,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _linkCtrl,
                  minLines: 1,
                  maxLines: 3,
                  style: TextStyle(fontSize: 13, color: c.ink),
                  decoration: InputDecoration(
                    hintText: '粘贴抖音 / 闲鱼 / 京东 / 淘宝 / 转转分享口令或链接',
                    hintStyle: TextStyle(fontSize: 12.5, color: c.inkTertiary),
                    isDense: true,
                    border: InputBorder.none,
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Text(
                      _platform.isNotEmpty
                          ? '已识别来源：$_platform'
                          : '支持 抖音 · 闲鱼 · 京东 · 淘宝 · 转转',
                      style: TextStyle(fontSize: 11.5, color: c.inkTertiary),
                    ),
                    const Spacer(),
                    SizedBox(
                      height: 32,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: c.actionBg,
                          foregroundColor: c.actionFg,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(9),
                          ),
                        ),
                        onPressed: busy ? null : () => _pasteAndParse(),
                        icon: Icon(
                          _linkCtrl.text.trim().isEmpty
                              ? Icons.content_paste_rounded
                              : Icons.auto_awesome_outlined,
                          size: 14,
                        ),
                        label: Text(
                          _parsing ? '解析中...' : '粘贴并解析',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          if (busy) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                minHeight: 2.5,
                backgroundColor: c.surfaceSubtle,
                valueColor: AlwaysStoppedAnimation(c.ink),
              ),
            ),
          ],

          if (_notice != null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    _notice!,
                    style: TextStyle(
                      fontSize: 12,
                      color: _needsKey ? c.ochre : c.inkSecondary,
                    ),
                  ),
                ),
                if (_needsKey)
                  GestureDetector(
                    onTap: () {
                      Navigator.pop(context);
                      Navigator.of(context).push(
                        CupertinoPageRoute(
                          builder: (_) => SettingsPage(vm: widget.vm),
                        ),
                      );
                    },
                    child: Text(
                      '去配置 →',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: c.ink,
                      ),
                    ),
                  ),
              ],
            ),
          ],

          const SizedBox(height: 12),

          // Sticker preview + Name input
          Row(
            children: [
              GestureDetector(
                onTap: busy ? null : _drawStickerForWish,
                child: SizedBox(
                  width: 60,
                  height: 60,
                  child: _imageUrl.isNotEmpty
                      ? ProductPhotoStage(
                          imageUrl: _imageUrl,
                          serverBaseUrl: widget.vm.serverConfig.baseUrl,
                          fit: BoxFit.contain,
                          borderRadius: BorderRadius.circular(14),
                        )
                      : Container(
                          decoration: BoxDecoration(
                            color: c.surfaceSubtle,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.brush_outlined,
                                  size: 18, color: c.inkTertiary),
                              const SizedBox(height: 2),
                              Text('手绘',
                                  style: TextStyle(
                                      fontSize: 10.5, color: c.inkTertiary)),
                            ],
                          ),
                        ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _nameCtrl,
                  style: TextStyle(fontSize: 14.5, color: c.ink),
                  decoration: InputDecoration(
                    hintText: '心仪物品名称',
                    filled: true,
                    fillColor: c.surfaceSubtle,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _priceCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: TextStyle(fontSize: 14.5, color: c.ink),
            decoration: InputDecoration(
              hintText: '预算价格 (¥)',
              filled: true,
              fillColor: c.surfaceSubtle,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _reasonCtrl,
            style: TextStyle(fontSize: 14, color: c.ink),
            decoration: InputDecoration(
              hintText: '为什么需要它？（帮助理性决策）',
              filled: true,
              fillColor: c.surfaceSubtle,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: widget.vm.itemCategories.map((cat) {
              final active = cat == _category;
              return ChoiceChip(
                label: Text(cat),
                selected: active,
                onSelected: (_) => setState(() => _category = cat),
                selectedColor: c.actionBg,
                backgroundColor: c.surfaceSubtle,
                labelStyle: TextStyle(
                  fontSize: 12,
                  color: active ? c.actionFg : c.inkSecondary,
                ),
                side: BorderSide.none,
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
              );
            }).toList(),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [7, 14, 30]
                .map(
                  (d) => Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: ChoiceChip(
                      label: Text('冷静 $d 天'),
                      selected: _coolDays == d,
                      onSelected: (_) => setState(() => _coolDays = d),
                    ),
                  ),
                )
                .toList(),
          ),
        ],
      ),
    );
  }
}
