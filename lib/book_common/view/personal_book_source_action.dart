import 'dart:async';
import 'dart:io';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/widgets/navigation/responsive_action_bar.dart';
import 'package:url_launcher/url_launcher.dart';

String? _sourcePath(Book book) {
  if (!book.isPersonalBook) return null;
  final path = book.filePath;
  if (path != null && path.trim().isNotEmpty) return path;
  if (book is FileBook && book.path.trim().isNotEmpty) return book.path;
  return null;
}

/// פותח את קובץ המקור האישי בשיוך מערכת ההפעלה, גם כשהקורא מציג המרה שלו.
ActionButtonData? buildPersonalBookSourceAction(
  BuildContext context,
  Book book,
) {
  // url_launcher תומך ב-file: בשולחן העבודה בלבד.
  if (!Platform.isWindows && !Platform.isMacOS && !Platform.isLinux) {
    return null;
  }
  final path = _sourcePath(book);
  if (path == null) return null;
  return ActionButtonData(
    widget: const SizedBox.shrink(),
    icon: FluentIcons.open_24_regular,
    tooltip: context.settingsText('פתח ביישום ברירת המחדל'),
    onPressed: () {
      if (!context.mounted) return;
      unawaited(_openSource(path, AppWindowKeys.of(context)));
    },
  );
}

/// אותה פעולה בתפריט ההקשר של הספרייה.
AppContextMenuEntry? buildPersonalBookSourceMenuEntry(
  BuildContext context,
  Book book,
) {
  final action = buildPersonalBookSourceAction(context, book);
  if (action == null) return null;
  return AppContextMenuEntry(
    label: action.tooltip!,
    icon: action.icon,
    onTap: action.onPressed,
  );
}

Future<void> _openSource(String path, AppWindowKeys window) async {
  try {
    final file = File(path);
    if (!await file.exists()) {
      UiSnack.showError(
        LibraryMessages.personalBookSourceMissing,
        window: window,
      );
      return;
    }
    final opened = await launchUrl(
      Uri.file(file.absolute.path, windows: Platform.isWindows),
      mode: LaunchMode.externalApplication,
    );
    if (!opened) {
      UiSnack.showError(
        LibraryMessages.personalBookSourceOpenFailed,
        window: window,
      );
    }
  } catch (error, stackTrace) {
    debugPrint('פתיחת קובץ מקור אישי נכשלה: $error\n$stackTrace');
    UiSnack.showError(
      LibraryMessages.personalBookSourceOpenFailed,
      window: window,
    );
  }
}
