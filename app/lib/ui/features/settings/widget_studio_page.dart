import 'dart:async';

import 'package:flutter/material.dart';

import '../../../data/services/native_bridge.dart';
import '../../../domain/models/item.dart';
import '../../../domain/models/wish.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../app_view_model.dart';

class WidgetStudioPage extends StatefulWidget {
  const WidgetStudioPage({super.key, required this.vm});

  final AppViewModel vm;

  @override
  State<WidgetStudioPage> createState() => _WidgetStudioPageState();
}

enum _WidgetPrivacySyncStatus {
  loading,
  ready,
  unsupported,
  readFailed,
  saveFailed,
}

class _WidgetStudioPageState extends State<WidgetStudioPage>
    with WidgetsBindingObserver {
  String _selectedKind = 'daily'; // 'still_life' | 'daily' | 'wish'
  int _itemIdx = 0;
  int _wishIdx = 0;

  _WidgetPrivacySyncStatus _privacyStatus = _WidgetPrivacySyncStatus.loading;
  bool? _confirmedPrivacy;
  bool _savingPrivacy = false;
  bool? _activeTargetPrivacy;
  bool? _queuedPrivacyTarget;
  bool _resyncAfterSave = false;
  int _privacyReadEpoch = 0;
  int _privacyWriteEpoch = 0;
  StreamSubscription<bool>? _widgetPrivacySub;

  bool get _canModifyWidgetPrivacy =>
      NativeBridgeService.instance.supportsHomeWidgets &&
      (_privacyStatus == _WidgetPrivacySyncStatus.ready ||
          _privacyStatus == _WidgetPrivacySyncStatus.saveFailed);

  bool get _canToggleFromPreview =>
      NativeBridgeService.instance.supportsHomeWidgets &&
      _privacyStatus == _WidgetPrivacySyncStatus.ready;

  // Conservatively mask amounts whenever authoritative native state is not
  // confirmed or a write is in flight so masked numbers never briefly flash.
  bool get _effectivePreviewMasked {
    if (_privacyStatus != _WidgetPrivacySyncStatus.ready) return true;
    if (_savingPrivacy) return true;
    return _confirmedPrivacy ?? true;
  }

  // Never show the switch as enabled/masked unless confirmed (or while an
  // explicit user toggle is actively syncing).
  bool get _switchValue {
    if (_savingPrivacy) {
      return _queuedPrivacyTarget ??
          _activeTargetPrivacy ??
          _confirmedPrivacy ??
          false;
    }
    if (_privacyStatus == _WidgetPrivacySyncStatus.ready) {
      return _confirmedPrivacy ?? false;
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    NativeBridgeService.instance.init();
    _widgetPrivacySub = NativeBridgeService.instance.onWidgetPrivacyChanged
        .listen(_handleNativePrivacyPush);
    if (!NativeBridgeService.instance.supportsHomeWidgets) {
      _privacyStatus = _WidgetPrivacySyncStatus.unsupported;
    } else {
      _privacyStatus = _WidgetPrivacySyncStatus.loading;
      unawaited(_refreshNativeWidgetPrivacy());
    }
  }

  @override
  void didUpdateWidget(covariant WidgetStudioPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.vm, widget.vm) &&
        NativeBridgeService.instance.supportsHomeWidgets &&
        !_savingPrivacy) {
      unawaited(_refreshNativeWidgetPrivacy(maskWhileLoading: true));
    }
  }

  @override
  void dispose() {
    _privacyReadEpoch++;
    _privacyWriteEpoch++;
    _widgetPrivacySub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!NativeBridgeService.instance.supportsHomeWidgets) return;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (!_savingPrivacy &&
          _privacyStatus == _WidgetPrivacySyncStatus.ready &&
          mounted) {
        // Mask before returning to foreground so a desktop mask toggle never
        // briefly reveals plaintext on resume.
        setState(() => _privacyStatus = _WidgetPrivacySyncStatus.loading);
      }
      return;
    }
    if (state == AppLifecycleState.resumed) {
      if (_savingPrivacy) {
        _resyncAfterSave = true;
      } else {
        unawaited(_refreshNativeWidgetPrivacy(maskWhileLoading: true));
      }
    }
  }

  void _handleNativePrivacyPush(bool masked) {
    if (!mounted) return;
    if (_savingPrivacy) {
      _resyncAfterSave = true;
      return;
    }
    _privacyReadEpoch++;
    setState(() {
      _confirmedPrivacy = masked;
      _privacyStatus = _WidgetPrivacySyncStatus.ready;
    });
    unawaited(widget.vm.syncCachedWidgetPrivacyFromNative(masked));
  }

  Future<void> _refreshNativeWidgetPrivacy({
    bool maskWhileLoading = false,
  }) async {
    if (!NativeBridgeService.instance.supportsHomeWidgets) {
      if (!mounted) return;
      setState(() {
        _confirmedPrivacy = null;
        _privacyStatus = _WidgetPrivacySyncStatus.unsupported;
      });
      return;
    }
    final readEpoch = ++_privacyReadEpoch;
    final writeEpochAtStart = _privacyWriteEpoch;
    if (maskWhileLoading &&
        mounted &&
        _privacyStatus != _WidgetPrivacySyncStatus.loading) {
      setState(() => _privacyStatus = _WidgetPrivacySyncStatus.loading);
    }
    final state = await widget.vm.readNativeWidgetState();
    if (!mounted ||
        readEpoch != _privacyReadEpoch ||
        writeEpochAtStart != _privacyWriteEpoch ||
        _savingPrivacy) {
      return;
    }
    if (state.privacyAuthoritative) {
      setState(() {
        _confirmedPrivacy = state.privacy;
        _privacyStatus = _WidgetPrivacySyncStatus.ready;
      });
    } else {
      setState(() {
        _confirmedPrivacy = null;
        _privacyStatus = _WidgetPrivacySyncStatus.readFailed;
      });
    }
  }

  void _toggleWidgetPrivacy() {
    if (!_canToggleFromPreview) return;
    final current =
        _queuedPrivacyTarget ?? _activeTargetPrivacy ?? _confirmedPrivacy;
    if (current == null) return;
    unawaited(_setWidgetPrivacy(!current));
  }

  Future<void> _setWidgetPrivacy(bool target) async {
    if (!_canModifyWidgetPrivacy) return;
    _privacyReadEpoch++;
    _privacyWriteEpoch++;
    if (_savingPrivacy) {
      setState(() => _queuedPrivacyTarget = target);
      return;
    }
    setState(() {
      _savingPrivacy = true;
      _activeTargetPrivacy = target;
      _queuedPrivacyTarget = null;
    });

    var currentTarget = target;
    var lastOk = false;
    while (true) {
      lastOk = await widget.vm.setWidgetPrivacy(currentTarget);
      if (!mounted) return;

      final queued = _queuedPrivacyTarget;
      if (queued != null) {
        _queuedPrivacyTarget = null;
        if (lastOk && queued == currentTarget) {
          break;
        }
        currentTarget = queued;
        setState(() => _activeTargetPrivacy = currentTarget);
        continue;
      }
      break;
    }

    if (!mounted) return;
    final shouldResync = _resyncAfterSave;
    _resyncAfterSave = false;
    setState(() {
      _savingPrivacy = false;
      _activeTargetPrivacy = null;
      _queuedPrivacyTarget = null;
      if (lastOk) {
        _confirmedPrivacy = currentTarget;
        _privacyStatus = _WidgetPrivacySyncStatus.ready;
      } else {
        _confirmedPrivacy = null;
        _privacyStatus = _WidgetPrivacySyncStatus.saveFailed;
      }
    });

    if (!lastOk) {
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('桌面隐私同步失败，请返回桌面核对实际显示')));
    } else if (shouldResync) {
      unawaited(_refreshNativeWidgetPrivacy(maskWhileLoading: true));
    }
  }

  Future<void> _pinSelected() async {
    final ok = await NativeBridgeService.instance.requestPinWidget(
      _selectedKind,
    );
    if (!mounted) return;
    final label = switch (_selectedKind) {
      'still_life' => '渡物 · 静物',
      'wish' => '渡物 · 心愿',
      _ => '渡物 · 日均',
    };
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(ok ? '已请求将「$label」添加到桌面' : '请在桌面长按空白处 → 添加小组件 → 搜索「渡物」'),
      ),
    );
  }

  double _measureSingleLineWidth(
    BuildContext context,
    String text,
    TextStyle style,
  ) {
    final effectiveStyle = DefaultTextStyle.of(context).style.merge(style);
    final painter = TextPainter(
      text: TextSpan(text: text, style: effectiveStyle),
      maxLines: 1,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    final vm = widget.vm;

    return ListenableBuilder(
      listenable: vm,
      builder: (context, _) {
        final prefs = vm.widgetPreferences;
        final isDarkPreview = switch (prefs.theme) {
          'dark' => true,
          'light' => false,
          _ => c.isDark,
        };
        final isFrost = prefs.theme == 'frost';

        final cardBg = isDarkPreview
            ? (isFrost ? const Color(0xCC171715) : const Color(0xFF171715))
            : (isFrost ? const Color(0xCCFBF9F4) : const Color(0xFFFBF9F4));
        final cardStroke = isDarkPreview
            ? (isFrost ? const Color(0x38FFFFFF) : const Color(0x1AF2EFE9))
            : (isFrost ? const Color(0x66FFFFFF) : const Color(0x141B1A17));
        final ink = isDarkPreview
            ? const Color(0xFFF2EFE9)
            : const Color(0xFF1B1A17);
        final ink2 = isDarkPreview
            ? const Color(0xFFA6A096)
            : const Color(0xFF6B655D);
        final ink3 = isDarkPreview
            ? const Color(0xFF7A756D)
            : const Color(0xFF969087);
        final solidBg = ink;
        final solidFg = isDarkPreview
            ? const Color(0xFF141412)
            : const Color(0xFFFAF8F4);
        final subtleBg = isDarkPreview
            ? const Color(0x1AF2EFE9)
            : const Color(0x121B1A17);
        final sage = isDarkPreview
            ? const Color(0xFF67A882)
            : const Color(0xFF386B4E);
        final ochre = isDarkPreview
            ? const Color(0xFFD99552)
            : const Color(0xFFB56928);

        final inUse = List<AssetItem>.from(vm.inUseItems);
        if (prefs.poolMode == 'recent') {
          inUse.sort((a, b) => b.purchaseDate.compareTo(a.purchaseDate));
        } else {
          inUse.sort((a, b) => a.dailyCost().compareTo(b.dailyCost()));
        }
        final wishes =
            vm.wishes.where((w) => w.status == WishStatus.waiting).toList()
              ..sort(
                (a, b) =>
                    a.remainingCoolDays().compareTo(b.remainingCoolDays()),
              );

        final previewMasked = _effectivePreviewMasked;
        final privacySubtitle = _savingPrivacy
            ? '正在同步到桌面…'
            : switch (_privacyStatus) {
                _WidgetPrivacySyncStatus.loading => '正在读取桌面设置…',
                _WidgetPrivacySyncStatus.unsupported => '当前设备暂不支持同步桌面设置',
                _WidgetPrivacySyncStatus.readFailed => '暂时无法读取桌面设置，预览已遮挡',
                _WidgetPrivacySyncStatus.saveFailed => '更改未确认，请返回桌面核对实际显示',
                _WidgetPrivacySyncStatus.ready => '在桌面点日均金额也能切换',
              };
        final isPrivacyWarning =
            !_savingPrivacy &&
            (_privacyStatus == _WidgetPrivacySyncStatus.readFailed ||
                _privacyStatus == _WidgetPrivacySyncStatus.saveFailed);

        return Scaffold(
          backgroundColor: c.canvas,
          appBar: AppBar(
            backgroundColor: c.canvas,
            title: const Text(
              '桌面小组件',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
            ),
            centerTitle: true,
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
            children: [
              // Atmospheric Preview Stage
              LayoutBuilder(
                builder: (context, constraints) {
                  final compactPreview = constraints.maxWidth < 320;
                  return Container(
                    constraints: const BoxConstraints(minHeight: 256),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(28),
                      gradient: isDarkPreview || isFrost
                          ? const LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                Color(0xFF3C4D59),
                                Color(0xFF6E7777),
                                Color(0xFF9C846E),
                              ],
                            )
                          : const LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                Color(0xFFE7E2D8),
                                Color(0xFFDAD3C6),
                                Color(0xFFC7BFB1),
                              ],
                            ),
                    ),
                    alignment: Alignment.center,
                    padding: EdgeInsets.symmetric(
                      horizontal: compactPreview ? 14 : 20,
                      vertical: compactPreview ? 18 : 20,
                    ),
                    // Clamp scaling inside the simulated home-screen widget
                    // thumbnail while keeping all real form controls full scale.
                    child: MediaQuery.withClampedTextScaling(
                      minScaleFactor: 0.85,
                      maxScaleFactor: 1.15,
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 220),
                        child: switch (_selectedKind) {
                          'still_life' => _buildStillLifePreview(
                            key: ValueKey('sl_${_itemIdx}_${prefs.theme}'),
                            items: inUse,
                            previewMasked: previewMasked,
                            cardBg: cardBg,
                            cardStroke: cardStroke,
                            ink: ink,
                            ink2: ink2,
                            ink3: ink3,
                            subtleBg: subtleBg,
                            serverBaseUrl: vm.serverConfig.baseUrl,
                          ),
                          'wish' => _buildWishPreview(
                            key: ValueKey('wi_${_wishIdx}_${prefs.theme}'),
                            wishes: wishes,
                            savedAmount: vm.savedAmount,
                            resistedCount: vm.resistedCount,
                            previewMasked: previewMasked,
                            cardBg: cardBg,
                            cardStroke: cardStroke,
                            ink: ink,
                            ink2: ink2,
                            ink3: ink3,
                            subtleBg: subtleBg,
                            sage: sage,
                            ochre: ochre,
                            serverBaseUrl: vm.serverConfig.baseUrl,
                            compact: compactPreview,
                          ),
                          _ => _buildDailyPreview(
                            key: ValueKey('dy_${prefs.theme}'),
                            totalValue: vm.totalActiveValue,
                            dailyCost: vm.totalDailyCost,
                            inUseCount: vm.inUseItems.length,
                            previewMasked: previewMasked,
                            cardBg: cardBg,
                            cardStroke: cardStroke,
                            ink: ink,
                            ink2: ink2,
                            ink3: ink3,
                            solidBg: solidBg,
                            solidFg: solidFg,
                            subtleBg: subtleBg,
                            compact: compactPreview,
                          ),
                        },
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 12),

              // Size / Kind Selector
              LayoutBuilder(
                builder: (context, constraints) {
                  const kindOptions = [
                    ('still_life', '2×2', '静物'),
                    ('daily', '4×2', '日均'),
                    ('wish', '4×2', '心愿'),
                  ];
                  final tabWidth =
                      (constraints.maxWidth - 6) / kindOptions.length;
                  final measureStyle = TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: c.ink,
                  );
                  final widestSingleLine = kindOptions
                      .map(
                        (opt) => _measureSingleLineWidth(
                          context,
                          '${opt.$2} ${opt.$3}',
                          measureStyle,
                        ),
                      )
                      .reduce((a, b) => a > b ? a : b);
                  // Break cleanly between size and label instead of mid-word.
                  final stackTabs = widestSingleLine + 12 > tabWidth;

                  return Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: c.surfaceSubtle,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        for (final opt in kindOptions)
                          Expanded(
                            child: Semantics(
                              button: true,
                              selected: _selectedKind == opt.$1,
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () =>
                                    setState(() => _selectedKind = opt.$1),
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 160),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: _selectedKind == opt.$1
                                        ? c.surface
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(9),
                                  ),
                                  alignment: Alignment.center,
                                  child: Text(
                                    stackTabs
                                        ? '${opt.$2}\n${opt.$3}'
                                        : '${opt.$2} ${opt.$3}',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 13,
                                      height: stackTabs ? 1.25 : null,
                                      fontWeight: _selectedKind == opt.$1
                                          ? FontWeight.w600
                                          : FontWeight.w400,
                                      color: _selectedKind == opt.$1
                                          ? c.ink
                                          : c.inkSecondary,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
              const SizedBox(height: 20),

              // Minimal Config Card
              HairlineCard(
                radius: 20,
                // Provide a Material surface inside HairlineCard's DecoratedBox
                // so SwitchListTile ink ripples and background render properly.
                child: Material(
                  type: MaterialType.transparency,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '卡片材质',
                              style: TextStyle(fontSize: 13.5, color: c.ink),
                            ),
                            const SizedBox(height: 10),
                            LayoutBuilder(
                              builder: (context, constraints) {
                                const themeOptions = [
                                  ('auto', '跟随'),
                                  ('light', '暖纸'),
                                  ('dark', '碳黑'),
                                  ('frost', '磨砂'),
                                ];
                                final cellWidth =
                                    (constraints.maxWidth - 6) /
                                    themeOptions.length;
                                final measureStyle = TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: c.ink,
                                );
                                final widestTheme = themeOptions
                                    .map(
                                      (opt) => _measureSingleLineWidth(
                                        context,
                                        opt.$2,
                                        measureStyle,
                                      ),
                                    )
                                    .reduce((a, b) => a > b ? a : b);
                                final useTwoColumnGrid =
                                    widestTheme + 16 > cellWidth;

                                Widget buildThemeCell((String, String) opt) {
                                  final selected = prefs.theme == opt.$1;
                                  return Expanded(
                                    child: Semantics(
                                      button: true,
                                      selected: selected,
                                      child: GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onTap: () => vm.updateWidgetPreferences(
                                          prefs.copyWith(theme: opt.$1),
                                        ),
                                        child: AnimatedContainer(
                                          duration: const Duration(
                                            milliseconds: 150,
                                          ),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 7,
                                          ),
                                          decoration: BoxDecoration(
                                            color: selected
                                                ? c.surface
                                                : Colors.transparent,
                                            borderRadius: BorderRadius.circular(
                                              8,
                                            ),
                                          ),
                                          alignment: Alignment.center,
                                          child: Text(
                                            opt.$2,
                                            textAlign: TextAlign.center,
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: selected
                                                  ? FontWeight.w600
                                                  : FontWeight.w400,
                                              color: selected
                                                  ? c.ink
                                                  : c.inkSecondary,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                }

                                return Container(
                                  padding: const EdgeInsets.all(3),
                                  decoration: BoxDecoration(
                                    color: c.surfaceSubtle,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: useTwoColumnGrid
                                      ? Column(
                                          children: [
                                            Row(
                                              children: [
                                                buildThemeCell(themeOptions[0]),
                                                const SizedBox(width: 3),
                                                buildThemeCell(themeOptions[1]),
                                              ],
                                            ),
                                            const SizedBox(height: 3),
                                            Row(
                                              children: [
                                                buildThemeCell(themeOptions[2]),
                                                const SizedBox(width: 3),
                                                buildThemeCell(themeOptions[3]),
                                              ],
                                            ),
                                          ],
                                        )
                                      : Row(
                                          children: [
                                            for (final opt in themeOptions)
                                              buildThemeCell(opt),
                                          ],
                                        ),
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                      Divider(height: 1, color: c.hairline),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            const poolOptions = [
                              ('value', '最值优先'),
                              ('recent', '最近入手'),
                            ];
                            final labelStyle = TextStyle(
                              fontSize: 13.5,
                              color: c.ink,
                            );
                            final chipStyle = TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: c.inkSecondary,
                            );
                            final labelWidth = _measureSingleLineWidth(
                              context,
                              '静物轮播',
                              labelStyle,
                            );
                            final chipsRowWidth =
                                poolOptions.fold<double>(
                                  0,
                                  (sum, opt) =>
                                      sum +
                                      _measureSingleLineWidth(
                                        context,
                                        opt.$2,
                                        chipStyle,
                                      ) +
                                      22,
                                ) +
                                6;
                            final stackPool =
                                labelWidth + 12 + chipsRowWidth >
                                constraints.maxWidth;

                            Widget buildPoolChip((String, String) opt) {
                              final selected = prefs.poolMode == opt.$1;
                              return Semantics(
                                button: true,
                                selected: selected,
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () {
                                    setState(() => _itemIdx = 0);
                                    vm.updateWidgetPreferences(
                                      prefs.copyWith(poolMode: opt.$1),
                                    );
                                  },
                                  child: Container(
                                    padding: EdgeInsets.symmetric(
                                      horizontal: 11,
                                      vertical: stackPool ? 6 : 5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: selected
                                          ? c.actionBg
                                          : c.surfaceSubtle,
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Text(
                                      opt.$2,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w500,
                                        color: selected
                                            ? c.actionFg
                                            : c.inkSecondary,
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            }

                            if (stackPool) {
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('静物轮播', style: labelStyle),
                                  const SizedBox(height: 10),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: [
                                      for (final opt in poolOptions)
                                        buildPoolChip(opt),
                                    ],
                                  ),
                                ],
                              );
                            }

                            return Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text('静物轮播', style: labelStyle),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    buildPoolChip(poolOptions[0]),
                                    const SizedBox(width: 6),
                                    buildPoolChip(poolOptions[1]),
                                  ],
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                      Divider(height: 1, color: c.hairline),
                      SwitchListTile.adaptive(
                        title: Text(
                          '桌面隐私打码',
                          style: TextStyle(fontSize: 13.5, color: c.ink),
                        ),
                        subtitle: Text(
                          privacySubtitle,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: isPrivacyWarning ? c.crimson : c.inkTertiary,
                          ),
                        ),
                        value: _switchValue,
                        activeTrackColor: c.actionBg,
                        onChanged: _canModifyWidgetPrivacy
                            ? (v) => unawaited(_setWidgetPrivacy(v))
                            : null,
                      ),
                      if (isPrivacyWarning)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '请以桌面实际显示为准',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: c.crimson,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              TextButton(
                                onPressed: _savingPrivacy
                                    ? null
                                    : () => unawaited(
                                        _refreshNativeWidgetPrivacy(
                                          maskWhileLoading: true,
                                        ),
                                      ),
                                style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                  minimumSize: Size.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                child: const Text(
                                  '重新读取',
                                  style: TextStyle(fontSize: 12),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 22),

              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 50),
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: c.actionBg,
                    foregroundColor: c.actionFg,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 12,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  onPressed: _pinSelected,
                  child: const Text(
                    '一键添加到桌面',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildDailyPreview({
    required Key key,
    required double totalValue,
    required double dailyCost,
    required int inUseCount,
    required bool previewMasked,
    required Color cardBg,
    required Color cardStroke,
    required Color ink,
    required Color ink2,
    required Color ink3,
    required Color solidBg,
    required Color solidFg,
    required Color subtleBg,
    bool compact = false,
  }) {
    final heroText = previewMasked
        ? '¥ •••'
        : formatMoney(dailyCost, decimals: 1);
    final totalLine = previewMasked
        ? '总资产 ¥ ••••• · $inUseCount 件'
        : '总资产 ${formatMoney(totalValue)} · $inUseCount 件';

    return Container(
      key: key,
      width: double.infinity,
      constraints: const BoxConstraints(maxWidth: 320),
      padding: compact
          ? const EdgeInsets.fromLTRB(16, 16, 14, 16)
          : const EdgeInsets.fromLTRB(20, 18, 18, 18),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: cardStroke, width: 1),
        boxShadow: const [
          BoxShadow(
            color: Color(0x26000000),
            blurRadius: 24,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _canToggleFromPreview ? _toggleWidgetPrivacy : null,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.sailing_outlined, size: 13, color: ink3),
                        const SizedBox(width: 5),
                        Text(
                          '今日日均',
                          maxLines: 1,
                          style: TextStyle(fontSize: 12, color: ink3),
                        ),
                        const SizedBox(width: 5),
                        Icon(
                          previewMasked
                              ? Icons.visibility_off_outlined
                              : Icons.visibility_outlined,
                          size: 13,
                          color: ink3,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text(
                          heroText,
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 32,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.8,
                            color: ink,
                            height: 1.0,
                          ),
                        ),
                        const SizedBox(width: 3),
                        Text(
                          '/天',
                          maxLines: 1,
                          style: TextStyle(fontSize: 13, color: ink2),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    totalLine,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: ink3, height: 1.25),
                  ),
                ],
              ),
            ),
          ),
          SizedBox(width: compact ? 10 : 12),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: solidBg,
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.add_rounded, size: 19, color: solidFg),
              ),
              const SizedBox(height: 8),
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: subtleBg,
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.search_rounded, size: 16, color: ink2),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStillLifePreview({
    required Key key,
    required List<AssetItem> items,
    required bool previewMasked,
    required Color cardBg,
    required Color cardStroke,
    required Color ink,
    required Color ink2,
    required Color ink3,
    required Color subtleBg,
    required String serverBaseUrl,
  }) {
    final item = items.isEmpty ? null : items[_itemIdx % items.length];

    return Container(
      key: key,
      width: 176,
      height: 176,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: cardStroke, width: 1),
        boxShadow: const [
          BoxShadow(
            color: Color(0x26000000),
            blurRadius: 24,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.sailing_outlined, size: 14, color: ink3),
              const Spacer(),
              GestureDetector(
                onTap: () {
                  if (items.isNotEmpty) {
                    setState(() => _itemIdx = (_itemIdx + 1) % items.length);
                  }
                },
                child: Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(
                    color: subtleBg,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.refresh_rounded, size: 14, color: ink2),
                ),
              ),
            ],
          ),
          Expanded(
            child: Center(
              child: item != null && item.imageUrl.isNotEmpty
                  ? ProductPhotoStage(
                      imageUrl: item.imageUrl,
                      serverBaseUrl: serverBaseUrl,
                      fit: BoxFit.contain,
                      borderRadius: BorderRadius.circular(14),
                    )
                  : Icon(Icons.inventory_2_outlined, size: 40, color: ink3),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            item?.name ?? '暂无在役物品',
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
              item == null
                  ? '添加物品后自动展示'
                  : (previewMasked
                        ? '¥ ••/天 · ${item.heldDays()}天'
                        : '${formatMoney(item.dailyCost(), decimals: 1)}/天 · ${item.heldDays()}天'),
              maxLines: 1,
              style: TextStyle(fontSize: 11.5, color: ink3),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWishPreview({
    required Key key,
    required List<WishItem> wishes,
    required double savedAmount,
    required int resistedCount,
    required bool previewMasked,
    required Color cardBg,
    required Color cardStroke,
    required Color ink,
    required Color ink2,
    required Color ink3,
    required Color subtleBg,
    required Color sage,
    required Color ochre,
    required String serverBaseUrl,
    bool compact = false,
  }) {
    final wish = wishes.isEmpty ? null : wishes[_wishIdx % wishes.length];
    final ready = wish?.isReady() ?? false;
    final pct = wish?.progress() ?? 0.0;
    final thumbSize = compact ? 52.0 : 62.0;

    return Container(
      key: key,
      width: double.infinity,
      constraints: const BoxConstraints(maxWidth: 320),
      padding: EdgeInsets.all(compact ? 14 : 16),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: cardStroke, width: 1),
        boxShadow: const [
          BoxShadow(
            color: Color(0x26000000),
            blurRadius: 24,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: Row(
        children: [
          SizedBox(
            width: thumbSize,
            height: thumbSize,
            child: wish != null && wish.imageUrl.isNotEmpty
                ? ProductPhotoStage(
                    imageUrl: wish.imageUrl,
                    serverBaseUrl: serverBaseUrl,
                    fit: BoxFit.contain,
                    borderRadius: BorderRadius.circular(14),
                  )
                : Icon(
                    Icons.favorite_border_rounded,
                    size: compact ? 28 : 32,
                    color: ink3,
                  ),
          ),
          SizedBox(width: compact ? 12 : 14),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        wish?.name ?? '心愿单已清空',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: ink,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        if (wishes.isNotEmpty) {
                          setState(
                            () => _wishIdx = (_wishIdx + 1) % wishes.length,
                          );
                        }
                      },
                      child: Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          color: subtleBg,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.refresh_rounded,
                          size: 14,
                          color: ink2,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  wish == null
                      ? (resistedCount > 0
                            ? '已克制 $resistedCount 次 · 省下 ${formatMoney(savedAmount, privacy: previewMasked)}'
                            : '冷静期提醒 · 打开心愿单')
                      : (previewMasked
                            ? '¥ •••• · 约 ¥ ••/天'
                            : '${formatMoney(wish.price)} · 约 ${formatMoney(wish.estimatedDailyCost, decimals: 1)}/天'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: ink3, height: 1.25),
                ),
                if (wish != null) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(999),
                          child: LinearProgressIndicator(
                            minHeight: 4,
                            value: pct,
                            backgroundColor: subtleBg,
                            valueColor: AlwaysStoppedAnimation(
                              ready ? sage : ochre,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        ready ? '冷静期满' : '剩 ${wish.remainingCoolDays()} 天',
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: ready ? sage : ink2,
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
    );
  }
}
