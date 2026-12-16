import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../domain/models/item.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../app_view_model.dart';

Future<void> showAddItemSheet(BuildContext context, AppViewModel vm) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: context.g.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
    ),
    builder: (_) => _AddItemSheetBody(vm: vm),
  );
}

class _AddItemSheetBody extends StatefulWidget {
  const _AddItemSheetBody({required this.vm});

  final AppViewModel vm;

  @override
  State<_AddItemSheetBody> createState() => _AddItemSheetBodyState();
}

class _AddItemSheetBodyState extends State<_AddItemSheetBody> {
  final _priceCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  final _brandCtrl = TextEditingController();
  final _roomCtrl = TextEditingController(text: '书房');
  final _containerCtrl = TextEditingController(text: '桌面');
  final _noteCtrl = TextEditingController();

  String _category = kItemCategories.first;
  String _purchaseDate = formatTodayIso();
  String _selectedImage = kSampleAssets.first.$1;
  bool _saving = false;

  @override
  void dispose() {
    _priceCtrl.dispose();
    _nameCtrl.dispose();
    _brandCtrl.dispose();
    _roomCtrl.dispose();
    _containerCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    final picker = ImagePicker();
    final xfile = await picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 1200,
      imageQuality: 85,
    );
    if (xfile == null) return;
    final uploaded = await widget.vm.uploadPhoto(File(xfile.path));
    if (uploaded != null && mounted) {
      setState(() => _selectedImage = uploaded);
    }
  }

  Future<void> _pickDate() async {
    final initial = DateTime.tryParse(_purchaseDate) ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2010),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (picked != null) {
      setState(() => _purchaseDate = formatTodayIso(picked));
    }
  }

  Future<void> _save() async {
    final name = _nameCtrl.text.trim();
    final price = double.tryParse(_priceCtrl.text.trim()) ?? 0;
    if (name.isEmpty) return;

    setState(() => _saving = true);
    final parsedDate = DateTime.tryParse(_purchaseDate) ?? DateTime.now();
    final warrantyEnd = formatTodayIso(
      DateTime(parsedDate.year + 1, parsedDate.month, parsedDate.day),
    );

    final item = AssetItem(
      id: 'it_${DateTime.now().millisecondsSinceEpoch}',
      name: name,
      brand: _brandCtrl.text.trim().isEmpty ? '自录' : _brandCtrl.text.trim(),
      category: _category,
      price: price,
      purchaseDate: _purchaseDate,
      status: ItemStatus.active,
      room: _roomCtrl.text.trim().isEmpty ? '未分类' : _roomCtrl.text.trim(),
      container: _containerCtrl.text.trim(),
      warrantyEnd: warrantyEnd,
      note: _noteCtrl.text.trim(),
      imageUrl: _selectedImage,
    );

    await widget.vm.saveItem(item);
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
                const Text('新物品', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
                TextButton(
                  onPressed: _saving ? null : _save,
                  child: Text(
                    '保存',
                    style: TextStyle(fontWeight: FontWeight.w600, color: c.ink),
                  ),
                ),
              ],
            ),

            // Borderless Large Numeral Price Entry
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text('¥ ', style: TextStyle(fontSize: 22, color: c.inkTertiary)),
                  SizedBox(
                    width: 160,
                    child: TextField(
                      controller: _priceCtrl,
                      textAlign: TextAlign.center,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      style: TextStyle(
                        fontSize: 34,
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

            // Gallery Photo Picker + Studio Samples
            SizedBox(
              height: 60,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  GestureDetector(
                    onTap: _pickPhoto,
                    child: Container(
                      width: 56,
                      height: 56,
                      margin: const EdgeInsets.only(right: 8),
                      decoration: BoxDecoration(
                        color: c.surfaceSubtle,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(Icons.add_photo_alternate_outlined,
                          size: 22, color: c.inkSecondary),
                    ),
                  ),
                  for (final (asset, _) in kSampleAssets)
                    GestureDetector(
                      onTap: () => setState(() => _selectedImage = asset),
                      child: Container(
                        width: 56,
                        height: 56,
                        margin: const EdgeInsets.only(right: 8),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: _selectedImage == asset ? c.ink : Colors.transparent,
                            width: 1.8,
                          ),
                        ),
                        child: Opacity(
                          opacity: _selectedImage == asset ? 1 : 0.55,
                          child: ProductPhotoStage(
                            imageUrl: asset,
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Clean Grouped Fields
            Container(
              decoration: BoxDecoration(
                color: c.surfaceSubtle,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                children: [
                  _inputRow(c, '名称', _nameCtrl, hint: '例如 MacBook Pro', divider: false),
                  _inputRow(c, '品牌', _brandCtrl, hint: '可选'),
                  _dropdownRow(c),
                  _inputRow(c, '房间', _roomCtrl, hint: '书房 / 客厅 / 卧室'),
                  _inputRow(c, '位置', _containerCtrl, hint: '桌面 / 防潮箱 / 抽屉'),
                  InkWell(
                    onTap: _pickDate,
                    child: Container(
                      height: 46,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        border: Border(top: BorderSide(color: c.hairline, width: 0.6)),
                      ),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 56,
                            child: Text('日期',
                                style: TextStyle(fontSize: 13.5, color: c.inkTertiary)),
                          ),
                          Expanded(
                            child: Text(
                              _purchaseDate,
                              textAlign: TextAlign.right,
                              style: TextStyle(
                                fontSize: 14,
                                color: c.ink,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  _inputRow(c, '备注', _noteCtrl, hint: '物志随笔（可选）'),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _inputRow(
    GuiwuColors c,
    String label,
    TextEditingController ctrl, {
    required String hint,
    bool divider = true,
  }) {
    return Container(
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: divider
          ? BoxDecoration(border: Border(top: BorderSide(color: c.hairline, width: 0.6)))
          : null,
      child: Row(
        children: [
          SizedBox(
            width: 56,
            child: Text(label, style: TextStyle(fontSize: 13.5, color: c.inkTertiary)),
          ),
          Expanded(
            child: TextField(
              controller: ctrl,
              textAlign: TextAlign.right,
              style: TextStyle(fontSize: 14, color: c.ink),
              decoration: InputDecoration(
                hintText: hint,
                hintStyle: TextStyle(fontSize: 13.5, color: c.inkTertiary),
                border: InputBorder.none,
                isDense: true,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _dropdownRow(GuiwuColors c) {
    return Container(
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.hairline, width: 0.6)),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 56,
            child: Text('品类', style: TextStyle(fontSize: 13.5, color: c.inkTertiary)),
          ),
          Expanded(
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: _category,
                isExpanded: true,
                alignment: Alignment.centerRight,
                dropdownColor: c.surface,
                style: TextStyle(fontSize: 14, color: c.ink),
                items: kItemCategories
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
