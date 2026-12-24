import 'package:PiliPlus/models_new/download/bili_download_entry_info.dart';
import 'package:PiliPlus/models_new/video/video_detail/stat_detail.dart';
import 'package:PiliPlus/pages/common/common_intro_controller.dart';
import 'package:PiliPlus/pages/download/queue/offline_queue_widgets.dart'
    show OfflineQueueHeader;
import 'package:PiliPlus/plugin/pl_player/models/play_repeat.dart';
import 'package:PiliPlus/services/offline_queue.dart';
import 'package:PiliPlus/services/service_locator.dart';
import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:extended_nested_scroll_view/extended_nested_scroll_view.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:get/get.dart';

/// 离线播放页的「简介」：显示并驱动本页的离线播放队列 [OfflineQueue]
class LocalIntroController extends CommonIntroController {
  @override
  void queryVideoIntro() {}

  @override
  int get copyright => throw UnimplementedError();

  @override
  void actionLikeVideo() {}

  @override
  void actionShareVideo(context) {}

  @override
  void actionTriple() {}

  @override
  Future<void> actionFavVideo({bool isQuick = false}) async {}

  @override
  (Object, int) get getFavRidType => throw UnimplementedError();

  @override
  StatDetail? getStat() => null;

  @override
  bool get isShowOnlineTotal => false;

  late final OfflineQueue queue;

  RxList<BiliDownloadEntryInfo> get list => queue.items;
  RxInt get index => queue.index;

  @override
  void onInit() {
    super.onInit();
    videoDetail.value.title = videoDetailCtr.args['title'];
    // 从缓存列表进入时带有所在列表；其他途径（如搜索结果）进入且队列为空
    // 或当前视频不在队列中时，以全部缓存作为列表。
    // 原来直接 Get.find<DownloadController>()：缓存页不在路由栈中时会崩溃，
    // 当前视频不在列表中时 index 为 -1 会越界
    final entry = videoDetailCtr.entry;
    queue = OfflineQueue.openFor(entry, videoDetailCtr.args['queueContext']);
    if (PlatformUtils.isMobile) {
      onVideoDetailChange(queue.current ?? entry);
    }
    if (index.value > 0) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        try {
          final state = videoDetailCtr.scrollKey.currentState;
          if (state != null && state.mounted) {
            (state.innerController as ExtendedNestedScrollController)
                .nestedPositions
                .first
                .localJumpTo(_offset);
          } else if (videoDetailCtr.introScrollCtr?.hasClients ?? false) {
            videoDetailCtr.introScrollCtr!.jumpTo(_offset);
          }
        } catch (_) {
          if (kDebugMode) rethrow;
        }
      });
    }
  }

  @override
  void onClose() {
    queue.release();
    super.onClose();
  }

  /// 队列面板头部高度 + 每项 112
  double get _offset => OfflineQueueHeader.height + index.value * 112 + 7 - 35;

  /// 手动下一首（下一个按钮、通知栏、耳机）
  @override
  bool nextPlay() {
    final next = queue.nextIndex(auto: false);
    if (next == null) return false;
    if (next == index.value) {
      _replay();
    } else {
      playIndex(next);
    }
    return true;
  }

  /// 播完后按队列的循环方式自动切换，返回是否继续播放
  bool onPlayCompleted() {
    final next = queue.nextIndex(auto: true);
    if (next == null) return false;
    if (next == index.value) {
      _replay();
    } else {
      playIndex(next);
    }
    return true;
  }

  @override
  bool prevPlay() {
    // 听歌时沿用音乐播放器的习惯：播放超过 3 秒时「上一首」先回到开头
    final ctr = videoDetailCtr.plPlayerController;
    if (queue.audioOnly.value &&
        ctr.positionInMilliseconds > 3000 &&
        ctr.videoPlayerController != null) {
      ctr.seekTo(Duration.zero, isSeek: false);
      return true;
    }
    final prev = queue.prevIndex();
    if (prev == null) return false;
    playIndex(prev);
    return true;
  }

  void _replay() {
    videoDetailCtr.plPlayerController.play(repeat: true);
  }

  void playIndex(int index, {BiliDownloadEntryInfo? entry}) {
    entry ??= list[index];
    final ctr = videoDetailCtr.plPlayerController;
    // 正在播放或刚播完时切换：切换期间保持前台服务，见 beginTransition
    if (ctr.playerStatus.isPlaying || ctr.playerStatus.isCompleted) {
      ctr.beginTransition();
    }
    queue.setIndex(index);
    videoDetailCtr
      ..onReset()
      ..cover.value = entry.cover
      ..aid = entry.avid
      ..bvid = entry.bvid
      ..cid.value = entry.cid
      ..args['dirPath'] = entry.entryDirPath
      ..initFileSource(entry)
      ..initPlayerIfNeeded(false);
    videoDetail
      ..value.title = entry.showTitle
      ..refresh();
    if (PlatformUtils.isMobile) {
      onVideoDetailChange(entry);
    }
  }

  /// 切换听歌模式并立即作用于当前播放
  void setAudioOnly(bool value) {
    queue.setAudioOnly(value);
    final ctr = videoDetailCtr.plPlayerController;
    if (ctr.onlyPlayAudio.value == value) return;
    ctr.onlyPlayAudio.value = value;
    final player = ctr.videoPlayerController;
    if (player == null) return;
    if (!value && player.state.tracks.video.length <= 2) {
      // 当前只打开了音频文件，需要重新打开才有视频
      videoDetailCtr.playerInit();
    } else {
      player.setProperty('file-local-options/vid', value ? 'no' : 'auto');
    }
  }

  void onVideoDetailChange(BiliDownloadEntryInfo entry) {
    videoPlayerServiceHandler?.onVideoDetailChange(entry, entry.cid, heroTag);
  }

  /// 播放页「播放顺序」菜单可选的项
  static const repeatModes = OfflineQueue.repeatModes;

  PlayRepeat get repeat => queue.repeat.value;
}
