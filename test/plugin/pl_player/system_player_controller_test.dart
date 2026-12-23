import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/plugin/pl_player/controller.dart';
import 'package:PiliPlus/plugin/pl_player/models/data_source.dart';
import 'package:PiliPlus/plugin/pl_player/models/mpv_plan.dart';
import 'package:PiliPlus/plugin/pl_player/system_player.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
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
}
