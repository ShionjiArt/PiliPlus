import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:PiliPlus/models/common/video/cdn_type.dart';
import 'package:PiliPlus/models_new/download/bili_download_entry_info.dart';
import 'package:PiliPlus/models_new/download/bili_download_media_file_info.dart';
import 'package:PiliPlus/plugin/pl_player/models/data_source.dart';
import 'package:PiliPlus/services/download/download_service.dart';
import 'package:PiliPlus/utils/path_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/video_utils.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

BiliDownloadEntryInfo _entry(int cid, {bool done = false}) =>
    BiliDownloadEntryInfo(
      mediaType: 2,
      isCompleted: done,
      totalBytes: 0,
      downloadedBytes: 0,
      title: 'video $cid',
      typeTag: '80',
      cover: '',
      preferedVideoQuality: 80,
      guessedTotalBytes: 0,
      totalTimeMilli: 1000,
      danmakuCount: 0,
      avid: 1,
      bvid: 'BV1xx411c7mD',
      pageData: PageInfo(
        cid: cid,
        page: cid,
        hasAlias: false,
        tid: 0,
        width: 0,
        height: 0,
        rotate: 0,
      ),
    );

/// 在 [root] 里建好条目目录，返回条目
BiliDownloadEntryInfo _create(String root, int cid, {bool done = false}) {
  final entry = _entry(cid, done: done)
    ..pageDirPath = '$root/1'
    ..entryDirPath = '$root/1/c_$cid';
  File('${entry.entryDirPath}/entry.json')
    ..createSync(recursive: true)
    ..writeAsStringSync(jsonEncode(entry.toJson()));
  return entry;
}

/// 不发网络请求的 [DownloadService]：播放地址和文件内容都由测试给出
class _FakeService extends DownloadService implements HttpClientAdapter {
  /// 每个 cid 依次获取了播放地址
  final fetched = <int>[];

  /// 获取弹幕、获取播放地址、下载时会失败的 cid
  final failDanmaku = <int>{};
  final failUrl = <int>{};
  final failFile = <int>{};
  final failAudio = <int>{};

  /// 只缓存音频，但没有单独的音频文件的 cid
  final noAudioFile = <int>{};

  /// 获取弹幕、获取播放地址、下载时停住，等测试放行
  final holdDanmaku = <int, Completer<void>>{};
  final holdUrl = <int, Completer<void>>{};
  final holdFile = <int, Completer<void>>{};

  /// 从自定义节点下载时会失败的文件
  final badNode = <String>{};

  /// 接口给的地址的域名
  String host = 'upos-sz-mirrorcos.bilivideo.com';

  final requests = <String>[];

  /// 从自定义节点下载的请求
  final nodeRequests = <String>[];

  /// 每次请求从第几个字节开始
  final ranges = <Object?>[];

  @override
  late final Dio downloadDio = Dio()..httpClientAdapter = this;

  Type2File _file(String name, bool applyCustomCDN) => Type2File(
    id: 80,
    baseUrl: VideoUtils.getCdnUrl(
      ['https://$host/upgcxcode/$name'],
      applyCustomCDN: applyCustomCDN,
    ),
    bandwidth: 100,
    codecid: 7,
    size: 0,
    md5: '',
    noRexcode: false,
    frameRate: '',
    width: 1920,
    height: 1080,
    dashDrmType: 0,
  );

  @override
  Future<bool> downloadDanmaku({
    required BiliDownloadEntryInfo entry,
    bool isUpdate = false,
  }) async {
    await holdDanmaku[entry.cid]?.future;
    return !failDanmaku.contains(entry.cid);
  }

  @override
  Future<BiliDownloadMediaInfo> getMediaInfo(
    BiliDownloadEntryInfo entry, {
    required bool applyCustomCDN,
  }) async {
    final cid = entry.cid;
    fetched.add(cid);
    await holdUrl[cid]?.future;
    if (failUrl.contains(cid)) throw 'no url for $cid';
    if (noAudioFile.contains(cid)) throw DownloadStatus.noAudioFile;
    return Type2(
      video: [_file('video/$cid', applyCustomCDN)],
      audio: failAudio.contains(cid) || badNode.contains('audio/$cid')
          ? [_file('audio/$cid', applyCustomCDN)]
          : null,
    );
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final [_, type, id] = options.uri.pathSegments;
    final cid = int.parse(id);
    final onNode = options.uri.host == VideoUtils.activeCustomHost;
    requests.add('$type/$id');
    if (onNode) nodeRequests.add('$type/$id');
    if ((type == 'audio' ? failAudio : failFile).contains(cid) ||
        onNode && badNode.contains('$type/$id')) {
      return ResponseBody.fromString('', 403);
    }
    if (type == 'video') {
      if (holdFile[cid] case final hold?) {
        await Future.any([hold.future, ?cancelFuture]);
      }
    }
    final range = options.headers['range'] as String;
    ranges.add(range);
    final start = int.parse(range.substring('bytes='.length, range.length - 1));
    if (start == 3) {
      return ResponseBody.fromString(
        '',
        416,
        headers: {
          'content-range': ['bytes */3'],
        },
      );
    }
    return ResponseBody.fromBytes(
      [1, 2, 3].sublist(start),
      206,
      headers: {
        'content-range': ['bytes $start-2/3'],
      },
    );
  }

  @override
  void close({bool force = false}) {}

  void addWaiting(Iterable<int> cids) =>
      waitDownloadQueue.addAll(cids.map((cid) => _create(downloadPath, cid)));

  BiliDownloadEntryInfo entry(int cid) =>
      waitDownloadQueue.firstWhere((e) => e.cid == cid);

  Map<int, DownloadStatus> get queue => {
    for (final e in waitDownloadQueue) e.cid: e.status,
  };

  Iterable<int> get completed => downloadList.map((e) => e.cid);

  /// 等到不再有新的动作
  Future<void> settle() async {
    Object state() => '$fetched $requests $queue $completed';
    // CI 的磁盘慢，读写文件时状态可能好一会儿不变，连续几次没变才算停下。
    // 每次自己也读写一遍文件，磁盘越慢等得越久
    for (var quiet = 0; quiet < 4;) {
      final last = state();
      await Future.wait([
        Future<void>.delayed(const Duration(milliseconds: 75)),
        _touchDisk(),
      ]);
      quiet = state() == last ? quiet + 1 : 0;
    }
  }

  /// 和写缓存记录一样：建目录、写临时文件、改名，再读出来删掉
  static Future<void> _touchDisk() async {
    final dir = await Directory.systemTemp.createTemp('settle');
    for (var i = 0; i < 4; i++) {
      final file = await File('${dir.path}/$i.tmp').writeAsString('$i');
      await (await file.rename('${dir.path}/$i')).readAsString();
    }
    await dir.delete(recursive: true);
  }
}

void main() {
  late Directory hiveDir;
  late Directory dir;

  setUpAll(() async {
    hiveDir = await Directory.systemTemp.createTemp('download_service_hive');
    Hive.init(hiveDir.path);
    GStorage.setting = await Hive.openBox('setting');
    await GStorage.setting.put(SettingBoxKey.cachePlayInfo, false);
  });

  tearDownAll(() async {
    await Hive.close();
    await hiveDir.delete(recursive: true);
  });

  setUp(() {
    VideoUtils.cdnService = CDNService.backupUrl;
    VideoUtils.customCDNUrl = null;
    dir = Directory.systemTemp.createTempSync('download_service_test');
    downloadPath = '${dir.path}/new';
    legacyDownloadPath = null;
  });

  tearDown(() => dir.deleteSync(recursive: true));

  group('读取缓存列表', () {
    Future<DownloadService> read() async {
      final service = DownloadService()..initDownloadList();
      await service.waitForInitialization;
      return service;
    }

    test('缺文件或内容损坏的条目跳过，其他的照常读出', () async {
      _create(downloadPath, 1, done: true);
      _create(downloadPath, 2);
      Directory('$downloadPath/1/c_3').createSync();
      _create(downloadPath, 4);
      File('$downloadPath/1/c_4/entry.json').writeAsStringSync('{');
      File('$downloadPath/note.txt').writeAsStringSync('');

      final service = await read();
      expect(service.downloadList.map((e) => e.cid), [1]);
      expect(service.waitDownloadQueue.map((e) => e.cid), [2]);
    });

    test('没搬完的旧目录一起读，同一个视频只留一份', () async {
      final legacy = legacyDownloadPath = '${dir.path}/old';
      _create(downloadPath, 1, done: true);
      _create(downloadPath, 2);
      _create(legacy, 1, done: true);
      _create(legacy, 2, done: true);
      _create(legacy, 3);

      final service = await read();
      final paths = {
        for (final e in service.downloadList.followedBy(
          service.waitDownloadQueue,
        ))
          e.cid: e.entryDirPath,
      };
      expect(service.downloadList, hasLength(2));
      expect(service.waitDownloadQueue, hasLength(1));
      expect(paths, {
        1: '$downloadPath/1/c_1',
        2: '$legacy/1/c_2',
        3: '$legacy/1/c_3',
      });
    });

    test('桌面端更改缓存路径后，新目录里没下完的不会被原来的顶掉', () async {
      final entry = _create(downloadPath, 7);
      final service = await read();
      Directory(downloadPath).renameSync('${dir.path}/moved');
      downloadPath = '${dir.path}/moved';
      service.initDownloadList();
      await service.waitForInitialization;
      expect(
        service.waitDownloadQueue.map((e) => e.entryDirPath),
        unorderedEquals([entry.entryDirPath, '$downloadPath/1/c_7']),
      );
    });

    test('旧目录不存在时不影响新目录', () async {
      legacyDownloadPath = '${dir.path}/missing';
      _create(downloadPath, 1, done: true);
      expect((await read()).downloadList, hasLength(1));
    });
  });

  group('删除一个分P', () {
    late DownloadService service;
    late List<BiliDownloadEntryInfo> entries;

    setUp(() {
      entries = [
        for (final cid in [1, 2]) _create(downloadPath, cid, done: true),
      ];
      service = DownloadService()..downloadList.addAll(entries);
    });

    bool exists(String path) => Directory(path).existsSync();

    test('它的目录已经在「文件」App 里删掉时，不动同一视频的其他分P', () async {
      final [first, second] = entries;
      Directory(first.entryDirPath).deleteSync(recursive: true);
      await service.deleteDownload(entry: first, removeList: true);
      expect(service.downloadList, [second]);
      expect(File('${second.entryDirPath}/entry.json').existsSync(), isTrue);
    });

    test('分P都删完后，视频目录也删掉', () async {
      final [first, second] = entries;
      await service.deleteDownload(entry: first, removeList: true);
      expect(exists(first.entryDirPath), isFalse);
      expect(exists(second.entryDirPath), isTrue);
      await service.deleteDownload(entry: second, removeList: true);
      expect(exists(second.pageDirPath), isFalse);
      expect(exists(downloadPath), isTrue);
    });

    test('多选时同时删几个，视频目录也删掉', () async {
      await Future.wait([
        for (final entry in entries)
          service.deleteDownload(entry: entry, removeList: true),
      ]);
      expect(service.downloadList, isEmpty);
      expect(exists(entries.first.pageDirPath), isFalse);
    });
  });

  test('暂停时缓存目录已被删掉也不会抛出异常', () async {
    final entry = _create(downloadPath, 1);
    final service = DownloadService()
      ..waitDownloadQueue.add(entry)
      ..curDownload.value = entry;
    Directory(entry.pageDirPath).deleteSync(recursive: true);
    await service.cancelDownload(isDelete: false, downloadNext: false);
    expect(entry.status, DownloadStatus.pause);
  });

  group('失败后接着下载下一个', () {
    late _FakeService service;

    setUp(() => service = _FakeService());

    test('各种失败都会继续', () async {
      service
        ..addWaiting([1, 2, 3, 4, 5, 6, 7, 8])
        ..failUrl.add(1)
        ..failFile.add(3)
        ..failAudio.add(5)
        ..failDanmaku.add(7)
        ..queueDownload(service.entry(1));
      await service.settle();

      expect(service.completed, unorderedEquals([2, 4, 6, 8]));
      // 等待中的都下完后，再从第一个失败的重试一次，不会来回重试
      expect(service.fetched, [1, 2, 3, 4, 5, 6, 8, 1]);
      expect(service.queue, {
        1: DownloadStatus.failPlayUrl,
        3: DownloadStatus.failDownload,
        5: DownloadStatus.failDownloadAudio,
        7: DownloadStatus.failDanmaku,
      });
    });

    test('连续 2 个失败就停下，剩下的保持等待中', () async {
      service
        ..addWaiting([1, 2, 3, 4])
        ..failUrl.addAll([1, 2, 3, 4])
        ..queueDownload(service.entry(1));
      await service.settle();

      expect(service.fetched, [1, 2]);
      expect(service.queue, {
        1: DownloadStatus.failPlayUrl,
        2: DownloadStatus.failPlayUrl,
        3: DownloadStatus.wait,
        4: DownloadStatus.wait,
      });

      // 手动点继续后重新计数
      service.queueDownload(service.entry(3));
      await service.settle();
      expect(service.fetched, [1, 2, 3, 4]);
    });

    test('准备期间手动点了别的条目，失败后不去打断它', () async {
      final hold = service.holdUrl[1] = Completer();
      final holdFile = service.holdFile[3] = Completer();
      service
        ..addWaiting([1, 2, 3])
        ..failUrl.add(1)
        ..queueDownload(service.entry(1));
      await service.settle();
      service.queueDownload(service.entry(3));
      hold.complete();
      await service.settle();

      expect(service.fetched, [1, 3]);
      expect(service.queue, {
        1: DownloadStatus.failPlayUrl,
        2: DownloadStatus.wait,
        // 正等着收到数据
        3: DownloadStatus.getPlayUrl,
      });

      // 手动点的下完后再轮到等待中的
      holdFile.complete();
      service.failUrl.clear();
      await service.settle();
      expect(service.fetched, [1, 3, 2, 1]);
      expect(service.completed, unorderedEquals([1, 2, 3]));
    });

    test('手动点的也失败时，重新计数，接着开始等待中的', () async {
      final hold = service.holdUrl[1] = Completer();
      service
        ..addWaiting([1, 2, 3])
        ..failUrl.addAll([1, 3])
        ..queueDownload(service.entry(1));
      await service.settle();
      service.queueDownload(service.entry(3));
      hold.complete();
      await service.settle();

      expect(service.fetched.take(3), [1, 3, 2]);
      expect(service.completed, [2]);
    });

    test('准备期间手动点的条目被删掉了，仍然接着开始下一个', () async {
      final hold = service.holdUrl[1] = Completer();
      service
        ..addWaiting([1, 2, 3])
        ..failUrl.add(1)
        ..queueDownload(service.entry(1));
      await service.settle();
      final entry = service.entry(3);
      service.queueDownload(entry);
      await service.deleteDownload(
        entry: entry,
        removeQueue: true,
        downloadNext: false,
      );
      hold.complete();
      await service.settle();
      expect(service.fetched.take(2), [1, 2]);
      expect(service.completed, [2]);
    });

    test('暂停不算失败，不会开始下一个', () async {
      service
        ..addWaiting([1, 2])
        ..holdFile[1] = Completer()
        ..queueDownload(service.entry(1));
      await service.settle();
      expect(service.requests, ['video/1']);

      await service.cancelDownload(isDelete: false, downloadNext: false);
      await service.settle();
      expect(service.fetched, [1]);
      expect(service.queue, {
        1: DownloadStatus.pause,
        2: DownloadStatus.wait,
      });
    });

    test('删除正在下载的条目时，只按 downloadNext 决定是否继续', () async {
      service
        ..addWaiting([1, 2])
        ..holdFile[1] = Completer()
        ..queueDownload(service.entry(1));
      await service.settle();

      await service.deleteDownload(
        entry: service.entry(1),
        removeQueue: true,
        downloadNext: false,
      );
      await service.settle();
      expect(service.fetched, [1]);
      expect(service.curDownload.value, isNull);
      expect(service.queue, {2: DownloadStatus.wait});
    });
  });

  group('只缓存音频', () {
    test('不下载弹幕，记录里记着只有音频', () async {
      final service = _FakeService()
        ..failDanmaku.add(1)
        ..addWaiting([1]);
      final entry = service.entry(1)..audioOnly = true;
      await service.queueDownload(entry);
      await service.settle();
      expect(service.completed, [1]);

      final json = jsonDecode(
        File('${entry.entryDirPath}/entry.json').readAsStringSync(),
      );
      expect(json['audio_only'], isTrue);
      expect(
        BiliDownloadEntryInfo.fromJson(json, entry.entryDirPath).audioOnly,
        isTrue,
      );
      final source = FileSource.fromEntry(entry..hasDashAudio = true);
      expect(source.videoSource, '${entry.entryDirPath}/80/video.m4s');
      expect(source.audioSource, isNull);
    });

    test('没有单独的音频文件时说明原因，接着下载下一个', () async {
      final service = _FakeService()
        ..noAudioFile.add(1)
        ..addWaiting([1, 2]);
      await service.queueDownload(service.entry(1)..audioOnly = true);
      await service.settle();
      expect(service.queue, {1: DownloadStatus.noAudioFile});
      expect(service.completed, [2]);
    });

    test('连续几个都没有单独的音频文件，也不影响后面的', () async {
      final service = _FakeService()
        ..noAudioFile.addAll([1, 2, 3])
        ..addWaiting([1, 2, 3, 4]);
      for (final e in service.waitDownloadQueue) {
        e.audioOnly = true;
      }
      await service.queueDownload(service.entry(1));
      await service.settle();
      expect(service.completed, [4]);
      expect(service.queue.values, everyElement(DownloadStatus.noAudioFile));
    });

    test('以前的记录没有新字段，照常读出，按视频和音频播放', () {
      final entry = _create(downloadPath, 1, done: true);
      final json = entry.toJson()
        ..['has_dash_audio'] = true
        ..remove('audio_only')
        ..remove('audio_quality')
        ..remove('prefered_audio_quality')
        ..remove('audio_quality_pithy_description');
      final old = BiliDownloadEntryInfo.fromJson(
        jsonDecode(jsonEncode(json)),
        entry.entryDirPath,
      )..entryDirPath = entry.entryDirPath;
      expect(old.audioOnly, isFalse);
      final source = FileSource.fromEntry(old);
      expect(source.videoSource, '${entry.entryDirPath}/80/video.m4s');
      expect(source.audioSource, '${entry.entryDirPath}/80/audio.m4s');
    });
  });

  group('自定义节点下载失败', () {
    const node = 'cn-sh-ct-01-01.bilivideo.com';
    late _FakeService service;

    setUp(() {
      VideoUtils.customCDNUrl = node;
      service = _FakeService();
    });

    tearDown(() => VideoUtils.customCDNUrl = null);

    test('马上换回接口的地址续传，不算失败', () async {
      service
        ..addWaiting([1, 2, 3])
        ..badNode.addAll(['video/1', 'video/2'])
        ..queueDownload(service.entry(1));
      final entry = service.entry(1);
      File('${entry.entryDirPath}/80/video.m4s')
        ..createSync(recursive: true)
        ..writeAsBytesSync([1]);
      await service.settle();

      // 前两个都从节点失败过，第三个仍会开始，而且还是先用节点
      expect(service.completed, unorderedEquals([1, 2, 3]));
      expect(service.fetched, [1, 1, 2, 2, 3]);
      expect(service.nodeRequests, ['video/1', 'video/2', 'video/3']);
      expect(service.ranges, ['bytes=1-', 'bytes=0-', 'bytes=0-']);
      expect(
        File('${entry.entryDirPath}/80/video.m4s').readAsBytesSync(),
        [1, 2, 3],
      );
    });

    test('只有音频失败时，等视频下完再重试', () async {
      final hold = service.holdFile[1] = Completer();
      service
        ..addWaiting([1])
        ..badNode.add('audio/1')
        ..queueDownload(service.entry(1));
      await service.settle();
      expect(service.fetched, [1]);

      hold.complete();
      await service.settle();
      expect(service.completed, [1]);
      expect(service.fetched, [1, 1]);
      expect(service.nodeRequests, unorderedEquals(['video/1', 'audio/1']));
    });

    test('换了地址还是失败才算失败，不会一直重试', () async {
      service
        ..addWaiting([1, 2])
        ..failFile.add(1)
        ..queueDownload(service.entry(1));
      await service.settle();

      expect(service.completed, [2]);
      // 2 下完后按原来的规则再试一次 1，这次直接不用节点
      expect(service.fetched, [1, 1, 2, 1]);
      expect(service.nodeRequests, ['video/1', 'video/2']);
      expect(service.queue, {1: DownloadStatus.failDownload});
    });

    test('接口的地址刚好就是这个节点时也只重试一次', () async {
      VideoUtils.cdnService = CDNService.baseUrl;
      addTearDown(() => VideoUtils.cdnService = CDNService.backupUrl);
      service
        ..host = node
        ..addWaiting([1])
        ..badNode.add('video/1')
        ..queueDownload(service.entry(1));
      await service.settle();

      expect(service.fetched, [1, 1]);
      expect(service.queue, {1: DownloadStatus.failDownload});
    });

    test('暂停不算节点失败，继续时仍用节点', () async {
      final hold = service.holdFile[1] = Completer();
      service
        ..addWaiting([1])
        ..queueDownload(service.entry(1));
      await service.settle();
      await service.cancelDownload(isDelete: false, downloadNext: false);
      await service.settle();
      expect(service.queue, {1: DownloadStatus.pause});
      expect(service.fetched, [1]);

      hold.complete();
      service.queueDownload(service.entry(1));
      await service.settle();
      expect(service.completed, [1]);
      expect(service.nodeRequests, ['video/1', 'video/1']);
    });

    test('换了别的节点后再试新节点', () async {
      service
        ..addWaiting([1])
        ..failFile.add(1)
        ..queueDownload(service.entry(1));
      await service.settle();
      expect(service.nodeRequests, ['video/1']);

      VideoUtils.customCDNUrl = 'cn-bj-cm-01-01.bilivideo.com';
      service
        ..failFile.clear()
        ..queueDownload(service.entry(1));
      await service.settle();
      expect(service.completed, [1]);
      expect(service.nodeRequests, ['video/1', 'video/1']);
    });
  });

  group('准备期间暂停', () {
    late _FakeService service;

    setUp(() => service = _FakeService()..addWaiting([1, 2]));

    Future<void> pause() =>
        service.cancelDownload(isDelete: false, downloadNext: false);

    const paused = {1: DownloadStatus.pause, 2: DownloadStatus.wait};

    test('获取弹幕时暂停，不会接着获取播放地址', () async {
      final hold = service.holdDanmaku[1] = Completer();
      service.queueDownload(service.entry(1));
      await service.settle();
      await pause();
      hold.complete();
      await service.settle();

      expect(service.queue, paused);
      expect(service.fetched, isEmpty);
    });

    test('获取播放地址时暂停，不会接着下载', () async {
      final hold = service.holdUrl[1] = Completer();
      service.queueDownload(service.entry(1));
      await service.settle();
      expect(service.entry(1).status, DownloadStatus.getPlayUrl);
      await pause();
      expect(service.queue, paused);
      hold.complete();
      await service.settle();

      expect(service.queue, paused);
      expect(service.requests, isEmpty);
    });

    test('暂停后准备失败，仍是暂停，也不会开始下一个', () async {
      final hold = service.holdUrl[1] = Completer();
      service
        ..failUrl.add(1)
        ..queueDownload(service.entry(1));
      await service.settle();
      await pause();
      hold.complete();
      await service.settle();

      expect(service.queue, paused);
      expect(service.fetched, [1]);
    });

    test('暂停后马上点继续，能正常下完', () async {
      final hold = service.holdUrl[1] = Completer();
      service.queueDownload(service.entry(1));
      await service.settle();
      await pause();
      service.queueDownload(service.entry(1));
      hold.complete();
      await service.settle();

      expect(service.fetched.take(2), [1, 1]);
      expect(service.requests, ['video/1', 'video/2']);
      expect(service.completed, unorderedEquals([1, 2]));
    });

    test('准备期间删除，不会再开始下载，也不留下目录', () async {
      final hold = service.holdUrl[1] = Completer();
      final entry = service.entry(1);
      service.queueDownload(entry);
      await service.settle();
      await service.deleteDownload(
        entry: entry,
        removeQueue: true,
        downloadNext: false,
      );
      hold.complete();
      await service.settle();

      expect(service.requests, isEmpty);
      expect(Directory(entry.entryDirPath).existsSync(), isFalse);
      expect(service.queue, {2: DownloadStatus.wait});
    });
  });

  test('继续下载时目录已被删掉，重新建好再下载', () async {
    final service = _FakeService()..addWaiting([1]);
    final entry = service.entry(1);
    Directory(entry.pageDirPath).deleteSync(recursive: true);
    service.queueDownload(entry);
    await service.settle();

    expect(service.completed, [1]);
    expect(File('${entry.entryDirPath}/80/video.m4s').lengthSync(), 3);
    final json = jsonDecode(
      File('${entry.entryDirPath}/entry.json').readAsStringSync(),
    );
    expect(json['is_completed'], isTrue);
  });

  test('同时多次写记录，文件始终完整，也不留下临时文件', () async {
    final entry = _create(downloadPath, 1);
    final file = File('${entry.entryDirPath}/entry.json');
    final service = _FakeService();
    for (var round = 0; round < 50; round++) {
      // 一长一短，重叠时短的后面会留下长的末尾
      final writes = [
        service.updateEntryJson(entry..totalBytes = 123456789),
        service.updateEntryJson(entry..totalBytes = round),
      ];
      await Future.wait(writes);
      final json = jsonDecode(file.readAsStringSync());
      expect(json['total_bytes'], round);
    }
    expect(Directory(entry.entryDirPath).listSync(), hasLength(1));
  });
}
