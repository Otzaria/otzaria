import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:otzaria/core/ui_snack.dart' show navigatorKey;
import 'package:otzaria/settings/services/safer_mode_guard.dart';
import 'package:otzaria/utils/file/file_picker_dialog_options.dart';

Future<void> _pendingExtensionRepair = Future<void>.value();

/// שומר קובץ דרך דיאלוג המערכת ומבטיח שהנתיב מקבל את הסיומת המבוקשת.
///
/// מחזיר את מיקום הקובץ שנשמר, או `null` אם המשתמש ביטל.
/// [canSave] מאמת בעלות מחדש לפני פתיחת הבורר כשחלונית המקור יכולה להתחלף.
///
/// [fileName] חייב לכלול את הסיומת — הדיאלוג גוזר ממנה את סיומת ברירת המחדל
/// (`type`/`allowedExtensions` של `saveFile` אינם מועברים הלאה ב-file_picker).
Future<String?> saveFileWithExtension({
  required String fileName,
  required String extension,
  required Uint8List bytes,
  String? dialogTitle,
  String? initialDirectory,
  String? directoryPurpose,
  BuildContext? context,
  bool Function()? canSave,
}) async {
  final effectiveContext = context ?? navigatorKey.currentContext;
  if (canSave?.call() == false) return null;
  if (effectiveContext != null && !effectiveContext.mounted) return null;
  // לפני ההמתנה: הבעלים הוא החלון שביקש, גם אם הפוקוס עבר בינתיים.
  final windowsOptions = modalWindowsOptions(effectiveContext);
  if (effectiveContext != null &&
      !await verifySaferModePassword(effectiveContext)) {
    return null;
  }
  if (effectiveContext != null && !effectiveContext.mounted) return null;
  return withFilePickerOwner(
    effectiveContext,
    (picker) async {
      if (canSave?.call() == false) return null;
      final uri = await picker.saveFile(
        dialogTitle: dialogTitle,
        fileName: fileName,
        initialDirectory: initialDirectory,
        bytes: bytes,
        mimeType: 'application/octet-stream',
        windowsOptions: windowsOptions,
        linuxOptions: kModalLinuxOptions,
      );
      if (uri == null) return null;
      // ב-Android אין נתיב מקומי לתקן; הזיכרון של בוררי desktop אינו מופעל.
      if (uri.scheme != 'file') return uri.toString();
      return ensureFileExtension(uri.toFilePath(), extension);
    },
    directoryPurpose: directoryPurpose,
  );
}

/// אם הקובץ שנכתב ב-[path] חסר את הסיומת [extension] — משנה את שמו בהתאם.
///
/// מחזיר את הנתיב הסופי של הקובץ (המקורי אם הסיומת כבר קיימת).
Future<String> ensureFileExtension(String path, String extension) async {
  final normalizedExtension = extension.replaceFirst(RegExp(r'^\.+'), '');
  if (normalizedExtension.isEmpty) {
    throw ArgumentError.value(extension, 'extension', 'Must not be empty');
  }
  final suffix = '.${normalizedExtension.toLowerCase()}';
  if (path.toLowerCase().endsWith(suffix)) return path;

  // כל החלונות באותו isolate; מקורות שונים יכולים לבחור אותו יעד ממוספר.
  final previous = _pendingExtensionRepair;
  final completed = Completer<void>();
  _pendingExtensionRepair = completed.future;
  try {
    await previous;
    final file = File(path);
    if (!await file.exists()) return path;

    // The system picker approved the path it returned, not a second target
    // with an appended extension. Never silently replace that other file.
    var target = '$path.$normalizedExtension';
    var collisionIndex = 1;
    while (await File(target).exists()) {
      target = '$path (${collisionIndex++}).$normalizedExtension';
    }
    await file.rename(target);
    return target;
  } finally {
    completed.complete();
  }
}
