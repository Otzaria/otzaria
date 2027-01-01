// גלילת הספר כשחלונית המפרשים פתוחה ואין חיפוש: כל החלפת קישורים שולחת
// לחיפוש המפרשים בקשה ריקה, והמצב הריק שחוזר בנה מחדש את כל הרשימה.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/text_book/view/commentary_list_base.dart';

import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_settings_bloc.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

const int _commentatorCount = 14;
final List<String> _commentators = [
  for (var i = 0; i < _commentatorCount; i++) 'ספר $i',
];
const int _lineCount = 8;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  setUp(() {
    LibraryProviderManager.instance.resetForTesting();
    LibraryProviderManager.instance.seedMappingsForTesting(
      mapping: {
        for (final title in _commentators)
          BookCompositeKey.create(
            title: title,
            categoryId: 1,
            fileType: 'txt',
          ): _FakeLibraryProvider(),
      },
      providers: [_FakeLibraryProvider()],
    );
  });

  tearDown(() {
    LibraryProviderManager.instance.resetForTesting();
    // תוכן שנטען בבדיקה אחרת שייך לשעון המדומה שלה.
    Link.clearContentCache();
    debugOnRebuildDirtyWidget = null;
  });

  testWidgets('גלילה בלי חיפוש אינה בונה את הרשימה מחדש בגלל בקשת חיפוש ריקה', (
    tester,
  ) async {
    final bloc = await _pump(tester, _visibleWindowState(const [0, 1]));
    await tester.pumpAndSettle();

    var rebuilds = 0;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      if (element.widget is CommentaryListBase) rebuilds++;
    };
    for (var first = 1; first <= 5; first++) {
      bloc.emitState(_visibleWindowState([first, first + 1]));
      await tester.pumpAndSettle();
    }
    debugOnRebuildDirtyWidget = null;

    // התוכן נבנה מחדש מהמצב החדש של הספר; בקשת החיפוש הריקה אינה בונה שוב
    // את כל החלונית (ב-dev: פעמיים בכל צעד).
    expect(rebuilds, 0);
  });

  testWidgets('גלילה בזמן חיפוש בספר עדיין סופרת את התוצאות של החלון החדש', (
    tester,
  ) async {
    final query = ValueNotifier('המפרש');
    addTearDown(query.dispose);
    final bloc = await _pump(
      tester,
      _visibleWindowState(const [0, 1]),
      highlightQuery: query,
    );
    await _settle(tester);
    final list = tester.state<CommentaryListBaseState>(
      find.byType(CommentaryListBase),
    );
    // 14 מפרשים לשורה, ו-6 מופעים של "המפרש" בכל מפרש.
    expect(list.totalSearchResultsNotifier.value, 2 * 14 * 6);

    bloc.emitState(_visibleWindowState(const [1, 2, 3]));
    await _settle(tester);
    expect(list.totalSearchResultsNotifier.value, 3 * 14 * 6);

    query.value = '';
    await _settle(tester);
    expect(list.totalSearchResultsNotifier.value, 0);

    bloc.emitState(_visibleWindowState(const [2, 3]));
    await _settle(tester);
    query.value = 'המפרש';
    await _settle(tester);
    expect(list.totalSearchResultsNotifier.value, 2 * 14 * 6);
  });
}

/// כמו pumpAndSettle, וגם מריץ את הטיימר של חישוב החיפוש (250 מ"ש).
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
}

Future<EmittingStubTextBookBloc> _pump(
  WidgetTester tester,
  TextBookLoaded state, {
  ValueListenable<String>? highlightQuery,
}) async {
  final bloc = EmittingStubTextBookBloc(state);
  final settingsBloc = StubSettingsBloc();
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 20));
    await bloc.close();
    await settingsBloc.close();
  });

  await tester.pumpWidget(
    MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: bloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Scaffold(
            body: CommentaryListBase(
              openBookCallback: (_) {},
              fontSize: 18,
              showSearch: true,
              shrinkWrap: false,
              highlightQueryListenable: highlightQuery,
              onSelectedCommentatorsOverrideChanged: (_) {},
            ),
          ),
        ),
      ),
    ),
  );

  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  return bloc;
}

Link _link({required String title, required int lineIndex}) => Link(
  heRef: 'שורה ${lineIndex + 1}',
  index1: lineIndex + 1,
  path2: '$title.txt',
  index2: lineIndex + 1,
  connectionType: LinkTypes.commentary,
  targetCategoryId: 1,
  targetFileType: 'txt',
);

List<Link> _allLinks() => [
  for (var line = 0; line < _lineCount; line++)
    for (final title in _commentators) _link(title: title, lineIndex: line),
];

Map<int, List<Link>> _linksByLine() => {
  for (var line = 0; line < _lineCount; line++)
    line + 1: [
      for (final title in _commentators) _link(title: title, lineIndex: line),
    ],
};

/// אין בחירה: המפרשים נגזרים מחלון הנראוּת בלבד, כמו בגלילת הספר.
TextBookLoaded _visibleWindowState(List<int> visibleIndices) => TextBookLoaded(
  book: TextBook(title: 'ספר בדיקה'),
  showLeftPane: false,
  content: [for (var i = 0; i < _lineCount; i++) 'שורה $i'],
  fontSize: 18,
  showSplitView: false,
  activeCommentators: _commentators,
  commentatorGroups: [
    CommentatorGroup(title: 'ראשונים', commentators: _commentators),
  ],
  availableCommentators: _commentators,
  links: _allLinks(),
  visibleLinks: const [],
  linksByLine: _linksByLine(),
  tableOfContents: const [],
  visibleIndices: visibleIndices,
  selectedIndices: const {},
  searchText: '',
);

class _FakeLibraryProvider implements LibraryProvider {
  @override
  String get displayName => 'Fake';

  @override
  bool get isInitialized => true;

  @override
  int get priority => 0;

  @override
  String get providerId => 'fake';

  @override
  Future<Library> buildLibraryCatalog(
    Map<String, Map<String, dynamic>> metadata,
    String rootPath,
  ) async {
    throw UnimplementedError();
  }

  @override
  Future<List<Link>> getAllLinksForBook(
    String title,
    int categoryId,
    String fileType,
  ) async {
    return const [];
  }

  @override
  Future<Set<String>> getAvailableBookTitles() async => {
    for (final title in _commentators) '$title|1|txt',
  };

  @override
  Future<String?> getBookText(
    String title,
    int categoryId,
    String fileType, {
    BookSource preferSource = BookSource.official,
  }) async {
    return null;
  }

  @override
  Future<List<TocEntry>?> getBookToc(
    String title,
    int categoryId,
    String fileType, {
    BookSource preferSource = BookSource.official,
  }) async {
    return const [];
  }

  @override
  Future<String> getLinkContent(Link link) async =>
      'תוכן המפרש לשורה ${link.index1}. ' * 6;

  @override
  Future<bool> hasBook(String title, int categoryId, String fileType) async =>
      true;

  @override
  Future<void> initialize() async {}

  @override
  Future<Map<String, List<Book>>> loadBooks(
    Map<String, Map<String, dynamic>> metadata,
  ) async {
    return const {};
  }
}
