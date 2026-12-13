import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/bookmarks/utils/bookmark_from_tab.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/section_search_utils.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';

import '../../helpers/memory_settings_cache.dart';

class _DelayedBook extends TextBook {
  _DelayedBook() : super(title: 'ספר בדיקה');

  final started = Completer<void>();
  final ready = Completer<List<TocEntry>>();

  @override
  Future<List<TocEntry>> get tableOfContents {
    if (!started.isCompleted) started.complete();
    return ready.future;
  }
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => Settings.init(cacheProvider: MemorySettingsCache()));
  const anchor = ReadingAnchor(
    line: 12,
    intraLineFraction: 0.9,
    alignment: 0.2,
  );

  test('טאב ושכפול שומרים את השבר בתוך השורה ואת גובה העוגן', () {
    final original = TextBookTab(
      book: TextBook(title: 'ספר בדיקה'),
      index: 12,
      initialReadingAnchor: anchor,
    );
    addTearDown(original.dispose);
    final restored = TextBookTab.fromJson(original.toJson());
    addTearDown(restored.dispose);
    final clone = original.clone() as TextBookTab;
    addTearDown(clone.dispose);
    expect(restored.index, 12);
    expect(restored.readingAnchor, anchor);
    expect(clone.readingAnchor, anchor);
    expect(restored.lines.position.value!.intraLineFraction, 0.9);
  });

  test('סימנייה והיסטוריה משחזרות עוגן דרך מסלול הפתיחה המשותף', () {
    final bookmark = Bookmark(
      ref: 'ספר בדיקה פרק א',
      book: TextBook(title: 'ספר בדיקה'),
      index: 12,
      readingAnchor: anchor,
    );
    final saved = Bookmark.fromJson(bookmark.toJson());
    expect(saved.copyWith(label: 'מילים חשובות').readingAnchor, anchor);
    final tab = tabFromBookmark(saved) as TextBookTab;
    addTearDown(tab.dispose);
    expect(tab.readingAnchor, anchor);
  });

  test('סימנייה לוכדת את הנקודה לפני המתנה לכתובת הספר', () async {
    final book = _DelayedBook();
    final tab = TextBookTab(
      book: book,
      index: 12,
      initialReadingAnchor: anchor,
    );
    addTearDown(tab.dispose);
    final saving = bookmarkFromReadingTab(tab, useStoredPositionFallback: true);
    await book.started.future;
    await tab.lines.jumpToLine(80, intraLineFraction: 0.3);
    book.ready.complete([]);
    final bookmark = (await saving)!;
    expect(bookmark.index, 12);
    expect(bookmark.readingAnchor, anchor);
  });

  test('סימנייה לטאב שלא נמדד שומרת את מיקום השורה בלי עוגן מלאכותי', () async {
    final book = _DelayedBook()..ready.complete([]);
    final tab = TextBookTab(book: book, index: 0);
    addTearDown(tab.dispose);
    final bookmark = (await bookmarkFromReadingTab(
      tab,
      useStoredPositionFallback: true,
    ))!;
    expect(bookmark.index, 0);
    expect(bookmark.readingAnchor, isNull);
    final restored = tabFromBookmark(bookmark) as TextBookTab;
    addTearDown(restored.dispose);
    expect(restored.lines.captureAnchor(), isNull);
  });

  test('JSON ישן או עוגן פגום ממשיכים להיפתח לפי מספר השורה', () {
    for (final value in [
      null,
      'invalid',
      {'line': -1},
      {'line': 12},
    ]) {
      final restored = TextBookTab.fromJson({
        'title': 'ספר בדיקה',
        'initalIndex': 12,
        'commentators': <String>[],
        'showLeftPane': false,
        'readingAnchor': value,
      });
      addTearDown(restored.dispose);
      expect(restored.index, 12);
      expect(restored.readingAnchor.intraLineFraction, 0);
    }
    expect(
      ReadingAnchor.tryFromJson({
        'line': 12,
        'intraLineFraction': double.nan,
        'alignment': 0.2,
      }),
      isNull,
    );
  });
  group('סמן סעיף בטאב שטרם הוצג (#5748)', () {
    const reference = 'טור אורח חיים סימן שח סעיף מא';
    const line = '[סעיף א] אלף בית גימל [סעיף מא] דלת';

    TextBookLoaded loaded(TextBook book) => TextBookLoaded(
      book: book,
      showLeftPane: false,
      content: const ['כותרת', line],
      fontSize: 18,
      showSplitView: false,
      activeCommentators: const [],
      commentatorGroups: const [],
      availableCommentators: const [],
      links: const [],
      linksByLine: const {},
      tableOfContents: const [],
      visibleIndices: const [1],
      searchText: '',
    );

    test('שמירה ושכפול נוחתים בסמן ולא בתחילת הפסקה', () {
      final book = TextBook(title: 'טור');
      final original = TextBookTab(
        book: book,
        index: 1,
        markerReference: reference,
      );
      addTearDown(original.dispose);
      final restored = TextBookTab.fromJson(original.toJson());
      addTearDown(restored.dispose);
      final clone = original.clone() as TextBookTab;
      addTearDown(clone.dispose);

      final expected = bracketMarkerFractionForReference(line, reference);
      expect(expected, greaterThan(0.5));
      for (final tab in [restored, clone]) {
        expect(tab.markerReference, reference);
        expect(
          tab.openingReadingAnchor(loaded(book)).intraLineFraction,
          expected,
        );
      }
    });

    test('רשומת היסטוריה מטאב שטרם הוצג נוחתת בסמן', () async {
      final book = _DelayedBook()..ready.complete([]);
      final original = TextBookTab(
        book: book,
        index: 1,
        markerReference: reference,
      );
      addTearDown(original.dispose);
      final bookmark = (await bookmarkFromReadingTab(
        original,
        useStoredPositionFallback: true,
      ))!;
      final saved = Bookmark.fromJson(bookmark.toJson());
      expect(saved.markerReference, reference);
      final restored = tabFromBookmark(saved) as TextBookTab;
      addTearDown(restored.dispose);
      expect(
        restored.openingReadingAnchor(loaded(book)).intraLineFraction,
        bracketMarkerFractionForReference(line, reference),
      );
    });

    test('אחרי שנקבע עוגן, הסמן אינו נשמר', () {
      final original = TextBookTab(
        book: TextBook(title: 'טור'),
        index: 1,
        markerReference: reference,
        initialReadingAnchor: const ReadingAnchor(
          line: 1,
          intraLineFraction: 0.1,
        ),
      );
      addTearDown(original.dispose);
      final json = original.toJson();
      expect(json.containsKey('markerReference'), isFalse);
      final restored = TextBookTab.fromJson(json);
      addTearDown(restored.dispose);
      expect(restored.readingAnchor.intraLineFraction, 0.1);
    });
  });
}
