import 'dart:async';

import 'package:PiliPlus/pages/video/playback_subtitles.dart';
import 'package:PiliPlus/plugin/pl_player/media3/media3_player.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final a = Media3Subtitle.text('A');
  final b = Media3Subtitle.file('/B.srt');
  late List<int> selected;
  late PlaybackSubtitles playback;
  Future<void> select(int index, Media3Subtitle? track) =>
      playback.select(playback.beginRequest(), index, track);

  setUp(() {
    selected = [];
    playback = PlaybackSubtitles(selected.add);
  });

  test('an import queued during open reports its own error and restores the last track', () async {
    playback.ready((_) async => true);
    await select(1, a);
    playback.opening();
    final calls = <Media3Subtitle?>[];
    final nativeResult = Completer<bool>();
    final failure = StateError('unreadable B.srt');
    final imported = select(2, b);
    final reported = expectLater(imported, throwsA(same(failure)));

    playback.ready((track) async {
      calls.add(track);
      return track == b ? nativeResult.future : true;
    });
    expect(calls, [b]);
    nativeResult.completeError(failure);
    await reported;
    await Future<void>.delayed(Duration.zero);
    expect(calls, [b, a]);
    expect(selected.last, 1);
  });

  test('A then B then off settles both replaced requests and applies only off on open', () async {
    final first = select(1, a);
    final second = select(2, b);
    final off = select(0, null);
    await Future.wait([first, second]);
    final calls = <Media3Subtitle?>[];
    playback.ready((track) async {
      calls.add(track);
      return true;
    });
    await off;
    expect(calls, [null]);
    expect(selected, [0]);
  });

  test('reset completes an in-flight import and ignores its late result in the new part', () async {
    final previous = Completer<bool>();
    playback.ready((track) async => track == a ? previous.future : true);
    final old = select(1, a);
    playback.reset();
    await old;
    playback.ready((_) async => true);
    await select(2, b);
    previous.complete(true);
    await Future<void>.delayed(Duration.zero);
    expect(selected.last, 2);
    expect(selected, isNot(contains(1)));
  });

  test(
    'closing subtitles ignores stale successes and errors on the same player',
    () async {
      final aResult = Completer<bool>();
      final bResult = Completer<bool>();
      playback.ready((track) async {
        if (track == a) return aResult.future;
        if (track == b) return bResult.future;
        return true;
      });
      final first = select(1, a);
      final second = select(2, b);
      await select(0, null);
      await Future.wait([first, second]);
      aResult.complete(true);
      bResult.completeError(StateError('obsolete error'));
      await Future<void>.delayed(Duration.zero);
      expect(selected.last, 0);
      expect(selected, isNot(contains(1)));
    },
  );

  test(
    'initialization failure releases waiting and future selections until retry',
    () async {
      final imported = select(1, a);
      final reported = expectLater(imported, throwsStateError);
      playback.unavailable();
      await reported;
      await expectLater(select(2, b), throwsStateError);
      playback.opening();
      final retry = select(2, b);
      playback.ready((_) async => true);
      await retry;
      expect(selected.last, 2);
    },
  );
}
