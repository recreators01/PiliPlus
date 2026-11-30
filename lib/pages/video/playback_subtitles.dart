import 'dart:async';

import 'package:PiliPlus/plugin/pl_player/media3/media3_player.dart';
import 'package:flutter/foundation.dart';

typedef _ApplyTrack = Future<bool> Function(Media3Subtitle? track);
typedef _Selection = ({int request, int index, Media3Subtitle? track});
typedef _Pending = ({_Selection selection, Completer<void> result});

/// Keeps a subtitle selection across player opens within the same video part.
class PlaybackSubtitles {
  PlaybackSubtitles(this.onSelected);

  final ValueChanged<int> onSelected;
  int _request = 0;
  bool get hasRequest => _request != 0;
  bool isCurrentRequest(int request) => request == _request;
  static const _Selection _off = (request: 0, index: 0, track: null);
  _Selection _applied = _off;
  _ApplyTrack? _apply;
  _Pending? _pending;
  bool _unavailable = false;
  bool _needsRestore = true;

  int beginRequest() {
    _pending?.result.complete();
    _pending = null;
    return ++_request;
  }

  Future<void> select(int request, int index, Media3Subtitle? track) async {
    if (!isCurrentRequest(request)) return;
    if (_unavailable) throw StateError('播放器未就绪');
    final pending = (
      selection: (request: request, index: index, track: track),
      result: Completer<void>(),
    );
    _pending = pending;
    if (_apply case final apply?) {
      unawaited(_applySelection(apply, pending.selection, pending.result));
    }
    await pending.result.future;
  }

  void opening() {
    _apply = null;
    _unavailable = false;
    _needsRestore = true;
    onSelected(0);
  }

  void ready(Future<bool> Function(Media3Subtitle? track) apply) {
    _apply = apply;
    final pending = _pending;
    unawaited(
      _applySelection(apply, pending?.selection ?? _applied, pending?.result),
    );
  }

  // Each open supplies a new callback, even when reusing the native player.
  Future<void> _applySelection(
    _ApplyTrack apply,
    _Selection selection,
    Completer<void>? result,
  ) async {
    final bool accepted;
    try {
      accepted = await apply(selection.track);
    } catch (error, stack) {
      if (!identical(apply, _apply)) return;
      if (result == null) {
        if (kDebugMode) debugPrint('Restore subtitle: $error\n$stack');
      } else if (identical(_pending?.result, result)) {
        _pending = null;
        result.completeError(error, stack);
        if (_needsRestore) unawaited(_applySelection(apply, _applied, null));
      }
      return;
    }
    if (!identical(apply, _apply)) return;
    if (accepted && selection.request >= _applied.request) {
      _applied = selection;
      _needsRestore = false;
      onSelected(selection.index);
    }
    if (result != null && identical(_pending?.result, result)) {
      _pending = null;
      result.complete();
    }
  }

  void unavailable() {
    _apply = null;
    _unavailable = true;
    _pending?.result.completeError(StateError('播放器未就绪'));
    _pending = null;
  }

  void reset() {
    beginRequest();
    _request = 0;
    _applied = _off;
    opening();
  }
}
