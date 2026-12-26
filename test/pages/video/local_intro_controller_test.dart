import 'dart:io';

import 'package:PiliPlus/models_new/download/bili_download_entry_info.dart';
import 'package:PiliPlus/pages/download/download/controller.dart';
import 'package:PiliPlus/pages/video/controller.dart';
import 'package:PiliPlus/pages/video/introduction/local/controller.dart';
import 'package:PiliPlus/plugin/pl_player/controller.dart';
import 'package:PiliPlus/plugin/pl_player/models/play_repeat.dart';
import 'package:PiliPlus/services/download/download_service.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter/foundation.dart' show DiagnosticLevel;
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';

class _FakePlayer extends Fake implements PlPlayerController {
  @override
  PlayRepeat playRepeat = .listCycle;

  /// 每次 [play] 的 repeat
  final plays = <bool>[];

  @override
  Future<void> play({bool repeat = false, bool hideControls = true}) async =>
      plays.add(repeat);
}

class _FakeVideoDetail extends Fake implements VideoDetailController {
  @override
  final _FakePlayer plPlayerController = _FakePlayer();

  @override
  final Map args = {'title': ''};

  @override
  final RxInt cid = 4.obs;

  // GetX 控制器混入了 diagnostics，Fake 自带的 toString 参数不同
  @override
  String toString({DiagnosticLevel minLevel = DiagnosticLevel.info}) => '';
}

class _FakeEntry extends Fake implements BiliDownloadEntryInfo {
  _FakeEntry([this.cid = 1, this.audioOnly = false]);

  @override
  final int cid;

  @override
  bool audioOnly;
}

class _FakeService extends DownloadService {
  @override
  // ignore: must_call_super
  void onInit() {}
}

class _FakeDownloads extends DownloadController {
  @override
  // ignore: must_call_super
  void onInit() {}

  @override
  List<BiliDownloadEntryInfo> get episodes => [
    _FakeEntry(1, true),
    _FakeEntry(2),
    _FakeEntry(3, true),
    _FakeEntry(4),
  ];
}

class _TestController extends LocalIntroController {
  final _videoDetail = _FakeVideoDetail();

  @override
  _FakeVideoDetail get videoDetailCtr => _videoDetail;
}

void main() {
  late Directory dir;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    dir = await Directory.systemTemp.createTemp('local_intro_test');
    Hive.init(dir.path);
    GStorage.setting = await Hive.openBox<dynamic>('setting');
  });

  tearDownAll(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  // 走 play(repeat: true)，由播放器决定用内置还是系统播放器重播
  test('replays the only episode of a folder in list cycle', () {
    final controller = _TestController()
      ..list = <BiliDownloadEntryInfo>[_FakeEntry()].obs
      ..index.value = 0;
    final player = controller.videoDetailCtr.plPlayerController;

    expect(controller.nextPlay(), isTrue);
    expect(player.plays, [true]);
  });

  test('只缓存了音频的不在播放列表里，不会自动跳到黑屏的画面', () {
    Get.routing.args = {'heroTag': 'test'};
    Get
      ..put<DownloadService>(_FakeService())
      ..put<DownloadController>(_FakeDownloads());
    addTearDown(Get.reset);
    final controller = _TestController()..onInit();
    expect(controller.list.map((e) => e.cid), [2, 4]);
    expect(controller.index.value, 1);
  });

  test('stops after the only episode in list order', () {
    final controller = _TestController()
      ..list = <BiliDownloadEntryInfo>[_FakeEntry()].obs
      ..index.value = 0;
    final player = controller.videoDetailCtr.plPlayerController
      ..playRepeat = .listOrder;

    expect(controller.nextPlay(), isFalse);
    expect(player.plays, isEmpty);
  });
}
