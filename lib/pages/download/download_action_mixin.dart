import 'package:PiliPlus/models_new/download/bili_download_entry_info.dart';
import 'package:PiliPlus/models_new/download/download_info.dart';
import 'package:PiliPlus/pages/common/multi_select/base.dart';
import 'package:PiliPlus/services/download/download_service.dart';
import 'package:PiliPlus/utils/extension/iterable_ext.dart';
import 'package:PiliPlus/utils/page_utils.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

enum DownloadUpdateAction {
  danmaku('更新弹幕'),
  segments('更新片段'),
  seasonInfo('更新合集信息'),
  playInfo('更新字幕、分段信息');

  const DownloadUpdateAction(this.label);

  final String label;

  Future<bool> updateEntry(
    DownloadService service,
    BiliDownloadEntryInfo entry,
  ) => switch (this) {
    .danmaku => service.downloadDanmaku(entry: entry, isUpdate: true),
    .segments => service.updateSegments(entry),
    .seasonInfo => service.updateSeasonInfo(entry),
    .playInfo => service.updatePlayInfo(entry),
  };
}

class DownloadUpdateBatch {
  DownloadUpdateBatch._(this._updateEntry);

  final Future<bool> Function(BiliDownloadEntryInfo) _updateEntry;
  bool _cancelled = false;

  static Future<bool> run(
    int count,
    Future<bool> Function(BiliDownloadEntryInfo) updateEntry,
    Future<bool> Function(DownloadUpdateBatch) update, {
    VoidCallback? onDismiss,
  }) async {
    if (count == 0) return false;
    const maxCount = 1000;
    if (count > maxCount) {
      SmartDialog.showToast('数量超过$maxCount');
      return false;
    }

    final batch = DownloadUpdateBatch._(updateEntry);
    SmartDialog.showLoading(
      onDismiss: () {
        batch._cancelled = true;
        onDismiss?.call();
      },
    );
    bool success = false;
    try {
      success = await update(batch);
      return success;
    } finally {
      SmartDialog.showToast(
        batch._cancelled
            ? '已取消'
            : success
            ? '更新成功'
            : '更新失败',
      );
      SmartDialog.dismiss();
    }
  }

  Future<bool> _runChunks<T>(
    Iterable<T> items,
    Future<bool> Function(T) update,
  ) async {
    bool success = true;
    for (final chunk in items.mapChunked(10, update)) {
      final results = await Future.wait(chunk);
      if (results.contains(false)) success = false;
      if (_cancelled) break;
    }
    return success;
  }

  Future<bool> entries(Iterable<BiliDownloadEntryInfo> items) =>
      _runChunks(items, _updateEntry);

  Future<bool> pages(Iterable<DownloadPageInfo> items) =>
      _runChunks(items, (page) => entries(page.entries));

  Future<bool> seasons(Iterable<DownloadSeasonInfo> items) =>
      _runChunks(items, (season) => pages(season.pages));
}

mixin CommonDownloadActionMixin<T extends StatefulWidget>
    on BaseDownloadActionMixin<T, BiliDownloadEntryInfo> {
  @override
  Future<bool> updateSelected(DownloadUpdateBatch batch) =>
      batch.entries(multiSelectCtr.allChecked);
}

mixin BaseDownloadActionMixin<
  T extends StatefulWidget,
  E extends MultiSelectData
>
    on State<T> {
  late ColorScheme colorScheme;
  DownloadService get downloadService;
  BaseMultiSelectMixin<E> get multiSelectCtr;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    colorScheme = ColorScheme.of(context);
  }

  Future<void> updatePageAction(
    DownloadPageInfo pageInfo,
    DownloadUpdateAction action,
  ) async {
    final success = await DownloadUpdateBatch.run(
      pageInfo.entries.length,
      (entry) => action.updateEntry(downloadService, entry),
      (batch) => batch.entries(pageInfo.entries),
    );
    if (action == .seasonInfo) downloadService.refreshIfUpdated(success);
  }

  Future<bool> updateSelected(DownloadUpdateBatch batch);

  void _onUpdate(DownloadUpdateAction action) {
    final update = DownloadUpdateBatch.run(
      multiSelectCtr.checkedCount,
      (entry) => action.updateEntry(downloadService, entry),
      updateSelected,
      onDismiss: multiSelectCtr.handleSelect,
    );
    if (action == .seasonInfo) update.then(downloadService.refreshIfUpdated);
  }

  void _showUpdateMenu(BuildContext context) {
    final renderBox = context.findRenderObject() as RenderBox;
    showMenu(
      context: context,
      position: PageUtils.menuPosition(
        renderBox.localToGlobal(renderBox.size.bottomLeft(.zero)),
      ),
      items: [
        for (final action in DownloadUpdateAction.values)
          PopupMenuItem(
            onTap: () => _onUpdate(action),
            child: Text(action.label),
          ),
      ],
    );
  }

  Widget updateBtn() {
    return Builder(
      builder: (context) => TextButton(
        style: TextButton.styleFrom(visualDensity: .compact),
        onPressed: () => _showUpdateMenu(context),
        child: Text('更新', style: TextStyle(color: colorScheme.onSurface)),
      ),
    );
  }
}
