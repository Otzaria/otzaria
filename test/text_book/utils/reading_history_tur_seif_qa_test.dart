import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/section_search_utils.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

// בדיקת QA ל-#7848: המקרים שהבדיקה של התיקון אינה מכסה — התג כפי שהוא
// בספרייה (<b data-otzaria-tur-seif>), סימן בלי סמני סעיף, "טור" שאינו
// מהספרייה הרשמית, ושורה שעוד לא נטענה.

String _tag(String seif) => '<b data-otzaria-tur-seif="true">[סעיף $seif]</b>';

/// שורת סימן כמו בספרייה: התג בתחילת כל סעיף.
final String _taggedSiman =
    '${_tag('א')} אלף בית גימל דלת הא וו '
    '${_tag('ב')} זין חית טית יוד כף למד '
    '${_tag('ג')} מם נון סמך עין פא צדי';

const String _plainSiman =
    'אלף בית גימל דלת הא וו זין חית טית יוד כף למד מם נון סמך עין פא צדי';

double _inSeif(String seif) {
  final clean = cleanLineForSearch(_taggedSiman);
  return (clean.indexOf('[סעיף $seif]') + 2) / clean.length;
}

TextBookTab _tab({
  String title = 'טור',
  BookSource source = BookSource.official,
  String siman = '',
  List<bool>? loaded,
}) {
  final line = siman.isEmpty ? _taggedSiman : siman;
  final book = TextBook(title: title, source: source);
  final state = TextBookLoaded(
    book: book,
    showLeftPane: false,
    content: [
      'כותרת',
      line,
      for (var i = 2; i < 60; i++) i == 31 ? line : 'שורה',
    ],
    loadedLineFlags: loaded,
    fontSize: 18,
    showSplitView: false,
    activeCommentators: const [],
    commentatorGroups: const [],
    availableCommentators: const [],
    links: const [],
    visibleLinks: const [],
    linksByLine: const {},
    tableOfContents: [
      TocEntry(text: 'סימן א', index: 1, level: 2),
      TocEntry(text: 'סימן ב', index: 31, level: 2),
    ],
    removeNikud: false,
    removePunctuation: false,
    visibleIndices: const [1],
    selectedIndex: 1,
    searchText: '',
    searchMode: SearchMode.exact,
  );
  final bloc = EmittingStubTextBookBloc(state);
  final tab = TextBookTab(
    book: book,
    index: 1,
    initialReadingAnchor: ReadingAnchor(line: 1, intraLineFraction: 0.05),
    blocOverride: bloc,
  );
  addTearDown(() async {
    tab.lines.dispose();
    await bloc.close();
  });
  return tab;
}

/// המקומות שבתפריט 'חזרה', מהחדש לישן.
Future<List<ReadingAnchor>> _visit(
  TextBookTab tab,
  List<(int, double)> places,
) async {
  for (final (line, fraction) in places) {
    await tab.lines.jumpToLine(line, intraLineFraction: fraction);
  }
  return tab.lines.backHistory.anchors;
}

String _label(TextBookTab tab, ReadingAnchor anchor) =>
    tab.describeReadingAnchor(tab.blocState as TextBookLoaded, anchor);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => Settings.init(cacheProvider: MemorySettingsCache()));

  group('QA #7848 — מיקומים קודמים בטור', () {
    test('התג כמו בספרייה (<b data-otzaria-tur-seif>): הסעיף בתווית, '
        'ומקומות בסעיפים שונים נשארים שורות נפרדות', () async {
      final tab = _tab();
      final back = await _visit(tab, [
        (1, _inSeif('ב')),
        (1, _inSeif('ג')),
        (40, 0),
      ]);
      expect(
        [for (final a in back) _label(tab, a)],
        [
          'סימן א, סעיף ג',
          'סימן א, סעיף ב',
          'סימן א, סעיף א',
        ],
      );
    });

    test('סימן בלי סמני סעיף: התווית בלי סעיף, וכל הסימן שורה אחת', () async {
      final tab = _tab(siman: _plainSiman);
      final back = await _visit(tab, [(1, 0.5), (1, 0.9), (40, 0)]);
      expect([for (final a in back) _label(tab, a)], ['סימן א']);
    });

    test('"טור" שאינו מהספרייה הרשמית: כמו כל ספר — בלי סעיף', () async {
      final tab = _tab(source: BookSource.user);
      final back = await _visit(tab, [(1, _inSeif('ג')), (40, 0)]);
      expect([for (final a in back) _label(tab, a)], ['סימן א']);
    });

    test('שורת הסימן שלא נטענה: תווית בלי סעיף ובלי חריגה', () async {
      final tab = _tab(loaded: [for (var i = 0; i < 60; i++) i != 1]);
      final anchor = ReadingAnchor(line: 1, intraLineFraction: _inSeif('ג'));
      expect(_label(tab, anchor), 'סימן א');
    });

    test('שני מיקומים מחכים לטעינת הסימן ונשמרים בנפרד', () async {
      final tab = _tab(loaded: [for (var i = 0; i < 60; i++) i != 1]);
      final back = await _visit(tab, [(1, _inSeif('ג')), (40, 0)]);
      expect(back.map((anchor) => anchor.intraLineFraction), [
        _inSeif('ג'),
        0.05,
      ]);
      expect(back.map((anchor) => _label(tab, anchor)), ['סימן א', 'סימן א']);
      final bloc = tab.bloc as EmittingStubTextBookBloc;
      final state = bloc.state as TextBookLoaded;
      bloc.emitState(
        state.copyWith(
          loadedLineFlags: List.filled(state.content.length, true),
          contentVersion: 1,
        ),
      );
      expect(
        back.map((anchor) => _label(tab, anchor)),
        ['סימן א, סעיף ג', 'סימן א, סעיף א'],
      );

      final restored = _tab();
      restored.lines.restoreHistory(tab.lines.historyToJson());
      expect(
        restored.lines.backHistory.anchors.map(
          (anchor) => _label(restored, anchor),
        ),
        ['סימן א, סעיף ג', 'סימן א, סעיף א'],
      );
      await restored.lines.goBack();
      expect(restored.readingAnchor, back.first);
      await restored.lines.goBack();
      expect(restored.readingAnchor, back.last);
      expect(
        _label(restored, restored.lines.history.value.forward!),
        'סימן א, סעיף ג',
      );
    });

    test('המטמון משתמש בתוכן העדכני של השורה', () {
      final tab = _tab();
      final anchor = ReadingAnchor(line: 1, intraLineFraction: _inSeif('ג'));
      expect(_label(tab, anchor), 'סימן א, סעיף ג');

      final bloc = tab.bloc as EmittingStubTextBookBloc;
      final state = bloc.state as TextBookLoaded;
      final nextContent = [...state.content]
        ..[1] = _taggedSiman.replaceFirst(
          _tag('ג'),
          _tag('ד'),
        );
      bloc.emitState(state.copyWith(content: nextContent, contentVersion: 1));
      expect(_label(tab, anchor), 'סימן א, סעיף ד');
    });

    test('שני מקומות בסמן משותף מתאחדים תחת הסעיף הראשון', () async {
      final shared = _taggedSiman.replaceFirst('[סעיף ג]', '[סעיפים ג, ד]');
      final tab = _tab(siman: shared);
      final back = await _visit(tab, [(1, 0.8), (1, 0.95), (40, 0)]);
      expect(
        back.map((anchor) => _label(tab, anchor)),
        ['סימן א, סעיף ג', 'סימן א, סעיף א'],
      );
    });

    test('הסיווג מעגל לסמן רק בטווח של חצי תו נקי', () {
      final tab = _tab();
      final clean = cleanLineForSearch(_taggedSiman);
      final offset = clean.indexOf('[סעיף ג]');
      String at(double delta) => _label(
        tab,
        ReadingAnchor(
          line: 1,
          intraLineFraction: (offset + delta) / clean.length,
        ),
      );

      expect(at(-0.75), 'סימן א, סעיף ב');
      expect(at(-0.25), 'סימן א, סעיף ג');
      expect(at(0.25), 'סימן א, סעיף ג');
    });

    test('מעבר בין סימנים: כל סימן בשורה משלו, עם הסעיף', () async {
      final tab = _tab();
      final back = await _visit(tab, [(31, _inSeif('ב')), (40, 0)]);
      expect(
        [for (final a in back) _label(tab, a)],
        [
          'סימן ב, סעיף ב',
          'סימן א, סעיף א',
        ],
      );
    });
  });
}
