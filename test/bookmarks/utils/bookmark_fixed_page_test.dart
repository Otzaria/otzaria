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

TextBookLoaded _loaded(TextBook book, {required bool fixed}) => TextBookLoaded(
  book: book,
  showLeftPane: false,
  content: const ['שורה', 'שורה', 'שורה', 'שורה'],
  fontSize: 18,
  showSplitView: false,
  showFixedPageView: fixed,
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

  test('the fixed page survives JSON and old records have none', () {
    final book = _Book();
    final saved = Bookmark.fromJson(
      Bookmark(ref: 'ברכות ב:', book: book, index: 2, fixedPage: page).toJson(),
    );
    expect(saved.fixedPage, page);
    final old = Bookmark.fromJson(
      Bookmark(ref: 'ברכות', book: book, index: 2).toJson(),
    );
    expect(old.fixedPage, isNull);
    expect(old.toJson().containsKey('fixedPage'), isFalse);
  });

  test('a malformed or stale stored page is dropped without throwing', () {
    final json = Bookmark(ref: 'ברכות', book: _Book(), index: 2).toJson();
    for (final value in <Object?>[
      'ב-ב',
      7,
      const <Object>[],
      {'tract': 'ברכות'},
      {'tract': '', 'stem': 'ב-ב'},
      {'tract': 'ברכות', 'stem': 3},
    ]) {
      final restored = Bookmark.fromJson({...json, 'fixedPage': value});
      expect(restored.fixedPage, isNull, reason: '$value');
      expect(restored.index, 2);
    }
  });

  test('a reader in fixed mode records its page; other views do not', () async {
    for (final fixed in [true, false]) {
      final book = _Book();
      final tab = TextBookTab(
        book: book,
        index: 2,
        blocOverride: StubTextBookBloc(_loaded(book, fixed: fixed)),
      );
      addTearDown(tab.dispose);
      tab.reportFixedPage(page);
      final bookmark = (await bookmarkFromReadingTab(tab))!;
      expect(bookmark.fixedPage, fixed ? page : null);
    }
  });

  test('reopening in fixed mode starts from the saved page', () async {
    final book = _Book();
    await FixedPagePreferences.save(book, true);
    addTearDown(() => FixedPagePreferences.save(book, false));
    final saved = Bookmark.fromJson(
      Bookmark(ref: 'ברכות ב:', book: book, index: 2, fixedPage: page).toJson(),
    );
    final tab = tabFromBookmark(saved) as TextBookTab;
    addTearDown(tab.dispose);
    expect(tab.fixedPage, page);

    await FixedPagePreferences.save(book, false);
    final text = tabFromBookmark(saved) as TextBookTab;
    addTearDown(text.dispose);
    expect(text.fixedPage, isNull, reason: 'the text view ignores the page');
  });
}
