import 'package:flutter/widgets.dart';
import 'package:otzaria/book_common/selection/commentary_copy_guard.dart';
import 'package:otzaria/book_common/selection/commentary_passage.dart';
import 'package:otzaria/book_common/selection/commentary_selection.dart';
import 'package:otzaria/book_common/selection/selection_source_ranges.dart';
import 'package:otzaria/book_protection/utils/copy_guard.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/plugins/models/plugin_book_identity.dart';
import 'package:otzaria/plugins/models/plugin_context_menu_item.dart';
import 'package:otzaria/plugins/models/plugin_highlight.dart';
import 'package:otzaria/plugins/services/plugin_divine_names_filter.dart';
import 'package:otzaria/plugins/utils/highlight_click_resolver.dart';
import 'package:otzaria/plugins/utils/plugin_context_menu_entries.dart';
import 'package:otzaria/plugins/utils/plugin_filter_book_resolver.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';

/// The commentary line a right click landed on.
typedef CommentaryMenuTarget = ({
  Book book,
  int sectionIndex,
  String? currentRef,
});

/// The book being read. [sectionIndex] is the text line the commentary is
/// linked to (0-based), or the page of a PDF, which also sets [pageNumber].
typedef CommentaryMainBook = ({
  Book book,
  String? currentRef,
  int? sectionIndex,
  int? pageNumber,
});

/// The target of an item in a commentary list.
CommentaryMenuTarget commentaryTargetForLink(Link link) => (
  book: TextBook(
    id: link.targetBookId,
    title: utils.getTitleFromPath(link.path2),
    categoryId: link.targetCategoryId,
    fileType: link.targetFileType,
    source: link.targetSource,
  ),
  sectionIndex: link.index2 - 1,
  currentRef: link.fallbackDisplayReference,
);

/// מקום הלחיצה במפרש, לפריטים שמסמנים בו: טווחי המקור של הטקסט המסומן, או
/// ההדגשות שנלחצו לפי שורה.
typedef CommentaryMenuPlace = ({
  List<SectionTextRange>? Function(String text) ranges,
  Map<int, List<PluginHighlight>> Function() clicked,
});

/// המקום ברשימת מפרשים, או null כשהבחירה חורגת מהקטע של [link] או שתוכנו לא
/// ידוע. [itemKeys] ו-[linkKey] מזהים את הקטע ברשימה.
CommentaryMenuPlace? commentaryListPlace({
  required Link link,
  required String selectedText,
  required Map<String, GlobalKey> itemKeys,
  required String Function(Link link) linkKey,
  required TextDisplayProfile displayProfile,
  required double fontSize,
  required Offset tapPosition,
}) {
  final book = commentaryTargetForLink(link).book;
  final passage = CommentaryPassage.ofLink(
    link,
    target: (
      bookTitle: book.title,
      bookUid: commentaryBookUid(book),
      bookVersion: null,
    ),
    settings: RenderSettings.fromProfile(displayProfile, fontSize: fontSize),
  );
  if (passage == null) return null;
  final itemKey = itemKeys[linkKey(link)];
  final selected = selectedText.trim().isNotEmpty;
  if (selected && (itemKey == null || !selectionIsWithinItem(itemKey))) {
    return null;
  }
  // נקבע עכשיו: עד הלחיצה הבחירה כבר עשויה להתאפס.
  final tracked = selected
      ? CommentarySelectionTracker.selectionIn(itemKey!)
      : null;
  return (
    ranges: (text) => passage.rangesOf(text, tracked),
    clicked: () {
      final body = itemKey == null
          ? null
          : CommentarySelectionTracker.renderedBodyIn(itemKey);
      return body == null ? const {} : passage.clickedAt(body, tapPosition);
    },
  );
}

/// מזהה ספר המפרש. בלי id המפתח נגזר מנתיב הקטגוריה, שחסר בספר שנבנה
/// מקישור, ולכן הוא מזוהה לפי הכותרת בלבד.
String? commentaryBookUid(Book book) =>
    book.id == null ? null : PluginBookIdentity.uidOf(book);

/// [text] within the copy limit of [guard]. A selection across several
/// commentaries arrives without line breaks, so its line count says nothing.
String limitCommentarySelection(CommentaryCopyGuard guard, String text) {
  final limited = limitTextToCopySegments(guard.protection, text);
  if (limited == text && !guard.protection.allowsCopyOf(guard.segmentCount)) {
    return '';
  }
  return limited;
}

/// What plugins receive for a right click on a commentary: the commentary is
/// the current book, and `mainBook` is the book being read. Holy names in
/// the selected text follow the commentary display of [readerState].
Map<String, dynamic> buildCommentaryPluginPayload({
  required CommentaryMenuTarget target,
  required CommentaryMainBook mainBook,
  String selectedText = '',
  TextBookLoaded? readerState,
}) {
  PluginDivineNamesDisplay names() => readerState == null
      ? PluginDivineNamesFilter.generalNames(target: TextTarget.commentary)
      : PluginDivineNamesDisplay.of(
          PluginDivineNamesFilter.readerProfile(
            readerState,
            target: TextTarget.commentary,
          ),
        );
  return PluginDivineNamesPayload.text(names).attachTo({
    ...pluginMenuPayload(
      identity: _identityOf(target.book),
      bookTitle: target.book.title,
      sectionIndex: target.sectionIndex,
      currentRef: target.currentRef,
      text: selectedText,
    ),
    'mainBook': _mainBookPayload(mainBook),
  });
}

Map<String, dynamic> _identityOf(Book book) => {
  ...PluginBookIdentity.toJson(book),
  'bookUid': ?commentaryBookUid(book),
};

Map<String, dynamic> _mainBookPayload(CommentaryMainBook mainBook) => {
  ...PluginBookIdentity.toJsonWithUid(mainBook.book),
  'bookTitle': mainBook.book.title,
  'currentRef': mainBook.currentRef,
  'sectionIndex': ?mainBook.sectionIndex,
  'pageNumber': ?mainBook.pageNumber,
};

/// Plugin entries for a right click on a commentary. The copy limit resolves
/// only asynchronously, so [copyGuard] trims the text on click. [place] adds
/// the source range of the text, and the entries for a clicked highlight.
List<AppContextMenuEntry> buildCommentaryPluginMenuEntries({
  required CommentaryMenuTarget target,
  required CommentaryMainBook mainBook,
  required String? selectedText,
  required Future<CommentaryCopyGuard> Function() copyGuard,
  required BuildContext menuContext,
  CommentaryMenuPlace? place,
  TextBookLoaded? readerState,
  List<(String, PluginContextMenuItem)>? records,
  PluginSelectionActionDispatcher? selectionActionDispatcher,
}) {
  final text = selectedText?.trim().isNotEmpty == true ? selectedText! : '';
  return buildPluginContextMenuSection(
    context: text.isEmpty ? 'reader-commentary' : 'reader-commentary-selection',
    selection: buildCommentaryPluginPayload(
      target: target,
      mainBook: mainBook,
      selectedText: text,
      readerState: readerState,
    ),
    menuContext: menuContext,
    book: pluginFilterBookOf(target.book),
    resolveSelection: text.isEmpty
        ? null
        : () async {
            final limited = limitCommentarySelection(await copyGuard(), text);
            // הטווח מכיל את הטקסט, ולכן ניתן רק כשכולו מותר בהעתקה.
            final ranges = limited == text ? place?.ranges(text) : null;
            return {
              'text': limited,
              ...pluginSelectionRangesPayload(
                ranges ?? const [],
                identity: {
                  ..._identityOf(target.book),
                  'bookTitle': target.book.title,
                },
                refOf: (section) =>
                    section == target.sectionIndex ? target.currentRef : null,
              ),
            };
          },
    additionalSection: text.isEmpty
        ? _clickedHighlights(place, target, mainBook)
        : null,
    records: records,
    selectionActionDispatcher: selectionActionDispatcher,
  );
}

({String context, Map<String, dynamic> selection})? _clickedHighlights(
  CommentaryMenuPlace? place,
  CommentaryMenuTarget target,
  CommentaryMainBook mainBook,
) {
  final clicked = place?.clicked() ?? const {};
  if (clicked.isEmpty) return null;
  final book = target.book;
  return (
    context: 'reader-highlight',
    selection: {
      ...buildClickedHighlightsPayload(
        highlights: [for (final highlights in clicked.values) ...highlights],
        bookId: book.title,
        bookTitle: book.title,
        sectionIndex: clicked.keys.first,
        currentRef: target.currentRef,
        bookDbId: book.id,
        bookType: PluginBookIdentity.typeOf(book),
        bookSource: PluginBookIdentity.sourceOf(book),
        bookUid: commentaryBookUid(book),
      ),
      'mainBook': _mainBookPayload(mainBook),
    },
  );
}
