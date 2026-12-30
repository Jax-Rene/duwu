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
                      Text('共 ${rooms.length} 个空间 · 点击整理抽屉、重命名或批量搬移',
                          style: TextStyle(fontSize: 12.5, color: c.inkTertiary)),
                    ],
                  ),
                ),
              ),
            ),
            if (rooms.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Text('暂无空间记录，先录入第一件物品吧',
                      style: TextStyle(fontSize: 13.5, color: c.inkTertiary)),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 124),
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
                                        thumbnailWidth: 240,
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

class _RoomDetailPage extends StatefulWidget {
  const _RoomDetailPage({required this.vm, required this.roomName});

  final AppViewModel vm;
  final String roomName;

  @override
  State<_RoomDetailPage> createState() => _RoomDetailPageState();
}

class _RoomDetailPageState extends State<_RoomDetailPage> {
  late String _roomName;
  bool _selecting = false;
  final Set<String> _selectedIds = {};

  @override
  void initState() {
    super.initState();
    _roomName = widget.roomName;
  }

  Future<void> _renameRoom() async {
    final c = context.g;
    final ctrl = TextEditingController(text: _roomName);
    final next = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.surface,
        title: const Text('重命名空间', style: TextStyle(fontSize: 16)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(
            hintText: '输入新空间名称（如：主卧 / 书房）',
            filled: true,
            fillColor: c.surfaceSubtle,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('取消', style: TextStyle(color: c.inkSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: Text('保存', style: TextStyle(color: c.ink, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
    if (next == null || next.isEmpty || next == _roomName) return;
    await widget.vm.renameSpace(oldRoom: _roomName, newRoom: next);
    if (mounted) {
      setState(() => _roomName = next);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已将空间重命名为「$next」')),
      );
    }
  }

  Future<void> _renameContainer(String oldContainer) async {
    final c = context.g;
    final rawOld = oldContainer == '默认位置' ? '' : oldContainer;
    if (rawOld.isEmpty) return;
    final ctrl = TextEditingController(text: rawOld);
    final next = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.surface,
        title: const Text('重命名收纳位置', style: TextStyle(fontSize: 16)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(
            hintText: '如：防潮箱 / 升降桌左抽屉',
            filled: true,
            fillColor: c.surfaceSubtle,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('取消', style: TextStyle(color: c.inkSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: Text('保存', style: TextStyle(color: c.ink, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
    if (next == null || next == rawOld) return;
    await widget.vm.renameSpace(
      oldRoom: _roomName,
      newRoom: _roomName,
      oldContainer: rawOld,
      newContainer: next,
    );
  }

  Future<void> _openBatchMoveSheet() async {
    if (_selectedIds.isEmpty) return;
    final c = context.g;
    final roomCtrl = TextEditingController(text: _roomName);
    final containerCtrl = TextEditingController();
    final existingRooms = widget.vm.existingRooms;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: c.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          0,
          20,
          MediaQuery.of(ctx).viewInsets.bottom + 20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetHandle(),
            Text(
              '批量移动 ${_selectedIds.length} 件物品',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: c.ink),
            ),
            const SizedBox(height: 12),
            if (existingRooms.isNotEmpty) ...[
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: existingRooms
                    .map((r) => ActionChip(
                          label: Text(r, style: const TextStyle(fontSize: 12.5)),
                          onPressed: () => roomCtrl.text = r,
                        ))
                    .toList(),
              ),
              const SizedBox(height: 10),
            ],
            TextField(
              controller: roomCtrl,
              decoration: InputDecoration(
                labelText: '目标空间 / 房间',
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
              controller: containerCtrl,
              decoration: InputDecoration(
                labelText: '目标具体位置 / 容器（可选）',
                hintText: '如：抽屉、防潮箱、书架',
                filled: true,
                fillColor: c.surfaceSubtle,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              height: 44,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: c.actionBg,
                  foregroundColor: c.actionFg,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: () async {
                  final targetRoom = roomCtrl.text.trim();
                  if (targetRoom.isEmpty) return;
                  final ids = _selectedIds.toList();
                  Navigator.pop(ctx);
                  await widget.vm.moveItems(
                    itemIds: ids,
                    room: targetRoom,
                    container: containerCtrl.text.trim(),
                  );
                  if (mounted) {
                    setState(() {
                      _selecting = false;
                      _selectedIds.clear();
                    });
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('已将 ${ids.length} 件物品移至「$targetRoom」')),
                    );
                  }
                },
                child: const Text('确认移动'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    return ListenableBuilder(
      listenable: widget.vm,
      builder: (context, _) {
        final items =
            widget.vm.inUseItems.where((i) => i.room == _roomName).toList();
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
            title: Text(
              _selecting ? '已选 ${_selectedIds.length} 件' : _roomName,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
            ),
            centerTitle: true,
            actions: [
              if (_selecting)
                TextButton(
                  onPressed: () => setState(() {
                    _selecting = false;
                    _selectedIds.clear();
                  }),
                  child: Text('完成', style: TextStyle(color: c.ink)),
                )
              else ...[
                IconButton(
                  icon: Icon(Icons.drive_file_move_outlined,
                      size: 20, color: c.inkSecondary),
                  tooltip: '批量移动物品',
                  onPressed: items.isEmpty
                      ? null
                      : () => setState(() => _selecting = true),
                ),
                IconButton(
                  icon: Icon(Icons.edit_outlined, size: 19, color: c.inkSecondary),
                  tooltip: '重命名空间',
                  onPressed: _renameRoom,
                ),
                IconButton(
                  icon: Icon(Icons.ios_share_rounded, size: 19, color: c.inkSecondary),
                  tooltip: '分享该空间长图',
                  onPressed: () => Navigator.of(context).push(
                    CupertinoPageRoute(
                      builder: (_) => SharePosterPage(
                        vm: widget.vm,
                        initialRoom: _roomName,
                      ),
                    ),
                  ),
                ),
              ],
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
                    formatMoney(total, privacy: widget.vm.privacyMode),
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
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(entry.key,
                        style: TextStyle(fontSize: 12.5, color: c.inkTertiary)),
                    if (entry.key != '默认位置' && !_selecting)
                      GestureDetector(
                        onTap: () => _renameContainer(entry.key),
                        child: Text('重命名',
                            style: TextStyle(fontSize: 11.5, color: c.inkTertiary)),
                      ),
                  ],
                ),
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
          bottomNavigationBar: _selecting
              ? SafeArea(
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
                    decoration: BoxDecoration(
                      color: c.canvas,
                      border: Border(top: BorderSide(color: c.hairline, width: 0.6)),
                    ),
                    child: SizedBox(
                      height: 44,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: c.actionBg,
                          foregroundColor: c.actionFg,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed:
                            _selectedIds.isEmpty ? null : _openBatchMoveSheet,
                        child: Text('移动选中 ${_selectedIds.length} 件到其他位置'),
                      ),
                    ),
                  ),
                )
              : null,
        );
      },
    );
  }

  Widget _roomItemTile(BuildContext context, AssetItem item, bool divider) {
    final c = context.g;
    final checked = _selectedIds.contains(item.id);
    return InkWell(
      onTap: () {
        if (_selecting) {
          setState(() {
            if (checked) {
              _selectedIds.remove(item.id);
            } else {
              _selectedIds.add(item.id);
            }
          });
          return;
        }
        Navigator.of(context).push(
          CupertinoPageRoute(
            builder: (_) => ItemDetailPage(vm: widget.vm, itemId: item.id),
          ),
        );
      },
      onLongPress: () {
        if (!_selecting) {
          setState(() {
            _selecting = true;
            _selectedIds.add(item.id);
          });
        }
      },
      child: Container(
        decoration: divider
            ? BoxDecoration(border: Border(top: BorderSide(color: c.hairline, width: 0.6)))
            : null,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            if (_selecting) ...[
              Icon(
                checked
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: 20,
                color: checked ? c.ink : c.inkTertiary,
              ),
              const SizedBox(width: 10),
            ],
            SizedBox(
              width: 44,
              height: 44,
              child: ProductPhotoStage(
                imageUrl: item.imageUrl,
                serverBaseUrl: widget.vm.serverConfig.baseUrl,
                thumbnailWidth: 240,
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
                      style: TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w500, color: c.ink)),
                  const SizedBox(height: 2),
                  Text(
                    '陪伴 ${item.heldDays()} 天 · ${formatMoney(item.dailyCost(), decimals: 1, privacy: widget.vm.privacyMode)}/天',
                    style: TextStyle(fontSize: 12, color: c.inkTertiary),
                  ),
                ],
              ),
            ),
            Text(
              formatMoney(item.totalInvested, privacy: widget.vm.privacyMode),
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
