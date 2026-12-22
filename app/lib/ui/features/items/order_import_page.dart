import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../../data/services/api_client.dart';
import '../../../domain/models/item.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../app_view_model.dart';
import '../settings/settings_page.dart';

/// Detects whether clipboard / pasted text looks like a share page or share copy
/// from common Chinese e-commerce platforms (JD, Taobao/Tmall, Dewu, Pinduoduo,
/// Douyin Mall, plus Xianyu / Zhuanzhuan). Returns the normalized platform name
/// or `null` if the text does not look like an e-commerce share link/copy.
String? detectEcommerceSharePlatform(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  final lower = text.toLowerCase();

  // 1. Direct known domain matches (always high confidence)
  const domainRules = <(List<String>, String)>[
    (['jd.com', '3.cn', 'jingdong.com'], '京东'),
    (['taobao.com', 'tmall.com', 'tb.cn'], '淘宝'),
    (['dewu.com', 'poizon.com', 'dw4.co'], '得物'),
    (['yangkeduo.com', 'pinduoduo.com'], '拼多多'),
    (['douyin.com', 'iesdouyin.com', 'jinritemai.com'], '抖音商城'),
    (['goofish.com', '2.taobao.com'], '闲鱼'),
    (['zhuanzhuan.com'], '转转'),
  ];
  for (final (domains, platform) in domainRules) {
    for (final d in domains) {
      if (lower.contains(d)) return platform;
    }
  }

  // 2. Platform keyword + share-copy / URL cues (handles short口令 without URL)
  final hasUrl = lower.contains('http://') || lower.contains('https://');
  final hasShareCue = hasUrl ||
      text.contains('口令') ||
      text.contains('复制') ||
      text.contains('打开') ||
      text.contains('链接') ||
      text.contains('分享') ||
      text.contains('【') ||
      text.contains('「') ||
      text.contains('￥') ||
      text.contains('₴') ||
      text.contains('¥') ||
      RegExp(r'[《(（【][A-Za-z0-9]{6,}[》)）】]').hasMatch(text);

  if (!hasShareCue) return null;

  const keywordRules = <(List<String>, String)>[
    (['得物', '毒app', 'poizon'], '得物'),
    (['抖音商城', '抖店', '抖音'], '抖音商城'),
    (['拼多多'], '拼多多'),
    (['京东'], '京东'),
    (['淘宝', '天猫', '淘口令'], '淘宝'),
    (['闲鱼'], '闲鱼'),
    (['转转'], '转转'),
  ];
  for (final (keywords, platform) in keywordRules) {
    for (final kw in keywords) {
      if (lower.contains(kw)) return platform;
    }
  }
  return null;
}

class _DraftOrderRow {
  _DraftOrderRow({
    required this.order,
    required this.selected,
    required this.isDuplicateInLibrary,
    this.imageUrl = '',
    this.hidden = false,
  });

  ParsedOrderItem order;
  bool selected;
  final bool isDuplicateInLibrary;
  String imageUrl;
  bool hidden;
}

typedef EcommerceImportPage = OrderImportPage;

class OrderImportPage extends StatefulWidget {
  const OrderImportPage({
    super.key,
    required this.vm,
    this.initialImageFile,
    this.initialShareText,
    this.initialHidden = false,
  });

  final AppViewModel vm;
  final File? initialImageFile;
  final String? initialShareText;
  final bool initialHidden;

  @override
  State<OrderImportPage> createState() => _OrderImportPageState();
}

class _OrderImportPageState extends State<OrderImportPage> {
  static const _supportedPlatforms = ['京东', '淘宝', '得物', '拼多多', '抖音商城'];

  final List<_DraftOrderRow> _rows = [];
  final _linkCtrl = TextEditingController();

  bool _parsing = false;
  bool _importing = false;
  bool _generateStickers = true;
  bool _showLinkComposer = false;
  int _progressDone = 0;
  int _progressTotal = 0;
  String _progressLabel = '';
  String? _notice;
  String? _detectedPlatform;
  bool _needsKey = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (widget.initialImageFile != null) {
        _parseImageFiles([widget.initialImageFile!]);
      } else if (widget.initialShareText != null &&
          widget.initialShareText!.trim().isNotEmpty) {
        final raw = widget.initialShareText!.trim();
        _linkCtrl.text = raw;
        _parseLinkText(raw, autoTriggered: true);
      } else {
        _checkClipboardAndAutoFetch();
      }
    });
  }

  @override
  void dispose() {
    _linkCtrl.dispose();
    super.dispose();
  }

  int get _selectedCount => _rows.where((r) => r.selected).length;

  double get _selectedTotal => _rows
      .where((r) => r.selected)
      .fold(0.0, (sum, r) => sum + r.order.price);

  String _dedupKey(ParsedOrderItem o) {
    final normName = o.name
        .toLowerCase()
        .replaceAll(RegExp(r'[\s\-_/（）()【】\[\]]+'), '');
    final shortName =
        normName.length > 12 ? normName.substring(0, 12) : normName;
    return '$shortName|${o.price.round()}|${o.purchaseDate}';
  }

  bool _existsInLibrary(ParsedOrderItem o) {
    final norm = o.name.trim().toLowerCase();
    for (final existing in widget.vm.rawAllItems) {
      final exNorm = existing.name.trim().toLowerCase();
      if (exNorm == norm && (existing.price - o.price).abs() < 1.0) {
        return true;
      }
      if (o.purchaseDate.isNotEmpty &&
          existing.purchaseDate == o.purchaseDate &&
          (existing.price - o.price).abs() < 1.0 &&
          (exNorm.contains(norm) || norm.contains(exNorm))) {
        return true;
      }
    }
    return false;
  }

  Future<void> _checkClipboardAndAutoFetch({bool manual = false}) async {
    try {
      final clip = await Clipboard.getData(Clipboard.kTextPlain);
      final raw = clip?.text?.trim() ?? '';
      if (!mounted) return;

      if (raw.isEmpty) {
        if (manual) {
          setState(() {
            _detectedPlatform = null;
            _notice = '剪贴板为空，请先在电商 App 复制分享链接，或直接上传截图导入';
          });
        }
        return;
      }

      final platform = detectEcommerceSharePlatform(raw);
      if (platform != null) {
        setState(() {
          _linkCtrl.text = raw;
          _detectedPlatform = platform;
        });
        await _parseLinkText(raw, autoTriggered: !manual);
        return;
      }

      if (manual) {
        setState(() {
          _linkCtrl.text = raw;
          _detectedPlatform = null;
          _notice = '已填入剪贴板内容，未识别出常见电商平台，点「抓取渲染」可继续解析或改用上传图片';
        });
      }
    } catch (_) {
      // Clipboard read may be restricted in some environments; fall back silently.
    }
  }

  Future<void> _parseLinkText(
    String rawText, {
    bool autoTriggered = false,
  }) async {
    final cleaned = rawText.trim();
    if (cleaned.isEmpty) {
      setState(() => _notice = '请先粘贴电商分享链接/口令，或直接上传商品/订单截图');
      return;
    }

    if (!widget.vm.serverConfig.isConfigured) {
      setState(() {
        _needsKey = true;
        _notice = '请先绑定个人服务器并配置 Gemini API Key，即可自动抓取电商链接与截图';
      });
      return;
    }

    final platform = detectEcommerceSharePlatform(cleaned) ?? _detectedPlatform;
    setState(() {
      _parsing = true;
      _needsKey = false;
      _detectedPlatform = platform;
      _progressDone = 0;
      _progressTotal = 0;
      _progressLabel = platform != null
          ? '已识别「$platform」分享页，正在抓取信息并渲染卡片...'
          : '正在抓取商品信息并渲染卡片...';
      _notice = null;
    });

    try {
      final res = await widget.vm.parseEcommerceLink(
        cleaned,
        generateSticker: _generateStickers,
      );
      if (!mounted) return;

      final today = formatTodayIso();
      final order = ParsedOrderItem(
        name: res.name,
        brand: res.brand.isEmpty ? '自选' : res.brand,
        category: res.category,
        price: res.price,
        purchaseDate: today,
        platform: res.platform.isNotEmpty
            ? res.platform
            : (platform ?? '其他'),
        orderStatus: 'completed',
        isConsumable: false,
        room: res.room.isEmpty ? '书房' : res.room,
        container: res.container.isEmpty ? '待整理' : res.container,
        note: res.reason,
      );

      final key = _dedupKey(order);
      final dupInBatch = _rows.any((r) => _dedupKey(r.order) == key);
      final inLib = _existsInLibrary(order);
      final previewImg =
          res.stickerUrl.isNotEmpty ? res.stickerUrl : res.imageUrl;

      setState(() {
        _parsing = false;
        _showLinkComposer = false;
        if (!dupInBatch) {
          _rows.insert(
            0,
            _DraftOrderRow(
              order: order,
              selected: !inLib,
              isDuplicateInLibrary: inLib,
              imageUrl: previewImg,
              hidden: widget.initialHidden,
            ),
          );
        }
        final sourceHint = autoTriggered ? '已自动读取剪贴板并完成抓取' : '已完成抓取渲染';
        if (res.warning.isNotEmpty) {
          _notice = '$sourceHint（${res.warning}）';
        } else if (dupInBatch) {
          _notice = '该商品已在待导入列表中，可直接核对后导入';
        } else {
          _notice = '$sourceHint · 点击卡片可微调价格、日期或存放位置';
        }
      });
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString();
      final needsKey = msg.contains('412') || msg.contains('GEMINI_API_KEY');
      setState(() {
        _parsing = false;
        _needsKey = needsKey;
        _notice = needsKey
            ? '尚未配置 Gemini API Key，请先在设置中填入'
            : '链接抓取未成功，你可以直接上传商品页或订单截图：$msg';
      });
    }
  }

  Future<void> _pickAndParseScreenshots() async {
    if (!widget.vm.serverConfig.isConfigured) {
      setState(() {
        _needsKey = true;
        _notice = '请先绑定个人服务器并配置 Gemini API Key，即可解析商品或订单截图';
      });
      return;
    }

    final picker = ImagePicker();
    final picked = await picker.pickMultiImage(
      maxWidth: 1600,
      imageQuality: 88,
    );
    if (picked.isEmpty) return;
    await _parseImageFiles(picked.map((x) => File(x.path)).toList());
  }

  Future<void> _takePhotoAndParse() async {
    if (!widget.vm.serverConfig.isConfigured) {
      setState(() {
        _needsKey = true;
        _notice = '请先绑定个人服务器并配置 Gemini API Key，即可拍照识别导入';
      });
      return;
    }
    final picker = ImagePicker();
    final picked = await picker.pickImage(
      source: ImageSource.camera,
      maxWidth: 1600,
      imageQuality: 88,
    );
    if (picked == null) return;
    await _parseImageFiles([File(picked.path)]);
  }

  Future<void> _parseImageFiles(List<File> files) async {
    if (files.isEmpty) return;
    if (!widget.vm.serverConfig.isConfigured) {
      setState(() {
        _needsKey = true;
        _notice = '请先绑定个人服务器并配置 Gemini API Key，即可解析商品或订单截图';
      });
      return;
    }

    setState(() {
      _parsing = true;
      _progressDone = 0;
      _progressTotal = files.length;
      _progressLabel = '正在解析第 1 / ${files.length} 张图片...';
      _notice = null;
      _needsKey = false;
    });

    final seenKeys = _rows.map((r) => _dedupKey(r.order)).toSet();
    int newlyAdded = 0;
    int skippedDup = 0;
    int failedShots = 0;
    String lastErr = '';

    for (var i = 0; i < files.length; i++) {
      if (!mounted) return;
      setState(() {
        _progressDone = i;
        _progressLabel =
            '正在解析第 ${i + 1} / ${files.length} 张图片（已提取 ${_rows.length} 件）...';
      });

      try {
        final res = await widget.vm.parseOrderScreenshot(files[i]);
        if (!mounted) return;

        if (res.orders.isEmpty) {
          // Smart fallback: treat single product photo / detail screenshot via recognizePhoto
          final rec = await widget.vm.recognizePhoto(files[i]);
          if (!mounted) return;
          if (rec.name.trim().isNotEmpty) {
            final fallbackOrder = ParsedOrderItem(
              name: rec.name.trim(),
              brand: rec.brand.isEmpty ? '自选' : rec.brand,
              category: rec.category,
              price: rec.estimatedPrice,
              purchaseDate: rec.purchaseDate.isNotEmpty
                  ? rec.purchaseDate
                  : formatTodayIso(),
              platform: rec.channel.isNotEmpty ? rec.channel : '其他',
              orderStatus: 'completed',
              isConsumable: false,
              room: rec.room.isEmpty ? '书房' : rec.room,
              container: rec.container.isEmpty ? '待整理' : rec.container,
              note: rec.note,
            );
            final key = _dedupKey(fallbackOrder);
            if (!seenKeys.contains(key)) {
              seenKeys.add(key);
              final inLib = _existsInLibrary(fallbackOrder);
              _rows.add(
                _DraftOrderRow(
                  order: fallbackOrder,
                  selected: !inLib,
                  isDuplicateInLibrary: inLib,
                  imageUrl: rec.stickerUrl.isNotEmpty
                      ? rec.stickerUrl
                      : rec.originalUrl,
                  hidden: widget.initialHidden,
                ),
              );
              newlyAdded++;
            } else {
              skippedDup++;
            }
          } else {
            failedShots++;
          }
          continue;
        }

        for (final order in res.orders) {
          final key = _dedupKey(order);
          if (seenKeys.contains(key)) {
            skippedDup++;
            continue;
          }
          seenKeys.add(key);
          final inLib = _existsInLibrary(order);
          final defaultSelected =
              !order.isCancelled && !order.isConsumable && !inLib;
          _rows.add(
            _DraftOrderRow(
              order: order,
              selected: defaultSelected,
              isDuplicateInLibrary: inLib,
              hidden: widget.initialHidden,
            ),
          );
          newlyAdded++;
        }
      } catch (e) {
        failedShots++;
        lastErr = e.toString();
        if (lastErr.contains('412') || lastErr.contains('GEMINI_API_KEY')) {
          setState(() {
            _needsKey = true;
          });
          break;
        }
      }
    }

    if (!mounted) return;
    setState(() {
      _parsing = false;
      _progressDone = files.length;
      if (_needsKey) {
        _notice = '尚未配置 Gemini API Key，请先在设置中填入';
      } else if (newlyAdded == 0 && failedShots > 0) {
        _notice = '图片解析失败：$lastErr';
      } else {
        final parts = <String>['本次新增识别 $newlyAdded 件商品'];
        if (skippedDup > 0) parts.add('自动合并 $skippedDup 条重复项');
        if (failedShots > 0) parts.add('$failedShots 张图片未识别出商品');
        _notice = '${parts.join('，')} · 已自动过滤退款与日用耗材';
      }
    });
  }

  void _selectAllValid() {
    setState(() {
      for (final row in _rows) {
        row.selected = !row.order.isCancelled && !row.order.isConsumable;
      }
    });
  }

  void _clearSelection() {
    setState(() {
      for (final row in _rows) {
        row.selected = false;
      }
    });
  }

  Future<void> _editRow(_DraftOrderRow row) async {
    final c = context.g;
    final nameCtrl = TextEditingController(text: row.order.name);
    final priceCtrl = TextEditingController(
      text: row.order.price > 0 ? row.order.price.toStringAsFixed(0) : '',
    );
    final dateCtrl = TextEditingController(
      text: row.order.purchaseDate.isNotEmpty
          ? row.order.purchaseDate
          : formatTodayIso(),
    );
    final platformCtrl = TextEditingController(text: row.order.platform);
    final roomCtrl = TextEditingController(text: row.order.room);
    final containerCtrl = TextEditingController(text: row.order.container);
    String category = widget.vm.itemCategories.contains(row.order.category)
        ? row.order.category
        : '生活';
    bool hidden = row.hidden;

    final updated = await showModalBottomSheet<(ParsedOrderItem, bool)>(
      context: context,
      isScrollControlled: true,
      backgroundColor: c.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                14,
                20,
                MediaQuery.of(ctx).viewInsets.bottom + 20,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(
                          color: c.hairline,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      '微调导入条目',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: c.ink,
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: nameCtrl,
                      style: TextStyle(fontSize: 14.5, color: c.ink),
                      decoration: _inputDeco(c, '物品名称'),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: priceCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            style: TextStyle(fontSize: 14.5, color: c.ink),
                            decoration: _inputDeco(c, '实付价 (¥)'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: dateCtrl,
                            style: TextStyle(fontSize: 14.5, color: c.ink),
                            decoration: _inputDeco(c, '购入日期 YYYY-MM-DD'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: roomCtrl,
                            style: TextStyle(fontSize: 14.5, color: c.ink),
                            decoration: _inputDeco(c, '存放房间'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: containerCtrl,
                            style: TextStyle(fontSize: 14.5, color: c.ink),
                            decoration: _inputDeco(c, '具体位置'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: platformCtrl,
                      style: TextStyle(fontSize: 14.5, color: c.ink),
                      decoration: _inputDeco(c, '购买平台（京东 / 淘宝 / 得物 / 拼多多 / 抖音商城）'),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: widget.vm.itemCategories.map((cat) {
                        final active = cat == category;
                        return ChoiceChip(
                          label: Text(cat),
                          selected: active,
                          onSelected: (_) =>
                              setModalState(() => category = cat),
                          selectedColor: c.actionBg,
                          backgroundColor: c.surfaceSubtle,
                          labelStyle: TextStyle(
                            fontSize: 12.5,
                            color: active ? c.actionFg : c.inkSecondary,
                          ),
                          side: BorderSide.none,
                          showCheckmark: false,
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 6),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(
                        '导入为隐藏物件',
                        style: TextStyle(fontSize: 13.5, color: c.ink),
                      ),
                      subtitle: Text(
                        '不在主页、统计与分享中显示',
                        style: TextStyle(fontSize: 11.5, color: c.inkTertiary),
                      ),
                      value: hidden,
                      activeTrackColor: c.actionBg,
                      onChanged: (v) => setModalState(() => hidden = v),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 44,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: c.actionBg,
                          foregroundColor: c.actionFg,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(13),
                          ),
                        ),
                        onPressed: () {
                          final name = nameCtrl.text.trim();
                          if (name.isEmpty) return;
                          final price =
                              double.tryParse(priceCtrl.text.trim()) ??
                                  row.order.price;
                          final date = dateCtrl.text.trim();
                          Navigator.pop(
                            ctx,
                            (
                              row.order.copyWith(
                                name: name,
                                price: price,
                                purchaseDate: date,
                                room: roomCtrl.text.trim().isEmpty
                                    ? row.order.room
                                    : roomCtrl.text.trim(),
                                container: containerCtrl.text.trim(),
                                platform: platformCtrl.text.trim().isEmpty
                                    ? row.order.platform
                                    : platformCtrl.text.trim(),
                                category: category,
                              ),
                              hidden,
                            ),
                          );
                        },
                        child: const Text('确认修改'),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    nameCtrl.dispose();
    priceCtrl.dispose();
    dateCtrl.dispose();
    platformCtrl.dispose();
    roomCtrl.dispose();
    containerCtrl.dispose();

    if (updated != null && mounted) {
      setState(() {
        row.order = updated.$1;
        row.hidden = updated.$2;
        row.selected = true;
      });
    }
  }

  InputDecoration _inputDeco(DuwuColors c, String label) {
    return InputDecoration(
      labelText: label,
      labelStyle: TextStyle(fontSize: 12.5, color: c.inkTertiary),
      filled: true,
      fillColor: c.surfaceSubtle,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide.none,
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
    );
  }

  Future<void> _importSelected() async {
    final targets = _rows.where((r) => r.selected).toList();
    if (targets.isEmpty) return;

    setState(() {
      _importing = true;
      _progressDone = 0;
      _progressTotal = targets.length;
      _progressLabel = '准备导入 ${targets.length} 件物品...';
    });

    final today = formatTodayIso();
    final baseTs = DateTime.now().millisecondsSinceEpoch;
    int importedCount = 0;
    int stickerCount = 0;

    for (var i = 0; i < targets.length; i++) {
      if (!mounted) return;
      final row = targets[i];
      final o = row.order;
      final hasPreparedImage = row.imageUrl.isNotEmpty;

      setState(() {
        _progressDone = i;
        _progressLabel = (_generateStickers && !hasPreparedImage)
            ? '正在导入第 ${i + 1} / ${targets.length} 件 · 为「${o.name}」绘制贴纸...'
            : '正在导入第 ${i + 1} / ${targets.length} 件 · ${o.name}...';
      });

      String imageUrl = row.imageUrl;
      if (hasPreparedImage) {
        stickerCount++;
      } else if (_generateStickers) {
        try {
          imageUrl = await widget.vm.generateSticker(
            name: o.name,
            brand: o.brand,
            category: o.category,
          );
          if (imageUrl.isNotEmpty) stickerCount++;
        } catch (_) {
          // Non-fatal: still import the item even if one sticker fails
        }
      }

      final cat =
          widget.vm.itemCategories.contains(o.category) ? o.category : '生活';
      final item = AssetItem(
        id: 'it_${baseTs}_$i',
        name: o.name,
        brand: o.brand.isEmpty ? '自选' : o.brand,
        category: cat,
        price: o.price,
        purchaseDate: o.purchaseDate.isNotEmpty ? o.purchaseDate : today,
        status: ItemStatus.active,
        room: o.room.isEmpty ? '书房' : o.room,
        container: o.container.isEmpty ? '待整理' : o.container,
        channel: o.platform,
        note: o.note,
        imageUrl: imageUrl,
        hidden: row.hidden,
      );
      await widget.vm.saveItem(item);
      importedCount++;
    }

    if (!mounted) return;
    setState(() {
      _importing = false;
      _progressDone = targets.length;
    });

    final summary = stickerCount > 0
        ? '已成功导入 $importedCount 件物品（含 $stickerCount 张配图）'
        : '已成功导入 $importedCount 件物品';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(summary)));
    Navigator.of(context).pop(importedCount);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    final busy = _parsing || _importing;

    return Scaffold(
      backgroundColor: c.canvas,
      appBar: AppBar(
        backgroundColor: c.canvas,
        surfaceTintColor: Colors.transparent,
        title: Text(
          '电商平台导入',
          style: TextStyle(
            fontSize: 16.5,
            fontWeight: FontWeight.w600,
            color: c.ink,
          ),
        ),
        actions: [
          if (_rows.isNotEmpty && !busy) ...[
            TextButton(
              onPressed: () =>
                  setState(() => _showLinkComposer = !_showLinkComposer),
              child: Text(
                _showLinkComposer ? '收起链接' : '贴链接',
                style: TextStyle(fontSize: 13, color: c.inkSecondary),
              ),
            ),
            TextButton(
              onPressed: _pickAndParseScreenshots,
              child: Text(
                '传图片',
                style: TextStyle(fontSize: 13.5, color: c.ink),
              ),
            ),
          ],
        ],
      ),
      body: Column(
        children: [
          if (busy)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
              color: c.surface,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _progressLabel,
                    style: TextStyle(fontSize: 12.5, color: c.inkSecondary),
                  ),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: _progressTotal > 0
                          ? (_progressDone / _progressTotal).clamp(0.05, 0.98)
                          : null,
                      minHeight: 3,
                      backgroundColor: c.surfaceSubtle,
                      valueColor: AlwaysStoppedAnimation(c.ink),
                    ),
                  ),
                ],
              ),
            ),

          if (_notice != null && !busy)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              color: c.surfaceSubtle,
              child: Row(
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
                        Navigator.of(context).push(
                          CupertinoPageRoute(
                            builder: (_) => SettingsPage(vm: widget.vm),
                          ),
                        );
                      },
                      child: Text(
                        '去配置 →',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: c.ink,
                        ),
                      ),
                    ),
                ],
              ),
            ),

          if (_rows.isNotEmpty && _showLinkComposer)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: _buildLinkCard(c, busy, compact: true),
            ),

          Expanded(
            child: _rows.isEmpty ? _buildEmptyWorkspace(c, busy) : _buildList(c),
          ),

          if (_rows.isNotEmpty) _buildBottomBar(c, busy),
        ],
      ),
    );
  }

  Widget _buildEmptyWorkspace(DuwuColors c, bool busy) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
      physics: const BouncingScrollPhysics(),
      children: [
        _buildLinkCard(c, busy, compact: false),
        const SizedBox(height: 14),
        _buildImageUploadCard(c, busy),
      ],
    );
  }

  Widget _buildLinkCard(DuwuColors c, bool busy, {required bool compact}) {
    return HairlineCard(
      radius: 20,
      padding: EdgeInsets.all(compact ? 14 : 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: c.surfaceSubtle,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(Icons.link_rounded, size: 18, color: c.ink),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '剪贴板链接自动抓取',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: c.ink,
                      ),
                    ),
                    Text(
                      '打开自动识别电商分享页并渲染商品卡',
                      style: TextStyle(fontSize: 11.5, color: c.inkTertiary),
                    ),
                  ],
                ),
              ),
              if (_detectedPlatform != null)
                _pill(
                  c,
                  _detectedPlatform!,
                  c.sage.withValues(alpha: 0.14),
                  c.sage,
                ),
            ],
          ),
          if (!compact) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: _supportedPlatforms
                  .map(
                    (p) => _pill(
                      c,
                      p,
                      _detectedPlatform == p
                          ? c.sage.withValues(alpha: 0.14)
                          : c.surfaceSubtle,
                      _detectedPlatform == p ? c.sage : c.inkSecondary,
                    ),
                  )
                  .toList(),
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            controller: _linkCtrl,
            minLines: compact ? 2 : 2,
            maxLines: 4,
            style: TextStyle(fontSize: 13.5, color: c.ink),
            onChanged: (v) {
              final next = detectEcommerceSharePlatform(v);
              if (next != _detectedPlatform) {
                setState(() => _detectedPlatform = next);
              }
            },
            decoration: InputDecoration(
              hintText: '粘贴京东 / 淘宝 / 得物 / 拼多多 / 抖音商城分享链接或口令…',
              hintStyle: TextStyle(fontSize: 12.5, color: c.inkTertiary),
              filled: true,
              fillColor: c.surfaceSubtle,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
              contentPadding: const EdgeInsets.all(12),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 40,
                  child: FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      backgroundColor: c.surfaceSubtle,
                      foregroundColor: c.ink,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: busy
                        ? null
                        : () => _checkClipboardAndAutoFetch(manual: true),
                    icon: const Icon(Icons.content_paste_rounded, size: 16),
                    label: const Text('读取剪贴板', style: TextStyle(fontSize: 13)),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SizedBox(
                  height: 40,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: c.actionBg,
                      foregroundColor: c.actionFg,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: busy
                        ? null
                        : () => _parseLinkText(_linkCtrl.text),
                    icon: const Icon(Icons.auto_awesome_outlined, size: 16),
                    label: const Text('抓取渲染', style: TextStyle(fontSize: 13)),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildImageUploadCard(DuwuColors c, bool busy) {
    return HairlineCard(
      radius: 20,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: c.surfaceSubtle,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Icons.photo_library_outlined,
                  size: 18,
                  color: c.ink,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '没链接？上传图片直接识别',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: c.ink,
                      ),
                    ),
                    Text(
                      '支持商品详情截图、订单列表长截图（可多选）或实物照片',
                      style: TextStyle(fontSize: 11.5, color: c.inkTertiary),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _tipLine(c, '• 订单列表长截图：一次拆出多笔实付价、购入日期与平台，自动过滤退款和耗材'),
          const SizedBox(height: 6),
          _tipLine(c, '• 单件商品截图 / 拍照：AI 自动提取名称、价格并生成统一模切贴图'),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                flex: 3,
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
                    onPressed: busy ? null : _pickAndParseScreenshots,
                    icon: const Icon(Icons.photo_library_outlined, size: 17),
                    label: const Text(
                      '上传截图 / 相册',
                      style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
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
                    onPressed: busy ? null : _takePhotoAndParse,
                    icon: const Icon(Icons.photo_camera_outlined, size: 17),
                    label: const Text(
                      '拍照',
                      style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _tipLine(DuwuColors c, String text) {
    return Text(
      text,
      style: TextStyle(fontSize: 12.5, height: 1.45, color: c.inkSecondary),
    );
  }

  Widget _buildList(DuwuColors c) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
          child: Row(
            children: [
              Text(
                '共 ${_rows.length} 件 · 已选 $_selectedCount 件',
                style: TextStyle(
                  fontSize: 12.5,
                  color: c.inkSecondary,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const Spacer(),
              GestureDetector(
                onTap: _selectAllValid,
                child: Text(
                  '全选有效',
                  style: TextStyle(fontSize: 12.5, color: c.ink),
                ),
              ),
              const SizedBox(width: 14),
              GestureDetector(
                onTap: _clearSelection,
                child: Text(
                  '清空勾选',
                  style: TextStyle(fontSize: 12.5, color: c.inkTertiary),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            itemCount: _rows.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, idx) {
              final row = _rows[idx];
              final o = row.order;
              return HairlineCard(
                radius: 16,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                child: InkWell(
                  onTap: () => _editRow(row),
                  borderRadius: BorderRadius.circular(14),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Checkbox(
                        value: row.selected,
                        activeColor: c.actionBg,
                        checkColor: c.actionFg,
                        visualDensity: VisualDensity.compact,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(5),
                        ),
                        onChanged: (v) {
                          setState(() => row.selected = v ?? false);
                        },
                      ),
                      if (row.imageUrl.isNotEmpty) ...[
                        const SizedBox(width: 4),
                        SizedBox(
                          width: 56,
                          height: 56,
                          child: ProductPhotoStage(
                            imageUrl: row.imageUrl,
                            serverBaseUrl: widget.vm.serverConfig.baseUrl,
                            fit: BoxFit.contain,
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        const SizedBox(width: 10),
                      ] else
                        const SizedBox(width: 4),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              children: [
                                _pill(c, o.platform, c.surfaceSubtle, c.inkSecondary),
                                _pill(c, o.category, c.surfaceSubtle, c.inkTertiary),
                                if (row.hidden)
                                  _pill(
                                    c,
                                    '隐藏',
                                    c.surfaceSubtle,
                                    c.inkSecondary,
                                  ),
                                if (o.isCancelled)
                                  _pill(
                                    c,
                                    '已退款/取消',
                                    c.crimson.withValues(alpha: 0.12),
                                    c.crimson,
                                  ),
                                if (o.isConsumable)
                                  _pill(
                                    c,
                                    '耗材',
                                    c.ochre.withValues(alpha: 0.14),
                                    c.ochre,
                                  ),
                                if (row.isDuplicateInLibrary)
                                  _pill(
                                    c,
                                    '库内疑似已有',
                                    c.ochre.withValues(alpha: 0.14),
                                    c.ochre,
                                  ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              o.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                                color: row.selected ? c.ink : c.inkTertiary,
                                decoration: o.isCancelled
                                    ? TextDecoration.lineThrough
                                    : null,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                Text(
                                  formatMoney(o.price),
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    color: row.selected ? c.ink : c.inkTertiary,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Text(
                                  o.purchaseDate.isNotEmpty
                                      ? o.purchaseDate
                                      : '今天',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: c.inkTertiary,
                                  ),
                                ),
                                if (o.brand.isNotEmpty && o.brand != '自选') ...[
                                  const SizedBox(width: 8),
                                  Flexible(
                                    child: Text(
                                      o.brand,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: c.inkTertiary,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            if (o.note.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                o.note,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: c.inkTertiary,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      Icon(
                        Icons.edit_outlined,
                        size: 16,
                        color: c.inkTertiary.withValues(alpha: 0.7),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _pill(DuwuColors c, String text, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 11, color: fg, fontWeight: FontWeight.w500),
      ),
    );
  }

  Widget _buildBottomBar(DuwuColors c, bool busy) {
    final needStickerCount =
        _rows.where((r) => r.selected && r.imageUrl.isEmpty).length;
    return Container(
      padding: EdgeInsets.fromLTRB(
        20,
        12,
        20,
        MediaQuery.of(context).padding.bottom + 14,
      ),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.hairline, width: 0.6)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (needStickerCount > 0) ...[
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '导入时自动生成手绘贴纸',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          color: c.ink,
                        ),
                      ),
                      Text(
                        _generateStickers
                            ? '每件约需 6–10 秒，统一模切贴纸画风'
                            : '关闭后 1 秒极速入库，之后可在详情里再补画',
                        style: TextStyle(fontSize: 11.5, color: c.inkTertiary),
                      ),
                    ],
                  ),
                ),
                Switch.adaptive(
                  value: _generateStickers,
                  activeTrackColor: c.actionBg,
                  onChanged: busy
                      ? null
                      : (v) => setState(() => _generateStickers = v),
                ),
              ],
            ),
            const SizedBox(height: 10),
          ],
          SizedBox(
            width: double.infinity,
            height: 48,
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: c.actionBg,
                foregroundColor: c.actionFg,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              onPressed: busy || _selectedCount == 0 ? null : _importSelected,
              child: Text(
                _selectedCount == 0
                    ? '请勾选需要导入的物品'
                    : '导入已选 $_selectedCount 件（${formatMoney(_selectedTotal)}）',
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
