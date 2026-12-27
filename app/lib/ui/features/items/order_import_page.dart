import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../data/services/api_client.dart';
import '../../../domain/models/item.dart';
import '../../core/form_validation.dart';
import '../../core/formatters.dart';
import '../../core/sheet_resource_scope.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../app_view_model.dart';
import '../settings/settings_page.dart';
import 'private_catalog_route.dart';

/// Detects whether clipboard / pasted text looks like a share page or share copy
/// from common Chinese e-commerce platforms (JD, Taobao/Tmall, Xiaohongshu,
/// Dewu, Pinduoduo, Douyin Mall, plus Xianyu / Zhuanzhuan). Returns the
/// normalized platform name or `null` if the text does not look like an
/// e-commerce share link/copy.
String? detectEcommerceSharePlatform(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  final lower = text.toLowerCase();

  final hasUrl = lower.contains('http://') || lower.contains('https://');
  final hasShareCue =
      hasUrl ||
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

  // 0. High-priority platform disambiguation before generic short-link domains
  // (e.g. Xianyu shares frequently use m.tb.cn URLs).
  if (hasShareCue &&
      (lower.contains('闲鱼') ||
          lower.contains('goofish.com') ||
          lower.contains('2.taobao.com'))) {
    return '闲鱼';
  }

  // 1. Direct known domain matches (always high confidence)
  const domainRules = <(List<String>, String)>[
    (['xhslink.com', 'xiaohongshu.com', 'xhsdiscover://'], '小红书'),
    (['jd.com', '3.cn', 'jingdong.com'], '京东'),
    (['taobao.com', 'tmall.com', 'tb.cn'], '淘宝'),
    (['dewu.com', 'poizon.com', 'dw4.co'], '得物'),
    (['yangkeduo.com', 'pinduoduo.com'], '拼多多'),
    (['douyin.com', 'iesdouyin.com', 'jinritemai.com'], '抖音商城'),
    (['goofish.com', '2.taobao.com'], '闲鱼'),
    (['zhuanzhuan.com'], '转转'),
    (['amazon.cn', 'amazon.com', 'amzn.to'], '亚马逊'),
    (['weidian.com', 'k.youshop10.com'], '微店'),
  ];
  for (final (domains, platform) in domainRules) {
    for (final d in domains) {
      if (lower.contains(d)) return platform;
    }
  }

  // 2. Platform keyword + share-copy / URL cues (handles short口令 without URL)
  if (!hasShareCue) return null;

  const keywordRules = <(List<String>, String)>[
    (['小红书', '小红书app'], '小红书'),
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

/// Validates manual order edit inputs using shared price and date rules.
({String? nameError, PriceValidationResult price, DateValidationResult date})
validateOrderEditInput(
  String name,
  String priceRaw,
  String dateRaw, {
  DateTime? now,
}) => (
  nameError: name.trim().isEmpty ? '请填写物品名称' : null,
  price: parseItemPriceInput(priceRaw),
  date: parsePurchaseDateInput(dateRaw, now: now),
);

/// Builds a batch dedup key retaining cents and guarding non-finite prices.
String orderDedupKey(String name, double price, String purchaseDate) {
  final normName = name.toLowerCase().replaceAll(
    RegExp(r'[\s\-_/（）()【】\[\]]+'),
    '',
  );
  final shortName = normName.length > 12 ? normName.substring(0, 12) : normName;
  final priceKey = !price.isFinite
      ? 'invalid'
      : (price.abs() < 0.005 ? '0.00' : price.toStringAsFixed(2));
  return '$shortName|$priceKey|$purchaseDate';
}

/// Formats a user-facing Chinese failure summary for batch order imports.
String formatOrderImportFailureNotice(int imported, int failed, String error) =>
    imported > 0
    ? '已导入 $imported 件，$failed 件失败（$error），已保留草稿，可直接重试剩余条目'
    : '导入失败（$error），草稿已保留，请检查后重试';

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
  String? draftItemId, lastError;
  bool imported = false;
}

typedef EcommerceImportPage = OrderImportPage;

class OrderImportPage extends StatefulWidget {
  const OrderImportPage({
    super.key,
    required this.vm,
    this.initialShareText,
    this.initialHidden = false,
  });

  final AppViewModel vm;
  final String? initialShareText;
  final bool initialHidden;

  @override
  State<OrderImportPage> createState() => _OrderImportPageState();
}

class _OrderImportPageState extends State<OrderImportPage> {
  static const _supportedPlatforms = ['京东', '淘宝', '小红书', '得物', '拼多多', '抖音商城'];

  final List<_DraftOrderRow> _rows = [];
  final _linkCtrl = TextEditingController();

  bool _parsing = false;
  bool _importing = false;
  bool _generateStickers = true;
  bool _showLinkComposer = false;
  int _progressDone = 0;
  int _progressTotal = 0;
  int _importedSessionCount = 0;
  String _progressLabel = '';
  String? _notice;
  String? _detectedPlatform;
  bool _needsKey = false;
  bool _routePopped = false;
  bool _watchedRoutePop = false;
  VoidCallback? _unregisterShortcutBlocker;

  @override
  void initState() {
    super.initState();
    _unregisterShortcutBlocker = ShortcutNavigationGuard.registerBlocker(
      () => mounted && !_routePopped,
    );
    final initial = widget.initialShareText?.trim() ?? '';
    if (initial.isNotEmpty) {
      // Prefill only; never auto-read clipboard or auto-submit share text.
      _linkCtrl.text = initial;
      _detectedPlatform = detectEcommerceSharePlatform(initial);
      _notice = _detectedPlatform != null
          ? '已预填「$_detectedPlatform」分享内容，核对后点「解析商品」'
          : '已预填分享内容，请确认为商品链接或口令后再点「解析商品」';
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_watchedRoutePop) {
      final route = ModalRoute.of(context);
      if (route != null) {
        _watchedRoutePop = true;
        route.popped.whenComplete(() => _routePopped = true);
      }
    }
  }

  @override
  void dispose() {
    _unregisterShortcutBlocker?.call();
    _linkCtrl.dispose();
    super.dispose();
  }

  int get _selectedCount =>
      _rows.where((r) => r.selected && !r.imported).length;

  double get _selectedTotal => _rows
      .where((r) => r.selected && !r.imported)
      .fold(
        0.0,
        (s, r) =>
            s +
            (r.order.price.isFinite && r.order.price >= 0
                ? r.order.price
                : 0.0),
      );

  String _dedupKey(ParsedOrderItem o) =>
      orderDedupKey(o.name, o.price, o.purchaseDate);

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

  Future<void> _pasteFromClipboard() async {
    if (_parsing || _importing) return;
    try {
      final clip = await Clipboard.getData(Clipboard.kTextPlain);
      if (!mounted) return;
      final raw = clip?.text?.trim() ?? '';
      if (raw.isEmpty) {
        setState(() {
          _needsKey = false;
          _notice = '剪贴板为空，请先复制商品分享链接或口令，或直接手动输入';
        });
        return;
      }

      final platform = detectEcommerceSharePlatform(raw);
      setState(() {
        _linkCtrl.text = raw;
        _linkCtrl.selection = TextSelection.collapsed(offset: raw.length);
        _detectedPlatform = platform;
        _needsKey = false;
        _notice = platform != null
            ? '已粘贴「$platform」分享内容，核对后点「解析商品」'
            : '已粘贴剪贴板内容，请确认为商品链接或口令后再点「解析商品」';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _needsKey = false;
        _notice = '无法读取剪贴板，请检查系统权限或在输入框中手动粘贴';
      });
    }
  }

  Future<void> _parseLinkText(String rawText) async {
    if (_parsing || _importing) return;
    final cleaned = rawText.trim();
    if (cleaned.isEmpty) {
      setState(() {
        _needsKey = false;
        _notice = '请先粘贴或输入电商分享链接或口令';
      });
      return;
    }

    if (!widget.vm.serverConfig.isConfigured) {
      setState(() {
        _needsKey = true;
        _notice = '请先绑定个人服务器并配置 Gemini API Key，才能将链接发往服务器解析';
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
          ? '正在解析「$platform」商品链接并生成卡片...'
          : '正在解析商品链接并生成卡片...';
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
        price: res.price.isFinite && res.price >= 0 ? res.price : 0.0,
        purchaseDate: today,
        platform: res.platform.isNotEmpty ? res.platform : (platform ?? '其他'),
        orderStatus: 'completed',
        isConsumable: false,
        room: res.room.isEmpty ? '书房' : res.room,
        container: res.container.isEmpty ? '待整理' : res.container,
        note: res.reason,
      );

      final key = _dedupKey(order);
      final dupInBatch = _rows.any((r) => _dedupKey(r.order) == key);
      final inLib = _existsInLibrary(order);
      final previewImg = res.stickerUrl.isNotEmpty
          ? res.stickerUrl
          : res.imageUrl;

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
        final sourceHint = res.contentFetched && res.imageFetched
            ? '已解析商品页图文与实拍图并生成同款手绘贴纸'
            : '已完成商品解析';
        if (res.warning.isNotEmpty) {
          _notice = res.warning;
        } else if (dupInBatch) {
          _notice = '该商品已在待导入列表中，可直接核对后导入';
        } else {
          _notice = '$sourceHint · 点击卡片可微调价格、日期或存放位置';
        }
      });
    } catch (e) {
      if (!mounted) return;
      final needsKey = isMissingAiKeyError(e);
      setState(() {
        _parsing = false;
        _needsKey = needsKey;
        _notice = needsKey
            ? '尚未配置 Gemini API Key，请先在设置中填入'
            : formatItemSaveError(e, fallback: '商品解析未成功，请确认链接完整或改用外部「图片识别」');
      });
    }
  }

  void _selectAllValid() {
    setState(() {
      for (final row in _rows) {
        if (!row.imported) {
          row.selected = !row.order.isCancelled && !row.order.isConsumable;
        }
      }
    });
  }

  void _clearSelection() {
    setState(() {
      for (final row in _rows) {
        if (!row.imported) row.selected = false;
      }
    });
  }

  Future<void> _editRow(_DraftOrderRow row) async {
    if (_parsing || _importing || row.imported) return;
    final c = context.g;
    final nameCtrl = TextEditingController(text: row.order.name);
    final priceCtrl = TextEditingController(
      text: formatPriceInput(row.order.price),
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
    String? nameErr, priceErr, dateErr;

    final updated = await showModalBottomSheet<(ParsedOrderItem, bool)>(
      context: context,
      isScrollControlled: true,
      backgroundColor: c.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return SheetResourceScope(
          disposables: [
            nameCtrl,
            priceCtrl,
            dateCtrl,
            platformCtrl,
            roomCtrl,
            containerCtrl,
          ],
          child: StatefulBuilder(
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
                        onChanged: (v) {
                          if (nameErr != null && v.trim().isNotEmpty) {
                            setModalState(() => nameErr = null);
                          }
                        },
                        style: TextStyle(fontSize: 14.5, color: c.ink),
                        decoration: _inputDeco(c, '物品名称', errorText: nameErr),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: TextField(
                              controller: priceCtrl,
                              onChanged: (v) {
                                if (priceErr != null &&
                                    parseItemPriceInput(v).isValid) {
                                  setModalState(() => priceErr = null);
                                }
                              },
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              style: TextStyle(fontSize: 14.5, color: c.ink),
                              decoration: _inputDeco(
                                c,
                                '实付价 (¥)',
                                errorText: priceErr,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: dateCtrl,
                              onChanged: (v) {
                                if (dateErr != null &&
                                    parsePurchaseDateInput(v).isValid) {
                                  setModalState(() => dateErr = null);
                                }
                              },
                              style: TextStyle(fontSize: 14.5, color: c.ink),
                              decoration: _inputDeco(
                                c,
                                '购入日期 YYYY-MM-DD',
                                errorText: dateErr,
                              ),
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
                        decoration: _inputDeco(
                          c,
                          '购买平台（京东 / 淘宝 / 小红书 / 得物 / 拼多多 / 抖音商城）',
                        ),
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
                          style: TextStyle(
                            fontSize: 11.5,
                            color: c.inkTertiary,
                          ),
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
                            final v = validateOrderEditInput(
                              nameCtrl.text,
                              priceCtrl.text,
                              dateCtrl.text,
                            );
                            if (v.nameError != null ||
                                !v.price.isValid ||
                                !v.date.isValid) {
                              setModalState(() {
                                nameErr = v.nameError;
                                priceErr = v.price.error;
                                dateErr = v.date.error;
                              });
                              return;
                            }
                            Navigator.pop(ctx, (
                              row.order.copyWith(
                                name: nameCtrl.text.trim(),
                                price: v.price.value!,
                                purchaseDate: v.date.value!,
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
                            ));
                          },
                          child: const Text('确认修改'),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );

    if (updated != null && mounted) {
      setState(() {
        row.order = updated.$1;
        row.hidden = updated.$2;
        row.selected = true;
        row.lastError = null;
      });
    }
  }

  InputDecoration _inputDeco(DuwuColors c, String label, {String? errorText}) {
    return InputDecoration(
      labelText: label,
      labelStyle: TextStyle(fontSize: 12.5, color: c.inkTertiary),
      errorText: errorText,
      errorMaxLines: 2,
      errorStyle: TextStyle(fontSize: 11.5, color: c.crimson),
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
    if (_importing || _parsing) return;
    final targets = _rows.where((r) => r.selected && !r.imported).toList();
    if (targets.isEmpty) return;

    setState(() {
      _importing = true;
      _notice = null;
      _progressDone = 0;
      _progressTotal = targets.length;
      _progressLabel = '准备导入 ${targets.length} 件物品...';
    });

    final today = formatTodayIso();
    final baseTs = DateTime.now().millisecondsSinceEpoch;
    int importedCount = 0;
    int failedCount = 0;
    int stickerCount = 0;
    String lastErr = '';

    try {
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

        final check = validateOrderEditInput(
          o.name,
          o.price == 0 ? '0' : (o.price.isFinite ? '${o.price}' : 'NaN'),
          o.purchaseDate.isEmpty ? today : o.purchaseDate,
        );
        final rowErr = check.nameError ?? check.price.error ?? check.date.error;
        if (rowErr != null) {
          failedCount++;
          lastErr = row.lastError = rowErr;
          continue;
        }
        final name = o.name.trim();

        String imageUrl = row.imageUrl;
        if (hasPreparedImage) {
          stickerCount++;
        } else if (_generateStickers) {
          try {
            imageUrl = await widget.vm.generateSticker(
              name: name,
              brand: o.brand,
              category: o.category,
            );
            if (imageUrl.isNotEmpty) {
              row.imageUrl = imageUrl;
              stickerCount++;
            }
          } catch (_) {
            // Non-fatal: still import the item even if one sticker fails
          }
        }

        final cat = widget.vm.itemCategories.contains(o.category)
            ? o.category
            : '生活';
        // Reuse a stable ID per draft row so retrying never creates duplicates.
        final itemId = row.draftItemId ??= 'it_${baseTs}_$i';
        final item = AssetItem(
          id: itemId,
          name: name,
          brand: o.brand.isEmpty ? '自选' : o.brand,
          category: cat,
          price: check.price.value!,
          purchaseDate: check.date.value!,
          status: ItemStatus.active,
          room: o.room.isEmpty ? '书房' : o.room,
          container: o.container.isEmpty ? '待整理' : o.container,
          channel: o.platform,
          note: o.note,
          imageUrl: imageUrl,
          hidden: row.hidden,
        );
        try {
          await widget.vm.saveItem(item);
          row.imported = true;
          row.selected = false;
          row.lastError = null;
          importedCount++;
        } catch (e) {
          failedCount++;
          lastErr = row.lastError = formatItemSaveError(e);
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          _importing = false;
          _progressDone = targets.length;
          _importedSessionCount += importedCount;
          if (failedCount > 0) {
            _notice = formatOrderImportFailureNotice(
              importedCount,
              failedCount,
              lastErr,
            );
          }
        });
      }
    }

    if (!mounted || failedCount > 0) return;

    final summary = stickerCount > 0
        ? '已成功导入 $importedCount 件物品（含 $stickerCount 张配图）'
        : '已成功导入 $importedCount 件物品';
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(summary)));
    finishCatalogRoute(context, _importedSessionCount);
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
          '电商链接导入',
          style: TextStyle(
            fontSize: 16.5,
            fontWeight: FontWeight.w600,
            color: c.ink,
          ),
        ),
        actions: [
          if (_rows.isNotEmpty && !busy)
            TextButton(
              onPressed: () =>
                  setState(() => _showLinkComposer = !_showLinkComposer),
              child: Text(
                _showLinkComposer ? '收起' : '再贴链接',
                style: TextStyle(fontSize: 13.5, color: c.ink),
              ),
            ),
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
                        color: _needsKey
                            ? c.ochre
                            : (_rows.any((r) => r.lastError != null)
                                  ? c.crimson
                                  : c.inkSecondary),
                      ),
                    ),
                  ),
                  if (_needsKey) ...[
                    const SizedBox(width: 8),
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
                ],
              ),
            ),

          if (_rows.isNotEmpty && _showLinkComposer)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: _buildLinkCard(c, busy, compact: true),
            ),

          Expanded(
            child: _rows.isEmpty
                ? _buildEmptyWorkspace(c, busy)
                : _buildList(c, busy),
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
      children: [_buildLinkCard(c, busy, compact: false)],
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
            crossAxisAlignment: CrossAxisAlignment.start,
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
                      '电商链接 / 口令导入',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: c.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '仅在点「解析商品」时将输入框内容发往你的服务器并经 Gemini 解析',
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.35,
                        color: c.inkTertiary,
                      ),
                    ),
                  ],
                ),
              ),
              if (_detectedPlatform != null) ...[
                const SizedBox(width: 8),
                _pill(
                  c,
                  _detectedPlatform!,
                  c.sage.withValues(alpha: 0.14),
                  c.sage,
                ),
              ],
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
            minLines: 2,
            maxLines: 4,
            style: TextStyle(fontSize: 13.5, color: c.ink),
            onChanged: (v) {
              final next = detectEcommerceSharePlatform(v);
              if (next != _detectedPlatform) {
                setState(() => _detectedPlatform = next);
              }
            },
            decoration: InputDecoration(
              hintText: '粘贴京东 / 淘宝 / 小红书 / 得物 / 拼多多 / 抖音商城分享链接或口令…',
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
                child: FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    backgroundColor: c.surfaceSubtle,
                    foregroundColor: c.ink,
                    minimumSize: const Size(0, 40),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: busy ? null : _pasteFromClipboard,
                  icon: const Icon(Icons.content_paste_rounded, size: 16),
                  label: const Text(
                    '粘贴',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: c.actionBg,
                    foregroundColor: c.actionFg,
                    minimumSize: const Size(0, 40),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: busy ? null : () => _parseLinkText(_linkCtrl.text),
                  icon: const Icon(Icons.auto_awesome_outlined, size: 16),
                  label: const Text(
                    '解析商品',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildList(DuwuColors c, bool busy) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
          child: SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                Text(
                  '共 ${_rows.length} 件 · 已选 $_selectedCount 件',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: c.inkSecondary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Wrap(
                  children: [
                    TextButton(
                      onPressed: busy ? null : _selectAllValid,
                      style: TextButton.styleFrom(foregroundColor: c.ink),
                      child: const Text(
                        '全选有效',
                        style: TextStyle(fontSize: 12.5),
                      ),
                    ),
                    TextButton(
                      onPressed: busy ? null : _clearSelection,
                      style: TextButton.styleFrom(
                        foregroundColor: c.inkSecondary,
                      ),
                      child: const Text(
                        '清空勾选',
                        style: TextStyle(fontSize: 12.5),
                      ),
                    ),
                  ],
                ),
              ],
            ),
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
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 12,
                ),
                child: InkWell(
                  onTap: (busy || row.imported) ? null : () => _editRow(row),
                  borderRadius: BorderRadius.circular(14),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Checkbox(
                        value: row.imported || row.selected,
                        activeColor: c.actionBg,
                        checkColor: c.actionFg,
                        visualDensity: VisualDensity.compact,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(5),
                        ),
                        onChanged: (busy || row.imported)
                            ? null
                            : (v) => setState(() => row.selected = v ?? false),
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
                                _pill(
                                  c,
                                  o.platform,
                                  c.surfaceSubtle,
                                  c.inkSecondary,
                                ),
                                _pill(
                                  c,
                                  o.category,
                                  c.surfaceSubtle,
                                  c.inkTertiary,
                                ),
                                if (row.hidden)
                                  _pill(
                                    c,
                                    '隐藏',
                                    c.surfaceSubtle,
                                    c.inkSecondary,
                                  ),
                                if (row.imported)
                                  _pill(
                                    c,
                                    '已导入',
                                    c.sage.withValues(alpha: 0.14),
                                    c.sage,
                                  ),
                                if (row.lastError != null)
                                  _pill(
                                    c,
                                    '导入失败',
                                    c.crimson.withValues(alpha: 0.14),
                                    c.crimson,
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
                              ),
                            ),
                            const SizedBox(height: 4),
                            Wrap(
                              spacing: 10,
                              runSpacing: 2,
                              crossAxisAlignment: WrapCrossAlignment.center,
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
                                  Text(
                                    o.brand,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: c.inkTertiary,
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
                            if (row.lastError != null) ...[
                              const SizedBox(height: 4),
                              Text(
                                row.lastError!,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: c.crimson,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (!row.imported)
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
    final needStickerCount = _rows
        .where((r) => r.selected && !r.imported && r.imageUrl.isEmpty)
        .length;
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
                _importing
                    ? '导入中...'
                    : (_selectedCount == 0
                          ? '请勾选需要导入的物品'
                          : '导入已选 $_selectedCount 件（${formatMoney(_selectedTotal)}）'),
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
