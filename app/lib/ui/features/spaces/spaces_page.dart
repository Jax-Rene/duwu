import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../../domain/models/item.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../app_view_model.dart';
import '../items/item_detail_page.dart';
import '../share/share_poster_page.dart';

class SpacesPage extends StatelessWidget {
  const SpacesPage({super.key, required this.vm});

  final AppViewModel vm;

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    return ListenableBuilder(
      listenable: vm,
      builder: (context, _) {
        final byRoom = <String, List<AssetItem>>{};
        for (final it in vm.inUseItems) {
          byRoom.putIfAbsent(it.room, () => []).add(it);
        }
        final rooms = byRoom.entries.toList()
          ..sort((a, b) => b.value.length.compareTo(a.value.length));

        return CustomScrollView(
          physics: const BouncingScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('空间',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.4,
                            color: c.ink,
                          )),
                      const SizedBox(height: 6),
                      Text('共 ${rooms.length} 个空间 · 点击查看抽屉与位置明细',
                          style: TextStyle(fontSize: 12.5, color: c.inkTertiary)),
                    ],
                  ),
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 108),
              sliver: SliverList.separated(
                itemCount: rooms.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (context, idx) {
                  final entry = rooms[idx];
                  final items = entry.value;
                  final containers = items
                      .map((e) => e.container.isEmpty ? '默认' : e.container)
                      .toSet();
                  final total =
                      items.fold(0.0, (s, i) => s + i.totalInvested);
                  final thumbs = items.take(3).toList();

                  return HairlineCard(
                    radius: 20,
                    padding: const EdgeInsets.all(16),
                    onTap: () => Navigator.of(context).push(
                      CupertinoPageRoute(
                        builder: (_) =>
                            _RoomDetailPage(vm: vm, roomName: entry.key),
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(entry.key,
                                  style: TextStyle(
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w500,
                                      color: c.ink)),
                              const SizedBox(height: 4),
                              Text('${items.length} 件物品 · ${containers.length} 处位置',
                                  style: TextStyle(
                                      fontSize: 12, color: c.inkTertiary)),
                              const SizedBox(height: 8),
                              Text(
                                formatMoney(total, privacy: vm.privacyMode),
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                  color: c.inkSecondary,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                            ],
                          ),
                        ),
                        SizedBox(
                          height: 48,
                          width: 48.0 + (thumbs.length - 1) * 34.0,
                          child: Stack(
                            children: [
                              for (var i = 0; i < thumbs.length; i++)
                                Positioned(
                                  left: i * 34.0,
                                  child: Container(
                                    width: 48,
                                    height: 48,
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(color: c.surface, width: 2),
                                    ),
                                    child: ProductPhotoStage(
                                      imageUrl: thumbs[i].imageUrl,
                                      serverBaseUrl: vm.serverConfig.baseUrl,
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

class _RoomDetailPage extends StatelessWidget {
  const _RoomDetailPage({required this.vm, required this.roomName});

  final AppViewModel vm;
  final String roomName;

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    return ListenableBuilder(
      listenable: vm,
      builder: (context, _) {
        final items = vm.inUseItems.where((i) => i.room == roomName).toList();
        final groups = <String, List<AssetItem>>{};
        for (final it in items) {
          final key = it.container.isEmpty ? '默认位置' : it.container;
          groups.putIfAbsent(key, () => []).add(it);
        }
        final total = items.fold(0.0, (s, i) => s + i.totalInvested);

        return Scaffold(
          backgroundColor: c.canvas,
          appBar: AppBar(
            backgroundColor: c.canvas,
            title: Text(roomName, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
            centerTitle: true,
            actions: [
              IconButton(
                icon: Icon(Icons.ios_share_rounded, size: 19, color: c.inkSecondary),
                tooltip: '分享该空间长图',
                onPressed: () => Navigator.of(context).push(
                  CupertinoPageRoute(
                    builder: (_) => SharePosterPage(
                      vm: vm,
                      initialRoom: roomName,
                    ),
                  ),
                ),
              ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 36),
            physics: const BouncingScrollPhysics(),
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('该空间物品总值',
                      style: TextStyle(fontSize: 12.5, color: c.inkTertiary)),
                  Text(
                    formatMoney(total, privacy: vm.privacyMode),
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      color: c.ink,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              for (final entry in groups.entries) ...[
                Text(entry.key,
                    style: TextStyle(fontSize: 12.5, color: c.inkTertiary)),
                const SizedBox(height: 8),
                HairlineCard(
                  radius: 18,
                  child: Column(
                    children: [
                      for (var i = 0; i < entry.value.length; i++)
                        _roomItemTile(context, entry.value[i], i > 0),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _roomItemTile(BuildContext context, AssetItem item, bool divider) {
    final c = context.g;
    return InkWell(
      onTap: () => Navigator.of(context).push(
        CupertinoPageRoute(
          builder: (_) => ItemDetailPage(vm: vm, itemId: item.id),
        ),
      ),
      child: Container(
        decoration: divider
            ? BoxDecoration(border: Border(top: BorderSide(color: c.hairline, width: 0.6)))
            : null,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            SizedBox(
              width: 44,
              height: 44,
              child: ProductPhotoStage(
                imageUrl: item.imageUrl,
                serverBaseUrl: vm.serverConfig.baseUrl,
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(item.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: c.ink)),
                  const SizedBox(height: 2),
                  Text(
                    '陪伴 ${item.heldDays()} 天 · ${formatMoney(item.dailyCost(), decimals: 1, privacy: vm.privacyMode)}/天',
                    style: TextStyle(fontSize: 12, color: c.inkTertiary),
                  ),
                ],
              ),
            ),
            Text(
              formatMoney(item.totalInvested, privacy: vm.privacyMode),
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
                color: c.ink,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
