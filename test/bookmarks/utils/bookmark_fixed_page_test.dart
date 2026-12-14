import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/bookmarks/utils/bookmark_from_tab.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/tzurat_hadaf/models/talmud_daf_ref.dart';
import 'package:otzaria/tzurat_hadaf/repository/fixed_page_preferences.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

class _Book extends TextBook {
  _Book() : super(title: 'ברכות', id: 7);

  @override
  Future<List<TocEntry>> get tableOfContents => Future.value(const []);
}

TextBookLoaded _loaded(TextBook book) => TextBookLoaded(
  book: book,
  showLeftPane: false,
  content: const ['שורה', 'שורה', 'שורה', 'שורה'],
  fontSize: 18,
  showSplitView: false,
  showFixedPageView: true,
  activeCommentators: const [],
  commentatorGroups: const [],
  availableCommentators: const [],
  links: const [],
  visibleLinks: const [],
  linksByLine: const {},
  tableOfContents: const [],
  removeNikud: false,
  removePunctuation: false,
  visibleIndices: const [2, 3],
  continuousReadingMode: true,
  searchText: '',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => Settings.init(cacheProvider: MemorySettingsCache()));
  const page = TalmudDafRef('ברכות', 'ב-ב');

  test('the fixed page travels in the reading anchor of a bookmark', () async {
    final book = _Book();
    final tab = TextBookTab(
      book: book,
      index: 2,
      blocOverride: StubTextBookBloc(_loaded(book)),
    );
    addTearDown(tab.dispose);
    tab.lines.reportExternalLine(3, viewHint: page.viewHint);
    final saved = Bookmark.fromJson(
      (await bookmarkFromReadingTab(tab))!.toJson(),
    );
    expect(saved.index, 3);
    expect(TalmudDafRef.fromViewHint(saved.readingAnchor?.viewHint), page);

    await FixedPagePreferences.save(book, true);
    addTearDown(() => FixedPagePreferences.save(book, false));
    final reopened = tabFromBookmark(saved) as TextBookTab;
    addTearDown(reopened.dispose);
    expect(TalmudDafRef.fromViewHint(reopened.readingAnchor.viewHint), page);
  });
}
