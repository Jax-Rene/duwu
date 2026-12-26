import 'package:duwu_app/data/services/local_storage.dart';
import 'package:duwu_app/data/services/native_bridge.dart';
import 'package:duwu_app/data/services/server_bind_policy.dart';
import 'package:duwu_app/domain/models/item.dart';
import 'package:duwu_app/domain/models/wish.dart';
import 'package:duwu_app/ui/core/theme.dart';
import 'package:duwu_app/ui/features/app_view_model.dart';
import 'package:duwu_app/ui/features/settings/widget_studio_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _StudioModel extends ChangeNotifier implements AppViewModel {
  @override
  Future<NativeWidgetState> readNativeWidgetState() async =>
      const NativeWidgetState(
        privacy: false,
        privacyAuthoritative: true,
        available: true,
      );
  @override
  WidgetPreferences get widgetPreferences => const WidgetPreferences();
  @override
  ServerConfig get serverConfig => const ServerConfig();
  @override
  double get totalDailyCost => 16007.0;
  @override
  double get totalActiveValue => 16198.55;
  @override
  double get savedAmount => 0;
  @override
  int get resistedCount => 0;
  @override
  List<AssetItem> get inUseItems => const [
    AssetItem(
      id: 'camera',
      name: 'Mirrorless Camera Pro',
      brand: '',
      category: '数码',
      price: 16198.55,
      purchaseDate: '2026-12-25',
      status: ItemStatus.active,
      room: '',
      container: '',
    ),
  ];
  @override
  List<WishItem> get wishes => const [
    WishItem(
      id: 'lens',
      name: 'Mirrorless Camera Lens',
      brand: '',
      category: '数码',
      price: 2628.55,
      createdDate: '2026-12-25',
      coolDays: 14,
    ),
  ];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  for (final dark in [false, true]) {
    testWidgets(
      'widget settings fit a narrow screen with large text, dark=$dark',
      (tester) async {
        tester.view.physicalSize = const Size(320, 666);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final vm = _StudioModel();
        addTearDown(vm.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: DuwuTheme.build(dark),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(1.8)),
              child: child!,
            ),
            home: WidgetStudioPage(vm: vm),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        for (final label in ['静物', '心愿']) {
          final tab = find.textContaining(RegExp('×.*$label', dotAll: true));
          await tester.ensureVisible(tab);
          await tester.tap(tab);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
        final recent = find.text('最近入手');
        await tester.ensureVisible(recent);
        await tester.pumpAndSettle();
        expect(tester.getRect(recent).right, lessThanOrEqualTo(320));
        expect(recent.hitTestable(), findsOneWidget);
        final pin = find.text('一键添加到桌面');
        await tester.ensureVisible(pin);
        await tester.pumpAndSettle();
        expect(pin.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
