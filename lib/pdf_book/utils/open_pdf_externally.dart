import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/core/external_link_launcher.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';

typedef ExternalFileLauncher = Future<bool> Function(
  Uri uri, {
  BuildContext? context,
});

/// "פתיחה בקורא PDF של המחשב" בתפריט הימני של ספר PDF (#8505). null כשאין מה
/// לפתוח: לא במחשב, לא ספר PDF, או שאין קובץ כזה בדיסק. [resolvedPath] — הקובץ
/// שהקורא פתח בפועל, כשהוא שונה מהנתיב שבספר.
///
/// היציאה לתוכנה אחרת עוברת דרך [launchExternalUrl], ולכן במצב סייפר היא
/// דורשת סיסמה כמו כל קישור חיצוני.
AppContextMenuEntry? openPdfExternallyMenuEntry(
  BuildContext context,
  Book book, {
  String? resolvedPath,
  ExternalFileLauncher launch = launchExternalUrl,
  VoidCallback? onError,
}) {
  if (kIsWeb || !(Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
    return null;
  }
  if (book is! PdfBook) return null;
  final path = resolvedPath ?? book.path;
  if (path.isEmpty || !File(path).existsSync()) return null;
  return AppContextMenuEntry(
    label: context.settingsText('פתיחה בקורא PDF של המחשב'),
    icon: FluentIcons.open_24_regular,
    onTap: () async {
      // url_launcher זורק כשהפתיחה נכשלה (בלינוקס תמיד, ב-Windows חוץ מ"אין
      // תוכנה משויכת"), ולא רק מחזיר false.
      bool opened;
      try {
        opened = await launch(Uri.file(path), context: context);
      } catch (_) {
        opened = false;
      }
      if (opened) return;
      if (onError != null) {
        onError();
      } else {
        UiSnack.showError(CommonMessages.cannotOpenBook(book.title));
      }
    },
  );
}
