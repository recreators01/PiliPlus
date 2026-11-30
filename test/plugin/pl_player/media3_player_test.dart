import 'dart:async';
import 'dart:convert';

import 'package:PiliPlus/plugin/pl_player/media3/media3_player.dart';
import 'package:PiliPlus/plugin/pl_player/media3/media3_player_view.dart';
import 'package:PiliPlus/plugin/pl_player/widgets/player_pop_scope.dart';
import 'package:PiliPlus/router/player_page_route.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show MaterialApp;

Future<Media3Player> _createPlayer(
  WidgetTester tester,
  List<MethodCall> platformCalls, {
  Future<Uint8List?> Function(MethodCall)? capture,
  Future<Media3Player> Function() create = Media3Player.create,
  List<MethodCall>? playerCalls,
}) async {
  const channel = MethodChannel('com.example.piliplus/media3');
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async {
    playerCalls?.add(call);
    if (call.method == 'captureVideoFrame') return capture!(call);
    if (call.method == 'create') {
      final id = call.arguments['id'];
      messenger.setMockMethodCallHandler(
        MethodChannel('${channel.name}/$id/events'),
        (call) async => null,
      );
    }
    return null;
  });
  messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
    call,
  ) async {
    platformCalls.add(call);
    return null;
  });
  final player = await create();
  addTearDown(player.dispose);
  return player;
}

Future<void> _sendSurfaceFrame(
  WidgetTester tester,
  Media3Player player,
  int viewId, {
  required bool ready,
}) => _sendEvent(tester, player, {
  'type': 'surfaceFrame',
  'viewId': viewId,
  'ready': ready,
});

Future<void> _sendEvent(
  WidgetTester tester,
  Media3Player player,
  Map<String, Object?> event,
) async {
  tester.binding.channelBuffers.push(
    'com.example.piliplus/media3/${player.id}/events',
    const StandardMethodCodec().encodeSuccessEnvelope(event),
    (_) {},
  );
  await tester.idle();
  await tester.pump();
}

void main() {
  testWidgets('playbackActive follows intent and legacy state events', (
    tester,
  ) async {
    final player = await _createPlayer(tester, []);
    final events = <bool>[];
    final subscription = player.stream.playbackActive.listen(events.add);
    addTearDown(subscription.cancel);

    await _sendEvent(tester, player, {
      'type': 'state',
      'playing': false,
      'buffering': true,
      'bufferingForPlayback': true,
    });
    expect(player.state.playbackActive, isTrue);
    expect(events, [true]);

    await _sendEvent(tester, player, {
      'type': 'state',
      'playing': false,
      'buffering': true,
      'bufferingForPlayback': true,
    });
    expect(events, [true]);

    await _sendEvent(tester, player, {
      'type': 'state',
      'playing': false,
      'buffering': true,
      'bufferingForPlayback': false,
    });
    expect(player.state.playbackActive, isFalse);
    expect(events, [true, false]);

    await _sendEvent(tester, player, {
      'type': 'state',
      'playing': true,
      'buffering': false,
    });
    expect(player.state.playbackActive, isTrue);
    expect(events, [true, false, true]);

    await _sendEvent(tester, player, {
      'type': 'state',
      'playing': false,
      'buffering': true,
    });
    expect(player.state.playbackActive, isFalse);
    expect(events, [true, false, true, false]);
  });

  testWidgets('create sends bounded buffers or keeps live defaults', (
    tester,
  ) async {
    for (final (live, seconds, maxMs) in [
      (false, 16.0, 16000),
      (false, 1.0, 5000),
      (false, 200.0, 120000),
      (true, 0.0, 0),
      (true, 1.0, 2000),
      (true, 80.0, 60000),
    ]) {
      final calls = <MethodCall>[];
      await _createPlayer(
        tester,
        [],
        playerCalls: calls,
        create: () => Media3Player.create(
          isLive: live,
          bufferSeconds: seconds,
          liveBufferSeconds: seconds,
        ),
      );
      final args = calls.single.arguments as Map;
      if (maxMs == 0) {
        expect(args.containsKey('bufferConfig'), isFalse);
      } else {
        expect(args['bufferConfig'], {
          'minBufferMs': maxMs.clamp(0, 15000),
          'maxBufferMs': maxMs,
          'bufferForPlaybackMs': 500,
          'bufferForPlaybackAfterRebufferMs': 1000,
          'backBufferMs': live ? 0 : maxMs ~/ 2,
        });
      }
    }
  });

  testWidgets('only a track replacement asks Media3 to retain playback state', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    final player = await _createPlayer(tester, [], playerCalls: calls);
    await player.open(const Media3Media(videoUri: 'half.m4s'));
    await player.open(
      const Media3Media(videoUri: 'full.m4s'),
      keepPlaybackState: true,
    );
    final opens = calls.where((call) => call.method == 'open');
    expect(
      opens.map((call) => call.arguments['keepPlaybackState']),
      [null, true],
    );
  });

  test('Media3Media serializes separate audio and request headers', () {
    const media = Media3Media(
      videoUri: 'https://example.com/video.m4s',
      audioUri: 'https://example.com/audio.m4s',
      startPosition: Duration(milliseconds: 1234),
      userAgent: 'PiliPlus',
      headers: {'Referer': 'https://www.bilibili.com'},
    );

    expect(media.toMap(), {
      'videoUri': 'https://example.com/video.m4s',
      'videoUris': <String>[],
      'audioUri': 'https://example.com/audio.m4s',
      'startPositionMs': 1234,
      'userAgent': 'PiliPlus',
      'headers': {'Referer': 'https://www.bilibili.com'},
    });
  });

  test('retries retain segments and replacing a track clears them', () {
    const media = Media3Media(
      videoUri: 'part1',
      videoUris: ['part1', 'part2'],
      audioUri: 'audio',
      startPosition: Duration(seconds: 2),
      userAgent: 'agent',
      headers: {'Referer': 'media'},
    );
    final retry = media.forPlayback(startPosition: const Duration(seconds: 8));
    expect(retry.toMap(), {...media.toMap(), 'startPositionMs': 8000});
    final replacement = media.forPlayback(replacementVideoUri: 'full');
    expect(replacement.toMap(), {
      ...media.toMap(),
      'videoUri': 'full',
      'videoUris': isEmpty,
      'startPositionMs': 0,
    });
  });

  test('Media3Media preserves segmented video sources', () {
    const media = Media3Media(
      videoUri: 'https://example.com/part-1.flv',
      videoUris: [
        'https://example.com/part-1.flv',
        'https://example.com/part-2.flv',
      ],
    );

    expect(media.toMap()['videoUris'], [
      'https://example.com/part-1.flv',
      'https://example.com/part-2.flv',
    ]);
  });

  test('parses Media3 network and decoder errors', () {
    final networkError = Media3PlaybackError.fromMap({
      'code': 2003,
      'name': 'ERROR_CODE_IO_BAD_HTTP_STATUS',
      'message': 'HTTP 403',
    });
    final decoderError = Media3PlaybackError.fromMap({
      'code': 4003,
      'name': 'ERROR_CODE_DECODER_INIT_FAILED',
      'message': 'media codec init failed',
    });

    expect(networkError.isNetworkError, isTrue);
    expect(networkError.isDecoderError, isFalse);
    expect(decoderError.isNetworkError, isFalse);
    expect(decoderError.isDecoderError, isTrue);
  });

  test('classifies network error code boundaries', () {
    for (final (code, expected) in [
      (2000, false),
      (2001, true),
      (2008, true),
      (2009, false),
    ]) {
      final error = Media3PlaybackError.fromMap({'code': code});
      expect(error.isNetworkError, expected, reason: 'code $code');
    }
  });

  test('clamps player volume to the platform-supported range', () {
    expect(clampMedia3Volume(-1), 0);
    expect(clampMedia3Volume(0.5), 0.5);
    expect(clampMedia3Volume(2), 1);
  });

  testWidgets('subtitle fill and stroke follow the active player', (
    tester,
  ) async {
    final first = await _createPlayer(tester, []);
    final second = await _createPlayer(tester, []);
    Future<void> show(Media3Player player) => tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Media3SubtitleView(
          player: player,
          configuration: const Media3SubtitleViewConfiguration(
            style: TextStyle(),
            strokeStyle: TextStyle(),
            padding: EdgeInsets.zero,
          ),
          enableDragSubtitle: false,
          onUpdatePadding: (_) {},
        ),
      ),
    );
    Future<void> subtitle(Media3Player player, String text) async {
      await _sendEvent(tester, player, {'type': 'cues', 'text': text});
      expect(player.subtitleText.value, text);
    }

    await show(first);
    await subtitle(first, 'first line\nsecond line');
    expect(find.text('first line\nsecond line'), findsNWidgets(2));
    await show(second);
    expect(find.byType(Text), findsNothing);
    await subtitle(first, 'old player');
    expect(find.byType(Text), findsNothing);
    await subtitle(second, 'active player');
    expect(find.text('active player'), findsNWidgets(2));
    await subtitle(second, '');
    expect(find.byType(Text), findsNothing);
  });

  testWidgets('fits one hybrid Android surface for the active player', (
    tester,
  ) async {
    final platformCalls = <MethodCall>[];
    final playerCalls = <MethodCall>[];
    final player = await _createPlayer(
      tester,
      platformCalls,
      playerCalls: playerCalls,
    );
    player.state
      ..width = 1920
      ..height = 960;

    Future<void> showVideo(
      BoxFit fit, {
      bool flipX = false,
      bool flipY = false,
    }) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox(
              width: 200,
              height: 160,
              child: Media3Video(
                player: player,
                fill: const Color(0xff000000),
                fit: fit,
                flipX: flipX,
                flipY: flipY,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final surface = find.byType(AndroidViewSurface);
    await showVideo(BoxFit.contain);
    expect(tester.getSize(surface), const Size(200, 100));
    await showVideo(BoxFit.cover);
    expect(tester.getSize(surface), const Size(320, 160));
    expect(
      tester.getCenter(surface),
      tester.getCenter(find.byType(Media3Video)),
    );

    final args = platformCalls
        .singleWhere((c) => c.method == 'create')
        .arguments;
    expect(args['viewType'], 'com.example.piliplus/media3/video');
    expect(args['hybrid'], isTrue);
    final bytes = args['params'] as Uint8List;
    final params = const StandardMessageCodec().decodeMessage(
      ByteData.sublistView(bytes),
    );
    expect(params, {'playerId': player.id});

    await showVideo(BoxFit.cover, flipX: true);
    await showVideo(BoxFit.cover, flipX: true, flipY: true);
    await showVideo(BoxFit.cover, flipY: true);
    await showVideo(BoxFit.cover);
    expect(
      playerCalls
          .where((call) => call.method == 'setMirror')
          .map((call) => call.arguments),
      [
        for (final (x, y) in [
          (false, false),
          (true, false),
          (true, true),
          (false, true),
          (false, false),
        ])
          {'id': player.id, 'flipX': x, 'flipY': y},
      ],
    );
    expect(
      platformCalls.where((call) => call.method == 'create'),
      hasLength(1),
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('subscribes to size changes from the replacement player', (
    tester,
  ) async {
    final platformCalls = <MethodCall>[];
    final first = await _createPlayer(tester, platformCalls);
    final second = await _createPlayer(tester, platformCalls);
    first.state
      ..width = 1920
      ..height = 1080;
    second.state
      ..width = 1920
      ..height = 1080;
    final activePlayer = ValueNotifier(first);
    addTearDown(activePlayer.dispose);

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 200,
            height: 160,
            child: ValueListenableBuilder(
              valueListenable: activePlayer,
              builder: (_, player, _) => Media3Video(
                player: player,
                fill: const Color(0xff000000),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final surface = find.byType(AndroidViewSurface);
    expect(tester.getSize(surface), const Size(200, 112.5));

    activePlayer.value = second;
    await tester.pumpAndSettle();
    expect(tester.getSize(surface), const Size(200, 112.5));

    await _sendEvent(tester, first, {
      'type': 'state',
      'width': 1000,
      'height': 1000,
    });
    expect(tester.getSize(surface), const Size(200, 112.5));

    await _sendEvent(tester, second, {
      'type': 'state',
      'width': 1000,
      'height': 750,
    });
    expect(tester.getSize(surface), const Size(200, 150));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a preloaded panel restores the surface for a new player', (
    tester,
  ) async {
    final platformCalls = <MethodCall>[];
    final first = await _createPlayer(tester, platformCalls);
    final second = await _createPlayer(tester, platformCalls);
    final activePlayer = ValueNotifier<Media3Player?>(null);
    addTearDown(activePlayer.dispose);
    final panelKey = GlobalKey();
    final navigatorKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(navigatorKey: navigatorKey, home: const SizedBox.shrink()),
    );
    final route = PlayerPageRoute<void>(
      page: () => ValueListenableBuilder(
        valueListenable: activePlayer,
        builder: (_, player, _) => PlayerPopScope(
          key: panelKey,
          canPop: true,
          onPopInvokedWithResult: (_, _) {},
          child: player == null
              ? const SizedBox.shrink()
              : Media3Video(player: player, fill: const Color(0xff000000)),
        ),
      ),
    );
    navigatorKey.currentState!.push(route);
    await tester.pumpAndSettle();
    expect(panelKey.currentState?.mounted, isTrue);
    final surface = find.byType(AndroidViewSurface);
    expect(surface, findsNothing);

    activePlayer.value = first;
    await tester.pumpAndSettle();
    expect(surface, findsOneWidget);
    final painted = route.prepareVideoExit!();
    await tester.pump();
    expect(surface, findsOneWidget);
    await tester.pump();
    await painted;
    expect(surface, findsNothing);

    activePlayer.value = second;
    await tester.pumpAndSettle();
    expect(surface, findsOneWidget);
    expect(
      platformCalls.where((call) => call.method == 'create'),
      hasLength(2),
    );
    navigatorKey.currentState!.pop();
    await tester.pumpAndSettle();
    expect(panelKey.currentContext, isNull);
  });

  testWidgets('hands the visible frame to the route before reversing', (
    tester,
  ) async {
    final platformCalls = <MethodCall>[];
    final captures = <MethodCall>[];
    final captureResult = Completer<Uint8List?>();
    final player = await _createPlayer(
      tester,
      platformCalls,
      capture: (call) {
        captures.add(call);
        return captureResult.future;
      },
    );
    final navigatorKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(navigatorKey: navigatorKey, home: const SizedBox.expand()),
    );
    final navigator = navigatorKey.currentState!;
    final panel = ValueNotifier((layoutReady: false, canPop: false));
    addTearDown(panel.dispose);
    final popResults = <bool>[];
    const overlayKey = ValueKey('buffering overlay');
    final route = PlayerPageRoute<void>(
      settings: const RouteSettings(name: '/videoV'),
      page: () => ValueListenableBuilder(
        valueListenable: panel,
        builder: (_, state, child) => PlayerPopScope(
          layoutReady: state.layoutReady,
          canPop: state.canPop,
          onPopInvokedWithResult: (didPop, _) => popResults.add(didPop),
          child: child!,
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Media3Video(player: player, fill: const Color(0xff102030)),
            const SizedBox(key: overlayKey),
          ],
        ),
      ),
    );
    navigator.push(route);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(route.animation!.status, AnimationStatus.forward);
    expect(find.byType(AndroidViewSurface), findsNothing);
    await tester.pumpAndSettle();
    expect(find.byType(AndroidViewSurface), findsNothing);
    panel.value = (layoutReady: true, canPop: false);
    await tester.pumpAndSettle();
    final viewId =
        platformCalls.singleWhere((c) => c.method == 'create').arguments['id']
            as int;
    final shutter = find.descendant(
      of: find.byType(Media3Video),
      matching: find.byWidgetPredicate(
        (w) => w is ColoredBox && w.color == const Color(0xff000000),
      ),
    );
    expect(shutter, findsOneWidget);
    await _sendSurfaceFrame(tester, player, viewId + 1, ready: true);
    expect(shutter, findsOneWidget);
    await _sendSurfaceFrame(tester, player, viewId, ready: true);
    await _sendSurfaceFrame(tester, player, viewId + 1, ready: false);
    expect(shutter, findsNothing);
    await navigator.maybePop();
    await tester.pump();
    expect(popResults, [false]);
    expect(find.byType(AndroidViewSurface), findsOneWidget);

    navigator.push(
      RawDialogRoute<void>(
        barrierLabel: 'Dismiss',
        pageBuilder: (_, _, _) => const SizedBox.shrink(),
      ),
    );
    await tester.pumpAndSettle();
    navigator.pop();
    await tester.pumpAndSettle();
    expect(popResults, [false]);
    expect(find.byKey(overlayKey), findsOneWidget);
    expect(platformCalls.where((c) => c.method == 'dispose'), isEmpty);
    expect(captures, isEmpty);

    panel.value = (layoutReady: false, canPop: true);
    await tester.pump();
    await navigator.maybePop();
    await tester.pump();
    expect(popResults, [false, true]);
    expect(captures.single.arguments, {'id': player.id, 'viewId': viewId});
    expect(route.animation!.value, 1);
    expect(find.byType(AndroidViewSurface), findsOneWidget);
    // One red pixel is enough to exercise decoding without a media source.
    captureResult.complete(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAA'
        'DElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC',
      ),
    );
    await tester.pump();
    final still = find.byType(RawImage);
    // Engine image decoding runs outside the widget test's fake clock.
    for (var i = 0; i < 40 && still.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump();
    }
    expect(tester.widget<RawImage>(still).image!.width, 1);
    expect(find.byType(AndroidViewSurface), findsOneWidget);
    expect(route.animation!.value, 1);
    await tester.pump();
    expect(find.byType(AndroidViewSurface), findsNothing);
    expect(find.byKey(overlayKey), findsOneWidget);
    final disposals = platformCalls.where((c) => c.method == 'dispose');
    expect(disposals, isEmpty);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(route.animation!.status, AnimationStatus.reverse);
    expect(route.animation!.value, inExclusiveRange(0, 1));
    expect(still, findsOneWidget);
    expect(find.byKey(overlayKey), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.byType(Media3Video), findsNothing);
    expect(disposals, hasLength(1));
  });

  testWidgets('rapid returns and re-entry isolate native view readiness', (
    tester,
  ) async {
    final platformCalls = <MethodCall>[];
    final player = await _createPlayer(tester, platformCalls);
    final navigatorKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(navigatorKey: navigatorKey, home: const SizedBox.expand()),
    );
    final navigator = navigatorKey.currentState!;
    void openPlayer() {
      navigator.push(
        PlayerPageRoute<void>(
          page: () =>
              Media3Video(player: player, fill: const Color(0xff102030)),
        ),
      );
    }

    openPlayer();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    navigator.pop();
    await tester.pumpAndSettle();
    final creates = platformCalls.where((c) => c.method == 'create');
    expect(creates, isEmpty);

    openPlayer();
    await tester.pumpAndSettle();
    final firstId = creates.single.arguments['id'] as int;
    navigator.pop();
    await tester.pumpAndSettle();
    openPlayer();
    await tester.pumpAndSettle();
    final secondId = creates.last.arguments['id'] as int;
    expect(secondId, isNot(firstId));
    final shutter = find.descendant(
      of: find.byType(Media3Video),
      matching: find.byWidgetPredicate(
        (w) => w is ColoredBox && w.color == const Color(0xff000000),
      ),
    );
    await _sendSurfaceFrame(tester, player, firstId, ready: true);
    expect(shutter, findsOneWidget);
    await _sendSurfaceFrame(tester, player, secondId, ready: true);
    await _sendSurfaceFrame(tester, player, firstId, ready: true);
    await tester.pump();
    expect(shutter, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final timeout in [false, true]) {
    final failure = timeout ? 'timed-out' : 'failed';
    testWidgets('a $failure capture keeps the placeholder through the exit', (
      tester,
    ) async {
      final platformCalls = <MethodCall>[];
      final reply = Completer<Uint8List?>();
      final player = await _createPlayer(
        tester,
        platformCalls,
        capture: (_) => reply.future,
      );
      final navigatorKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(navigatorKey: navigatorKey, home: const SizedBox.expand()),
      );
      final route = PlayerPageRoute<void>(
        page: () => Media3Video(player: player, fill: const Color(0xff000000)),
      );
      navigatorKey.currentState!.push(route);
      await tester.pumpAndSettle();
      final viewId =
          platformCalls.singleWhere((c) => c.method == 'create').arguments['id']
              as int;
      await _sendSurfaceFrame(tester, player, viewId, ready: true);
      navigatorKey.currentState!.pop();
      if (timeout) {
        await tester.pump(const Duration(milliseconds: 190));
      } else {
        reply.complete(null);
      }
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(route.animation!.status, AnimationStatus.reverse);
      expect(find.byType(Media3Video), findsOneWidget);
      expect(find.byType(AndroidViewSurface), findsNothing);
      expect(find.byType(RawImage), findsNothing);
      await tester.pumpAndSettle();
      expect(find.byType(Media3Video), findsNothing);
      if (timeout) {
        reply.complete(null);
        await tester.pump();
      }
    });
  }
}
