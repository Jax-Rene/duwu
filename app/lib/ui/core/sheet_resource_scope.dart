import 'package:flutter/material.dart';

/// Owns sheet-scoped controllers and focus nodes and disposes them only when
/// the modal sheet content unmounts after its exit transition completes.
class SheetResourceScope extends StatefulWidget {
  const SheetResourceScope({
    super.key,
    required this.disposables,
    required this.child,
  });

  final List<ChangeNotifier> disposables;
  final Widget child;

  @override
  State<SheetResourceScope> createState() => _SheetResourceScopeState();
}

class _SheetResourceScopeState extends State<SheetResourceScope> {
  @override
  void dispose() {
    for (final resource in widget.disposables) {
      resource.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
