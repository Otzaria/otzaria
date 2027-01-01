import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/widgets.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

import '../models/daf_reader_actions.dart';

/// שמות וסמלים משותפים לסרגל הקורא ולסרגל הצף של צורת הדף, כדי שאותה פעולה
/// תיקרא בשניהם באותו שם.
abstract final class DafToolbarLabels {
  static const copy = 'העתק';
  static const print = 'הדפסה';

  /// תיאור תצוגת ספר כשהחלון צר מכדי להציג כפולות.
  static const spreadsNeedWiderWindow = 'תצוגת ספר זמינה בחלון רחב יותר';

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
