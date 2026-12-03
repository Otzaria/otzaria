import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/personal_notes/widgets/personal_notes_sidebar.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';
import 'package:otzaria/text_book/view/tabbed_commentary_panel.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';
import 'package:path/path.dart' as p;

import '../test_helpers/memory_cache_provider.dart';
import '../test_helpers/stub_settings_bloc.dart';
import '../test_helpers/stub_text_book_bloc.dart';
import 'golden_fonts.dart';

const notesMarkerBook = 'ספר בדיקת הערות';
const notesMarkerCategory = 9;
const notesMarkerTitle = 'הערת יעד נראית';
const notesMarkerBody = 'תוכן ההערה הנבחרת';
const notesMarkerFarTitle = 'הערה מחוץ לתצוגה';
const notesMarkerFont = 'OtzariaSystem:Issue6516Reader';

enum NotesMarkerReader { pageShape, combined }

class NotesMarkerProfile {
  NotesMarkerProfile._(this.root);

  final Directory root;

  static Future<NotesMarkerProfile> create() async {
    final root = await Directory.systemTemp.createTemp('issue6516_notes_');
    final profile = NotesMarkerProfile._(root);
    try {
      for (final name in [
        'databases',
        'empty-library',
        'documents',
        'profile',
      ]) {
        await Directory(p.join(root.path, name)).create();
      }
      AppPaths.debugOverrideDataRootPath(root.path);
      AppPaths.debugOverrideDocumentsRootPath(p.join(root.path, 'documents'));
      AppPaths.debugProfileDataRootPath = p.join(root.path, 'profile');
      await Settings.init(cacheProvider: MemoryCacheProvider());
      await Settings.setValue(
        SettingsRepository.keyDatabasesPath,
        p.join(root.path, 'databases'),
      );
      await Settings.setValue(
        SettingsRepository.keyLibraryPath,
        p.join(root.path, 'empty-library'),
      );
      await Settings.setValue(SettingsRepository.keyOfflineMode, true);
      LibraryProviderManager.instance.seedMappingsForTesting(
        mapping: const {},
        providers: const [],
      );
      await profile.checkIsolation();
      return profile;
    } catch (error, stack) {
      try {
        await profile.close();
      } catch (cleanup, trace) {
        debugPrint('Note marker setup cleanup also failed: $cleanup\n$trace');
      }
      Error.throwWithStackTrace(error, stack);
    }
  }

  Future<void> checkIsolation() async {
    if (!p.isWithin(Directory.systemTemp.path, root.path) ||
        await AppPaths.getDataRootPath() != root.path ||
        Settings.getValue<String>(SettingsRepository.keyDatabasesPath) !=
            p.join(root.path, 'databases') ||
        Settings.getValue<String>(SettingsRepository.keyLibraryPath) !=
            p.join(root.path, 'empty-library') ||
        Directory(p.join(root.path, 'empty-library')).listSync().isNotEmpty) {
      throw StateError('The note marker fixture requires its private profile.');
    }
  }

  Future<void> close() async {
    await _closeAll([
      PersonalNotesDatabase.instance.close,
      UserStateDatabase.instance.flushWrites,
      UserStateDatabase.instance.close,
      LibraryProviderManager.instance.resetForTesting,
      () => AppPaths.debugOverrideDataRootPath(null),
      () => AppPaths.debugOverrideDocumentsRootPath(null),
      () {
        AppPaths.debugProfileDataRootPath = null;
      },
      () async {
        if (root.existsSync()) {
          await root.delete(recursive: true);
        }
      },
    ]);
  }
}

Future<void> loadNotesMarkerFonts() async {
  await loadGoldenFonts();
  final reader = FontLoader(notesMarkerFont)
    ..addFont(rootBundle.load('fonts/FrankRuehlCLM-Medium.ttf'));
  await reader.load();
}

ThemeData notesMarkerTheme(String name) {
  final seed = name == 'white'
      ? AppSeedColors.white
      : AppSeedColors.defaultLight;
  final scheme = AppThemeData.createColorScheme(
    seed,
    name == 'dark' ? Brightness.dark : Brightness.light,
  );
  final theme = AppThemeData.light(
    scheme,
    compactMenuMode: false,
    variant: AppThemeVariant.ofSeed(seed),
  );
  return theme.copyWith(
    platform: goldenPlatform,
    textTheme: theme.textTheme.apply(fontFamily: goldenUiFontFamily),
    primaryTextTheme: theme.primaryTextTheme.apply(
      fontFamily: goldenUiFontFamily,
    ),
  );
}

class NotesMarkerFixture {
  NotesMarkerFixture._(this.profile, this.kind, this.repository)
    : notes = PersonalNotesBloc(repository: repository),
      reader = _LoadedReaderBloc(_initialReaderState(kind)),
      settings = StubSettingsBloc(
        SettingsState.initial().copyWith(
          fontFamily: notesMarkerFont,
          commentatorsFontFamily: notesMarkerFont,
        ),
      ),
      tab = TextBookTab(book: _book, index: 0);

  final NotesMarkerProfile profile;
  final NotesMarkerReader kind;
  final PersonalNotesRepository repository;
  final PersonalNotesBloc notes;
  final EmittingStubTextBookBloc reader;
  final StubSettingsBloc settings;
  final TextBookTab tab;
  final boundaryKey = GlobalKey();
  final readerKey = GlobalKey();
  final sidebarKey = GlobalKey();
  int openedNotes = 0;

  static final _book = TextBook(
    title: notesMarkerBook,
    categoryId: notesMarkerCategory,
  );
  static final _content = [
    'שורת יעד מסומנת להערה אישית',
    for (var i = 1; i < 80; i++) 'שורת לימוד ${i + 1} שאינה יעד הלחיצה',
  ];

  static TextBookLoaded _initialReaderState(NotesMarkerReader kind) =>
      TextBookLoaded(
        book: _book,
        showLeftPane: true,
        content: _content,
        fontSize: 22,
        showSplitView: false,
        showPageShapeView: kind == NotesMarkerReader.pageShape,
        activeCommentators: const [],
        commentatorGroups: const [],
        availableCommentators: const [],
        links: const [],
        linksByLine: const {},
        tableOfContents: const [],
        visibleIndices: const [],
        searchText: '',
      );

  Future<void> pump(
    WidgetTester tester, {
    double width = 1200,
    String theme = 'light',
    double textScale = 1.3,
  }) async {
    tester.view.physicalSize = Size(width, 800);
    tester.view.devicePixelRatio = 1;
    final readerWidget = KeyedSubtree(
      key: readerKey,
      child: kind == NotesMarkerReader.pageShape
          ? SimpleTextViewer(
              content: _content,
              fontSize: 22,
              fontFamily: notesMarkerFont,
              openBookCallback: (_) {},
              isMainText: true,
              lines: tab.lines,
              notesRepository: repository,
              isPersonalNotesTabActive: true,
              onOpenSidebarTab: (index) {
                expect(index, kNotesTabIndex);
                openedNotes++;
              },
            )
          : CombinedView(
              data: _content,
              openBookCallback: (_) {},
              openLeftPaneTab: (_, {searchText}) {},
              textSize: 22,
              showCommentaryAsExpansionTiles: true,
              tab: tab,
              isPersonalNotesTabActive: () => true,
              onOpenPersonalNotes: () => openedNotes++,
            ),
    );
    final sidebar = PersonalNotesSidebar(
      key: sidebarKey,
      bookId: notesMarkerBook,
      categoryId: notesMarkerCategory,
      repository: repository,
      onNavigateToLine: (_, {note}) {},
    );
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: const Locale('he', 'IL'),
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('he', 'IL')],
        theme: notesMarkerTheme(theme),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
          ),
          child: child!,
        ),
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: reader),
            BlocProvider<PersonalNotesBloc>.value(value: notes),
            BlocProvider<SettingsBloc>.value(value: settings),
          ],
          child: RepaintBoundary(
            key: boundaryKey,
            child: Scaffold(
              body: width < 600
                  ? Column(
                      children: [
                        SizedBox(height: 220, child: readerWidget),
                        const Divider(height: 1),
                        Expanded(child: sidebar),
                      ],
                    )
                  : Row(
                      children: [
                        Expanded(child: readerWidget),
                        const VerticalDivider(width: 1),
                        SizedBox(width: 400, child: sidebar),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
    await waitFor(
      tester,
      () =>
          !notes.state.isLoading &&
          notes.state.bookId == notesMarkerBook &&
          notes.state.categoryId == notesMarkerCategory &&
          (tab.lines.position.value?.visibleLines.isNotEmpty ?? false),
      'The reader and notes did not publish their initial state.',
      diagnostic: () =>
          'Initial notes/reader state: loading=${notes.state.isLoading}, '
          'book=${notes.state.bookId}, category=${notes.state.categoryId}, '
          'error=${notes.state.errorMessage}, '
          'visibleLines=${tab.lines.position.value?.visibleLines}, '
          'attached=${tab.lines.isAttached}, '
          'pending=${tab.lines.hasPendingTarget}.',
    );
    final measured = tab.lines.position.value!.visibleLines;
    expect(measured, contains(0));
    expect(measured, isNot(contains(79)));
    reader.emitState(
      (reader.state as TextBookLoaded).copyWith(visibleIndices: measured),
    );
    await tester.pumpAndSettle();
    expect(notes.state.errorMessage, isNull);
    expect(notes.state.visibleLineIndices, isEmpty);
    expect(notes.state.showOnlyVisible, isTrue);
    expect(find.text(notesMarkerTitle), findsOneWidget);
    expect(find.text(notesMarkerFarTitle), findsNothing);
    expect(find.text('1/2'), findsOneWidget);
  }

  Future<void> clickMarker(WidgetTester tester) async {
    final mainText = tester
        .widgetList<SmartTextWidget>(
          find.descendant(
            of: find.byKey(readerKey),
            matching: find.byType(SmartTextWidget),
          ),
        )
        .where((widget) => widget.text.contains('otzaria://note?line=0'))
        .toList();
    expect(mainText, hasLength(1));
    final paragraph = tester
        .renderObjectList<RenderParagraph>(
          find.descendant(
            of: find.byWidget(mainText.single),
            matching: find.byWidgetPredicate((widget) => widget is RichText),
          ),
        )
        .firstWhere(
          (paragraph) => paragraph.text.toPlainText().contains('שורת יעד'),
        );
    final offset = paragraph.text.toPlainText().indexOf('יעד');
    final span = paragraph.text.getSpanForPosition(
      TextPosition(offset: offset),
    );
    expect(span, isA<TextSpan>());
    expect((span as TextSpan).recognizer, isA<TapGestureRecognizer>());
    final box = paragraph
        .getBoxesForSelection(
          TextSelection(
            baseOffset: offset,
            extentOffset: offset + 'יעד'.length,
          ),
        )
        .first
        .toRect();
    final point = paragraph.localToGlobal(box.center);
    expect(tester.getRect(find.byKey(readerKey)).contains(point), isTrue);
    final token = notes.state.expandRequestToken;
    await tester.tapAt(point, kind: PointerDeviceKind.mouse);
    await waitFor(
      tester,
      () => notes.state.expandRequestToken > token && !notes.state.isLoading,
      'The rendered note link did not publish an expansion request.',
    );
    await tester.pumpAndSettle();
    expect(notes.state.expandRequestLineNumber, 1);
    expect(notes.state.errorMessage, isNull);
    expect(notes.state.visibleLineIndices, isEmpty);
    expect(
      find.descendant(
        of: find.byKey(sidebarKey),
        matching: find.text(notesMarkerBody),
      ),
      findsOneWidget,
    );
  }

  Future<void> close(WidgetTester tester) async {
    await _closeAll([
      LinkPreviewOverlay.dismiss,
      () async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
      tab.dispose,
      () => _closeBloc(tester, notes.close, 'notes'),
      () => _closeBloc(tester, reader.close, 'reader'),
      () => _closeBloc(tester, settings.close, 'settings'),
      tester.view.resetPhysicalSize,
      tester.view.resetDevicePixelRatio,
    ]);
  }

  static Future<void> _closeBloc(
    WidgetTester tester,
    Future<void> Function() close,
    String name,
  ) async {
    var completed = false;
    Object? failure;
    StackTrace? stack;
    // Invoke close once in the test zone, then drain real stream cancellation
    // and fake widget events, as in the existing personal-notes cleanup tests.
    unawaited(
      close().then<void>(
        (_) {
          completed = true;
        },
        onError: (Object error, StackTrace trace) {
          failure = error;
          stack = trace;
          completed = true;
        },
      ),
    );
    for (var i = 0; i < 100 && !completed; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    if (!completed) {
      throw StateError('The isolated $name Bloc did not finish closing.');
    }
    if (failure != null) {
      Error.throwWithStackTrace(failure!, stack!);
    }
  }

  static Future<void> waitFor(
    WidgetTester tester,
    bool Function() ready,
    String failure, {
    String Function()? diagnostic,
  }) async {
    for (var i = 0; i < 200 && !ready(); i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final reached = ready();
    if (!reached && diagnostic != null) {
      debugPrint(diagnostic());
    }
    expect(reached, isTrue, reason: failure);
  }
}

Future<void> withNotesMarkerFixture(
  WidgetTester tester,
  NotesMarkerProfile profile,
  NotesMarkerReader kind,
  Future<void> Function(NotesMarkerFixture fixture) body,
) async {
  final isolated = await tester.runAsync(() async {
    await profile.checkIsolation();
    return true;
  });
  if (isolated != true) {
    throw StateError('The note marker profile isolation check did not finish.');
  }
  // BLoC subscriptions must belong to the same test zone that pumps events.
  final fixture = NotesMarkerFixture._(profile, kind, _NotesRepository());
  Object? failure;
  StackTrace? stack;
  try {
    await body(fixture);
  } catch (error, trace) {
    failure = error;
    stack = trace;
    debugPrint('Note marker body failed before cleanup: $error\n$trace');
  } finally {
    try {
      await fixture.close(tester);
    } catch (error, trace) {
      if (failure == null) {
        failure = error;
        stack = trace;
      } else {
        debugPrint('Note marker cleanup also failed: $error\n$trace');
      }
    }
  }
  if (failure != null) {
    Error.throwWithStackTrace(failure, stack!);
  }
}

Future<void> _closeAll(List<FutureOr<void> Function()> actions) async {
  Object? failure;
  StackTrace? stack;
  for (final action in actions) {
    try {
      await action();
    } catch (error, trace) {
      if (failure == null) {
        failure = error;
        stack = trace;
      } else {
        debugPrint('Additional note marker cleanup failure: $error\n$trace');
      }
    }
  }
  if (failure != null) {
    Error.throwWithStackTrace(failure, stack!);
  }
}

class _NotesRepository implements PersonalNotesRepository {
  final notes = [
    _note(1, notesMarkerTitle, notesMarkerBody),
    _note(80, notesMarkerFarTitle, 'תוכן ההערה הרחוקה'),
  ];

  static PersonalNote _note(int line, String title, String body) =>
      PersonalNote(
        id: 'note-$line',
        bookId: notesMarkerBook,
        lineNumber: line,
        lastKnownLineNumber: line,
        displayTitle: title,
        status: PersonalNoteStatus.located,
        content: body,
        contentPlain: body,
        contentFormat: PersonalNoteContentFormat.plain,
        createdAt: DateTime(2026, 12, 1),
        updatedAt: DateTime(2026, 12, 1),
      );

  @override
  Future<List<PersonalNote>> loadNotes(String bookId, {int? categoryId}) async {
    if (bookId != notesMarkerBook ||
        (categoryId != null && categoryId != notesMarkerCategory)) {
      throw StateError('Unexpected note owner: $bookId/$categoryId');
    }
    return notes;
  }

  @override
  Future<List<PersonalNote>> loadStoredNotes(String bookId) =>
      loadNotes(bookId);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('Unexpected notes IO: ${invocation.memberName}');
}

class _LoadedReaderBloc extends EmittingStubTextBookBloc {
  _LoadedReaderBloc(super.initialState);

  final TextBookRepository _repository = _NoLinksRepository();

  @override
  TextBookRepository get repository => _repository;
}

class _NoLinksRepository implements TextBookRepository {
  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('Unexpected reader IO: ${invocation.memberName}');
}
