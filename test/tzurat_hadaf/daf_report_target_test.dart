import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/library/hidden/hidden_library_filter.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_listing.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_selection_sources.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_coverage.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_selection_actions.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import '../test_helpers/memory_cache_provider.dart';
import 'talmud_daf_test_support.dart';

const _book = 'בראשית';
const _ibnEzra = 'אבן עזרא על בראשית';
const _report = 'דווח על טעות בספר';

DafCoveredTextSource _covered(int bookId, String title, int line) =>
    DafCoveredTextSource(
      DafCoveredSource(bookId, title, line, line, 'hash'),
      line,
      '$title $line',
    );

class _ReportSpy extends DafSelectionActions {
  _ReportSpy({required super.tab})
    : super(
        settings: SettingsState.initial,
        coveredText: (selection, {forPrint = false}) async => (
          text: '',
          protection: BookProtection.none,
          exclusiveBookLines: const <int>{},
        ),
        fallbackLine: () => 0,
        showSegmentCommentary: (_) {},
        openSidebarTab: (_) {},
      );

  final opened = <({String title, int line, String text, String? row})>[];

  @override
  Future<void> showReportDialog(
    BuildContext context, {
    required TextBookLoaded state,
    required String selectedText,
    required int line,
    TextBook? reportBook,
    List<String>? reportContent,
  }) async => opened.add((
    title: (reportBook ?? state.book).title,
    line: line,
    text: selectedText,
    row: reportContent?[line],
  ));
}

void main() {
  setUpAll(() async => Settings.init(cacheProvider: MemoryCacheProvider()));

  final book = TextBook(title: _book, id: 10);

  test('finds official commentary outside the tree by exact identity', () {
    final commentary = TextBook(
      title: _ibnEzra,
      id: 20,
      listing: BookListing.unlistedUnsearchable,
    );
    final personal = TextBook(title: _ibnEzra, id: 20, source: BookSource.user);
    final library = filterHiddenFromLibrary(
      Library(
        categories: [
          Category(
            title: 'מפרשים',
            description: '',
            shortDescription: '',
            order: 0,
            subCategories: [],
            books: [personal, commentary],
            parent: null,
          ),
        ],
      ),
      const HiddenLibrarySelection(),
    );
    final source = DafCoveredSource(20, _ibnEzra, 3, 3, 'hash');
    expect(library.getAllBooks(), [personal]);
    expect(dafReportBook(library, source), same(commentary));
    library.offTreeBooks = const [];
    expect(dafReportBook(library, source), isNull);
  });

  group('dafReportTarget (#8631)', () {
    DafReportTarget? target(
      List<DafTextSource> sources, {
      int? exactLine,
      bool hasText = true,
    }) => dafReportTarget(
      book: book,
      sources: sources,
      exactLine: exactLine,
      line: 0,
      hasText: hasText,
    );

    test('a selection in a commentary reports that commentary and line', () {
      final result = target([
        _covered(20, _ibnEzra, 4),
        _covered(20, _ibnEzra, 3),
      ]);
      expect(result?.source?.bookId, 20);
      expect(result?.source?.title, _ibnEzra);
      expect(result?.line, 3);
    });

    test('the open book keeps its line', () {
      expect(target([_covered(10, _book, 2)]), (source: null, line: 0));
      expect(target(const [], exactLine: 5), (source: null, line: 5));
      // בלי בחירה ובלי מקור: המקום הנוכחי בספר, כמו קודם.
      expect(target(const [], hasText: false), (source: null, line: 0));
    });

    test('no certain book or line: no report', () {
      expect(target(const []), isNull);
      expect(
        target([_covered(10, _book, 2), _covered(20, _ibnEzra, 4)]),
        isNull,
      );
      expect(
        target([_covered(20, _ibnEzra, 4), _covered(30, 'רמב"ן על בראשית', 1)]),
        isNull,
      );
      expect(
        target(const [DafTextSource(ref: 'x', title: _ibnEzra, lineIndex: 4)]),
        isNull,
      );
    });
  });

  testWidgets('the menu reports a commentary word on the commentary', (
    t,
  ) async {
    late BuildContext context;
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );
    final tab = TextBookTab(book: book, index: 0);
    tab.bloc.emit(
      TextBookLoaded.initial(
        book: tab.book,
        index: 0,
        showLeftPane: false,
        splitView: false,
      ).copyWith(
        content: const ['בראשית ברא אלהים', 'שורה'],
        showFixedPageView: true,
      ),
    );
    final previous = DafSelectionActions.debugLoadReportSource;
    addTearDown(() => DafSelectionActions.debugLoadReportSource = previous);
    final loaded = <(int, int)>[];
    DafSelectionActions.debugLoadReportSource = (source, line) async {
      loaded.add((source.bookId, line));
      return (
        book: TextBook(title: source.title, id: source.bookId),
        line: 'שורת אבן עזרא',
      );
    };
    final page = DafPage.fromJson(pageJson(_book, 'א'));
    final selection = DafSelectionController(
      length: 1,
      loader: (_) async => page,
    )..register(0, page);
    addTearDown(selection.dispose);
    final subject = _ReportSpy(tab: tab);
    final entries = subject.contextMenu(context, Offset.zero, (
      selection: selection,
      sources: [_covered(20, _ibnEzra, 4)],
      word: 'הקדמה',
      sourceWord: 0,
    ));
    final report = entries.firstWhere((e) => e.label == _report);
    report.onTap!();
    await t.pump();
    expect(loaded, [(20, 4)]);
    expect(subject.opened, [
      (title: _ibnEzra, line: 4, text: '', row: 'שורת אבן עזרא'),
    ]);
  });
}
