import 'dart:io';
import 'dart:typed_data';

import 'package:PiliPlus/pages/setting/models/model.dart';
import 'package:PiliPlus/pages/setting/models/play_settings.dart';
import 'package:PiliPlus/utils/ios/foldable_helper.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

const _folded = Size(466, 678);
const _unfolded = Size(669, 951);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('switch_item_test');
    Hive.init(tempDir.path);
    // 在内存里读写，testWidgets 里也能等到写入完成
    GStorage.setting = await Hive.openBox('setting', bytes: Uint8List(0));
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  setUp(() async {
    await GStorage.setting.clear();
    IOSFoldableHelper.debugIsIPhone = true;
  });

  tearDown(() => IOSFoldableHelper.debugIsIPhone = false);

  /// 播放设置里跟随【横屏适配】的两项
  List<SwitchModel> followingSwitches() => playSettings
      .whereType<SwitchModel>()
      .where((e) => e.subtitle == '未手动设置时跟随【横屏适配】')
      .toList();

  void setSize(WidgetTester tester, Size size) => tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;

  Future<void> pumpSwitches(WidgetTester tester) async {
    setSize(tester, _folded);
    addTearDown(tester.view.reset);
    final settings = followingSwitches();
    expect(settings.map((e) => e.setKey), [
      SettingBoxKey.horizontalSeasonPanel,
      SettingBoxKey.horizontalMemberPage,
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(children: [for (final e in settings) e.widget]),
        ),
      ),
    );
  }

  List<bool> values(WidgetTester tester) => tester
      .widgetList<Switch>(find.byType(Switch))
      .map((e) => e.value)
      .toList();

  testWidgets('没手动设过时，设置页开着开合，开关跟着变', (tester) async {
    await pumpSwitches(tester);
    expect(values(tester), [false, false]);

    setSize(tester, _unfolded);
    await tester.pump();
    expect(values(tester), [true, true]);

    setSize(tester, _folded);
    await tester.pump();
    expect(values(tester), [false, false]);
    // 只是显示跟着变，没有写入设置
    expect(
      GStorage.setting.containsKey(SettingBoxKey.horizontalSeasonPanel),
      isFalse,
    );
  });

  testWidgets('手动设过的开合后不变，展开时点一下是关掉', (tester) async {
    await pumpSwitches(tester);
    setSize(tester, _unfolded);
    await tester.pump();

    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(values(tester), [false, true]);
    expect(GStorage.setting.get(SettingBoxKey.horizontalSeasonPanel), isFalse);

    setSize(tester, _folded);
    await tester.pump();
    setSize(tester, _unfolded);
    await tester.pump();
    expect(values(tester), [false, true]);
  });
}
