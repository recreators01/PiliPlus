import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:get/get_navigation/src/routes/default_route.dart';

class PlayerPageRoute<T> extends GetPageRoute<T> {
  PlayerPageRoute({
    required super.page,
    super.settings,
    super.parameter,
    super.binding,
    super.bindings,
    super.middlewares,
  });

  Future<void> Function()? prepareVideoExit;
  bool _exitStarted = false;
  bool get exitStarted => _exitStarted;

  late final _transition = ProxyAnimation(super.createAnimation());

  // ModalRoute.animation looks complete during the first offstage layout.
  Animation<double> get transitionAnimation => _transition;

  @override
  Animation<double> createAnimation() => _transition;

  @override
  bool didPop(T? result) {
    final prepare = prepareVideoExit;
    if (prepare == null ||
        willHandlePopInternally ||
        !_transition.isCompleted) {
      return _exitStarted = super.didPop(result);
    }

    // Hold the animation seen by both routes at its last value until Flutter
    // has painted the replacement for the Android video surface.
    final source = _transition.parent!;
    _transition.parent = null;
    final popped = super.didPop(result);
    _exitStarted = popped;
    if (popped) {
      controller!.stop();
      unawaited(_resumeExit(prepare, source));
    } else {
      _transition.parent = source;
    }
    return popped;
  }

  Future<void> _resumeExit(
    Future<void> Function() prepare,
    Animation<double> source,
  ) async {
    try {
      await prepare().timeout(
        const Duration(milliseconds: 300),
        onTimeout: () {},
      );
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stack),
      );
    } finally {
      if (navigator != null) {
        controller!.reverse();
        _transition.parent = source;
      }
    }
  }
}
