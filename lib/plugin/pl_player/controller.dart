import 'dart:async' show StreamController, StreamSubscription, Timer;
import 'dart:convert' show ascii, utf8;
import 'dart:io' show File, Platform;
import 'dart:math' show max, min, pow;
import 'dart:ui' as ui;

import 'package:PiliPlus/common/assets.dart';
import 'package:PiliPlus/http/browser_ua.dart';
import 'package:PiliPlus/http/constants.dart';
import 'package:PiliPlus/http/loading_state.dart';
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
import 'package:PiliPlus/plugin/pl_player/models/mpv_plan.dart';
import 'package:PiliPlus/plugin/pl_player/models/play_repeat.dart';
import 'package:PiliPlus/plugin/pl_player/models/play_status.dart';
import 'package:PiliPlus/plugin/pl_player/models/source_renewer.dart';
import 'package:PiliPlus/plugin/pl_player/models/video_fit_type.dart';
import 'package:PiliPlus/plugin/pl_player/subtitle_cues.dart';
import 'package:PiliPlus/plugin/pl_player/system_player.dart';
import 'package:PiliPlus/plugin/pl_player/utils/danmaku_options.dart';
import 'package:PiliPlus/plugin/pl_player/utils/fullscreen.dart';
import 'package:PiliPlus/plugin/pl_player/widgets/screenshot_layout.dart';
import 'package:PiliPlus/services/service_locator.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/android/android_helper.dart';
import 'package:PiliPlus/utils/android/bindings.g.dart';
import 'package:PiliPlus/utils/asset_utils.dart';
import 'package:PiliPlus/utils/desktop/window_controller.dart';
import 'package:PiliPlus/utils/device_utils.dart';
import 'package:PiliPlus/utils/duration_utils.dart';
import 'package:PiliPlus/utils/extension/box_ext.dart';
import 'package:PiliPlus/utils/extension/native_geometry_ext.dart';
import 'package:PiliPlus/utils/extension/num_ext.dart';
import 'package:PiliPlus/utils/feed_back.dart';
import 'package:PiliPlus/utils/image_utils.dart';
import 'package:PiliPlus/utils/ios/foldable_helper.dart';
import 'package:PiliPlus/utils/ios/hwdec_recovery.dart';
import 'package:PiliPlus/utils/ios/pip_helper.dart';
import 'package:PiliPlus/utils/page_utils.dart';
import 'package:PiliPlus/utils/path_utils.dart';
import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:PiliPlus/utils/utils.dart';
import 'package:PiliPlus/utils/video_utils.dart';
import 'package:archive/archive.dart' show getCrc32;
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:easy_debounce/easy_throttle.dart';
import 'package:flutter/foundation.dart' show kDebugMode, visibleForTesting;
import 'package:flutter/services.dart'
    show DeviceOrientation, HapticFeedback, KeyDownEvent;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_volume_controller/flutter_volume_controller.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:native_device_orientation/native_device_orientation.dart';
import 'package:nativeapi/nativeapi.dart' as nativeapi show Size, Rectangle;
import 'package:path/path.dart' as path;
import 'package:screen_brightness_platform_interface/screen_brightness_platform_interface.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:window_manager/window_manager.dart';

typedef PlayCallback = Future<void>? Function();
typedef PlayOwner = ({String tag, Type? type});

class PlPlayerController with BlockConfigMixin, AudioNormalizationMixin {
  Player? _videoPlayerController;
  VideoController? _videoController;

  /// iOS system player (AVPlayer) used instead of mpv for HDR / Dolby Vision
  /// (or all on-demand) videos. mpv stays created but idle meanwhile, so code
  /// that expects a media_kit player keeps working.
  SystemPlayer? _systemPlayer;
  SystemPlayer? get systemPlayer => _systemPlayer;
  final RxBool usingSystemPlayer = false.obs;
  List<StreamSubscription>? _systemSubscriptions;
  SystemPlayerSource? _systemSource;
  Volume? _lastVolume;
  int? _lastRotate;

  /// [setDataSource]'s `onInit` (e.g. loads the subtitle), run again when the
  /// video moves from the system player to mpv.
  VoidCallback? _onInit;

  /// [setDataSource]'s `mpvPlan`, asked whenever mpv is about to open the
  /// video (iOS: HDR and Dolby Vision, see [MpvPlan]).
  MpvPlanner? _mpvPlanner;

  /// [setDataSource]'s `onSourceExpired`: only the video page has one, for
  /// online videos.
  SourceRenewer? _onSourceExpired;

  // Position / buffer of whichever engine plays, for code that used to listen
  // to mpv's streams directly (e.g. SponsorBlock).
  final _positionStream = StreamController<Duration>.broadcast(sync: true);
  final _bufferStream = StreamController<Duration>.broadcast(sync: true);
  Stream<Duration> get positionStream => _positionStream.stream;
  Stream<Duration> get bufferStream => _bufferStream.stream;

  /// Subtitles while the system player plays (mpv shows its own).
  final systemSubtitle = ValueNotifier<String>('');
  List<SubtitleCue>? _systemCues;
  Timer? _subtitleTimer;

  void setSystemSubtitle(List<SubtitleCue>? cues) {
    _systemCues = cues;
    _updateSystemSubtitle();
  }

  /// Shows the cues at the current position. Position events come every
  /// 200 ms, so a timer catches cue boundaries that fall in between.
  void _updateSystemSubtitle() {
    _subtitleTimer?.cancel();
    _subtitleTimer = null;
    final cues = _systemCues;
    if (cues == null || cues.isEmpty || !usingSystemPlayer.value) {
      systemSubtitle.value = '';
      return;
    }
    final pos = currentPosition.inMilliseconds;
    final lines = <String>[];
    int? next;
    for (final cue in cues) {
      if (cue.start > pos) {
        if (next == null || cue.start < next) next = cue.start;
        break;
      }
      if (pos < cue.end) {
        lines.add(cue.text);
        if (next == null || cue.end < next) next = cue.end;
      }
    }
    systemSubtitle.value = lines.join('\n');
    if (next != null && _enginePlaying) {
      final delay = ((next - pos) / max(_engineRate, 0.1)).ceil();
      if (delay <= 250) {
        _subtitleTimer = Timer(
          Duration(milliseconds: delay + 1),
          _updateSystemSubtitle,
        );
      }
    }
  }

  static PlPlayerController? _instance;

  PlayerStatus playerStatus = .paused;

  final Rx<DataStatus> dataStatus = Rx(.none);

  Duration? seekToPos;
  bool hasToasted = false;
  final RxBool isSeeking = false.obs;

  final RxInt position = RxInt(0);
  final RxInt seekPosition = RxInt(0);
  int get progress =>
      isSeeking.value && hoverDx == null ? seekPosition.value : position.value;

  int get positionInMilliseconds => currentPosition.inMilliseconds;

  /// Playback position of whichever engine is active.
  Duration get currentPosition => _isHeld
      ? _pendingStart!.position ?? Duration.zero
      : usingSystemPlayer.value
      ? _systemPlayer!.currentPosition
      : videoPlayerController?.state.position ?? Duration.zero;

  /// Where the source was last asked to play from. An engine stays at zero
  /// until it has opened the source, so also when it cannot.
  Duration _startPosition = Duration.zero;

  /// Where to go on when the source has to be opened again.
  Duration get resumePosition {
    final position = currentPosition;
    return position > Duration.zero ? position : _startPosition;
  }

  bool get _enginePlaying => usingSystemPlayer.value
      ? _systemPlayer!.isPlaying
      : videoPlayerController?.state.playing ?? false;

  double get _engineRate => usingSystemPlayer.value
      ? _systemPlayer!.rate
      : videoPlayerController?.state.rate ?? 1;

  final RxInt buffered = RxInt(0);

  final RxInt duration = RxInt(0);

  int durationInMilliseconds = 0;

  void updateDuration(Duration value) {
    duration.value = value.inSeconds;
    durationInMilliseconds = value.inMilliseconds;
  }

  int _playerCount = 0;

  late double lastPlaybackSpeed = 1.0;

  /// The speed the user chose. The system player plays it capped (see
  /// [_clampSpeed]); [playbackSpeed] is the speed actually used.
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

  Box setting = GStorage.setting;

  // final Durations durations;

  String get bvid => _bvid!;

  /// 视频播放速度：实际生效的倍速。使用系统播放器时最高 2 倍（离线视频 3 倍），
  /// 用户选的更高倍速换回 mpv 后恢复。
  double get playbackSpeed => _clampSpeed(_playbackSpeed.value);

  /// The speed the user chose, which the next video starts with (the system
  /// player may cap it, see [playbackSpeed]).
  double get chosenPlaybackSpeed => _playbackSpeed.value;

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
  late nativeapi.Rectangle _lastWindowBounds;
  static nativeapi.Rectangle? _lastPipBounds;

  nativeapi.Rectangle _adjustPipBounds(
    nativeapi.Rectangle lastRect,
    nativeapi.Size size,
    double aspectRatio,
  ) {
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

      return _lastPipBounds = nativeapi.Rectangle(
        x: lastRect.x,
        y: lastRect.y,
        width: width,
        height: height,
      );
    }
    return _lastPipBounds = nativeapi.Rectangle(
      x: lastRect.x,
      y: lastRect.y,
      width: lastSize.width,
      height: lastSize.width / aspectRatio,
    );
  }

  bool updatePipBounds(Window window) {
    if (isDesktopPip) {
      _lastPipBounds = window.bounds;
      return true;
    }
    return false;
  }

  late final showWindowTitleBar = Pref.showWindowTitleBar;
  late final RxBool isAlwaysOnTop = false.obs;
  void setAlwaysOnTop(bool value, {Window? window}) {
    window ??= WindowController.instance.window;
    if (window == null) return;

    isAlwaysOnTop.value = value;
    window.isAlwaysOnTop = value;
  }

  void exitDesktopPip() {
    final window = WindowController.instance.window;
    if (window == null) return;

    isDesktopPip = false;
    isFullScreen.value = false;
    if (showWindowTitleBar) window.titleBarStyle = .normal;
    window
      ..minimumSize = DeviceUtils.desktopMinSize
      ..bounds = _lastWindowBounds
      ..aspectRatio = 0;
    setAlwaysOnTop(false, window: window);
  }

  void enterDesktopPip() {
    final window = WindowController.instance.window;
    if (window == null) return;

    if (isFullScreen.value) return;

    isDesktopPip = true;
    isFullScreen.value = true;

    _lastWindowBounds = window.bounds;

    if (showWindowTitleBar) window.titleBarStyle = .hidden;

    const shortSide = 280.0;
    const minShortSide = 160.0;
    final nativeapi.Size size;
    final nativeapi.Size minimumSize;
    final state = videoPlayerController!.state;
    int width = state.width;
    int height = state.height;
    if (width == 0) width = this.width ?? 16;
    if (height == 0) height = this.height ?? 9;
    final aspectRatio = width / height;
    if (height > width) {
      size = nativeapi.Size(width: shortSide, height: shortSide / aspectRatio);
      minimumSize = nativeapi.Size(
        width: minShortSide,
        height: minShortSide / aspectRatio,
      );
    } else {
      size = nativeapi.Size(width: shortSide * aspectRatio, height: shortSide);
      minimumSize = nativeapi.Size(
        width: minShortSide * aspectRatio,
        height: minShortSide,
      );
    }

    window.minimumSize = minimumSize;
    setAlwaysOnTop(true, window: window);
    if (_lastPipBounds != null) {
      window.bounds = _adjustPipBounds(_lastPipBounds!, size, aspectRatio);
    } else {
      window.contentSize = size;
    }
    window.aspectRatio = aspectRatio;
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
  @visibleForTesting
  set debugIsAutoEnterPip(bool value) => _isAutoEnterPip = value;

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
    if (usingSystemPlayer.value) {
      IOSPipHelper.enterPlayer(_systemPlayer!.id, autoEnter: autoEnter);
      return;
    }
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

  /// The native view of the system player exists now. Its PiP needs that view,
  /// which comes a frame or two after playback started, so arming auto-enter in
  /// [_onPlayingChanged] failed.
  void onSystemViewCreated(SystemPlayer player) {
    if (_isAutoEnterPip &&
        usingSystemPlayer.value &&
        player == _systemPlayer &&
        playerStatus.isPlaying &&
        _isCurrVideoPage) {
      enterPip(autoEnter: true);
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
    if (Platform.isIOS &&
        IOSPipHelper.needsUpdate &&
        !usingSystemPlayer.value) {
      if (_videoPlayerController case final player?) {
        IOSPipHelper.update(_iosPipState(player.state, position));
      }
    }
  }

  // 弹幕相关配置
  late final enableTapDm = PlatformUtils.isMobile && Pref.enableTapDm;
  late final enableTwoFingerDoubleTapDm =
      PlatformUtils.isMobile && Pref.enableTwoFingerDoubleTapDm;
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
  int? tmpSubtitlePaddingB;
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
  late final enableSlideFS = Pref.enableSlideFS;
  late final enableScrollVolume = Pref.enableScrollVolume;
  late final enableDragSubtitle = Pref.enableDragSubtitle;
  late final fastForBackwardInSeconds = Pref.fastForBackwardDuration;
  late final fastForBackwardDuration = Duration(
    seconds: fastForBackwardInSeconds,
  );

  bool get horizontalSeasonPanel => Pref.horizontalSeasonPanel;
  late final preInitPlayer = Pref.preInitPlayer;
  late final showRelatedVideo = Pref.showRelatedVideo;
  late final showVideoReply = Pref.showVideoReply;
  late final showBangumiReply = Pref.showBangumiReply;
  late final reverseFromFirst = Pref.reverseFromFirst;
  late final horizontalPreview = Pref.horizontalPreview;
  late final showDmChart = Pref.showDmChart;
  late final showViewPoints = Pref.showViewPoints;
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

  late int? cacheVideoQa = PlatformUtils.isMobile || Platform.isLinux
      ? null
      : Pref.defaultVideoQa;
  late int cacheAudioQa = Pref.defaultAudioQa;
  bool enableHeart = true;
  late final String? hwdec = Pref.enableHA ? Pref.hardwareDecoding : null;
  IOSHwdecRecovery? _hwdecRecovery;
  AppLifecycleListener? _hwdecLifecycleListener;

  late final progressType = Pref.btmProgressBehavior;
  late final enableQuickDouble = Pref.enableQuickDouble;
  late final fullScreenGestureReverse = Pref.fullScreenGestureReverse;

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
    tmpSubtitlePaddingB = null;
    subtitlePaddingB = padding.bottom.round().clamp(0, 200);
    updateSubtitleStyle();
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

  static Future<void>? seekToIfExists(Duration position) {
    return _instance?.seekTo(position);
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

  @visibleForTesting
  void onOrientationChanged(OrientationParams param) {
    _orientation = param.orientation;
    if (Platform.isIOS && !visible) return;
    if (controlsLock.value) return;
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
    final horizontalScreen = this.horizontalScreen;
    // 内屏不认方向锁，写了只会让合上后的外屏先按它转，所以保持放开
    if (horizontalScreen && !isFullScreen && IOSFoldableHelper.isInnerDisplay) {
      fullMode();
      return;
    }
    switch (orientation) {
      case .portraitUp:
        if (!horizontalScreen && !_isVertical && isFullScreen) {
          if (!isManualFS) {
            triggerFullScreen(status: false, orientation: orientation);
          }
        } else {
          portraitUpMode();
        }
      case .portraitDown:
        // iPhone 不支持倒置（Info.plist），锁成倒置和支持的方向没有交集
        if (!horizontalScreen || IOSFoldableHelper.isIPhone) return;
        portraitDownMode();
      case .landscapeLeft:
        if (!horizontalScreen && !isFullScreen) {
          _autoEnterFullScreen(orientation);
        } else {
          landscapeLeftMode();
        }
      case .landscapeRight:
        if (!horizontalScreen && !isFullScreen) {
          _autoEnterFullScreen(orientation);
        } else {
          landscapeRightMode();
        }
    }
  }

  /// 上次由朝向事件自动进全屏的时间
  DateTime? _autoFullScreenAt;

  Future<void> _autoEnterFullScreen(DeviceOrientation orientation) async {
    // 刚开合时朝向值变了，不是用户转了手机：合上后只回到竖屏
    if (IOSFoldableHelper.isFoldSettling) return;
    // 被别的页面盖住时，全屏会把眼前的页面转成横屏。current 只跟着页面走，
    // 视频页上开着对话框、底部弹窗时照常
    if (!_isVideoPage(Get.routing.current)) return;
    _autoFullScreenAt = DateTime.now();
    await triggerFullScreen(orientation: orientation, isManualFS: false);
    // 进全屏的途中开合了，那时 [cancelAutoFullScreen] 还没有全屏可退
    if (IOSFoldableHelper.isFoldSettling) cancelAutoFullScreen();
  }

  /// 开合时朝向值可能比窗口尺寸先变，被当成转了手机。[IOSFoldableHelper]
  /// 发现开合后，用它退出刚自动进的全屏。返回是否退出了
  bool cancelAutoFullScreen() {
    final at = _autoFullScreenAt;
    if (at == null ||
        isManualFS ||
        !isFullScreen.value ||
        DateTime.now().difference(at) >= IOSFoldableHelper.foldSettleDuration) {
      return false;
    }
    _autoFullScreenAt = null;
    // 传入方向，全屏方向为【不改变当前方向】时也会恢复方向
    triggerFullScreen(status: false, orientation: .portraitUp);
    return true;
  }

  // 添加一个私有构造函数
  PlPlayerController._() {
    if (PlatformUtils.isMobile && !DeviceUtils.isChromeOS) {
      _orientationListener = NativeDeviceOrientationPlatform.instance
          .onOrientationChanged(
            checkIsAutoRotate: checkIsAutoRotate,
            angleDegrees: Platform.isAndroid ? Pref.angleDegrees : null,
          )
          .listen(onOrientationChanged);
    }

    if (!Accounts.heartbeat.isLogin || Pref.historyPause) {
      enableHeart = false;
    }

    if (Platform.isAndroid && autoPiP) {
      if (DeviceUtils.sdkInt < 31) {
        final func = Runnable.implement($Runnable(run: _onUserLeaveHint));
        AndroidHelper$ToDart.onUserLeaveHint = func;
        func.release();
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

  // 获取实例 传参
  static PlPlayerController getInstance({bool isLive = false}) {
    // 如果实例尚未创建，则创建一个新实例
    return (_instance ??= PlPlayerController._())
      ..isLive = isLive
      .._playerCount += 1;
  }

  bool _processing = false;
  bool get processing => _processing;
  @visibleForTesting
  bool get debugAutoPlay => _autoPlay;

  /// 每次 [setDataSource] 加一。较早的调用被较新的取代后（例如快速切换视频），
  /// 不再去改播放器状态，以免旧视频盖掉新视频。
  int _sourceGen = 0;

  // offline
  bool get isFileSource => dataSource is FileSource;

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
    int? rotate,
    SystemPlayerSource? systemSource,
    MpvPlanner? mpvPlan,
    SourceRenewer? onSourceExpired,
  }) async {
    final gen = ++_sourceGen;
    bool isStale() => gen != _sourceGen;
    _setPendingStart(null);
    try {
      _processing = true;
      this.isLive = isLive;
      _videoType = videoType ?? VideoType.ugc;
      this.width = width;
      this.height = height;
      this.dataSource = dataSource;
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
      if (_enginePlaying) {
        await pause(notify: false);
      }

      if (_playerCount == 0 || isStale()) {
        return;
      }
      _lastVolume = volume;
      _lastRotate = rotate;
      _onInit = onInit;
      _mpvPlanner = mpvPlan;
      _onSourceExpired = onSourceExpired;
      _startPosition = seekTo ?? Duration.zero;
      // 配置Player 音轨、字幕等等
      if (systemSource == null ||
          !await _openSystemPlayer(systemSource, seekTo, gen)) {
        // A newer call shares the system player: closing it here would end
        // the newer video's load.
        if (isStale()) return;
        final failure = systemSource == null ? null : _systemFailureNote;
        // mpv could not open an expired URL either.
        if (failure != null) {
          if (_renewSource(resume: autoplay) case final renewing?) {
            final start = await renewing;
            if (start == null || isStale()) return;
            _autoPlay = start.play;
            seekTo = start.position;
          }
        }
        // A system player that tried this video may have read its stream,
        // so it closes after the plan; an earlier video's closes now.
        final tried = systemSource == null ? null : _systemPlayer;
        if (tried == null) await _closeSystemPlayer();
        // The plan may read the stream first. Meanwhile mpv must not keep
        // the previous video, which a play command would resume under this
        // video's ids.
        if (_videoPlayerController case final mpv?
            when _mpvPlanner != null && mpv.state.playlist.medias.isNotEmpty) {
          await mpv.stop();
          if (isStale()) return;
        }
        final plan = await _planMpv(tried);
        if (isStale()) return;
        await _closeSystemPlayer();
        await _createVideoController(
          dataSource,
          seekTo,
          volume,
          rotate,
          isStale: isStale,
          plan: plan,
          note: failure,
          noteTime: const Duration(seconds: 5),
        );
      }

      if (_playerCount == 0) {
        _removeListeners();
        _closeSystemPlayer();
        _videoPlayerController?.dispose();
        _videoPlayerController = null;
        _videoController = null;
        return;
      }
      if (isStale()) return;

      updateDuration(
        duration ??
            (usingSystemPlayer.value
                ? Duration.zero
                : _videoPlayerController!.state.duration),
      );
      position.value = buffered.value = seekTo?.inSeconds ?? 0;

      dataStatus.value = .loaded;

      if (autoFullScreenFlag && autoEnterFullScreen) {
        triggerFullScreen(status: true);
      }

      await _initializePlayer();
      if (isStale()) return;
      onInit?.call();
    } catch (err, stackTrace) {
      if (isStale()) return;
      dataStatus.value = DataStatus.error;
      if (kDebugMode) {
        debugPrint(stackTrace.toString());
        debugPrint('plPlayer err:  $err');
      }
    } finally {
      if (!isStale()) _processing = false;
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

  /// Super resolution is mpv's (shaders), and an HDR video stays on the
  /// system player, as mpv cannot show it right.
  bool get superResolutionUnsupported =>
      usingSystemPlayer.value && _systemSource?.isHdr != false;

  Future<void> setShader([SuperResolutionType? type, NativePlayer? pp]) async {
    // Picked while AVPlayer plays, which has no shaders: SDR looks the same
    // on mpv, so it moves there.
    if (type != null &&
        type != .disable &&
        pp == null &&
        usingSystemPlayer.value) {
      final mpv = _videoPlayerController;
      if (superResolutionUnsupported || mpv == null) {
        SmartDialog.showToast('系统播放器不支持超分辨率');
        return;
      }
      // The idle mpv keeps the shaders for the file it opens next.
      await setShader(type, mpv);
      if (_canSwitchToMpv) {
        await _continueWithMpv(
          resume: playerStatus.isPlaying,
          note: '超分辨率改用内置播放器',
        );
      }
      return;
    }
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

    // >100% 的音量走 af 增益+限幅，避免直接放大 mpv volume 导致削波
    await setVolumeCapped(player, _mpvVolume);

    assert(_videoController == null);

    _videoController = await VideoController.create(
      player,
      configuration: VideoControllerConfiguration(
        enableHardwareAcceleration: hwdec != null,
        androidAttachSurfaceAfterVideoParameters: false,
        hwdec: hwdec,
      ),
    );

    if (Platform.isAndroid) {
      // Avoid sizing the surface using mpv's idle window between media loads.
      player.setProperty('force-window', 'no');
    }

    player.setMediaHeader(userAgent: BrowserUa.pc, referer: HttpString.baseUrl);

    _startListeners(player);

    return player;
  }

  Future<Player?>? _creatingPlayer;

  /// Creates the mpv player on first use. Returns null if the page went away.
  /// Concurrent callers share one creation, otherwise each would create its own
  /// mpv player and the view could show the texture of one while another plays.
  Future<Player?> _ensurePlayer() {
    if (_videoPlayerController case final player?) {
      return Future.value(player);
    }
    return _creatingPlayer ??= _createPlayer().whenComplete(
      () => _creatingPlayer = null,
    );
  }

  Future<Player?> _createPlayer() async {
    Player? player = _videoPlayerController;
    if (player == null) {
      player = await _initPlayer();
      if (_playerCount == 0) {
        _removeListeners();
        player.dispose();
        _videoController = null;
        return null;
      }
      _videoPlayerController = player;
      if (isAnim && superResolutionType.value != .disable) {
        await setShader();
      }
    }
    return player;
  }

  static const systemPlayerHeaders = {
    'User-Agent': BrowserUa.pc,
    'Referer': HttpString.baseUrl,
  };

  Future<SystemPlayer?>? _creatingSystemPlayer;

  /// Creates the system player session on first use. Returns null if the page
  /// went away. Concurrent callers share one creation, like [_ensurePlayer]:
  /// otherwise each would create a native session, and the one that loses
  /// would never be disposed.
  Future<SystemPlayer?> _ensureSystemPlayer() {
    if (_systemPlayer case final player?) {
      return Future.value(player);
    }
    return _creatingSystemPlayer ??= _createSystemPlayer().whenComplete(
      () => _creatingSystemPlayer = null,
    );
  }

  Future<SystemPlayer?> _createSystemPlayer() async {
    final player = await SystemPlayer.create();
    if (_playerCount == 0) {
      player.dispose();
      return null;
    }
    _systemPlayer = player;
    _startSystemListeners(player);
    return player;
  }

  /// The [setDataSource] call whose source the system player last loaded.
  /// Its error events belong to an older video until the newest call's load
  /// has answered.
  int? _systemLoadedGen;

  /// The [setDataSource] call whose source mpv last opened. mpv remembers an
  /// older video after it stops, e.g. while the system player loads.
  int? _mpvOpenedGen;

  /// When the system player last stopped by itself (not through [pause]).
  /// An error right after that is what stopped it.
  DateTime? _systemStoppedAt;

  /// The system player was playing until something other than [pause] stopped
  /// it a moment ago. iOS pauses it itself when a call or Siri interrupts,
  /// and that may be known here before the interruption is.
  bool get justStoppedBySystem {
    final stoppedAt = _systemStoppedAt;
    return usingSystemPlayer.value &&
        // Not played to the end.
        playerStatus.isPaused &&
        stoppedAt != null &&
        DateTime.now().difference(stoppedAt) < const Duration(seconds: 2);
  }

  /// Why [_openSystemPlayer] could not open its source, if the user should
  /// know. Shown when mpv takes over, together with what mpv then plays
  /// differently ([MpvPlan.toast]).
  String? _systemFailureNote;

  /// Plays [source] with the iOS system player. Returns false (and leaves the
  /// system player closed) if it could not be opened, so mpv takes over.
  /// Once [setDataSource] call [gen] is superseded, it returns false without
  /// touching the system player, which the newer call now uses.
  Future<bool> _openSystemPlayer(
    SystemPlayerSource source,
    Duration? seekTo,
    int gen,
  ) async {
    bool isStale() => gen != _sourceGen;
    _systemFailureNote = null;
    isBuffering.value = false;
    _heartDuration = 0;
    danmakuController?.clear();
    // mpv stays created (other code expects a media_kit player) but stops.
    final mpv = await _ensurePlayer();
    if (mpv == null) return true;
    if (isStale()) return false;
    if (mpv.state.playlist.medias.isNotEmpty) await mpv.stop();
    if (isStale()) return false;

    final player = await _ensureSystemPlayer();
    if (player == null) return true;
    if (isStale()) return false;
    _systemSource = source;
    final error = await player.load(
      source,
      headers: systemPlayerHeaders,
      start: seekTo,
      bufferSec: Pref.bufferSec,
    );
    if (isStale()) return false;
    if (error != null) {
      if (kDebugMode) debugPrint('system player failed: $error');
      // Cancelled, known not to play, or the page closed meanwhile: mpv
      // takes over without a message.
      if (error == SystemPlayer.cancelled ||
          error == SystemPlayer.unsupported ||
          _playerCount == 0) {
        return false;
      }
      _systemFailureNote = '系统播放器无法播放，已改用内置播放器\n$error';
      return false;
    }
    _systemLoadedGen = gen;
    _systemStoppedAt = null;
    applyPlayerVolume();
    usingSystemPlayer.value = true;
    return true;
  }

  /// The system player's current frame, decoded for the screenshot dialog.
  Future<ui.Image?> _systemScreenshot() async {
    final png = await _systemPlayer?.screenshot();
    if (png == null) return null;
    final codec = await ui.instantiateImageCodec(png);
    final frame = await codec.getNextFrame();
    codec.dispose();
    return frame.image;
  }

  Future<void> _closeSystemPlayer() async {
    final player = _systemPlayer;
    if (player == null) return;
    // Its PiP window belongs to this player; mpv arms its own if needed.
    if (Platform.isIOS) IOSPipHelper.dispose();
    usingSystemPlayer.value = false;
    _systemSource = null;
    _systemSubscriptions?.forEach((e) => e.cancel());
    _systemSubscriptions = null;
    _systemPlayer = null;
    await player.dispose();
  }

  /// The system player plays the newest source, so mpv can take over from it.
  /// While a newer source loads, or the page gets new URLs for this one, the
  /// system player still has the item to be replaced.
  bool get _canSwitchToMpv =>
      usingSystemPlayer.value &&
      _playerCount != 0 &&
      _systemLoadedGen == _sourceGen &&
      _movingToMpvGen != _sourceGen &&
      _pendingStart == null;

  /// The [setDataSource] call whose video [_continueWithMpv] is moving to
  /// mpv. The system player still plays while mpv's playback is planned, and
  /// another error or menu pick meanwhile must not start a second move.
  int? _movingToMpvGen;

  /// Set while the page gets new URLs, until it opens the video with them.
  SourceStart? _pendingStart;

  void _setPendingStart(SourceStart? start) {
    _pendingStart?.cancelled = true;
    _pendingStart = start;
  }

  bool get _isHeld => _pendingStart?.held ?? false;

  /// [playerStatus] once the engine has stopped. It stops while the page gets
  /// new URLs because it cannot play on; the video still opens playing.
  PlayerStatus get _stoppedStatus =>
      _pendingStart?.play == true ? .playing : .paused;

  /// The page is about to open a video, but has to get new URLs for it first.
  /// Until then the player still has an older video, maybe another page's:
  /// that must not play or finish loading, and [play], [pause] and [seekTo]
  /// are about the new one. The page then opens it as the result says, or
  /// calls [releaseSource].
  SourceStart holdSource({
    required bool play,
    Duration? position,
    Duration? duration,
  }) {
    _sourceGen++;
    _processing = false;
    if (_enginePlaying) _pauseEngine();
    final start = SourceStart(play: play, position: position, held: true);
    _setPendingStart(start);
    playerStatus = play ? .playing : .paused;
    dataStatus.value = .loading;
    _startPosition = position ?? Duration.zero;
    this.position.value = _startPosition.inSeconds;
    if (duration != null) updateDuration(duration);
    return start;
  }

  /// The page does not open the video of [holdSource] after all.
  void releaseSource(SourceStart start) {
    if (!start.held || start != _pendingStart) return;
    _setPendingStart(null);
    playerStatus = .paused;
    dataStatus.value = .loaded;
  }

  /// [_pendingStart] says anew whether the video will play. The engine may have
  /// stopped or have another video, so it does not tell.
  void _onPendingStatus() {
    final status = playerStatus = _stoppedStatus;
    status.isPlaying ? _stopWakeLockTimer() : _startWakeLockTimer();
    _updatePlaybackState();
    for (final element in _statusListeners.toList()) {
      element(status);
    }
  }

  /// Has the page open the video again with new URLs if the current ones have
  /// expired: opening those again fails, with either player. Null if they have
  /// not. Completes with null once the page has done so or something newer
  /// replaces the video, or with how to go on without new URLs.
  Future<SourceStart?>? _renewSource({required bool resume}) {
    if (_playerCount == 0) return null;
    assert(_pendingStart == null);
    final start = SourceStart(play: resume, position: resumePosition);
    final renewing = _onSourceExpired?.call(start);
    if (renewing == null) return null;
    _setPendingStart(start);
    // Stopped by the failure, not by the user.
    if (resume) _onPendingStatus();
    final status = dataStatus.value;
    dataStatus.value = .loading;
    return renewing
        .catchError((Object e) {
          if (kDebugMode) debugPrint('new URLs failed: $e');
          return false;
        })
        .then((renewed) {
          if (start == _pendingStart) _pendingStart = null;
          if (renewed || start.cancelled) return null;
          dataStatus.value = status;
          return start;
        });
  }

  /// Asks [setDataSource]'s `mpvPlan` how mpv plays the current video. [system]
  /// is the system player while it still has this video (loaded, or failed
  /// to), as it may have read the stream already.
  Future<MpvPlan?> _planMpv(SystemPlayer? system) async {
    final planner = _mpvPlanner;
    if (planner == null || _playerCount == 0) return null;
    try {
      return await planner(system?.info);
    } catch (e) {
      if (kDebugMode) debugPrint('mpv plan failed: $e');
      return null;
    }
  }

  /// Closes the system player and continues the current video with mpv where
  /// it is, playing if [resume]. [note] is shown once the system player is
  /// closed. Callers check [_canSwitchToMpv] first.
  Future<void> _continueWithMpv({
    required bool resume,
    required String note,
    Duration? noteTime,
  }) async {
    final gen = _sourceGen;
    // A newer source took over meanwhile: it sets up the players itself.
    bool isStale() => gen != _sourceGen || _playerCount == 0;
    // Planned before the system player closes, as it knows the stream.
    _movingToMpvGen = gen;
    final plan = await _planMpv(_systemPlayer);
    if (_movingToMpvGen == gen) _movingToMpvGen = null;
    if (isStale()) return;
    final position = _startPosition = resumePosition;
    await _closeSystemPlayer();
    if (isStale()) return;
    await _createVideoController(
      dataSource,
      position,
      _lastVolume,
      _lastRotate,
      isStale: isStale,
      plan: plan,
      note: note,
      noteTime: noteTime,
    );
    if (isStale()) return;
    await _initializePlayer(autoPlay: resume);
    if (isStale()) return;
    // mpv may have kept the speed from an earlier video, so the danmaku may
    // still move at the system player's speed.
    _updateDanmakuSpeed(_engineRate);
    // mpv had no file while the system player played, so it has no subtitle.
    _onInit?.call();
  }

  static final _urlInError = RegExp(r'https?://\S+');

  /// mpv 报错的那条地址是不是走了用户的自定义 CDN 节点。报错里没有地址时
  /// （例如 tcp 读取失败）看当前的视频和音频地址。
  bool _failedOnCustomCdn(String event) {
    if (VideoUtils.activeCustomHost == null) return false;
    if (_urlInError.firstMatch(event)?.group(0) case final url?) {
      return VideoUtils.usesCustomCDN(url);
    }
    final source = dataSource;
    if (source is FileSource) return false;
    final audio = source.audioSource;
    return VideoUtils.usesCustomCDN(source.videoSource) ||
        (audio != null && VideoUtils.usesCustomCDN(audio));
  }

  /// The system player failed mid-playback: continue with mpv where it
  /// stopped. [resume]: play even if it was not playing.
  Future<void> _fallbackToMpv(String error, {bool resume = false}) async {
    // While a newer source loads, errors come from the item it replaces; the
    // load itself reports a failure of the new one.
    if (!_canSwitchToMpv) return;
    if (kDebugMode) debugPrint('system player error: $error');
    // Keep playing only if it was playing, or the error just stopped it.
    final stoppedAt = _systemStoppedAt;
    resume =
        resume ||
        playerStatus.isPlaying ||
        (stoppedAt != null &&
            DateTime.now().difference(stoppedAt) < const Duration(seconds: 1));
    if (_renewSource(resume: resume) case final renewing?) {
      final start = await renewing;
      if (start == null || !_canSwitchToMpv) return;
      resume = start.play;
    }
    await _continueWithMpv(
      resume: resume,
      note: '系统播放器出错，已改用内置播放器\n$error',
      noteTime: const Duration(seconds: 5),
    );
  }

  void _onSystemPlayingChanged(bool playing) {
    // [pause] sets [playerStatus] before this event arrives, so a stop seen
    // while still "playing" came from the player itself (an error, or AVKit's
    // own controls in PiP).
    _systemStoppedAt = !playing && playerStatus.isPlaying
        ? DateTime.now()
        : null;
    _onPlayingChanged(playing);
  }

  void _startSystemListeners(SystemPlayer player) {
    _systemSubscriptions = [
      player.playing.listen(_onSystemPlayingChanged),
      player.completed.listen((_) => _onCompleted()),
      player.position.listen(_onPosition),
      player.duration.listen(_onDuration),
      player.buffered.listen(_onBuffered),
      player.buffering.listen(_onBuffering),
      player.error.listen(_fallbackToMpv),
      player.fastForward.listen(_onSystemFastForward),
    ];
  }

  /// Plays [source] with [player] as if [setDataSource] had loaded it.
  @visibleForTesting
  void debugUseSystemPlayer(
    SystemPlayer player,
    SystemPlayerSource source, {
    MpvPlanner? mpvPlan,
    SourceRenewer? onSourceExpired,
  }) {
    dataSource = NetworkSource(
      videoSource: source.video.url,
      audioSource: source.audio?.url,
    );
    _systemSubscriptions?.forEach((e) => e.cancel());
    _systemPlayer = player;
    _systemSource = source;
    _systemLoadedGen = _sourceGen;
    _mpvPlanner = mpvPlan;
    _onSourceExpired = onSourceExpired;
    usingSystemPlayer.value = true;
    _startSystemListeners(player);
  }

  late final buffer = Pref.initBuffer(_playbackSpeed.value);
  late final liveBuffer = Pref.initLiveBuffer();

  // 配置播放器
  /// [plan] (iOS) may replace [dataSource] and adds per-file options. [note]
  /// is shown together with the plan's toast, for [noteTime] if given.
  Future<void> _createVideoController(
    DataSource dataSource,
    Duration? seekTo,
    Volume? volume,
    int? rotate, {
    bool Function()? isStale,
    MpvPlan? plan,
    String? note,
    Duration? noteTime,
  }) async {
    isBuffering.value = false;
    _heartDuration = 0;
    danmakuController?.clear();

    final player = await _ensurePlayer();
    if (player == null || (isStale?.call() ?? false)) return;

    final toast = [?note, ?plan?.toast].join('\n');
    if (toast.isNotEmpty) {
      SmartDialog.showToast(
        toast,
        displayTime:
            noteTime ??
            (plan?.toast == null ? null : const Duration(seconds: 4)),
      );
    }
    if (plan != null) {
      plan.onUse?.call();
      if (plan.dataSource case final source?) {
        dataSource = this.dataSource = source;
      }
    }

    final Map<String, String> extras = {
      if (dataSource is FileSource)
        'cache': 'no'
      else if (isLive)
        ...liveBuffer
      else
        ...buffer,
      'video-rotate': ?rotate?.toString(),
      ...?plan?.extras,
    };

    String video = dataSource.videoSource;
    if (dataSource.audioSource case final audio? when (audio.isNotEmpty)) {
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
      audioFilterExtras(volume, map: extras);
    }

    assert(!isLive || seekTo == null);
    _mpvOpenedGen = _sourceGen;
    await player.open(
      Media(
        video,
        start: seekTo,
        extras: extras.isEmpty ? null : extras,
      ),
      play: false,
    );
  }

  /// While a video loads, it opens by itself. Refreshing would open the
  /// previous one again, or cancel the load of the system player.
  bool get _isOpening =>
      _processing || _movingToMpvGen == _sourceGen || _pendingStart != null;

  Future<void>? refreshPlayer() {
    if (_isOpening || dataSource is FileSource) return null;
    if (_renewSource(resume: true) case final renewing?) {
      return _reopenUnless(renewing);
    }
    return _reopen();
  }

  /// Opens the video again with the old URLs if the page got no new ones.
  Future<void> _reopenUnless(Future<SourceStart?> renewing) async {
    final start = await renewing;
    if (start == null || _isOpening || _playerCount == 0) return;
    await _reopen(start);
  }

  Future<void>? _reopen([SourceStart? start]) {
    final play = start?.play ?? true;
    // Opening it sets the engine to zero, where it stays if that fails.
    _startPosition = start?.position ?? resumePosition;
    if (usingSystemPlayer.value) {
      return _refreshSystemPlayer(_systemPlayer!, play: play);
    }
    if (_videoPlayerController case final ctr?
        when _mpvOpenedGen == _sourceGen && ctr.current.isNotEmpty) {
      var media = ctr.current.last;
      if (!isLive) media = media.copyWith(start: _startPosition);
      return ctr.open(media, play: play);
    }
    return null;
  }

  Future<void> _refreshSystemPlayer(
    SystemPlayer player, {
    required bool play,
  }) async {
    final gen = _sourceGen;
    final error = await player.load(
      _systemSource!,
      headers: systemPlayerHeaders,
      start: _startPosition,
      bufferSec: Pref.bufferSec,
    );
    // Another video or mpv took over, or another refresh cancelled this one.
    if (gen != _sourceGen ||
        gen == _movingToMpvGen ||
        player != _systemPlayer ||
        error == SystemPlayer.cancelled) {
      return;
    }
    if (error != null) {
      await _fallbackToMpv(error, resume: play);
    } else if (play) {
      await player.play();
    }
  }

  // 开始播放
  Future<void> _initializePlayer({bool? autoPlay}) async {
    if (_instance == null) return;
    // 设置倍速
    if (_videoPlayerController != null || usingSystemPlayer.value) {
      // The speed the user chose; the system player gets it capped.
      final speed = isLive ? 1.0 : _playbackSpeed.value;
      if (_engineRate != _clampSpeed(speed)) {
        await setPlaybackSpeed(speed);
      }
    }
    _initVideoFit();

    // 自动播放
    if (autoPlay ?? _autoPlay) {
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
    WakelockPlus.disable();
    _updatePlaybackState(debugLabel: 'onVideoPaused');
  }

  void _updatePlaybackState({Duration? position, String? debugLabel}) {
    videoPlayerServiceHandler?.onUpdateState(
      playerStatus,
      isBuffering.value,
      isLive,
      position: position ?? currentPosition,
      speed: playbackSpeed,
      debugLabel: debugLabel,
    );
    _updateIOSPip(position);
  }

  /// 播放事件监听
  void _startHwdecRecovery(NativePlayer player) {
    final hwdec = this.hwdec;
    if (!Platform.isIOS || hwdec == null) return;
    final recovery = _hwdecRecovery = IOSHwdecRecovery(
      getCurrent: () => player.getProperty('hwdec-current'),
      isPlaying: () => player.state.playing,
      reinit: () {
        if (kDebugMode) debugPrint('restoring hwdec after background');
        // Changing the option reinitializes the decoder, which clears mpv's
        // record of the failed hwdec. Setting the same value may not count.
        player
          ..setProperty('hwdec', 'no')
          ..setProperty('hwdec', hwdec);
      },
    );
    _hwdecLifecycleListener = AppLifecycleListener(
      onStateChange: recovery.onLifecycleChanged,
    );
  }

  void _stopHwdecRecovery() {
    _hwdecLifecycleListener?.dispose();
    _hwdecLifecycleListener = null;
    _hwdecRecovery?.dispose();
    _hwdecRecovery = null;
  }

  void _startListeners(NativePlayer player) {
    assert(_subscriptions == null);
    _startHwdecRecovery(player);
    final stream = player.stream;
    _subscriptions = [
      stream.playing.listen(_onPlayingChanged),
      stream.completed.listen((bool completed) {
        if (completed) onMpvCompleted();
      }),
      stream.position.listen(_onPosition),
      stream.duration.listen(_onDuration),
      stream.buffer.listen(_onBuffered),
      stream.buffering.listen(_onBuffering),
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
      stream.error.listen((String event) {
        if (dataSource is FileSource &&
            event.startsWith("Failed to open file")) {
          // iOS 上可以在「文件」App 里删掉缓存。画面文件没了就说明原因，
          // 少了别的文件（例如声音）仍能播放，不提示
          if (!File(dataSource.videoSource).existsSync()) {
            SmartDialog.showToast('缓存的视频文件不存在，可能已被删除');
          }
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
        if (event.startsWith("Failed to open https://") ||
            event.startsWith("Can not open external file https://") ||
            //tcp: ffurl_read returned 0xdfb9b0bb
            //tcp: ffurl_read returned 0xffffff99
            event.startsWith('tcp: ffurl_read returned ')) {
          EasyThrottle.throttle(
            'controllerStream.error.listen',
            const Duration(milliseconds: 10000),
            () => Timer(const Duration(milliseconds: 3000), () {
              // if (kDebugMode) {
              //   debugPrint("isBuffering.value: ${isBuffering.value}");
              // }
              // if (kDebugMode) {
              //   debugPrint("_buffered.value: ${_buffered.value}");
              // }
              if (isBuffering.value && buffered.value == 0) {
                if (_isOpening) return;
                // 过期的地址重试也打不开，也不是节点的问题
                if (_renewSource(resume: playerStatus.isPlaying)
                    case final renewing?) {
                  _reopenUnless(renewing);
                  return;
                }
                // 只有出错的地址确实走了自定义节点时才提示是节点的问题
                final customHost = _failedOnCustomCdn(event)
                    ? VideoUtils.activeCustomHost
                    : null;
                SmartDialog.showToast(
                  customHost == null
                      ? '视频链接打开失败，重试中'
                      : '视频链接打开失败，重试中\n当前自定义CDN节点：$customHost，持续失败可尝试更换或清除',
                  displayTime: customHost == null
                      ? const Duration(milliseconds: 500)
                      : const Duration(milliseconds: 3000),
                );
                refreshPlayer();
              }
            }),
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
          if (!kDebugMode) {
            Utils.reportError('$event\n${player.state.playlist}');
          }
          // SmartDialog.showToast('视频加载错误, $event');
        }
      }),
    ];
  }

  // Shared by the mpv and system player listeners.
  void _onPlayingChanged(bool playing) {
    if (_isHeld) return;
    if (playing) {
      _hwdecRecovery?.onPlaying();
      playerStatus = .playing;
      _stopWakeLockTimer();
      _updatePlaybackState();
      WakelockPlus.enable();

      if (_isAutoEnterPip) {
        if (_isCurrVideoPage) {
          enterPip(autoEnter: true);
        } else {
          _disableAutoEnterPip();
        }
      }
    } else {
      playerStatus = _stoppedStatus;
      _startWakeLockTimer();
      _disableAutoEnterPip();
      _updateIOSPip();
    }

    final status = playerStatus;
    // A listener may remove itself while called.
    for (final element in _statusListeners.toList()) {
      element(status);
    }

    final seconds = currentPosition.inSeconds;
    if (seconds != 0) {
      makeHeartBeat(seconds, type: .status);
    }
  }

  /// mpv 读不到后面的数据时也会当成播完了，例如地址过期后拖动进度
  @visibleForTesting
  void onMpvCompleted() {
    final left = durationInMilliseconds - positionInMilliseconds;
    if (left > 5000) {
      // 正在重新打开，或等着新地址，不能跳到下一集
      if (_isOpening) return;
      if (_renewSource(resume: true) case final renewing?) {
        _reopenUnless(renewing);
        return;
      }
    }
    _onCompleted();
  }

  void _onCompleted() {
    if (_isHeld) return;
    playerStatus = .completed;
    _startWakeLockTimer();

    for (final element in _statusListeners.toList()) {
      element(.completed);
    }

    makeHeartBeat(-1, type: .completed);
  }

  void _onPosition(Duration position) {
    if (_isHeld) return;
    if (_pendingStart case final start?
        when playerStatus.isPlaying && !isBuffering.value) {
      // 没等到新地址就自己接着播了，换好后从播到的地方继续。误报播完时 mpv
      // 可能跳到片尾，不算
      final ahead = position - (start.position ?? Duration.zero);
      if (ahead > Duration.zero && ahead < const Duration(seconds: 2)) {
        start.position = position;
      }
    }
    final posInSeconds = position.inSeconds;

    if (posInSeconds != this.position.value) {
      if (posInSeconds == 0 && playerStatus.isPlaying) {
        _updatePlaybackState(position: position);
      }

      this.position.value = posInSeconds;

      makeHeartBeat(posInSeconds);
    }

    // A listener may remove itself while called (e.g. the segment preview in
    // the post panel), which a live iteration would not allow.
    for (final element in _positionListeners.toList()) {
      element(position);
    }
    _positionStream.add(position);
    if (_systemCues != null) _updateSystemSubtitle();
  }

  void _onDuration(Duration duration) {
    if (_isHeld) return;
    updateDuration(duration);
    _updateIOSPip();
  }

  void _onBuffered(Duration buffer) {
    buffered.value = buffer.inSeconds;
    _bufferStream.add(buffer);
  }

  void _onBuffering(bool buffering) {
    isBuffering.value = buffering;
    if (!playerStatus.isCompleted) {
      // Paused while buffering: "not buffering" comes right after the pause,
      // and must not keep the timer from letting the screen turn off.
      if (playerStatus.isPlaying) _stopWakeLockTimer();
      _updatePlaybackState();
    }
    _updateStallTimer();
  }

  @visibleForTesting
  static const stallCheckInterval = Duration(seconds: 10);
  Timer? _stallTimer;

  /// 一直在缓冲时，隔一会儿看看地址是不是过期了：拖动、暂停很久后继续都要重新
  /// 请求，被拒绝时播放器不一定报错，只是一直转圈
  void _updateStallTimer() {
    if (!isBuffering.value || _onSourceExpired == null) {
      _stallTimer?.cancel();
      _stallTimer = null;
      return;
    }
    _stallTimer ??= Timer.periodic(stallCheckInterval, (_) {
      if (!isBuffering.value) {
        _updateStallTimer();
      } else if (!_isOpening) {
        _renewStalledSource();
      }
    });
  }

  Future<void> _renewStalledSource() async {
    final start = await _renewSource(resume: playerStatus.isPlaying);
    // 没换到就继续等。但等的时候 mpv 可能当成播完了，见 [onMpvCompleted]
    if (start != null &&
        !_isOpening &&
        (_videoPlayerController?.state.completed ?? false)) {
      await _reopen(start);
    }
  }

  /// 移除事件监听
  void _removeListeners() {
    _stopHwdecRecovery();
    _subscriptions?.forEach((e) => e.cancel());
    _subscriptions?.clear();
    _subscriptions = null;
  }

  /// 跳转至指定位置
  Future<void> seekTo(Duration position) async {
    if (_playerCount == 0) return;

    _heartDuration = position.inSeconds;
    _startPosition = position;
    _pendingStart?.position = position;

    danmakuController?.clear();
    if (_isHeld) {
      this.position.value = position.inSeconds;
      return;
    }
    try {
      if (usingSystemPlayer.value) {
        await _systemPlayer!.seek(position);
        if (_systemCues != null) _updateSystemSubtitle();
      } else {
        await _videoPlayerController?.seek(position);
      }
      _updateIOSPip(position);
    } catch (e) {
      if (kDebugMode) debugPrint('seek failed: $e');
    }
  }

  /// AVPlayer plays every ready item at up to 2x, and faster only when the
  /// item reports canPlayFastForward. Downloads do; online videos, HLS
  /// playlists without an I-frame playlist, never do. Faster than 2x AVPlayer
  /// fakes their playback by pausing, seeking and playing, so it shows
  /// "loading" all the time. Buffering settings cannot change that.
  static const systemPlayerMaxSpeed = 2.0;

  /// The fastest the system player plays an item that reports
  /// canPlayFastForward. That does not promise smooth playback: AVPlayer may
  /// fall back to showing keyframes only, the more likely the faster it plays
  /// 4K HDR or Dolby Vision. Raise it once that is tried on devices.
  static const systemPlayerFastForwardMaxSpeed = 3.0;

  /// The fastest the system player plays its current item; null while mpv
  /// plays.
  double? get _systemMaxSpeed => !usingSystemPlayer.value
      ? null
      : _systemPlayer?.canPlayFastForward == true
      ? systemPlayerFastForwardMaxSpeed
      : systemPlayerMaxSpeed;

  double _clampSpeed(double speed) => min(speed, _systemMaxSpeed ?? speed);

  /// 倍速菜单里可选的倍速
  /// SDR keeps the faster speeds: picking one moves it to mpv (see
  /// [setPlaybackSpeed]).
  List<double> get speedOptions => switch (_systemMaxSpeed) {
    final limit? when _systemSource?.isHdr != false =>
      speedList.where((e) => e <= limit).toList(),
    _ => speedList,
  };

  /// The system player found out whether it can play the item faster than
  /// 2x (it can tell once the item is ready): play the chosen speed again
  /// under the new cap.
  void _onSystemFastForward(bool _) {
    if (!usingSystemPlayer.value) return;
    // What shows the speed reads the cap, which is not observable itself.
    _playbackSpeed.refresh();
    // Releasing it goes back to the chosen speed under the new cap.
    if (longPressStatus.value) return;
    final speed = _playbackSpeed.value;
    if (_engineRate != _clampSpeed(speed)) setPlaybackSpeed(speed);
  }

  /// 以 [base] 为当前倍速时，长按使用的倍速
  double _longPressSpeedFor(double base) =>
      _clampSpeed(enableAutoLongPressSpeed ? base * 2 : longPressSpeed);

  /// 长按时提示的倍速
  double get longPressDisplaySpeed => _longPressSpeedFor(
    longPressStatus.value ? lastPlaybackSpeed : playbackSpeed,
  );

  /// 设置倍速。保存用户选的 [speed]，交给系统播放器时才压到
  /// 它的上限（[_clampSpeed]），换回 mpv 后仍按原倍速播放。
  /// [fromMenu]: picked in the speed menu. An SDR video the system player
  /// cannot play that fast moves to mpv; HDR stays capped, and so does long
  /// press (each move reloads the video).
  Future<void> setPlaybackSpeed(double speed, {bool fromMenu = false}) async {
    final rate = _clampSpeed(speed);
    if (fromMenu &&
        speed > rate &&
        _systemSource?.isHdr == false &&
        _canSwitchToMpv) {
      // [_initializePlayer] plays it once mpv has the video.
      _playbackSpeed.value = speed;
      return _continueWithMpv(
        resume: playerStatus.isPlaying,
        note: '倍速超过 ${rate}x，已改用内置播放器',
      );
    }
    lastPlaybackSpeed = _playbackSpeed.value;

    if (rate == _engineRate) {
      if (!isLive) _playbackSpeed.value = speed;
      return;
    }

    if (usingSystemPlayer.value) {
      await _systemPlayer!.setRate(rate);
    } else {
      await _videoPlayerController?.setRate(rate);
    }
    if (!isLive) _playbackSpeed.value = speed;
    _updatePlaybackState();
    _updateDanmakuSpeed(rate);
  }

  void _updateDanmakuSpeed(double rate) {
    if (danmakuController != null) {
      try {
        danmakuController?.updateOption(
          danmakuController!.option.copyWith(
            duration: DanmakuOptions.danmakuDuration / rate,
            staticDuration: DanmakuOptions.danmakuStaticDuration / rate,
          ),
        );
      } catch (_) {}
    }
  }

  /// 播放视频
  Future<void> play({bool repeat = false, bool hideControls = true}) async {
    if (_playerCount == 0) return;
    // 播放时自动隐藏控制条
    if (hideControls) controls = false;
    // repeat为true，将从头播放
    if (repeat) {
      await seekTo(Duration.zero);
    }

    final start = _pendingStart?..play = true;
    if (_isHeld) {
      _onPendingStatus();
      return;
    }

    if (usingSystemPlayer.value) {
      await _systemPlayer!.play();
    } else {
      await _videoPlayerController?.play();
    }

    audioSessionHandler?.setActive(true);

    if (start != null && start == _pendingStart) {
      _onPendingStatus();
    } else {
      playerStatus = .playing;
    }
  }

  Future<void>? _pauseEngine() => usingSystemPlayer.value
      ? _systemPlayer!.pause()
      : _videoPlayerController?.pause();

  /// 暂停播放
  Future<void> pause({bool notify = true, bool isInterrupt = false}) async {
    final start = _pendingStart?..play = false;
    if (!_isHeld) {
      await _pauseEngine();
      playerStatus = _stoppedStatus;
    }
    if (start != null && start == _pendingStart) _onPendingStatus();

    // 主动暂停时让出音频焦点
    if (!isInterrupt) {
      audioSessionHandler?.setActive(false);
    }
  }

  bool tripling = false;

  /// 隐藏控制条
  void hideTaskControls() {
    _timer?.cancel();
    _timer = Timer(showControlDuration, () {
      if (!isSeeking.value && !tripling && hoverDx == null) {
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
    hidePreviewIfNeeded();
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
          await setVolumeCapped(_videoPlayerController, volume);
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

  double get _mpvVolume => isMuted
      ? 0
      : PlatformUtils.isMobile
      ? Pref.playerVolume / 100
      : volume.value;

  /// AVPlayer 的音量是线性的，mpv 的是三次方曲线（见 [setVolumeCapped]），换算后
  /// 两种播放器一样响。AVPlayer 最高 100%
  double get _systemVolume =>
      isMuted ? 0 : pow(min(Pref.playerVolume / 100, 1), 3).toDouble();

  /// 按「播放器音量」和是否静音设置两种播放器。mpv 空闲时也设，换回去时才对
  void applyPlayerVolume() {
    setVolumeCapped(_videoPlayerController, _mpvVolume);
    _systemPlayer?.setVolume(_systemVolume);
  }

  void setMuted(bool muted) {
    isMuted = muted;
    applyPlayerVolume();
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
        await setPlaybackSpeed(_longPressSpeedFor(playbackSpeed));
      }
    } else {
      // if (kDebugMode) debugPrint('$playbackSpeed');
      longPressStatus.value = val;
      await setPlaybackSpeed(lastPlaybackSpeed);
    }
  }

  bool get isCompleted =>
      _pendingStart == null &&
      ((usingSystemPlayer.value
              ? playerStatus.isCompleted
              : videoPlayerController!.state.completed) ||
          durationInMilliseconds - positionInMilliseconds <= 50);

  void toggleDanmaku() {
    final newVal = !enableShowDanmakuAdaptive.value;
    enableShowDanmakuAdaptive.value = newVal;
    if (!tempPlayerConf) {
      setting.put(
        isLive
            ? SettingBoxKey.enableShowLiveDanmaku
            : SettingBoxKey.enableShowDanmaku,
        newVal,
      );
    }
  }

  // 双击播放、暂停
  Future<void> onDoubleTapCenter() async {
    if (_pendingStart case final start?) {
      // 播放器可能已经自己停了，按换好地址后播不播来切换
      await (start.play ? pause() : play(hideControls: false));
    } else if (!isLive && isCompleted) {
      await seekTo(Duration.zero);
      await play(hideControls: false);
    } else if (_enginePlaying) {
      await pause();
    } else {
      await play(hideControls: false);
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
    onForwardBackward(currentPosition + duration);
  }

  void onBackward(Duration duration) {
    onForwardBackward(currentPosition - duration);
  }

  void multiBackwardStart([_]) {
    isSeeking.value = true;
    seekPosition.value = max(0, seekPosition.value - fastForBackwardInSeconds);
  }

  void multiBackwardEnd() {
    if (isSeeking.value) {
      isSeeking.value = false;
      onForwardBackward(Duration(seconds: seekPosition.value));
    } else {
      onBackward(fastForBackwardDuration);
    }
  }

  void onForwardBackward(Duration duration) {
    seekTo(
      duration.clamp(
        Duration.zero,
        Duration(milliseconds: durationInMilliseconds),
      ),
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
    isFullScreen.value = val;
    updateSubtitleStyle();
  }

  double screenRatio = 0.0;
  bool isManualFS = true;
  late final FullScreenMode mode = Pref.fullScreenMode;
  // 折叠屏展开/合上时会变化，不能缓存
  bool get horizontalScreen => Pref.horizontalScreen;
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
    try {
      if (status) {
        if (PlatformUtils.isMobile) {
          hideSystemBar();
          await changeOrientation(
            isVertical: isVertical,
            orientation: orientation,
          );
        } else {
          enterDesktopFullScreen(inAppFullScreen: inAppFullScreen);
        }
      } else {
        if (PlatformUtils.isMobile) {
          if (!removeSafeArea) {
            showSystemBar();
          }
          final foldChanged = IOSFoldableHelper.consumePendingOrientation();
          // 内屏全屏时写过的单一方向的锁在内屏上不起作用，合上时却会先按它转
          if (orientation == null &&
              mode == .none &&
              !foldChanged &&
              !IOSFoldableHelper.isInnerDisplay) {
            return;
          }
          await resetScreenRotation();
        } else {
          exitDesktopFullScreen();
        }
      }
    } finally {
      _setFullScreen(status);
      _fsProcessing = false;
    }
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
    if (isLive ||
        !enableHeart ||
        progress == 0 ||
        (playerStatus.isPaused && !isManual)) {
      return null;
    }

    Future<void> send() {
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
        if (progress - _heartDuration >= 5) {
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
    if (!_isCloseAll && _playerCount > 1) {
      _playerCount -= 1;
      _heartDuration = 0;
      return;
    }

    _playerCount = 0;
    if (removeSafeArea) {
      showSystemBar();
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
      WindowController.instance.window?.isAlwaysOnTop = false;
    }

    _removeListeners();
    _closeSystemPlayer();
    _subtitleTimer?.cancel();
    systemSubtitle.dispose();
    _positionStream.close();
    _bufferStream.close();
    _positionListeners.clear();
    _statusListeners.clear();
    _stopWakeLockTimer();
    _stallTimer?.cancel();
    _onSourceExpired = null;
    _setPendingStart(null);
    WakelockPlus.disable();
    if (kDebugMode) {
      debugPrint('dispose player');
    }
    _videoPlayerController?.dispose();
    _videoPlayerController = null;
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
  double? hoverDx;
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
      final index = max(
        0,
        (response.index.where((item) => item <= seconds).length - 2),
      );
      if (previewIndex.value != index) {
        previewIndex.value = index;
      } else if (hoverDx != null) {
        previewIndex.refresh();
      }
    }
  }

  void hidePreviewIfNeeded() {
    if (showSeekPreview) {
      hidePreview();
    }
  }

  void hidePreview() {
    hoverDx = null;
    showPreview.value = false;
  }

  void _clearPreview() {
    hidePreview();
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

  /// The current frame of whichever engine plays, or null if there is none.
  /// The caller disposes it.
  Future<ui.Image?> screenshotImage() async {
    try {
      return usingSystemPlayer.value
          ? await _systemScreenshot()
          : await videoPlayerController?.screenshot();
    } catch (e) {
      if (kDebugMode) debugPrint('screenshot failed: $e');
      return null;
    }
  }

  int _screenshotState = 0;
  Future<void> takeScreenshot() async {
    if (_screenshotState > 0) return;
    _screenshotState = 1;
    SmartDialog.showToast('截图中');
    final image = await screenshotImage();
    if (image != null) {
      SmartDialog.showToast('点击弹窗或按 Enter 保存截图');
      await showDialog(
        context: Get.context!,
        requestFocus: true,
        builder: (context) {
          Future<void> save() async {
            if (_screenshotState > 1) return;
            _screenshotState = 2;
            final bytes = await image.toByteData(format: .png);
            if (bytes != null) {
              final time = DurationUtils.formatDuration(
                positionInMilliseconds / 1000,
              ).replaceAll(':', '-');
              ImageUtils.saveByteImg(
                bytes: bytes.buffer.asUint8List(),
                fileName: 'screenshot_${cid}_$time',
              );
            } else {
              SmartDialog.showToast('保存失败');
            }
            Get.back();
          }

          return Focus(
            autofocus: true,
            onKeyEvent: (node, event) {
              if (event is KeyDownEvent) {
                final key = event.logicalKey;
                if (key == .keyS || key == .enter || key == .numpadEnter) {
                  save();
                  return .handled;
                }
              }
              return .ignored;
            },
            child: GestureDetector(
              onTap: save,
              child: ScreenshotLayout(
                color: ColorScheme.of(context).onInverseSurface,
                child: RawImage(image: image),
              ),
            ),
          );
        },
      );
      image.dispose();
    } else {
      SmartDialog.showToast('截图失败');
    }
    _screenshotState = 0;
  }

  void onPopInvokedWithResult(bool didPop, Object? result) {
    if (didPop) {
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
      triggerFullScreen(status: false);
      return;
    }
    Get.back();
  }
}
