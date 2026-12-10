import 'dart:async' show Completer, StreamSubscription, Timer;
import 'dart:convert' show ascii, utf8;
import 'dart:io' show File, Platform;
import 'dart:math' show max, min;
import 'dart:typed_data' show Uint8List;
import 'dart:ui' as ui;

import 'package:PiliPlus/common/assets.dart';
import 'package:PiliPlus/common/constants.dart';
import 'package:PiliPlus/http/browser_ua.dart';
import 'package:PiliPlus/http/constants.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/rcmd_feedback.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/models/common/account_type.dart';
import 'package:PiliPlus/models/common/audio_normalization.dart';
import 'package:PiliPlus/models/common/super_resolution_type.dart';
import 'package:PiliPlus/models/common/video/video_type.dart';
import 'package:PiliPlus/models/user/danmaku_rule.dart';
import 'package:PiliPlus/models/video/play/url.dart';
import 'package:PiliPlus/models_new/video/video_shot/data.dart';
import 'package:PiliPlus/pages/danmaku/danmaku_model.dart';
import 'package:PiliPlus/pages/sponsor_block/block_mixin.dart';
import 'package:PiliPlus/plugin/pl_player/models/data_source.dart';
import 'package:PiliPlus/plugin/pl_player/models/data_status.dart';
import 'package:PiliPlus/plugin/pl_player/models/double_tap_type.dart';
import 'package:PiliPlus/plugin/pl_player/models/duration.dart';
import 'package:PiliPlus/plugin/pl_player/models/fullscreen_mode.dart';
import 'package:PiliPlus/plugin/pl_player/models/heart_beat_type.dart';
import 'package:PiliPlus/plugin/pl_player/models/play_repeat.dart';
import 'package:PiliPlus/plugin/pl_player/models/play_status.dart';
import 'package:PiliPlus/plugin/pl_player/models/video_fit_type.dart';
import 'package:PiliPlus/plugin/pl_player/utils/danmaku_options.dart';
import 'package:PiliPlus/plugin/pl_player/utils/fullscreen.dart';
import 'package:PiliPlus/services/service_locator.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/android/android_helper.dart';
import 'package:PiliPlus/utils/android/bindings.g.dart';
import 'package:PiliPlus/utils/asset_utils.dart';
import 'package:PiliPlus/utils/device_utils.dart';
import 'package:PiliPlus/utils/display_mode_utils.dart';
import 'package:PiliPlus/utils/extension/box_ext.dart';
import 'package:PiliPlus/utils/extension/num_ext.dart';
import 'package:PiliPlus/utils/extension/size_ext.dart';
import 'package:PiliPlus/utils/feed_back.dart';
import 'package:PiliPlus/utils/image_utils.dart';
import 'package:PiliPlus/utils/ios/pip_helper.dart';
import 'package:PiliPlus/utils/page_utils.dart';
import 'package:PiliPlus/utils/path_utils.dart';
import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:PiliPlus/utils/startup_trace.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:PiliPlus/utils/utils.dart';
import 'package:PiliPlus/utils/window_utils.dart';
import 'package:archive/archive.dart' show getCrc32;
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:easy_debounce/easy_throttle.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/services.dart'
    show DeviceOrientation, HapticFeedback, MethodChannel, PlatformException;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_volume_controller/flutter_volume_controller.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:native_device_orientation/native_device_orientation.dart';
import 'package:path/path.dart' as path;
import 'package:screen_brightness_platform_interface/screen_brightness_platform_interface.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:window_manager/window_manager.dart';

typedef PlayCallback = Future<void>? Function();
typedef PlayOwner = ({String tag, Type type});

class PlPlayerController with BlockConfigMixin, AudioNormalizationMixin {
  Player? _videoPlayerController;
  VideoController? _videoController;

  static PlPlayerController? _instance;

  PlayerStatus playerStatus = .paused;

  final Rx<DataStatus> dataStatus = Rx(.none);

  Duration? seekToPos;
  bool hasToasted = false;
  final RxBool isSeeking = false.obs;

  final RxInt position = RxInt(0);
  final RxInt seekPosition = RxInt(0);
  int get progress => isSeeking.value ? seekPosition.value : position.value;

  int get positionInMilliseconds =>
      videoPlayerController?.state.position.inMilliseconds ?? 0;

  final RxInt buffered = RxInt(0);

  final RxInt duration = RxInt(0);

  int durationInMilliseconds = 0;

  void updateDuration(Duration value) {
    duration.value = value.inSeconds;
    durationInMilliseconds = value.inMilliseconds;
  }

  int _playerCount = 0;

  late double lastPlaybackSpeed = 1.0;
  final RxDouble _playbackSpeed = Pref.playSpeedDefault.obs;
  late final RxDouble _longPressSpeed = Pref.longPressSpeedDefault.obs;

  final RxDouble volume = RxDouble(
    PlatformUtils.isDesktop ? Pref.desktopVolume : 1.0,
  );
  final setSystemBrightness = Pref.setSystemBrightness;

  final RxDouble brightness = (-1.0).obs;

  final RxBool showControls = false.obs;

  final RxBool showBrightnessStatus = false.obs;

  final RxBool longPressStatus = false.obs;

  final RxBool controlsLock = false.obs;

  final RxBool isFullScreen = false.obs;
  bool isLive = false;

  bool _isVertical = false;

  final Rx<VideoFitType> videoFit = Rx(.contain);

  late final RxBool continuePlayInBackground =
      Pref.continuePlayInBackground.obs;

  bool _autoPlay = false;

  // 记录历史记录
  int? _aid;
  String? _bvid;
  int? cid;
  int? _epid;
  int? _seasonId;
  int? _pgcType;
  VideoType _videoType = VideoType.ugc;
  int _heartDuration = 0;
  int? width;
  int? height;

  late final tryLook = !Accounts.get(AccountType.video).isLogin && Pref.p1080;

  late DataSource dataSource;

  Timer? _timer;
  StreamSubscription? _subForSeek;

  Box setting = GStorage.setting;

  // final Durations durations;

  String get bvid => _bvid!;

  /// 视频播放速度
  double get playbackSpeed => _playbackSpeed.value;

  // 长按倍速
  double get longPressSpeed => _longPressSpeed.value;

  /// [videoPlayerController] instance of Player
  Player? get videoPlayerController => _videoPlayerController;

  /// [videoController] instance of Player
  VideoController? get videoController => _videoController;

  bool isMuted = false;

  /// 听视频
  late final RxBool onlyPlayAudio = false.obs;

  /// 镜像
  late final RxBool flipX = false.obs;

  late final RxBool flipY = false.obs;

  final RxBool isBuffering = true.obs;

  /// 全屏方向
  // ignore: unnecessary_getters_setters
  bool get isVertical => _isVertical;

  set isVertical(bool value) {
    _isVertical = value;
  }

  /// 弹幕开关
  late final RxBool enableShowDanmaku = Pref.enableShowDanmaku.obs;
  late final RxBool enableShowLiveDanmaku = Pref.enableShowLiveDanmaku.obs;
  RxBool get enableShowDanmakuAdaptive =>
      isLive ? enableShowLiveDanmaku : enableShowDanmaku;

  late final bool autoPiP = Pref.autoPiP;
  bool get isPipMode =>
      (Platform.isAndroid && AndroidHelper.isPipMode) ||
      (PlatformUtils.isDesktop && isDesktopPip);
  late bool isDesktopPip = false;
  late Rect _lastWindowBounds;
  static Rect? _lastPipBounds;

  Rect _adjustPipBounds(Rect lastRect, Size size, double aspectRatio) {
    final lastSize = lastRect.size;
    final lastOrientation = lastSize.orientation;
    final orientation = size.orientation;

    if (lastOrientation != orientation) {
      final double width, height;
      switch (orientation) {
        case .portrait:
          if (lastSize.width > size.height) {
            height = min(lastSize.width, _lastWindowBounds.size.height);
            width = height * aspectRatio;
          } else {
            height = size.height;
            width = size.width;
          }
        case .landscape:
          if (lastSize.height > size.width) {
            width = lastSize.height;
            height = width / aspectRatio;
          } else {
            height = size.height;
            width = size.width;
          }
      }

      return _lastPipBounds = Rect.fromLTWH(
        lastRect.left,
        lastRect.top,
        width,
        height,
      );
    }
    return _lastPipBounds = Rect.fromLTWH(
      lastRect.left,
      lastRect.top,
      lastSize.width,
      lastSize.width / aspectRatio,
    );
  }

  bool updatePipBounds() {
    if (isDesktopPip) {
      windowManager.getBounds().then((rect) {
        if (isDesktopPip) _lastPipBounds = rect;
      });
      return true;
    }
    return false;
  }

  late final showWindowTitleBar = Pref.showWindowTitleBar;
  late final RxBool isAlwaysOnTop = false.obs;
  Future<void> setAlwaysOnTop(bool value) {
    isAlwaysOnTop.value = value;
    return windowManager.setAlwaysOnTop(value);
  }

  Future<void> exitDesktopPip() {
    isDesktopPip = false;
    return Future.wait([
      if (showWindowTitleBar)
        windowManager.setTitleBarStyle(TitleBarStyle.normal),
      windowManager.setMinimumSize(const Size(400, 700)),
      windowManager.setBounds(_lastWindowBounds),
      setAlwaysOnTop(false),
      windowManager.setAspectRatio(0),
    ]);
  }

  Future<void> enterDesktopPip() async {
    if (isFullScreen.value) return;

    isDesktopPip = true;

    _lastWindowBounds = await windowManager.getBounds();

    if (showWindowTitleBar) {
      windowManager.setTitleBarStyle(TitleBarStyle.hidden);
    }

    const shortSide = 280.0;
    const minShortSide = 160.0;
    final Size size;
    final Size minimumSize;
    final state = videoPlayerController!.state;
    int width = state.width;
    int height = state.height;
    if (width == 0) width = this.width ?? 16;
    if (height == 0) height = this.height ?? 9;
    final aspectRatio = width / height;
    if (height > width) {
      size = Size(shortSide, shortSide / aspectRatio);
      minimumSize = Size(minShortSide, minShortSide / aspectRatio);
    } else {
      size = Size(shortSide * aspectRatio, shortSide);
      minimumSize = Size(minShortSide * aspectRatio, minShortSide);
    }

    await windowManager.setMinimumSize(minimumSize);
    setAlwaysOnTop(true);
    if (_lastPipBounds != null) {
      windowManager.setBounds(
        _adjustPipBounds(_lastPipBounds!, size, aspectRatio),
      );
    } else {
      windowManager.setSize(size);
    }
    windowManager.setAspectRatio(width / height);
  }

  void toggleDesktopPip() {
    if (isDesktopPip) {
      exitDesktopPip();
    } else {
      enterDesktopPip();
    }
  }

  late bool _isAutoEnterPip = false;
  bool get isAutoEnterPip => _isAutoEnterPip;

  static bool get _isCurrVideoPage {
    final routing = Get.routing;
    if (routing.route is! GetPageRoute) {
      return false;
    }
    return _isVideoPage(routing.current);
  }

  static bool _isVideoPage(String routeName) {
    return routeName == '/videoV' || routeName == '/liveRoom';
  }

  void enterPip({bool autoEnter = false}) {
    if (videoPlayerController case NativePlayer(:final state)) {
      if (Platform.isIOS) {
        if (videoController?.id.value case final textureId?) {
          IOSPipHelper.enter(
            textureId,
            width: state.width == 0 ? width : state.width,
            height: state.height == 0 ? height : state.height,
            autoEnter: autoEnter,
            state: _iosPipState(state),
          );
        }
        return;
      }
      PageUtils.enterPip(
        autoEnter: autoEnter,
        width: state.width == 0 ? width : state.width,
        height: state.height == 0 ? height : state.height,
        isLive: isLive,
        isPlaying: playerStatus.isPlaying,
      );
    }
  }

  void _disableAutoEnterPip() {
    if (_isAutoEnterPip) {
      if (Platform.isIOS) {
        IOSPipHelper.disableAutoEnter();
      } else {
        PiliAndroidHelper.disableAutoEnterPip();
      }
    }
  }

  Map<String, Object> _iosPipState(PlayerState state, [Duration? position]) {
    return {
      'isPlaying': playerStatus.isPlaying,
      'isBuffering': isBuffering.value,
      'isLive': isLive,
      'position': (position ?? state.position).inMilliseconds,
      'duration': durationInMilliseconds,
      'speed': state.rate,
    };
  }

  void _updateIOSPip([Duration? position]) {
    if (Platform.isIOS && IOSPipHelper.needsUpdate) {
      if (_videoPlayerController case final player?) {
        IOSPipHelper.update(_iosPipState(player.state, position));
      }
    }
  }

  // 弹幕相关配置
  late final enableTapDm = PlatformUtils.isMobile && Pref.enableTapDm;
  late RuleFilter filters = Pref.danmakuFilterRule;
  // 关联弹幕控制器
  DanmakuController<DanmakuExtra>? danmakuController;
  bool showDanmaku = true;
  Set<int> dmState = <int>{};
  late final mergeDanmaku = Pref.mergeDanmaku;
  late final String midHash = getCrc32(
    ascii.encode(Accounts.main.mid.toString()),
    0,
  ).toRadixString(16);
  late final RxDouble danmakuOpacity = Pref.danmakuOpacity.obs;

  late List<double> speedList = Pref.speedList;
  late bool enableAutoLongPressSpeed = Pref.enableAutoLongPressSpeed;
  late final showControlDuration = Pref.enableLongShowControl
      ? const Duration(seconds: 30)
      : const Duration(seconds: 3);
  // 字幕
  late double subtitleFontScale = Pref.subtitleFontScale;
  late double subtitleFontScaleFS = Pref.subtitleFontScaleFS;
  late int subtitlePaddingH = Pref.subtitlePaddingH;
  late int subtitlePaddingB = Pref.subtitlePaddingB;
  late double subtitleBgOpacity = Pref.subtitleBgOpacity;
  final bool showVipDanmaku = Pref.showVipDanmaku; // loop unswitching
  late double subtitleStrokeWidth = Pref.subtitleStrokeWidth;
  late int subtitleFontWeight = Pref.subtitleFontWeight;

  // settings
  late final showFSActionItem = Pref.showFSActionItem;
  late final enableShrinkVideoSize = Pref.enableShrinkVideoSize;
  late final darkVideoPage = Pref.darkVideoPage;
  late final enableSlideVolumeBrightness = Pref.enableSlideVolumeBrightness;
  late final enableDragSubtitle = Pref.enableDragSubtitle;
  late final fastForBackwardDuration = Duration(
    seconds: Pref.fastForBackwardDuration,
  );

  late final horizontalSeasonPanel = Pref.horizontalSeasonPanel;
  late final preInitPlayer = Pref.preInitPlayer;
  late final showRelatedVideo = Pref.showRelatedVideo;
  late final showVideoReply = Pref.showVideoReply;
  late final showBangumiReply = Pref.showBangumiReply;
  late final reverseFromFirst = Pref.reverseFromFirst;
  late final horizontalPreview = Pref.horizontalPreview;
  late final showDmChart = Pref.showDmChart;

  /// 显示视频分段信息（进度条分段 + 底栏分段按钮），可在视频页「更多设置」里实时切换
  late final RxBool showViewPoints = Pref.showViewPoints.obs;

  void setShowViewPoints(bool value) {
    showViewPoints.value = value;
    if (!tempPlayerConf) {
      GStorage.setting.put(SettingBoxKey.showViewPoints, value);
    }
  }

  late final showFsScreenshotBtn = Pref.showFsScreenshotBtn;
  late final showFsLockBtn = Pref.showFsLockBtn;
  late final keyboardControl = Pref.keyboardControl;
  late final uiScale = Pref.uiScale;

  late final bool autoEnterFullScreen = Pref.autoEnterFullScreen;
  late final bool autoExitFullscreen = Pref.autoExitFullscreen;
  late final bool autoPlayEnable = Pref.autoPlayEnable;
  late final bool enableVerticalExpand = Pref.enableVerticalExpand;
  late final bool pipNoDanmaku = Pref.pipNoDanmaku;

  late final bool tempPlayerConf = Pref.tempPlayerConf;

  late int? cacheVideoQa = PlatformUtils.isMobile ? null : Pref.defaultVideoQa;
  late int cacheAudioQa = Pref.defaultAudioQa;
  bool enableHeart = true;
  late final String? hwdec = Pref.enableHA ? Pref.hardwareDecoding : null;

  // 低功耗相关（仅 Android）
  /// MediaCodec 直接把画面写入 Flutter 纹理（--vo=mediacodec_embed），
  /// 省去 mpv 每帧一次的 GPU 渲染。依赖硬解，关闭硬解时不生效。
  late final bool lowPowerVo =
      Platform.isAndroid && hwdec != null && Pref.lowPowerVo;
  late final bool _lowPowerRefreshRate =
      Platform.isAndroid && Pref.lowPowerRefreshRate;

  void restoreRefreshRate() {
    if (_lowPowerRefreshRate) {
      _refreshRateLimitPending = false;
      DisplayModeUtils.restore();
    }
  }
  late final int _heartBeatInterval =
      Platform.isAndroid && Pref.lowPowerNetwork ? 30 : 5;
  AppLifecycleListener? _lifecycleListener;

  /// 在后台持续播放多久后才关闭视频轨。
  /// mpv 取消选中视频轨时会清掉已缓冲的视频数据，回到前台要重新下载并重建解码器，
  /// 所以短暂切出（回消息、看通知）时不关，避免反复丢弃大缓冲。
  static const _bgVideoOffDelay = Duration(seconds: 15);

  /// 离线缓存没有「重新下载」的代价，回前台只需从本地重读一小段，
  /// 因此只留很短的防抖时间
  static const _bgVideoOffDelayFile = Duration(seconds: 3);

  /// App 处于后台（不可见且非小窗）
  bool _inBackground = false;
  Timer? _bgVideoOffTimer;

  /// 因进入后台而关闭了视频轨
  bool _videoDisabledInBg = false;
  static bool _embedFailToasted = false;

  late final progressType = Pref.btmProgressBehavior;
  late final enableQuickDouble = Pref.enableQuickDouble;

  late final isRelative = Pref.useRelativeSlide;
  late final offset = isRelative
      ? Pref.sliderDuration / 100
      : Pref.sliderDuration * 1000;

  num get sliderScale => isRelative ? durationInMilliseconds * offset : offset;

  // 播放顺序相关
  late PlayRepeat playRepeat = Pref.playRepeat;

  TextStyle get subTitleStyle => TextStyle(
    height: 1.5,
    fontSize:
        16 * (isFullScreen.value ? subtitleFontScaleFS : subtitleFontScale),
    letterSpacing: 0.1,
    wordSpacing: 0.1,
    color: Colors.white,
    fontWeight: FontWeight.values[subtitleFontWeight],
    backgroundColor: subtitleBgOpacity == 0
        ? null
        : Colors.black.withValues(alpha: subtitleBgOpacity),
  );

  late final Rx<SubtitleViewConfiguration> subtitleConfig = getSubConfig.obs;

  SubtitleViewConfiguration get getSubConfig {
    final subTitleStyle = this.subTitleStyle;
    return SubtitleViewConfiguration(
      style: subTitleStyle,
      strokeStyle: subtitleBgOpacity == 0
          ? subTitleStyle.copyWith(
              color: null,
              background: null,
              backgroundColor: null,
              foreground: Paint()
                ..color = Colors.black
                ..style = PaintingStyle.stroke
                ..strokeWidth = subtitleStrokeWidth,
            )
          : null,
      padding: EdgeInsets.only(
        left: subtitlePaddingH.toDouble(),
        right: subtitlePaddingH.toDouble(),
        bottom: subtitlePaddingB.toDouble(),
      ),
      textScaleFactor: 1,
    );
  }

  void updateSubtitleStyle() {
    subtitleConfig.value = getSubConfig;
  }

  void onUpdatePadding(EdgeInsets padding) {
    subtitlePaddingB = padding.bottom.round().clamp(0, 200);
    putSubtitleSettings();
  }

  static PlPlayerController? get instance => _instance;

  static bool instanceExists() {
    return _instance != null;
  }

  static void setPlayCallBack(
    PlayCallback? playCallBack, {
    PlayOwner? playOwner,
  }) {
    _playCallBack = playCallBack;
    _playOwner = playOwner;
  }

  static PlayOwner? _playOwner;
  static PlayOwner? get playOwner => _playOwner;
  static PlayCallback? _playCallBack;

  static Future<void>? playIfExists() {
    return _playCallBack?.call();
  }

  // try to get PlayerStatus
  static PlayerStatus? getPlayerStatusIfExists() {
    return _instance?.playerStatus;
  }

  static Future<void>? pauseIfExists({
    bool notify = true,
    bool isInterrupt = false,
  }) {
    if (_instance?.playerStatus.isPlaying ?? false) {
      return _instance?.pause(notify: notify, isInterrupt: isInterrupt);
    }
    return null;
  }

  static Future<void>? seekToIfExists(
    Duration position, {
    bool isSeek = true,
  }) {
    return _instance?.seekTo(position, isSeek: isSeek);
  }

  static double? getVolumeIfExists() {
    return _instance?.volume.value;
  }

  static Future<void>? setVolumeIfExists(
    double volumeNew, {
    bool showIndicator = true,
  }) {
    return _instance?.setVolume(volumeNew, showIndicator: showIndicator);
  }

  Box video = GStorage.video;

  bool visible = true;

  DeviceOrientation? _orientation;
  late final checkIsAutoRotate = Platform.isAndroid && mode != .gravity;
  StreamSubscription<OrientationParams>? _orientationListener;

  void _stopOrientationListener() {
    _orientationListener?.cancel();
    _orientationListener = null;
  }

  void _onOrientationChanged(OrientationParams param) {
    _orientation = param.orientation;
    if (Platform.isIOS && !visible) return;
    final orientation = param.orientation;
    final isFullScreen = this.isFullScreen.value;
    if (checkIsAutoRotate &&
        param.isAutoRotate != true &&
        (!isFullScreen ||
            _isVertical ||
            orientation == .portraitUp ||
            orientation == .portraitDown)) {
      return;
    }
    switch (orientation) {
      case .portraitUp:
        if (!_isVertical && controlsLock.value) return;
        if (!horizontalScreen && !_isVertical && isFullScreen) {
          if (!isManualFS) {
            triggerFullScreen(status: false, orientation: orientation);
          }
        } else {
          portraitUpMode();
        }
      case .portraitDown:
        if (!horizontalScreen) return;
        if (!_isVertical && controlsLock.value) return;
        portraitDownMode();
      case .landscapeLeft:
        if (!horizontalScreen && !isFullScreen) {
          triggerFullScreen(orientation: orientation, isManualFS: false);
        } else {
          landscapeLeftMode();
        }
      case .landscapeRight:
        if (!horizontalScreen && !isFullScreen) {
          triggerFullScreen(orientation: orientation, isManualFS: false);
        } else {
          landscapeRightMode();
        }
    }
  }

  // 添加一个私有构造函数
  PlPlayerController._() {
    if (PlatformUtils.isMobile) {
      _orientationListener = NativeDeviceOrientationPlatform.instance
          .onOrientationChanged(
            checkIsAutoRotate: checkIsAutoRotate,
            angleDegrees: Platform.isAndroid ? Pref.angleDegrees : null,
          )
          .listen(_onOrientationChanged);
    }

    if (!Accounts.heartbeat.isLogin || Pref.historyPause) {
      enableHeart = false;
    }

    if (Platform.isAndroid && Pref.lowPowerBgNoVideo) {
      _lifecycleListener = AppLifecycleListener(
        onStateChange: _onAppLifecycleStateChanged,
      );
    }

    if (Platform.isAndroid && autoPiP) {
      if (DeviceUtils.sdkInt < 31) {
        AndroidHelper$ToDart.onUserLeaveHint = Runnable.implement(
          $Runnable(run: _onUserLeaveHint),
        );
      } else {
        _isAutoEnterPip = true;
      }
    } else if (Platform.isIOS && autoPiP && IOSPipHelper.isAvailable) {
      _isAutoEnterPip = true;
    }
  }

  void _onUserLeaveHint() {
    if (playerStatus.isPlaying && _isCurrVideoPage) {
      enterPip();
    }
  }

  /// 后台/息屏时关闭视频轨：mpv 会同时停止视频流的下载与解码，只保留音频；
  /// 回到前台时恢复。小窗、直播、听视频模式下不处理。
  ///
  /// 进入后台后需持续播放 [_bgVideoOffDelay] 才关闭：暂停中不关（暂停时本来就不解码，
  /// 关掉只会白白丢弃缓冲），在后台恢复播放时重新计时。
  void _onAppLifecycleStateChanged(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
        _inBackground = true;
        _scheduleBgVideoOff();
      case AppLifecycleState.inactive:
      case AppLifecycleState.resumed:
        _inBackground = false;
        _cancelBgVideoOff();
        _restoreVideoInForeground();
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        break;
    }
  }

  void _scheduleBgVideoOff() {
    if (!_inBackground || _videoDisabledInBg || _bgVideoOffTimer != null) {
      return;
    }
    _bgVideoOffTimer = Timer(
      isFileSource ? _bgVideoOffDelayFile : _bgVideoOffDelay,
      () {
        _bgVideoOffTimer = null;
        // 等待期间可能已暂停、回到前台或进入小窗（关闭小窗时 paused 可能早于
        // 小窗状态更新到达），统一在这里按当前状态判断
        if (_inBackground && playerStatus.isPlaying) {
          _disableVideoInBackground();
        }
      },
    );
  }

  void _cancelBgVideoOff() {
    _bgVideoOffTimer?.cancel();
    _bgVideoOffTimer = null;
  }

  void _disableVideoInBackground() {
    if (_videoDisabledInBg || isLive || onlyPlayAudio.value || isPipMode) {
      return;
    }
    final player = _videoPlayerController;
    if (player == null) return;
    _videoDisabledInBg = true;
    player.setProperty('file-local-options/vid', 'no');
  }

  void _restoreVideoInForeground() {
    if (!_videoDisabledInBg) return;
    _videoDisabledInBg = false;
    if (onlyPlayAudio.value) return;
    _videoPlayerController?.setProperty('file-local-options/vid', 'auto');
  }

  /// 后台期间重新打开的媒体同样不加载视频轨；回到前台后去掉该参数。
  Media _applyBgVideoOption(Media media) {
    final extras = media.extras;
    final hasVid = extras?.containsKey('vid') ?? false;
    if (hasVid == _videoDisabledInBg) return media;
    final newExtras = <String, String>{...?extras};
    if (_videoDisabledInBg) {
      newExtras['vid'] = 'no';
    } else {
      newExtras.remove('vid');
    }
    return media.copyWith(extras: newExtras);
  }

  // 获取实例 传参
  static PlPlayerController getInstance({bool isLive = false}) {
    // 如果实例尚未创建，则创建一个新实例
    return (_instance ??= PlPlayerController._())
      ..isLive = isLive
      .._playerCount += 1;
  }

  bool _processing = false;
  bool get processing => _processing;

  // offline
  // 不直接读 late 的 dataSource：生命周期回调可能早于 setDataSource 触发
  bool _isFileSource = false;
  bool get isFileSource => _isFileSource;

  // 初始化资源
  Future<void> setDataSource(
    DataSource dataSource, {
    bool isLive = false,
    bool autoplay = true,
    // 初始化播放位置
    Duration? seekTo,
    // 初始化播放速度
    double speed = 1.0,
    int? width,
    int? height,
    Duration? duration,
    // 方向
    bool? isVertical,
    // 记录历史记录
    int? aid,
    String? bvid,
    int? cid,
    int? epid,
    int? seasonId,
    int? pgcType,
    VideoType? videoType,
    VoidCallback? onInit,
    Volume? volume,
    bool autoFullScreenFlag = false,
  }) async {
    try {
      _processing = true;
      this.isLive = isLive;
      _videoType = videoType ?? VideoType.ugc;
      this.width = width;
      this.height = height;
      this.dataSource = dataSource;
      _isFileSource = dataSource is FileSource;
      _autoPlay = autoplay;
      // 初始化数据加载状态
      dataStatus.value = DataStatus.loading;
      // 初始化全屏方向
      _isVertical = isVertical ?? false;
      _aid = aid;
      _bvid = bvid;
      this.cid = cid;
      _epid = epid;
      _seasonId = seasonId;
      _pgcType = pgcType;

      if (showSeekPreview) {
        _clearPreview();
      }
      cancelLongPressTimer();
      if (_videoPlayerController != null &&
          _videoPlayerController!.state.playing) {
        await pause(notify: false);
      }

      if (_playerCount == 0) {
        _endTransition();
        return;
      }
      // 配置Player 音轨、字幕等等
      await _createVideoController(dataSource, seekTo, volume, duration);

      if (_playerCount == 0) {
        _endTransition();
        _removeListeners();
        _videoPlayerController?.dispose();
        _videoPlayerController = null;
        _videoController = null;
        return;
      }

      updateDuration(duration ?? _videoPlayerController!.state.duration);
      position.value = buffered.value = seekTo?.inSeconds ?? 0;

      dataStatus.value = .loaded;

      if (autoFullScreenFlag && autoEnterFullScreen) {
        triggerFullScreen(status: true);
      }

      await _initializePlayer();
      if (!autoplay) _endTransition();
      onInit?.call();
    } catch (err, stackTrace) {
      _endTransition();
      dataStatus.value = DataStatus.error;
      if (kDebugMode) {
        debugPrint(stackTrace.toString());
        debugPrint('plPlayer err:  $err');
      }
    } finally {
      _processing = false;
    }
  }

  String? shadersDirPath;
  Future<String> get copyShadersToExternalDirectory async {
    if (shadersDirPath != null) {
      return shadersDirPath!;
    }

    return shadersDirPath = await AssetUtils.getOrCopy(
      'assets/shaders',
      Assets.mpvAnime4KShaders.followedBy(Assets.mpvAnime4KShadersLite),
      path.join(appSupportDirPath, 'anime_shaders'),
    );
  }

  late final isAnim = _pgcType == 1 || _pgcType == 4;
  late final Rx<SuperResolutionType> superResolutionType =
      (isAnim ? Pref.superResolutionType : SuperResolutionType.disable).obs;
  Future<void> setShader([SuperResolutionType? type, NativePlayer? pp]) async {
    if (type == null) {
      type = superResolutionType.value;
    } else {
      superResolutionType.value = type;
      if (isAnim && !tempPlayerConf) {
        setting.put(SettingBoxKey.superResolutionType, type.index);
      }
    }
    pp ??= _videoPlayerController!;
    switch (type) {
      case SuperResolutionType.disable:
        return pp.command(const ['change-list', 'glsl-shaders', 'clr', '']);
      case SuperResolutionType.efficiency:
        return pp.command([
          'change-list',
          'glsl-shaders',
          'set',
          PathUtils.buildShadersAbsolutePath(
            await copyShadersToExternalDirectory,
            Assets.mpvAnime4KShadersLite,
          ),
        ]);
      case SuperResolutionType.quality:
        return pp.command([
          'change-list',
          'glsl-shaders',
          'set',
          PathUtils.buildShadersAbsolutePath(
            await copyShadersToExternalDirectory,
            Assets.mpvAnime4KShaders,
          ),
        ]);
    }
  }

  Future<Player> _initPlayer() async {
    assert(_videoPlayerController == null);
    final opt = {
      'video-sync': Pref.videoSync,
      if (Platform.isAndroid) 'ao': Pref.audioOutput,
      'volume':
          (PlatformUtils.isMobile ? Pref.playerVolume : volume.value * 100)
              .toString(),
    };
    final autosync = Pref.autosync;
    if (autosync != '0') {
      opt['autosync'] = autosync;
    }

    final player = await Player.create(
      configuration: PlayerConfiguration(
        logLevel: kDebugMode ? .warn : .error,
        options: opt,
      ),
    );

    assert(_videoController == null);

    _videoController = await VideoController.create(
      player,
      configuration: VideoControllerConfiguration(
        // mediacodec_embed 只能显示 MediaCodec 直出的帧，必须搭配 hwdec=mediacodec
        vo: lowPowerVo ? 'mediacodec_embed' : null,
        enableHardwareAcceleration: hwdec != null,
        androidAttachSurfaceAfterVideoParameters: false,
        hwdec: lowPowerVo ? 'mediacodec' : hwdec,
      ),
    );

    player.setMediaHeader(userAgent: BrowserUa.pc, referer: HttpString.baseUrl);

    _startListeners(player);

    return player;
  }

  /// 由 [preparePlayer] 提前创建、尚未被 [_createVideoController] 接手的播放器
  Future<Player>? _pendingPlayer;

  /// 提前创建播放器（mpv 实例与视频纹理），与播放地址请求并行。
  ///
  /// 以前要等播放地址返回后才开始创建，这段本地初始化完全串在网络请求后面。
  /// 创建好的播放器由 [setDataSource] 接手；页面在接手前关闭时由 [dispose] 释放。
  ///
  /// 注意 mpv_create/mpv_initialize 在主线程同步执行，调用方应避开页面转场
  /// 和发请求的时机（见视频页 videoSourceInit）。
  void preparePlayer() {
    if (_playerCount == 0 ||
        _creatingPlayer ||
        _videoPlayerController != null ||
        _pendingPlayer != null) {
      return;
    }
    final future = _pendingPlayer = _initPlayer();
    future.then<void>(
      (_) => StartupTrace.mark('播放器预创建完成'),
      // 失败时清掉，setDataSource 会再按原流程创建一次
      onError: (Object _) {
        if (identical(_pendingPlayer, future)) _pendingPlayer = null;
      },
    );
  }

  /// 起播计时：mpv 内部各阶段（只在「显示起播耗时」开启时订阅，结束即取消）
  List<StreamSubscription>? _traceSubs;

  void _startTraceSubs(Player player) {
    _cancelTraceSubs();
    if (!StartupTrace.active) return;
    final stream = player.stream;
    final done = <String>{};
    void once(String label) {
      if (done.add(label)) StartupTrace.mark(label);
    }

    bool real(String id) => id != 'auto' && id != 'no';
    _traceSubs = [
      // 轨道列表出现：视频、音频两条 CDN 连接都已建立并读完文件头
      stream.tracks.listen((tracks) {
        if (tracks.video.any((e) => real(e.id))) once('视频轨识别');
        if (tracks.audio.any((e) => real(e.id))) once('音频轨识别');
      }),
      stream.duration.listen((d) {
        if (d > Duration.zero) once('文件加载完成');
      }),
      // 解封装缓存里开始有数据
      stream.buffer.listen((d) {
        if (d > Duration.zero) once('开始有缓冲');
      }),
      stream.audioParams.listen((p) {
        if (p.sampleRate != null) once('音频解码就绪');
      }),
      // video-out-params：第一帧解码完成、交给输出
      stream.videoParams.listen((p) {
        if (p.w != null) once('视频首帧解码');
      }),
    ];
  }

  void _cancelTraceSubs() {
    final subs = _traceSubs;
    _traceSubs = null;
    subs?.forEach((e) => e.cancel());
  }

  void _finishTrace(String label) {
    _cancelTraceSubs();
    StartupTrace.finish(label);
  }

  /// [_createVideoController] 正在创建播放器（此时 [_pendingPlayer] 已清空）
  bool _creatingPlayer = false;

  /// 起播后（播放进度开始走动）再把屏幕限制为 60Hz：切换显示模式在部分机型上
  /// 会让画面顿一两帧，放在起播那一刻会推迟首帧上屏
  bool _refreshRateLimitPending = false;

  late final buffer = Pref.initBuffer(_playbackSpeed.value);
  late final liveBuffer = Pref.initLiveBuffer();

  /// 离线缓存读取缓冲（仅 Android，跟随「网络省电」）：一次读入约 120 秒，
  /// 剩余 1/4 时再读下一段，让存储和解封装线程在两次读取之间长时间休眠；
  /// 原来是 cache=no，播放期间持续小块读盘。
  late final bool _lowPowerFileRead =
      Platform.isAndroid && Pref.lowPowerNetwork;

  static const _fileBufferMaxBytes = 64 * 0x100000;

  /// 听歌模式整首读入的上限：超过时退回到按时长分段读取
  static const _audioWholeFileMaxBytes = 48 * 0x100000;

  Future<Map<String, String>> _fileBufferOptions(
    FileSource source,
    Duration? duration,
  ) async {
    if (!_lowPowerFileRead) return const {'cache': 'no'};
    double secs = 120.0 * _playbackSpeed.value;
    final totalSecs = (duration?.inMilliseconds ?? 0) / 1000;
    // 只播放音频时实际读取的文件：DASH 为 audio.m4s；单文件 MP4 无法分离，仍读整个文件
    final audioOnly = onlyPlayAudio.value;
    final audioPath = source.audioSource;
    final readsAudioOnly =
        audioOnly && audioPath != null && audioPath.isNotEmpty;
    int bytes = 0;
    if (totalSecs > 0) {
      // 异步取文件大小：原来用 lengthSync 在主线程同步 stat，切歌时与
      // 页面重建挤在同一帧
      try {
        if (readsAudioOnly) {
          bytes = await File(audioPath).length();
        } else {
          bytes = await File(source.videoSource).length();
          if (audioPath case final audio? when audio.isNotEmpty) {
            bytes += await File(audio).length();
          }
        }
      } catch (_) {}
    }
    if (readsAudioOnly && bytes > 0 && bytes <= _audioWholeFileMaxBytes) {
      // 听歌模式：音频文件很小（4 分钟 320kbps 约 10MB），起播时一次读完，
      // 之后整首歌期间存储与解封装线程完全休眠
      final maxBytes = min(
        bytes + (bytes >> 3) + 0x100000,
        _fileBufferMaxBytes,
      );
      return {
        'cache': 'yes',
        'cache-secs': (totalSecs + 5).toStringAsFixed(3),
        'demuxer-max-bytes': '$maxBytes',
        'demuxer-max-back-bytes': '0',
      };
    }
    // 按文件平均码率估算 64MB 能缓冲多久：高码率（如 4K）时若秒数上限大于
    // 字节上限能容纳的时长，hysteresis 永远达不到，就会退化成持续读盘
    if (bytes > 0) {
      final fitSecs = _fileBufferMaxBytes * 0.8 / (bytes / totalSecs);
      if (fitSecs < secs) secs = max(fitSecs, 8.0);
    }
    return {
      'cache': 'yes',
      'cache-secs': secs.toStringAsFixed(3),
      'demuxer-hysteresis-secs': (secs / 4).toStringAsFixed(3),
      'demuxer-max-bytes': '$_fileBufferMaxBytes',
      // 本地文件向后跳转直接重读即可，不必保留已播放的数据
      'demuxer-max-back-bytes': '0',
    };
  }

  // 配置播放器
  Future<void> _createVideoController(
    DataSource dataSource,
    Duration? seekTo,
    Volume? volume,
    Duration? duration,
  ) async {
    isBuffering.value = false;
    _heartDuration = 0;
    danmakuController?.clear();

    var player = _videoPlayerController;

    if (player == null) {
      final pending = _pendingPlayer;
      _pendingPlayer = null;
      _creatingPlayer = true;
      try {
        player = await (pending ?? _initPlayer());
      } finally {
        _creatingPlayer = false;
      }
      StartupTrace.mark('播放器就绪');
      if (_playerCount == 0) {
        _removeListeners();
        player.dispose();
        player = null;
        _videoController = null;
        return;
      }
      _videoPlayerController = player;
      // 必须在确认播放页仍在之后再设置：若在播放器创建期间页面已退出，
      // dispose 中的恢复已经执行过，此时再设置就没人恢复了
      if (Platform.isAndroid) {
        // 旋转/全屏切换时 Flutter 画面重绘前露出的是窗口底色，浅色主题下为白色，
        // 播放页期间改为黑色，避免切换瞬间闪白边
        WindowUtils.setVideoBackground(true);
      }
      // 只在全屏时限制（竖屏页面滚动、评论区等保持高刷）。全屏期间画面与
      // 弹幕占满屏幕，跟随 120Hz 时弹幕 Ticker 每个 vsync 都要渲染一帧，
      // 功耗约为 60Hz 时的两倍。实际切换推迟到起播后，见 [_refreshRateLimitPending]
      _refreshRateLimitPending = _lowPowerRefreshRate && isFullScreen.value;
      if (isAnim && superResolutionType.value != .disable) {
        await setShader();
      }
    }

    final fileOptions = dataSource is FileSource
        ? await _fileBufferOptions(dataSource, duration)
        : null;
    if (_playerCount == 0) return;
    final Map<String, String> extras = {
      if (fileOptions != null)
        ...fileOptions
      else if (isLive)
        ...liveBuffer
      else
        ...buffer,
      // 后台自动连播的下一个视频同样只加载音频
      if (_videoDisabledInBg) 'vid': 'no',
    };

    String video = dataSource.videoSource;
    final audioSource = dataSource.audioSource;
    if (onlyPlayAudio.value && (audioSource == null || audioSource.isEmpty)) {
      // 单文件（MP4）听视频：不选视频轨，mpv 不再解码视频
      extras['vid'] = 'no';
    }
    if (audioSource case final audio? when (audio.isNotEmpty)) {
      if (onlyPlayAudio.value) {
        video = audio;
      } else {
        // dely_open need provide length
        video =
            ('edl://'
            '!no_chapters;'
            // '!delay_open,media_type=video;'
            '%${isFileSource ? utf8.encode(video).length : video.length}%$video;'
            '!new_stream;!no_chapters;'
            // '!delay_open,media_type=audio;'
            '%${isFileSource ? utf8.encode(audio).length : audio.length}%$audio');
      }
    }

    // 音量均衡：固定增益，对 DASH、MP4、离线单文件都生效
    if (!isLive) audioNormalizationExtras(volume, map: extras);

    assert(!isLive || seekTo == null);
    StartupTrace.mark('开始打开');
    _startTraceSubs(player);
    await player.open(
      Media(
        video,
        start: seekTo,
        extras: extras.isEmpty ? null : extras,
      ),
      play: false,
    );
    if (StartupTrace.active) {
      StartupTrace.mark('打开完成');
      _videoController?.waitUntilFirstFrameRendered.then(
        (_) => _finishTrace('首帧'),
      );
    }
  }

  /// B站播放地址带 deadline 参数（约 2 小时有效）。过期后 CDN 只返回几百字节的
  /// 错误页，mpv 会拿同一个地址每隔约 3 秒无限重试（日志里成串的
  /// `Seek failed (to x, size 146)`），播放永久卡住且一直耗电；refreshPlayer
  /// 重开的也是同一个过期地址，救不回来。由播放页注册：重新请求播放地址并从
  /// 当前位置续播。
  Future<void> Function()? onPlayUrlExpired;
  DateTime? _lastPlayUrlRefresh;
  static final _deadlineRegExp = RegExp(r'[?&]deadline=(\d+)');
  static final _seekFailedRegExp = RegExp(
    r'^Seek failed \(to \d+, size (\d+)\)',
  );

  bool _isPlayUrlExpired(String event) {
    // 服务器返回的是错误页而不是媒体数据
    if (_seekFailedRegExp.firstMatch(event) case final m?) {
      if (int.parse(m.group(1)!) < 4096) return true;
    }
    if (event.contains('HTTP error 403') || event.contains('403 Forbidden')) {
      return true;
    }
    final nowSecs = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    for (final url in [dataSource.videoSource, dataSource.audioSource]) {
      if (url == null) continue;
      if (_deadlineRegExp.firstMatch(url) case final m?) {
        // 留 60 秒余量，兼顾本机时钟误差
        if (nowSecs >= int.parse(m.group(1)!) - 60) return true;
      }
    }
    return false;
  }

  /// 返回 true 表示该错误已按「地址过期」处理
  bool _handlePlayUrlExpired(String event) {
    final callback = onPlayUrlExpired;
    if (callback == null || !_isPlayUrlExpired(event)) return false;
    final now = DateTime.now();
    // mpv 会连续报很多条，刷新进行中或刚刷新过就吞掉；
    // 若刷新失败（如断网），30 秒后下一条错误会再试一次
    if (_lastPlayUrlRefresh case final last?
        when now.difference(last) < const Duration(seconds: 30)) {
      return true;
    }
    _lastPlayUrlRefresh = now;
    callback();
    return true;
  }

  Future<void>? refreshPlayer() {
    if (dataSource is FileSource) {
      return null;
    }
    if (_videoPlayerController case final ctr? when (ctr.current.isNotEmpty)) {
      var media = _applyBgVideoOption(ctr.current.last);
      if (!isLive) media = media.copyWith(start: ctr.state.position);
      return ctr.open(media, play: true);
    }
    return null;
  }

  // 开始播放
  Future<void> _initializePlayer() async {
    if (_instance == null) return;
    // 设置倍速
    if (_videoPlayerController != null) {
      final speed = isLive ? 1.0 : playbackSpeed;
      if (_videoPlayerController!.state.rate != speed) {
        await setPlaybackSpeed(speed);
      }
    }
    _initVideoFit();

    // 自动播放
    if (_autoPlay) {
      playIfExists();
    }
  }

  List<StreamSubscription>? _subscriptions;
  final Set<ValueChanged<Duration>> _positionListeners = {};
  final Set<ValueChanged<PlayerStatus>> _statusListeners = {};

  Timer? _wakeLockTimer;

  void _startWakeLockTimer() {
    _wakeLockTimer?.cancel();
    _wakeLockTimer = Timer(
      const Duration(milliseconds: 500),
      _stopWakeLock,
    );
  }

  void _stopWakeLockTimer() {
    _wakeLockTimer?.cancel();
    _wakeLockTimer = null;
  }

  void _stopWakeLock() {
    // 连播切换中：保持常亮，也不向系统报告暂停，见 [beginTransition]
    if (_transitioning) return;
    WakelockPlus.disable();
    _updatePlaybackState(debugLabel: 'onVideoPaused');
  }

  /// 连播切换中（上一条播完或被切走 → 下一条起播）
  bool _transitioning = false;
  Timer? _transitionTimer;

  /// 连播切到下一条之前调用。
  ///
  /// 切换期间（读文件、重建解码器，通常零点几秒，在线视频还要请求播放地址）
  /// 向系统报告「缓冲中」而不是「已暂停/已结束」。否则 audio_service 会在
  /// 暂停时退出前台服务（androidStopForegroundOnPause），而应用在后台时
  /// Android 12+ 不允许再次进入前台服务、Android 15+ 拿不到音频焦点，
  /// 熄屏听歌单会在切歌处断掉，且之后通知栏也无法恢复播放。
  ///
  /// 下一条开始播放、出错、页面关闭、用户主动暂停时结束；兜底 10 秒超时。
  void beginTransition() {
    if (_playerCount == 0) return;
    _transitioning = true;
    _transitionTimer?.cancel();
    _transitionTimer = Timer(const Duration(seconds: 10), _endTransition);
    _stopWakeLockTimer();
    if (_videoPlayerController != null) _updatePlaybackState();
  }

  void _endTransition({bool resumed = false}) {
    _transitionTimer?.cancel();
    _transitionTimer = null;
    if (!_transitioning) return;
    _transitioning = false;
    // 没能续上播放：补上切换期间被跳过的暂停处理（关闭常亮、上报暂停）
    if (!resumed && _playerCount != 0 && !playerStatus.isPlaying) {
      _startWakeLockTimer();
    }
  }

  void endTransition() => _endTransition();

  void _updatePlaybackState({Duration? position, String? debugLabel}) {
    final transitioning = _transitioning && !playerStatus.isPlaying;
    videoPlayerServiceHandler?.onUpdateState(
      transitioning ? PlayerStatus.paused : playerStatus,
      transitioning || isBuffering.value,
      isLive,
      position: position ?? _videoPlayerController!.state.position,
      speed: playbackSpeed,
      debugLabel: debugLabel,
    );
    _updateIOSPip(position);
  }

  /// 播放事件监听
  void _startListeners(NativePlayer player) {
    assert(_subscriptions == null);
    final stream = player.stream;
    _subscriptions = [
      /// playing
      stream.playing.listen((bool playing) {
        // frame-step 会让 mpv 先恢复播放、走一帧后再暂停。这两次状态变化
        // 不当作播放/暂停处理：否则会刷新 MediaSession、开关屏幕常亮、
        // 触发自动小窗、恢复弹幕和页面动画
        if (_frameStepping) {
          if (playing) {
            _stepUnpaused = true;
            return;
          }
          if (_stepUnpaused) {
            // 这一步走完了
            _stepUnpaused = false;
            _frameStepping = false;
            _frameStepTimer?.cancel();
            _frameStepTimer = null;
            return;
          }
        }
        // 步进后通过双击等途径直接恢复播放（未经过 play()）时也要取消静音
        if (playing && (_frameStepMuted || frameStepLabel.value != null)) {
          _endFrameStep();
        }
        if (playing) {
          playerStatus = .playing;
          if (_lowPowerRefreshRate &&
              isFullScreen.value &&
              !DisplayModeUtils.isLimited) {
            _refreshRateLimitPending = true;
          }
          _endTransition(resumed: true);
          _stopWakeLockTimer();
          _updatePlaybackState();
          WakelockPlus.enable();
          // 在后台（如通知栏）恢复播放时，重新开始关闭视频轨的计时
          if (_inBackground) _scheduleBgVideoOff();

          if (_isAutoEnterPip) {
            if (_isCurrVideoPage) {
              enterPip(autoEnter: true);
            } else {
              _disableAutoEnterPip();
            }
          }
        } else {
          playerStatus = .paused;
          _startWakeLockTimer();
          _disableAutoEnterPip();
          _updateIOSPip();
        }

        for (final element in _statusListeners) {
          element(playing ? .playing : .paused);
        }

        final seconds = videoPlayerController!.state.position.inSeconds;
        if (seconds != 0) {
          makeHeartBeat(seconds, type: .status);
        }
      }),

      ///completed
      stream.completed.listen((bool completed) {
        if (completed) {
          playerStatus = .completed;
          _startWakeLockTimer();

          for (final element in _statusListeners) {
            element(.completed);
          }

          makeHeartBeat(-1, type: .completed);
        }
      }),

      /// position
      stream.position.listen((Duration position) {
        final posInSeconds = position.inSeconds;

        if (posInSeconds != this.position.value) {
          if (playerStatus.isPlaying) {
            // 没收到首帧回调时（如复用已有播放器），以进度开始走动作为结束点
            if (StartupTrace.active) {
              _finishTrace('进度开始走动');
            }
            if (_refreshRateLimitPending) {
              _refreshRateLimitPending = false;
              // 等待期间可能已退出全屏
              if (isFullScreen.value) DisplayModeUtils.limitForPlayback();
            }
          }
          if (posInSeconds == 0 && playerStatus.isPlaying) {
            _updatePlaybackState(position: position);
          }

          this.position.value = posInSeconds;

          makeHeartBeat(posInSeconds);
        }

        for (final element in _positionListeners) {
          element(position);
        }
      }),
      stream.duration.listen((Duration duration) {
        updateDuration(duration);
        _updateIOSPip();
      }),
      stream.buffer.listen((Duration buffer) {
        buffered.value = buffer.inSeconds;
      }),
      stream.buffering.listen((bool buffering) {
        isBuffering.value = buffering;
        if (!playerStatus.isCompleted) {
          _stopWakeLockTimer();
          _updatePlaybackState();
          // 暂停状态下（如暂停后拖动进度条）也会有缓冲事件：上面取消了
          // 暂停时启动的「延迟关闭屏幕常亮」计时器，这里要重新启动，
          // 否则暂停后屏幕会一直常亮不熄
          if (!playerStatus.isPlaying) _startWakeLockTimer();
        }
      }),
      if (kDebugMode)
        stream.log.listen(((PlayerLog log) {
          if (log.level == 'error' || log.level == 'fatal') {
            Utils.reportError(
              '${log.level}: ${log.prefix}: ${log.text}\n${player.state.playlist}',
              null,
            );
          } else {
            debugPrint(log.toString());
          }
        })),
      if (lowPowerVo) stream.log.listen(_onLowPowerVoLog),
      stream.error.listen((String event) {
        if (dataSource is FileSource &&
            event.startsWith("Failed to open file")) {
          return;
        }
        if (isLive) {
          if (event.startsWith('tcp: ffurl_read returned ') ||
              event.startsWith("Failed to open https://") ||
              event.startsWith("Can not open external file https://")) {
            Timer(const Duration(milliseconds: 3000), refreshPlayer);
          }
          return;
        }
        if (dataSource is NetworkSource && _handlePlayUrlExpired(event)) {
          return;
        }
        if (event.startsWith("Failed to open https://") ||
            event.startsWith("Can not open external file https://") ||
            //tcp: ffurl_read returned 0xdfb9b0bb
            //tcp: ffurl_read returned 0xffffff99
            event.startsWith('tcp: ffurl_read returned ')) {
          EasyThrottle.throttle(
            'controllerStream.error.listen',
            const Duration(milliseconds: 10000),
            () {
              Timer(const Duration(milliseconds: 3000), () {
                // if (kDebugMode) {
                //   debugPrint("isBuffering.value: ${isBuffering.value}");
                // }
                // if (kDebugMode) {
                //   debugPrint("_buffered.value: ${_buffered.value}");
                // }
                if (isBuffering.value && buffered.value == 0) {
                  SmartDialog.showToast(
                    '视频链接打开失败，重试中',
                    displayTime: const Duration(milliseconds: 500),
                  );
                  refreshPlayer();
                }
              });
            },
          );
        } else if (event.startsWith('Could not open codec')) {
          SmartDialog.showToast('无法加载解码器, $event，可能会切换至软解');
        } else if (!onlyPlayAudio.value) {
          if (event.startsWith("error running") ||
              event.startsWith("Failed to open .") ||
              event.startsWith("Cannot open") ||
              event.startsWith("Can not open")) {
            return;
          }
          // 每条报告都会追加写入日志文件并 fsync：同一错误只记一次，
          // 每个播放器最多记 [_maxReportedErrors] 条，避免坏流/解码器反复报错时高频写盘
          if (!kDebugMode &&
              _reportedErrors.length < _maxReportedErrors &&
              _reportedErrors.add(event)) {
            Utils.reportError('$event\n${player.state.playlist}');
          }
          // SmartDialog.showToast('视频加载错误, $event');
        }
      }),
    ];
  }

  static const _maxReportedErrors = 10;
  final Set<String> _reportedErrors = {};

  /// mediacodec_embed 只能显示 MediaCodec 硬解出的帧，硬解失败时画面会黑屏，
  /// 此时提示用户关闭该选项
  void _onLowPowerVoLog(PlayerLog log) {
    if (_embedFailToasted || onlyPlayAudio.value) return;
    final text = log.text;
    if (text.startsWith('Cannot convert decoder/filter output') ||
        text.contains('selected video_out')) {
      _embedFailToasted = true;
      SmartDialog.showToast(
        '低功耗视频直出无法显示当前视频，请在 设置-音视频设置 中关闭「低功耗视频直出」后重新进入',
        displayTime: const Duration(seconds: 5),
      );
    }
  }

  /// 移除事件监听
  void _removeListeners() {
    _subscriptions?.forEach((e) => e.cancel());
    _subscriptions?.clear();
    _subscriptions = null;
  }

  void _cancelSubForSeek() {
    if (_subForSeek != null) {
      _subForSeek!.cancel();
      _subForSeek = null;
    }
  }

  Future<void> seek(Duration position, {bool isSeek = false}) async {
    if (isSeek) {
      /// 拖动进度条调节时，不等待第一帧，防止抖动
      await _videoPlayerController?.stream.buffer.first;
    }
    danmakuController?.clear();
    try {
      await _videoPlayerController?.seek(position);
      _updateIOSPip(position);
    } catch (e) {
      if (kDebugMode) debugPrint('seek failed: $e');
    }
  }

  /// 跳转至指定位置
  Future<void> seekTo(Duration position, {bool isSeek = true}) async {
    if (_playerCount == 0) {
      return;
    }
    if (position < Duration.zero) {
      position = Duration.zero;
    }
    _heartDuration = position.inSeconds;

    if (duration.value != 0) {
      seek(position, isSeek: isSeek);
    } else {
      // if (kDebugMode) debugPrint('seek duration else');
      _subForSeek?.cancel();
      _subForSeek = duration.listen((_) {
        seek(position, isSeek: isSeek);
        _cancelSubForSeek();
      });
    }
  }

  /// 设置倍速
  Future<void> setPlaybackSpeed(double speed) async {
    lastPlaybackSpeed = playbackSpeed;

    if (speed == _videoPlayerController?.state.rate) return;

    await _videoPlayerController?.setRate(speed);
    if (!isLive) _playbackSpeed.value = speed;
    _updatePlaybackState();
    if (danmakuController != null) {
      try {
        danmakuController?.updateOption(
          danmakuController!.option.copyWith(
            duration: DanmakuOptions.danmakuDuration / speed,
            staticDuration: DanmakuOptions.danmakuStaticDuration / speed,
          ),
        );
      } catch (_) {}
    }
  }

  /// 播放视频
  Future<void> play({bool repeat = false, bool hideControls = true}) async {
    if (_playerCount == 0) return;
    _endFrameStep();
    // 播放时自动隐藏控制条
    controls = !hideControls;
    // repeat为true，将从头播放
    if (repeat) {
      await seekTo(Duration.zero, isSeek: false);
    }

    await _videoPlayerController?.play();

    audioSessionHandler?.setActive(true);

    playerStatus = .playing;
  }

  /// 暂停播放
  Future<void> pause({bool notify = true, bool isInterrupt = false}) async {
    // setDataSource 内部切换时的暂停（notify: false）不算
    if (notify) _endTransition();
    await _videoPlayerController?.pause();
    playerStatus = .paused;

    // 主动暂停时让出音频焦点
    if (!isInterrupt) {
      audioSessionHandler?.setActive(false);
    }
  }

  /// 逐帧步进期间（含 mpv 恢复播放→走一帧→暂停的过程）
  bool _frameStepping = false;
  bool _stepUnpaused = false;
  bool _frameStepMuted = false;
  Timer? _frameStepTimer;

  /// 步进后显示的精确时间与帧号，恢复播放时清空
  final RxnString frameStepLabel = RxnString();

  /// 逐帧步进（全屏）。[back] 为后退一帧：mpv 需从上一个关键帧解码到
  /// 目标帧（精确跳转），开销远大于前进，因此不做长按连续后退。
  Future<void> frameStep({bool back = false}) async {
    final player = _videoPlayerController;
    if (player == null || isLive || onlyPlayAudio.value || _playerCount == 0) {
      return;
    }
    if (playerStatus.isPlaying) {
      await pause();
    }
    if (!back) {
      // 前进一帧：mpv 恢复播放→走一帧→暂停，这对事件由 playing 监听吞掉。
      // 后退是精确跳转，不改变暂停状态
      _frameStepping = true;
      // 走这一帧时 mpv 会短暂输出对应的音频，静音避免「哒」的一声
      if (!_frameStepMuted) {
        _frameStepMuted = true;
        player.setProperty('mute', 'yes');
      }
      _frameStepTimer?.cancel();
      // 兜底：到达文件末尾等情况下 mpv 不会产生这对事件
      _frameStepTimer = Timer(const Duration(seconds: 1), () {
        _frameStepTimer = null;
        _frameStepping = false;
        _stepUnpaused = false;
      });
    }
    try {
      await player.command([back ? 'frame-back-step' : 'frame-step']);
    } catch (_) {
      return;
    }
    // 读取一次即可（同步 FFI 调用），不常驻观察高频属性
    try {
      final pos = double.tryParse(player.getProperty('time-pos'));
      final frame = player.getProperty('estimated-frame-number');
      if (pos != null) {
        final ms = (pos * 1000).round();
        final m = ms ~/ 60000;
        final sec = (ms % 60000) / 1000;
        final label =
            '${m.toString().padLeft(2, '0')}:${sec.toStringAsFixed(3).padLeft(6, '0')}';
        frameStepLabel.value = frame.isEmpty ? label : '$label  #$frame';
      }
    } catch (_) {}
  }

  void _endFrameStep() {
    _frameStepTimer?.cancel();
    _frameStepTimer = null;
    _frameStepping = false;
    _stepUnpaused = false;
    frameStepLabel.value = null;
    if (_frameStepMuted) {
      _frameStepMuted = false;
      _videoPlayerController?.setProperty('mute', 'no');
    }
  }

  bool tripling = false;

  /// 隐藏控制条
  void hideTaskControls() {
    _timer?.cancel();
    _timer = Timer(showControlDuration, () {
      if (!isSeeking.value && !tripling) {
        controls = false;
      }
      _timer = null;
    });
  }

  void onSeekStart(int seekFrom) {
    seekPosition.value = seekFrom;
    isSeeking.value = true;
  }

  void onSeekEnd() {
    if (showSeekPreview) {
      showPreview.value = false;
    }
    hasToasted = false;
    isSeeking.value = false;
    hideTaskControls();
  }

  final RxBool volumeIndicator = false.obs;
  Timer? volumeTimer;
  bool volumeInterceptEventStream = false;

  final double maxVolume = PlatformUtils.isDesktop ? Pref.maxVolume : 1.0;
  Future<void> setVolume(double volume, {bool showIndicator = true}) async {
    if (this.volume.value != volume) {
      this.volume.value = volume;
      try {
        if (PlatformUtils.isDesktop) {
          await _videoPlayerController!.setVolume(volume * 100);
        } else {
          FlutterVolumeController.updateShowSystemUI(false);
          await FlutterVolumeController.setVolume(volume);
        }
      } catch (err) {
        if (kDebugMode) debugPrint(err.toString());
      }
    }
    if (showIndicator) {
      volumeIndicator.value = true;
    }
    volumeInterceptEventStream = true;
    volumeTimer?.cancel();
    volumeTimer = Timer(const Duration(milliseconds: 200), () {
      volumeIndicator.value = false;
      volumeInterceptEventStream = false;
      if (PlatformUtils.isDesktop) {
        setting.put(SettingBoxKey.desktopVolume, volume.toPrecision(3));
      }
    });
  }

  /// Toggle Change the videofit accordingly
  void toggleVideoFit(VideoFitType value) {
    _prefFit = videoFit.value = value;
    video.put(VideoBoxKey.cacheVideoFit, value.index);
  }

  /// 读取fit
  var _prefFit = VideoFitType.values[Pref.cacheVideoFit];
  void _initVideoFit() {
    if (_prefFit == .fill && _isVertical) {
      videoFit.value = .contain;
    } else {
      videoFit.value = _prefFit;
    }
  }

  /// 设置后台播放
  void setBackgroundPlay(bool val) {
    videoPlayerServiceHandler?.enableBackgroundPlay = val;
    if (!tempPlayerConf) {
      setting.put(SettingBoxKey.enableBackgroundPlay, val);
    }
  }

  set controls(bool visible) {
    showControls.value = visible;
    _timer?.cancel();
    if (visible) {
      hideTaskControls();
    }
  }

  Timer? longPressTimer;
  void cancelLongPressTimer() {
    longPressTimer?.cancel();
    longPressTimer = null;
  }

  /// 设置长按倍速状态 live模式下禁用
  Future<void> setLongPressStatus(bool val) async {
    if (isLive) {
      return;
    }
    if (controlsLock.value) {
      return;
    }
    if (longPressStatus.value == val) {
      return;
    }
    if (val) {
      if (playerStatus.isPlaying) {
        longPressStatus.value = val;
        HapticFeedback.lightImpact();
        await setPlaybackSpeed(
          enableAutoLongPressSpeed ? playbackSpeed * 2 : longPressSpeed,
        );
      }
    } else {
      // if (kDebugMode) debugPrint('$playbackSpeed');
      longPressStatus.value = val;
      await setPlaybackSpeed(lastPlaybackSpeed);
    }
  }

  bool get isCompleted =>
      videoPlayerController!.state.completed ||
      durationInMilliseconds - positionInMilliseconds <= 50;

  // 双击播放、暂停
  Future<void> onDoubleTapCenter() async {
    if (!isLive && isCompleted) {
      await videoPlayerController!.seek(Duration.zero);
      videoPlayerController!.play();
    } else {
      videoPlayerController!.playOrPause();
    }
  }

  final RxBool mountSeekBackwardButton = false.obs;
  final RxBool mountSeekForwardButton = false.obs;

  void onDoubleTapSeekBackward() {
    mountSeekBackwardButton.value = true;
  }

  void onDoubleTapSeekForward() {
    mountSeekForwardButton.value = true;
  }

  void onForward(Duration duration) {
    onForwardBackward(videoPlayerController!.state.position + duration);
  }

  void onBackward(Duration duration) {
    onForwardBackward(videoPlayerController!.state.position - duration);
  }

  void onForwardBackward(Duration duration) {
    seekTo(
      duration.clamp(Duration.zero, videoPlayerController!.state.duration),
      isSeek: false,
    ).whenComplete(play);
  }

  void doubleTapFuc(DoubleTapType type) {
    if (!enableQuickDouble) {
      onDoubleTapCenter();
      return;
    }
    switch (type) {
      case DoubleTapType.left:
        // 双击左边区域 👈
        onDoubleTapSeekBackward();
        break;
      case DoubleTapType.center:
        onDoubleTapCenter();
        break;
      case DoubleTapType.right:
        // 双击右边区域 👈
        onDoubleTapSeekForward();
        break;
    }
  }

  /// 关闭控制栏
  void onLockControl(bool val) {
    feedBack();
    controlsLock.value = val;
    if (!val && showControls.value) {
      showControls.refresh();
    }
    controls = !val;
  }

  void _setFullScreen(bool val) {
    // 以任何方式退出全屏（转回竖屏、点退出全屏按钮、播完自动退出）后，
    // 页面就成了普通的视频页，之后的返回键不再直接关闭页面
    if (!val) popOnExitFullScreen = false;
    isFullScreen.value = val;
    updateSubtitleStyle();
    if (_lowPowerRefreshRate) {
      if (val) {
        // 进入全屏时不立即切换：旋转/全屏动画期间切显示模式会顿帧，
        // 等播放进度下一次跳秒时再限制（暂停中则等恢复播放）
        _refreshRateLimitPending = true;
      } else {
        restoreRefreshRate();
      }
    }
  }

  double screenRatio = 0.0;
  bool isManualFS = true;
  late final FullScreenMode mode = Pref.fullScreenMode;
  late final horizontalScreen = Pref.horizontalScreen;
  late final removeSafeArea = Pref.removeSafeArea;

  Future<void>? changeOrientation({
    required bool isVertical,
    DeviceOrientation? orientation,
  }) {
    if (orientation == null && (mode == .none || mode == .gravity)) {
      return null;
    }
    if (orientation == null &&
        (mode == .vertical ||
            (mode == .auto && isVertical) ||
            (mode == .ratio && (isVertical || screenRatio < kScreenRatio)))) {
      return portraitUpMode();
    } else {
      // https://github.com/flutter/flutter/issues/73651
      // https://github.com/flutter/flutter/issues/183708
      if (Platform.isAndroid) {
        if ((orientation ?? _orientation) == .landscapeRight) {
          return landscapeRightMode();
        } else {
          return landscapeLeftMode();
        }
      } else {
        if (orientation == .landscapeLeft) {
          return landscapeLeftMode();
        } else {
          return landscapeRightMode();
        }
      }
    }
  }

  /// 由「长按视频卡片」直接进入的全屏：在全屏里按返回（返回键或左上角返回）
  /// 直接关闭视频页回到上一页，而不是退回竖屏视频页
  bool popOnExitFullScreen = false;

  /// 长按视频卡片直接全屏播放（仅移动端）。
  ///
  /// 页面一出来就切到全屏布局（黑底），这样转场动画里看到的就是黑底而不是
  /// 竖屏视频页；等 [routeSettled]（转场动画结束）后再旋转屏幕，避免旋转和
  /// 转场叠在一起卡顿。方向先按卡片带的横竖信息转，拿到播放地址后如果
  /// 实际方向不同，视频页会再自动纠正一次。
  Future<void> enterDirectFullScreen({
    required bool isVertical,
    Future<void>? routeSettled,
  }) async {
    if (isDesktopPip || isFullScreen.value || _fsProcessing) return;
    if (!PlatformUtils.isMobile) {
      await triggerFullScreen(status: true);
      popOnExitFullScreen = isFullScreen.value;
      return;
    }
    _fsProcessing = true;
    isManualFS = true;
    _isVertical = isVertical;
    try {
      _setFullScreen(true);
      popOnExitFullScreen = true;
      hideSystemBar();
      if (routeSettled != null) await routeSettled;
      // 等全屏布局真正画到屏幕上（两帧：构建 + 上屏）再旋转
      await _waitFrames(2);
      if (!isFullScreen.value) return;
      await changeOrientation(isVertical: _isVertical);
    } finally {
      _fsProcessing = false;
    }
  }

  // 全屏
  bool _fsProcessing = false;
  Future<void> triggerFullScreen({
    bool status = true,
    bool inAppFullScreen = false,
    DeviceOrientation? orientation,
    bool isManualFS = true,
  }) async {
    if (isDesktopPip) return;
    if (isFullScreen.value == status) return;

    if (_fsProcessing) return;
    _fsProcessing = true;
    this.isManualFS = isManualFS;
    if (PlatformUtils.isMobile) {
      try {
        if (status) {
          await _enterMobileFullScreen(orientation);
        } else {
          await _exitMobileFullScreen(orientation);
        }
      } finally {
        _fsProcessing = false;
      }
      return;
    }
    try {
      if (status) {
        await enterDesktopFullScreen(inAppFullScreen: inAppFullScreen);
      } else {
        await exitDesktopFullScreen();
      }
    } finally {
      _setFullScreen(status);
      _fsProcessing = false;
    }
  }

  /// 进入全屏：先在当前方向下切到全屏布局（纯黑底 + 画面）并画出来，再旋转。
  ///
  /// 系统的旋转动画用的是旋转开始那一刻的屏幕截图；以前是先请求旋转、
  /// 旋转请求返回后才切全屏布局，截图里还是带白色简介/评论区的竖屏页面，
  /// 旋转过程中就会露出白边。现在截图里只有黑底和画面。
  Future<void> _enterMobileFullScreen(DeviceOrientation? orientation) async {
    _setFullScreen(true);
    hideSystemBar();
    // 等全屏布局真正画到屏幕上（两帧：构建 + 上屏）
    await _waitFrames(2);
    if (!isFullScreen.value) return;
    await changeOrientation(isVertical: isVertical, orientation: orientation);
  }

  /// 退出全屏：先请求转回竖屏，保持全屏布局直到窗口真的变成竖屏，
  /// 再切回普通布局。
  ///
  /// 以前旋转请求一返回就切回普通布局，此时窗口还是横屏尺寸，
  /// 会先画出一帧横屏尺寸的普通页面（白色简介/评论区），旋转动画里就是白边。
  Future<void> _exitMobileFullScreen(DeviceOrientation? orientation) async {
    if (!removeSafeArea) {
      showSystemBar();
    }
    if (orientation == null && mode == .none) {
      _setFullScreen(false);
      return;
    }
    final waitPortrait = !horizontalScreen && _isViewLandscape();
    await resetScreenRotation();
    if (waitPortrait) {
      await _waitForPortrait();
    }
    _setFullScreen(false);
  }

  static Future<void> _waitFrames(int count) async {
    for (int i = 0; i < count; i++) {
      final binding = WidgetsBinding.instance;
      binding.scheduleFrame();
      await binding.endOfFrame;
    }
  }

  static ui.FlutterView? get _view =>
      WidgetsBinding.instance.platformDispatcher.implicitView;

  static bool _isViewLandscape() {
    final size = _view?.physicalSize;
    return size != null && size.width > size.height;
  }

  /// 等窗口尺寸变成竖屏（最多等 1 秒，比如用户锁定了方向或系统不转）
  static Future<void> _waitForPortrait() {
    if (!_isViewLandscape()) {
      return Future<void>.value();
    }
    final completer = Completer<void>();
    final observer = _MetricsObserver(() {
      if (!_isViewLandscape() && !completer.isCompleted) {
        completer.complete();
      }
    });
    WidgetsBinding.instance.addObserver(observer);
    return completer.future
        .timeout(const Duration(seconds: 1), onTimeout: () {})
        .whenComplete(() => WidgetsBinding.instance.removeObserver(observer));
  }

  void addPositionListener(ValueChanged<Duration> listener) {
    if (_playerCount == 0) return;
    _positionListeners.add(listener);
  }

  void removePositionListener(ValueChanged<Duration> listener) =>
      _positionListeners.remove(listener);

  void addStatusLister(ValueChanged<PlayerStatus> listener) {
    if (_playerCount == 0) return;
    _statusListeners.add(listener);
  }

  void removeStatusLister(ValueChanged<PlayerStatus> listener) =>
      _statusListeners.remove(listener);

  // 记录播放记录
  Future<void>? makeHeartBeat(
    int progress, {
    HeartBeatType type = .playing,
    bool isManual = false,
    dynamic aid,
    dynamic bvid,
    dynamic cid,
    dynamic epid,
    dynamic seasonId,
    dynamic pgcType,
    VideoType? videoType,
  }) {
    // 离线播放完全不联网：不上报心跳/历史，也不回传推荐反馈
    if (isLive ||
        isFileSource ||
        !enableHeart ||
        progress == 0 ||
        (playerStatus.isPaused && !isManual)) {
      return null;
    }

    Future<void> send() {
      // 从首页推荐点开的视频：暂停/播完/退出时同时回传给推荐系统
      if (type != .playing && (videoType ?? _videoType) == VideoType.ugc) {
        RcmdFeedback.onHeartbeat(
          aid: aid ?? _aid,
          cid: cid ?? this.cid,
          progress: progress,
          durationSec: durationInMilliseconds ~/ 1000,
        );
      }
      return VideoHttp.heartBeat(
        aid: aid ?? _aid,
        bvid: bvid ?? _bvid,
        cid: cid ?? this.cid,
        progress: progress,
        epid: epid ?? _epid,
        seasonId: seasonId ?? _seasonId,
        subType: pgcType ?? _pgcType,
        videoType: videoType ?? _videoType,
      );
    }

    switch (type) {
      case .playing:
        if (progress - _heartDuration >= _heartBeatInterval) {
          _heartDuration = progress;
          return send();
        }
      case .status:
        if (progress - _heartDuration >= 2) {
          _heartDuration = progress;
          return send();
        }
      case .completed:
        if (playerStatus.isCompleted &&
            (durationInMilliseconds - positionInMilliseconds) <= 1000) {
          progress = -1;
        }
        return send();
    }
    return null;
  }

  void setPlayRepeat(PlayRepeat type) {
    playRepeat = type;
    if (!tempPlayerConf) video.put(VideoBoxKey.playRepeat, type.index);
  }

  void putSubtitleSettings() {
    setting.putAllNE({
      SettingBoxKey.subtitleFontScale: subtitleFontScale,
      SettingBoxKey.subtitleFontScaleFS: subtitleFontScaleFS,
      SettingBoxKey.subtitlePaddingH: subtitlePaddingH,
      SettingBoxKey.subtitlePaddingB: subtitlePaddingB,
      SettingBoxKey.subtitleBgOpacity: subtitleBgOpacity,
      SettingBoxKey.subtitleStrokeWidth: subtitleStrokeWidth,
      SettingBoxKey.subtitleFontWeight: subtitleFontWeight,
    });
  }

  bool _isCloseAll = false;
  bool get isCloseAll => _isCloseAll;

  Future<void>? resetScreenRotation() {
    if (horizontalScreen) {
      return fullMode();
    } else {
      return portraitUpMode();
    }
  }

  void onCloseAll() {
    _isCloseAll = true;
    if (PlatformUtils.isDesktop) exitDesktopFullScreen();
    dispose();
    Get.until((route) => route.isFirst);
  }

  void dispose() {
    // 每次减1，最后销毁
    resetScreenRotation();
    cancelLongPressTimer();
    _cancelSubForSeek();
    if (!_isCloseAll && _playerCount > 1) {
      _playerCount -= 1;
      _heartDuration = 0;
      return;
    }

    _playerCount = 0;
    if (removeSafeArea) {
      showSystemBar();
    }
    _lifecycleListener?.dispose();
    _lifecycleListener = null;
    _cancelBgVideoOff();
    _inBackground = false;
    _videoDisabledInBg = false;
    if (_lowPowerRefreshRate) {
      DisplayModeUtils.restore();
    }
    if (Platform.isAndroid) {
      WindowUtils.setVideoBackground(false);
    }
    danmakuController = null;
    _stopOrientationListener();
    _disableAutoEnterPip();
    setPlayCallBack(null);
    dmState.clear();
    if (showSeekPreview) {
      _clearPreview();
    }
    if (Platform.isAndroid) {
      AndroidHelper$ToDart.onUserLeaveHint?.release();
      AndroidHelper$ToDart.onUserLeaveHint = null;
    } else if (Platform.isIOS) {
      IOSPipHelper.dispose();
    }
    _timer?.cancel();
    // _position.close();
    // _playerEventSubs?.cancel();
    // _sliderPosition.close();
    // _sliderTempPosition.close();
    // _isSliderMoving.close();
    // _duration.close();
    // _buffered.close();
    // _showControls.close();
    // _controlsLock.close();

    // playerStatus.close();
    // dataStatus.close();

    if (PlatformUtils.isDesktop && isAlwaysOnTop.value) {
      windowManager.setAlwaysOnTop(false);
    }

    _removeListeners();
    _cancelTraceSubs();
    _positionListeners.clear();
    _statusListeners.clear();
    _transitionTimer?.cancel();
    _transitionTimer = null;
    _transitioning = false;
    _frameStepTimer?.cancel();
    _frameStepTimer = null;
    _frameStepping = false;
    _stepUnpaused = false;
    _frameStepMuted = false;
    frameStepLabel.value = null;
    _stopWakeLockTimer();
    WakelockPlus.disable();
    if (kDebugMode) {
      debugPrint('dispose player');
    }
    _videoPlayerController?.dispose();
    _videoPlayerController = null;
    // 提前创建、但还没被接手的播放器（如播放地址请求失败后直接退出）
    if (_pendingPlayer case final pending?) {
      _pendingPlayer = null;
      pending.then<void>((player) {
        _removeListeners();
        player.dispose();
      }, onError: (Object _) {});
    }
    _videoController = null;
    _instance = null;
    videoPlayerServiceHandler?.clear();
  }

  static void updatePlayCount() {
    if (_instance?._playerCount == 1) {
      _instance?.dispose();
    } else {
      _instance?._playerCount -= 1;
    }
  }

  void setContinuePlayInBackground() {
    continuePlayInBackground.toggle();
    if (!tempPlayerConf) {
      setting.put(
        SettingBoxKey.continuePlayInBackground,
        continuePlayInBackground.value,
      );
    }
  }

  late final Map<String, ui.Image?> previewCache = {};
  LoadingState<VideoShotData>? videoShot;
  late final RxBool showPreview = false.obs;
  late final showSeekPreview = Pref.showSeekPreview;
  late final previewIndex = RxnInt();

  void updatePreviewIndex(int seconds) {
    if (videoShot == null) {
      videoShot = LoadingState.loading();
      getVideoShot();
      return;
    }
    if (videoShot case Success(:final response)) {
      showPreview.value = true;
      previewIndex.value = max(
        0,
        (response.index.where((item) => item <= seconds).length - 2),
      );
    }
  }

  void _clearPreview() {
    showPreview.value = false;
    previewIndex.value = null;
    videoShot = null;
    for (final i in previewCache.values) {
      i?.dispose();
    }
    previewCache.clear();
  }

  Future<void> getVideoShot() async {
    videoShot = await VideoHttp.videoshot(bvid: bvid, cid: cid!);
  }

  static const _screenshotChannel = MethodChannel('piliplus/screenshot');
  bool _screenshotting = false;

  /// 截图：视频原始分辨率、PNG 无损，直接存入相册（Pictures/PiliPlus），不再需要点预览确认。
  ///
  /// Android 从视频 Surface 读取最后送显的一帧（PixelCopy），低功耗直出模式也能用，
  /// 不阻塞 UI 线程，只向相册写一次文件；其他平台或取帧失败时退回 mpv 截图。
  Future<void> takeScreenshot() async {
    final player = _videoPlayerController;
    if (_screenshotting || player == null) return;
    _screenshotting = true;
    SmartDialog.showToast('截图中');
    try {
      final fileName = _screenshotFileName(player);
      if (Platform.isAndroid) {
        final err = await _screenshotAndroid(player, fileName);
        if (err == null) return;
        if (lowPowerVo) {
          // mpv 在 mediacodec_embed 下拿不到画面，不必再试
          SmartDialog.showToast('截图失败（$err）');
          return;
        }
      }
      final image = await player.screenshot();
      final bytes = await image?.toByteData(format: .png);
      image?.dispose();
      if (bytes == null) {
        SmartDialog.showToast('截图失败');
        return;
      }
      await ImageUtils.saveByteImg(
        bytes: bytes.buffer.asUint8List(),
        fileName: fileName,
        showLoading: false,
      );
    } catch (e) {
      SmartDialog.showToast('截图失败：$e');
    } finally {
      _screenshotting = false;
    }
  }

  /// 用 mpv 的精确时间命名（逐帧步进后位置流可能还没更新），带毫秒，避免同名
  String _screenshotFileName(Player player) {
    double? pos;
    try {
      pos = double.tryParse(player.getProperty('time-pos'));
    } catch (_) {}
    final ms = ((pos ?? positionInMilliseconds / 1000) * 1000).round();
    final d = Duration(milliseconds: ms);
    String two(int v) => v.toString().padLeft(2, '0');
    final time =
        '${d.inHours > 0 ? '${d.inHours}-' : ''}'
        '${two(d.inMinutes % 60)}-${two(d.inSeconds % 60)}-'
        '${(ms % 1000).toString().padLeft(3, '0')}';
    return 'screenshot_${cid}_$time';
  }

  /// 已处理（成功，或写相册失败已提示）返回 null；
  /// 取不到 Surface / PixelCopy 失败返回原因，由调用方决定是否退回 mpv
  Future<String?> _screenshotAndroid(Player player, String fileName) async {
    final textureId = _videoController?.id.value;
    if (textureId == null) return 'no_texture';
    final params = player.state.videoParams;
    final rotated = params.rotate == 90 || params.rotate == 270;
    try {
      final res = await _screenshotChannel.invokeMapMethod<String, Object?>(
        'capture',
        {
          'textureId': textureId,
          'fileName': fileName,
          'album': 'Pictures/${Constants.appName}',
          'cropBlack': Pref.screenshotCropBlack,
          // 仅 Android 13 及以下需要；14+ 按缓冲区原始尺寸自动分配
          'width': rotated ? params.dh : params.dw,
          'height': rotated ? params.dw : params.dh,
        },
      );
      if (res == null) return 'no_result';
      if (res['bytes'] case final Uint8List bytes) {
        // Android 9 及以下：交给原有保存逻辑处理存储权限
        await ImageUtils.saveByteImg(
          bytes: bytes,
          fileName: fileName,
          showLoading: false,
        );
      } else {
        final cropped = res['cropped'] == true ? '，已裁去黑边' : '';
        SmartDialog.showToast(
          '已保存到相册 ${res['width']}×${res['height']}$cropped',
        );
      }
      return null;
    } on PlatformException catch (e) {
      if (kDebugMode) debugPrint('screenshot: ${e.code} ${e.message}');
      if (e.code == 'save') {
        // 帧已取到但写相册失败，换 mpv 也一样写不进去
        SmartDialog.showToast('保存失败：${e.message}');
        return null;
      }
      return '${e.code}: ${e.message}';
    }
  }

  void onPopInvokedWithResult(bool didPop, Object? result) {
    if (didPop) {
      popOnExitFullScreen = false;
      if (playerStatus.isPlaying) {
        pause();
      }

      setPlayCallBack(null);

      if (Platform.isAndroid && _playerCount <= 1) {
        _disableAutoEnterPip();
        if (!setSystemBrightness) {
          ScreenBrightnessPlatform.instance.resetApplicationScreenBrightness();
        }
      }

      return;
    }

    if (controlsLock.value) {
      onLockControl(false);
      return;
    }
    if (isDesktopPip) {
      exitDesktopPip();
      return;
    }
    if (isFullScreen.value) {
      if (popOnExitFullScreen) {
        _exitFullScreenAndPop();
        return;
      }
      triggerFullScreen(status: false);
      return;
    }
    Get.back();
  }

  /// 先转回竖屏再关闭页面：直接在横屏下关闭的话，上一页（首页）
  /// 会先以横屏布局出现一下
  Future<void> _exitFullScreenAndPop() async {
    if (_fsProcessing) return;
    await triggerFullScreen(status: false);
    if (!isFullScreen.value) Get.back();
  }
}

/// 只关心窗口尺寸变化的 [WidgetsBindingObserver]
class _MetricsObserver with WidgetsBindingObserver {
  _MetricsObserver(this.onMetricsChanged);

  final VoidCallback onMetricsChanged;

  @override
  void didChangeMetrics() => onMetricsChanged();
}
