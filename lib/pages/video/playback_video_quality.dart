import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';

/// 当前视频或分 P 的目标画质。
class PlaybackVideoQuality {
  PlaybackVideoQuality({required bool fullScreen})
    : preferred = fullScreen ? Pref.defaultVideoQa : Pref.halfScreenVideoQa;

  int preferred;
  int? _temporaryFullScreenQuality;

  static bool willAutoEnterFullScreen({
    required bool requested,
    required bool autoplay,
    required bool enabled,
  }) => requested && autoplay && enabled;

  void onEnterFullScreen() {
    if (!Pref.tempPlayerConf) _temporaryFullScreenQuality = null;
    preferred = _temporaryFullScreenQuality ?? Pref.defaultVideoQa;
  }

  Future<void> select(int quality, {required bool fullScreen}) async {
    preferred = quality;
    if (Pref.tempPlayerConf) {
      if (fullScreen) _temporaryFullScreenQuality = quality;
    } else {
      _temporaryFullScreenQuality = null;
      await GStorage.setting.put(SettingBoxKey.defaultVideoQa, quality);
    }
  }
}
