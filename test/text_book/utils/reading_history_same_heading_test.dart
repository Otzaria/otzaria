import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

/// טאב שהכותרות שלו נפתחות בשורות [headings] (שורה → טקסט הכותרת).
TextBookTab _tab(Map<int, String> headings) {
  final book = TextBook(title: 'ספר הבדיקה');
  final bloc = StubTextBookBloc(
    TextBookLoaded(
      book: book,
      showLeftPane: false,
      content: List.filled(100, 'שורה'),
      fontSize: 18,
      showSplitView: false,
      activeCommentators: const [],
      commentatorGroups: const [],
      availableCommentators: const [],
      links: const [],
      visibleLinks: const [],
      linksByLine: const {},
      tableOfContents: [
        for (final MapEntry(key: line, value: text) in headings.entries)
          TocEntry(text: text, index: line, level: 2),
      ],
      removeNikud: false,
      removePunctuation: false,
      visibleIndices: const [0],
      selectedIndex: 0,
      searchText: '',
      searchMode: SearchMode.exact,
    ),
  );
  final tab = TextBookTab(
    book: book,
    index: 5,
    initialReadingAnchor: const ReadingAnchor(line: 5),
    blocOverride: bloc,
  );
  addTearDown(() async {
    tab.lines.dispose();
    await bloc.close();
  });
  return tab;
}

Future<List<int>> _backAfterVisiting(TextBookTab tab, List<int> places) async {
  for (final line in places) {
    await tab.lines.jumpToLine(line);
  }
  return tab.lines.backHistory.anchors.map((anchor) => anchor.line).toList();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => Settings.init(cacheProvider: MemorySettingsCache()));

  group('מיקומים קודמים: שני מקומות באותה כותרת ברצף (issue #7251)', () {
    test('שורה אחת, עם המקום החדש יותר', () async {
      final tab = _tab({0: 'פרק א', 30: 'פרק ב'});
      // 5 ו-10 בפרק א: היציאה מ-10 מעדכנת את השורה של 5 במקום להוסיף שורה.
      expect(await _backAfterVisiting(tab, [10, 40, 50]), [40, 10]);
    });

    test('כותרות שונות עם אותו טקסט נשארות נפרדות', () async {
      final tab = _tab({0: 'פרק א', 30: 'פרק א'});
      expect(await _backAfterVisiting(tab, [40, 50]), [40, 5]);
    });

    test('לפני הכותרת הראשונה — כמו היום', () async {
      final tab = _tab({30: 'פרק א'});
      expect(await _backAfterVisiting(tab, [10, 40]), [10, 5]);
    });

    test('ספר בלי תוכן עניינים — כמו היום', () async {
      final tab = _tab({});
      expect(await _backAfterVisiting(tab, [10, 20]), [10, 5]);
    });
  });
}
