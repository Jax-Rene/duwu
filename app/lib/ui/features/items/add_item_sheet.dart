import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../domain/models/item.dart';
import '../../../domain/models/wish.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../app_view_model.dart';
import '../settings/settings_page.dart';
import 'order_import_page.dart';

Future<void> showAddItemSheet(
  BuildContext context,
  AppViewModel vm, {
  AssetItem? initialItem,
  WishItem? fulfillingWish,
  File? initialPhotoFile,
  bool initialHidden = false,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: context.g.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
    ),
    builder: (_) => _AddItemSheetBody(
      vm: vm,
      initialItem: initialItem,
      fulfillingWish: fulfillingWish,
      initialPhotoFile: initialPhotoFile,
      initialHidden: initialHidden,
    ),
  );
}

class _AddItemSheetBody extends StatefulWidget {
  const _AddItemSheetBody({
    required this.vm,
    this.initialItem,
    this.fulfillingWish,
    this.initialPhotoFile,
    this.initialHidden = false,
  });

  final AppViewModel vm;
  final AssetItem? initialItem;
  final WishItem? fulfillingWish;
  final File? initialPhotoFile;
  final bool initialHidden;

  @override
  State<_AddItemSheetBody> createState() => _AddItemSheetBodyState();
}

class _AddItemSheetBodyState extends State<_AddItemSheetBody> {
  final _priceCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  final _brandCtrl = TextEditingController();
  final _roomCtrl = TextEditingController(text: '书房');
  final _containerCtrl = TextEditingController(text: '桌面');
  final _channelCtrl = TextEditingController();
  final _serialCtrl = TextEditingController();
  final _maintDaysCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();

  String _category = kItemCategories.first;
  String _purchaseDate = formatTodayIso();
  String _warrantyEnd = '';
  String _selectedImage = '';
  String _stickerUrl = '';
  String _originalUrl = '';
  bool _useSticker = true;
  bool _hidden = false;

  bool _aiWorking = false;
  String _aiProgressLabel = '';
  String? _aiNotice;
  bool _aiNeedsKey = false;
  bool _saving = false;

  bool get _isEditing => widget.initialItem != null;

  @override
  void initState() {
    super.initState();
    final cats = widget.vm.itemCategories;
    if (cats.isNotEmpty) _category = cats.first;

    final it = widget.initialItem;
    final wish = widget.fulfillingWish;
    _hidden = it?.hidden ?? widget.initialHidden;
    if (it != null) {
      if (it.price > 0) {
        _priceCtrl.text = it.price == it.price.roundToDouble()
            ? it.price.round().toString()
            : it.price.toStringAsFixed(2);
      }
      _nameCtrl.text = it.name;
      _brandCtrl.text = it.brand;
      _roomCtrl.text = it.room;
      _containerCtrl.text = it.container;
      _channelCtrl.text = it.channel;
      _serialCtrl.text = it.serialNumber;
      if (it.maintenanceDays > 0) {
        _maintDaysCtrl.text = it.maintenanceDays.toString();
      }
      _noteCtrl.text = it.note;
      if (cats.contains(it.category)) {
        _category = it.category;
      }
      if (it.purchaseDate.isNotEmpty) {
        _purchaseDate = it.purchaseDate;
      }
      _warrantyEnd = it.warrantyEnd;
      _selectedImage = it.imageUrl;
      _stickerUrl = it.imageUrl;
    } else if (wish != null) {
      if (wish.price > 0) {
        _priceCtrl.text = wish.price == wish.price.roundToDouble()
            ? wish.price.round().toString()
            : wish.price.toStringAsFixed(2);
      }
      _nameCtrl.text = wish.name;
      _brandCtrl.text = wish.brand == '心愿' ? '' : wish.brand;
      _channelCtrl.text = '心愿单转入';
      _noteCtrl.text = wish.reason;
      if (cats.contains(wish.category)) {
        _category = wish.category;
      }
      _selectedImage = wish.imageUrl;
      _stickerUrl = wish.imageUrl;
    }

    if (widget.initialPhotoFile != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _recognizeFile(widget.initialPhotoFile!);
      });
    }
  }

  @override
  void dispose() {
    _priceCtrl.dispose();
    _nameCtrl.dispose();
    _brandCtrl.dispose();
    _roomCtrl.dispose();
    _containerCtrl.dispose();
    _channelCtrl.dispose();
    _serialCtrl.dispose();
    _maintDaysCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _captureAndRecognize(ImageSource source) async {
    final picker = ImagePicker();
    final xfile = await picker.pickImage(
      source: source,
      maxWidth: 1600,
      imageQuality: 88,
    );
    if (xfile == null) return;
    await _recognizeFile(File(xfile.path));
  }

  Future<void> _recognizeFile(File file) async {
    setState(() {
      _selectedImage = 'file:${file.path}';
      _originalUrl = 'file:${file.path}';
      _stickerUrl = '';
      _useSticker = true;
      _aiWorking = true;
      _aiProgressLabel = '正在识别物品并绘制手绘贴图...';
      _aiNotice = null;
      _aiNeedsKey = false;
    });

    if (!widget.vm.serverConfig.isConfigured) {
      setState(() {
        _aiWorking = false;
        _aiNeedsKey = true;
        _aiNotice = '请先绑定个人服务器并配置 Gemini API Key，即可自动识物与手绘';
      });
      return;
    }

    try {
      final res = await widget.vm.recognizePhoto(file);
      if (!mounted) return;
      final cats = widget.vm.itemCategories;
      setState(() {
        if (res.name.isNotEmpty && (!_isEditing || _nameCtrl.text.trim().isEmpty)) {
          _nameCtrl.text = res.name;
        }
        if (res.brand.isNotEmpty && (!_isEditing || _brandCtrl.text.trim().isEmpty)) {
          _brandCtrl.text = res.brand;
        }
        if (cats.contains(res.category) && !_isEditing) {
          _category = res.category;
        }
        if (res.estimatedPrice > 0 && (!_isEditing || _priceCtrl.text.trim().isEmpty)) {
          _priceCtrl.text = res.estimatedPrice.round().toString();
        }
        if (res.purchaseDate.isNotEmpty && !_isEditing) {
          _purchaseDate = res.purchaseDate;
        }
        if (res.channel.isNotEmpty && (!_isEditing || _channelCtrl.text.trim().isEmpty)) {
          _channelCtrl.text = res.channel;
        }
        if (res.room.isNotEmpty && !_isEditing) _roomCtrl.text = res.room;
        if (res.container.isNotEmpty && !_isEditing) {
          _containerCtrl.text = res.container;
        }
        if (res.note.isNotEmpty && (!_isEditing || _noteCtrl.text.trim().isEmpty)) {
          _noteCtrl.text = res.note;
        }

        _originalUrl = res.originalUrl.isNotEmpty ? res.originalUrl : _originalUrl;
        _stickerUrl = res.stickerUrl;
        _useSticker = _stickerUrl.isNotEmpty;
        _selectedImage = _useSticker ? _stickerUrl : _originalUrl;
        final dateHint = res.purchaseDate.isNotEmpty
            ? '（含购入日期 ${res.purchaseDate}）'
            : '';
        _aiNotice = res.warning.isNotEmpty
            ? res.warning
            : (_isEditing
                ? '已更新手绘贴图（保留你原有的价格与日期，点保存生效）'
                : '已自动填好信息$dateHint并生成手绘贴图，核对后直接保存即可');
      });
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString();
      // Fallback: still upload raw photo so user doesn't lose the picture
      final uploaded = await widget.vm.uploadPhoto(file);
      if (!mounted) return;
      setState(() {
        if (uploaded != null) {
          _originalUrl = uploaded;
          _selectedImage = uploaded;
        }
        _aiNeedsKey = msg.contains('412') || msg.contains('GEMINI_API_KEY');
        _aiNotice = _aiNeedsKey
            ? '尚未配置 Gemini API Key，先在设置中填入即可开启 AI 识物与手绘'
            : 'AI 识别暂未成功（已保留原图）：$msg';
      });
    } finally {
      if (mounted) setState(() => _aiWorking = false);
    }
  }

  Future<void> _redrawFromText() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _aiNotice = '请先输入物品名称，再生成手绘贴图');
      return;
    }
    setState(() {
      _aiWorking = true;
      _aiProgressLabel = '正在根据名称绘制手绘贴图...';
      _aiNotice = null;
      _aiNeedsKey = false;
    });
    try {
      final url = await widget.vm.generateSticker(
        name: name,
        brand: _brandCtrl.text.trim(),
        category: _category,
      );
      if (!mounted) return;
      if (url.isNotEmpty) {
        setState(() {
          _stickerUrl = url;
          _useSticker = true;
          _selectedImage = url;
          _aiNotice = '手绘贴图已生成';
        });
      }
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString();
      setState(() {
        _aiNeedsKey = msg.contains('412') || msg.contains('GEMINI_API_KEY');
        _aiNotice = _aiNeedsKey
            ? '请先在设置中填入 Gemini API Key'
            : '生成手绘贴图失败：$msg';
      });
    } finally {
      if (mounted) setState(() => _aiWorking = false);
    }
  }

  Future<void> _pickDate() async {
    final initial = DateTime.tryParse(_purchaseDate) ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(1995),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (picked != null) {
      setState(() => _purchaseDate = formatTodayIso(picked));
    }
  }

  Future<void> _pickWarrantyDate() async {
    final parsedPurchase = DateTime.tryParse(_purchaseDate) ?? DateTime.now();
    final initial = DateTime.tryParse(_warrantyEnd) ??
        DateTime(parsedPurchase.year + 1, parsedPurchase.month, parsedPurchase.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(DateTime(2000)) ? DateTime.now() : initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2099, 12, 31),
    );
    if (picked != null) {
      setState(() => _warrantyEnd = formatTodayIso(picked));
    }
  }

  Future<void> _save() async {
    final name = _nameCtrl.text.trim();
    final price = double.tryParse(_priceCtrl.text.trim()) ?? 0;
    if (name.isEmpty) {
      setState(() => _aiNotice = '请填写物品名称，或先拍照由 AI 自动识别');
      return;
    }

    setState(() => _saving = true);
    final parsedDate = DateTime.tryParse(_purchaseDate) ?? DateTime.now();
    final warrantyEnd = _warrantyEnd.isNotEmpty
        ? _warrantyEnd
        : (_isEditing
            ? ''
            : formatTodayIso(
                DateTime(parsedDate.year + 1, parsedDate.month, parsedDate.day),
              ));

    final existing = widget.initialItem;
    final maintDays = int.tryParse(_maintDaysCtrl.text.trim()) ?? 0;
    final item = existing != null
        ? existing.copyWith(
            name: name,
            brand: _brandCtrl.text.trim().isEmpty ? '自选' : _brandCtrl.text.trim(),
            category: _category,
            price: price,
            purchaseDate: _purchaseDate,
            room: _roomCtrl.text.trim().isEmpty ? '未分类' : _roomCtrl.text.trim(),
            container: _containerCtrl.text.trim(),
            warrantyEnd: warrantyEnd,
            channel: _channelCtrl.text.trim(),
            serialNumber: _serialCtrl.text.trim(),
            maintenanceDays: maintDays < 0 ? 0 : maintDays,
            note: _noteCtrl.text.trim(),
            imageUrl: _selectedImage,
            hidden: _hidden,
          )
        : AssetItem(
            id: 'it_${DateTime.now().millisecondsSinceEpoch}',
            name: name,
            brand: _brandCtrl.text.trim().isEmpty ? '自选' : _brandCtrl.text.trim(),
            category: _category,
            price: price,
            purchaseDate: _purchaseDate,
            status: ItemStatus.active,
            room: _roomCtrl.text.trim().isEmpty ? '未分类' : _roomCtrl.text.trim(),
            container: _containerCtrl.text.trim(),
            warrantyEnd: warrantyEnd,
            channel: _channelCtrl.text.trim(),
            serialNumber: _serialCtrl.text.trim(),
            maintenanceDays: maintDays < 0 ? 0 : maintDays,
            note: _noteCtrl.text.trim(),
            imageUrl: _selectedImage,
            hidden: _hidden,
          );

    if (widget.fulfillingWish != null) {
      await widget.vm.fulfillWishWithItem(widget.fulfillingWish!.id, item);
    } else {
      await widget.vm.saveItem(item);
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SheetHandle(),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text('取消', style: TextStyle(color: c.inkSecondary)),
                ),
                Text(
                    _isEditing
                        ? '编辑物品'
                        : (widget.fulfillingWish != null ? '确认入手入库' : '新物品'),
                    style: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w500)),
                TextButton(
                  onPressed: (_saving || _aiWorking) ? null : _save,
                  child: Text(
                    '保存',
                    style: TextStyle(fontWeight: FontWeight.w600, color: c.ink),
                  ),
                ),
              ],
            ),

            // Photo / Hand-Drawn Sticker Preview Stage
            const SizedBox(height: 6),
            SizedBox(
              width: 132,
              height: 132,
              child: ProductPhotoStage(
                imageUrl: _selectedImage,
                serverBaseUrl: widget.vm.serverConfig.baseUrl,
                fit: BoxFit.contain,
                borderRadius: BorderRadius.circular(20),
              ),
            ),

            // Toggle between Hand-Drawn Sticker & Original Photo when both exist
            if (_stickerUrl.isNotEmpty && _originalUrl.isNotEmpty && !_aiWorking) ...[
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _miniToggle(c, '手绘贴图', _useSticker, () {
                    setState(() {
                      _useSticker = true;
                      _selectedImage = _stickerUrl;
                    });
                  }),
                  const SizedBox(width: 14),
                  _miniToggle(c, '原始照片', !_useSticker, () {
                    setState(() {
                      _useSticker = false;
                      _selectedImage = _originalUrl;
                    });
                  }),
                ],
              ),
            ],

            const SizedBox(height: 12),

            // Primary Zero-Typing AI Action Row
            if (_aiWorking) ...[
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                  children: [
                    Text(
                      _aiProgressLabel,
                      style: TextStyle(fontSize: 12.5, color: c.inkSecondary),
                    ),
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
                ),
              ),
            ] else ...[
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 42,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: c.actionBg,
                          foregroundColor: c.actionFg,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(13),
                          ),
                        ),
                        onPressed: () => _captureAndRecognize(ImageSource.camera),
                        icon: const Icon(Icons.photo_camera_outlined, size: 17),
                        label: const Text('拍照识物手绘', style: TextStyle(fontSize: 13)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SizedBox(
                      height: 42,
                      child: FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          backgroundColor: c.surfaceSubtle,
                          foregroundColor: c.ink,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(13),
                          ),
                        ),
                        onPressed: () => _captureAndRecognize(ImageSource.gallery),
                        icon: const Icon(Icons.photo_library_outlined, size: 17),
                        label: const Text('相册 / 截图识图', style: TextStyle(fontSize: 13)),
                      ),
                    ),
                  ),
                ],
              ),
              if (!_isEditing) ...[
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  height: 38,
                  child: TextButton.icon(
                    style: TextButton.styleFrom(
                      backgroundColor: c.surfaceSubtle.withValues(alpha: 0.65),
                      foregroundColor: c.inkSecondary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(11),
                      ),
                    ),
                    onPressed: () {
                      final nav = Navigator.of(context);
                      final hiddenFlag = _hidden;
                      nav.pop();
                      nav.push(
                        CupertinoPageRoute(
                          builder: (_) => OrderImportPage(
                            vm: widget.vm,
                            initialHidden: hiddenFlag,
                          ),
                        ),
                      );
                    },
                    icon: const Icon(Icons.shopping_bag_outlined, size: 15),
                    label: const Text(
                      '电商平台导入（自动读剪贴板 / 传图）→',
                      style: TextStyle(fontSize: 12.5),
                    ),
                  ),
                ),
              ],
            ],

            if (_aiNotice != null) ...[
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: Text(
                      _aiNotice!,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        color: _aiNeedsKey ? c.ochre : c.inkSecondary,
                      ),
                    ),
                  ),
                  if (_aiNeedsKey) ...[
                    const SizedBox(width: 6),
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
                ],
              ),
            ],

            // Borderless Large Numeral Price Entry
            Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text('¥ ', style: TextStyle(fontSize: 20, color: c.inkTertiary)),
                  SizedBox(
                    width: 160,
                    child: TextField(
                      controller: _priceCtrl,
                      textAlign: TextAlign.center,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      style: TextStyle(
                        fontSize: 32,
                        fontWeight: FontWeight.w600,
                        color: c.ink,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                      decoration: InputDecoration(
                        hintText: '0',
                        hintStyle: TextStyle(color: c.inkTertiary),
                        border: InputBorder.none,
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Clean Grouped Fields
            Container(
              decoration: BoxDecoration(
                color: c.surfaceSubtle,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                children: [
                  _inputRow(
                    c,
                    '名称',
                    _nameCtrl,
                    hint: '拍照自动识别，或手动输入',
                    divider: false,
                    trailing: TextButton(
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: _aiWorking ? null : _redrawFromText,
                      child: Text('手绘',
                          style: TextStyle(fontSize: 12, color: c.inkSecondary)),
                    ),
                  ),
                  _inputRow(c, '品牌', _brandCtrl, hint: '自动识别或选填'),
                  _dropdownRow(c),
                  _inputRow(c, '房间', _roomCtrl, hint: '书房 / 客厅 / 卧室'),
                  _inputRow(c, '位置', _containerCtrl, hint: '桌面 / 防潮箱 / 抽屉'),
                  InkWell(
                    onTap: _pickDate,
                    child: Container(
                      height: 46,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        border: Border(
                            top: BorderSide(color: c.hairline, width: 0.6)),
                      ),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 52,
                            child: Text('日期',
                                style: TextStyle(
                                    fontSize: 13.5, color: c.inkTertiary)),
                          ),
                          Expanded(
                            child: Text(
                              _purchaseDate,
                              textAlign: TextAlign.right,
                              style: TextStyle(
                                fontSize: 14,
                                color: c.ink,
                                fontFeatures: const [
                                  FontFeature.tabularFigures()
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  InkWell(
                    onTap: _pickWarrantyDate,
                    child: Container(
                      height: 46,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        border: Border(
                            top: BorderSide(color: c.hairline, width: 0.6)),
                      ),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 52,
                            child: Text('保修',
                                style: TextStyle(
                                    fontSize: 13.5, color: c.inkTertiary)),
                          ),
                          Expanded(
                            child: Text(
                              _warrantyEnd.isEmpty ? '默认 1 年 / 点击选择' : _warrantyEnd,
                              textAlign: TextAlign.right,
                              style: TextStyle(
                                fontSize: 14,
                                color: _warrantyEnd.isEmpty
                                    ? c.inkTertiary
                                    : c.ink,
                                fontFeatures: const [
                                  FontFeature.tabularFigures()
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  _inputRow(c, '渠道', _channelCtrl, hint: '京东 / 转转 / 线下（可选）'),
                  _inputRow(c, '序列号', _serialCtrl, hint: 'SN / 质保码（可选）'),
                  _inputRow(
                    c,
                    '保养',
                    _maintDaysCtrl,
                    hint: '周期天数，如 90（换滤芯/除垢，可选）',
                    keyboardType: TextInputType.number,
                  ),
                  _inputRow(c, '随笔', _noteCtrl, hint: '物志描述（可选）'),
                  Container(
                    height: 46,
                    padding: const EdgeInsets.only(left: 14, right: 6),
                    decoration: BoxDecoration(
                      border: Border(
                          top: BorderSide(color: c.hairline, width: 0.6)),
                    ),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 52,
                          child: Text('隐藏',
                              style: TextStyle(
                                  fontSize: 13.5, color: c.inkTertiary)),
                        ),
                        Expanded(
                          child: Text(
                            '不在主页、统计与分享中显示',
                            textAlign: TextAlign.right,
                            style:
                                TextStyle(fontSize: 12.5, color: c.inkTertiary),
                          ),
                        ),
                        Transform.scale(
                          scale: 0.82,
                          child: Switch.adaptive(
                            value: _hidden,
                            activeTrackColor: c.actionBg,
                            onChanged: (v) => setState(() => _hidden = v),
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
      ),
    );
  }

  Widget _miniToggle(
      DuwuColors c, String label, bool selected, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          color: selected ? c.ink : c.inkTertiary,
        ),
      ),
    );
  }

  Widget _inputRow(
    DuwuColors c,
    String label,
    TextEditingController ctrl, {
    required String hint,
    bool divider = true,
    Widget? trailing,
    TextInputType? keyboardType,
  }) {
    return Container(
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: divider
          ? BoxDecoration(
              border: Border(top: BorderSide(color: c.hairline, width: 0.6)))
          : null,
      child: Row(
        children: [
          SizedBox(
            width: 52,
            child: Text(label,
                style: TextStyle(fontSize: 13.5, color: c.inkTertiary)),
          ),
          Expanded(
            child: TextField(
              controller: ctrl,
              keyboardType: keyboardType,
              textAlign: TextAlign.right,
              style: TextStyle(fontSize: 14, color: c.ink),
              decoration: InputDecoration(
                hintText: hint,
                hintStyle: TextStyle(fontSize: 13, color: c.inkTertiary),
                border: InputBorder.none,
                isDense: true,
              ),
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 4),
            trailing,
          ],
        ],
      ),
    );
  }

  Widget _dropdownRow(DuwuColors c) {
    final cats = widget.vm.itemCategories;
    final current = cats.contains(_category) ? _category : cats.first;
    return Container(
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.hairline, width: 0.6)),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 52,
            child: Text('品类',
                style: TextStyle(fontSize: 13.5, color: c.inkTertiary)),
          ),
          Expanded(
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: current,
                isExpanded: true,
                alignment: Alignment.centerRight,
                dropdownColor: c.surface,
                style: TextStyle(fontSize: 14, color: c.ink),
                items: cats
                    .map((cat) => DropdownMenuItem(
                          value: cat,
                          alignment: Alignment.centerRight,
                          child: Text(cat),
                        ))
                    .toList(),
                onChanged: (v) {
                  if (v != null) setState(() => _category = v);
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
