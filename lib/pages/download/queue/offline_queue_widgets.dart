import 'dart:io' show File;

import 'package:PiliPlus/common/style.dart';
import 'package:PiliPlus/common/widgets/badge.dart';
import 'package:PiliPlus/common/widgets/dialog/dialog.dart';
import 'package:PiliPlus/common/widgets/image/network_img_layer.dart';
import 'package:PiliPlus/models/common/badge_type.dart';
import 'package:PiliPlus/models/common/video/source_type.dart';
import 'package:PiliPlus/models/common/video/video_quality.dart';
import 'package:PiliPlus/models_new/download/bili_download_entry_info.dart';
import 'package:PiliPlus/plugin/pl_player/models/play_repeat.dart';
import 'package:PiliPlus/services/offline_queue.dart';
import 'package:PiliPlus/utils/duration_utils.dart';
import 'package:PiliPlus/utils/extension/num_ext.dart';
import 'package:PiliPlus/utils/page_utils.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 打开离线播放页。用哪个队列由 [OfflineQueue.openFor] 决定，
/// [queueContext] 是点开视频时所在的列表
Future<void>? openOfflinePlayer(
  BiliDownloadEntryInfo entry, {
  List<BiliDownloadEntryInfo>? queueContext,
}) {
  return PageUtils.toVideoPage(
    aid: entry.avid,
    cid: entry.cid,
    cover: entry.cover,
    title: entry.showTitle,
    isVertical: entry.pageData?.isVertical ?? false,
    extraArguments: {
      'sourceType': SourceType.file,
      'entry': entry,
      'dirPath': entry.entryDirPath,
      'queueContext': queueContext,
    },
  );
}

/// 以 [list] 为队列开始播放
void playOfflineList(
  List<BiliDownloadEntryInfo> list, {
  bool shuffle = false,
}) {
  final queue = OfflineQueue.instance..setQueue(list, shuffle: shuffle);
  if (queue.current case final entry?) {
    openOfflinePlayer(entry);
  } else {
    SmartDialog.showToast('没有已完成的缓存');
  }
}

void addToOfflineQueue(List<BiliDownloadEntryInfo> list) {
  final count = OfflineQueue.instance.addAll(list);
  SmartDialog.showToast(count == 0 ? '已在播放队列中' : '已加入播放队列（$count）');
}

void playNextInOfflineQueue(List<BiliDownloadEntryInfo> list) {
  final queue = OfflineQueue.instance;
  if (queue.items.isEmpty) {
    queue.setQueue(list);
  } else {
    queue.playNext(list);
  }
  SmartDialog.showToast('将在当前之后播放');
}

/// 多选/分组的「播放」菜单
class OfflinePlayMenuButton extends StatelessWidget {
  const OfflinePlayMenuButton({
    super.key,
    required this.entries,
    this.onDone,
    this.child,
  });

  /// 选中项展开后的可播放条目，点菜单项时才计算
  final ValueGetter<List<BiliDownloadEntryInfo>> entries;
  final VoidCallback? onDone;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.of(context);
    return PopupMenuButton<int>(
      tooltip: '播放',
      onSelected: (value) {
        final list = entries();
        if (list.isEmpty) {
          SmartDialog.showToast('没有已完成的缓存');
          return;
        }
        onDone?.call();
        switch (value) {
          case 0:
            playOfflineList(list, shuffle: false);
          case 1:
            playOfflineList(list, shuffle: true);
          case 2:
            playNextInOfflineQueue(list);
          case 3:
            addToOfflineQueue(list);
        }
      },
      itemBuilder: (_) => const [
        PopupMenuItem(value: 0, child: Text('播放')),
        PopupMenuItem(value: 1, child: Text('随机播放')),
        PopupMenuItem(value: 2, child: Text('下一个播放')),
        PopupMenuItem(value: 3, child: Text('加入播放队列')),
      ],
      child:
          child ??
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Text('播放', style: TextStyle(color: colorScheme.onSurface)),
          ),
    );
  }
}

IconData _repeatIcon(PlayRepeat mode) => switch (mode) {
  PlayRepeat.listCycle => Icons.repeat,
  PlayRepeat.singleCycle => Icons.repeat_one,
  PlayRepeat.pause => Icons.stop_circle_outlined,
  _ => Icons.playlist_play,
};

/// 队列模式行：循环方式、随机、听歌模式、数量、清空
class OfflineQueueHeader extends StatelessWidget {
  const OfflineQueueHeader({
    super.key,
    required this.onAudioOnly,
    required this.onClear,
    this.queue,
    this.trailing,
  });

  /// 为空时显示保存的队列
  final OfflineQueue? queue;

  final ValueChanged<bool> onAudioOnly;
  final VoidCallback onClear;
  final Widget? trailing;

  static const double height = 48;

  @override
  Widget build(BuildContext context) {
    final queue = this.queue ?? OfflineQueue.instance;
    final colorScheme = ColorScheme.of(context);
    Color tint(bool on) => on ? colorScheme.primary : colorScheme.outline;
    return SizedBox(
      height: height,
      child: Obx(() {
        final mode = queue.repeat.value;
        final shuffle = queue.shuffle.value;
        final audioOnly = queue.audioOnly.value;
        final count = queue.items.length;
        return Row(
          children: [
            const SizedBox(width: 4),
            TextButton.icon(
              style: TextButton.styleFrom(visualDensity: .compact),
              onPressed: queue.cycleRepeat,
              icon: Icon(_repeatIcon(mode), size: 20),
              label: Text(mode.label),
            ),
            IconButton(
              tooltip: shuffle ? '关闭随机' : '随机播放',
              onPressed: queue.toggleShuffle,
              icon: Icon(Icons.shuffle, size: 20, color: tint(shuffle)),
            ),
            IconButton(
              tooltip: audioOnly ? '关闭听歌模式' : '听歌模式（只播放音频）',
              onPressed: () => onAudioOnly(!audioOnly),
              icon: Icon(Icons.headphones, size: 20, color: tint(audioOnly)),
            ),
            const Spacer(),
            Text(
              queue.isTemporary ? '临时 $count 个' : '$count 个',
              style: TextStyle(fontSize: 13, color: colorScheme.outline),
            ),
            IconButton(
              tooltip: '清空队列',
              onPressed: count > 1
                  ? () => showConfirmDialog(
                      context: context,
                      title: const Text('清空播放队列？'),
                      onConfirm: onClear,
                    )
                  : null,
              icon: const Icon(Icons.clear_all, size: 20),
            ),
            ?trailing,
            const SizedBox(width: 4),
          ],
        );
      }),
    );
  }
}

/// 队列列表（可拖动排序，当前曲目不可移除）
class OfflineQueueSliverList extends StatelessWidget {
  const OfflineQueueSliverList({super.key, required this.onTap, this.queue});

  /// 为空时显示保存的队列
  final OfflineQueue? queue;

  final void Function(int index, BiliDownloadEntryInfo entry) onTap;

  static const double itemExtent = 112;

  @override
  Widget build(BuildContext context) {
    final queue = this.queue ?? OfflineQueue.instance;
    final theme = Theme.of(context);
    return Obx(() {
      final currIndex = queue.index.value;
      final list = queue.items;
      final length = list.length;
      return SliverReorderableList(
        itemCount: length,
        itemExtent: itemExtent,
        onReorderItem: queue.move,
        proxyDecorator: (child, index, animation) => Material(
          elevation: 3,
          color: theme.colorScheme.surfaceContainerHigh,
          borderRadius: Style.mdRadius,
          child: child,
        ),
        itemBuilder: (context, index) {
          final entry = list[index];
          return _QueueItem(
            key: ValueKey(entry.cid),
            index: index,
            entry: entry,
            isCurr: index == currIndex,
            onTap: () => onTap(index, entry),
            onRemove: () => queue.removeAt(index),
          );
        },
      );
    });
  }
}

class _QueueItem extends StatelessWidget {
  const _QueueItem({
    super.key,
    required this.index,
    required this.entry,
    required this.isCurr,
    required this.onTap,
    required this.onRemove,
  });

  final int index;
  final BiliDownloadEntryInfo entry;
  final bool isCurr;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final cacheWidth = entry.pageData?.cacheWidth ?? false;
    final Widget cover;
    if (entry.hasLocalCover) {
      cover = ClipRRect(
        borderRadius: Style.mdRadius,
        child: Image.file(
          File(entry.coverPath),
          width: 160,
          height: 100,
          fit: BoxFit.cover,
          cacheWidth: cacheWidth ? 160.cacheSize(context) : null,
          cacheHeight: cacheWidth ? null : 100.cacheSize(context),
          colorBlendMode: NetworkImgLayer.reduce ? BlendMode.modulate : null,
          color: NetworkImgLayer.reduce ? NetworkImgLayer.reduceLuxColor : null,
        ),
      );
    } else {
      // 离线不联网：没有本地封面时不去拉网络图
      cover = Container(
        width: 160,
        height: 100,
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerHighest,
          borderRadius: Style.mdRadius,
        ),
        child: Icon(Icons.music_video_outlined, color: colorScheme.outline),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: SizedBox(
        height: 110,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: isCurr ? null : onTap,
            child: Padding(
              padding: const EdgeInsets.only(
                left: Style.safeSpace,
                top: 5,
                bottom: 5,
              ),
              child: Row(
                spacing: 10,
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      cover,
                      PBadge(
                        text: DurationUtils.formatDuration(
                          entry.totalTimeMilli ~/ 1000,
                        ),
                        right: 6.0,
                        bottom: 6.0,
                        type: PBadgeType.gray,
                      ),
                      if (entry.videoQuality case final videoQuality?)
                        PBadge(
                          text: VideoQuality.fromCode(videoQuality).shortDesc,
                          right: 6.0,
                          top: 6.0,
                          type: PBadgeType.gray,
                        ),
                    ],
                  ),
                  Expanded(
                    child: Column(
                      spacing: 5,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          entry.title,
                          style: TextStyle(
                            fontSize: theme.textTheme.bodyMedium!.fontSize,
                            height: 1.42,
                            letterSpacing: 0.3,
                            color: isCurr ? colorScheme.primary : null,
                            fontWeight: isCurr ? FontWeight.bold : null,
                          ),
                          maxLines: entry.ep != null ? 1 : 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (entry.pageData?.part case final part?)
                          if (part != entry.title)
                            Text(
                              part,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                        if (entry.ep?.showTitle case final showTitle?)
                          Text(
                            showTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        const Spacer(),
                        if (entry.ownerName case final ownerName?)
                          Text(
                            ownerName,
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: 12,
                              height: 1,
                              color: colorScheme.outline,
                            ),
                          ),
                      ],
                    ),
                  ),
                  Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      ReorderableDragStartListener(
                        index: index,
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Icon(
                            Icons.drag_handle,
                            size: 20,
                            color: colorScheme.outline,
                          ),
                        ),
                      ),
                      if (isCurr)
                        Padding(
                          padding: const EdgeInsets.all(8),
                          child: Icon(
                            Icons.graphic_eq,
                            size: 20,
                            color: colorScheme.primary,
                          ),
                        )
                      else
                        IconButton(
                          tooltip: '从队列移除',
                          visualDensity: .compact,
                          onPressed: onRemove,
                          icon: Icon(
                            Icons.close,
                            size: 18,
                            color: colorScheme.outline,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 缓存页的播放队列面板
Future<void> showOfflineQueueSheet(BuildContext context) {
  final queue = OfflineQueue.instance;
  return showModalBottomSheet(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    constraints: BoxConstraints(
      maxWidth: 640,
      maxHeight: MediaQuery.sizeOf(context).height * 0.75,
    ),
    builder: (context) {
      void play([BiliDownloadEntryInfo? entry, int? index]) {
        if (index != null) queue.setIndex(index);
        final target = entry ?? queue.current;
        if (target == null) return;
        Get.back();
        openOfflinePlayer(target);
      }

      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 8),
          OfflineQueueHeader(
            onAudioOnly: queue.setAudioOnly,
            onClear: queue.clear,
            trailing: Obx(
              () => IconButton.filledTonal(
                tooltip: '播放',
                onPressed: queue.items.isEmpty ? null : play,
                icon: const Icon(Icons.play_arrow),
              ),
            ),
          ),
          Flexible(
            child: Obx(
              () => queue.items.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(40),
                      child: Text(
                        '播放队列为空\n长按分组「播放全部」，或多选后点「播放」',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: ColorScheme.of(context).outline,
                        ),
                      ),
                    )
                  : CustomScrollView(
                      shrinkWrap: true,
                      slivers: [
                        OfflineQueueSliverList(
                          onTap: (index, entry) => play(entry, index),
                        ),
                        SliverToBoxAdapter(
                          child: SizedBox(
                            height:
                                MediaQuery.viewPaddingOf(context).bottom + 12,
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ],
      );
    },
  );
}
