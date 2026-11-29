import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/data/data_providers/library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_types.dart';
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
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_settings_manager.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/widgets/smart_text/smart_text.dart';

import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/stub_navigation_bloc.dart';
import '../../../test_helpers/stub_personal_notes_bloc.dart';
import '../../../test_helpers/stub_settings_bloc.dart';
import '../../../test_helpers/stub_tabs_bloc.dart';
import '../../../test_helpers/stub_text_book_bloc.dart';

const _content = ['בְּרֵאשִׁית בָּרָא', 'וְהָאָרֶץ הָיְתָה'];
const _targumSlot = TextDisplaySlot(
  target: TextTarget.targum,
  view: TextView.pageShape,
  channel: TextChannel.display,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    final root = Directory.systemTemp.createTempSync('page-shape-targum-');
    AppPaths.debugOverrideDataRootPath(root.path);
    await Settings.init(cacheProvider: MemoryCacheProvider());
    LibraryProviderManager.instance.resetForTesting();
    addTearDown(() async {
      try {
        try {
          await ErrorLogFile.flushPending();
        } finally {
          await SqliteDataProvider.instance.dispose();
        }
      } finally {
        AppPaths.debugOverrideDataRootPath(null);
        LibraryProviderManager.instance.resetForTesting();
        await root.delete(recursive: true);
      }
    });
  });

  testWidgets('חומש ותרגום מנוקדים לצד שני מפרשים בלי ניקוד', (
    tester,
  ) async {
    final harness = await _pumpReader(tester, suffix: 'inheritance');
    final targum = _commentary(harness.titles[0]);

    expect(
      tester.widget<SimpleTextViewer>(targum).commentaryDisplayTarget,
      TextTarget.targum,
    );
    _expectNikud(tester, _mainText(), removed: false);
    for (final title in harness.titles) {
      _expectNikud(tester, _commentary(title), removed: true);
    }

    harness.bloc.emitState(
      harness.loaded.copyWith(
        displayOverrides: TextDisplayLayer({
          _targumSlot: const TextDisplayPatch(nikud: MarkVisibility.show),
        }),
      ),
    );
    await tester.pump();
    await tester.pump();
    _expectNikud(tester, targum, removed: false);
    _expectNikud(tester, _mainText(), removed: false);
    for (final title in harness.titles.skip(1)) {
      _expectNikud(tester, _commentary(title), removed: true);
      expect(
        tester.widget<SimpleTextViewer>(_commentary(title))
            .commentaryDisplayTarget,
        TextTarget.commentary,
      );
    }

    // פינוי חלון הקישורים אינו מוחק את סיווג הטקסט שעדיין מוצג.
    harness.bloc.emitState(
      harness.loaded.copyWith(links: const [], linksByLine: const {}),
    );
    await tester.pump();
    await tester.pump();
    _expectNikud(tester, targum, removed: false);
    expect(
      tester.widget<SimpleTextViewer>(targum).commentaryDisplayTarget,
      TextTarget.targum,
    );

    harness.bloc.emitState(
      harness.loaded.copyWith(displayOverrides: TextDisplayLayer.empty),
    );
    await tester.pump();
    await tester.pump();
    _expectNikud(tester, targum, removed: true);
    expect(tester.takeException(), isNull);
  });

  testWidgets('טור עם קישורי תרגום ומפרש נשאר בפרופיל המפרשים', (
    tester,
  ) async {
    final harness = await _pumpReader(
      tester,
      suffix: 'mixed',
      mixedTargum: true,
    );
    harness.bloc.emitState(
      harness.loaded.copyWith(
        displayOverrides: TextDisplayLayer({
          _targumSlot: const TextDisplayPatch(nikud: MarkVisibility.show),
        }),
      ),
    );
    await tester.pump();
    await tester.pump();
    for (final title in harness.titles) {
      final viewer = _commentary(title);
      expect(
        tester.widget<SimpleTextViewer>(viewer).commentaryDisplayTarget,
        TextTarget.commentary,
      );
      _expectNikud(tester, viewer, removed: true);
    }
    _expectNikud(tester, _mainText(), removed: false);
    expect(tester.takeException(), isNull);
  });
}

Finder _mainText() => find.byWidgetPredicate(
  (widget) => widget is SimpleTextViewer && widget.isMainText,
);

Finder _commentary(String title) => find.byWidgetPredicate(
  (widget) =>
      widget is SimpleTextViewer &&
      !widget.isMainText &&
      widget.bookTitle == title,
);

void _expectNikud(
  WidgetTester tester,
  Finder viewer, {
  required bool removed,
}) {
  final rendered = tester.widgetList<SmartTextWidget>(
    find.descendant(of: viewer, matching: find.byType(SmartTextWidget)),
  );
  expect(rendered, isNotEmpty);
  for (final text in rendered) {
    expect(text.settings.removeNikud, removed, reason: text.text);
  }
}

class _Harness {
  const _Harness(this.bloc, this.titles);

  final EmittingStubTextBookBloc bloc;
  final List<String> titles;

  TextBookLoaded get loaded => bloc.state as TextBookLoaded;
}

Future<_Harness> _pumpReader(
  WidgetTester tester, {
  required String suffix,
  bool mixedTargum = false,
}) async {
  // שמות נפרדים מונעים שיתוף Future מהמטמון הסטטי בין שעוני בדיקות.
  final titles = [
    'אונקלוס $suffix',
    'רש"י $suffix',
    'רמב"ן $suffix',
  ];
  final provider = _CommentaryProvider(titles);
  tester.view.physicalSize = const Size(1800, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  LibraryProviderManager.instance.seedMappingsForTesting(
    mapping: {
      for (final title in titles)
        BookCompositeKey.create(
          title: title,
          categoryId: 1,
          fileType: 'txt',
        ): provider,
    },
    providers: [provider],
  );

  final columns = <String, String?>{
    'right': titles[0],
    'left': titles[1],
    'bottom': titles[2],
    'bottomRight': null,
  };
  final visibility = {
    for (final entry in columns.entries) entry.key: entry.value != null,
  };
  final book = TextBook(title: 'חומש $suffix');
  await PageShapeSettingsManager.saveConfiguration(
    book.title,
    columns,
    columnVisibility: visibility,
  );
  final links = [
    for (var line = 0; line < _content.length; line++)
      for (var i = 0; i < titles.length; i++)
        _link(
          titles[i],
          line,
          i == 0 ? LinkTypes.targum : LinkTypes.commentary,
        ),
    if (mixedTargum) _link(titles[0], 1, LinkTypes.commentary),
  ];
  final bloc = EmittingStubTextBookBloc(
    TextBookLoaded(
      book: book,
      showLeftPane: false,
      content: _content,
      fontSize: 18,
      showSplitView: false,
      showPageShapeView: true,
      isTanach: true,
      displayPolicy: TextDisplayPolicy(
        general: TextDisplayLayer.empty,
        tanach: TextDisplayLayer({
          TextDisplaySlot.root: const TextDisplayPatch(
            nikud: MarkVisibility.show,
          ),
          TextDisplaySlot.commentaryDisplay: const TextDisplayPatch(
            nikud: MarkVisibility.hide,
          ),
        }),
      ),
      activeCommentators: titles,
      commentatorGroups: const [],
      availableCommentators: titles,
      commentatorsLoaded: true,
      links: links,
      visibleLinks: const [],
      linksByLine: {
        for (var line = 0; line < _content.length; line++)
          line + 1: links.where((link) => link.index1 == line + 1).toList(),
      },
      tableOfContents: const [],
      visibleIndices: const [0],
      selectedIndex: 0,
      searchText: '',
    ),
  );
  final settings = StubSettingsBloc(SettingsState.initial());
  final notes = StubPersonalNotesBloc(const PersonalNotesState.initial());
  final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
  final tabs = StubTabsBloc(TabsState(tabs: [tab], currentTabIndex: 0));
  final navigation = StubNavigationBloc(
    const NavigationState(currentScreen: Screen.reading),
  );
  addTearDown(() async {
    try {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    } finally {
      try {
        await Future.wait([
          bloc.close(),
          settings.close(),
          notes.close(),
          tabs.close(),
          navigation.close(),
        ]);
      } finally {
        try {
          tab.dispose();
        } finally {
          await _finishDbReads(tester);
        }
      }
    }
  });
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
            defaultsLoader: (_, _) async => (
              commentators: columns,
              visibility: visibility,
            ),
          ),
        ),
      ),
    ),
  );
  await _pumpUntil(
    tester,
    () => titles.every((title) => _commentary(title).evaluate().isNotEmpty),
  );
  expect(_mainText(), findsOneWidget);
  for (final title in titles) {
    expect(_commentary(title), findsOneWidget);
  }
  await tester.pump();
  return _Harness(bloc, titles);
}

Link _link(String title, int line, String type) => Link(
  heRef: '$title ${line + 1}',
  index1: line + 1,
  path2: '$title.txt',
  index2: line + 1,
  connectionType: type,
  targetCategoryId: 1,
  targetFileType: 'txt',
);

Future<void> _pumpUntil(WidgetTester tester, bool Function() done) async {
  final deadline = Stopwatch()..start();
  while (!done() && deadline.elapsed < const Duration(seconds: 10)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(done(), isTrue);
}

Future<void> _finishDbReads(WidgetTester tester) async {
  final deadline = Stopwatch()..start();
  while ((DbReadWorker.hasPendingReads ||
          SqliteDataProvider.instance.debugIsInitializing) &&
      deadline.elapsed < const Duration(seconds: 10)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
  expect(DbReadWorker.hasPendingReads, isFalse);
  expect(SqliteDataProvider.instance.debugIsInitializing, isFalse);
}

class _CommentaryProvider extends Fake implements LibraryProvider {
  _CommentaryProvider(this.titles);

  final List<String> titles;

  @override
  String get displayName => 'Targum fixture';

  @override
  bool get isInitialized => true;

  @override
  int get priority => 0;

  @override
  String get providerId => 'targum-fixture';

  @override
  Future<List<Link>> getAllLinksForBook(
    String title,
    int categoryId,
    String fileType,
  ) async => const [];

  @override
  Future<Set<String>> getAvailableBookTitles() async => {
    for (final title in titles) '$title|1|txt',
  };

  @override
  Future<String?> getBookText(
    String title,
    int categoryId,
    String fileType, {
    BookSource preferSource = BookSource.official,
  }) async => 'פֵּירוּשׁ $title א\nפֵּירוּשׁ $title ב';

  @override
  Future<List<TocEntry>?> getBookToc(
    String title,
    int categoryId,
    String fileType, {
    BookSource preferSource = BookSource.official,
  }) async => const [];

  @override
  Future<String> getLinkContent(Link link) async => '';

  @override
  Future<bool> hasBook(String title, int categoryId, String fileType) async =>
      true;

  @override
  Future<void> initialize() async {}
}
