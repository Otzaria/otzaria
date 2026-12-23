import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

/// בטור כל סימן הוא שורה אחת, והסעיפים מסומנים בתוכה ב"[סעיף X]".
const String _siman =
    '[סעיף א] אלף בית גימל דלת הא וו '
    '[סעיף ב] זין חית טית יוד כף למד '
    '[סעיף ג] מם נון סמך עין פא צדי';

/// מקום בתוך הסעיף [seif] (א/ב/ג) של שורת הסימן.
double _inSeif(String seif) =>
    (_siman.indexOf('[סעיף $seif]') + 2) / _siman.length;

TextBookTab _tab(String title) {
  final book = TextBook(title: title);
  final state = TextBookLoaded(
    book: book,
    showLeftPane: false,
    content: [
      'כותרת',
      _siman,
      for (var i = 2; i < 60; i++) i == 31 ? _siman : 'שורה',
    ],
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
  final bloc = StubTextBookBloc(state);
  final tab = TextBookTab(
    book: book,
    index: 1,
    initialReadingAnchor: ReadingAnchor(
      line: 1,
      intraLineFraction: _inSeif('א'),
    ),
    blocOverride: bloc,
  );
  addTearDown(() async {
    tab.lines.dispose();
    await bloc.close();
  });
  return tab;
}

Future<List<ReadingAnchor>> _backAfterVisiting(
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

  group('מיקומים קודמים בטור: הסעיף שבתוך הסימן (issue #7848)', () {
    test(
      'מקומות בסעיפים שונים של אותו סימן — שורה לכל סעיף, עם הסעיף בתווית',
      () async {
        final tab = _tab('טור');
        final back = await _backAfterVisiting(tab, [
          (1, _inSeif('ג')),
          (40, 0),
        ]);
        expect(back.map((a) => (a.line, a.intraLineFraction)), [
          (1, _inSeif('ג')),
          (1, _inSeif('א')),
        ]);
        expect(
          [for (final a in back) _label(tab, a)],
          [
            'סימן א, סעיף ג',
            'סימן א, סעיף א',
          ],
        );
      },
    );

    test('שני מקומות באותו סעיף — שורה אחת, עם המקום החדש', () async {
      final tab = _tab('טור');
      final later = _inSeif('א') + 0.02;
      final back = await _backAfterVisiting(tab, [(1, later), (40, 0)]);
      expect(back.map((a) => (a.line, a.intraLineFraction)), [(1, later)]);
      expect(_label(tab, back.single), 'סימן א, סעיף א');
    });

    test('ספר אחר עם אותו טקסט — כמו היום: שורה לכל כותרת, בלי סעיף', () async {
      final tab = _tab('ספר הבדיקה');
      final back = await _backAfterVisiting(tab, [
        (1, _inSeif('ג')),
        (40, 0),
      ]);
      expect([for (final a in back) _label(tab, a)], ['סימן א']);
    });
  });
}
