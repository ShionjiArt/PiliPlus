import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:PiliPlus/plugin/pl_player/controller.dart';
import 'package:PiliPlus/plugin/pl_player/models/data_source.dart';
import 'package:PiliPlus/plugin/pl_player/models/data_status.dart';
import 'package:PiliPlus/plugin/pl_player/models/mpv_plan.dart';
import 'package:PiliPlus/plugin/pl_player/system_player.dart';
import 'package:PiliPlus/plugin/pl_player/widgets/system_player_video.dart';
import 'package:PiliPlus/services/audio_session.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
// ignore: depend_on_referenced_packages
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';

const _source = SystemPlayerSource(
  video: SystemPlayerTrack(url: 'https://a/v.m4s', indexEnd: 1, bandwidth: 1),
  isHdr: true,
);

class _FakeWakelock extends WakelockPlusPlatformInterface {
  bool _enabled = false;

  @override
  Future<void> toggle({required bool enable}) async => _enabled = enable;

  @override
  Future<bool> get enabled async => _enabled;
}

/// [PlPlayerController] with the iOS system player, whose native side is
/// mocked. There is no libmpv, so these tests stop before it is created.
void main() {
  late Directory dir;
  late PlPlayerController controller;
  late SystemPlayer player;
  late int plans;
  var nextId = 0;

  /// Calls to the native player.
  final calls = <MethodCall>[];
  Iterable<String> methods() => calls.map((e) => e.method);

  /// Answers to `load`; null is a success.
  late Future<String?> Function() onLoad;

  /// Answer to `screenshot`: a PNG.
  Uint8List? screenshot;

  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = binding.defaultBinaryMessenger;
  const channel = MethodChannel('piliplus/system_player');
  const events = EventChannel('piliplus/system_player/events');
  late MockStreamHandlerEventSink sink;

  Future<void> emit(String type, bool value) {
    sink.success({'id': player.id, 'type': type, 'value': value});
    return pumpEventQueue();
  }

  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('system_player_controller');
    Hive.init(dir.path);
    GStorage.setting = await Hive.openBox<dynamic>('setting');
    GStorage.video = await Hive.openBox<dynamic>('video');
    GStorage.localCache = await Hive.openBox<dynamic>('localCache');
    wakelockPlusPlatformInstance = _FakeWakelock();
    messenger
      ..setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return switch (call.method) {
          'create' => ++nextId,
          'load' => await onLoad(),
          'screenshot' => screenshot,
          _ => null,
        };
      })
      ..setMockStreamHandler(
        events,
        MockStreamHandler.inline(onListen: (_, s) => sink = s),
      );
  });

  tearDownAll(() async {
    messenger
      ..setMockMethodCallHandler(channel, null)
      ..setMockStreamHandler(events, null);
    await Hive.close();
    await dir.delete(recursive: true);
  });

  setUp(() async {
    onLoad = () async => null;
    controller = PlPlayerController.getInstance();
    player = await SystemPlayer.create();
    plans = 0;
    controller.debugUseSystemPlayer(
      player,
      _source,
      mpvPlan: (_) {
        plans++;
        return Completer<MpvPlan?>().future;
      },
    );
    calls.clear();
  });

  // The page closes, so that the next test gets a new controller.
  tearDown(() => controller.dispose());

  group('refreshPlayer', () {
    test('loads again and plays', () async {
      await controller.refreshPlayer();
      expect(methods(), ['load', 'play']);
      expect(controller.systemPlayer, player);
    });

    test('does nothing while a video loads', () async {
      // Creating mpv throws and never completes, so this stays loading.
      runZonedGuarded(
        () => controller.setDataSource(
          NetworkSource(videoSource: 'https://a/next.m4s', audioSource: null),
          systemSource: _source,
        ),
        (_, _) {},
      );
      await pumpEventQueue();
      expect(controller.processing, isTrue);
      expect(controller.refreshPlayer(), isNull);
      expect(methods(), isEmpty);
    });

    test('a second refresh takes over the first', () async {
      final first = Completer<String?>();
      var loads = 0;
      onLoad = () => loads++ == 0 ? first.future : Future.value();
      final refreshes = [
        controller.refreshPlayer(),
        controller.refreshPlayer(),
      ];
      // The native side cancels the first one.
      first.complete(SystemPlayer.cancelled);
      await Future.wait(refreshes.nonNulls);
      expect(methods(), ['load', 'load', 'play']);
      expect(controller.systemPlayer, player);
    });

    test('moves to mpv instead of playing an item that failed', () async {
      onLoad = () async => 'CoreMedia -12927';
      unawaited(controller.refreshPlayer());
      await pumpEventQueue();
      expect(plans, 1);
      expect(methods(), isNot(contains('play')));

      // Moving: another tap must not load it again.
      calls.clear();
      expect(controller.refreshPlayer(), isNull);
      expect(calls, isEmpty);
    });
  });

  group('expired URLs', () {
    /// How the page was asked for new ones, and what it answers.
    final asked = <(Duration, bool)>[];
    late Future<bool>? Function() renew;

    void use({SystemPlayer? system}) {
      plans = 0;
      controller.debugUseSystemPlayer(
        system ?? player,
        _source,
        mpvPlan: (_) {
          plans++;
          return Completer<MpvPlan?>().future;
        },
        onSourceExpired: ({required position, required resume}) {
          asked.add((position, resume));
          return renew();
        },
      );
    }

    setUp(() {
      asked.clear();
      use();
    });

    Future<void> fail() {
      sink.success({'id': player.id, 'type': 'error', 'message': '403'});
      return pumpEventQueue();
    }

    test('are replaced instead of moving to mpv', () async {
      final renewed = Completer<bool>();
      renew = () => renewed.future;
      await emit('playing', true);
      sink.success({
        'id': player.id,
        'type': 'position',
        'ms': 7200000,
        'bufferedMs': 7200000,
      });
      await pumpEventQueue();
      // The error stops it first.
      await emit('playing', false);
      await fail();
      expect(asked, [(const Duration(hours: 2), true)]);
      expect(controller.dataStatus.value, DataStatus.loading);

      // More errors and taps while the page gets them.
      await fail();
      expect(controller.refreshPlayer(), isNull);
      expect(asked, hasLength(1));

      renewed.complete(true);
      await pumpEventQueue();
      expect(plans, 0);
      expect(controller.usingSystemPlayer.value, isTrue);
    });

    test('that cannot be replaced fail as before', () async {
      renew = () async => false;
      await fail();
      expect(asked, [(Duration.zero, false)]);
      expect(plans, 1);
      expect(controller.dataStatus.value, isNot(DataStatus.loading));
    });

    test('are not the reason: mpv takes over', () async {
      renew = () => null;
      await fail();
      expect(asked, hasLength(1));
      expect(plans, 1);
    });

    test('are replaced on a tap on the loading icon', () async {
      renew = () async => true;
      await controller.seekTo(const Duration(minutes: 3));
      calls.clear();
      await controller.refreshPlayer();
      expect(asked, [(const Duration(minutes: 3), true)]);
      expect(calls, isEmpty);

      renew = () async => false;
      await controller.refreshPlayer();
      expect(methods(), ['load', 'play']);
      expect((calls.first.arguments as Map)['startMs'], 180000);
    });

    testWidgets('are noticed when it only keeps loading', (tester) async {
      // Listens in this zone, whose timers the test controls.
      final player = (await tester.runAsync(SystemPlayer.create))!;
      renew = () => null;
      use(system: player);
      Future<void> buffering(bool value) => tester.runAsync(() {
        sink.success({'id': player.id, 'type': 'buffering', 'value': value});
        return pumpEventQueue();
      });
      const interval = PlPlayerController.stallCheckInterval;

      await buffering(true);
      await tester.pump(interval ~/ 2);
      await buffering(false);
      await tester.pump(interval);
      expect(asked, isEmpty);

      await buffering(true);
      await tester.pump(interval + const Duration(seconds: 1));
      expect(asked, hasLength(1));
      // They may expire later.
      await tester.pump(interval);
      expect(asked, hasLength(2));

      await buffering(false);
      await tester.pump(interval * 2);
      expect(asked, hasLength(2));
    });
  });

  group('volume', () {
    tearDown(() => GStorage.setting.delete(SettingBoxKey.playerVolume));

    List<Object?> volumes() => [
      for (final call in calls)
        if (call.method == 'setVolume') (call.arguments as Map)['volume'],
    ];

    test('follows the setting, as loud as mpv, up to 100%', () async {
      await GStorage.setting.put(SettingBoxKey.playerVolume, 50.0);
      controller.applyPlayerVolume();
      await GStorage.setting.put(SettingBoxKey.playerVolume, 150.0);
      controller.applyPlayerVolume();
      expect(volumes(), [0.125, 1.0]);
    });

    test('is muted and comes back', () async {
      await GStorage.setting.put(SettingBoxKey.playerVolume, 50.0);
      controller.setMuted(true);
      expect(controller.isMuted, isTrue);
      controller.setMuted(false);
      expect(volumes(), [0.0, 0.125]);
    });
  });

  group('screenshotImage', () {
    tearDown(() => screenshot = null);

    test('is the frame of the system player', () async {
      // A transparent PNG of 1 x 1.
      screenshot = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGA'
        'WjR9awAAAABJRU5ErkJggg==',
      );
      final image = await controller.screenshotImage();
      expect(methods(), ['screenshot']);
      expect((image?.width, image?.height), (1, 1));
      image?.dispose();
    });

    test('is null without a frame, or with a broken one', () async {
      expect(await controller.screenshotImage(), isNull);
      screenshot = Uint8List(4);
      expect(await controller.screenshotImage(), isNull);
    });
  });

  group('screen on', () {
    const delay = Duration(milliseconds: 550);

    test('ends after pausing while buffering', () async {
      await emit('playing', true);
      await emit('buffering', true);
      expect(await WakelockPlus.enabled, isTrue);

      // The order in which the native side reports it.
      await emit('playing', false);
      await emit('buffering', false);
      await Future<void>.delayed(delay);
      expect(await WakelockPlus.enabled, isFalse);
    });

    test('stays through a pause as short as a seek', () async {
      await emit('playing', true);
      await emit('playing', false);
      await emit('playing', true);
      await emit('buffering', true);
      await emit('buffering', false);
      await Future<void>.delayed(delay);
      expect(await WakelockPlus.enabled, isTrue);
    });
  });

  group('interruption', () {
    const session = MethodChannel('com.ryanheise.audio_session');
    late AudioSessionHandler handler;

    setUp(() async {
      messenger.setMockMethodCallHandler(session, (_) async => null);
      handler = AudioSessionHandler();
      await emit('playing', true);
      calls.clear();
    });

    tearDown(() => messenger.setMockMethodCallHandler(session, null));

    Future<void> interrupt({required bool begin, bool shouldResume = true}) {
      handler.onInterrupted(
        AudioInterruptionEvent(
          begin,
          // As the plugin reports them on iOS.
          !begin && shouldResume ? .pause : .unknown,
        ),
      );
      return pumpEventQueue();
    }

    test('resumes, whichever event comes first', () async {
      await interrupt(begin: true);
      await emit('playing', false);
      await interrupt(begin: false);
      expect(methods(), ['pause', 'play']);

      calls.clear();
      await emit('playing', true);
      await emit('playing', false);
      await interrupt(begin: true);
      await interrupt(begin: false);
      expect(methods(), ['pause', 'play']);
    });

    test('leaves a video the user paused alone', () async {
      await controller.pause();
      await emit('playing', false);
      calls.clear();
      await interrupt(begin: true);
      await interrupt(begin: false);
      expect(methods(), isEmpty);
    });

    test('leaves a video that just ended alone', () async {
      await emit('playing', false);
      sink.success({'id': player.id, 'type': 'completed'});
      await pumpEventQueue();
      await interrupt(begin: true);
      await interrupt(begin: false);
      expect(methods(), isEmpty);
    });

    test('one without an end does not count for the next', () async {
      // Another app took the audio and kept it.
      await interrupt(begin: true);
      await emit('playing', false);
      // Played again and paused by the user.
      await controller.play();
      await emit('playing', true);
      await controller.pause();
      await emit('playing', false);
      calls.clear();
      await interrupt(begin: true);
      await interrupt(begin: false);
      expect(methods(), isEmpty);
    });

    test('one that should not resume does not count later', () async {
      await interrupt(begin: true);
      await emit('playing', false);
      await interrupt(begin: false, shouldResume: false);
      calls.clear();
      await interrupt(begin: false);
      expect(methods(), isEmpty);
    });
  });

  group('video size', () {
    setUp(() {
      messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (_) async => null,
      );
    });

    tearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
    });

    Future<void> report(WidgetTester tester, int width, int height) async {
      await tester.runAsync(() {
        sink.success({
          'id': player.id,
          'type': 'size',
          'width': width,
          'height': height,
        });
        return pumpEventQueue();
      });
      await tester.pump();
    }

    Future<Size> show(WidgetTester tester, {int? width, int? height}) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: .ltr,
          child: Center(
            child: SystemPlayerVideo(
              key: UniqueKey(),
              player: player,
              width: width,
              height: height,
            ),
          ),
        ),
      );
      return tester.getSize(find.byType(SystemPlayerVideo));
    }

    testWidgets('reported before the widget exists counts', (tester) async {
      // As old downloads record it.
      expect(await show(tester, width: 0, height: 0), const Size(16, 9));
      expect(await show(tester), const Size(16, 9));
      expect(await show(tester, width: 32, height: 24), const Size(32, 24));

      await report(tester, 90, 160);
      expect(
        tester.getSize(find.byType(SystemPlayerVideo)),
        const Size(90, 160),
      );
      expect(await show(tester, width: 0, height: 0), const Size(90, 160));

      // Another video.
      await tester.runAsync(() => player.load(_source, headers: const {}));
      expect(await show(tester, width: 0, height: 0), const Size(16, 9));
    });
  });

  group('automatic PiP', () {
    const pip = MethodChannel('com.example.piliplus/pip');
    final pipCalls = <MethodCall>[];

    /// The native view of [player] exists.
    var viewExists = false;

    setUp(() {
      viewExists = false;
      pipCalls.clear();
      controller.debugIsAutoEnterPip = true;
      Get.routing
        ..current = '/videoV'
        ..route = GetPageRoute(page: () => const SizedBox());
      messenger
        ..setMockMethodCallHandler(pip, (call) async {
          pipCalls.add(call);
          if (call.method == 'enterPlayer' && !viewExists) {
            throw PlatformException(code: 'ARGS');
          }
          return null;
        })
        ..setMockMethodCallHandler(SystemChannels.platform_views, (call) async {
          if (call.method == 'create') viewExists = true;
          return null;
        });
    });

    tearDown(() {
      messenger
        ..setMockMethodCallHandler(pip, null)
        ..setMockMethodCallHandler(SystemChannels.platform_views, null);
      Get.routing.route = null;
      // Turning it off is for Android here, as the tests run on macOS.
      controller.debugIsAutoEnterPip = false;
    });

    Widget video() => Directionality(
      textDirection: .ltr,
      child: Center(child: SystemPlayerVideo(player: player)),
    );

    testWidgets('is armed again once the view exists', (tester) async {
      await tester.runAsync(() => emit('playing', true));
      expect(pipCalls, hasLength(1), reason: 'too early, and refused');

      await tester.pumpWidget(video());
      await tester.pump();
      expect(viewExists, isTrue);
      expect(pipCalls, hasLength(2));
      expect(pipCalls.last.method, 'enterPlayer');
      expect(pipCalls.last.arguments, {
        'playerId': player.id,
        'autoEnter': true,
      });
    });

    testWidgets('is not armed while paused', (tester) async {
      await tester.pumpWidget(video());
      await tester.pump();
      expect(viewExists, isTrue);
      expect(pipCalls, isEmpty);
    });

    testWidgets('is not armed under another page', (tester) async {
      await tester.runAsync(() => emit('playing', true));
      Get.routing.current = '/member';
      pipCalls.clear();
      await tester.pumpWidget(video());
      await tester.pump();
      expect(viewExists, isTrue);
      expect(pipCalls, isEmpty);
    });
  });
}
