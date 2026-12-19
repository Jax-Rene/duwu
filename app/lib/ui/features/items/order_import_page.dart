import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../data/services/api_client.dart';
import '../../../domain/models/item.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../app_view_model.dart';
import '../settings/settings_page.dart';

class _DraftOrderRow {
  _DraftOrderRow({
    required this.order,
    required this.selected,
    required this.isDuplicateInLibrary,
  });

  ParsedOrderItem order;
  bool selected;
  final bool isDuplicateInLibrary;
}

class OrderImportPage extends StatefulWidget {
  const OrderImportPage({super.key, required this.vm});

  final AppViewModel vm;

  @override
  State<OrderImportPage> createState() => _OrderImportPageState();
}

class _OrderImportPageState extends State<OrderImportPage> {
  final List<_DraftOrderRow> _rows = [];
  bool _parsing = false;
  bool _importing = false;
  bool _generateStickers = true;
  int _progressDone = 0;
  int _progressTotal = 0;
  String _progressLabel = '';
  String? _notice;
  bool _needsKey = false;

  int get _selectedCount => _rows.where((r) => r.selected).length;

  double get _selectedTotal => _rows
      .where((r) => r.selected)
      .fold(0.0, (sum, r) => sum + r.order.price);

  String _dedupKey(ParsedOrderItem o) {
    final normName = o.name
        .toLowerCase()
        .replaceAll(RegExp(r'[\s\-_/（）()【】\[\]]+'), '');
    final shortName = normName.length > 12 ? normName.substring(0, 12) : normName;
    return '$shortName|${o.price.round()}|${o.purchaseDate}';
  }

  bool _existsInLibrary(ParsedOrderItem o) {
    final norm = o.name.trim().toLowerCase();
    for (final existing in widget.vm.allItems) {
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

  Future<void> _pickAndParseScreenshots() async {
    if (!widget.vm.serverConfig.isConfigured) {
      setState(() {
        _needsKey = true;
        _notice = '请先绑定个人服务器并配置 Gemini API Key，即可解析订单截图';
      });
      return;
    }

    final picker = ImagePicker();
    final picked = await picker.pickMultiImage(
      maxWidth: 1600,
      imageQuality: 88,
    );
    if (picked.isEmpty) return;

    setState(() {
      _parsing = true;
      _progressDone = 0;
      _progressTotal = picked.length;
      _progressLabel = '正在解析第 1 / ${picked.length} 张订单截图...';
      _notice = null;
      _needsKey = false;
    });

    final seenKeys = _rows.map((r) => _dedupKey(r.order)).toSet();
    int newlyAdded = 0;
    int skippedDup = 0;
    int failedShots = 0;
    String lastErr = '';

    for (var i = 0; i < picked.length; i++) {
      if (!mounted) return;
      setState(() {
        _progressDone = i;
        _progressLabel =
            '正在解析第 ${i + 1} / ${picked.length} 张截图（已提取 ${_rows.length} 笔）...';
      });

      try {
        final res = await widget.vm.parseOrderScreenshot(File(picked[i].path));
        if (!mounted) return;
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
      _progressDone = picked.length;
      if (_needsKey) {
        _notice = '尚未配置 Gemini API Key，请先在设置中填入';
      } else if (newlyAdded == 0 && failedShots > 0) {
        _notice = '订单截图解析失败：$lastErr';
      } else {
        final parts = <String>['本次新增识别 $newlyAdded 笔订单'];
        if (skippedDup > 0) parts.add('自动合并 $skippedDup 条重复项');
        if (failedShots > 0) parts.add('$failedShots 张截图未识别出订单');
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
    String category = kItemCategories.contains(row.order.category)
        ? row.order.category
        : '生活';

    final updated = await showModalBottomSheet<ParsedOrderItem>(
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
                  TextField(
                    controller: platformCtrl,
                    style: TextStyle(fontSize: 14.5, color: c.ink),
                    decoration: _inputDeco(c, '购买平台（京东 / 转转 / 淘宝…）'),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: kItemCategories.map((cat) {
                      final active = cat == category;
                      return ChoiceChip(
                        label: Text(cat),
                        selected: active,
                        onSelected: (_) => setModalState(() => category = cat),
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
                  const SizedBox(height: 16),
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
                            double.tryParse(priceCtrl.text.trim()) ?? row.order.price;
                        final date = dateCtrl.text.trim();
                        Navigator.pop(
                          ctx,
                          row.order.copyWith(
                            name: name,
                            price: price,
                            purchaseDate: date,
                            platform: platformCtrl.text.trim().isEmpty
                                ? row.order.platform
                                : platformCtrl.text.trim(),
                            category: category,
                          ),
                        );
                      },
                      child: const Text('确认修改'),
                    ),
                  ),
                ],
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

    if (updated != null && mounted) {
      setState(() {
        row.order = updated;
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
      final o = targets[i].order;
      setState(() {
        _progressDone = i;
        _progressLabel = _generateStickers
            ? '正在导入第 ${i + 1} / ${targets.length} 件 · 为「${o.name}」绘制贴纸...'
            : '正在导入第 ${i + 1} / ${targets.length} 件 · ${o.name}...';
      });

      String stickerUrl = '';
      if (_generateStickers) {
        try {
          stickerUrl = await widget.vm.generateSticker(
            name: o.name,
            brand: o.brand,
            category: o.category,
          );
          if (stickerUrl.isNotEmpty) stickerCount++;
        } catch (_) {
          // Non-fatal: still import the item even if one sticker fails
        }
      }

      final cat = kItemCategories.contains(o.category) ? o.category : '生活';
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
        imageUrl: stickerUrl,
      );
      await widget.vm.saveItem(item);
      importedCount++;
    }

    if (!mounted) return;
    setState(() {
      _importing = false;
      _progressDone = targets.length;
    });

    final summary = _generateStickers
        ? '已成功导入 $importedCount 件物品（生成 $stickerCount 张手绘贴纸）'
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
          '订单截图批量导入',
          style: TextStyle(
            fontSize: 16.5,
            fontWeight: FontWeight.w600,
            color: c.ink,
          ),
        ),
        actions: [
          if (_rows.isNotEmpty && !busy)
            TextButton(
              onPressed: _pickAndParseScreenshots,
              child: Text(
                '追加截图',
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

          Expanded(
            child: _rows.isEmpty ? _buildEmptyState(c, busy) : _buildList(c),
          ),

          if (_rows.isNotEmpty) _buildBottomBar(c, busy),
        ],
      ),
    );
  }

  Widget _buildEmptyState(DuwuColors c, bool busy) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 40),
      children: [
        HairlineCard(
          radius: 20,
          padding: const EdgeInsets.all(22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: c.surfaceSubtle,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      Icons.receipt_long_outlined,
                      size: 20,
                      color: c.ink,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '京东 · 转转 · 淘宝 · 闲鱼',
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w600,
                            color: c.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '支持一次多选订单列表截图或长截图',
                          style: TextStyle(fontSize: 12.5, color: c.inkTertiary),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              _tipLine(c, '1. 在京东「我的订单」或转转「我买到的」直接截几张图（支持滚动长截图）'),
              const SizedBox(height: 8),
              _tipLine(c, '2. AI 自动拆出每笔订单的实付价、购入日期与平台，清洗促销词'),
              const SizedBox(height: 8),
              _tipLine(c, '3. 自动跳过已退款/日用耗材，并跨图去重与对比库内已有物品'),
              const SizedBox(height: 22),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: c.actionBg,
                    foregroundColor: c.actionFg,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: busy ? null : _pickAndParseScreenshots,
                  icon: const Icon(Icons.photo_library_outlined, size: 18),
                  label: const Text(
                    '从相册选择订单截图（可多选）',
                    style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _tipLine(DuwuColors c, String text) {
    return Text(
      text,
      style: TextStyle(fontSize: 13, height: 1.45, color: c.inkSecondary),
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
                '共 ${_rows.length} 笔 · 已选 $_selectedCount 件',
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
                      const SizedBox(width: 4),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                _pill(c, o.platform, c.surfaceSubtle, c.inkSecondary),
                                const SizedBox(width: 6),
                                _pill(c, o.category, c.surfaceSubtle, c.inkTertiary),
                                if (o.isCancelled) ...[
                                  const SizedBox(width: 6),
                                  _pill(
                                    c,
                                    '已退款/取消',
                                    c.crimson.withValues(alpha: 0.12),
                                    c.crimson,
                                  ),
                                ],
                                if (o.isConsumable) ...[
                                  const SizedBox(width: 6),
                                  _pill(
                                    c,
                                    '耗材',
                                    c.ochre.withValues(alpha: 0.14),
                                    c.ochre,
                                  ),
                                ],
                                if (row.isDuplicateInLibrary) ...[
                                  const SizedBox(width: 6),
                                  _pill(
                                    c,
                                    '库内疑似已有',
                                    c.ochre.withValues(alpha: 0.14),
                                    c.ochre,
                                  ),
                                ],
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
                                  Text(
                                    o.brand,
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
