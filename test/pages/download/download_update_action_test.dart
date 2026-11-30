import 'package:PiliPlus/models_new/download/bili_download_entry_info.dart';
import 'package:PiliPlus/pages/download/download_action_mixin.dart';
import 'package:PiliPlus/services/download/download_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('download update actions retain labels and service mappings', () async {
    final service = _RecordingDownloadService();
    final entry = BiliDownloadEntryInfo(
      isCompleted: false,
      totalBytes: 0,
      downloadedBytes: 0,
      title: '',
      cover: '',
      preferedVideoQuality: 0,
      guessedTotalBytes: 0,
      totalTimeMilli: 0,
      danmakuCount: 0,
      avid: 0,
      bvid: '',
    );

    expect(
      DownloadUpdateAction.values.map((action) => action.label),
      ['更新弹幕', '更新片段', '更新合集信息', '更新字幕、分段信息'],
    );
    for (final action in DownloadUpdateAction.values) {
      expect(await action.updateEntry(service, entry), isTrue);
    }
    expect(service.calls, [
      'danmaku-update',
      'segments',
      'season-info',
      'play-info',
    ]);
  });
}

class _RecordingDownloadService implements DownloadService {
  final calls = <String>[];

  @override
  Future<bool> downloadDanmaku({
    required BiliDownloadEntryInfo entry,
    bool isUpdate = false,
  }) async {
    calls.add(isUpdate ? 'danmaku-update' : 'danmaku');
    return true;
  }

  @override
  Future<bool> updateSegments(BiliDownloadEntryInfo entry) async {
    calls.add('segments');
    return true;
  }

  @override
  Future<bool> updateSeasonInfo(
    BiliDownloadEntryInfo entry, {
    bool refresh = false,
  }) async {
    calls.add('season-info');
    return true;
  }

  @override
  Future<bool> updatePlayInfo(BiliDownloadEntryInfo entry) async {
    calls.add('play-info');
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
