import 'package:flutter/widgets.dart';

class PlayerPopScope extends PopScope<Object?> {
  PlayerPopScope({
    super.key,
    required super.canPop,
    required super.onPopInvokedWithResult,
    bool layoutReady = true,
    required Widget child,
  }) : super(child: _PlayerLayout(ready: layoutReady, child: child));

  static bool layoutReadyOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_PlayerLayout>()?.ready ??
      true;
}

class _PlayerLayout extends InheritedWidget {
  const _PlayerLayout({required this.ready, required super.child});

  final bool ready;

  @override
  bool updateShouldNotify(_PlayerLayout oldWidget) => ready != oldWidget.ready;
}
