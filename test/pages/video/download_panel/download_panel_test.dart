import 'dart:io';

import 'package:PiliPlus/models/common/video/base_quality.dart';
import 'package:PiliPlus/models_new/download/bili_download_entry_info.dart';
import 'package:PiliPlus/models_new/video/video_detail/data.dart';
import 'package:PiliPlus/models_new/video/video_detail/episode.dart' as ugc;
import 'package:PiliPlus/models_new/video/video_detail/page.dart';
import 'package:PiliPlus/pages/video/controller.dart';
import 'package:PiliPlus/pages/video/download_panel/view.dart';
import 'package:PiliPlus/pages/video/introduction/ugc/controller.dart';
import 'package:PiliPlus/services/download/download_service.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter/foundation.dart' show DiagnosticLevel;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

class _FakeService extends DownloadService {
  /// 开始缓存的分 P 和是不是只缓存音频
  final added = <(int, bool)>[];

  @override
  // ignore: must_call_super
  void onInit() => waitForInitialization = Future.value();

  @override
  void downloadVideo({
    required Part page,
    VideoDetailData? videoDetail,
    ugc.EpisodeItem? videoArc,
    required VideoQuality videoQuality,
    required AudioQuality audioQuality,
    SeasonInfo? seasonInfo,
    required bool audioOnly,
  }) => added.add((page.cid!, audioOnly));
}

class _FakeEntry extends Fake implements BiliDownloadEntryInfo {
  _FakeEntry(this.cid, {required this.audioOnly, this.isCompleted = true});

  @override
  final int cid;

  @override
  bool audioOnly;

  @override
  bool isCompleted;
}

class _FakeVideoDetail extends Fake implements VideoDetailController {
  @override
  String toString({DiagnosticLevel minLevel = DiagnosticLevel.info}) => '';
}

class _FakeUgcIntro extends Fake implements UgcIntroController {
  @override
  int get partIndex => 0;

  @override
  final indexNotifier = ValueNotifier(null);

  @override
  String toString({DiagnosticLevel minLevel = DiagnosticLevel.info}) => '';
}

void main() {
  late Directory dir;
  late _FakeService service;
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('download_panel_test');
    Hive.init(dir.path);
    GStorage.setting = await Hive.openBox('setting');
  });

  tearDownAll(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  setUp(() => Get.put<DownloadService>(service = _FakeService()));
  tearDown(Get.reset);

  ugc.EpisodeItem episode(String title, List<int> cids) => ugc.EpisodeItem(
    aid: cids.first,
    bvid: 'BV1xx411c7mD',
    // 一集的 cid 就是第 1 个分 P 的
    cid: cids.first,
    title: title,
    pages: [for (final cid in cids) Part(cid: cid, page: 1, part: 'P$cid')],
  );

  Future<Set<int>> open(
    WidgetTester tester, {
    List<BiliDownloadEntryInfo> cached = const [],
  }) async {
    service.downloadList.addAll(cached);
    final cidSet = {for (final e in cached) e.cid};
    await tester.pumpWidget(
      GetMaterialApp(
        navigatorObservers: [FlutterSmartDialog.observer],
        builder: FlutterSmartDialog.init(),
        home: Scaffold(
          body: DownloadPanel(
            index: -1,
            videoDetail: VideoDetailData(),
            episodes: [
              episode('多个分P', [11, 12, 13]),
              episode('单个', [21]),
            ],
            scrollController: ScrollController(),
            videoDetailController: _FakeVideoDetail(),
            heroTag: '',
            ugcIntroController: _FakeUgcIntro(),
            cidSet: cidSet,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return cidSet;
  }

  Future<void> confirm(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认'));
    await tester.pumpAndSettle();
  }

  testWidgets('第 1 个分 P 缓存过，「缓存全部分 P」照样缓存其他的', (tester) async {
    final cidSet = await open(
      tester,
      cached: [_FakeEntry(11, audioOnly: false)],
    );
    await confirm(tester, find.text('多个分P'));
    expect(service.added, [(12, false), (13, false)]);
    expect(cidSet, {11, 12, 13});
  });

  testWidgets('「缓存全部」也一样，不会每个都提示', (tester) async {
    await open(tester, cached: [_FakeEntry(11, audioOnly: true)]);
    await confirm(tester, find.text('缓存全部'));
    expect(service.added, [(12, false), (13, false), (21, false)]);
    expect(find.textContaining('已经缓存了'), findsNothing);
  });

  testWidgets('缓存过音频的再缓存视频，说明原因；反过来也一样', (tester) async {
    await open(tester, cached: [_FakeEntry(21, audioOnly: true)]);
    await tester.tap(find.text('单个'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('已经缓存了音频'), findsOne);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.textContaining('已经缓存了音频'), findsNothing);

    // 同一种的不提示，右下角已经有图标
    await tester.tap(find.byTooltip('只缓存音频'));
    await tester.tap(find.text('单个'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('已经缓存了'), findsNothing);

    service.downloadList.single.audioOnly = false;
    await tester.tap(find.text('单个'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('已经缓存了视频'), findsOne);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(service.added, isEmpty);
  });

  testWidgets('还没缓存完的，提示里也说清楚', (tester) async {
    await open(
      tester,
      cached: [_FakeEntry(21, audioOnly: true, isCompleted: false)],
    );
    await tester.tap(find.text('单个'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('正在缓存音频，要改成缓存视频'), findsOne);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  testWidgets('在「查看缓存」里删掉后，回来就能重新缓存', (tester) async {
    await open(tester, cached: [_FakeEntry(21, audioOnly: true)]);
    await tester.tap(find.text('查看缓存'));
    await tester.pumpAndSettle();
    service.downloadList.clear();
    Get.back();
    await tester.pumpAndSettle();
    await tester.tap(find.text('单个'));
    await tester.pumpAndSettle();
    expect(service.added, [(21, false)]);
  });

  testWidgets('打开「只缓存音频」后缓存的是音频', (tester) async {
    await open(tester);
    await tester.tap(find.byTooltip('只缓存音频'));
    await tester.tap(find.text('单个'));
    await tester.pumpAndSettle();
    expect(service.added, [(21, true)]);
  });
}
