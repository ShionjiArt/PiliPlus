import 'dart:io';

import 'package:PiliPlus/utils/extension/file_ext.dart';
import 'package:PiliPlus/utils/json_file_handler.dart';
import 'package:PiliPlus/utils/path_utils.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:catcher_2/utils/log_printer.dart';
import 'package:flutter/foundation.dart';
import 'package:logger/logger.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

final logger = Logger(
  filter: ProductionFilter(),
  printer: PrettyLogPrinter(
    dateTimeFormat: PrettyLogPrinter.toEncodableFallback,
  ),
  level: kDebugMode ? .trace : .warning,
);

abstract final class LoggerUtils {
  static const _fileName = '.pili_logs.json';

  static File? _logFile;

  static Future<File> getLogsPath() async {
    if (_logFile != null) return _logFile!;

    // iOS 的 Documents 在「文件」App 里看得到，而网络错误的日志会带完整的请求
    // 地址（HttpException 的 uri），里面可能有 access_key，所以不放在那里
    final String dir = Platform.isIOS
        ? appSupportDirPath
        : (await getApplicationDocumentsDirectory()).path;
    final String filename = p.join(dir, _fileName);
    final File file = File(filename);
    if (!file.existsSync()) {
      await file.create(recursive: true);
    }
    return _logFile = file;
  }

  /// 把旧版本留在 [from] 目录的日志移到 [to]，那里已有日志时直接删掉旧的
  static Future<void> moveLogs({
    required String from,
    required String to,
  }) async {
    final old = File(p.join(from, _fileName));
    if (!old.existsSync()) return;
    final target = p.join(to, _fileName);
    try {
      if (!File(target).existsSync()) {
        await old.rename(target);
        return;
      }
    } catch (e) {
      if (kDebugMode) debugPrint('move logs: $e');
    }
    await old.tryDel();
  }

  static Future<bool> clearLogs() async {
    try {
      if (Pref.enableLog) {
        await JsonFileHandler.add(
          (raf) => raf.setPosition(0).then((raf) => raf.truncate(0)),
        );
      } else {
        final file = await getLogsPath();
        await file.writeAsBytes(const [], flush: true);
      }
    } catch (e) {
      // if (kDebugMode) debugPrint('Error clearing file: $e');
      return false;
    }
    return true;
  }
}
