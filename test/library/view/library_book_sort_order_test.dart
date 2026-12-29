import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/models/book_sort_order.dart';
import 'package:otzaria/book_common/repository/book_chronology_repository.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_state.dart';

import '../../support/book_sort_order_capture.dart';
import '../../support/golden_fonts.dart';
import '../../test_helpers/memory_cache_provider.dart';
import 'library_panel_harness.dart';

class _Chronology extends BookChronologyRepository {
  final requests = <({List<Book> books, Completer<Map<Book, int>> result})>[];

  @override
  Future<Map<Book, int>> forBooks(Iterable<Book> books) {
    final result = Completer<Map<Book, int>>();
    requests.add((books: books.toList(), result: result));
    return result.future;
  }
}

Library _shelf(List<Book> books) =>
    Library(categories: [])..books.addAll(books);

void main() {
  setUpAll(loadGoldenFonts);
  setUp(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  late _Chronology chronology;

  Future<LibraryPanelHarness> pumpShelf(
    WidgetTester tester,
    List<Book> books, {
    BookSortOrder order = BookSortOrder.chronological,
    List<Book>? searchResults,
  }) {
    chronology = _Chronology();
    return LibraryPanelHarness.pump(
      tester,
      state: LibraryState(
        library: _shelf(books),
        searchQuery: searchResults == null ? '' : 'ספר',
        searchResults: searchResults,
      ),
      options: PanelOptions(
        textScale: 1.3,
        settings: SettingsState.initial().copyWith(bookSortOrder: order),
        chronology: chronology,
        captureKey: bookSortOrderCaptureKey,
      ),
    );
  }

  Future<void> selectOrder(
    WidgetTester tester,
    LibraryPanelHarness harness,
    BookSortOrder order,
  ) async {
    harness.settings.show(
      harness.settings.state.copyWith(bookSortOrder: order),
    );
    await harness.settle(tester);
  }

  final variant = TargetPlatformVariant.only(goldenPlatform);

  testWidgets('shelf reorders only after chronology completes', (tester) async {
    final books = [
      TextBook(title: 'ספר אלף', order: 1),
      TextBook(title: 'ספר בית', order: 2),
      TextBook(title: 'ספר גימל', order: 3),
    ];
    final catalogOrder = [for (final book in books) book.title];
    final harness = await pumpShelf(
      tester,
      books,
      order: BookSortOrder.catalog,
    );
    expect(panelRowTitles(tester), catalogOrder);
    expect(chronology.requests, isEmpty);
    await captureBookSortOrder(tester, 'library-panel-before');

    await selectOrder(tester, harness, BookSortOrder.chronological);
    expect(panelRowTitles(tester), catalogOrder);
    chronology.requests.single.result.complete({
      books[1]: 1800,
      books[2]: 1204,
    });
    await harness.settle(tester);
    expect(panelRowTitles(tester), ['ספר גימל', 'ספר בית', 'ספר אלף']);
    await captureBookSortOrder(tester, 'library-panel-after');

    await selectOrder(tester, harness, BookSortOrder.catalog);
    expect(panelRowTitles(tester), catalogOrder);
  }, variant: variant);

  testWidgets('late metadata for a replaced catalog cannot reorder its books', (
    tester,
  ) async {
    List<Book> books() => [
      TextBook(title: 'ספר אלף', order: 1),
      TextBook(title: 'ספר בית', order: 2),
    ];
    final oldBooks = books();
    final newBooks = books();
    final harness = await pumpShelf(tester, oldBooks);
    await harness.show(tester, LibraryState(library: _shelf(newBooks)));
    expect(chronology.requests, hasLength(2));
    chronology.requests.first.result.complete({oldBooks[1]: 1204});
    await harness.settle(tester);
    expect(panelRowTitles(tester), ['ספר אלף', 'ספר בית']);
    chronology.requests.last.result.complete({newBooks[1]: 1500});
    await harness.settle(tester);
    expect(panelRowTitles(tester), ['ספר בית', 'ספר אלף']);
  }, variant: variant);

  testWidgets('a later alphabetical choice wins over pending chronology', (
    tester,
  ) async {
    final books = [
      TextBook(title: 'ספר בית', order: 1),
      TextBook(title: 'ספר אלף', order: 2),
    ];
    final harness = await pumpShelf(tester, books);
    await selectOrder(tester, harness, BookSortOrder.alphabetical);
    chronology.requests.single.result.complete({books[0]: 1204});
    await harness.settle(tester);
    expect(panelRowTitles(tester), ['ספר אלף', 'ספר בית']);
  }, variant: variant);

  testWidgets('search relevance is preserved while shelf chronology loads', (
    tester,
  ) async {
    final books = [
      TextBook(title: 'ספר אלף', order: 1),
      TextBook(title: 'ספר בית', order: 2),
    ];
    final harness = await pumpShelf(
      tester,
      books,
      searchResults: books.reversed.toList(),
    );
    chronology.requests.single.result.complete({books[0]: 1204});
    await harness.settle(tester);
    expect(panelRowTitles(tester), ['ספר בית', 'ספר אלף']);
  }, variant: variant);
}
