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

class _WidgetStudioPageState extends State<WidgetStudioPage> {
  String _selectedKind = 'daily'; // 'still_life' | 'daily' | 'wish'
  int _itemIdx = 0;
  int _wishIdx = 0;
  bool _previewPrivacy = false;

  @override
  void initState() {
    super.initState();
    _previewPrivacy = widget.vm.widgetPreferences.defaultPrivacy;
  }

  Future<void> _pinSelected() async {
    final ok = await NativeBridgeService.instance.requestPinWidget(_selectedKind);
    if (!mounted) return;
    final label = switch (_selectedKind) {
      'still_life' => '渡物 · 静物',
      'wish' => '渡物 · 心愿',
      _ => '渡物 · 日均',
    };
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? '已请求将「$label」添加到桌面'
              : '请在桌面长按空白处 → 添加小组件 → 搜索「渡物」',
        ),
      ),
    );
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
            ? (isFrost
                ? const Color(0xCC171715)
                : const Color(0xFF171715))
            : (isFrost
                ? const Color(0xCCFBF9F4)
                : const Color(0xFFFBF9F4));
        final cardStroke = isDarkPreview
            ? (isFrost ? const Color(0x38FFFFFF) : const Color(0x1AF2EFE9))
            : (isFrost ? const Color(0x66FFFFFF) : const Color(0x141B1A17));
        final ink = isDarkPreview ? const Color(0xFFF2EFE9) : const Color(0xFF1B1A17);
        final ink2 = isDarkPreview ? const Color(0xFFA6A096) : const Color(0xFF6B655D);
        final ink3 = isDarkPreview ? const Color(0xFF7A756D) : const Color(0xFF969087);
        final solidBg = ink;
        final solidFg = isDarkPreview ? const Color(0xFF141412) : const Color(0xFFFAF8F4);
        final subtleBg = isDarkPreview ? const Color(0x1AF2EFE9) : const Color(0x121B1A17);
        final sage = isDarkPreview ? const Color(0xFF67A882) : const Color(0xFF386B4E);
        final ochre = isDarkPreview ? const Color(0xFFD99552) : const Color(0xFFB56928);

        final inUse = List<AssetItem>.from(vm.inUseItems);
        if (prefs.poolMode == 'recent') {
          inUse.sort((a, b) => b.purchaseDate.compareTo(a.purchaseDate));
        } else {
          inUse.sort((a, b) => a.dailyCost().compareTo(b.dailyCost()));
        }
        final wishes = vm.wishes
            .where((w) => w.status == WishStatus.waiting)
            .toList()
          ..sort((a, b) => a.remainingCoolDays().compareTo(b.remainingCoolDays()));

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
              Container(
                height: 256,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(28),
                  gradient: isDarkPreview || isFrost
                      ? const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFF3C4D59), Color(0xFF6E7777), Color(0xFF9C846E)],
                        )
                      : const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFFE7E2D8), Color(0xFFDAD3C6), Color(0xFFC7BFB1)],
                        ),
                ),
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 220),
                  child: switch (_selectedKind) {
                    'still_life' => _buildStillLifePreview(
                        key: ValueKey('sl_${_itemIdx}_${prefs.theme}_$_previewPrivacy'),
                        items: inUse,
                        cardBg: cardBg,
                        cardStroke: cardStroke,
                        ink: ink,
                        ink2: ink2,
                        ink3: ink3,
                        subtleBg: subtleBg,
                        serverBaseUrl: vm.serverConfig.baseUrl,
                      ),
                    'wish' => _buildWishPreview(
                        key: ValueKey('wi_${_wishIdx}_${prefs.theme}_$_previewPrivacy'),
                        wishes: wishes,
                        savedAmount: vm.savedAmount,
                        resistedCount: vm.resistedCount,
                        cardBg: cardBg,
                        cardStroke: cardStroke,
                        ink: ink,
                        ink2: ink2,
                        ink3: ink3,
                        subtleBg: subtleBg,
                        sage: sage,
                        ochre: ochre,
                        serverBaseUrl: vm.serverConfig.baseUrl,
                      ),
                    _ => _buildDailyPreview(
                        key: ValueKey('dy_${prefs.theme}_$_previewPrivacy'),
                        totalValue: vm.totalActiveValue,
                        dailyCost: vm.totalDailyCost,
                        inUseCount: vm.inUseItems.length,
                        cardBg: cardBg,
                        cardStroke: cardStroke,
                        ink: ink,
                        ink2: ink2,
                        ink3: ink3,
                        solidBg: solidBg,
                        solidFg: solidFg,
                        subtleBg: subtleBg,
                      ),
                  },
                ),
              ),
              const SizedBox(height: 12),

              // Size / Kind Selector
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: c.surfaceSubtle,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    for (final opt in [
                      ('still_life', '2×2 静物'),
                      ('daily', '4×2 日均'),
                      ('wish', '4×2 心愿'),
                    ])
                      Expanded(
                        child: GestureDetector(
                          onTap: () => setState(() => _selectedKind = opt.$1),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 160),
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            decoration: BoxDecoration(
                              color: _selectedKind == opt.$1
                                  ? c.surface
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(9),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              opt.$2,
                              style: TextStyle(
                                fontSize: 13,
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
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // Minimal Config Card
              HairlineCard(
                radius: 20,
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
                          Container(
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(
                              color: c.surfaceSubtle,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Row(
                              children: [
                                for (final opt in [
                                  ('auto', '跟随'),
                                  ('light', '暖纸'),
                                  ('dark', '碳黑'),
                                  ('frost', '磨砂'),
                                ])
                                  Expanded(
                                    child: GestureDetector(
                                      onTap: () => vm.updateWidgetPreferences(
                                        prefs.copyWith(theme: opt.$1),
                                      ),
                                      child: AnimatedContainer(
                                        duration: const Duration(milliseconds: 150),
                                        padding: const EdgeInsets.symmetric(vertical: 7),
                                        decoration: BoxDecoration(
                                          color: prefs.theme == opt.$1
                                              ? c.surface
                                              : Colors.transparent,
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                        alignment: Alignment.center,
                                        child: Text(
                                          opt.$2,
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: prefs.theme == opt.$1
                                                ? FontWeight.w600
                                                : FontWeight.w400,
                                            color: prefs.theme == opt.$1
                                                ? c.ink
                                                : c.inkSecondary,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    Divider(height: 1, color: c.hairline),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            '静物轮播',
                            style: TextStyle(fontSize: 13.5, color: c.ink),
                          ),
                          Row(
                            children: [
                              for (final opt in [
                                ('value', '最值优先'),
                                ('recent', '最近入手'),
                              ]) ...[
                                GestureDetector(
                                  onTap: () {
                                    setState(() => _itemIdx = 0);
                                    vm.updateWidgetPreferences(
                                      prefs.copyWith(poolMode: opt.$1),
                                    );
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 11,
                                      vertical: 5,
                                    ),
                                    margin: const EdgeInsets.only(left: 6),
                                    decoration: BoxDecoration(
                                      color: prefs.poolMode == opt.$1
                                          ? c.actionBg
                                          : c.surfaceSubtle,
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Text(
                                      opt.$2,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w500,
                                        color: prefs.poolMode == opt.$1
                                            ? c.actionFg
                                            : c.inkSecondary,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                    Divider(height: 1, color: c.hairline),
                    SwitchListTile.adaptive(
                      title: Text(
                        '桌面隐私打码',
                        style: TextStyle(fontSize: 13.5, color: c.ink),
                      ),
                      subtitle: Text(
                        '也可直接在桌面点「日均」数字切换',
                        style: TextStyle(fontSize: 11.5, color: c.inkTertiary),
                      ),
                      value: _previewPrivacy,
                      activeTrackColor: c.actionBg,
                      onChanged: (v) {
                        setState(() => _previewPrivacy = v);
                        vm.updateWidgetPreferences(
                          prefs.copyWith(defaultPrivacy: v),
                          syncPrivacy: true,
                        );
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),

              SizedBox(
                height: 50,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: c.actionBg,
                    foregroundColor: c.actionFg,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  onPressed: _pinSelected,
                  child: const Text(
                    '一键添加到桌面',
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
    required Color cardBg,
    required Color cardStroke,
    required Color ink,
    required Color ink2,
    required Color ink3,
    required Color solidBg,
    required Color solidFg,
    required Color subtleBg,
  }) {
    final heroText = _previewPrivacy
        ? '¥ •••'
        : formatMoney(dailyCost, decimals: 1);
    final totalLine = _previewPrivacy
        ? '总资产 ¥ ••••• · $inUseCount 件'
        : '总资产 ${formatMoney(totalValue)} · $inUseCount 件';

    return Container(
      key: key,
      width: double.infinity,
      constraints: const BoxConstraints(maxWidth: 320),
      padding: const EdgeInsets.fromLTRB(20, 18, 18, 18),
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
              onTap: () => setState(() => _previewPrivacy = !_previewPrivacy),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.sailing_outlined, size: 13, color: ink3),
                      const SizedBox(width: 5),
                      Text('今日日均', style: TextStyle(fontSize: 12, color: ink3)),
                      const SizedBox(width: 5),
                      Icon(
                        _previewPrivacy
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                        size: 13,
                        color: ink3,
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        heroText,
                        style: TextStyle(
                          fontSize: 32,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.8,
                          color: ink,
                          height: 1.0,
                        ),
                      ),
                      const SizedBox(width: 3),
                      Text('/天', style: TextStyle(fontSize: 13, color: ink2)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    totalLine,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: ink3),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(color: solidBg, shape: BoxShape.circle),
                child: Icon(Icons.add_rounded, size: 19, color: solidFg),
              ),
              const SizedBox(height: 8),
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(color: subtleBg, shape: BoxShape.circle),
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
                  decoration: BoxDecoration(color: subtleBg, shape: BoxShape.circle),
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
          Text(
            item == null
                ? '添加物品后自动展示'
                : (_previewPrivacy
                    ? '¥ ••/天 · ${item.heldDays()}天'
                    : '${formatMoney(item.dailyCost(), decimals: 1)}/天 · ${item.heldDays()}天'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11.5, color: ink3),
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
    required Color cardBg,
    required Color cardStroke,
    required Color ink,
    required Color ink2,
    required Color ink3,
    required Color subtleBg,
    required Color sage,
    required Color ochre,
    required String serverBaseUrl,
  }) {
    final wish = wishes.isEmpty ? null : wishes[_wishIdx % wishes.length];
    final ready = wish?.isReady() ?? false;
    final pct = wish?.progress() ?? 0.0;

    return Container(
      key: key,
      width: double.infinity,
      constraints: const BoxConstraints(maxWidth: 320),
      padding: const EdgeInsets.all(16),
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
            width: 62,
            height: 62,
            child: wish != null && wish.imageUrl.isNotEmpty
                ? ProductPhotoStage(
                    imageUrl: wish.imageUrl,
                    serverBaseUrl: serverBaseUrl,
                    fit: BoxFit.contain,
                    borderRadius: BorderRadius.circular(14),
                  )
                : Icon(Icons.favorite_border_rounded, size: 32, color: ink3),
          ),
          const SizedBox(width: 14),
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
                      onTap: () {
                        if (wishes.isNotEmpty) {
                          setState(() => _wishIdx = (_wishIdx + 1) % wishes.length);
                        }
                      },
                      child: Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(color: subtleBg, shape: BoxShape.circle),
                        child: Icon(Icons.refresh_rounded, size: 14, color: ink2),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  wish == null
                      ? (resistedCount > 0
                          ? '已克制 $resistedCount 次 · 省下 ${formatMoney(savedAmount, privacy: _previewPrivacy)}'
                          : '冷静期提醒 · 打开心愿单')
                      : (_previewPrivacy
                          ? '¥ •••• · 约 ¥ ••/天'
                          : '${formatMoney(wish.price)} · 约 ${formatMoney(wish.estimatedDailyCost, decimals: 1)}/天'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: ink3),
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
                            valueColor: AlwaysStoppedAnimation(ready ? sage : ochre),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        ready ? '冷静期满' : '剩 ${wish.remainingCoolDays()} 天',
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
