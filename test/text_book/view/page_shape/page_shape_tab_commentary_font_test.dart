import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/book_common/view/tab_commentary_font_size_scope.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_event.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/text_book/view/commentary_list_base.dart';
import 'package:otzaria/text_book/view/page_shape/page_shape_screen.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_commentary_selection.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_settings_manager.dart';

import '../../../test_helpers/memory_cache_provider.dart';

const _columns = ['left', 'right', 'bottom', 'bottomRight'];
const _bookTitle = 'ספר בעל שתי כרטיסיות';

class _BookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _BookBloc()
    : super(
        TextBookLoaded(
          book: TextBook(title: _bookTitle),
          content: const ['שורת מקור'],
          fontSize: 18,
          showLeftPane: false,
          showSplitView: false,
          showPageShapeView: true,
          activeCommentators: const [kNotesCommentatorTitle],
          commentatorGroups: const [],
          availableCommentators: const [kNotesCommentatorTitle],
          commentatorsLoaded: true,
          links: const [],
          visibleLinks: const [],
          linksByLine: const {},
          tableOfContents: const [],
          visibleIndices: const [0],
          selectedIndex: 0,
          searchText: '',
          bookNotes: (BookNotesBuilder()..add(0, 0, 'א', 'תוכן הערה')).build(),
        ),
      ) {
    on<TextBookEvent>((event, emit) {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SettingsBloc extends Bloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  _SettingsBloc()
    : super(SettingsState.initial().copyWith(commentatorsFontSize: 22)) {
    on<SettingsEvent>((event, emit) => events.add(event));
  }

  final events = <SettingsEvent>[];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NotesBloc extends Bloc<PersonalNotesEvent, PersonalNotesState>
    implements PersonalNotesBloc {
  _NotesBloc() : super(const PersonalNotesState.initial()) {
    on<PersonalNotesEvent>((event, emit) {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TabsBloc extends Bloc<TabsEvent, TabsState> implements TabsBloc {
  _TabsBloc(List<TextBookTab> tabs)
    : super(TabsState(tabs: tabs, currentTabIndex: 0)) {
    on<TabsEvent>((event, emit) {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NavigationBloc extends Bloc<NavigationEvent, NavigationState>
    implements NavigationBloc {
  _NavigationBloc()
    : super(const NavigationState(currentScreen: Screen.reading)) {
    on<NavigationEvent>((event, emit) {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _finish(
  WidgetTester tester,
  Future<void> Function() action,
) async {
  final done = Completer<void>();
  Object? error;
  StackTrace? stack;
  Future<void>.sync(action).then(
    (_) => done.complete(),
    onError: (Object caught, StackTrace trace) {
      error = caught;
      stack = trace;
      done.complete();
    },
  );
  for (var i = 0; !done.isCompleted && i < 500; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2)),
    );
    await tester.pump(Duration.zero);
  }
  expect(done.isCompleted, isTrue, reason: 'Page-shape cleanup must complete.');
  if (error != null) Error.throwWithStackTrace(error!, stack!);
}

Future<void> _drainReads(WidgetTester tester) async {
  for (var i = 0; i < 500; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2)),
    );
    await tester.pump(Duration.zero);
    if (!DbReadWorker.hasPendingReads &&
        !SqliteDataProvider.instance.debugIsInitializing) {
      return;
    }
  }
  fail('Page-shape reads did not finish before disposing the test database.');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    final root = Directory.systemTemp.createTempSync('tab-page-shape-font-');
    AppPaths.debugOverrideDataRootPath(root.path);
    addTearDown(() async {
      LibraryProviderManager.instance.resetForTesting();
      AppPaths.debugOverrideDataRootPath(null);
      await root.delete(recursive: true);
    });
    await Settings.init(cacheProvider: MemoryCacheProvider());
    LibraryProviderManager.instance.resetForTesting();
    await PageShapeSettingsManager.saveCommentaryFontSize(16);
  });

  for (final multiple in [false, true]) {
    testWidgets(
      'page-shape ${multiple ? 'list' : 'column'} uses its owning tab font live',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(2800, 1100));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final books = [_BookBloc(), _BookBloc()];
        final notes = [_NotesBloc(), _NotesBloc()];
        final tabs = [
          for (final bloc in books)
            TextBookTab(
              book: (bloc.state as TextBookLoaded).book,
              index: 0,
              blocOverride: bloc,
            ),
        ];
        final settings = _SettingsBloc();
        final tabsBloc = _TabsBloc(tabs);
        final navigation = _NavigationBloc();
        addTearDown(() async {
          try {
            await tester.pumpWidget(const SizedBox.shrink());
          } finally {
            try {
              await _finish(
                tester,
                () async {
                  await Future.wait<void>([
                    for (final bloc in books) bloc.close(),
                    for (final bloc in notes) bloc.close(),
                    settings.close(),
                    tabsBloc.close(),
                    navigation.close(),
                  ]);
                },
              );
            } finally {
              try {
                await _drainReads(tester);
              } finally {
                try {
                  await _finish(tester, SqliteDataProvider.instance.dispose);
                } finally {
                  for (final tab in tabs) {
                    tab.dispose();
                  }
                }
              }
            }
          }
        });

        final column = multiple ? 'right' : 'left';
        await PageShapeSettingsManager.saveConfiguration(
          _bookTitle,
          {
            for (final name in _columns)
              name: name == column
                  ? (multiple
                        ? encodePageShapeCommentatorsSelection(
                            [kNotesCommentatorTitle],
                            forceMultipleMode: true,
                          )
                        : kNotesCommentatorTitle)
                  : null,
          },
          columnVisibility: {
            for (final name in _columns) name: name == column,
          },
        );
        await tester.pumpWidget(
          MultiBlocProvider(
            providers: [
              BlocProvider<SettingsBloc>.value(value: settings),
              BlocProvider<TabsBloc>.value(value: tabsBloc),
              BlocProvider<NavigationBloc>.value(value: navigation),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: Row(
                  children: [
                    for (var i = 0; i < tabs.length; i++)
                      Expanded(
                        child: MultiBlocProvider(
                          key: ValueKey('reader-$i'),
                          providers: [
                            BlocProvider<TextBookBloc>.value(value: books[i]),
                            BlocProvider<PersonalNotesBloc>.value(
                              value: notes[i],
                            ),
                          ],
                          child: TabCommentaryFontSizeScope(
                            sizes: tabs[i].commentaryFontSizes,
                            child: PageShapeScreen(
                              tab: tabs[i],
                              openBookCallback: (_) {},
                              defaultsLoader: (_, _) async => (
                                commentators: <String, String?>{
                                  for (final name in _columns) name: null,
                                },
                                visibility: <String, bool>{
                                  for (final name in _columns) name: true,
                                },
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );

        Finder reader(int index) => find.byKey(ValueKey('reader-$index'));
        Finder commentary(int index) => find.descendant(
          of: reader(index),
          matching: multiple
              ? find.byType(CommentaryListBase)
              : find.byWidgetPredicate(
                  (widget) =>
                      widget is SimpleTextViewer &&
                      !widget.isMainText &&
                      widget.bookTitle == kNotesCommentatorTitle,
                ),
        );
        double size(int index) => multiple
            ? tester.widget<CommentaryListBase>(commentary(index)).fontSize
            : tester.widget<SimpleTextViewer>(commentary(index)).fontSize;

        for (
          var i = 0;
          i < 100 &&
              (commentary(0).evaluate().isEmpty ||
                  commentary(1).evaluate().isEmpty);
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 2)),
          );
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(commentary(0), findsOneWidget);
        expect(commentary(1), findsOneWidget);
        if (multiple) {
          for (var i = 0; i < 2; i++) {
            expect(
              tester
                  .widget<CommentaryListBase>(commentary(i))
                  .selectedCommentatorsOverride,
              [kNotesCommentatorTitle],
            );
          }
        }
        if (!multiple) {
          expect(
            tester.widget<SimpleTextViewer>(commentary(0)).content.single,
            contains('תוכן הערה'),
          );
        }
        expect([size(0), size(1)], [16, 16]);

        tabs[0].commentaryFontSizes.setRegular(30, inheritedSize: 22);
        await tester.pump();
        expect([size(0), size(1)], [16, 16]);

        tabs[0].commentaryFontSizes.setPageShape(26, inheritedSize: 16);
        await tester.pump();
        expect([size(0), size(1)], [26, 16]);
        expect(tabs[1].commentaryFontSizes.pageShape, isNull);
        expect(PageShapeSettingsManager.getCommentaryFontSize(), 16);

        await PageShapeSettingsManager.saveCommentaryFontSize(20);
        await tester.pump();
        expect([size(0), size(1)], [26, 20]);
        tabs[0].commentaryFontSizes.setPageShape(20, inheritedSize: 20);
        await tester.pump();
        expect([size(0), size(1)], [20, 20]);
        expect(tabs[0].commentaryFontSizes.pageShape, isNull);
        expect(tabs[0].commentaryFontSizes.regular, 30);
        expect(settings.state.commentatorsFontSize, 22);
        expect(
          settings.events.where(
            (event) =>
                event is AdjustCommentatorsFontSize ||
                event is UpdateCommentatorsFontSize,
          ),
          isEmpty,
        );
        expect(
          tester
              .widgetList<SimpleTextViewer>(
                find.byWidgetPredicate(
                  (widget) => widget is SimpleTextViewer && widget.isMainText,
                ),
              )
              .map((viewer) => viewer.fontSize),
          [18, 18],
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}
