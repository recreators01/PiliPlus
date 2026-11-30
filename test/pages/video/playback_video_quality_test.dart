import 'dart:typed_data';

import 'package:PiliPlus/models/common/video/base_quality.dart';
import 'package:PiliPlus/pages/setting/models/video_settings.dart';
import 'package:PiliPlus/pages/video/playback_video_quality.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

void main() {
  final half = VideoQuality.high720.code;
  final full = VideoQuality.high1080.code;

  setUpAll(() async {
    GStorage.setting = await Hive.openBox('setting', bytes: Uint8List(0));
  });
  setUp(() => GStorage.setting.clear());
  tearDownAll(Hive.close);

  test('half-screen preload waits for autoplay to enter full screen', () {
    for (final (requested, autoplay, enabled, expected) in [
      (true, false, true, false),
      (true, true, true, true),
      (true, true, false, false),
      (false, true, true, false),
    ]) {
      expect(
        PlaybackVideoQuality.willAutoEnterFullScreen(
          requested: requested,
          autoplay: autoplay,
          enabled: enabled,
        ),
        expected,
      );
    }
  });

  test(
    'upgrades start half screen at 720P and keep the general default',
    () async {
      await GStorage.setting.putAll({
        'defaultVideoQaCellular': VideoQuality.fluent360.code,
        SettingBoxKey.defaultVideoQa: full,
      });
      final video = PlaybackVideoQuality(fullScreen: false);
      expect(video.preferred, half);
      video.onEnterFullScreen();
      expect(video.preferred, full);
      expect(
        GStorage.setting.containsKey(SettingBoxKey.halfScreenVideoQa),
        isFalse,
      );
      final titles = videoSettings.map((setting) => setting.title).toList();
      expect(titles[titles.indexOf('默认画质') + 1], '半屏默认画质');
      expect(titles, contains('B站定向流量支持'));
      expect(
        titles.whereType<String>().where((title) => title.startsWith('蜂窝网络')),
        isEmpty,
      );
    },
  );

  for (final fullScreen in [false, true]) {
    test(
      'manual selection saves only the general default (fullScreen=$fullScreen)',
      () async {
        final customHalf = VideoQuality.fluent360.code;
        await GStorage.setting.put(SettingBoxKey.halfScreenVideoQa, customHalf);
        final video = PlaybackVideoQuality(fullScreen: fullScreen);
        final selected = VideoQuality.clear480.code;
        await video.select(selected, fullScreen: fullScreen);
        expect(video.preferred, selected);
        expect(Pref.defaultVideoQa, selected);
        expect(PlaybackVideoQuality(fullScreen: false).preferred, customHalf);
      },
    );
  }

  test('temporary choices stay with the current video and screen', () async {
    await GStorage.setting.put(SettingBoxKey.tempPlayerConf, true);
    final video = PlaybackVideoQuality(fullScreen: false);
    await video.select(VideoQuality.fluent360.code, fullScreen: false);
    expect(video.preferred, VideoQuality.fluent360.code);
    video.onEnterFullScreen();
    expect(video.preferred, Pref.defaultVideoQa);
    await video.select(full, fullScreen: true);
    expect(video.preferred, full);
    await video.select(half, fullScreen: false);
    video.onEnterFullScreen();
    expect(video.preferred, full);
    expect(GStorage.setting.toMap(), {SettingBoxKey.tempPlayerConf: true});
    expect(
      PlaybackVideoQuality(fullScreen: true).preferred,
      Pref.defaultVideoQa,
    );
  });

  test(
    'changing the temporary setting takes effect in the open player',
    () async {
      final video = PlaybackVideoQuality(fullScreen: true);
      await video.select(full, fullScreen: true);
      await GStorage.setting.put(SettingBoxKey.tempPlayerConf, true);
      await video.select(VideoQuality.fluent360.code, fullScreen: true);
      expect(Pref.defaultVideoQa, full);

      await GStorage.setting.put(SettingBoxKey.tempPlayerConf, false);
      final selected = VideoQuality.clear480.code;
      await video.select(selected, fullScreen: false);
      expect(Pref.defaultVideoQa, selected);
      expect(
        GStorage.setting.containsKey(SettingBoxKey.halfScreenVideoQa),
        isFalse,
      );
      await GStorage.setting.put(SettingBoxKey.tempPlayerConf, true);
      video.onEnterFullScreen();
      expect(video.preferred, selected);
    },
  );

  test('entering full screen uses the saved default after disabling temporary '
      'settings', () async {
    await GStorage.setting.putAll({
      SettingBoxKey.defaultVideoQa: full,
      SettingBoxKey.tempPlayerConf: true,
    });
    final video = PlaybackVideoQuality(fullScreen: true);
    await video.select(VideoQuality.clear480.code, fullScreen: true);
    await GStorage.setting.put(SettingBoxKey.tempPlayerConf, false);
    video.onEnterFullScreen();
    expect(video.preferred, full);
  });
}
