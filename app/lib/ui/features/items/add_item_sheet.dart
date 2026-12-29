import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../domain/models/item.dart';
import '../../../domain/models/wish.dart';
import '../../core/form_validation.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../app_view_model.dart';
import '../settings/settings_page.dart';
import 'item_detail_page.dart';
import 'order_import_page.dart';
import 'private_catalog_route.dart';

export '../../core/form_validation.dart';

final DateTime kWarrantyDateMin = DateTime(2000, 1, 1);
final DateTime kWarrantyDateMax = DateTime(2099, 12, 31);

/// Clamps [candidate] (date-only) into the closed range [[firstDate], [lastDate]].
DateTime clampDateToRange(
  DateTime candidate, {
  required DateTime firstDate,
  required DateTime lastDate,
}) {
  final d = dateOnly(candidate);
  final first = dateOnly(firstDate);
  final last = dateOnly(lastDate);
  if (d.isBefore(first)) return first;
  if (d.isAfter(last)) return last;
  return d;
}

/// Resolves a stored or AI-provided purchase date into [kPurchaseDateMin, today].
DateTime resolvePurchaseDate(String raw, {DateTime? now}) {
  final today = dateOnly(now ?? DateTime.now());
  final parsed = DateTime.tryParse(raw.trim());
  if (parsed == null) return today;
  return clampDateToRange(parsed, firstDate: kPurchaseDateMin, lastDate: today);
}

/// Resolves a warranty end date into [kWarrantyDateMin, kWarrantyDateMax].
DateTime resolveWarrantyDate(String raw, {required DateTime fallbackBase}) {
  final parsed = DateTime.tryParse(raw.trim());
  final candidate =
      parsed ??
      DateTime(fallbackBase.year + 1, fallbackBase.month, fallbackBase.day);
  return clampDateToRange(
    candidate,
    firstDate: kWarrantyDateMin,
    lastDate: kWarrantyDateMax,
  );
}

Future<void> showAddItemSheet(
  BuildContext context,
  AppViewModel vm, {
  AssetItem? initialItem,
  WishItem? fulfillingWish,
  File? initialPhotoFile,
  bool initialHidden = false,
  DateTime Function()? nowProvider,
}) async {
  ShortcutNavigationGuard.bumpSavedItemNoticeEpoch();
  ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
  var sheetActive = true;
  final unregisterBlocker = ShortcutNavigationGuard.registerBlocker(
    () => sheetActive && context.mounted,
  );
  final AssetItem? savedItem;
  try {
    savedItem = await showModalBottomSheet<AssetItem>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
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
        nowProvider: nowProvider,
        onDispose: unregisterBlocker,
      ),
    );
  } finally {
    sheetActive = false;
    unregisterBlocker();
  }
  if (savedItem == null ||
      initialItem != null ||
      savedItem.hidden ||
      !context.mounted) {
    return;
  }
  final latest = vm.findItemById(savedItem.id);
  if (latest == null || latest.hidden) return;
  if (vm.filteredItems.any((e) => e.id == latest.id)) return;

  final navigator = Navigator.maybeOf(context);
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (navigator == null || messenger == null) return;
  final topRoute = ShortcutNavigationGuard.peekTopRoute(navigator);
  if (ShortcutNavigationGuard.hasActiveBlocker ||
      (topRoute != null && !topRoute.isFirst)) {
    return;
  }

  final c = context.g;
  final savedId = latest.id;
  final epoch = ShortcutNavigationGuard.bumpSavedItemNoticeEpoch();
  messenger.hideCurrentSnackBar();
  final controller = messenger.showSnackBar(
    SnackBar(
      content: Text('已保存，当前筛选未显示', style: TextStyle(color: c.actionFg)),
      backgroundColor: c.actionBg,
      behavior: SnackBarBehavior.floating,
      margin: EdgeInsets.fromLTRB(
        16,
        0,
        16,
        MediaQuery.paddingOf(context).bottom + 78,
      ),
      duration: const Duration(seconds: 4),
      action: SnackBarAction(
        label: '查看',
        textColor: c.actionFg,
        onPressed: () {
          if (epoch != ShortcutNavigationGuard.savedItemNoticeEpoch) return;
          ShortcutNavigationGuard.bumpSavedItemNoticeEpoch();
          if (!navigator.mounted || ShortcutNavigationGuard.hasActiveBlocker) {
            return;
          }
          final activeTop = ShortcutNavigationGuard.peekTopRoute(navigator);
          if (activeTop != null && !activeTop.isFirst) return;
          final current = vm.findItemById(savedId);
          if (current == null || current.hidden) return;
          navigator.push(
            CupertinoPageRoute<void>(
              settings: const RouteSettings(
                name: ShortcutNavigationGuard.itemDetailRouteName,
              ),
              builder: (_) => ItemDetailPage(vm: vm, itemId: current.id),
            ),
          );
        },
      ),
    ),
  );
  unawaited(
    controller.closed.then((reason) {
      if (reason != SnackBarClosedReason.action &&
          epoch == ShortcutNavigationGuard.savedItemNoticeEpoch) {
        ShortcutNavigationGuard.bumpSavedItemNoticeEpoch();
      }
    }),
  );
}

class _AddItemSheetBody extends StatefulWidget {
  const _AddItemSheetBody({
    required this.vm,
    this.initialItem,
    this.fulfillingWish,
    this.initialPhotoFile,
    this.initialHidden = false,
    this.nowProvider,
    this.onDispose,
  });

  final AppViewModel vm;
  final AssetItem? initialItem;
  final WishItem? fulfillingWish;
  final File? initialPhotoFile;
  final bool initialHidden;
  final DateTime Function()? nowProvider;
  final VoidCallback? onDispose;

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

  final _priceFocus = FocusNode();
  final _nameFocus = FocusNode();
  final _priceFieldKey = GlobalKey();
  final _nameFieldKey = GlobalKey();

  String _category = kItemCategories.first;
  String _purchaseDate = formatTodayIso();
  String _warrantyEnd = '';
  String _selectedImage = '';
  String _stickerUrl = '';
  String _originalUrl = '';
  File? _pendingPhotoFile;
  bool _useSticker = true;
  bool _hidden = false;
  bool _categoryEdited = false;
  bool _purchaseDateEdited = false;

  String? _nameError;
  String? _priceError;
  String? _saveError;
  String? _draftItemId;

  bool _aiWorking = false;
  String _aiProgressLabel = '';
  String? _aiNotice;
  bool _aiNeedsKey = false;
  bool _aiRecognizeFailed = false;
  bool _saving = false;

  bool get _isEditing => widget.initialItem != null;
  DateTime _now() => widget.nowProvider?.call() ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    _purchaseDate = formatTodayIso(dateOnly(_now()));
    _nameCtrl.addListener(_onNameChanged);
    _priceCtrl.addListener(_onPriceChanged);

    final cats = widget.vm.itemCategories;
    if (cats.isNotEmpty) _category = cats.first;

    final it = widget.initialItem;
    final wish = widget.fulfillingWish;
    _hidden = it?.hidden ?? widget.initialHidden;
    if (it != null) {
      _priceCtrl.text = formatPriceInput(it.price);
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
        _purchaseDate = formatTodayIso(
          resolvePurchaseDate(it.purchaseDate, now: _now()),
        );
      }
      _warrantyEnd = it.warrantyEnd;
      _selectedImage = it.imageUrl;
      _stickerUrl = it.imageUrl;
    } else if (wish != null) {
      _priceCtrl.text = formatPriceInput(wish.currentPrice);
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
      // Never send a selected photo to an AI provider before explicit opt-in.
      _applyPhotoPreview(widget.initialPhotoFile!);
    }
  }

  void _applyPhotoPreview(File file) {
    final localUri = 'file:${file.path}';
    _pendingPhotoFile = file;
    _selectedImage = localUri;
    _originalUrl = localUri;
    _stickerUrl = '';
    _useSticker = false;
    _aiNotice = null;
    _aiNeedsKey = false;
    _aiRecognizeFailed = false;
  }

  void _onNameChanged() {
    if (_nameError != null && _nameCtrl.text.trim().isNotEmpty) {
      setState(() => _nameError = null);
    }
  }

  void _onPriceChanged() {
    if (_priceError != null && parseItemPriceInput(_priceCtrl.text).isValid) {
      setState(() => _priceError = null);
    }
  }

  void _focusField(FocusNode node, GlobalKey fieldKey) {
    node.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = fieldKey.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: 0.35,
        );
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_hidden) protectHiddenDraft(context);
  }

  @override
  void dispose() {
    widget.onDispose?.call();
    _nameCtrl.removeListener(_onNameChanged);
    _priceCtrl.removeListener(_onPriceChanged);
    _priceFocus.dispose();
    _nameFocus.dispose();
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

  Future<void> _pickPhoto(ImageSource source) async {
    try {
      final picker = ImagePicker();
      final xfile = await withCatalogPicker(
        context,
        () =>
            picker.pickImage(source: source, maxWidth: 1600, imageQuality: 88),
      );
      if (xfile == null || !mounted) return;
      setState(() => _applyPhotoPreview(File(xfile.path)));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _aiNeedsKey = false;
        _aiRecognizeFailed = false;
        _aiNotice = formatItemSaveError(e, fallback: '未能打开相册或相机，请检查权限后重试');
      });
    }
  }

  Future<void> _openSettingsKeepingForm() async {
    await Navigator.of(
      context,
    ).push(CupertinoPageRoute(builder: (_) => SettingsPage(vm: widget.vm)));
    if (!mounted) return;
    if (widget.vm.serverConfig.isConfigured && _aiNeedsKey) {
      setState(() {
        _aiNeedsKey = false;
        _aiRecognizeFailed = false;
        _aiNotice = null;
      });
    }
  }

  Future<void> _recognizeFile(File file) async {
    setState(() {
      _pendingPhotoFile = file;
      _selectedImage = 'file:${file.path}';
      _originalUrl = 'file:${file.path}';
      _stickerUrl = '';
      _useSticker = true;
      _aiWorking = true;
      _aiProgressLabel = '正在识别物品并绘制手绘贴图...';
      _aiNotice = null;
      _aiNeedsKey = false;
      _aiRecognizeFailed = false;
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
        if (res.name.isNotEmpty && _nameCtrl.text.trim().isEmpty) {
          _nameCtrl.text = res.name;
          _nameError = null;
        }
        if (res.brand.isNotEmpty && _brandCtrl.text.trim().isEmpty) {
          _brandCtrl.text = res.brand;
        }
        if (cats.contains(res.category) && !_isEditing && !_categoryEdited) {
          _category = res.category;
        }
        final priceText = formatPriceInput(res.estimatedPrice);
        if (priceText.isNotEmpty && _priceCtrl.text.trim().isEmpty) {
          _priceCtrl.text = priceText;
          _priceError = null;
        }
        if (res.purchaseDate.isNotEmpty &&
            !_isEditing &&
            !_purchaseDateEdited) {
          _purchaseDate = formatTodayIso(
            resolvePurchaseDate(res.purchaseDate, now: _now()),
          );
        }
        if (res.channel.isNotEmpty && _channelCtrl.text.trim().isEmpty) {
          _channelCtrl.text = res.channel;
        }
        final currentRoom = _roomCtrl.text.trim();
        if (res.room.isNotEmpty &&
            !_isEditing &&
            (currentRoom.isEmpty || currentRoom == '书房')) {
          _roomCtrl.text = res.room;
        }
        final currentContainer = _containerCtrl.text.trim();
        if (res.container.isNotEmpty &&
            !_isEditing &&
            (currentContainer.isEmpty || currentContainer == '桌面')) {
          _containerCtrl.text = res.container;
        }
        if (res.note.isNotEmpty && _noteCtrl.text.trim().isEmpty) {
          _noteCtrl.text = res.note;
        }

        _pendingPhotoFile = null;
        _aiRecognizeFailed = false;
        _originalUrl = res.originalUrl.isNotEmpty
            ? res.originalUrl
            : _originalUrl;
        _stickerUrl = res.stickerUrl;
        _useSticker = _stickerUrl.isNotEmpty;
        _selectedImage = _useSticker ? _stickerUrl : _originalUrl;
        final dateHint = res.purchaseDate.isNotEmpty
            ? '（含购入日期 $_purchaseDate）'
            : '';
        _aiNotice = res.warning.isNotEmpty
            ? res.warning
            : (_isEditing
                  ? '已更新手绘贴图（保留你原有的价格与日期，点保存生效）'
                  : '已自动填好信息$dateHint并生成手绘贴图，核对后直接保存即可');
      });
    } catch (e) {
      if (!mounted) return;
      final needsKey = isMissingAiKeyError(e);
      final safeReason = formatItemSaveError(e, fallback: '请检查网络或服务状态后重试');
      // Fallback: still upload raw photo so user doesn't lose the picture.
      String? uploaded;
      try {
        uploaded = await widget.vm.uploadPhoto(file);
      } catch (_) {
        // Keep the local selected file preview intact when fallback upload fails.
      }
      if (!mounted) return;
      setState(() {
        if (uploaded != null && uploaded.isNotEmpty) {
          _originalUrl = uploaded;
          _selectedImage = uploaded;
        }
        _aiNeedsKey = needsKey;
        _aiRecognizeFailed = true;
        _aiNotice = needsKey
            ? '尚未配置 Gemini API Key，先在设置中填入即可开启 AI 识物与手绘'
            : 'AI 识别暂未成功（已保留原图）：$safeReason';
      });
    } finally {
      if (mounted) setState(() => _aiWorking = false);
    }
  }

  Future<void> _redrawFromText() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _nameError = '请先输入物品名称，再生成手绘贴图');
      _focusField(_nameFocus, _nameFieldKey);
      return;
    }
    setState(() {
      _aiWorking = true;
      _aiProgressLabel = '正在根据名称绘制手绘贴图...';
      _aiNotice = null;
      _aiNeedsKey = false;
      _aiRecognizeFailed = false;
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
      final needsKey = isMissingAiKeyError(e);
      final safeReason = formatItemSaveError(e, fallback: '请检查网络或服务状态后重试');
      setState(() {
        _aiNeedsKey = needsKey;
        _aiNotice = needsKey
            ? '请先在设置中填入 Gemini API Key'
            : '生成手绘贴图失败：$safeReason';
      });
    } finally {
      if (mounted) setState(() => _aiWorking = false);
    }
  }

  Future<void> _pickDate() async {
    final today = dateOnly(_now());
    final initial = resolvePurchaseDate(_purchaseDate, now: today);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: kPurchaseDateMin,
      lastDate: today,
      helpText: '选择购入日期',
    );
    if (picked != null) {
      final clamped = clampDateToRange(
        picked,
        firstDate: kPurchaseDateMin,
        lastDate: today,
      );
      setState(() {
        _purchaseDate = formatTodayIso(clamped);
        _purchaseDateEdited = true;
      });
    }
  }

  Future<void> _pickWarrantyDate() async {
    final parsedPurchase = resolvePurchaseDate(_purchaseDate, now: _now());
    final initial = resolveWarrantyDate(
      _warrantyEnd,
      fallbackBase: parsedPurchase,
    );
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: kWarrantyDateMin,
      lastDate: kWarrantyDateMax,
      helpText: '选择保修截止日期',
    );
    if (picked != null) {
      final clamped = clampDateToRange(
        picked,
        firstDate: kWarrantyDateMin,
        lastDate: kWarrantyDateMax,
      );
      setState(() => _warrantyEnd = formatTodayIso(clamped));
    }
  }

  Future<void> _save() async {
    if (_saving) return;

    final name = _nameCtrl.text.trim();
    final nameError = name.isEmpty ? '请填写物品名称' : null;
    final priceResult = parseItemPriceInput(_priceCtrl.text);
    final priceError = priceResult.error;

    if (nameError != null || priceError != null) {
      setState(() {
        _nameError = nameError;
        _priceError = priceError;
        _saveError = null;
      });
      if (priceError != null) {
        _focusField(_priceFocus, _priceFieldKey);
      } else {
        _focusField(_nameFocus, _nameFieldKey);
      }
      return;
    }

    final price = priceResult.value!;
    setState(() {
      _nameError = null;
      _priceError = null;
      _saveError = null;
      _saving = true;
    });

    var saved = false;
    try {
      final parsedDate = resolvePurchaseDate(_purchaseDate, now: _now());
      final normalizedPurchaseDate = formatTodayIso(parsedDate);
      final warrantyEnd = _warrantyEnd.isNotEmpty
          ? _warrantyEnd
          : (_isEditing
                ? ''
                : formatTodayIso(
                    DateTime(
                      parsedDate.year + 1,
                      parsedDate.month,
                      parsedDate.day,
                    ),
                  ));

      final existing = widget.initialItem;
      // Reuse the same generated ID across retries so a partial local write
      // never produces duplicate items on retry.
      final itemId =
          existing?.id ??
          (_draftItemId ??= 'it_${_now().millisecondsSinceEpoch}');
      final existingRecord = existing ?? widget.vm.findItemById(itemId);
      final maintDays = int.tryParse(_maintDaysCtrl.text.trim()) ?? 0;
      final cleanBrand = _brandCtrl.text.trim().isEmpty
          ? '自选'
          : _brandCtrl.text.trim();
      final cleanRoom = _roomCtrl.text.trim().isEmpty
          ? '未分类'
          : _roomCtrl.text.trim();
      final cleanMaintDays = maintDays < 0 ? 0 : maintDays;

      final item = existingRecord != null
          ? existingRecord.copyWith(
              name: name,
              brand: cleanBrand,
              category: _category,
              price: price,
              purchaseDate: normalizedPurchaseDate,
              room: cleanRoom,
              container: _containerCtrl.text.trim(),
              warrantyEnd: warrantyEnd,
              channel: _channelCtrl.text.trim(),
              serialNumber: _serialCtrl.text.trim(),
              maintenanceDays: cleanMaintDays,
              note: _noteCtrl.text.trim(),
              imageUrl: _selectedImage,
              hidden: _hidden,
            )
          : AssetItem(
              id: itemId,
              name: name,
              brand: cleanBrand,
              category: _category,
              price: price,
              purchaseDate: normalizedPurchaseDate,
              status: ItemStatus.active,
              room: cleanRoom,
              container: _containerCtrl.text.trim(),
              warrantyEnd: warrantyEnd,
              channel: _channelCtrl.text.trim(),
              serialNumber: _serialCtrl.text.trim(),
              maintenanceDays: cleanMaintDays,
              note: _noteCtrl.text.trim(),
              imageUrl: _selectedImage,
              hidden: _hidden,
            );

      final wish = widget.fulfillingWish;
      if (wish != null) {
        final wishStillPending =
            existingRecord == null ||
            widget.vm.wishes.any((w) => w.id == wish.id);
        if (wishStillPending) {
          await widget.vm.fulfillWishWithItem(wish.id, item);
        } else {
          await widget.vm.saveItem(item);
        }
      } else {
        await widget.vm.saveItem(item);
      }
      saved = true;
      if (mounted) finishCatalogRoute(context, item);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saveError = formatItemSaveError(e);
        });
      }
    } finally {
      if (!saved && mounted) {
        setState(() => _saving = false);
      }
    }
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
              Flexible(
                child: Text(
                  _isEditing
                      ? '编辑物品'
                      : (widget.fulfillingWish != null ? '确认入手入库' : '新物品'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              TextButton(
                onPressed: (_saving || _aiWorking) ? null : _save,
                child: Text(
                  _saving ? '保存中' : '保存',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: (_saving || _aiWorking) ? c.inkTertiary : c.ink,
                  ),
                ),
              ),
            ],
          ),

          if (_saveError != null) ...[
            const SizedBox(height: 6),
            Semantics(
              liveRegion: true,
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: c.crimson.withValues(alpha: c.isDark ? 0.16 : 0.08),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: c.crimson.withValues(alpha: c.isDark ? 0.38 : 0.28),
                    width: 0.8,
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.error_outline_rounded,
                      size: 16,
                      color: c.crimson,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _saveError!,
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.35,
                          color: c.ink,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: c.crimson,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        minimumSize: const Size(0, 32),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: (_saving || _aiWorking) ? null : _save,
                      child: const Text(
                        '重试',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
          ],

          Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Photo / Hand-Drawn Sticker Preview Stage
                  const SizedBox(height: 6),
                  SizedBox(
                    width: 132,
                    height: 132,
                    child: ProductPhotoStage(
                      imageUrl: _selectedImage,
                      serverBaseUrl: widget.vm.serverConfig.baseUrl,
                      category: _category,
                      fit: BoxFit.contain,
                      borderRadius: BorderRadius.circular(20),
                    ),
                  ),

                  // Toggle between Hand-Drawn Sticker & Original Photo when both exist
                  if (_stickerUrl.isNotEmpty &&
                      _originalUrl.isNotEmpty &&
                      !_aiWorking) ...[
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
                            style: TextStyle(
                              fontSize: 12.5,
                              color: c.inkSecondary,
                            ),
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
                          child: _quickActionTile(
                            c,
                            icon: Icons.photo_camera_outlined,
                            label: '拍照',
                            onTap: () => _pickPhoto(ImageSource.camera),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _quickActionTile(
                            c,
                            icon: Icons.photo_library_outlined,
                            label: '从相册选',
                            onTap: () => _pickPhoto(ImageSource.gallery),
                          ),
                        ),
                        if (!_isEditing) ...[
                          const SizedBox(width: 8),
                          Expanded(
                            child: _quickActionTile(
                              c,
                              icon: Icons.link_rounded,
                              label: '导入链接',
                              onTap: () {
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
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],

                  if (_aiNotice != null) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      alignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        Text(
                          _aiNotice!,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.35,
                            color: _aiNeedsKey ? c.ochre : c.inkSecondary,
                          ),
                        ),
                        if (_aiNeedsKey)
                          GestureDetector(
                            onTap: _openSettingsKeepingForm,
                            child: Text(
                              '去配置 →',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: c.ink,
                              ),
                            ),
                          ),
                        if (!_aiWorking &&
                            _aiRecognizeFailed &&
                            _pendingPhotoFile != null &&
                            _pendingPhotoFile!.existsSync())
                          OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: c.ink,
                              backgroundColor: c.surface,
                              side: BorderSide(color: c.hairline, width: 0.8),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            onPressed: () => _recognizeFile(_pendingPhotoFile!),
                            child: const Text(
                              '重试 AI 识物',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ] else if (!_aiWorking && _pendingPhotoFile != null) ...[
                    const SizedBox(height: 8),
                    if (widget.vm.serverConfig.isConfigured)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: c.surfaceSubtle,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '本地预览中，点 AI 识物将经你的服务器发给 Gemini',
                                style: TextStyle(
                                  fontSize: 12,
                                  height: 1.35,
                                  color: c.inkSecondary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: c.ink,
                                backgroundColor: c.surface,
                                side: BorderSide(color: c.hairline, width: 0.8),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              onPressed: () =>
                                  _recognizeFile(_pendingPhotoFile!),
                              child: const Text(
                                'AI 识物',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      Text(
                        '照片已选好，可手动填写',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12, color: c.inkSecondary),
                      ),
                  ],

                  // Borderless Large Numeral Price Entry
                  KeyedSubtree(
                    key: _priceFieldKey,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 10, bottom: 8),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.baseline,
                            textBaseline: TextBaseline.alphabetic,
                            children: [
                              Text(
                                '¥ ',
                                style: TextStyle(
                                  fontSize: 20,
                                  color: _priceError != null
                                      ? c.crimson
                                      : c.inkSecondary,
                                ),
                              ),
                              ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minWidth: 120,
                                  maxWidth: 220,
                                ),
                                child: IntrinsicWidth(
                                  child: TextField(
                                    controller: _priceCtrl,
                                    focusNode: _priceFocus,
                                    textAlign: TextAlign.center,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                    style: TextStyle(
                                      fontSize: 32,
                                      fontWeight: FontWeight.w600,
                                      color: c.ink,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                    decoration: InputDecoration(
                                      hintText: '0',
                                      hintStyle: TextStyle(
                                        color: c.inkTertiary,
                                      ),
                                      border: InputBorder.none,
                                      isDense: true,
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                            vertical: 4,
                                            horizontal: 4,
                                          ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (_priceError != null) ...[
                            const SizedBox(height: 4),
                            Semantics(
                              liveRegion: true,
                              child: Text(
                                _priceError!,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                  color: c.crimson,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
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
                        KeyedSubtree(
                          key: _nameFieldKey,
                          child: _inputRow(
                            c,
                            '名称',
                            _nameCtrl,
                            focusNode: _nameFocus,
                            hint: widget.vm.serverConfig.isConfigured
                                ? '请输入物品名称'
                                : '输入物品名称（必填）',
                            errorText: _nameError,
                            divider: false,
                            trailing: TextButton(
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                ),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              onPressed: _aiWorking ? null : _redrawFromText,
                              child: Text(
                                '手绘',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: c.inkSecondary,
                                ),
                              ),
                            ),
                          ),
                        ),
                        _inputRow(c, '品牌', _brandCtrl, hint: '自动识别或选填'),
                        _dropdownRow(c),
                        _inputRow(c, '房间', _roomCtrl, hint: '书房 / 客厅 / 卧室'),
                        _inputRow(
                          c,
                          '位置',
                          _containerCtrl,
                          hint: '桌面 / 防潮箱 / 抽屉',
                        ),
                        InkWell(
                          onTap: _pickDate,
                          child: Container(
                            constraints: const BoxConstraints(minHeight: 48),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            decoration: BoxDecoration(
                              border: Border(
                                top: BorderSide(color: c.hairline, width: 0.6),
                              ),
                            ),
                            child: Row(
                              children: [
                                ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    minWidth: 68,
                                  ),
                                  child: Text(
                                    '购入日期',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      color: c.inkSecondary,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _purchaseDate,
                                    textAlign: TextAlign.right,
                                    style: TextStyle(
                                      fontSize: 14,
                                      color: c.ink,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Icon(
                                  Icons.chevron_right_rounded,
                                  size: 16,
                                  color: c.inkTertiary,
                                ),
                              ],
                            ),
                          ),
                        ),
                        InkWell(
                          onTap: _pickWarrantyDate,
                          child: Container(
                            constraints: const BoxConstraints(minHeight: 48),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            decoration: BoxDecoration(
                              border: Border(
                                top: BorderSide(color: c.hairline, width: 0.6),
                              ),
                            ),
                            child: Row(
                              children: [
                                ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    minWidth: 68,
                                  ),
                                  child: Text(
                                    '保修',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      color: c.inkSecondary,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _warrantyEnd.isEmpty
                                        ? '默认 1 年 / 点击选择'
                                        : _warrantyEnd,
                                    textAlign: TextAlign.right,
                                    style: TextStyle(
                                      fontSize: 14,
                                      color: _warrantyEnd.isEmpty
                                          ? c.inkTertiary
                                          : c.ink,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Icon(
                                  Icons.chevron_right_rounded,
                                  size: 16,
                                  color: c.inkTertiary,
                                ),
                              ],
                            ),
                          ),
                        ),
                        _inputRow(
                          c,
                          '渠道',
                          _channelCtrl,
                          hint: '京东 / 转转 / 线下（可选）',
                        ),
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
                          constraints: const BoxConstraints(minHeight: 48),
                          padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
                          decoration: BoxDecoration(
                            border: Border(
                              top: BorderSide(color: c.hairline, width: 0.6),
                            ),
                          ),
                          child: Row(
                            children: [
                              ConstrainedBox(
                                constraints: const BoxConstraints(minWidth: 68),
                                child: Text(
                                  '隐藏',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    color: c.inkSecondary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '首页默认隐藏，设置中可临时查看',
                                  textAlign: TextAlign.right,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: c.inkTertiary,
                                  ),
                                ),
                              ),
                              Transform.scale(
                                scale: 0.82,
                                child: Switch.adaptive(
                                  value: _hidden,
                                  activeTrackColor: c.actionBg,
                                  onChanged: (v) {
                                    if (v) protectHiddenDraft(context);
                                    setState(() => _hidden = v);
                                  },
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
          ),
        ],
      ),
    );
  }

  Widget _quickActionTile(
    DuwuColors c, {
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return Material(
      color: c.surfaceSubtle,
      borderRadius: BorderRadius.circular(13),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(13),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 19, color: c.ink),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: c.ink,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _miniToggle(
    DuwuColors c,
    String label,
    bool selected,
    VoidCallback onTap,
  ) {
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
    FocusNode? focusNode,
    String? errorText,
  }) {
    final hasError = errorText != null && errorText.isNotEmpty;
    return Container(
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: divider
          ? BoxDecoration(
              border: Border(top: BorderSide(color: c.hairline, width: 0.6)),
            )
          : null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 68),
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: hasError ? FontWeight.w500 : FontWeight.w400,
                    color: hasError ? c.crimson : c.inkSecondary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: ctrl,
                  focusNode: focusNode,
                  keyboardType: keyboardType,
                  textAlign: TextAlign.right,
                  style: TextStyle(fontSize: 14, color: c.ink),
                  decoration: InputDecoration(
                    hintText: hint,
                    hintStyle: TextStyle(fontSize: 13, color: c.inkTertiary),
                    border: InputBorder.none,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 2),
                  ),
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 4), trailing],
            ],
          ),
          if (hasError) ...[
            const SizedBox(height: 6),
            Semantics(
              liveRegion: true,
              child: Text(
                errorText,
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: c.crimson,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _dropdownRow(DuwuColors c) {
    final cats = widget.vm.itemCategories;
    final current = cats.contains(_category) ? _category : cats.first;
    return Container(
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.hairline, width: 0.6)),
      ),
      child: Row(
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 68),
            child: Text(
              '品类',
              style: TextStyle(fontSize: 13.5, color: c.inkSecondary),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: current,
                isExpanded: true,
                alignment: Alignment.centerRight,
                dropdownColor: c.surface,
                style: TextStyle(fontSize: 14, color: c.ink),
                items: cats
                    .map(
                      (cat) => DropdownMenuItem(
                        value: cat,
                        alignment: Alignment.centerRight,
                        child: Text(cat),
                      ),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v != null) {
                    setState(() {
                      _category = v;
                      _categoryEdited = true;
                    });
                  }
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
