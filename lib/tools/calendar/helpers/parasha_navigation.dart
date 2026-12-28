import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:kosher_dart/kosher_dart.dart';
import 'package:otzaria/core/messages/tools_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/utils/calendar_days.dart';
import 'package:otzaria/utils/navigation/open_book.dart';

/// פרשות מחוברות: הראשונה והשנייה.
const _combined = {
  Parsha.VAYAKHEL_PEKUDEI: (Parsha.VAYAKHEL, Parsha.PEKUDEI),
  Parsha.TAZRIA_METZORA: (Parsha.TAZRIA, Parsha.METZORA),
  Parsha.ACHREI_MOS_KEDOSHIM: (Parsha.ACHREI_MOS, Parsha.KEDOSHIM),
  Parsha.BEHAR_BECHUKOSAI: (Parsha.BEHAR, Parsha.BECHUKOSAI),
  Parsha.CHUKAS_BALAK: (Parsha.CHUKAS, Parsha.BALAK),
  Parsha.MATOS_MASEI: (Parsha.MATOS, Parsha.MASEI),
  Parsha.NITZAVIM_VAYEILECH: (Parsha.NITZAVIM, Parsha.VAYEILECH),
};

/// פרשת השבוע של [date]: הפרשה שנקראת בשבת הקרובה (או בשבת [date] עצמה).
/// כשבאותה שבת אין פרשה (חג), הפרשה של השבת הבאה שיש בה פרשה. [label] —
/// לתצוגה, פרשות מחוברות כ"ויקהל-פקודי"; [first] — הפרשה שנפתחת בחומש.
({String label, String first})? weeklyParasha(
  DateTime date, {
  required bool inIsrael,
}) {
  final names = HebrewDateFormatter().hebrewParshaMap;
  String name(Parsha parsha) =>
      names[parsha]!.replaceAll(RegExp('[\u0591-\u05C7]'), '').trim();
  var shabbat = addCalendarDays(
    date,
    (DateTime.saturday - date.weekday) % DateTime.daysPerWeek,
  );
  // אין יותר משלוש שבתות רצופות בלי פרשה (פסח, סוכות וראש השנה).
  for (var week = 0; week < 4; week++) {
    final parsha = (JewishCalendar.fromDateTime(
      shabbat,
    )..inIsrael = inIsrael).getParshah();
    if (parsha != Parsha.NONE) {
      final (first, second) = _combined[parsha] ?? (parsha, null);
      return (
        label: second == null ? name(first) : '${name(first)}-${name(second)}',
        first: name(first),
      );
    }
    shabbat = addCalendarDays(shabbat, DateTime.daysPerWeek);
  }
  return null;
}

/// שם פרשה בלי ניקוד, רווחים ואמות קריאה (ו, י שאינן האות הראשונה), ובלי
/// "לך" שבסוף: "בחקתי" ו"בחוקתי", "פינחס" ו"פנחס", "שלח לך" ו"שלח" — הלוח
/// והספר כותבים אחרת. "וישלח" נשאר שונה מ"שלח".
String _parashaKey(String name) {
  final plain = name
      .replaceAll(RegExp('[\u0591-\u05C7]'), '')
      .replaceAll(RegExp(r'\s'), '');
  if (plain.length < 2) return plain;
  final key = plain[0] + plain.substring(1).replaceAll(RegExp('[וי]'), '');
  return key.length > 2 && key.endsWith('לך')
      ? key.substring(0, key.length - 2)
      : key;
}

/// השורה של [parasha] בין [entries], שורשי מבנה הפרשות של ספר; null — הפרשה
/// אינה בספר.
@visibleForTesting
int? parashaLine(
  Iterable<({int id, int? parentId, int level, int? lineIndex, String text})>
  entries,
  String parasha,
) {
  final key = _parashaKey(parasha);
  for (final entry in entries) {
    if (entry.parentId == null && _parashaKey(entry.text) == key) {
      return entry.lineIndex;
    }
  }
  return null;
}

const _torahBooks = {'בראשית', 'שמות', 'ויקרא', 'במדבר', 'דברים'};

/// פותח את [parasha] בחומש, לפי מבנה הפרשות של ספרי התורה בספרייה.
Future<void> openWeeklyParasha(BuildContext context, String parasha) async {
  final library = context.read<LibraryBloc>().state.library;
  if (library == null) {
    UiSnack.showError(ToolsMessages.libraryStillLoading);
    return;
  }
  final provider = DatabaseLibraryProvider.instance;
  final torah = library.getAllBooks().whereType<TextBook>().where(
    (book) => !book.isUserBook && _torahBooks.contains(book.title),
  );
  final candidates = torah.indexed.toList()
    ..sort((a, b) {
      final bySource = a.$2.source.rank.compareTo(b.$2.source.rank);
      return bySource != 0 ? bySource : a.$1.compareTo(b.$1);
    });
  for (final (_, book) in candidates) {
    final structures = await provider.getAlternativeStructuresForBook(book);
    for (final structure in structures.where((s) => s.key == 'Parasha')) {
      final entries = await provider.getAltTocEntriesWithLineIndex(
        structure.id,
        source: structure.source,
      );
      final index = parashaLine(entries, parasha);
      if (index == null) continue;
      if (!context.mounted) return;
      openBook(
        context,
        book,
        index,
        '',
        ignoreHistory: true,
        requiresStableLayout: true,
        navigateToPositionIfReused: true,
      );
      return;
    }
  }
  UiSnack.showError(UiSnack.sectionNotFound);
}
