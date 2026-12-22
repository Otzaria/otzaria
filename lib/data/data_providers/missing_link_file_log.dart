import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/data/data_providers/book_database_resolver.dart';
import 'package:otzaria/models/links.dart';

/// רושם ב-errors.txt מפרש שקובץ המקור שלו חסר, פעם אחת לכל ספר יעד.
/// הרשומה מזהה איזה מסד וספר נבחרו, ומאפשרת לאבחן דיווח בלי מסד המשתמש.
class MissingLinkFileLog {
  static final Set<String> _reported = {};

  @visibleForTesting
  static FutureOr<void> Function(Map<String, String?> details)?
  reportForTesting;

  @visibleForTesting
  static void resetForTesting() {
    _reported.clear();
    reportForTesting = null;
  }

  static Future<void> record({
    required Link link,
    required ResolvedDbBookRecord resolved,
    required bool viaLegacyTitle,
  }) async {
    try {
      final book = resolved.book;
      final key = '${resolved.source.wireKey}|${book.id}';
      if ((kDebugMode && reportForTesting == null) ||
          _reported.length >= 20 ||
          !_reported.add(key)) {
        return;
      }
      final filePath = book.filePath;
      final parentExists = filePath == null
          ? null
          : await File(filePath).parent.exists();
      final details = <String, String?>{
        'Link target': link.path2,
        'Link index': link.index2.toString(),
        'Link source': link.targetSource.wireKey,
        'Link categoryId': link.targetCategoryId?.toString(),
        'Link bookId': link.targetBookId?.toString(),
        'Link fileType': link.targetFileType,
        'Resolved source': resolved.source.wireKey,
        'Resolved by legacy title': viaLegacyTitle.toString(),
        'Resolved book': '${book.id} "${book.title}"',
        'Resolved categoryId': book.categoryId.toString(),
        'Resolved fileType': book.fileType,
        'Resolved isPersonal': book.isPersonal.toString(),
        'File path': filePath,
        'Parent folder exists': parentExists?.toString(),
      };
      final report = reportForTesting;
      if (report != null) {
        await report(details);
      } else {
        ErrorLogFile.appendInBackground(
          title: 'Commentary file missing',
          error: 'Linked book file does not exist',
          details: details,
        );
      }
    } catch (_) {
      // כשל ברישום אינו משנה את תוכן המפרש המוצג.
    }
  }
}
