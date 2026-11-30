import 'package:PiliPlus/models/video/play/url.dart';
import 'package:PiliPlus/models_new/download/bili_download_entry_info.dart';
import 'package:PiliPlus/models_new/download/bili_download_media_file_info.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final isPgc in [false, true]) {
    test('reads legacy ${isPgc ? 'PGC' : 'UGC'} cache with volume data', () {
      final entry = BiliDownloadEntryInfo(
        isCompleted: true,
        totalBytes: 100,
        downloadedBytes: 100,
        title: 'cached',
        cover: '',
        hasDashAudio: true,
        preferedVideoQuality: 80,
        preferedAudioQuality: 30280,
        guessedTotalBytes: 100,
        totalTimeMilli: 30000,
        danmakuCount: 0,
        avid: 1,
        bvid: 'test',
        pageData: isPgc
            ? null
            : PageInfo(cid: 2, page: 1, hasAlias: false, tid: 0),
        source: isPgc ? SourceInfo(avId: 1, cid: 2) : null,
        ep: isPgc
            ? EpInfo(
                avId: 1,
                page: 1,
                danmaku: 2,
                cover: '',
                episodeId: 3,
                index: '1',
                indexTitle: '',
                from: 'bangumi',
                seasonType: 1,
                width: 1920,
                height: 1080,
                rotate: 0,
              )
            : null,
      );
      final expected = entry.toJson()
        ..['segments'] = [
          {
            'category': 'intro',
            'segment': [0, 1500],
            'UUID': '',
          },
        ];
      final restored = BiliDownloadEntryInfo.fromJson({
        ...expected,
        'volume': {'measured_i': -12, 'target_i': -16},
      }, '');
      expect(restored.cid, 2);
      expect(restored.toJson(), expected);
    });
  }

  test('DASH download files retain track metadata and resolved URLs', () {
    final video = VideoItem.fromJson({
      'id': 80,
      'bandwidth': 12000,
      'codecid': 7,
      'width': 1920,
      'height': 1080,
      'frame_rate': '30',
    }, null);
    final audio = AudioItem.fromJson({'id': 30280});
    for (final (track, url, bandwidth, codec, width, height, fps) in [
      (video, 'video-url', 12000, 7, 1920, 1080, '30'),
      (audio, 'audio-url', 0, 0, 1, 1, ''),
    ]) {
      expect(Type2File.fromTrack(track, url).toJson(), {
        'id': track.id,
        'base_url': url,
        'bandwidth': bandwidth,
        'codecid': codec,
        'width': width,
        'height': height,
        'frame_rate': fps,
        'size': 0,
        'md5': '',
        'no_rexcode': false,
        'dash_drm_type': 0,
      });
    }
  });
}
