import 'dart:convert';
import 'dart:io';

import 'package:PiliPlus/models_new/download/bili_download_entry_info.dart';
import 'package:PiliPlus/services/download/download_service.dart';
import 'package:PiliPlus/utils/path_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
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

    test('旧目录不存在时不影响新目录', () async {
      legacyDownloadPath = '${dir.path}/missing';
      _create(downloadPath, 1, done: true);
      expect((await read()).downloadList, hasLength(1));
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
}
