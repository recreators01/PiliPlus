import 'dart:async';
import 'dart:ui' as ui;

import 'package:PiliPlus/plugin/pl_player/media3/media3_player.dart';
import 'package:PiliPlus/plugin/pl_player/widgets/player_pop_scope.dart';
import 'package:PiliPlus/router/player_page_route.dart';
import 'package:flutter/rendering.dart' show PlatformViewHitTestBehavior;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

class Media3SubtitleViewConfiguration {
  const Media3SubtitleViewConfiguration({
    required this.style,
    required this.padding,
    this.strokeStyle,
  });

  final TextStyle style;
  final TextStyle? strokeStyle;
  final EdgeInsets padding;
}

class Media3Video extends StatefulWidget {
  const Media3Video({
    super.key,
    required this.player,
    required this.fill,
    this.flipX = false,
    this.flipY = false,
    this.fit = BoxFit.contain,
    this.alignment = Alignment.center,
    this.aspectRatio,
  });

  final Media3Player player;
  final Color fill;
  final bool flipX;
  final bool flipY;
  final BoxFit fit;
  final Alignment alignment;
  final double? aspectRatio;

  @override
  State<Media3Video> createState() => _Media3VideoState();
}

class _Media3VideoState extends State<Media3Video> {
  static const _viewType = 'com.example.piliplus/media3/video';
  StreamSubscription<(int, int)>? _sizeSubscription;
  PlayerPageRoute<dynamic>? _route;
  int? _viewId;
  ui.Image? _exitFrame;
  Size? _exitVideoSize;
  bool _surfaceOffstage = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    final playerRoute = route is PlayerPageRoute ? route : null;
    if (_route == playerRoute) return;
    _unregisterRoute();
    _route = playerRoute;
    if (playerRoute != null) {
      playerRoute.prepareVideoExit = _prepareExit;
      playerRoute.transitionAnimation.addStatusListener(_onRouteStatus);
    }
  }

  void _unregisterRoute() {
    _route?.transitionAnimation.removeStatusListener(_onRouteStatus);
    if (_route?.prepareVideoExit == _prepareExit) {
      _route?.prepareVideoExit = null;
    }
  }

  void _onRouteStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) setState(() {});
  }

  Future<ui.Image?> _captureFrame(Media3Player player, int viewId) async {
    final bytes = await player.captureVideoFrame(viewId);
    if (bytes == null || !mounted) return null;
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }

  Future<void> _prepareExit() async {
    final player = widget.player;
    final viewId = _viewId;
    final videoSize = _videoSize;
    ui.Image? frame;
    if (viewId != null && player.renderedViewId.value == viewId) {
      final capture = _captureFrame(player, viewId);
      try {
        frame = await capture.timeout(
          const Duration(milliseconds: 180),
          onTimeout: () {
            // The decoder may still finish after the placeholder takes over.
            unawaited(
              capture.then(
                (lateFrame) => lateFrame?.dispose(),
                onError: (Object _) {},
              ),
            );
            return null;
          },
        );
      } on Exception {
        // No readable surface (e.g. protected content). Keep the opaque fill.
      }
    }
    if (!mounted || player != widget.player || viewId != _viewId) {
      frame?.dispose();
      return;
    }
    setState(() {
      _exitFrame = frame;
      _exitVideoSize = videoSize;
    });
    if (viewId == null) return;
    // Submit the cover while Android is still compositing the live surface.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || player != widget.player || viewId != _viewId) return;
    // Offstage omits the platform layer from the route snapshot but keeps its
    // native view alive while Android switches back to the Flutter surface.
    setState(() => _surfaceOffstage = true);
    await WidgetsBinding.instance.endOfFrame;
  }

  @override
  void initState() {
    super.initState();
    _updateMirror();
    _subscribeToSize();
  }

  @override
  void didUpdateWidget(covariant Media3Video oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.player != widget.player ||
        oldWidget.flipX != widget.flipX ||
        oldWidget.flipY != widget.flipY) {
      _updateMirror();
    }
    if (oldWidget.player != widget.player) {
      _viewId = null;
      _exitFrame?.dispose();
      _exitFrame = null;
      _exitVideoSize = null;
      _surfaceOffstage = false;
      _sizeSubscription?.cancel();
      _subscribeToSize();
    }
  }

  @override
  void dispose() {
    _unregisterRoute();
    _exitFrame?.dispose();
    _sizeSubscription?.cancel();
    super.dispose();
  }

  void _updateMirror() {
    unawaited(
      widget.player.setMirror(flipX: widget.flipX, flipY: widget.flipY),
    );
  }

  void _subscribeToSize() {
    _sizeSubscription = widget.player.stream.size.listen((_) {
      if (mounted) setState(() {});
    });
  }

  Widget _buildSurface(BuildContext context) {
    return PlatformViewLink(
      key: ValueKey(widget.player.id),
      viewType: _viewType,
      onCreatePlatformView: (params) {
        _viewId = params.id;
        widget.player.attachVideoView(params.id);
        // Hybrid composition keeps MediaCodec's HDR buffers on a display layer.
        return PlatformViewsService.initExpensiveAndroidView(
          id: params.id,
          viewType: params.viewType,
          layoutDirection: Directionality.of(context),
          creationParams: {'playerId': widget.player.id},
          creationParamsCodec: const StandardMessageCodec(),
        )..addOnPlatformViewCreatedListener(params.onPlatformViewCreated);
      },
      surfaceFactory: (context, controller) => AndroidViewSurface(
        controller: controller as AndroidViewController,
        hitTestBehavior: PlatformViewHitTestBehavior.transparent,
        gestureRecognizers: const {},
      ),
    );
  }

  Size get _videoSize {
    final state = widget.player.state;
    final hasSize = state.width > 0 && state.height > 0;
    final height = hasSize ? state.height.toDouble() : 720.0;
    final aspectRatio =
        widget.aspectRatio ?? (hasSize ? state.width / state.height : 16 / 9);
    return Size(height * aspectRatio, height);
  }

  @override
  Widget build(BuildContext context) {
    final layoutReady = PlayerPopScope.layoutReadyOf(context);
    if (!widget.player.videoEnabled) {
      return ColoredBox(color: widget.fill, child: const SizedBox.expand());
    }
    final videoSize = _exitVideoSize ?? _videoSize;
    final route = _route;
    final entryComplete =
        route == null ||
        (route.transitionAnimation.isCompleted && !route.exitStarted);
    final exiting = _exitVideoSize != null;
    if (_viewId == null && (exiting || !layoutReady || !entryComplete)) {
      return const ColoredBox(color: Colors.black, child: SizedBox.expand());
    }

    return ColoredBox(
      color: widget.fill,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final viewport = constraints.biggest;
          if (viewport.isEmpty) return const SizedBox.shrink();
          final fitted = applyBoxFit(widget.fit, videoSize, viewport);
          // A covering fit needs the whole surface, including its cropped edges.
          final surfaceSize = Size(
            videoSize.width * fitted.destination.width / fitted.source.width,
            videoSize.height * fitted.destination.height / fitted.source.height,
          );
          final rect = widget.alignment.inscribe(
            surfaceSize,
            Offset.zero & viewport,
          );
          return Stack(
            children: [
              Positioned.fromRect(
                rect: rect,
                child: Offstage(
                  offstage: _surfaceOffstage,
                  child: _buildSurface(context),
                ),
              ),
              if (_exitFrame case final frame?)
                Positioned.fromRect(
                  rect: rect,
                  child: Transform.flip(
                    flipX: widget.flipX,
                    flipY: widget.flipY,
                    child: RawImage(image: frame, fit: BoxFit.fill),
                  ),
                )
              else if (exiting)
                const Positioned.fill(child: ColoredBox(color: Colors.black))
              else
                Positioned.fill(
                  child: ValueListenableBuilder<int?>(
                    valueListenable: widget.player.renderedViewId,
                    builder: (_, readyView, _) =>
                        readyView != null && readyView == _viewId
                        ? const SizedBox.shrink()
                        : const ColoredBox(color: Colors.black),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class Media3SubtitleView extends StatefulWidget {
  const Media3SubtitleView({
    super.key,
    required this.player,
    required this.configuration,
    required this.enableDragSubtitle,
    required this.onUpdatePadding,
  });

  final Media3Player player;
  final Media3SubtitleViewConfiguration configuration;
  final bool enableDragSubtitle;
  final ValueChanged<EdgeInsets> onUpdatePadding;

  @override
  State<Media3SubtitleView> createState() => _Media3SubtitleViewState();
}

class _Media3SubtitleViewState extends State<Media3SubtitleView> {
  double? _dragStartPadding;
  double? _dragStartDy;

  @override
  Widget build(BuildContext context) {
    final config = widget.configuration;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onVerticalDragStart: widget.enableDragSubtitle
          ? (details) {
              _dragStartPadding = config.padding.bottom;
              _dragStartDy = details.globalPosition.dy;
            }
          : null,
      onVerticalDragUpdate: widget.enableDragSubtitle
          ? (details) {
              final startPadding = _dragStartPadding;
              final startDy = _dragStartDy;
              if (startPadding == null || startDy == null) return;
              final bottom =
                  (startPadding - (details.globalPosition.dy - startDy)).clamp(
                    0.0,
                    200.0,
                  );
              widget.onUpdatePadding(
                EdgeInsets.only(
                  left: config.padding.left,
                  right: config.padding.right,
                  bottom: bottom,
                ),
              );
            }
          : null,
      onVerticalDragEnd: widget.enableDragSubtitle
          ? (_) {
              _dragStartPadding = null;
              _dragStartDy = null;
            }
          : null,
      child: Padding(
        padding: config.padding,
        child: Align(
          alignment: Alignment.bottomCenter,
          child: ValueListenableBuilder(
            valueListenable: widget.player.subtitleText,
            builder: (context, text, _) => text.isEmpty
                ? const SizedBox.shrink()
                : Stack(
                    alignment: Alignment.center,
                    children: [
                      if (config.strokeStyle case final strokeStyle?)
                        Text(
                          text,
                          textAlign: TextAlign.center,
                          style: strokeStyle,
                        ),
                      Text(
                        text,
                        textAlign: TextAlign.center,
                        style: config.style,
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}
