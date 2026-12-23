import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:PiliPlus/http/api.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/models/common/video/base_quality.dart';
import 'package:PiliPlus/models/common/video/source_type.dart';
import 'package:PiliPlus/models/common/video/video_decode_type.dart';
import 'package:PiliPlus/models/common/video/video_type.dart';
import 'package:PiliPlus/pages/video/controller.dart';
import 'package:PiliPlus/plugin/pl_player/controller.dart';
import 'package:PiliPlus/plugin/pl_player/models/source_renewer.dart';
import 'package:PiliPlus/utils/elapsed_time.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
// ignore: depend_on_referenced_packages
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';

int _now() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

/// Answers the play URL requests; every answer has its own URLs.
class _Server implements HttpClientAdapter {
  int requests = 0;
  List<int> qualities = const [80, 64];

  /// Set to make the next answers wait.
  Completer<void>? hold;
  bool fail = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    Object answer = {'code': -1, 'message': 'unknown'};
    if (options.path == Api.ugcUrl) {
      final n = ++requests;
      await hold?.future;
      if (!fail) answer = {'code': 0, 'data': _playUrl(n)};
    }
    return ResponseBody.fromString(
      jsonEncode(answer),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  Map<String, Object> _playUrl(int n) {
    Map<String, Object> track(int id, String codecs) => {
      'id': id,
      'base_url':
          'https://upos-sz-estgcos.bilivideo.com/upgcxcode/$id-$codecs.m4s'
          '?deadline=${_now() + 7200}&n=$n',
      'codecs': codecs,
      'width': 1920,
      'height': 1080,
    };
    return {
      'timelength': 9000000,
      'accept_quality': qualities,
      'support_formats': [
        for (final q in qualities)
          {
            'quality': q,
            'new_description': '$q',
            'codecs': ['avc1.640032', 'hev1.1.6'],
          },
      ],
      'dash': {
        'video': [
          for (final q in qualities) ...[
            track(q, 'avc1.640032'),
            track(q, 'hev1.1.6'),
          ],
        ],
        'audio': [track(30280, 'mp4a.40.2'), track(30232, 'mp4a.40.2')],
      },
    };
  }

  @override
  void close({bool force = false}) {}
}

class _FakeWakelock extends WakelockPlusPlatformInterface {
  @override
  Future<void> toggle({required bool enable}) async {}

  @override
  Future<bool> get enabled async => false;
}

/// 播放地址约 2 小时后过期。libmpv 不在测试里，所以到 [setDataSource] 为止
void main() {
  late Directory dir;
  late _Server server;
  late VideoDetailController page;
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('url_renewal_test');
    Hive.init(dir.path);
    GStorage.setting = await Hive.openBox<dynamic>('setting');
    GStorage.video = await Hive.openBox<dynamic>('video');
    GStorage.localCache = await Hive.openBox<dynamic>('localCache');
    await GStorage.setting.put(SettingBoxKey.retryCount, 0);
    await GStorage.localCache.putAll({
      LocalCacheKey.timeStamp: DateTime.now().millisecondsSinceEpoch,
      LocalCacheKey.mixinKey: 'key',
    });
    wakelockPlusPlatformInstance = _FakeWakelock();
    Request();
  });

  tearDownAll(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  /// Creating mpv fails here, and never completes.
  void start(void Function() body) => runZonedGuarded(body, (_, _) {});

  String url(int quality, String codecs, int n) =>
      '$quality-$codecs.m4s?deadline=…&n=$n';
  String short(String? url) =>
      url!.split('/').last.replaceFirst(RegExp(r'deadline=\d+'), 'deadline=…');

  String playing() => short(page.plPlayerController.dataSource.videoSource);

  setUp(() async {
    server = _Server();
    Request.dio.httpClientAdapter = server;
    Get.routing.args = {
      'videoType': VideoType.ugc,
      'sourceType': SourceType.normal,
      'bvid': 'BV1',
      'aid': 1,
      'cid': 1,
      'heroTag': 'test',
    };
    page = VideoDetailController()..onInit();
    await page.queryVideoUrl();
    expect(server.requests, 1);
    // What the user picked.
    page
      ..currentVideoQa.value = VideoQuality.high720
      ..currentDecodeFormats = VideoDecodeFormatType.HEVC
      ..currentAudioQa = AudioQuality.k132
      ..playedTime = const Duration(hours: 1);
    start(page.updatePlayer);
    await pumpEventQueue();
    expect(playing(), url(64, 'hev1.1.6', 1));
    expect(server.requests, 1);
  });

  tearDown(() {
    page.onDelete();
    page.plPlayerController.dispose();
  });

  void expire() => page.debugUrlAge = ElapsedTime(
    since: DateTime.now().subtract(const Duration(hours: 2)),
  );

  test('打开播放器前发现过期就换新的，用户的选择不变', () async {
    expire();
    start(page.playerInit);
    await pumpEventQueue();
    expect(server.requests, 2);
    expect(playing(), url(64, 'hev1.1.6', 2));
    expect(short(page.audioUrl), url(30232, 'mp4a.40.2', 2));
    expect(page.currentVideoQa.value, VideoQuality.high720);

    // 换过了，不再请求
    start(page.playerInit);
    await pumpEventQueue();
    expect(server.requests, 2);
  });

  test('没换到时照旧用原来的地址，一分钟内不再请求', () async {
    expire();
    server.fail = true;
    start(page.playerInit);
    await pumpEventQueue();
    expect(server.requests, 2);
    expect(playing(), url(64, 'hev1.1.6', 1));
    expect(page.onSourceExpired(SourceStart(play: true)), isNull);
    start(page.playerInit);
    await pumpEventQueue();
    expect(server.requests, 2);
  });

  test('放不出来时，过期的从原来的位置重新打开', () async {
    const position = Duration(hours: 2);
    // 没过期的报错照旧
    expect(
      page.onSourceExpired(SourceStart(play: true, position: position)),
      isNull,
    );

    // 不知道拿到多久的地址看 deadline
    page
      ..debugUrlAge = null
      ..videoUrl = 'https://a/v.m4s?deadline=${_now() - 60}&sign=1';
    start(
      () => page.onSourceExpired(SourceStart(play: true, position: position)),
    );
    await pumpEventQueue();
    expect(server.requests, 2);
    expect(playing(), url(64, 'hev1.1.6', 2));
    expect(page.defaultST, position);
  });

  group('等新地址时，用户的操作照样算数', () {
    const later = Duration(minutes: 90);
    late Completer<void> hold;
    setUp(() {
      expire();
      // As after it was opened.
      page
        ..defaultST = null
        ..playedTime = const Duration(hours: 1);
      hold = server.hold = Completer<void>();
    });

    PlPlayerController player() => page.plPlayerController;

    Future<void> answer() async {
      expect(playing(), endsWith('n=1'));
      hold.complete();
      await pumpEventQueue();
      expect(server.requests, 2);
      expect(playing(), endsWith('n=2'));
    }

    test('打开播放器前：拖动、暂停', () async {
      start(() => page.playerInit(autoplay: true));
      await pumpEventQueue();
      expect(player().playerStatus.isPlaying, isTrue);
      expect(player().currentPosition, const Duration(hours: 1));
      await player().seekTo(later);
      await player().pause();
      await answer();
      expect(player().debugAutoPlay, isFalse);
      expect(player().resumePosition, later);
      expect(page.playedTime, later, reason: '离开再回来时');
    });

    test('打开播放器前：播放', () async {
      start(() => page.playerInit(autoplay: false));
      await pumpEventQueue();
      await player().onDoubleTapCenter();
      await answer();
      expect(player().debugAutoPlay, isTrue);
      expect(player().resumePosition, const Duration(hours: 1));
    });

    test('打开播放器前：换画质', () async {
      start(() => page.playerInit(autoplay: false));
      await pumpEventQueue();
      await player().seekTo(later);
      page.currentVideoQa.value = VideoQuality.high1080;
      start(page.updatePlayer);
      await answer();
      expect(playing(), startsWith('80-'));
      expect(player().debugAutoPlay, isTrue);
      expect(player().resumePosition, later);
    });

    test('放不出来时：拖动、暂停', () async {
      final how = SourceStart(play: true, position: Duration.zero);
      start(() => page.onSourceExpired(how));
      how
        ..play = false
        ..position = later;
      await answer();
      expect(player().debugAutoPlay, isFalse);
      expect(player().resumePosition, later);
    });

    test('页面关了，播放器不再等', () async {
      start(() => page.playerInit(autoplay: true));
      await pumpEventQueue();
      PlPlayerController.setPlayCallBack(
        null,
        playOwner: (tag: 'other', type: Object),
      );
      hold.complete();
      await pumpEventQueue();
      expect(playing(), endsWith('n=1'));
      expect(player().playerStatus.isPlaying, isFalse);
      expect(player().refreshPlayer(), isNull);
      PlPlayerController.setPlayCallBack(null);
    });
  });

  test('画质没有了就换成最接近的', () async {
    expire();
    page.currentVideoQa.value = VideoQuality.high1080;
    server.qualities = const [64, 32];
    start(page.playerInit);
    await pumpEventQueue();
    expect(playing(), startsWith('64-'));
    expect(page.currentVideoQa.value, VideoQuality.high720);
  });

  test('换的途中切到别的视频，结果作废', () async {
    expire();
    final hold = server.hold = Completer<void>();
    start(page.playerInit);
    final renewing = page.onSourceExpired(SourceStart(play: true));
    expect(await renewing, isTrue, reason: '正在换');

    server.hold = null;
    page
      ..onReset()
      ..cid.value = 2;
    start(page.queryVideoUrl);
    // Linux 上发请求前要先问 D-Bus 网络状态，等的时间不定
    for (var i = 0; i < 500 && server.requests < 3; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await pumpEventQueue();
    expect(server.requests, 3);
    expect(playing(), endsWith('n=3'));
    hold.complete();
    await pumpEventQueue();
    expect(short(page.videoUrl), endsWith('n=3'));
    expect(playing(), endsWith('n=3'));
  });

  test('系统时间往回改过，也不会算成负的', () {
    final age = ElapsedTime(
      since: DateTime.now().add(const Duration(hours: 1)),
    );
    expect(age.elapsed.isNegative, isFalse);
  });

  test('地址的过期判断', () {
    bool expired(String url, {Duration? age, bool failed = false}) =>
        VideoDetailController.isUrlExpired([url], age: age, failed: failed);
    final past = 'https://a/v.m4s?e=1&deadline=${_now() - 1}&gen=1';
    final future = 'https://a/v.m4s?deadline=${_now() + 60}';
    expect(expired(future, age: const Duration(minutes: 114)), isFalse);
    expect(expired(future, age: const Duration(minutes: 115)), isTrue);
    expect(expired(past), isFalse, reason: '设备的时间可能不准');
    expect(expired(past, failed: true), isTrue);
    expect(expired(future, failed: true), isFalse);
    expect(expired('https://a/v.m4s', failed: true), isFalse);
    // 套在代理地址里
    expect(
      expired('https://p/?url=${Uri.encodeComponent(past)}', failed: true),
      isTrue,
    );
  });
}
