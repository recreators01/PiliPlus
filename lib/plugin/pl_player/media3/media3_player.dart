import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/services.dart';

const _channelName = 'com.example.piliplus/media3';

double clampMedia3Volume(double value) => value.clamp(0.0, 1.0);

Map<String, int>? _bufferConfig(double seconds, {required bool isLive}) {
  if (isLive && seconds <= 0) return null;
  final duration = isLive ? seconds.clamp(2, 60) : seconds.clamp(5, 120);
  final maxBufferMs = (duration * Duration.millisecondsPerSecond).round();
  return {
    'minBufferMs': math.min(maxBufferMs, 15000),
    'maxBufferMs': maxBufferMs,
    'bufferForPlaybackMs': 500,
    'bufferForPlaybackAfterRebufferMs': 1000,
    'backBufferMs': isLive ? 0 : maxBufferMs ~/ 2,
  };
}

class Media3Media {
  const Media3Media({
    required this.videoUri,
    List<String>? videoUris,
    this.audioUri,
    this.startPosition = Duration.zero,
    this.userAgent,
    this.headers = const {},
  }) : videoUris = videoUris ?? const [];

  final String videoUri;
  final List<String> videoUris;
  final String? audioUri;
  final Duration startPosition;
  final String? userAgent;
  final Map<String, String> headers;

  Media3Media forPlayback({
    String? replacementVideoUri,
    Duration startPosition = Duration.zero,
  }) => Media3Media(
    videoUri: replacementVideoUri ?? videoUri,
    videoUris: replacementVideoUri == null ? videoUris : const [],
    audioUri: audioUri,
    startPosition: startPosition,
    userAgent: userAgent,
    headers: headers,
  );

  Map<String, Object?> toMap() => {
    'videoUri': videoUri,
    'videoUris': videoUris,
    'audioUri': audioUri,
    'startPositionMs': startPosition.inMilliseconds,
    'userAgent': userAgent,
    'headers': headers,
  };
}

class Media3Subtitle {
  const Media3Subtitle({
    this.uri,
    this.text,
    required this.mimeType,
    this.language = '',
    this.label = '',
  }) : assert(uri != null || text != null);

  factory Media3Subtitle.text(
    String text, {
    String mimeType = 'text/vtt',
    String language = '',
    String label = '',
  }) => Media3Subtitle(
    text: text,
    mimeType: mimeType,
    language: language,
    label: label,
  );

  factory Media3Subtitle.file(
    String path, {
    String? mimeType,
    String language = '',
    String label = '',
  }) {
    final lowerPath = path.toLowerCase();
    return Media3Subtitle(
      uri: path,
      mimeType:
          mimeType ??
          (lowerPath.endsWith('.srt')
              ? 'application/x-subrip'
              : lowerPath.endsWith('.ass')
              ? 'text/x-ssa'
              : 'text/vtt'),
      language: language,
      label: label,
    );
  }

  final String? uri;
  final String? text;
  final String mimeType;
  final String language;
  final String label;

  Map<String, Object?> toMap() => {
    'uri': uri,
    'text': text,
    'mimeType': mimeType,
    'language': language,
    'label': label,
  };
}

class Media3PlaybackError {
  const Media3PlaybackError({
    required this.code,
    required this.name,
    required this.message,
    this.cause,
  });

  factory Media3PlaybackError.fromMap(Map<Object?, Object?> map) {
    return Media3PlaybackError(
      code: (map['code'] as num?)?.toInt() ?? 0,
      name: map['name'] as String? ?? 'UNKNOWN',
      message: map['message'] as String? ?? 'Unknown Media3 error',
      cause: map['cause'] as String?,
    );
  }

  final int code;
  final String name;
  final String message;
  final String? cause;

  bool get isNetworkError => code >= 2001 && code <= 2008;

  bool get isDecoderError => code >= 4001 && code <= 4005;

  @override
  String toString() =>
      '$name ($code): $message${cause == null ? '' : '\n$cause'}';
}

class Media3PlayerState {
  bool playing = false;
  bool buffering = true;
  bool _bufferingForPlayback = false;
  bool get playbackActive => playing || _bufferingForPlayback;
  bool completed = false;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  Duration buffered = Duration.zero;
  int width = 0;
  int height = 0;
  double rate = 1.0;
}

class Media3TrackInfo {
  const Media3TrackInfo({
    required this.type,
    required this.selected,
    required this.supported,
    this.label,
    this.language,
    this.mimeType,
    this.codecs,
    this.bitrate,
    this.width,
    this.height,
    this.frameRate,
  });

  factory Media3TrackInfo.fromMap(Map<Object?, Object?> map) {
    return Media3TrackInfo(
      type: map['type'] as String? ?? 'other',
      selected: map['selected'] as bool? ?? false,
      supported: map['supported'] as bool? ?? false,
      label: map['label'] as String?,
      language: map['language'] as String?,
      mimeType: map['mimeType'] as String?,
      codecs: map['codecs'] as String?,
      bitrate: (map['bitrate'] as num?)?.toInt(),
      width: (map['width'] as num?)?.toInt(),
      height: (map['height'] as num?)?.toInt(),
      frameRate: (map['frameRate'] as num?)?.toDouble(),
    );
  }

  final String type;
  final bool selected;
  final bool supported;
  final String? label;
  final String? language;
  final String? mimeType;
  final String? codecs;
  final int? bitrate;
  final int? width;
  final int? height;
  final double? frameRate;

  @override
  String toString() {
    final details = <String>[
      type,
      if (selected) 'selected',
      if (!supported) 'unsupported',
      if (label?.isNotEmpty == true) label!,
      if (language?.isNotEmpty == true) language!,
      if (mimeType?.isNotEmpty == true) mimeType!,
      if (codecs?.isNotEmpty == true) codecs!,
      if (bitrate != null && bitrate! > 0) '$bitrate bps',
      if (width != null && height != null) '${width}x$height',
      if (frameRate != null) '${frameRate}fps',
    ];
    return details.join(' · ');
  }
}

class Media3PlayerInfo {
  const Media3PlayerInfo({
    required this.engine,
    required this.version,
    required this.position,
    required this.duration,
    required this.buffered,
    required this.videoSize,
    required this.hardwareDecoding,
    required this.tracks,
    this.videoUri,
    this.audioUri,
    this.videoDecoder,
    this.audioDecoder,
  });

  factory Media3PlayerInfo.fromMap(Map<Object?, Object?> map) {
    final tracks =
        (map['tracks'] as List?)
            ?.whereType<Map>()
            .map(Media3TrackInfo.fromMap)
            .toList(growable: false) ??
        const [];
    return Media3PlayerInfo(
      engine: map['engine'] as String? ?? 'AndroidX Media3',
      version: map['version'] as String? ?? '',
      videoUri: map['videoUri'] as String?,
      audioUri: map['audioUri'] as String?,
      position: Duration(
        milliseconds: (map['positionMs'] as num?)?.toInt() ?? 0,
      ),
      duration: Duration(
        milliseconds: (map['durationMs'] as num?)?.toInt() ?? 0,
      ),
      buffered: Duration(
        milliseconds: (map['bufferedMs'] as num?)?.toInt() ?? 0,
      ),
      videoSize: map['videoSize'] as String? ?? '0x0',
      videoDecoder: map['videoDecoder'] as String?,
      audioDecoder: map['audioDecoder'] as String?,
      hardwareDecoding: map['hardwareDecoding'] as bool? ?? true,
      tracks: tracks,
    );
  }

  final String engine;
  final String version;
  final String? videoUri;
  final String? audioUri;
  final Duration position;
  final Duration duration;
  final Duration buffered;
  final String videoSize;
  final String? videoDecoder;
  final String? audioDecoder;
  final bool hardwareDecoding;
  final List<Media3TrackInfo> tracks;
}

class Media3Player {
  Media3Player._({required this.id, required this.videoEnabled}) {
    _eventSubscription = _eventChannel.receiveBroadcastStream().listen(
      _handleEvent,
      onError: (Object error, StackTrace stackTrace) {
        if (!_disposed) {
          _errorController.add(
            Media3PlaybackError(
              code: -1,
              name: 'PLATFORM_ERROR',
              message: error.toString(),
            ),
          );
        }
      },
    );
  }

  static const _channel = MethodChannel(_channelName);
  static int _nextId = 1;

  final int id;
  final bool videoEnabled;
  final state = Media3PlayerState();
  final subtitleText = ValueNotifier('');
  final renderedViewId = ValueNotifier<int?>(null);
  int? _activeViewId;
  bool _disposed = false;

  final _playingController = StreamController<bool>.broadcast();
  final _playbackActiveController = StreamController<bool>.broadcast();
  final _completedController = StreamController<bool>.broadcast();
  final _positionController = StreamController<Duration>.broadcast();
  final _durationController = StreamController<Duration>.broadcast();
  final _bufferController = StreamController<Duration>.broadcast();
  final _bufferingController = StreamController<bool>.broadcast();
  final _sizeController = StreamController<(int, int)>.broadcast();
  final _errorController = StreamController<Media3PlaybackError>.broadcast();

  late final StreamSubscription<dynamic> _eventSubscription;
  EventChannel get _eventChannel => EventChannel('$_channelName/$id/events');

  late final stream = (
    playing: _playingController.stream,
    playbackActive: _playbackActiveController.stream,
    completed: _completedController.stream,
    position: _positionController.stream,
    duration: _durationController.stream,
    buffer: _bufferController.stream,
    buffering: _bufferingController.stream,
    size: _sizeController.stream,
    error: _errorController.stream,
  );

  static Future<Media3Player> create({
    bool videoEnabled = true,
    bool hardwareDecoding = true,
    bool isLive = false,
    double bufferSeconds = 16,
    double liveBufferSeconds = 0,
  }) async {
    final id = _nextId++;
    await _channel.invokeMethod<void>('create', {
      'id': id,
      'videoEnabled': videoEnabled,
      'hardwareDecoding': hardwareDecoding,
      'bufferConfig': ?_bufferConfig(
        isLive ? liveBufferSeconds : bufferSeconds,
        isLive: isLive,
      ),
    });
    return Media3Player._(id: id, videoEnabled: videoEnabled);
  }

  Future<void> open(
    Media3Media media, {
    bool keepPlaybackState = false,
    bool keepSubtitle = false,
  }) => _invoke('open', {
    'media': media.toMap(),
    if (keepPlaybackState) 'keepPlaybackState': true,
    if (keepSubtitle) 'keepSubtitle': true,
  });

  Future<void> play() => _invoke('play');

  Future<void> pause() => _invoke('pause');

  Future<void> seek(Duration position) =>
      _invoke('seek', {'positionMs': position.inMilliseconds});

  Future<void> setRate(double rate) => _invoke('setRate', {'rate': rate});

  Future<void> setMirror({required bool flipX, required bool flipY}) =>
      _invoke('setMirror', {'flipX': flipX, 'flipY': flipY});

  Future<void> setVolume(double volume) =>
      _invoke('setVolume', {'volume': clampMedia3Volume(volume)});

  Future<bool> setSubtitle(Media3Subtitle subtitle) async =>
      await _invoke<bool>('setSubtitle', subtitle.toMap()) == true;

  Future<void> clearSubtitle() => _invoke('clearSubtitle');

  Future<Uint8List?> screenshot() =>
      _channel.invokeMethod<Uint8List>('screenshot', {'id': id});

  void attachVideoView(int viewId) => _activeViewId = viewId;

  Future<Uint8List?> captureVideoFrame(int viewId) =>
      _channel.invokeMethod<Uint8List>('captureVideoFrame', {
        'id': id,
        'viewId': viewId,
      });

  Future<Media3PlayerInfo> inspect() async {
    final result = await _channel.invokeMapMethod<Object?, Object?>('inspect', {
      'id': id,
    });
    return Media3PlayerInfo.fromMap(result ?? const {});
  }

  Future<T?> _invoke<T>(String method, [Map<String, Object?>? arguments]) {
    return _channel.invokeMethod<T>(method, {'id': id, ...?arguments});
  }

  void _handleEvent(dynamic event) {
    if (_disposed) return;
    final map = event as Map<Object?, Object?>;
    switch (map['type']) {
      case 'state':
        _handleState(map);
      case 'surfaceFrame':
        final viewId = map['viewId'] as int;
        if (map['ready'] == true) {
          if (viewId == _activeViewId) renderedViewId.value = viewId;
        } else if (renderedViewId.value == viewId) {
          renderedViewId.value = null;
        }
      case 'error':
        _errorController.add(Media3PlaybackError.fromMap(map));
      case 'cues':
        subtitleText.value = map['text'] as String? ?? '';
    }
  }

  void _handleState(Map<Object?, Object?> map) {
    final oldPlaying = state.playing;
    final oldPlaybackActive = state.playbackActive;
    final oldCompleted = state.completed;
    final oldBuffering = state.buffering;
    final oldWidth = state.width;
    final oldHeight = state.height;
    final oldDuration = state.duration;
    final oldBuffered = state.buffered;

    state
      ..playing = map['playing'] as bool? ?? false
      ..buffering = map['buffering'] as bool? ?? false
      .._bufferingForPlayback = map['bufferingForPlayback'] as bool? ?? false
      ..completed = map['completed'] as bool? ?? false
      ..position = Duration(
        milliseconds: (map['positionMs'] as num?)?.toInt() ?? 0,
      )
      ..duration = Duration(
        milliseconds: math.max(0, (map['durationMs'] as num?)?.toInt() ?? 0),
      )
      ..buffered = Duration(
        milliseconds: math.max(0, (map['bufferedMs'] as num?)?.toInt() ?? 0),
      )
      ..width = (map['width'] as num?)?.toInt() ?? 0
      ..height = (map['height'] as num?)?.toInt() ?? 0
      ..rate = (map['rate'] as num?)?.toDouble() ?? 1;

    if (state.playing != oldPlaying) _playingController.add(state.playing);
    if (state.playbackActive != oldPlaybackActive) {
      _playbackActiveController.add(state.playbackActive);
    }
    if (state.completed != oldCompleted) {
      _completedController.add(state.completed);
    }
    if (state.buffering != oldBuffering) {
      _bufferingController.add(state.buffering);
    }
    if (state.width != oldWidth || state.height != oldHeight) {
      _sizeController.add((state.width, state.height));
    }
    if (state.duration != oldDuration) _durationController.add(state.duration);
    if (state.buffered != oldBuffered) _bufferController.add(state.buffered);
    _positionController.add(state.position);
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _eventSubscription.cancel();
    subtitleText.dispose();
    renderedViewId.dispose();
    try {
      await _invoke<void>('dispose');
    } on MissingPluginException {
      // The engine is already detached.
    }
    await Future.wait([
      _playingController.close(),
      _playbackActiveController.close(),
      _completedController.close(),
      _positionController.close(),
      _durationController.close(),
      _bufferController.close(),
      _bufferingController.close(),
      _sizeController.close(),
      _errorController.close(),
    ]);
  }
}
