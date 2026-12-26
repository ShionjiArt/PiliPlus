import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:PiliPlus/grpc/bilibili/community/service/dm/v1.pb.dart';
import 'package:PiliPlus/grpc/grpc_req.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/models/user/danmaku_rule.dart';
import 'package:PiliPlus/pages/danmaku/controller.dart';
import 'package:PiliPlus/plugin/pl_player/controller.dart';
import 'package:PiliPlus/utils/path_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

class _FakePlayer extends Fake implements PlPlayerController {
  @override
  bool get mergeDanmaku => false;

  @override
  RuleFilter filters = RuleFilter([], [], {});

  @override
  String get midHash => '';

  @override
  final Set<int> dmState = {};
}

/// 在线弹幕的接口，每个请求等测试放行才回复
class _Server implements HttpClientAdapter {
  final replies = <Completer<String>>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (!options.path.contains('DmSegMobile')) {
      return ResponseBody.fromString('{"code":-1}', 200);
    }
    final reply = Completer<String>();
    replies.add(reply);
    final content = await reply.future;
    return ResponseBody.fromBytes(
      GrpcReq.compressProtobuf(
        DmSegMobileReply(
          state: 1,
          elems: [DanmakuElem(content: content, progress: 1000)],
        ).writeToBuffer(),
      ),
      200,
      headers: {
        'grpc-status': ['0'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// 离线视频连续播放时，每个视频读自己的弹幕文件
void main() {
  late Directory dir;
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('file_danmaku_test');
    Hive.init(dir.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
  });

  tearDownAll(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  String video(String content) {
    final res = Directory('${dir.path}/$content')..createSync();
    File('${res.path}/${PathUtils.danmakuName}').writeAsBytesSync(
      DmSegMobileReply(
        elems: [DanmakuElem(content: content, progress: 1000)],
      ).writeToBuffer(),
    );
    return res.path;
  }

  Future<List<String>?> read(PlDanmakuController controller) async {
    controller.getCurrentDanmaku(1000);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    return controller.getCurrentDanmaku(1000)?.map((e) => e.content).toList();
  }

  test('换到下一个视频后读新的弹幕，换回来也一样', () async {
    final first = video('第一个');
    final second = video('第二个');
    final controller = PlDanmakuController(1, _FakePlayer(), first);
    expect(await read(controller), ['第一个']);
    controller.reset(2, second);
    expect(await read(controller), ['第二个']);
    controller.reset(1, first);
    expect(await read(controller), ['第一个']);
  });

  test('还没读完就换了视频，不会显示上一个的弹幕', () async {
    final controller = PlDanmakuController(1, _FakePlayer(), video('旧的'))
      ..initFileDmIfNeeded()
      ..reset(2, video('新的'));
    expect(await read(controller), ['新的']);
  });

  test('在线视频换了分 P 后才收到上一个的弹幕，不会混进来', () async {
    Request();
    final server = _Server();
    Request.dio.httpClientAdapter = server;
    final player = _FakePlayer();
    final controller = PlDanmakuController(1, player, null);
    expect(await read(controller), isNull);
    controller.reset(2, null);
    expect(await read(controller), isNull);

    final [first, second] = server.replies;
    first.complete('旧的');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(await read(controller), isNull);
    expect(player.dmState, isEmpty);
    second.complete('新的');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(await read(controller), ['新的']);
    expect(player.dmState, {2});
  });

  test('没有弹幕文件的视频不出错', () async {
    final controller = PlDanmakuController(1, _FakePlayer(), video('有的'));
    expect(await read(controller), ['有的']);
    controller.reset(2, (Directory('${dir.path}/没有')..createSync()).path);
    expect(await read(controller), isNull);
  });
}
