import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:file_picker_darwin/file_picker_darwin.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:otzaria/core/windowing/dialog_owner.dart';
import 'package:otzaria/utils/file/file_picker_directory_history.dart';
import 'package:windows_file_picker/windows_file_picker.dart';

export 'file_picker_directory_history.dart'
    show FilePickerDirectoryHistory, pluginFilePickerPurpose;

/// דיאלוגי המערכת נפתחים מודאליים מעל חלון האפליקציה. ההגדרה נפרדת לכל
/// פלטפורמה, ושתיהן חייבות להיקבע יחד — אחרת הדיאלוג מודאלי רק באחת מהן.
/// ב-Windows הבעלים הוא החלון של [context] (או הפעיל), ולא החלון שבחזית.
WindowsOptions modalWindowsOptions([BuildContext? context]) =>
    FilePickerWindowsOptions(
      lockParentWindow: true,
      parentWindowHandle: DialogOwner.hwnd(context: context),
    );

const kModalLinuxOptions = LinuxOptions(lockParentWindow: true);

/// מריץ את [action] עם בורר שבעליו הוא החלון של [context]. ב-macOS זה בורר
/// משלו לכל בקשה; חלון שנסגר בינתיים מבטל את הבקשה, כמו ב-Windows.
Future<T?> withFilePickerOwner<T>(
  BuildContext? context,
  Future<T?> Function(FilePickerPlatform picker) action, {
  String? directoryPurpose,
  bool rememberDirectoryOnSuccess = true,
  VoidCallback? checkAccess,
}) async {
  if (context != null && !context.mounted) return null;
  final purpose = Platform.isWindows || Platform.isLinux || Platform.isMacOS
      ? directoryPurpose
      : null;
  final initialDirectory = purpose == null
      ? null
      : await FilePickerDirectoryHistory.read(purpose);
  // אימות התיקייה ממתין ל-I/O; החלון חייב עדיין להיות קיים לפני פתיחת הבורר.
  if (context != null && !context.mounted) return null;
  if (Platform.isWindows &&
      context != null &&
      DialogOwner.hwnd(context: context) == null) {
    return null;
  }
  checkAccess?.call();
  final viewId = context == null ? null : View.maybeOf(context)?.viewId;
  Future<T?> invoke(FilePickerPlatform delegate) async {
    if (purpose == null) return action(delegate);
    final picker = DirectoryRememberingFilePicker(
      delegate: delegate,
      purpose: purpose,
      initialDirectory: initialDirectory,
    );
    final result = await action(picker);
    if (result != null && rememberDirectoryOnSuccess) {
      await picker.rememberSelection();
    }
    return result;
  }

  if (!Platform.isMacOS || viewId == null) {
    return invoke(FilePickerPlatform.instance);
  }
  try {
    return await invoke(FilePickerDarwin(viewId: viewId));
  } on PlatformException catch (e) {
    if (e.code == 'window_not_found') return null;
    rethrow;
  }
}
