import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/widgets.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

import '../models/daf_reader_actions.dart';
import '../models/daf_reader_geometry.dart';

/// שמות וסמלים משותפים לסרגל הקורא ולסרגל הצף של צורת הדף, כדי שאותה פעולה
/// תיקרא בשניהם באותו שם.
abstract final class DafToolbarLabels {
  static const bookView = 'תצוגת ספר';
  static const commentaryPane = 'מפרשים, קישורים והערות';
  static const copy = 'העתק';
  static const print = 'הדפסה';

  /// תיאור תצוגת ספר כשהחלון צר מכדי להציג כפולות.
  static const spreadsNeedWiderWindow = 'תצוגת ספר זמינה בחלון רחב יותר';

  static String layout(DafBookLayout layout) => switch (layout) {
    DafBookLayout.single => 'גלילה רציפה',
    DafBookLayout.cover => 'כפולות עם שער נפרד',
    DafBookLayout.pairs => 'כפולות מהעמוד הראשון',
  };

  static IconData layoutIcon(DafBookLayout layout) => switch (layout) {
    DafBookLayout.single => FluentIcons.document_one_page_multiple_24_regular,
    DafBookLayout.cover => OtzariaIcons.book_24_regular,
    DafBookLayout.pairs => OtzariaIcons.book_open_medium_lines_24_regular,
  };

  static String printKind(DafPrintKind kind) => switch (kind) {
    DafPrintKind.page => 'הדפס עמוד נוכחי',
    DafPrintKind.spread => 'הדפס כפולה נוכחית',
    DafPrintKind.range => 'הדפס טווח עמודים',
  };

  static IconData printIcon(DafPrintKind kind) => switch (kind) {
    DafPrintKind.page => OtzariaIcons.document_print_24_regular,
    DafPrintKind.spread => OtzariaIcons.book_print_24_regular,
    DafPrintKind.range => FluentIcons.print_24_regular,
  };
}
