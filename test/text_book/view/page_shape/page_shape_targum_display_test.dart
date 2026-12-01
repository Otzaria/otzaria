import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/page_shape/page_shape_screen.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';
import 'package:otzaria/text_display/text_display_exports.dart';

import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/stub_navigation_bloc.dart';
import '../../../test_helpers/stub_personal_notes_bloc.dart';
import '../../../test_helpers/stub_settings_bloc.dart';
import '../../../test_helpers/stub_tabs_bloc.dart';
import '../../../test_helpers/stub_text_book_bloc.dart';

const _targum = 'טור מתורגם 6112';
const _commentary = 'מפרש רגיל 6112';
const _names = [_targum, _commentary];
const _columns = ['left', 'right', 'bottom', 'bottomRight'];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('ניקוד תרגום נפרד בתוכן הטורים, נשמר בחלון ריק ובפתיחה מחדש', (
    tester,
  ) async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    LibraryProviderManager.instance.resetForTesting();
    addTearDown(LibraryProviderManager.instance.resetForTesting);
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final provider = _TextProvider();
    LibraryProviderManager.instance.seedMappingsForTesting(
      mapping: {
        for (final title in _names)
          BookCompositeKey.create(
            title: title,
            categoryId: 1,
            fileType: 'txt',
          ): provider,
      },
      providers: [provider],
    );
    final book = TextBook(title: 'בראשית 6112', id: 1, categoryId: 1);
    final original = _state(book);
    final bloc = EmittingStubTextBookBloc(original);
    final settings = StubSettingsBloc(SettingsState.initial());
    final notes = StubPersonalNotesBloc(const PersonalNotesState.initial());
    final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
    final tabs = StubTabsBloc(TabsState(tabs: [tab], currentTabIndex: 0));
    final navigation = StubNavigationBloc(
      const NavigationState(currentScreen: Screen.reading),
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await bloc.close();
      await settings.close();
      await notes.close();
      await tabs.close();
      await navigation.close();
      tab.dispose();
    });

    final summary = Completer<List<LinkTargetSummary>?>();
    var calls = 0;
    Future<List<LinkTargetSummary>?> loadSummary(TextBook current) async {
      calls++;
      return summary.future;
    }

    Future<void> open({bool targumOnLeft = false}) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: bloc),
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<PersonalNotesBloc>.value(value: notes),
            BlocProvider<TabsBloc>.value(value: tabs),
            BlocProvider<NavigationBloc>.value(value: navigation),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: PageShapeScreen(
                openBookCallback: (_) {},
                tab: tab,
                linkSummaryLoader: loadSummary,
                defaultsLoader: (_, _) async => (
                  commentators: <String, String?>{
                    'left': targumOnLeft ? _targum : _commentary,
                    'right': targumOnLeft ? _commentary : _targum,
                    'bottom': null,
                    'bottomRight': null,
                  },
                  visibility: <String, bool>{
                    for (final column in _columns)
                      column: column == 'left' || column == 'right',
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            _viewer(_targum).evaluate().isNotEmpty &&
            _viewer(_commentary).evaluate().isNotEmpty,
      );
    }

    await open();
    expect(calls, 1);
    expect(tester.widget<SimpleTextViewer>(_viewer(_targum)).isTargum, isFalse);
    expect(_rendered(tester, _targum), contains('תרגום'));
    expect(_rendered(tester, _targum), isNot(contains('תַּרְגּוּם')));
    summary.complete(const [
      LinkTargetSummary(
        targetTitle: _targum,
        connectionType: 'TARGUM',
        linkCount: 100,
      ),
      LinkTargetSummary(
        targetTitle: _commentary,
        connectionType: 'COMMENTARY',
        linkCount: 100,
      ),
    ]);
    await _pumpUntil(
      tester,
      () => tester.widget<SimpleTextViewer>(_viewer(_targum)).isTargum,
    );
    expect(_rendered(tester, _targum), contains('תַּרְגּוּם'));
    expect(_rendered(tester, _commentary), contains('פירוש'));
    expect(_rendered(tester, _commentary), isNot(contains('פֵּירוּשׁ')));
    expect(tester.widget<SimpleTextViewer>(_viewer(_targum)).content, [
      'תַּרְגּוּם',
    ]);
    expect(tester.widget<SimpleTextViewer>(_viewer(_commentary)).content, [
      'פֵּירוּשׁ',
    ]);
    expect((bloc.state as TextBookLoaded).content, ['גּוּף']);
    final main = find.byWidgetPredicate(
      (widget) => widget is SimpleTextViewer && widget.isMainText,
    );
    expect(_richText(tester, main), contains('גּוּף'));

    // שינוי חלון הקישורים אינו מפעיל מחדש את סיכום הספר ואינו מבטל את הסוג.
    bloc.emitState(
      original.copyWith(
        links: [
          Link(
            heRef: '',
            index1: 1,
            path2: _commentary,
            index2: 1,
            connectionType: 'COMMENTARY',
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    bloc.emitState(original.copyWith(links: <Link>[]));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(_rendered(tester, _targum), contains('תַּרְגּוּם'));

    // אותו שם בספרייה אחרת אינו מסווג את הטקסט הרשמי שכבר נטען.
    final otherSource = TextBook(
      title: book.title,
      id: book.id,
      categoryId: book.categoryId,
      source: BookSource.attached('another-library'),
    );
    bloc.emitState(
      original.copyWith(
        book: otherSource,
        content: const ['גּוּף מִמָּקוֹר אַחֵר'],
        contentVersion: original.contentVersion + 1,
      ),
    );
    await _pumpUntil(
      tester,
      () =>
          calls == 2 &&
          _viewer(_targum).evaluate().isNotEmpty &&
          !tester.widget<SimpleTextViewer>(_viewer(_targum)).isTargum,
    );
    expect(_rendered(tester, _targum), contains('תרגום'));
    expect(_rendered(tester, _targum), isNot(contains('תַּרְגּוּם')));

    // פתיחה מחדש קוראת metadata מחדש ומשתמשת בשכבה שעברה serialization.
    await tester.pumpWidget(const SizedBox.shrink());
    bloc.emitState(
      original.copyWith(
        displayOverrides: TextDisplayLayer.fromJson(
          original.displayOverrides.toJson(),
        ),
      ),
    );
    await open(targumOnLeft: true);
    await _pumpUntil(
      tester,
      () => tester.widget<SimpleTextViewer>(_viewer(_targum)).isTargum,
    );
    expect(calls, 3);
    expect(_rendered(tester, _targum), contains('תַּרְגּוּם'));
    expect(_rendered(tester, _commentary), contains('פירוש'));
    expect(tester.takeException(), isNull);
  });
}

Finder _viewer(String title) => find.byWidgetPredicate(
  (widget) => widget is SimpleTextViewer && widget.bookTitle == title,
);

String _richText(WidgetTester tester, Finder parent) => tester
    .widgetList<RichText>(
      find.descendant(
        of: parent,
        matching: find.byWidgetPredicate((widget) => widget is RichText),
      ),
    )
    .map((widget) => widget.text.toPlainText())
    .join('\n');

String _rendered(WidgetTester tester, String title) =>
    _richText(tester, _viewer(title));

Future<void> _pumpUntil(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(done(), isTrue);
}

TextBookLoaded _state(TextBook book) => TextBookLoaded(
  book: book,
  content: const ['גּוּף'],
  fontSize: 18,
  showLeftPane: false,
  showSplitView: false,
  showPageShapeView: true,
  activeCommentators: _names,
  commentatorGroups: const [
    CommentatorGroup(title: 'מפרשים', commentators: _names),
  ],
  availableCommentators: _names,
  links: const [],
  linksByLine: const {},
  tableOfContents: const [],
  visibleIndices: const [0],
  selectedIndex: 0,
  searchText: '',
  displayOverrides: TextDisplayLayer.fromJson({
    'body.pageShape.display': {'nikud': 'show'},
    'commentary.pageShape.display': {'nikud': 'hide'},
    'targum.pageShape.display': {'nikud': 'show'},
  }),
);

class _TextProvider extends Fake implements LibraryProvider {
  @override
  String get displayName => 'Page-shape test';
  @override
  bool get isInitialized => true;
  @override
  int get priority => 0;
  @override
  String get providerId => 'page-shape-targum';
  @override
  String get sourceIndicator => 'T';
  @override
  Future<void> initialize() async {}
  @override
  Future<Set<String>> getAvailableBookTitles() async => {
    for (final title in _names) '$title|1|txt',
  };
  @override
  Future<String?> getBookText(
    String title,
    int categoryId,
    String fileType, {
    BookSource preferSource = BookSource.official,
  }) async => title == _targum ? 'תַּרְגּוּם' : 'פֵּירוּשׁ';
  @override
  Future<List<TocEntry>?> getBookToc(
    String title,
    int categoryId,
    String fileType, {
    BookSource preferSource = BookSource.official,
  }) async => const [];
  @override
  Future<List<Link>> getAllLinksForBook(
    String title,
    int categoryId,
    String fileType,
  ) async => const [];
  @override
  Future<bool> hasBook(String title, int categoryId, String fileType) async =>
      _names.contains(title);
  @override
  Future<String> getLinkContent(Link link) async => '';
  @override
  Future<Map<String, List<Book>>> loadBooks(
    Map<String, Map<String, dynamic>> metadata,
  ) async => const {};
  @override
  Future<Library> buildLibraryCatalog(
    Map<String, Map<String, dynamic>> metadata,
    String rootPath,
  ) async => throw UnimplementedError();
}
