import 'dart:async';
import 'dart:isolate';

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/messages/marker_messages.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/marker/services/marker_move_request.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/marker/models/marker_book_uid.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/services/marker_book_index.dart';
import 'package:otzaria/marker/services/marker_paint.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/plugins/models/plugin_book_identity.dart';
import 'package:otzaria/plugins/models/plugin_highlight.dart';
import 'package:otzaria/plugins/services/plugin_highlight_reveal_service.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/tools/open_tool_tab.dart';
import 'package:otzaria/utils/navigation/open_book.dart';

const String kMarkerToolId = 'builtin.marker';

/// סימון שמסך המרקר מתבקש להציג כשהוא נפתח או כשהוא כבר פתוח.
final ValueNotifier<MarkerHighlight?> markerFocusRequest = ValueNotifier(null);

void openMarkerList(BuildContext context, {MarkerHighlight? focus}) {
  // כלי מוסתר אינו נפתח, ובקשה שנשארת הייתה מסננת אותו בפתיחה הבאה.
  final hidden = context
      .read<SettingsBloc>()
      .state
      .hiddenBuiltInToolIds
      .contains(kMarkerToolId);
  if (focus != null && !hidden) markerFocusRequest.value = focus;
  openToolTabById(context, kMarkerToolId);
}

/// הבלטה ששייכת לספר אחר באותה כותרת (מהדורה, ספר אישי). סימון מרקר נבדק
/// לפי המזהה עם המהדורה; הדגשת תוסף — לפי המזהה בלבד, כמו בציור שלה.
bool revealTargetsOtherBook(PluginHighlight highlight, Book book) =>
    highlight.ownerPluginId == kMarkerHighlightOwner
    ? markerOtherBook(
        highlight.bookUid,
        markerBookUidOf(book),
        bookSource: markerBookSourceOf(book),
        markTitle: highlight.bookId,
        bookTitle: book.title,
      )
    : markerOtherBook(highlight.bookUid, PluginBookIdentity.uidOf(book));

/// פותח את הספר בפסקה של הסימון ומבליט את הסימון לרגע. כשהטקסט שסומן
/// כבר אינו בספר, מוצגת הודעה ואפשר להעביר את הסימון לטקסט שייבחר.
void openMarkInBook(
  BuildContext context,
  MarkerHighlight mark, {
  @visibleForTesting Future<String> Function(TextBook book)? readText,
}) {
  final library = context.read<LibraryBloc>().state.library;
  if (library == null) {
    UiSnack.show(MarkerMessages.libraryNotReady);
    return;
  }
  final book =
      MarkerBookIndex.of(
        library,
      ).find(
        mark.bookTitle,
        mark.bookUid,
        pdf: mark.pdf,
        bookSource: mark.bookSource,
      );
  if (book == null) {
    UiSnack.showError(MarkerMessages.bookNotFound);
    return;
  }
  openBook(
    context,
    book,
    mark.sectionStart,
    '',
    explicitIndex: true,
    requiresStableLayout: true,
    navigateToPositionIfReused: true,
  );
  // ב-PDF המעבר הוא לעמוד; ההבלטה הרגעית קיימת רק בקורא הטקסט. שינוי שם
  // שעוד לא אומת בטקסט נפתח בפסקה בלי הבלטה.
  if (mark.pdf || book.title != mark.bookTitle || book is! TextBook) return;
  unawaited(_explainIfMissing(mark, book, readText ?? _readBookText));
  final segment = mark.segments.first;
  PluginHighlightRevealService.instance.reveal(
    PluginHighlight(
      highlightId: mark.id,
      ownerPluginId: kMarkerHighlightOwner,
      bookId: book.title,
      bookUid: mark.bookUid,
      sectionIndex: segment.sectionIndex,
      range: segment.range,
      style: PluginHighlightStyle(backgroundColor: mark.colorHex),
      createdAt: mark.createdAt,
      updatedAt: mark.updatedAt,
    ),
  );
}

Future<String> _readBookText(TextBook book) =>
    TextBookRepository(fileSystem: FileSystemData.instance)
        .getBookContent(book);

/// בודק מול הטקסט של הספר אם הסימון עדיין נמצא בו, ואם לא — מסביר למה אינו
/// מוצג ומכין את ההעברה מתפריט הבחירה.
Future<void> _explainIfMissing(
  MarkerHighlight mark,
  TextBook book,
  Future<String> Function(TextBook book) readText,
) async {
  final String content;
  try {
    content = await readText(book);
  } catch (error) {
    debugPrint('openMarkInBook: reading "${book.title}" failed: $error');
    return;
  }
  if (content.isEmpty) return;
  // הפיצול, הסרת התגים והאיתור ב-isolate: הקורא נבנה באותו זמן.
  final segments = [for (final segment in mark.segments) segment.toJson()];
  final bool missing;
  try {
    missing = await _missingInIsolate(segments, content);
  } catch (error) {
    debugPrint('openMarkInBook: checking "${book.title}" failed: $error');
    return;
  }
  if (!missing) return;
  MarkerMoveRequest.start(mark);
  UiSnack.showWarning(MarkerMessages.textChanged);
}

/// רק הנתונים עוברים ל-isolate, בלי ההקשר של הקורא.
Future<bool> _missingInIsolate(
  List<Map<String, dynamic>> segments,
  String content,
) => Isolate.run(() => markerTextMissingIn(segments, content));
