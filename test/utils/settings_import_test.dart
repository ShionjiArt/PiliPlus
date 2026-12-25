import 'dart:convert';
import 'dart:io';

import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

/// 关于页「导入设置」和 WebDAV 恢复：选错文件时不能动原来的设置
void main() {
  late Directory dir;

  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('settings_import_test');
    Hive.init(dir.path);
    GStorage.setting = await Hive.openBox<dynamic>('setting');
    GStorage.video = await Hive.openBox<dynamic>('video');
  });

  setUp(() async {
    await GStorage.setting.clear();
    await GStorage.video.clear();
    await GStorage.setting.putAll({'theme': 1, 'customCDNUrl': 'old'});
    await GStorage.video.putAll({'speed': 1.5});
  });

  tearDownAll(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  void expectUnchanged() {
    expect(GStorage.setting.toMap(), {'theme': 1, 'customCDNUrl': 'old'});
    expect(GStorage.video.toMap(), {'speed': 1.5});
  }

  for (final (name, json) in <(String, Map<String, dynamic>)>[
    // 导出的登录信息和设置都是 .json，挨在一起，很容易选错
    ('登录信息', {'12345': <String, dynamic>{'cookies': <String, dynamic>{}}}),
    ('空的', {}),
    ('缺 video', {'setting': <String, dynamic>{'theme': 2}}),
    ('缺 setting', {'video': <String, dynamic>{'speed': 2.0}}),
    ('类型不对', {'setting': 'x', 'video': <dynamic>[]}),
  ]) {
    test('导入的文件不对（$name）：报错，原来的设置还在', () async {
      await expectLater(
        () => GStorage.importAllJsonSettings(json),
        throwsA(anything),
      );
      // 等可能还在进行的清空、写入都结束
      await Future.wait([GStorage.setting.flush(), GStorage.video.flush()]);
      expectUnchanged();

      // WebDAV 恢复走这里
      await expectLater(
        () => GStorage.importAllSettings(jsonEncode(json)),
        throwsA(anything),
      );
      await Future.wait([GStorage.setting.flush(), GStorage.video.flush()]);
      expectUnchanged();
    });
  }

  test('文件正确：整个换成导入的设置，导出再导入不变', () async {
    final backup = GStorage.exportAllSettings();
    await GStorage.importAllJsonSettings({
      'setting': <String, dynamic>{'theme': 2},
      'video': <String, dynamic>{},
    });
    expect(GStorage.setting.toMap(), {'theme': 2});
    expect(GStorage.video.toMap(), isEmpty);

    await GStorage.importAllSettings(backup);
    expectUnchanged();
  });
}
