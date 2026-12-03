import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/models/commentators_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';

import '../test_helpers/memory_cache_provider.dart';
import '../test_helpers/stub_text_book_bloc.dart';

TextBookLoaded _loaded(TextBook book) => TextBookLoaded(
  book: book,
  content: const ['שורה א'],
  fontSize: 35,
  commentatorsFontSize: 30,
  showLeftPane: false,
  showSplitView: false,
  activeCommentators: const [],
  commentatorGroups: const [],
  availableCommentators: const [],
  links: const [],
  linksByLine: const {},
  tableOfContents: const [],
  visibleIndices: const [0],
  searchText: '',
);

OpenedTab _newTab({required bool commentary}) {
  final book = TextBook(id: 7, title: 'אותו ספר', categoryId: 2);
  final source = TextBookTab(
    book: book,
    index: 0,
    blocOverride: StubTextBookBloc(_loaded(book)),
  );
  return commentary
      ? CommentatorsTab(
          sourceTab: source,
          disposeSourceTabOnDispose: true,
          blocOverride: StubTextBookBloc(_loaded(book)),
        )
      : source;
}

TextBookState _state(OpenedTab tab) => switch (tab) {
  TextBookTab() => tab.blocState,
  CommentatorsTab() => tab.blocState,
  _ => throw ArgumentError.value(tab),
};

T _own<T extends OpenedTab>(T tab) {
  addTearDown(tab.dispose);
  return tab;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  for (final commentary in [false, true]) {
    test('שכפול ושחזור אינם משמרים זום מקומי: מפרשים $commentary', () {
      final original = _own(_newTab(commentary: commentary));
      expect((_state(original) as TextBookLoaded).commentatorsFontSize, 30);
      final json = original.toJson();
      expect(json, isNot(contains('commentaryFontSizes')));
      expect(json, isNot(contains('commentatorsFontSize')));
      expect(json, isNot(contains('fontSize')));

      final clone = _own(original.clone());
      final restored = _own(OpenedTab.fromJson(json));
      final transferred = _own(OpenedTab.fromJson(original.toTransferJson()));
      for (final tab in [clone, restored, transferred]) {
        expect(_state(tab), isA<TextBookInitial>());
        expect(tab.toJson(), isNot(contains('commentaryFontSizes')));
      }
      expect((_state(original) as TextBookLoaded).fontSize, 35);
      expect((_state(original) as TextBookLoaded).commentatorsFontSize, 30);
    });

    test('מידע זום מה־PR הישן אינו מוחזר לקובץ: מפרשים $commentary', () {
      final original = _own(_newTab(commentary: commentary));
      final json = original.toJson()
        ..['commentaryFontSizes'] = {'regular': 33, 'pageShape': 21};
      if (json['sourceTab'] case final Map<String, dynamic> source) {
        source['commentaryFontSizes'] = {'regular': 32};
      }
      final restored = _own(OpenedTab.fromJson(json));
      expect(_state(restored), isA<TextBookInitial>());
      final saved = restored.toJson();
      expect(saved, isNot(contains('commentaryFontSizes')));
      if (saved['sourceTab'] case final Map<String, dynamic> source) {
        expect(source, isNot(contains('commentaryFontSizes')));
      }
    });
  }
}
