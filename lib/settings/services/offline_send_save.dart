import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:otzaria/core/messages/report_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/utils/file/desktop_save_target.dart';
import 'package:otzaria/utils/file/file_picker_directory_history.dart';
import 'package:otzaria/utils/file/atomic_file_publication.dart';
import 'package:otzaria/utils/file/save_file_with_extension.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// מעל גודל זה הקובץ מועתק בזרימה: דיאלוג השמירה של המערכת מקבל רק את כל
/// הבייטים בזיכרון.
const int maxInMemoryScriptBytes = 32 * 1024 * 1024;

const String _directoryPurpose = 'reports.export-script';

/// שומר את [script] במקום שהמשתמש בוחר; false כשביטל.
Future<bool> saveOfflineSendScript(
  BuildContext context,
  File script, {
  int maxInMemoryBytes = maxInMemoryScriptBytes,
}) async {
  final fileName = p.basename(script.path);
  final extension = p.extension(fileName).substring(1);
  final title = context.settingsText('בחר מיקום לשמירת סקריפט השליחה');

  final String? path;
  if (await script.length() <= maxInMemoryBytes) {
    final bytes = await script.readAsBytes();
    final downloads = await getDownloadsDirectory();
    if (!context.mounted) return false;
    path = await saveFileWithExtension(
      context: context,
      dialogTitle: title,
      fileName: fileName,
      initialDirectory: downloads?.path,
      extension: extension,
      bytes: bytes,
      directoryPurpose: _directoryPurpose,
    );
  } else {
    if (!context.mounted) return false;
    UiSnack.showWarning(ReportMessages.offlineScriptIsLarge);
    if (Platform.isAndroid || Platform.isIOS) return _share(context, script);
    final target = await chooseDesktopSaveTarget(
      context: context,
      fileName: fileName,
      extension: extension,
      dialogTitle: title,
      directoryPurpose: _directoryPurpose,
    );
    if (target == null) return false;
    await publishFileAtomically(
      target: target,
      producer: (stagingPath) => script.copy(stagingPath),
    );
    await FilePickerDirectoryHistory.remember(
      _directoryPurpose,
      p.dirname(target.path),
    );
    path = target.path;
  }
  if (path == null) return false;
  // קובץ .sh נשמר ללא הרשאת הרצה; מוסיפים אותה כדי שאפשר יהיה להפעילו ישירות.
  if (extension == 'sh' && (Platform.isLinux || Platform.isMacOS)) {
    await Process.run('chmod', ['+x', path]);
  }
  return true;
}

/// במובייל גיליון השיתוף מקבל נתיב, ולכן קובץ גדול אינו עובר בזיכרון.
Future<bool> _share(BuildContext context, File script) async {
  final box = context.findRenderObject() as RenderBox?;
  final result = await SharePlus.instance.share(
    ShareParams(
      files: [XFile(script.path, mimeType: 'application/octet-stream')],
      sharePositionOrigin: box == null
          ? null
          : box.localToGlobal(Offset.zero) & box.size,
    ),
  );
  return result.status != ShareResultStatus.dismissed;
}
