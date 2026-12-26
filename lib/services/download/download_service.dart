import 'dart:async';
import 'dart:convert' show jsonDecode, jsonEncode;
import 'dart:io' show Directory, File, FileSystemException;

import 'package:PiliPlus/grpc/dm.dart';
import 'package:PiliPlus/http/download.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/sponsor_block.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/models/common/video/base_quality.dart';
import 'package:PiliPlus/models_new/download/bili_download_entry_info.dart';
import 'package:PiliPlus/models_new/download/bili_download_media_file_info.dart';
import 'package:PiliPlus/models_new/pgc/pgc_info_model/episode.dart' as pgc;
import 'package:PiliPlus/models_new/pgc/pgc_info_model/result.dart';
import 'package:PiliPlus/models_new/video/video_detail/data.dart';
import 'package:PiliPlus/models_new/video/video_detail/episode.dart' as ugc;
import 'package:PiliPlus/models_new/video/video_detail/page.dart';
import 'package:PiliPlus/models_new/video/video_play_info/subtitle.dart';
import 'package:PiliPlus/services/download/download_manager.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/cache_manager.dart';
import 'package:PiliPlus/utils/danmaku_utils.dart';
import 'package:PiliPlus/utils/extension/file_ext.dart';
import 'package:PiliPlus/utils/extension/string_ext.dart';
import 'package:PiliPlus/utils/id_utils.dart';
import 'package:PiliPlus/utils/path_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:PiliPlus/utils/subtitle_utils.dart';
import 'package:PiliPlus/utils/video_utils.dart';
import 'package:collection/collection.dart';
import 'package:dio/dio.dart' show Dio;
import 'package:flutter/foundation.dart'
    show kDebugMode, debugPrint, VoidCallback, visibleForTesting;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as path;
import 'package:synchronized/synchronized.dart';

// ref https://github.com/10miaomiao/bilimiao2/blob/master/bilimiao-download/src/main/java/cn/a10miaomiao/bilimiao/download/DownloadService.kt

class DownloadService extends GetxService {
  static const _indexFile = 'index.json';
  static const _maxDanmakuConcurrency = 4;

  /// 连续失败这么多个就不再自动开始下一个：多半是网络问题，
  /// 剩下的保持「等待中」，不要把整个队列都变成失败
  static const _maxFailuresInRow = 2;
  int _failuresInRow = 0;

  /// 每开始准备一个条目时加一，用来认出排队期间有没有开始过别的条目
  int _prepareCount = 0;

  /// 从自定义节点下载失败过的条目（cid → 那个节点），只在内存里。还在用同一个
  /// 节点时，重新获取播放地址就不再用它，换回内置 CDN 选项的地址
  final _failedNodes = <int, String>{};

  /// 当前条目刚因为自定义节点失败，要换地址重试一次
  bool _retryWithoutNode = false;

  /// 每次暂停、取消时加一。[_startDownload] 每个 await 之后和开始时比较，
  /// 变了说明准备期间被暂停或删除了，不再往下走，也不改状态
  int _generation = 0;

  final _downloadLock = Lock();
  final _entryJsonLock = Lock();

  final flagNotifier = SetNotifier();
  final waitDownloadQueue = RxList<BiliDownloadEntryInfo>();
  final downloadList = <BiliDownloadEntryInfo>[];

  int? _curCid;
  int? get curCid => _curCid;
  final curDownload = Rxn<BiliDownloadEntryInfo>();
  void _updateCurStatus(DownloadStatus status) {
    if (curDownload.value != null) {
      curDownload
        ..value!.status = status
        ..refresh();
    }
  }

  DownloadManager? _downloadManager;
  DownloadManager? _audioDownloadManager;

  late Future<void> waitForInitialization;

  var cachePlayInfo = Pref.cachePlayInfo;
  void toggleCachePlayInfo() {
    cachePlayInfo = !cachePlayInfo;
    GStorage.setting.put(SettingBoxKey.cachePlayInfo, cachePlayInfo);
  }

  @override
  void onInit() {
    super.onInit();
    initDownloadList();
  }

  void initDownloadList() {
    waitForInitialization = _readDownloadList();
  }

  Future<void> _readDownloadList() async {
    downloadList.clear();
    for (final root in [await _getDownloadPath(), ?legacyDownloadPath]) {
      // 目录可能在读取途中被用户用「文件」App 删掉
      try {
        await for (final dir in Directory(root).list()) {
          if (dir is Directory) {
            downloadList.addAll(await _readDownloadDirectory(dir));
          }
        }
      } catch (e) {
        if (kDebugMode) debugPrint('read download dir: $e');
      }
    }
    // 新旧目录里可能有同一个视频：先留下载完的，其次留新目录里的。
    // 桌面端更改缓存路径后，队列里排在前面的是原来目录的，不能这样去重
    if (legacyDownloadPath != null) {
      final cids = <int>{};
      downloadList.retainWhere((e) => cids.add(e.cid));
      waitDownloadQueue.retainWhere((e) => cids.add(e.cid));
    }
    downloadList.sort((a, b) => b.timeUpdateStamp.compareTo(a.timeUpdateStamp));
  }

  @pragma('vm:notify-debugger-on-exception')
  Future<List<BiliDownloadEntryInfo>> _readDownloadDirectory(
    Directory pageDir,
  ) async {
    final result = <BiliDownloadEntryInfo>[];

    if (!pageDir.existsSync()) {
      return result;
    }

    try {
      await for (final entryDir in pageDir.list()) {
        if (entryDir is Directory) {
          final entryDirPath = entryDir.path;
          final entryFile = File(path.join(entryDirPath, PathUtils.entryName));
          if (entryFile.existsSync()) {
            try {
              final entryJson = await entryFile.readAsString();
              final entry =
                  BiliDownloadEntryInfo.fromJson(
                      jsonDecode(entryJson),
                      entryDirPath,
                    )
                    ..pageDirPath = pageDir.path
                    ..entryDirPath = entryDirPath;
              if (entry.isCompleted) {
                result.add(entry);
              } else {
                waitDownloadQueue.add(entry..status = DownloadStatus.wait);
              }
            } catch (e) {
              if (kDebugMode) debugPrint('read $entryDirPath: $e');
            }
          }
        }
      }
    } catch (e) {
      if (kDebugMode) debugPrint('read ${pageDir.path}: $e');
    }

    return result;
  }

  void downloadVideo({
    required Part page,
    VideoDetailData? videoDetail,
    ugc.EpisodeItem? videoArc,
    required VideoQuality videoQuality,
    required AudioQuality audioQuality,
    SeasonInfo? seasonInfo,
    required bool audioOnly,
  }) {
    final cid = page.cid!;
    if (downloadList.indexWhere((e) => e.cid == cid) != -1) {
      return;
    }
    if (waitDownloadQueue.indexWhere((e) => e.cid == cid) != -1) {
      return;
    }
    final pageData = PageInfo(
      cid: cid,
      page: page.page!,
      from: page.from,
      part: page.part,
      vid: page.vid,
      hasAlias: false,
      tid: 0,
      width: 0,
      height: 0,
      rotate: 0,
      downloadTitle: '视频已缓存完成',
      downloadSubtitle: videoDetail?.title ?? videoArc!.title,
    );
    final currentTime = DateTime.now().millisecondsSinceEpoch;
    final entry = BiliDownloadEntryInfo(
      mediaType: 2,
      hasDashAudio: false,
      audioOnly: audioOnly,
      isCompleted: false,
      totalBytes: 0,
      downloadedBytes: 0,
      title: videoDetail?.title ?? videoArc!.title!,
      typeTag: videoQuality.code.toString(),
      cover: (videoDetail?.pic ?? videoArc!.cover!).http2https,
      preferedVideoQuality: videoQuality.code,
      preferedAudioQuality: audioQuality.code,
      qualityPithyDescription: videoQuality.desc,
      audioQualityPithyDescription: audioQuality.desc,
      guessedTotalBytes: 0,
      totalTimeMilli: (page.duration ?? 0) * 1000,
      danmakuCount:
          videoDetail?.stat?.danmaku ?? videoArc?.arc?.stat?.danmaku ?? 0,
      timeUpdateStamp: currentTime,
      timeCreateStamp: currentTime,
      canPlayInAdvance: true,
      interruptTransformTempFile: false,
      avid: videoDetail?.aid ?? videoArc!.aid!,
      spid: 0,
      seasonId: null,
      ep: null,
      source: null,
      bvid: videoDetail?.bvid ?? videoArc!.bvid!,
      ownerId: videoDetail?.owner?.mid ?? videoArc?.arc?.author?.mid,
      ownerName: videoDetail?.owner?.name ?? videoArc?.arc?.author?.name,
      pageData: pageData,
      seasonInfo: seasonInfo,
    );
    _createDownload(entry);
  }

  void downloadBangumi({
    required int index,
    required PgcInfoModel pgcItem,
    required pgc.EpisodeItem episode,
    required VideoQuality quality,
    required AudioQuality audioQuality,
    required bool audioOnly,
  }) {
    final cid = episode.cid!;
    if (downloadList.indexWhere((e) => e.cid == cid) != -1) {
      return;
    }
    if (waitDownloadQueue.indexWhere((e) => e.cid == cid) != -1) {
      return;
    }
    final currentTime = DateTime.now().millisecondsSinceEpoch;
    final source = SourceInfo(
      avId: episode.aid!,
      cid: cid,
    );
    final ep = EpInfo(
      avId: source.avId,
      page: index,
      danmaku: source.cid,
      cover: episode.cover!,
      episodeId: episode.id!,
      index: episode.title!,
      indexTitle: episode.longTitle ?? '',
      showTitle: episode.showTitle,
      from: episode.from ?? 'bangumi',
      seasonType: pgcItem.type ?? (episode.from == 'pugv' ? -1 : 0),
      width: 0,
      height: 0,
      rotate: 0,
      link: episode.link ?? '',
      bvid: episode.bvid ?? IdUtils.av2bv(source.avId),
      sortIndex: index,
    );
    final entry = BiliDownloadEntryInfo(
      mediaType: 2,
      hasDashAudio: false,
      audioOnly: audioOnly,
      isCompleted: false,
      totalBytes: 0,
      downloadedBytes: 0,
      title: pgcItem.seasonTitle ?? pgcItem.title ?? '',
      typeTag: quality.code.toString(),
      cover: episode.cover!,
      preferedVideoQuality: quality.code,
      preferedAudioQuality: audioQuality.code,
      qualityPithyDescription: quality.desc,
      audioQualityPithyDescription: audioQuality.desc,
      guessedTotalBytes: 0,
      totalTimeMilli:
          (episode.duration ?? 0) *
          (episode.from == 'pugv' ? 1000 : 1), // pgc millisec,, pugv sec
      danmakuCount: pgcItem.stat?.danmaku ?? 0,
      timeUpdateStamp: currentTime,
      timeCreateStamp: currentTime,
      canPlayInAdvance: true,
      interruptTransformTempFile: false,
      spid: 0,
      seasonId: pgcItem.seasonId!.toString(),
      bvid: episode.bvid ?? IdUtils.av2bv(source.avId),
      avid: source.avId,
      ep: ep,
      source: source,
      ownerId: pgcItem.upInfo?.mid,
      ownerName: pgcItem.upInfo?.uname,
      pageData: null,
    );
    _createDownload(entry);
  }

  Future<void> _createDownload(BiliDownloadEntryInfo entry) async {
    final entryDir = await _getDownloadEntryDir(entry);
    final entryDirPath = entryDir.path;
    await _writeEntryJson(entryDirPath, entry);
    entry
      ..pageDirPath = entryDir.parent.path
      ..entryDirPath = entryDirPath
      ..status = DownloadStatus.wait;
    waitDownloadQueue.add(entry);
    if (curDownload.value?.status.isDownloading != true) {
      queueDownload(entry);
    }
  }

  Future<Directory> _getDownloadEntryDir(BiliDownloadEntryInfo entry) async {
    late final String dirName;
    late final String pageDirName;
    if (entry.ep case final ep?) {
      dirName = 's_${entry.seasonId}';
      pageDirName = ep.episodeId.toString();
    } else if (entry.pageData case final page?) {
      dirName = entry.avid.toString();
      pageDirName = 'c_${page.cid}';
    }
    final pageDir = Directory(
      path.join(await _getDownloadPath(), dirName, pageDirName),
    );
    if (!pageDir.existsSync()) {
      await pageDir.create(recursive: true);
    }
    return pageDir;
  }

  static Future<String> _getDownloadPath() async {
    final dir = Directory(downloadPath);
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    return dir.path;
  }

  Future<void> queueDownload(BiliDownloadEntryInfo entry) {
    return _downloadLock.synchronized(() {
      _failuresInRow = 0;
      return _prepareDownload(entry);
    });
  }

  /// 失败后自动开始 [entry]。失败的条目还在准备时，用户可能已经点了别的条目，
  /// 那一条排在前面，轮到这里时它已经开始了，不能再把它挤成暂停
  Future<void> _queueAfterFailure(BiliDownloadEntryInfo entry) {
    final count = _prepareCount;
    return _downloadLock.synchronized(() async {
      if (count == _prepareCount) await _prepareDownload(entry);
    });
  }

  Future<void> _prepareDownload(BiliDownloadEntryInfo entry) async {
    // 排队期间被删除了
    if (!waitDownloadQueue.contains(entry)) return;
    _prepareCount++;
    await _downloadManager?.cancel(isDelete: false);
    await _audioDownloadManager?.cancel(isDelete: false);
    _downloadManager = null;
    _audioDownloadManager = null;
    _retryWithoutNode = false;
    if (curDownload.value case final curEntry?) {
      if (curEntry.status.isDownloading) {
        curEntry.status = .pause;
      }
    }

    _curCid = entry.cid;
    curDownload.value = entry;
    waitDownloadQueue.refresh();
    await _startDownload(entry);
  }

  Future<bool> downloadDanmaku({
    required BiliDownloadEntryInfo entry,
    bool isUpdate = false,
  }) async {
    final cid = entry.pageData?.cid ?? entry.source?.cid;
    if (cid == null) return false;
    final danmakuFile = File(
      path.join(entry.entryDirPath, PathUtils.danmakuName),
    );
    if (isUpdate || !danmakuFile.existsSync()) {
      try {
        if (!isUpdate) {
          _updateCurStatus(DownloadStatus.getDanmaku);
        }
        final seg = (entry.totalTimeMilli / DmUtils.segLength).ceil();
        if (seg <= 0) {
          throw StateError('Invalid danmaku segment count: $seg');
        }

        final danmaku = (await DmGrpc.dmSegMobile(
          cid: cid,
          segmentIndex: 1,
        )).data;
        for (var start = 2; start <= seg; start += _maxDanmakuConcurrency) {
          final end = start + _maxDanmakuConcurrency - 1;
          final responses = await Future.wait([
            for (var index = start; index <= seg && index <= end; index++)
              DmGrpc.dmSegMobile(cid: cid, segmentIndex: index),
          ]);
          for (final response in responses) {
            danmaku.elems.addAll(response.data.elems);
          }
          responses.clear();
        }
        await danmakuFile.writeAsBytes(danmaku.writeToBuffer());

        return true;
      } catch (e) {
        if (kDebugMode) SmartDialog.showToast(e.toString());
        return false;
      }
    }
    return true;
  }

  Future<bool> _downloadCover({
    required BiliDownloadEntryInfo entry,
  }) async {
    try {
      final filePath = path.join(entry.entryDirPath, PathUtils.coverName);
      if (File(filePath).existsSync()) {
        return true;
      }
      final file = (await CacheManager.manager.getFileFromCache(
        entry.cover,
      ))?.file;
      if (file != null) {
        await file.copy(filePath);
      } else {
        await Request.dio.download(entry.cover, filePath);
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> updateSegments(BiliDownloadEntryInfo entry) {
    if (entry.pageData != null) {
      return updateUgcSegments(entry);
    } else {
      return updatePgcSegmentsAndVolume(entry);
    }
  }

  Future<bool> updateUgcSegments(BiliDownloadEntryInfo entry) async {
    final res = await SponsorBlock.getSkipSegments(
      bvid: entry.bvid,
      cid: entry.pageData!.cid,
    );
    if (res case Success(:final response)) {
      if (response.isNotEmpty) {
        entry.segments = response;
        await _updateBiliDownloadEntryJson(entry);
      }
      return true;
    }
    return false;
  }

  Future<bool> updatePgcSegmentsAndVolume(BiliDownloadEntryInfo entry) async {
    final ep = entry.ep;
    if (ep == null) return false;
    final res = await VideoHttp.videoUrl(
      avid: entry.avid,
      bvid: entry.bvid,
      cid: entry.cid,
      seasonId: entry.seasonId,
      epid: ep.episodeId,
      qn: entry.preferedVideoQuality,
      tryLook: false,
      videoType: switch (ep.from) {
        'pugv' => .pugv,
        _ => .pgc,
      },
      voiceBalance: true,
    );
    if (res case Success(:final response)) {
      bool needsUpdate = false;

      final clipInfoList = response.clipInfoList;
      if (clipInfoList != null && clipInfoList.isNotEmpty) {
        entry.segments = clipInfoList;
        needsUpdate = true;
      }

      final volume = response.volume;
      if (volume != null) {
        entry.volume = volume;
        needsUpdate = true;
      }

      if (needsUpdate) {
        await _updateBiliDownloadEntryJson(entry);
      }
      return true;
    }
    return false;
  }

  Future<bool> updatePlayInfo(BiliDownloadEntryInfo entry) async {
    try {
      final pageData = entry.pageData;
      if (pageData == null) return true;
      final res = await VideoHttp.playInfo(
        bvid: entry.bvid,
        cid: pageData.cid,
      );
      if (res case Success(:final response)) {
        bool needsUpdate = false;

        final viewPoints = response.viewPoints;
        if (viewPoints != null && viewPoints.isNotEmpty) {
          entry.viewPoints = viewPoints;
          needsUpdate = true;
        }

        final subtitles =
            response.subtitle?.subtitles ??
            (!Accounts.main.isLogin
                ? DmGrpc.dmViewToSubtitle(
                    (await DmGrpc.dmView(
                      entry.avid,
                      pageData.cid,
                    )).dataOrNull,
                  )
                : null);

        if (subtitles != null && subtitles.isNotEmpty) {
          entry.subtitles = subtitles
              .map((e) => e.toLocal(entry.entryDirPath))
              .toList();
          needsUpdate = true;
          Future.wait(subtitles.map((sub) => _downloadSubtitle(entry, sub)));
        }

        if (needsUpdate) {
          await _updateBiliDownloadEntryJson(entry);
        }

        return true;
      }
      return false;
    } catch (e, s) {
      if (kDebugMode) debugPrint('$e\n\n$s');
      return false;
    }
  }

  Future<void> _downloadSubtitle(
    BiliDownloadEntryInfo entry,
    Subtitle sub,
  ) async {
    try {
      final bytes = await SubtitleUtils.getSubtitle(sub.subtitleUrl!);
      if (bytes == null) return;
      final file = File(sub.toPath(entry.entryDirPath));
      if (!file.existsSync()) await file.create(recursive: true);
      file.writeAsBytes(bytes);
    } catch (e, s) {
      if (kDebugMode) debugPrint('$e\n\n$s');
    }
  }

  Future<bool> updateVolume(BiliDownloadEntryInfo entry) {
    if (entry.pageData != null) {
      return updateUgcVolume(entry);
    } else {
      return updatePgcSegmentsAndVolume(entry);
    }
  }

  Future<bool> updateUgcVolume(BiliDownloadEntryInfo entry) async {
    assert(entry.ep == null);
    final res = await VideoHttp.videoUrl(
      avid: entry.avid,
      bvid: entry.bvid,
      cid: entry.cid,
      qn: entry.preferedVideoQuality,
      tryLook: false,
      videoType: .ugc,
      voiceBalance: true,
    );
    if (res case Success(:final response)) {
      final volume = response.volume;
      if (volume != null) {
        entry.volume = volume;
        await _updateBiliDownloadEntryJson(entry);
      }
      return true;
    }
    return false;
  }

  Future<bool> updateSeasonInfo(
    BiliDownloadEntryInfo entry, {
    bool refresh = false,
  }) {
    if (entry.pageData != null) {
      return updateUgcSeasonInfo(entry, refresh: refresh);
    } else {
      return Future.syncValue(true);
    }
  }

  void refreshIfUpdated(bool isSuccess) {
    if (isSuccess) flagNotifier.refresh();
  }

  Future<bool> updateUgcSeasonInfo(
    BiliDownloadEntryInfo entry, {
    bool refresh = false,
  }) async {
    assert(entry.ep == null);
    try {
      final bvid = entry.bvid;
      final res = await VideoHttp.videoIntro(bvid: bvid);
      if (res case Success(:final response)) {
        if (response.hasSeason) {
          int indexInSeason = 0;
          for (final section in response.ugcSeason!.sections!) {
            for (final episode in section.episodes!) {
              if (episode.bvid == bvid) {
                entry.seasonInfo = response.seasonInfo(indexInSeason);
                await _updateBiliDownloadEntryJson(entry);
                if (refresh) flagNotifier.refresh();
                return true;
              }
              indexInSeason++;
            }
          }
        }
        return true;
      }
    } catch (_) {
      if (kDebugMode) rethrow;
    }
    return false;
  }

  /// 和 [getMediaInfo] 一样，测试时换成假的，不发网络请求
  @visibleForTesting
  Dio? get downloadDio => null;

  @visibleForTesting
  Future<BiliDownloadMediaInfo> getMediaInfo(
    BiliDownloadEntryInfo entry, {
    required bool applyCustomCDN,
  }) => DownloadHttp.getVideoUrl(
    entry: entry,
    ep: entry.ep,
    source: entry.source,
    pageData: entry.pageData,
    applyCustomCDN: applyCustomCDN,
  );

  Future<void> _startDownload(BiliDownloadEntryInfo entry) async {
    final generation = _generation;
    bool isStale() => generation != _generation;
    try {
      // 缓存目录可能被用户用「文件」App 删掉了，重新建好再继续
      final entryDir = Directory(entry.entryDirPath);
      if (!entryDir.existsSync()) {
        await entryDir.create(recursive: true);
        await _updateBiliDownloadEntryJson(entry);
        if (isStale()) return;
      }

      // 只缓存音频的不下载弹幕
      final hasDanmaku = entry.audioOnly || await downloadDanmaku(entry: entry);
      if (isStale()) return;
      if (!hasDanmaku) {
        _onFailed(DownloadStatus.failDanmaku);
        return;
      }

      // ugc segments
      if (entry.pageData != null && Pref.enableSponsorBlock) {
        updateUgcSegments(entry);
      }

      _updateCurStatus(DownloadStatus.getPlayUrl);

      final noSegmentBefore = entry.segments == null;
      final noVolumeBefore = entry.volume == null;

      final qaBefore = entry.preferedVideoQuality;
      final failedNode = _failedNodes[entry.cid];
      final mediaFileInfo = await getMediaInfo(
        entry,
        applyCustomCDN:
            failedNode == null || failedNode != VideoUtils.activeCustomHost,
      );
      if (isStale()) return;
      if (qaBefore != entry.preferedVideoQuality) waitDownloadQueue.refresh();

      // pgc segments, volume
      if ((noSegmentBefore && entry.segments != null) ||
          (noVolumeBefore && entry.volume != null)) {
        await _updateBiliDownloadEntryJson(entry);
        if (isStale()) return;
      }

      final videoDir = Directory(path.join(entry.entryDirPath, entry.typeTag));
      if (!videoDir.existsSync()) {
        await videoDir.create(recursive: true);
      }

      final mediaJsonFile = File(path.join(videoDir.path, _indexFile));
      await _removeStalePartialFiles(mediaJsonFile, videoDir, mediaFileInfo);
      await Future.wait([
        mediaJsonFile.writeAsString(jsonEncode(mediaFileInfo.toJson())),
        _downloadCover(entry: entry),
        if (cachePlayInfo) updatePlayInfo(entry),
      ]);

      // 从这里到建好下载器之间不能有 await
      if (isStale() || curDownload.value?.cid != entry.cid) {
        return;
      }

      switch (mediaFileInfo) {
        case Type1 mediaFileInfo:
          final first = mediaFileInfo.segmentList.first;
          _downloadManager = DownloadManager(
            url: first.url,
            path: path.join(videoDir.path, PathUtils.videoNameType1),
            onReceiveProgress: _onReceive,
            onDone: _onDone,
            dio: downloadDio,
          );
          break;
        case Type2 mediaFileInfo:
          _downloadManager = DownloadManager(
            url: mediaFileInfo.video.first.baseUrl,
            path: path.join(videoDir.path, PathUtils.videoNameType2),
            onReceiveProgress: _onReceive,
            onDone: _onDone,
            dio: downloadDio,
          );
          final audio = mediaFileInfo.audio;
          if (audio != null && audio.isNotEmpty) {
            _audioDownloadManager = DownloadManager(
              url: audio.first.baseUrl,
              path: path.join(videoDir.path, PathUtils.audioNameType2),
              onReceiveProgress: null,
              onDone: _onAudioDone,
              dio: downloadDio,
            );
          }
          late final first = mediaFileInfo.video.first;
          entry.pageData
            ?..width = first.width
            ..height = first.height;
          entry.ep
            ?..width = first.width
            ..height = first.height;
          _updateBiliDownloadEntryJson(entry);
          break;
        default:
          break;
      }
    } catch (e, s) {
      if (kDebugMode) {
        debugPrint('get download url error: $e\n\n$s');
      }
      if (!isStale()) {
        _onFailed(e is DownloadStatus ? e : DownloadStatus.failPlayUrl);
      }
    }
  }

  /// 删除条目时取消下载，状态也会变成 failDownload，要排除
  static bool _isFailed(DownloadManager? manager) =>
      manager != null &&
      manager.status == DownloadStatus.failDownload &&
      !manager.isCancelled;

  /// 下载失败时调用（暂停和取消不算）：用的是自定义节点就记下来。写文件失败
  /// （例如存储空间满）和节点无关。已经记过的不再重试，否则接口给的地址刚好也是
  /// 这个节点时会一直重试下去
  void _noteNodeFailure(DownloadManager manager, Object error) {
    final cid = _curCid;
    final node = VideoUtils.activeCustomHost;
    if (cid == null ||
        node == null ||
        error is FileSystemException ||
        !VideoUtils.usesCustomCDN(manager.url) ||
        _failedNodes[cid] == node) {
      return;
    }
    _failedNodes[cid] = node;
    _retryWithoutNode = true;
  }

  /// 当前条目下载失败（暂停和取消不算）：接着开始下一个等待中的。
  /// 是自定义节点的问题时先换地址重试，不算失败
  void _onFailed(DownloadStatus status) {
    _updateCurStatus(status);
    if (_retryWithoutNode) {
      if (curDownload.value case final entry?) {
        _queueAfterFailure(entry);
        return;
      }
    }
    // 视频本来就没有单独的音频，和网络无关，不算连续失败
    if (status != .noAudioFile && ++_failuresInRow >= _maxFailuresInRow) return;
    if (_firstWaiting case final entry?) {
      // 可能正在 _downloadLock 里，不能 await，否则会死锁
      _queueAfterFailure(entry);
    }
  }

  BiliDownloadEntryInfo? get _firstWaiting =>
      waitDownloadQueue.firstWhereOrNull((e) => e.status == .wait);

  /// 续传时重新获取的播放地址可能是另一条流（编码、音质或文件大小变了），
  /// 这时已下载的部分不能接着用，否则会拼成一个损坏的文件。
  static Future<void> _removeStalePartialFiles(
    File mediaJsonFile,
    Directory videoDir,
    BiliDownloadMediaInfo newInfo,
  ) async {
    if (!mediaJsonFile.existsSync()) {
      return;
    }
    BiliDownloadMediaInfo? oldInfo;
    try {
      final json = jsonDecode(await mediaJsonFile.readAsString());
      oldInfo = switch (newInfo) {
        Type1() => Type1.fromJson(json),
        Type2() => Type2.fromJson(json),
        _ => null,
      };
    } catch (_) {}
    final (sameVideo, sameAudio) = isSameMediaStream(oldInfo, newInfo);
    if (!sameVideo) {
      await File(path.join(videoDir.path, PathUtils.videoNameType1)).tryDel();
      await File(path.join(videoDir.path, PathUtils.videoNameType2)).tryDel();
    }
    if (!sameAudio) {
      await File(path.join(videoDir.path, PathUtils.audioNameType2)).tryDel();
    }
  }

  /// 返回 (视频是同一条流, 音频是同一条流)
  @visibleForTesting
  static (bool, bool) isSameMediaStream(
    BiliDownloadMediaInfo? oldInfo,
    BiliDownloadMediaInfo newInfo,
  ) {
    bool sameFile(Type2File? a, Type2File? b) =>
        a?.id == b?.id &&
        a?.codecid == b?.codecid &&
        a?.bandwidth == b?.bandwidth;
    return switch ((oldInfo, newInfo)) {
      (Type1 a, Type1 b) => (
        a.segmentList.firstOrNull?.bytes == b.segmentList.firstOrNull?.bytes &&
            a.segmentList.firstOrNull?.order ==
                b.segmentList.firstOrNull?.order,
        true,
      ),
      (Type2 a, Type2 b) => (
        sameFile(a.video.firstOrNull, b.video.firstOrNull),
        sameFile(a.audio?.firstOrNull, b.audio?.firstOrNull),
      ),
      _ => (false, false),
    };
  }

  /// 下载途中好几处会写同一个 entry.json，有的不等写完。两次写入重叠时内容会混在
  /// 一起，文件就坏了，下次启动这个缓存会从列表里消失。所以排队写，并且先写临时
  /// 文件再换上去，写到一半被杀也还留着原来那份
  Future<void> _writeEntryJson(
    String entryDirPath,
    BiliDownloadEntryInfo entry,
  ) => _entryJsonLock.synchronized(() async {
    final entryPath = path.join(entryDirPath, PathUtils.entryName);
    final tmpFile = File('$entryPath.tmp');
    await tmpFile.writeAsString(jsonEncode(entry.toJson()));
    await tmpFile.rename(entryPath);
  });

  @visibleForTesting
  Future<void> updateEntryJson(BiliDownloadEntryInfo entry) =>
      _updateBiliDownloadEntryJson(entry);

  Future<void> _updateBiliDownloadEntryJson(BiliDownloadEntryInfo entry) async {
    try {
      await _writeEntryJson(entry.entryDirPath, entry);
    } on FileSystemException catch (e) {
      // 缓存目录被用户删掉时，不能让暂停、完成等后续步骤也跟着中断
      if (kDebugMode) debugPrint('update entry json: $e');
    }
  }

  void _onReceive(int progress, int total) {
    if (curDownload.value case final entry?) {
      if (progress == 0 && total != 0) {
        _updateBiliDownloadEntryJson(entry..totalBytes = total);
      }
      entry
        ..downloadedBytes = progress
        ..status = DownloadStatus.downloading;
      curDownload.refresh();
    }
  }

  void _onDone([Object? error]) {
    if (error != null) {
      if (_isFailed(_downloadManager)) {
        _noteNodeFailure(_downloadManager!, error);
        _onFailed(DownloadStatus.failDownload);
      } else {
        _updateCurStatus(_downloadManager?.status ?? DownloadStatus.pause);
      }
      return;
    }

    final status = switch (_audioDownloadManager?.status) {
      DownloadStatus.downloading => DownloadStatus.audioDownloading,
      DownloadStatus.failDownload => DownloadStatus.failDownloadAudio,
      _ => _downloadManager?.status ?? DownloadStatus.pause,
    };
    _updateCurStatus(status);

    if (curDownload.value case final curEntryInfo?) {
      curEntryInfo.downloadedBytes = curEntryInfo.totalBytes;
      if (status == DownloadStatus.completed) {
        _completeDownload();
      } else {
        _updateBiliDownloadEntryJson(curEntryInfo);
        // 视频下完之前音频就已经失败了
        if (status == DownloadStatus.failDownloadAudio) _onFailed(status);
      }
    }
  }

  void _onAudioDone([Object? error]) {
    // 视频还没下完时先记下来，等视频下完再重试
    if (error != null && _isFailed(_audioDownloadManager)) {
      _noteNodeFailure(_audioDownloadManager!, error);
    }
    if (_downloadManager?.status == DownloadStatus.completed) {
      if (error == null) {
        _completeDownload();
      } else if (_isFailed(_audioDownloadManager)) {
        _onFailed(DownloadStatus.failDownloadAudio);
      } else {
        _updateCurStatus(_audioDownloadManager?.status ?? DownloadStatus.pause);
      }
    }
  }

  Future<void> _completeDownload() async {
    final entry = curDownload.value;
    if (entry == null) {
      return;
    }
    entry
      ..downloadedBytes = entry.totalBytes
      ..isCompleted = true;
    await _updateBiliDownloadEntryJson(entry);
    waitDownloadQueue.remove(entry);
    downloadList.insert(0, entry);
    flagNotifier.refresh();
    _curCid = null;
    curDownload.value = null;
    _downloadManager = null;
    _audioDownloadManager = null;
    nextDownload();
  }

  /// 先找等待中的，没有再取第一个（失败或暂停的）
  void nextDownload() {
    if (_firstWaiting ?? waitDownloadQueue.firstOrNull case final entry?) {
      queueDownload(entry);
    }
  }

  Future<void> deleteDownload({
    required BiliDownloadEntryInfo entry,
    bool removeList = false,
    bool removeQueue = false,
    bool refresh = true,
    bool downloadNext = true,
  }) async {
    if (removeList) {
      downloadList.remove(entry);
    }
    if (removeQueue) {
      waitDownloadQueue.remove(entry);
    }
    if (curDownload.value?.cid == entry.cid) {
      await cancelDownload(
        isDelete: true,
        downloadNext: downloadNext,
      );
    }
    await Directory(entry.entryDirPath).tryDel(recursive: true);
    // 不带 recursive，只删得掉空目录：这个分P可能已经被用户在「文件」App 里删了，
    // 视频目录里剩下的是别的分P
    await Directory(entry.pageDirPath).tryDel();
    if (refresh) {
      flagNotifier.refresh();
    }
  }

  Future<void> deletePage({
    required String pageDirPath,
    bool refresh = true,
  }) async {
    await Directory(pageDirPath).tryDel(recursive: true);
    downloadList.removeWhere((e) => e.pageDirPath == pageDirPath);
    if (refresh) {
      flagNotifier.refresh();
    }
  }

  Future<void> cancelDownload({
    required bool isDelete,
    bool downloadNext = true,
  }) async {
    _generation++;
    await _downloadManager?.cancel(isDelete: isDelete);
    await _audioDownloadManager?.cancel(isDelete: isDelete);
    _downloadManager = null;
    _audioDownloadManager = null;
    if (!isDelete) {
      final entry = curDownload.value;
      if (entry != null) {
        await _updateBiliDownloadEntryJson(entry);
      }
    }
    if (isDelete) {
      _curCid = null;
      curDownload.value = null;
    } else {
      _updateCurStatus(DownloadStatus.pause);
    }
    if (downloadNext) {
      nextDownload();
    }
  }
}

typedef SetNotifier = Set<VoidCallback>;

extension SetNotifierExt on SetNotifier {
  void refresh() {
    for (final i in this) {
      i();
    }
  }
}
