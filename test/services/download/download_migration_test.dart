import 'dart:convert';
import 'dart:io';

import 'package:PiliPlus/services/download/download_migration.dart';
import 'package:PiliPlus/services/logger.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory root;
  late String oldPath;
  late String newPath;

  setUp(() {
    root = Directory.systemTemp.createTempSync('download_migration_test');
    oldPath = '${root.path}/Library/Application Support/download';
    newPath = '${root.path}/Documents/download';
    Directory('${root.path}/Documents').createSync(recursive: true);
  });

  tearDown(() async {
    // 有的用例把目录改成了只读
    await Process.run('chmod', ['-R', 'u+rwx', root.path]);
    root.deleteSync(recursive: true);
  });

  /// 建一个分P目录，[mark] 写进视频文件，用来认出是哪一份
  void addEntry(String base, String entry, String mark, {bool done = true}) {
    File('$base/$entry/80/video.m4s')
      ..createSync(recursive: true)
      ..writeAsStringSync(mark);
    File('$base/$entry/entry.json').writeAsStringSync(
      jsonEncode({'media_type': 2, 'type_tag': '80', 'is_completed': done}),
    );
  }

  String? video(String base, String entry) {
    final file = File('$base/$entry/80/video.m4s');
    return file.existsSync() ? file.readAsStringSync() : null;
  }

  Future<({String downloadPath, String? legacyPath})> migrate() =>
      migrateDownloadDir(oldPath: oldPath, newPath: newPath);

  test('没有旧缓存时只建好新目录', () async {
    expect(await migrate(), (downloadPath: newPath, legacyPath: null));
    expect(Directory(newPath).existsSync(), isTrue);
    expect(Directory(oldPath).existsSync(), isFalse);
  });

  test('新目录不存在时整个搬过去', () async {
    addEntry(oldPath, '1/c_11', 'a');
    addEntry(oldPath, 's_2/22', 'b', done: false);

    expect(await migrate(), (downloadPath: newPath, legacyPath: null));
    expect(video(newPath, '1/c_11'), 'a');
    expect(video(newPath, 's_2/22'), 'b');
    expect(Directory(oldPath).existsSync(), isFalse);

    // 之后每次启动都不再动它
    expect(await migrate(), (downloadPath: newPath, legacyPath: null));
    expect(video(newPath, '1/c_11'), 'a');
  });

  test('新目录已有内容时逐个搬，不覆盖也不删除同名的旧缓存', () async {
    addEntry(newPath, '1/c_11', 'new');
    addEntry(oldPath, '1/c_11', 'old');
    addEntry(oldPath, '1/c_12', 'p2');
    addEntry(oldPath, '3/c_31', 'other');

    expect(await migrate(), (downloadPath: newPath, legacyPath: oldPath));
    expect(video(newPath, '1/c_11'), 'new');
    expect(video(oldPath, '1/c_11'), 'old');
    expect(video(newPath, '1/c_12'), 'p2');
    expect(video(newPath, '3/c_31'), 'other');
    expect(Directory('$oldPath/3').existsSync(), isFalse);
  });

  test('新位置的没下载完、旧的已下载完时对调，两份都在', () async {
    addEntry(newPath, '1/c_11', 'partial', done: false);
    addEntry(oldPath, '1/c_11', 'full');

    expect(await migrate(), (downloadPath: newPath, legacyPath: oldPath));
    expect(video(newPath, '1/c_11'), 'full');
    expect(video(oldPath, '1/c_11'), 'partial');
  });

  test('全部搬完后删掉旧的空目录', () async {
    addEntry(newPath, '1/c_11', 'a');
    addEntry(oldPath, '1/c_12', 'b');

    expect(await migrate(), (downloadPath: newPath, legacyPath: null));
    expect(Directory(oldPath).existsSync(), isFalse);
  });

  test('整个搬失败时旧缓存还能读到，下次启动再搬', () async {
    addEntry(oldPath, '1/c_11', 'a');
    final parent = Directory(oldPath).parent.path;
    await Process.run('chmod', ['a-w', parent]);

    expect(await migrate(), (downloadPath: newPath, legacyPath: oldPath));
    expect(video(oldPath, '1/c_11'), 'a');

    await Process.run('chmod', ['u+w', parent]);
    expect(await migrate(), (downloadPath: newPath, legacyPath: null));
    expect(video(newPath, '1/c_11'), 'a');
  }, skip: Platform.isWindows);

  test('有的搬不动时不影响其他的，旧缓存仍在', () async {
    addEntry(newPath, '9/c_91', 'new');
    addEntry(newPath, '1/c_10', 'new');
    addEntry(oldPath, '1/c_11', 'stuck');
    addEntry(oldPath, '2/c_21', 'ok');
    await Process.run('chmod', ['a-w', '$oldPath/1']);

    expect(await migrate(), (downloadPath: newPath, legacyPath: oldPath));
    expect(video(oldPath, '1/c_11'), 'stuck');
    expect(video(newPath, '2/c_21'), 'ok');
  }, skip: Platform.isWindows);

  test('新位置不能用时继续用旧位置', () async {
    addEntry(oldPath, '1/c_11', 'a');
    // 同名的普通文件挡住了目录
    File(newPath).writeAsStringSync('x');

    expect(await migrate(), (downloadPath: oldPath, legacyPath: null));
    expect(video(oldPath, '1/c_11'), 'a');
    expect(File(newPath).readAsStringSync(), 'x');
  });

  group('日志移出 Documents', () {
    late String from;
    late String to;
    File log(String dir) => File('$dir/.pili_logs.json');

    setUp(() {
      from = '${root.path}/Documents';
      to = '${root.path}/Library/Application Support';
      Directory(to).createSync(recursive: true);
    });

    test('旧日志搬过去', () async {
      log(from).writeAsStringSync('old');
      await LoggerUtils.moveLogs(from: from, to: to);
      expect(log(from).existsSync(), isFalse);
      expect(log(to).readAsStringSync(), 'old');
    });

    test('新位置已有日志时删掉旧的', () async {
      log(from).writeAsStringSync('old');
      log(to).writeAsStringSync('new');
      await LoggerUtils.moveLogs(from: from, to: to);
      expect(log(from).existsSync(), isFalse);
      expect(log(to).readAsStringSync(), 'new');
    });

    test('没有旧日志时什么都不做', () async {
      await LoggerUtils.moveLogs(from: from, to: to);
      expect(log(to).existsSync(), isFalse);
    });
  });
}
