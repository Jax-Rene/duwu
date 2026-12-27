import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../core/theme.dart';

final _sessions = Expando<_PrivateSession>();

/// A hidden collection and its details share one return point.
Future<void> openPrivateCatalogPage(
  BuildContext context,
  WidgetBuilder builder, {
  RouteSettings? settings,
}) async {
  final nav = Navigator.of(context);
  final session = _sessions[nav] ??= _PrivateSession(
    nav,
    ModalRoute.of(context),
  );
  final route = CupertinoPageRoute<void>(builder: builder, settings: settings);
  session.pages.add(route);
  try {
    await nav.push(route);
  } finally {
    session.pages.remove(route);
    if (session.pages.isEmpty) {
      session.dispose();
      if (_sessions[nav] == session) _sessions[nav] = null;
    }
  }
}

/// Launching the system camera or gallery also pauses the app. Keep the
/// calling page mounted and covered until the picker hands back control.
Future<T> withCatalogPicker<T>(
  BuildContext context,
  Future<T> Function() pick,
) async {
  final session = _sessions[Navigator.of(context)];
  if (session == null) return pick();
  session.pickers++;
  try {
    return await pick();
  } finally {
    if (--session.pickers == 0) session.resume();
  }
}

/// A completed save must close its own sheet, even when a privacy cover or
/// another page has been pushed during the await. Never pop the new top route.
void finishCatalogRoute<T>(BuildContext context, [T? result]) {
  final route = ModalRoute.of(context);
  if (route == null || !route.isActive) return;
  final navigator = Navigator.of(context);
  if (route.isCurrent) {
    navigator.pop(result);
  } else {
    navigator.removeRoute(route, result);
  }
}

class _PrivateSession {
  _PrivateSession(this.nav, this.parent) {
    _listener = AppLifecycleListener(onHide: hide, onPause: hide);
  }

  final NavigatorState nav;
  final Route<dynamic>? parent;
  final pages = <Route<void>>{};
  late final AppLifecycleListener _listener;
  int pickers = 0;
  Route<void>? _cover;

  void resume() {
    final cover = _cover;
    _cover = null;
    if (nav.mounted && cover != null && cover.isActive) nav.removeRoute(cover);
  }

  void dispose() {
    _listener.dispose();
    resume();
  }

  void hide() {
    if (!nav.mounted ||
        _cover?.isActive == true ||
        !pages.any((r) => r.isActive)) {
      return;
    }
    if (pickers == 0 && pages.any((r) => r.isCurrent)) {
      for (final page in pages.toList().reversed) {
        if (page.isActive) nav.removeRoute(page);
      }
      return;
    }
    // A real opaque route shields the form and consumes Android back gestures.
    final cover = PageRouteBuilder<void>(
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (ctx, _, _) => PopScope(
        canPop: false,
        child: Material(
          color: ctx.g.canvas,
          child: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FilledButton(onPressed: resume, child: const Text('继续操作')),
                    const SizedBox(height: 12),
                    TextButton(
                      onPressed: _leave,
                      child: const Text('放弃未保存的内容并返回首页'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    _cover = cover;
    unawaited(
      nav.push(cover).whenComplete(() {
        if (_cover == cover) _cover = null;
      }),
    );
  }

  void _leave() {
    if (!nav.mounted || _cover?.isActive != true) return;
    // Remove the private stack without animating any of its contents back
    // into view, including sheets opened after the first private page.
    final blank = PageRouteBuilder<void>(
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (ctx, _, _) => ColoredBox(color: ctx.g.canvas),
    );
    _cover = null;
    unawaited(
      nav.pushAndRemoveUntil(
        blank,
        (route) => route == parent || route.isFirst,
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (nav.mounted && blank.isActive) nav.removeRoute(blank);
    });
  }
}
