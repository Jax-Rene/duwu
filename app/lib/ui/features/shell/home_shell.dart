import 'package:flutter/material.dart';

import '../../../data/services/update_service.dart';
import '../../core/theme.dart';
import '../app_view_model.dart';
import '../items/add_item_sheet.dart';
import '../items/items_page.dart';
import '../settings/update_sheet.dart';
import '../spaces/spaces_page.dart';
import '../stats/stats_page.dart';
import '../wish/wish_page.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.vm});

  final AppViewModel vm;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;
  final _updateService = UpdateService();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _silentCheckUpdate());
  }

  Future<void> _silentCheckUpdate() async {
    final update = await _updateService.checkForUpdate(
      configuredServerUrl: widget.vm.serverConfig.baseUrl,
    );
    if (update != null && mounted) {
      await showAppUpdateSheet(
        context,
        info: update,
        updateService: _updateService,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.g;
    final pages = [
      ItemsPage(vm: widget.vm),
      SpacesPage(vm: widget.vm),
      StatsPage(vm: widget.vm),
      WishPage(vm: widget.vm),
    ];

    return Scaffold(
      backgroundColor: c.canvas,
      body: IndexedStack(index: _index, children: pages),
      floatingActionButton: (_index == 0 || _index == 3)
          ? SizedBox(
              width: 52,
              height: 52,
              child: FloatingActionButton(
                elevation: 3,
                backgroundColor: c.actionBg,
                foregroundColor: c.actionFg,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                onPressed: () {
                  if (_index == 3) {
                    showAddWishSheet(context, widget.vm);
                  } else {
                    showAddItemSheet(context, widget.vm);
                  }
                },
                child: const Icon(Icons.add_rounded, size: 24),
              ),
            )
          : null,
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: c.canvas,
          border: Border(top: BorderSide(color: c.hairline, width: 0.6)),
        ),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 60,
            child: Row(
              children: [
                _navItem(0, Icons.grid_view_outlined, Icons.grid_view_rounded, '物品'),
                _navItem(1, Icons.home_outlined, Icons.home_rounded, '空间'),
                _navItem(2, Icons.bar_chart_outlined, Icons.bar_chart_rounded, '统计'),
                _navItem(3, Icons.favorite_border_rounded, Icons.favorite_rounded, '心愿'),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _navItem(int idx, IconData icon, IconData activeIcon, String label) {
    final c = context.g;
    final selected = _index == idx;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _index = idx),
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              selected ? activeIcon : icon,
              size: 21,
              color: selected ? c.ink : c.inkTertiary,
            ),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: selected ? c.ink : c.inkTertiary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
