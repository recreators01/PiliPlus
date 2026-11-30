import 'package:PiliPlus/models/common/video/base_quality.dart';
import 'package:PiliPlus/models/video/play/url.dart';
import 'package:PiliPlus/utils/video_utils.dart';
import 'package:flutter_test/flutter_test.dart';

VideoItem _track(VideoQuality quality, [String codec = 'av01']) =>
    VideoItem(id: quality.code, quality: quality, codecs: codec);

void main() {
  final high = _track(VideoQuality.high1080, 'hev1');
  final low = _track(VideoQuality.clear480);
  final tracks = [low, high];

  test('selects the requested quality from the available tracks', () {
    final track = VideoUtils.findTargetVideo(tracks, high.id, [.HEVC]);
    expect(track, same(high));
  });

  test('download tracks carry their own short quality description', () {
    final middle = VideoQuality.high720.code;
    final videos = PlayUrlModel.fromJson({
      'dash': {
        'video': [
          for (final id in [high.id, middle, low.id])
            {'id': id, 'codecs': 'av01'},
        ],
      },
      'support_formats': [
        {
          'quality': high.id,
          'new_description': 'Full HD',
          'display_desc': 'FHD',
        },
        {'quality': middle},
      ],
    }).dash!.video!;

    for (final (id, expected) in [
      (high.id, 'FHD'),
      (middle, VideoQuality.high720.shortDesc),
      (low.id, VideoQuality.clear480.shortDesc),
    ]) {
      final track = VideoUtils.findTargetVideo(videos, id, [.AV1]);
      expect(track.quality.shortDesc, expected);
    }
  });

  test('falls back to the closest lower quality before choosing a codec', () {
    final track = VideoUtils.findTargetVideo(
      tracks,
      VideoQuality.high720.code,
      [.HEVC, .AV1],
    );
    expect(track, same(low));
  });

  test('quality menus retain server order, labels and locked formats', () {
    final options = PlayUrlModel.fromJson({
      'dash': {
        'video': [
          {'id': low.id},
          {'id': high.id},
          {'id': low.id},
        ],
      },
      'support_formats': [
        {'quality': 120, 'new_description': '4K', 'format': 'dash4k'},
        {'quality': high.id, 'display_desc': 'Full HD'},
      ],
    }).videoQualityOptions;
    expect(options, [
      (code: 120, label: '4K', format: 'dash4k', enabled: false),
      (code: high.id, label: 'Full HD', format: null, enabled: true),
      (code: low.id, label: low.quality.desc, format: null, enabled: true),
    ]);
    expect(
      PlayUrlModel(dash: Dash(video: tracks)).videoQualityOptions
          .map((option) => option.code),
      [low.id, high.id],
    );
  });

  test('uses the lowest track when all qualities exceed the target', () {
    final track = VideoUtils.findTargetVideo(
      tracks,
      VideoQuality.speed240.code,
      [.HEVC],
    );
    expect(track, same(low));
  });

  for (final codec in ['dvh1.08.06', 'dvhe.05.06']) {
    test('respects codec order and recognizes Dolby Vision $codec', () {
      final hevc = _track(VideoQuality.dolbyVision, 'hev1.2.4.L120.B0');
      final dolby = _track(VideoQuality.dolbyVision, codec);
      final tracks = [hevc, dolby];
      expect(
        VideoUtils.findTargetVideo(tracks, dolby.id, [.DVH1, .HEVC]),
        same(dolby),
      );
      expect(
        VideoUtils.findTargetVideo(tracks, dolby.id, [.HEVC, .DVH1]),
        same(hevc),
      );
      expect(VideoUtils.findTargetVideo(tracks, dolby.id, [.AVC]), same(hevc));
    });
  }
}
