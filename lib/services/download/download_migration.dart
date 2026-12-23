import 'dart:convert' show jsonDecode;
import 'dart:io';

import 'package:PiliPlus/utils/path_utils.dart';
import 'package:flutter/foundation.dart' show kDebugMode, debugPrint;
import 'package:path/path.dart' as path;

/// 把离线缓存从 [oldPath] 搬到 [newPath]，返回这次启动使用的缓存目录
/// `downloadPath`，以及还留有旧缓存、要一起读取的目录 `legacyPath`
/// （全部搬完时为 null）。
///
/// 两个目录在同一个卷上，只用 rename：几十 GB 也是瞬间完成，中途被杀也只会停在
/// 「已搬」或「没搬」。搬不动的留在原处，下次启动再试；不会抛出异常。
Future<({String downloadPath, String? legacyPath})> migrateDownloadDir({
  required String oldPath,
  required String newPath,
}) async {
  final oldDir = Directory(oldPath);
  final newDir = Directory(newPath);
  if (oldDir.existsSync()) {
    try {
      if (newDir.existsSync()) {
        await _merge(oldDir, newDir);
      } else {
        await newDir.parent.create(recursive: true);
        await oldDir.rename(newPath);
      }
    } catch (e) {
      _log(e);
    }
  }
  try {
    await newDir.create(recursive: true);
  } catch (e) {
    // 新位置用不了，这次继续用旧位置
    _log(e);
    return (downloadPath: oldPath, legacyPath: null);
  }
  return (
    downloadPath: newPath,
    legacyPath: oldDir.existsSync() ? oldPath : null,
  );
}

/// 新位置已经有内容时，按「视频目录/分P目录」逐个搬
Future<void> _merge(Directory from, Directory to, {bool isRoot = true}) async {
  for (final entity in await from.list(followLinks: false).toList()) {
    final target = path.join(to.path, path.basename(entity.path));
    try {
      final type = FileSystemEntity.typeSync(target, followLinks: false);
      if (type == FileSystemEntityType.notFound) {
        await entity.rename(target);
      } else if (entity is Directory &&
          type == FileSystemEntityType.directory) {
        if (isRoot) {
          await _merge(entity, Directory(target), isRoot: false);
        } else if (!await _isCompleted(target) &&
            await _isCompleted(entity.path)) {
          await _swap(entity.path, target);
        }
        // 两边都有时新位置的优先，旧的留在原处，不覆盖也不删除
      }
    } catch (e) {
      _log(e);
    }
  }
  try {
    // 不带 recursive：只删得掉空目录
    await from.delete();
  } catch (_) {}
}

/// 旧位置的下载完了、新位置的没有：对调，两份都保留
Future<void> _swap(String oldEntry, String newEntry) async {
  final aside = '$oldEntry.partial';
  await Directory(newEntry).rename(aside);
  try {
    await Directory(oldEntry).rename(newEntry);
  } catch (_) {
    await Directory(aside).rename(newEntry);
    rethrow;
  }
  await Directory(aside).rename(oldEntry);
}

Future<bool> _isCompleted(String entryDir) async {
  try {
    final json = jsonDecode(
      await File(path.join(entryDir, PathUtils.entryName)).readAsString(),
    );
    return json['is_completed'] == true &&
        File(
          path.join(
            entryDir,
            json['type_tag'],
            json['media_type'] == 1
                ? PathUtils.videoNameType1
                : PathUtils.videoNameType2,
          ),
        ).existsSync();
  } catch (_) {
    return false;
  }
}

void _log(Object e) {
  if (kDebugMode) debugPrint('migrate download dir: $e');
}
