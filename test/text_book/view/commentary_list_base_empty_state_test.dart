// טסט רגרסיה: כשאין תוכן מפרש זמין (בין אם אין קישורים בכלל, ובין אם יש
// קישורים אבל אף אחד מהם לא תואם למפרשים הנבחרים) יש להציג מסך ריק ידידותי
// ולא שגיאה קשיחה. פורום: https://otzaria.org/forum/topic/173, קומיט cf73a4d93.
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
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/commentary_list_base.dart';

import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_settings_bloc.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  setUp(() {
    LibraryProviderManager.instance.resetForTesting();
    LibraryProviderManager.instance.seedMappingsForTesting(
      mapping: {
        BookCompositeKey.create(
          title: 'מפרש בדיקה',
          categoryId: 1,
          fileType: 'txt',
        ): _FakeLibraryProvider(),
      },
      providers: [_FakeLibraryProvider()],
    );
  });

  tearDown(() {
    LibraryProviderManager.instance.resetForTesting();
  });

  group('CommentaryListBase - מסך ריק ידידותי כשאין תוכן מפרש', () {
    testWidgets('אין קישורי מפרשים בכלל לקטע - מוצג טקסט ידידותי ולא שגיאה', (
      tester,
    ) async {
      final bloc = StubTextBookBloc(_stateWithoutLinks());
      addTearDown(() async => bloc.close());
      final settingsBloc = StubSettingsBloc(SettingsState.initial());
      addTearDown(() async => settingsBloc.close());

      await _pump(tester, textBookBloc: bloc, settingsBloc: settingsBloc);

      expect(find.text('לא נמצאו מפרשים לקטע הנבחר'), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(find.byType(ErrorWidget), findsNothing);
    });

    testWidgets(
      'יש קישורי מפרשים אך אף אחד לא תואם למפרשים הנבחרים - מוצג טקסט ידידותי ולא שגיאה',
      (tester) async {
        final bloc = StubTextBookBloc(_stateWithIrrelevantLinks());
        addTearDown(() async => bloc.close());
        final settingsBloc = StubSettingsBloc(SettingsState.initial());
        addTearDown(() async => settingsBloc.close());

        await _pump(tester, textBookBloc: bloc, settingsBloc: settingsBloc);

        expect(find.text('לא נמצאו מפרשים מהנבחרים לקטע זה'), findsOneWidget);
        expect(tester.takeException(), isNull);
        expect(find.byType(ErrorWidget), findsNothing);
      },
    );

    testWidgets(
      'יש קישורי מפרשים אך לא נבחרו מפרשים כלל - נפתחת בחירת מפרשים ולא שגיאה',
      (tester) async {
        final bloc = StubTextBookBloc(_stateWithLinksNoActiveCommentators());
        addTearDown(() async => bloc.close());
        final settingsBloc = StubSettingsBloc(SettingsState.initial());
        addTearDown(() async => settingsBloc.close());

        await _pump(tester, textBookBloc: bloc, settingsBloc: settingsBloc);

        expect(find.text('בחירת מפרשים'), findsOneWidget);
        expect(tester.takeException(), isNull);
        expect(find.byType(ErrorWidget), findsNothing);
      },
    );
  });

  for (final useAvailableCommentators in [false, true]) {
    testWidgets(
      'סיום טעינת קישורים ללא שינוי ברשימה מרענן את המצב '
      '(${useAvailableCommentators ? 'כרטיסייה' : 'חלונית'})',
      (tester) async {
        final initial = _stateWithoutLinks().copyWith(
          commentatorsLoaded: true,
          linksLoading: true,
        );
        final bloc = EmittingStubTextBookBloc(initial);
        addTearDown(bloc.close);
        final settingsBloc = StubSettingsBloc(SettingsState.initial());
        addTearDown(settingsBloc.close);

        await _pump(
          tester,
          textBookBloc: bloc,
          settingsBloc: settingsBloc,
          useAvailableCommentators: useAvailableCommentators,
          settle: false,
        );
        expect(find.text('טוען מפרשים...'), findsOneWidget);

        // כמו SetLinksLoading(false) במסלול כשל: הקישורים עצמם לא השתנו.
        bloc.emitState(initial.copyWith(linksLoading: false));
        await tester.pumpAndSettle();
        expect(find.text('טוען מפרשים...'), findsNothing);
        expect(find.text('לא נמצאו מפרשים לקטע הנבחר'), findsOneWidget);

        // גם ניסיון טעינה נוסף צריך להציג את המצב העדכני.
        bloc.emitState(initial);
        await tester.pump();
        await tester.pump();
        expect(find.text('טוען מפרשים...'), findsOneWidget);
        expect(find.text('לא נמצאו מפרשים לקטע הנבחר'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('שינוי מצב טעינת קישורים לא בונה מחדש רשימה עם קישורים', (
    tester,
  ) async {
    final link = Link(
      heRef: 'בראשית א',
      index1: 1,
      path2: 'מפרש בדיקה.txt',
      index2: 1,
      connectionType: 'COMMENTARY',
      targetCategoryId: 1,
      targetFileType: 'txt',
    );
    final initial = _stateWithoutLinks().copyWith(
      links: [link],
      linksByLine: {
        1: [link],
      },
    );
    final bloc = EmittingStubTextBookBloc(initial);
    addTearDown(bloc.close);
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    addTearDown(settingsBloc.close);

    await _pump(tester, textBookBloc: bloc, settingsBloc: settingsBloc);
    expect(find.textContaining('זהו פירוש לבדיקה'), findsOneWidget);

    var builds = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is BlocBuilder<TextBookBloc, TextBookState>) builds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);

    bloc.emitState(initial.copyWith(linksLoading: true));
    await tester.pump();
    bloc.emitState(initial);
    await tester.pump();

    expect(builds, 0);
    expect(find.text('טוען מפרשים...'), findsNothing);
  });

  // רגרסיה #5225: ספר בלי מפרשים הציג ספינר אינסופי בכרטיסיית המפרשים.
  group('CommentaryListBase - כרטיסיית מפרשים בספר ללא מפרשים', () {
    testWidgets('אחרי סיום הטעינה ואין מפרשים - הודעה במקום ספינר', (
      tester,
    ) async {
      final bloc = StubTextBookBloc(
        _stateWithoutCommentators(commentatorsLoaded: true),
      );
      addTearDown(() async => bloc.close());
      final settingsBloc = StubSettingsBloc(SettingsState.initial());
      addTearDown(() async => settingsBloc.close());

      await _pump(
        tester,
        textBookBloc: bloc,
        settingsBloc: settingsBloc,
        useAvailableCommentators: true,
      );

      expect(find.text('אין מפרשים לספר זה'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('טוען מפרשים...'), findsNothing);
    });

    testWidgets('לפני סיום הטעינה - מוצג ספינר', (tester) async {
      final bloc = StubTextBookBloc(
        _stateWithoutCommentators(commentatorsLoaded: false),
      );
      addTearDown(() async => bloc.close());
      final settingsBloc = StubSettingsBloc(SettingsState.initial());
      addTearDown(() async => settingsBloc.close());

      await _pump(
        tester,
        textBookBloc: bloc,
        settingsBloc: settingsBloc,
        useAvailableCommentators: true,
        settle: false,
      );

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('אין מפרשים לספר זה'), findsNothing);
    });
  });
}

Future<void> _pump(
  WidgetTester tester, {
  required TextBookBloc textBookBloc,
  required SettingsBloc settingsBloc,
  bool useAvailableCommentators = false,
  bool settle = true,
}) async {
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 20));
  });

  await tester.pumpWidget(
    MaterialApp(
      home: MultiBlocProvider(
        providers: [
          BlocProvider<TextBookBloc>.value(value: textBookBloc),
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
        ],
        child: Scaffold(
          body: CommentaryListBase(
            openBookCallback: _noopOpenBook,
            fontSize: 18,
            showSearch: true,
            shrinkWrap: false,
            useAvailableCommentators: useAvailableCommentators,
          ),
        ),
      ),
    ),
  );

  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

void _noopOpenBook(_) {}

TextBookLoaded _stateWithoutCommentators({required bool commentatorsLoaded}) {
  return TextBookLoaded(
    book: TextBook(title: 'ספר בדיקה'),
    showLeftPane: false,
    content: const ['שורה א'],
    fontSize: 18,
    showSplitView: false,
    activeCommentators: const [],
    commentatorGroups: const [],
    availableCommentators: const [],
    commentatorsLoaded: commentatorsLoaded,
    linksLoading: true,
    links: const [],
    visibleLinks: const [],
    linksByLine: const {},
    tableOfContents: const [],
    removeNikud: false,
    visibleIndices: const [0],
    selectedIndex: 0,
    searchText: '',
  );
}

TextBookLoaded _stateWithoutLinks() {
  return TextBookLoaded(
    book: TextBook(title: 'ספר בדיקה'),
    showLeftPane: false,
    content: const ['שורה א'],
    fontSize: 18,
    showSplitView: false,
    activeCommentators: const ['מפרש בדיקה'],
    commentatorGroups: const [],
    availableCommentators: const ['מפרש בדיקה'],
    links: const [],
    visibleLinks: const [],
    linksByLine: const {},
    tableOfContents: const [],
    removeNikud: false,
    visibleIndices: const [0],
    selectedIndex: 0,
    searchText: '',
  );
}

TextBookLoaded _stateWithIrrelevantLinks() {
  // הקישור קיים עבור מפרש אחר ("מפרש אחר"), שאינו נמצא ברשימת activeCommentators.
  final link = Link(
    heRef: 'בראשית א',
    index1: 1,
    path2: 'מפרש אחר.txt',
    index2: 1,
    connectionType: 'COMMENTARY',
    targetCategoryId: 1,
    targetFileType: 'txt',
  );

  return TextBookLoaded(
    book: TextBook(title: 'ספר בדיקה'),
    showLeftPane: false,
    content: const ['שורה א'],
    fontSize: 18,
    showSplitView: false,
    activeCommentators: const ['מפרש בדיקה'],
    commentatorGroups: const [],
    availableCommentators: const ['מפרש בדיקה', 'מפרש אחר'],
    links: [link],
    visibleLinks: const [],
    linksByLine: {
      1: [link],
    },
    tableOfContents: const [],
    removeNikud: false,
    visibleIndices: const [0],
    selectedIndex: 0,
    searchText: '',
  );
}

TextBookLoaded _stateWithLinksNoActiveCommentators() {
  final link = Link(
    heRef: 'בראשית א',
    index1: 1,
    path2: 'מפרש בדיקה.txt',
    index2: 1,
    connectionType: 'COMMENTARY',
    targetCategoryId: 1,
    targetFileType: 'txt',
  );

  return TextBookLoaded(
    book: TextBook(title: 'ספר בדיקה'),
    showLeftPane: false,
    content: const ['שורה א'],
    fontSize: 18,
    showSplitView: false,
    activeCommentators: const [],
    commentatorGroups: const [],
    availableCommentators: const ['מפרש בדיקה'],
    links: [link],
    visibleLinks: const [],
    linksByLine: {
      1: [link],
    },
    tableOfContents: const [],
    removeNikud: false,
    visibleIndices: const [0],
    selectedIndex: 0,
    searchText: '',
  );
}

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
  String get sourceIndicator => 'T';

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
  Future<Set<String>> getAvailableBookTitles() async {
    return {'מפרש בדיקה|1|txt'};
  }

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
  Future<String> getLinkContent(Link link) async {
    return 'זהו פירוש לבדיקה עם טקסט שניתן לבחור';
  }

  @override
  Future<bool> hasBook(String title, int categoryId, String fileType) async {
    return true;
  }

  @override
  Future<void> initialize() async {}

  @override
  Future<Map<String, List<Book>>> loadBooks(
    Map<String, Map<String, dynamic>> metadata,
  ) async {
    return const {};
  }
}
