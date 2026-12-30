import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart' show StateStreamable;
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/utils/commentary_plugin_menu_entries.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_coverage.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_lines.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_highlights.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import '../test_helpers/memory_cache_provider.dart';
import '../test_helpers/plugin_highlight_helpers.dart';
import 'talmud_daf_test_support.dart';

const _book = 'ברכות';
const _line = 'מאימתי קורין את שמע';
const _rashiTitle = 'רש"י על ברכות';
const _rashi = 'פירוש רשי';

/// עמוד: שורת הספר 1 ושורת רש"י 4 אחריה.
DafPage _page() {
  final json = pageJson(_book, 'ב-א');
  json['srcs'] = [
    {'ref': 'ברכות ב.', 'title': _book, 'lineIndex': 1},
    {'ref': 'רש"י ב.', 'title': _rashiTitle, 'lineIndex': 4},
  ];
  (json['els'] as List<Map<String, Object?>>).single['runs'] = [
    [
      _line,
      <String>[],
      [0, 0],
    ],
    [' ', <String>[], null],
    [
      _rashi,
      <String>[],
      [1, 0],
    ],
  ];
  return DafPage.fromJson(json);
}

void main() {
  const rashiSource = DafCoveredSource(77, _rashiTitle, 4, 4, 'r');
  const mainSource = DafCoveredSource(5, _book, 1, 1, 'm');
  final mainBook = TextBook(id: 5, title: _book);
  // הספר כפי שחלונית המפרשים מזהה אותו, מקישור לרש"י.
  final rashiBook = commentaryTargetForLink(
    Link(
      heRef: 'ברכות ב.',
      index1: 2,
      path2: _rashiTitle,
      index2: 5,
      connectionType: 'commentary',
      targetBookId: 77,
    ),
  ).book;

  late _FakeTextBook bloc;
  late DafSourceLines sourceLines;
  late DafHighlightBinding binding;
  var loads = 0;

  setUpAll(() async => Settings.init(cacheProvider: MemoryCacheProvider()));
  setUp(() {
    loads = 0;
    sourceLines = DafSourceLines((source, line) async {
      loads++;
      return line == 4 ? _rashi : null;
    });
    bloc = _FakeTextBook(
      TextBookLoaded.initial(
        book: mainBook,
        index: 0,
        showLeftPane: false,
        splitView: false,
      ).copyWith(
        content: const ['ברכות', _line, 'שורה אחרת'],
        showFixedPageView: true,
      ),
    );
    binding = DafHighlightBinding(bloc: bloc, sourceLines: sourceLines)
      ..palette = DafHighlightPalette.of(const ColorScheme.light())
      ..pageLines = const [1]
      ..pageSources = dafPageSourceLines([mainSource, rashiSource], mainBook);
  });
  tearDown(() async {
    clearTestHighlights();
    binding.dispose();
    sourceLines.dispose();
    await bloc.close();
  });

  Iterable<DafTextRange> painted() => buildDafDecorations(
    DafTextIndex(_page()),
    binding.controller.spec!,
  ).map((decoration) => decoration.range);

  test('הדגשה מחלונית המפרשים מצוירת על המפרש שבעמוד', () async {
    setTestHighlight(
      _rashi,
      'רשי',
      bookId: rashiBook.title,
      bookUid: commentaryBookUid(rashiBook),
      section: 4,
    );
    // השורה נטענת ברקע, והציור מתעדכן כשהגיעה.
    await pumpEventQueue();
    final at = _line.length + 1 + _rashi.indexOf('רשי');
    expect(painted(), [DafTextRange(0, at, at + 3)]);
    expect(loads, 1);
  });

  test('בלי הדגשה במפרש שורותיו אינן נטענות', () async {
    setTestHighlight(_line, 'קורין', bookId: _book, section: 1);
    await pumpEventQueue();
    expect(painted(), hasLength(1));
    expect(loads, 0);
  });

  test('שורה שנכשלה בטעינה אינה נטענת שוב עד מעבר עמוד', () async {
    const missing = DafCoveredSource(80, 'תוספות על ברכות', 2, 2, 't');
    expect(await sourceLines.load(missing, 2), isNull);
    expect(await sourceLines.load(missing, 2), isNull);
    expect(loads, 1);
    sourceLines.retry();
    await sourceLines.load(missing, 2);
    expect(loads, 2);
  });

  test('כותרת מפרש של יותר מספר אחד אינה מצוירת', () {
    final lines = dafPageSourceLines([
      mainSource,
      rashiSource,
      const DafCoveredSource(78, _rashiTitle, 9, 9, 'o'),
      const DafCoveredSource(80, 'תוספות על ברכות', 2, 3, 't'),
    ], mainBook);
    expect(lines.map((l) => (l.source.bookId, l.line)), [(80, 2), (80, 3)]);
  });
}

class _FakeTextBook implements StateStreamable<TextBookState> {
  _FakeTextBook(this.state);

  @override
  final TextBookState state;
  final _controller = StreamController<TextBookState>.broadcast();

  Future<void> close() => _controller.close();

  @override
  Stream<TextBookState> get stream => _controller.stream;
}
