import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart'
    show AsyncCallback, debugDefaultTargetPlatformOverride;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html;
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/messages/report_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/user_state/pending_report_store.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/pdf_book/view/pdf_commentary_panel.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/widgets/commentary/links_list_view.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/reports/bloc/book_report_draft_cubit.dart';
import 'package:otzaria/reports/repository/report_draft_store.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/panels/error_reports_panel.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/text_book/view/error_report_dialog.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';
import 'package:otzaria/text_book/view/text_correction_editor.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/daf_heading_range.dart';
import 'package:otzaria/text_book/utils/link_target_report.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';
import 'package:otzaria/services/direct_error_report_service.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/utils/ui/context_menu_utils.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/widgets/misc/link_context_menu_entry.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';
import 'package:path/path.dart' as path;
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import '../test_helpers/memory_cache_provider.dart';
import '../support/golden_fonts.dart';
import '../test_helpers/link_target_report_fixture.dart';
import '../test_helpers/stub_settings_bloc.dart';
import '../test_helpers/stub_personal_notes_bloc.dart';
import '../test_helpers/stub_navigation_bloc.dart';
import '../test_helpers/stub_tabs_bloc.dart';
import 'reporting_test_pump.dart';

const _sourceTitle = 'ספר מקור לדיווח קישור';
const _sourceLine = 'טקסט מקור ובו ראה <שם> [א, ב] & ג';
const _linkedText = 'ראה <שם> [א, ב] & ג';

Link _link({BookSource targetSource = BookSource.official}) => Link(
  heRef: 'ספר יעד, סימן א',
  heRefEnd: 'ספר יעד, סימן ב',
  index1: 2,
  index1End: 3,
  path2: 'ספר יעד',
  index2: 11,
  index2End: 13,
  targetBookId: 19,
  targetCategoryId: 4,
  targetSource: targetSource,
  connectionType: 'REFERENCE',
  anchorLabel: _linkedText,
  anchorStart: 8,
  anchorEnd: 29,
);

LinkTargetReportContext _capture({
  BookSource source = BookSource.official,
  int sourceId = 7,
  String? sourceLine = _sourceLine,
}) => LinkTargetReportContext(
  sourceBook: TextBook(
    id: sourceId,
    title: _sourceTitle,
    categoryId: 2,
    source: source,
  ),
  link: _link(),
  sourceReference: 'פרק א — פרק ב',
  sourceLine: sourceLine,
);

class _PdfReferenceLink extends Link {
  _PdfReferenceLink({int sourceLine = 2, List<LinkAnchorSpan> spans = const []})
    : super(
        heRef: 'ספר יעד, סימן א',
        index1: sourceLine,
        index1End: sourceLine + 1,
        path2: 'ספר יעד',
        index2: 4,
        connectionType: 'REFERENCE',
        targetBookId: 19,
        anchorLabel: 'ראה שם',
        anchorSpans: spans,
      );

  @override
  Future<String> get content async => 'תוכן יעד לבדיקה';

  @override
  String get loadedContent => 'תוכן יעד לבדיקה';

  @override
  Future<String> get displayReference async => heRef;
}

PdfBookTab _pdfTab() =>
    PdfBookTab(
        book: PdfBook(title: 'סריקת מקור', path: '/fixture/source.pdf'),
        pageNumber: 40,
      )
      ..linksAreComplete = true
      ..currentTextLineNumber = 1
      ..currentTextLineNumberEnd = 3
      ..currentTextLinePageNumber = 40;

TextBook _pdfSource({
  int id = 7,
  BookSource source = BookSource.official,
}) => TextBook(
  id: id,
  title: _sourceTitle,
  categoryId: 2,
  source: source,
);

class _PreviewReaderBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _PreviewReaderBloc({
    required TextBook book,
    required List<String> content,
    required bool pageShape,
    Link? link,
  }) : super(
         TextBookLoaded(
           book: book,
           showLeftPane: false,
           content: content,
           fontSize: 20,
           showSplitView: false,
           showPageShapeView: pageShape,
           activeCommentators: const [],
           commentatorGroups: const [],
           availableCommentators: const [],
           links: [?link],
           linksByLine: {
             if (link != null) link.index1: [link],
           },
           tableOfContents: const [],
           visibleIndices: [
             for (var index = 0; index < content.length; index++) index,
           ],
           selectedIndex: null,
           searchText: '',
         ),
       ) {
    on<TextBookEvent>((event, emit) {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<LinkHoverPreviewContent> _hoverLinkPreview(
  WidgetTester tester, {
  required String selector,
}) async {
  final (text, url) = tester
      .widgetList<SmartTextWidget>(find.byType(SmartTextWidget))
      .map(
        (widget) => (
          widget,
          html
              .parseFragment(widget.text)
              .querySelector(selector)
              ?.attributes['href'],
        ),
      )
      .firstWhere((preview) => preview.$2 != null);
  text.onAnchorHover!(url!, const Offset(100, 100));
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
  return tester.widget(find.byType(LinkHoverPreviewContent));
}

Future<TabbedReportDialog> _openLinkPreviewReport(WidgetTester tester) async {
  await tester.tap(find.byTooltip('דווח על יעד הקישור'));
  await tester.pump();
  expect(find.byType(LinkHoverPreviewContent), findsNothing);
  await waitForReportDialog(tester, dialog: find.byType(TabbedReportDialog));
  return tester.widget(find.byType(TabbedReportDialog));
}

class _Harness {
  _Harness(this.tester, {String language = 'he'})
    : settings = StubSettingsBloc(
        SettingsState.initial().copyWith(settingsLanguageCode: language),
      );

  final WidgetTester tester;
  final StubSettingsBloc settings;
  final notes = StubPersonalNotesBloc();
  final pendingReports = <Future<void>>[];
  ThemeData? theme;
  double textScale = 1;
  final captureKey = GlobalKey();
  late BuildContext context;

  Future<void> mount({Widget? content}) async {
    // Reports outside SettingsTextScope resolve the saved interface language.
    await Settings.setValue<String>(
      SettingsRepository.keySettingsLanguage,
      settings.state.settingsLanguageCode,
    );
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<SettingsBloc>.value(value: settings),
          BlocProvider<PersonalNotesBloc>.value(value: notes),
        ],
        child: MaterialApp(
          theme: theme,
          locale: Locale(settings.state.settingsLanguageCode),
          supportedLocales: const [Locale('he'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: RepaintBoundary(key: captureKey, child: child!),
          ),
          navigatorKey: navigatorKey,
          home: Scaffold(
            body: Builder(
              builder: (value) {
                context = value;
                return content ?? const SizedBox.expand();
              },
            ),
          ),
        ),
      ),
    );
  }

  Future<TabbedReportDialog> open(LinkTargetReportContext captured) async {
    pendingReports.add(
      ErrorReportHelper.showLinkTargetReportDialog(
        context: context,
        linkContext: captured,
        fontSize: 20,
      ),
    );
    await waitForReportDialog(
      tester,
      dialog: find.byType(TabbedReportDialog),
    );
    return tester.widget<TabbedReportDialog>(find.byType(TabbedReportDialog));
  }

  Future<void> capture(String name) async {
    final directory = Platform.environment['REPORT_QA_OUTPUT_DIR'];
    if (directory == null) return;
    final boundary =
        captureKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await tester.runAsync(() async {
      await Directory(directory).create(recursive: true);
      final image = await boundary.toImage(pixelRatio: 1.5);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$directory/$name.png')
          .writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  Future<Map<String, dynamic>> inspectAction(AsyncCallback action) async {
    pendingReports.add(action());
    await waitForReportDialog(
      tester,
      dialog: find.byType(TabbedReportDialog),
    );
    final dialog = tester.widget<TabbedReportDialog>(
      find.byType(TabbedReportDialog),
    );
    final target = Map<String, dynamic>.of(dialog.draft!.target);
    Navigator.of(tester.element(find.byType(TabbedReportDialog))).pop();
    await reportIo<void>(tester, () => pendingReports.last);
    await tester.pumpAndSettle();
    expect(find.byType(TabbedReportDialog), findsNothing);
    return target;
  }

  Future<TabbedReportDialog> resume(ReportDraftRecord record) async {
    pendingReports.add(ErrorReportHelper.resumeDraft(context, record));
    await waitForReportDialog(
      tester,
      dialog: find.byType(TabbedReportDialog),
    );
    return tester.widget<TabbedReportDialog>(find.byType(TabbedReportDialog));
  }

  Future<void> saveAndClose() async {
    final save = find.byKey(const ValueKey('book-report-save-draft'));
    await tester.ensureVisible(save);
    await tester.tap(save);
    await finishReportDialog(
      tester,
      dialog: find.byType(TabbedReportDialog),
      reporting: pendingReports.last,
    );
    expect(find.byType(TabbedReportDialog), findsNothing);
    // הודעת "הטיוטה נשמרה" (#8581) נשארת כמה שניות בתחתית החלון, והצעד
    // הבא כאן פותח מיד טופס נוסף שכפתוריו באותו מקום.
    UiSnack.hide();
    await tester.pump();
  }

  Future<void> finishPreviewReads() async {
    for (var attempt = 0; attempt < 100; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      if (!DbReadWorker.hasPendingReads &&
          !SqliteDataProvider.instance.debugIsInitializing) {
        return;
      }
    }
    fail('PDF preview reads must finish before the report fixture closes.');
  }

  Future<void> close() async {
    try {
      if (find.byType(TabbedReportDialog).evaluate().isNotEmpty) {
        Navigator.of(
          tester.element(find.byType(TabbedReportDialog)),
        ).pop();
        await tester.pump();
      }
      await reportIo(tester, () => Future.wait(pendingReports));
    } finally {
      UiSnack.hide();
      try {
        await tester.pumpWidget(const SizedBox.shrink());
        // PDF link previews can still have a real worker request in flight.
        // Finish closing it before testWidgets checks for pending timers.
        await finishPreviewReads();
        // דיווח שנפתח מהתצוגה המקדימה אינו ב-pendingReports, וכתיבת הטיוטה
        // שלו ממשיכה באזור השעון המדומה: בלי קידום כאן flushWrites ב-tearDown
        // היה ממתין לה לנצח.
        await reportIo<void>(tester, UserStateDatabase.instance.flushWrites);
        await reportIo<void>(tester, SqliteDataProvider.instance.dispose);
      } finally {
        await reportIo(
          tester,
          () => Future.wait([settings.close(), notes.close()]),
        );
      }
    }
  }
}

Future<void> _chooseLinkProblem(WidgetTester tester, String label) async {
  final option = find.descendant(
    of: find.byKey(const ValueKey('link-problem-choice')),
    matching: find.text(label),
  );
  await tester.ensureVisible(option);
  await tester.pumpAndSettle();
  await tester.tap(option);
  await tester.pump();
}

Future<String> _seedLibrary(Directory directory) async {
  final dbPath = path.join(directory.path, 'seforim.db');
  final database = MyDatabase.withPath(dbPath);
  try {
    await SeforimRepository(database).ensureInitialized();
    final db = await database.database;
    db.execute(
      "INSERT INTO category (id, title, level) VALUES (2, 'ספרים', 0)",
    );
    db.execute("INSERT INTO source (id, name) VALUES (1, 'אוצריא')");
    db.execute(
      'INSERT INTO book (id, categoryId, sourceId, title, orderIndex, totalLines) '
      'VALUES (7, 2, 1, ?, 1, 3)',
      [_sourceTitle],
    );
    const lines = ['כותרת', _sourceLine, 'סיום המקור'];
    for (var i = 0; i < lines.length; i++) {
      db.execute(
        'INSERT INTO line (id, bookId, lineIndex, content, heRef) '
        'VALUES (?, 7, ?, ?, ?)',
        [70 + i, i, lines[i], 'ספר מקור פרק א'],
      );
    }
    db.execute(
      "INSERT INTO tocText (id, text) VALUES "
      "(1, 'פרק מקור א'), (2, 'פרק מקור ב')",
    );
    db.execute(
      'INSERT INTO tocEntry '
      '(id, bookId, parentId, textId, level, lineId, lineIndex, '
      'isLastChild, hasChildren) VALUES '
      '(1, 7, NULL, 1, 1, 71, 1, 0, 0), '
      '(2, 7, NULL, 2, 1, 72, 2, 1, 0)',
    );
  } finally {
    await database.closeInBackground();
  }
  return dbPath;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;

  setUpAll(() async {
    if (Platform.environment['REPORT_QA_OUTPUT_DIR'] == null) return;
    await loadGoldenFonts();
    final manifest =
        jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
    for (final entry in manifest.cast<Map<String, dynamic>>()) {
      final family = entry['family'] as String;
      if (family == 'Rubik' ||
          family == 'FrankRuhlCLM' ||
          family.contains('FluentSystemIcons') ||
          family.contains('OtzariaIcons')) {
        final loader = FontLoader(family);
        for (final font in (entry['fonts'] as List).cast<Map>()) {
          loader.addFont(rootBundle.load(font['asset'] as String));
        }
        await loader.load();
      }
    }
  });

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('link-target-report-');
    await Settings.init(cacheProvider: MemoryCacheProvider());
    AppPaths.debugOverrideDataRootPath(path.join(directory.path, 'data'));
    UserStateDatabase.instance.overridePath(
      path.join(directory.path, 'user_state.db'),
    );
    await UserBooksDatabaseHolder.instance.close();
    await SqliteDataProvider.instance.dispose();
    await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, false);
    await Settings.setValue<String>(
      SettingsRepository.keySettingsLanguage,
      'he',
    );
    await Settings.setValue<String>(
      SettingsRepository.keyDbEffectivePath,
      await _seedLibrary(directory),
    );
    await SqliteDataProvider.instance.initialize();
  });

  tearDown(() async {
    try {
      await SqliteDataProvider.instance.dispose();
    } finally {
      try {
        await DbReadWorker.closeConnectionIfRunning(wait: true);
      } finally {
        DbReadWorker.disposeForTesting();
        try {
          await UserBooksDatabaseHolder.instance.close();
        } finally {
          try {
            await UserStateDatabase.instance.flushWrites();
          } finally {
            UserStateDatabase.instance.close();
            AppPaths.debugOverrideDataRootPath(null);
            await directory.delete(recursive: true);
          }
        }
      }
    }
  });

  void reportTest(
    String name,
    Future<void> Function(WidgetTester, _Harness) body, {
    String language = 'he',
  }) {
    testWidgets(name, (tester) async {
      final harness = _Harness(tester, language: language);
      try {
        await harness.mount();
        await body(tester, harness);
      } finally {
        await harness.close();
      }
    });
  }

  for (final mainText in [true, false]) {
    reportTest(
      'a preview reports the book containing the anchor: main=$mainText',
      (
        tester,
        harness,
      ) async {
        final link = _link();
        final mainBook = _pdfSource();
        final commentaryBook = TextBook(title: 'ספר המפרש', id: 8);
        const mainLines = ['כותרת', _sourceLine, 'סיום'];
        const commentaryLines = ['כותרת המפרש', 'מילות המפרש עם עוגן', 'סיום'];
        final bloc = _PreviewReaderBloc(
          book: mainBook,
          content: mainLines,
          pageShape: true,
          link: mainText ? link : null,
        );
        addTearDown(bloc.close);
        addTearDown(LinkPreviewOverlay.dismiss);
        await harness.mount(
          content: BlocProvider<TextBookBloc>.value(
            value: bloc,
            child: SimpleTextViewer(
              content: mainText ? mainLines : commentaryLines,
              fontSize: 20,
              openBookCallback: (_) {},
              isMainText: mainText,
              reportBook: mainText ? null : commentaryBook,
              bookTitle: mainText ? null : commentaryBook.title,
              anchorLinksByLine: mainText
                  ? null
                  : {
                      link.index1: [link],
                    },
            ),
          ),
        );
        await tester.pumpAndSettle();
        final preview = await _hoverLinkPreview(
          tester,
          selector: 'a[href*="ref=1_0"]',
        );
        expect(preview.link, same(link));
        final report = await _openLinkPreviewReport(tester);
        final context = report.linkContext!;
        final source = mainText ? mainBook : commentaryBook;
        expect(context['sourceBook'], containsPair('id', source.id));
        expect(context['sourceBook'], containsPair('title', source.title));
        expect(context['sourceLines'], {'first': 2, 'last': 3});
        expect(
          context['sourceText'],
          mainText ? mainLines[1] : commentaryLines[1],
        );
        expect(context['targetLines'], containsPair('first', 11));
      },
    );
  }

  for (final pageShape in [false, true]) {
    reportTest(
      'a daf preview reports the original link range: pageShape=$pageShape',
      (
        tester,
        harness,
      ) async {
        final link = Link(
          heRef: 'עירובין, דף ב:',
          index1: 2,
          path2: 'עירובין',
          index2: 26,
          connectionType: 'SOURCE',
          baseProvenance: 2,
        );
        debugDafHeadingSources = DafHeadingSources(
          tractateOf: (_) async => TextBook(title: 'עירובין'),
          tocOf: (_) async => [
            TocEntry(text: 'דף ב.', index: 1),
            TocEntry(text: 'דף ב:', index: 16),
          ],
        );
        addTearDown(() => debugDafHeadingSources = const DafHeadingSources());
        final book = _pdfSource();
        const content = ['<h2>דף ב.</h2>', _sourceLine];
        final bloc = _PreviewReaderBloc(
          book: book,
          content: content,
          pageShape: pageShape,
          link: link,
        );
        final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
        final navigation = StubNavigationBloc();
        final tabs = StubTabsBloc(TabsState(tabs: [tab], currentTabIndex: 0));
        addTearDown(bloc.close);
        addTearDown(tab.dispose);
        addTearDown(navigation.close);
        addTearDown(tabs.close);
        addTearDown(LinkPreviewOverlay.dismiss);
        await harness.mount(
          content: MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: bloc),
              BlocProvider<NavigationBloc>.value(value: navigation),
              BlocProvider<TabsBloc>.value(value: tabs),
            ],
            child: pageShape
                ? SimpleTextViewer(
                    content: content,
                    fontSize: 20,
                    isMainText: true,
                    tab: tab,
                    openBookCallback: (_) {},
                  )
                : CombinedView(
                    data: content,
                    textSize: 20,
                    tab: tab,
                    openBookCallback: (_) {},
                    openLeftPaneTab: (_, {searchText}) {},
                    showCommentaryAsExpansionTiles: false,
                  ),
          ),
        );
        await tester.pumpAndSettle();
        final preview = await _hoverLinkPreview(
          tester,
          selector: 'a.section-source',
        );
        expect((preview.link.index2, preview.link.index2End), (3, 16));
        final report = await _openLinkPreviewReport(tester);
        expect(report.linkContext!['targetLines'], {
          'first': 26,
          'last': 26,
          'heRef': link.heRef,
          'heRefEnd': null,
        });
      },
    );
  }

  reportTest(
    'the preview report tooltip follows the interface language',
    (tester, harness) async {
      await harness.mount(
        content: SettingsTextScope(
          language: SettingsLanguage.english,
          child: LinkHoverPreviewContent(
            link: _PdfReferenceLink(),
            onReportTarget: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('Report the link target'), findsOneWidget);
    },
    language: 'en',
  );

  reportTest(
    'only the current link preview can open one report before the next frame',
    (tester, harness) async {
      var staleReports = 0;
      var currentReports = 0;
      const anchorPosition = Offset(100, 100);
      final report = find.byTooltip('דווח על יעד הקישור');
      addTearDown(LinkPreviewOverlay.dismiss);

      LinkPreviewOverlay.show(
        harness.context,
        link: _PdfReferenceLink(),
        globalPosition: anchorPosition,
        onReportTarget: () => staleReports++,
      );
      await tester.pumpAndSettle();
      final oldButton = tester.getCenter(report);
      LinkPreviewOverlay.show(
        harness.context,
        link: _PdfReferenceLink(sourceLine: 3),
        globalPosition: anchorPosition,
        onReportTarget: () => currentReports++,
      );
      await tester.tapAt(oldButton);
      await tester.pumpAndSettle();
      expect(staleReports, 0);
      expect(report, findsOneWidget);

      final button = tester.getCenter(report);
      await tester.tapAt(button);
      await tester.tapAt(button);
      await tester.pump();
      expect(currentReports, 1);
      expect(report, findsNothing);
    },
  );

  reportTest(
    'a source from Sefaria keeps its origin but offers an Otzaria link proposal',
    (
      tester,
      harness,
    ) async {
      final database = MyDatabase.withPath(
        Settings.getValue<String>(SettingsRepository.keyDbEffectivePath)!,
      );
      await reportIo(tester, () async {
        (await database.database).execute(
          "UPDATE source SET name = 'sefaria' WHERE id = 1",
        );
        await database.closeInBackground();
      });
      await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, true);
      await Settings.setValue<String>(
        SettingsRepository.keyErrorReportSenderEmail,
        'qa@example.com',
      );
      final dialog = await harness.open(_capture());
      expect(dialog.directReportTargetLabel, 'אוצריא');
      expect(dialog.isSefariaSource, isTrue);
      expect(
        (dialog.draft!.target['bookDetails'] as Map)['תיקיית המקור'],
        'sefaria',
      );
      expect(find.textContaining('הדיווח יישלח לספריא'), findsNothing);
      final send = find.widgetWithText(ActionButton, 'שמור לשליחה מאוחרת');
      expect(
        tester.widget<ActionButton>(send).onPressed,
        isNull,
        reason: 'The prefilled explanation is not a proposed target',
      );
      await tester.enterText(
        find.byKey(const ValueKey('link-proposed-target-field')),
        'יעד אחר, סעיף ג',
      );
      await tester.pump();
      expect(tester.widget<ActionButton>(send).onPressed, isNotNull);
      await tester.ensureVisible(send);
      await tester.tap(send);
      await finishReportDialog(
        tester,
        dialog: find.byType(TabbedReportDialog),
        reporting: harness.pendingReports.last,
      );
      final queued = (await reportIo(
        tester,
        () => DirectErrorReportService().getPendingReports(),
      )).single;
      expect(
        queued.createdAt,
        DateTime.parse(dialog.draft!.target['capturedAt'] as String),
      );
      expect(queued.reportKind, DirectErrorReportKind.linkTarget);
      expect(queued.linkTarget!.proposedTarget, 'יעד אחר, סעיף ג');
      expect(queued.sourceFolder, 'sefaria');
      expect(queued.linkTarget!.context['sourceBook']['id'], 7);
      expect(queued.linkTarget!.context['sourceBook']['source'], 'o');
      expect(queued.linkTarget!.context['targetLines']['last'], 13);
      expect(queued.linkTarget!.context['selectedAnchorIndex'], isNull);
      expect(queued.correction, isNull);
      expect(queued.location!.lineIndex, 1);
      expect(queued.location!.bookId, 7);
    },
  );

  // #7976 סעיף 3: אפשר לדווח שקישור שגוי בלי לדעת את היעד הנכון. סוג
  // הבעיה נשלח כשדה link_problem (חוזה §2.6.1), בלי יעד.
  for (final (choice, expectedProblem) in [
    ('זה לא קישור', LinkTargetReportData.notALink),
    ('קישור לא נכון', LinkTargetReportData.wrongTarget),
  ]) {
    reportTest('"$choice" is queued without a proposed target', (
      tester,
      harness,
    ) async {
      await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, true);
      await Settings.setValue<String>(
        SettingsRepository.keyErrorReportSenderEmail,
        'qa@example.com',
      );
      await harness.open(_capture());
      final send = find.widgetWithText(ActionButton, 'שמור לשליחה מאוחרת');
      expect(tester.widget<ActionButton>(send).onPressed, isNull);

      await _chooseLinkProblem(tester, choice);
      expect(
        find.byKey(const ValueKey('link-proposed-target-field')),
        findsNothing,
        reason: 'A target is asked only for "set the right target"',
      );
      expect(tester.widget<ActionButton>(send).onPressed, isNotNull);
      await tester.ensureVisible(send);
      await tester.tap(send);
      await finishReportDialog(
        tester,
        dialog: find.byType(TabbedReportDialog),
        reporting: harness.pendingReports.last,
      );
      // #8581: a report that was queued is no longer a draft.
      expect(find.textContaining('הטיוטה נשמרה'), findsNothing);
      final queued = (await reportIo(
        tester,
        () => DirectErrorReportService().getPendingReports(),
      )).single;
      expect(queued.reportKind, DirectErrorReportKind.linkTarget);
      expect(queued.linkTarget!.linkProblem, expectedProblem);
      expect(queued.linkTarget!.proposedTarget, isNull);
      expect(queued.toApiPayload()['link_problem'], expectedProblem);
      expect(queued.toApiPayload().containsKey('proposed_target'), isFalse);
      expect(queued.linkTarget!.context['targetLines']['last'], 13);
    });
  }

  reportTest('the right-target choice still requires a target', (
    tester,
    harness,
  ) async {
    await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, true);
    await Settings.setValue<String>(
      SettingsRepository.keyErrorReportSenderEmail,
      'qa@example.com',
    );
    await harness.open(_capture());
    final send = find.widgetWithText(ActionButton, 'שמור לשליחה מאוחרת');
    await _chooseLinkProblem(tester, 'זה לא קישור');
    await _chooseLinkProblem(tester, 'הגדרת היעד הנכון');
    expect(tester.widget<ActionButton>(send).onPressed, isNull);
    await tester.enterText(
      find.byKey(const ValueKey('link-proposed-target-field')),
      'יעד אחר, סעיף ג',
    );
    await tester.pump();
    expect(tester.widget<ActionButton>(send).onPressed, isNotNull);
    await harness.saveAndClose();
  });

  reportTest('the link problem choice survives draft restore', (
    tester,
    harness,
  ) async {
    final dialog = await harness.open(_capture());
    final id = dialog.draft!.id;
    await tester.enterText(
      find.byKey(const ValueKey('link-proposed-target-field')),
      'יעד שנכתב קודם',
    );
    await _chooseLinkProblem(tester, 'קישור לא נכון');
    await harness.saveAndClose();
    final saved = (await reportIo(
      tester,
      () => ReportDraftStore.instance.read(id),
    ))!;
    final restored = await harness.resume(saved);
    expect(restored.draft!.state.form['linkProblem'], 'wrongTarget');
    expect(
      find.byKey(const ValueKey('link-proposed-target-field')),
      findsNothing,
    );
    await _chooseLinkProblem(tester, 'הגדרת היעד הנכון');
    final input = tester.widget<EditableText>(
      find.descendant(
        of: find.byKey(const ValueKey('link-proposed-target-field')),
        matching: find.byType(EditableText),
      ),
    );
    expect(input.controller.text, 'יעד שנכתב קודם');
  });

  reportTest(
    'future queue records stay visible while a link proposal is edited',
    (tester, harness) async {
      // הפאנל קורא את התור ב-isolate, ש-FakeAsync אינו מקבל את תשובתו.
      final previousInline = UserStateDatabase.debugWriteInline;
      UserStateDatabase.debugWriteInline = true;
      addTearDown(() => UserStateDatabase.debugWriteInline = previousInline);
      final original = buildLinkTargetReport();
      final service = DirectErrorReportService();
      await reportIo(tester, () async {
        await service.queueReport(original);
        await PendingReportStore().add(
          DirectErrorReportService.linkTargetsPendingKind,
          {
            ...original.toJson(),
            'id': 'future-record',
            'reportKind': 'future_kind',
          },
        );
      });
      await harness.mount(
        content: const SingleChildScrollView(
          child: ErrorReportsPanel(isOfflineMode: true),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('ניהול דיווחים שמורים'));
      await tester.pumpAndSettle();
      expect(find.text(ReportMessages.unreadableSavedReports), findsOneWidget);
      expect(find.text(original.bookTitle), findsOneWidget);
      final edit = find.text('ערוך');
      await tester.ensureVisible(edit);
      await tester.tap(edit);
      await tester.pumpAndSettle();
      final target = find.byKey(
        const ValueKey('book-report-edit-proposed-target'),
      );
      await tester.ensureVisible(target);
      await tester.enterText(target, '');
      await tester.tap(find.text('שמור'));
      await tester.pumpAndSettle();
      expect(find.text('עריכת דיווח שמור'), findsOneWidget);
      UiSnack.hide();
      const proposal = '  ספר יעד, פרק חדש, פסקה ב  ';
      await tester.enterText(target, proposal);
      final details = find.byKey(const ValueKey('book-report-edit-details'));
      await tester.ensureVisible(details);
      await tester.enterText(details, '');
      await tester.tap(find.text('שמור'));
      for (
        var i = 0;
        i < 100 && find.text('עריכת דיווח שמור').evaluate().isNotEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(find.text('עריכת דיווח שמור'), findsNothing);
      final saved = await reportIo(tester, service.getPendingReportsSnapshot);
      expect(saved.unreadableCount, 1);
      final updated = saved.reports.single;
      expect(updated.id, isNot(original.id));
      expect(updated.linkTarget!.context, original.linkTarget!.context);
      expect(updated.linkTarget!.proposedTarget, proposal);
      expect(updated.errorDetails, '');
      expect(updated.sourceFolder, original.sourceFolder);
      expect(
        await reportIo(
          tester,
          () => PendingReportStore().countByKind(
            DirectErrorReportService.linkTargetsPendingKind,
          ),
        ),
        2,
      );
      expect(
        await reportIo(
          tester,
          () => PendingReportStore().countByKind(
            DirectErrorReportService.pendingKind,
          ),
        ),
        0,
      );
      expect(tester.takeException(), isNull);
    },
  );

  // #7976: דיווח "זה לא קישור" בתור נערך עם אותה בחירה, בלי שדה יעד.
  reportTest('a queued "not a link" report is edited with its choice', (
    tester,
    harness,
  ) async {
    final previousInline = UserStateDatabase.debugWriteInline;
    UserStateDatabase.debugWriteInline = true;
    addTearDown(() => UserStateDatabase.debugWriteInline = previousInline);
    final fixture = buildLinkTargetReport();
    final original = fixture.copyWith(
      linkTarget: LinkTargetReportData(
        context: fixture.linkTarget!.context,
        proposedTarget: null,
        linkProblem: LinkTargetReportData.notALink,
      ),
    );
    final service = DirectErrorReportService();
    await reportIo(tester, () => service.queueReport(original));
    await harness.mount(
      content: const SingleChildScrollView(
        child: ErrorReportsPanel(isOfflineMode: true),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('ניהול דיווחים שמורים'));
    await tester.pumpAndSettle();
    final edit = find.text('ערוך');
    await tester.ensureVisible(edit);
    await tester.tap(edit);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('link-problem-choice')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('book-report-edit-proposed-target')),
      findsNothing,
      reason: 'A target is asked only for "set the right target"',
    );
    await _chooseLinkProblem(tester, 'קישור לא נכון');
    await tester.tap(find.text('שמור'));
    for (
      var i = 0;
      i < 100 && find.text('עריכת דיווח שמור').evaluate().isNotEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.text('עריכת דיווח שמור'), findsNothing);
    final updated = (await reportIo(
      tester,
      service.getPendingReportsSnapshot,
    )).reports.single;
    expect(updated.linkTarget!.linkProblem, LinkTargetReportData.wrongTarget);
    expect(updated.linkTarget!.proposedTarget, isNull);
    expect(tester.takeException(), isNull);
  });

  reportTest(
    'reader capture during widget build tolerates a long source and explains report limits',
    (tester, harness) async {
      final state = TextBookLoaded(
        book: _pdfSource(),
        showLeftPane: false,
        content: ['כותרת', 'א' * 100001, 'סיום'],
        fontSize: 20,
        showSplitView: false,
        activeCommentators: const [],
        commentatorGroups: const [],
        availableCommentators: const [],
        links: const [],
        linksByLine: const {},
        tableOfContents: const [],
        visibleIndices: const [1],
        selectedIndex: 1,
        searchText: '',
      );
      late LinkTargetReportContext captured;
      await harness.mount(
        content: Builder(
          builder: (context) {
            captured = linkTargetReportContextForText(state, _link())!;
            return const Text('תוכן המקור עדיין זמין');
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('תוכן המקור עדיין זמין'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await reportIo(
        tester,
        () => ErrorReportHelper.showLinkTargetReportDialog(
          context: harness.context,
          linkContext: captured,
          fontSize: 20,
        ),
      );
      await tester.pump();
      expect(find.byType(TabbedReportDialog), findsNothing);
      expect(
        find.text(
          UiSnack.normalizeFinalPeriod(ReportMessages.linkContextUnavailable),
        ),
        findsOneWidget,
      );
      expect(
        await reportIo(
          tester,
          () => ReportDraftStore.instance.list(kind: ReportDraftStore.bookKind),
        ),
        isEmpty,
      );
      expect(tester.takeException(), isNull);
    },
  );

  reportTest(
    'the target proposal and an intentionally empty explanation survive draft restore',
    (
      tester,
      harness,
    ) async {
      final dialog = await harness.open(_capture());
      final id = dialog.draft!.id;
      const proposed = '  יעד מדויק, פסקה ג 😀  ';
      await tester.enterText(
        find.byKey(const ValueKey('link-proposed-target-field')),
        proposed,
      );
      await tester.enterText(
        find.byKey(const ValueKey('report-details-field')),
        '',
      );
      await harness.saveAndClose();
      final saved = (await reportIo(
        tester,
        () => ReportDraftStore.instance.read(id),
      ))!;
      final restored = await harness.resume(saved);
      expect(restored.draft!.state.form['proposedTarget'], proposed);
      expect(restored.draft!.state.form['details'], '');
      expect(restored.linkContext, _capture().data);
    },
  );

  reportTest(
    'the original JSON-string draft restores without guessing a target',
    (
      tester,
      harness,
    ) async {
      final dialog = await harness.open(_capture());
      final id = dialog.draft!.id;
      await harness.saveAndClose();
      final record = (await reportIo(
        tester,
        () => ReportDraftStore.instance.read(id),
      ))!;
      final payload =
          jsonDecode(jsonEncode(record.payload)) as Map<String, dynamic>;
      final target = payload['target'] as Map;
      final legacy = target['linkContext'] as Map;
      for (final field in [
        'version',
        'line_index_base',
        'sourceReference',
        'sourceText',
        'readerReference',
        'linkedText',
        'selectedAnchorIndex',
      ]) {
        legacy.remove(field);
      }
      for (final field in ['anchor', 'targetAnchor', 'legacySpan']) {
        (legacy[field] as Map)
          ..remove('unit')
          ..remove('coordinate_space');
      }
      target['linkContext'] = jsonEncode(legacy);
      target.remove('reportKind');
      target['directReportTargetLabel'] = 'ספריא';
      target['isSefariaSource'] = true;
      payload['form'] = {'mode': 'freeText', 'details': '', 'proposedText': ''};
      await reportIo(
        tester,
        () => ReportDraftStore.instance.write(
          id: id,
          kind: record.kind,
          title: record.title,
          payload: payload,
          revision: record.revision,
        ),
      );
      final saved = (await reportIo(
        tester,
        () => ReportDraftStore.instance.read(id),
      ))!;
      final restored = await harness.resume(saved);
      expect(restored.directReportTargetLabel, 'אוצריא');
      expect(restored.linkContext!['version'], 1);
      expect(restored.linkContext!['selectedAnchorIndex'], isNull);
      expect(restored.linkContext!['anchor']['unit'], 'utf16_code_units');
      expect(restored.draft!.state.form['details'], '');
      final input = tester.widget<EditableText>(
        find.descendant(
          of: find.byKey(const ValueKey('link-proposed-target-field')),
          matching: find.byType(EditableText),
        ),
      );
      expect(input.controller.text, '');
      expect(find.textContaining('הדיווח יישלח לספריא'), findsNothing);
    },
  );

  reportTest(
    'an explicitly free-text draft cannot reactivate a discarded correction',
    (tester, harness) async {
      const oldSelection = 'טקסט מקור';
      const changedSelection = 'ראה';
      final start = _sourceLine.indexOf(changedSelection);
      final template = buildCorrectionTemplate(_sourceLine, oldSelection);
      final legacy = BookReportDraftCubit(
        target: {
          'bookTitle': _sourceTitle,
          'selectedText': oldSelection,
          'selectionSource': _sourceLine,
          'fontSize': 20.0,
          'lineNumber': 2,
          'directReportTargetLabel': 'אוצריא',
          'contextText': _sourceLine,
          'currentRef': 'ספר מקור פרק א',
          'libraryVersion': 'unknown',
          'bookDetails': <String, String>{},
          'correctionTemplate': template.toJson(),
          'source': {
            'bookId': 7,
            'lineIndex': 1,
            'heRef': 'ספר מקור פרק א',
            'originalLine': _sourceLine,
          },
        },
        initialForm: const {'mode': 'correction', 'details': ''},
      );
      legacy.updateForm({
        'mode': 'freeText',
        'details': 'פירוט ישן',
        'proposedText': 'הצעה שנזנחה',
        'proposalMode': 'delete',
        'selectionStart': start,
        'selectionEnd': start + changedSelection.length,
      });
      await reportIo(tester, legacy.close);
      final saved = (await reportIo(
        tester,
        () => ReportDraftStore.instance.read(legacy.id),
      ))!;

      final restored = await harness.resume(saved);
      expect(restored.correctionTemplate, isNull);
      expect(find.byType(TextCorrectionEditor), findsNothing);
      expect(
        find.text(ReportMessages.correctionUnavailableForDraft),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('report-draft-passage')),
          matching: find.text(changedSelection),
        ),
        findsOneWidget,
      );
      for (final label in ['שלח ישירות לאוצריא', 'שמור לשליחה מאוחרת']) {
        expect(
          tester
              .widget<ActionButton>(find.widgetWithText(ActionButton, label))
              .onPressed,
          isNull,
        );
      }
      await tester.enterText(
        find.descendant(
          of: find.byKey(const ValueKey('report-details-field')),
          matching: find.byType(EditableText),
        ),
        'פירוט מעודכן',
      );
      await harness.saveAndClose();
      final retained = (await reportIo(
        tester,
        () => ReportDraftStore.instance.read(legacy.id),
      ))!;
      expect(retained.payload['form'], {
        ...saved.payload['form'] as Map,
        'details': 'פירוט מעודכן',
      });
      final resumed = await harness.resume(retained);
      expect(resumed.correctionTemplate, isNull);
    },
  );

  reportTest(
    'an old free-text book draft opens for viewing and discard only',
    (tester, harness) async {
      const passage = 'הקטע שעליו נכתבה הטיוטה';
      const originalSelection = 'התחלת הציטוט $passage';
      final start = originalSelection.indexOf(passage);
      final legacy = BookReportDraftCubit(
        target: const {
          'bookTitle': 'ספר לדוגמה',
          'selectedText': originalSelection,
          'fontSize': 20.0,
          'lineNumber': 1,
          'directReportTargetLabel': 'אוצריא',
          'isDictaSource': false,
          'isSefariaSource': false,
          'contextText': passage,
          'currentRef': 'ספר לדוגמה א',
          'libraryVersion': 'unknown',
          'bookDetails': <String, String>{},
          'source': null,
        },
        initialForm: const {'mode': 'freeText', 'details': ''},
      );
      legacy.updateForm({
        'mode': 'freeText',
        'details': 'פירוט ישן',
        'selectionStart': start,
        'selectionEnd': start + passage.length,
      });
      await reportIo(tester, legacy.close);
      final saved = (await reportIo(
        tester,
        () => ReportDraftStore.instance.read(legacy.id),
      ))!;

      final restored = await harness.resume(saved);
      expect(restored.correctionTemplate, isNull);
      expect(
        find.text(ReportMessages.correctionUnavailableForDraft),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('report-draft-passage')),
          matching: find.text(passage),
        ),
        findsOneWidget,
      );
      final details = tester.widget<EditableText>(
        find.descendant(
          of: find.byKey(const ValueKey('report-details-field')),
          matching: find.byType(EditableText),
        ),
      );
      expect(details.controller.text, 'פירוט ישן');
      expect(
        tester
            .widget<ActionButton>(
              find.widgetWithText(ActionButton, 'שלח ישירות לאוצריא'),
            )
            .onPressed,
        isNull,
      );

      final discard = find.byKey(const ValueKey('book-report-discard-draft'));
      await tester.ensureVisible(discard);
      await tester.tap(discard);
      await finishReportDialog(
        tester,
        dialog: find.byType(TabbedReportDialog),
        reporting: harness.pendingReports.last,
      );
      expect(find.byType(TabbedReportDialog), findsNothing);
      expect(
        await reportIo(tester, () => ReportDraftStore.instance.read(saved.id)),
        isNull,
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final variant in [
    (name: 'light', seed: Colors.brown, brightness: Brightness.light),
    (name: 'dark', seed: Colors.brown, brightness: Brightness.dark),
    (name: 'white', seed: Colors.white, brightness: Brightness.light),
  ]) {
    for (final width in [360.0, 1200.0]) {
      testWidgets(
        'link proposal at ${width.toInt()}px and 1.3 text scale in ${variant.name}',
        (tester) async {
          debugDefaultTargetPlatformOverride = goldenPlatform;
          await tester.binding.setSurfaceSize(Size(width, 800));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final harness = _Harness(tester)
            ..textScale = 1.3
            ..theme = AppThemeData.light(
              AppThemeData.createColorScheme(variant.seed, variant.brightness),
              compactMenuMode: false,
              variant: AppThemeVariant.ofSeed(variant.seed),
            );
          try {
            await harness.mount();
            await harness.open(_capture());
            await tester.pumpAndSettle();
            await harness.capture(
              'link-target-after-${variant.name}-${width.toInt()}',
            );
            await tester.enterText(
              find.byKey(const ValueKey('link-proposed-target-field')),
              'יעד מדויק לבדיקה',
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            await harness.saveAndClose();
          } finally {
            try {
              await harness.close();
            } finally {
              debugDefaultTargetPlatformOverride = null;
            }
          }
        },
      );
    }
  }

  for (final language in ['he', 'en']) {
    reportTest(
      'the editable link report identifies both ends in $language',
      (tester, harness) async {
        final captured = _capture();
        final dialog = await harness.open(captured);
        final draft = dialog.draft!;
        final details = draft.state.form['details'] as String;

        expect(dialog.bookTitle, _sourceTitle);
        expect(dialog.currentLineNumber, 2);
        expect(dialog.selectedText, _linkedText);
        expect(dialog.correctionTemplate, isNull);
        expect(draft.state.form['mode'], 'linkTarget');
        expect(draft.state.form['proposedTarget'], '');
        expect(draft.hasContent, isTrue);
        expect(details, contains(_sourceTitle));
        expect(details, contains('פרק א — פרק ב'));
        expect(details, contains(_linkedText));
        expect(details, contains('ספר יעד, סימן א — ספר יעד, סימן ב'));
        expect(
          find.byKey(const ValueKey('link-proposed-target-field')),
          findsOneWidget,
        );
        expect(draft.target['linkContext'], captured.data);
        final identity = draft.target['linkContext'] as Map;
        expect(identity['sourceLines'], {'first': 2, 'last': 3});
        expect((identity['targetLines'] as Map)['first'], 11);
        expect((identity['targetLines'] as Map)['last'], 13);
        expect((draft.target['source'] as Map)['bookId'], 7);
        expect((draft.target['source'] as Map)['lineIndex'], 1);
        expect(tester.takeException(), isNull);
      },
      language: language,
    );
  }

  // #8279: "יעד מדויק מוצע, עד 2000 תווים" נקרא כאילו יש יעד בן 2000 תווים.
  // 2000 הוא אורך הטקסט שמקלידים בשדה, וכך ההודעה צריכה לומר.
  for (final (language, limit, ambiguous) in [
    ('he', 'אורך הטקסט: עד 2,000 תווים', 'יעד מדויק מוצע, עד 2000 תווים'),
    (
      'en',
      'text length: up to 2,000 characters',
      'precise target, up to 2000 characters',
    ),
  ]) {
    reportTest(
      'the target guidance says 2,000 is the length of the typed text in $language',
      (tester, harness) async {
        await harness.open(_capture());
        await tester.pumpAndSettle();
        expect(find.textContaining(limit), findsOneWidget);
        expect(find.textContaining(ambiguous), findsNothing);

        await tester.enterText(
          find.byKey(const ValueKey('link-proposed-target-field')),
          'א' * (LinkTargetReportData.maxProposedTargetLength + 1),
        );
        await tester.pumpAndSettle();
        // שגיאת השדה ושורת העזר שמתחת לכפתורים.
        expect(find.textContaining(limit), findsNWidgets(2));
        expect(find.textContaining(ambiguous), findsNothing);
        expect(tester.takeException(), isNull);
      },
      language: language,
    );
  }

  testWidgets('link proposal dialog is tall enough for its email field', (
    tester,
  ) async {
    // חלון רגיל (1354x761): בגובה 600 שדה האימייל החובה נשאר מתחת לקפל.
    tester.view.physicalSize = const Size(1354, 761);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final harness = _Harness(tester);
    try {
      await harness.mount();
      await harness.open(_capture());
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(AppDialogFrame),
          matching: find.byWidgetPredicate(
            (widget) => widget is SizedBox && widget.height == 720,
          ),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await harness.saveAndClose();
    } finally {
      await harness.close();
    }
  });

  // #5216: אחרי סיום גוף הבדיקה איש אינו מקדם את השעון המדומה, ולכן כתיבת
  // טיוטה שהסגירה התחילה ושה-isolate שלה איטי נתקעת, ו-flushWrites ב-tearDown
  // ממתין לה לנצח (10 דקות ב-CI).
  testWidgets(
    'closing the fixture waits for a slow draft write of a preview report',
    (
      tester,
    ) async {
      final harness = _Harness(tester);
      final userState = sqlite3.sqlite3.open(
        path.join(directory.path, 'user_state.db'),
      );
      var draftId = '';
      Timer? unlock;
      var locked = false;
      try {
        await harness.mount();
        // כמו כפתור הדיווח שבתצוגה המקדימה: הדיווח אינו ב-pendingReports.
        unawaited(
          ErrorReportHelper.showLinkTargetReportDialog(
            context: harness.context,
            linkContext: _capture(),
            fontSize: 20,
          ),
        );
        await waitForReportDialog(
          tester,
          dialog: find.byType(TabbedReportDialog),
        );
        draftId = tester
            .widget<TabbedReportDialog>(find.byType(TabbedReportDialog))
            .draft!
            .id;
        // החיבור הראשי והטבלאות קיימים לפני הנעילה.
        await reportIo(tester, () => ReportDraftStore.instance.read(draftId));
        int revision() =>
            userState.select(
                  'SELECT revision FROM report_drafts WHERE id = ?',
                  [
                    draftId,
                  ],
                ).firstOrNull?['revision']
                as int? ??
            0;
        final before = revision();
        // הכתיבה שהסגירה מתחילה ממתינה לנעילה הזו בזמן אמת, כמו דיסק איטי.
        userState.execute('BEGIN EXCLUSIVE');
        locked = true;
        unlock = Zone.root.createTimer(const Duration(seconds: 1), () {
          userState.execute('ROLLBACK');
          locked = false;
        });
        await harness.close();
        expect(revision(), before + 1);
      } finally {
        unlock?.cancel();
        if (locked) userState.execute('ROLLBACK');
        // גם כשהבדיקה נכשלת, הכתיבה נגמרת כאן ולא תוקעת את ה-tearDown.
        await reportIo(tester, UserStateDatabase.instance.flushWrites);
        userState.dispose();
      }
    },
  );

  reportTest('closing an unedited seed saves it as an ordinary local draft', (
    tester,
    harness,
  ) async {
    final captured = _capture();
    final dialog = await harness.open(captured);
    final id = dialog.draft!.id;
    final form = Map<String, dynamic>.of(dialog.draft!.state.form);

    await harness.saveAndClose();
    final record = await reportIo(
      tester,
      () => ReportDraftStore.instance.read(id),
    );

    expect(record, isNotNull);
    expect(record!.payload['form'], form);
    final target = record.payload['target'] as Map;
    expect(target['linkContext'], captured.data);
    expect(target['bookTitle'], _sourceTitle);
    expect(record.kind, ReportDraftStore.bookKind);
  });

  for (final details in ['המקום הנכון הוא ספר אחר, סימן ג', '']) {
    reportTest(
      'restored details take precedence over the seed: $details',
      (tester, harness) async {
        final first = await harness.open(_capture());
        final id = first.draft!.id;
        final target = Map<String, dynamic>.of(first.draft!.target);
        await harness.saveAndClose();
        final initial = await reportIo(
          tester,
          () => ReportDraftStore.instance.read(id),
        );
        await harness.resume(initial!);
        await tester.enterText(
          find.byKey(const ValueKey('report-details-field')),
          details,
        );
        await harness.saveAndClose();
        final edited = await reportIo(
          tester,
          () => ReportDraftStore.instance.read(id),
        );
        expect((edited!.payload['form'] as Map)['details'], details);

        final restored = await harness.resume(edited);
        expect(restored.draft!.id, id);
        expect(restored.draft!.state.form['details'], details);
        expect(restored.draft!.target, target);
        expect(restored.bookTitle, _sourceTitle);
        expect(restored.selectedText, _linkedText);
      },
    );
  }

  reportTest(
    'an attached source does not inherit an official record with its id',
    (
      tester,
      harness,
    ) async {
      final captured = _capture(source: BookSource.attached('private'));
      final dialog = await harness.open(captured);
      final target = dialog.draft!.target;

      expect(target['source'], isNull);
      expect(dialog.correctionTemplate, isNull);
      final identity = target['linkContext'] as Map;
      expect((identity['sourceBook'] as Map)['source'], 'd:private');
      expect((identity['sourceBook'] as Map)['id'], 7);
      expect(dialog.bookTitle, _sourceTitle);
    },
  );

  reportTest('an obsolete id cannot acquire another official row by title', (
    tester,
    harness,
  ) async {
    final dialog = await harness.open(_capture(sourceId: 999));

    expect(dialog.draft!.target['source'], isNull);
    final identity = dialog.draft!.target['linkContext'] as Map;
    expect((identity['sourceBook'] as Map)['id'], 999);
    expect(dialog.correctionTemplate, isNull);
  });

  reportTest(
    'an unloaded source line remains a typed link report without source text',
    (
      tester,
      harness,
    ) async {
      final dialog = await harness.open(_capture(sourceLine: null));

      expect(dialog.draft!.target['source'], isNull);
      expect(dialog.correctionTemplate, isNull);
      expect(dialog.currentLineNumber, 2);
      expect(dialog.linkContext!['sourceText'], isNull);
      expect(dialog.draft!.state.form['mode'], 'linkTarget');
      expect(dialog.draft!.state.form['details'], contains('פרק א — פרק ב'));
    },
  );

  reportTest(
    'PDF reporting resolves text-line location independently of page',
    (
      tester,
      harness,
    ) async {
      final captured = LinkTargetReportContext(
        sourceBook: TextBook(id: 7, title: _sourceTitle, categoryId: 2),
        link: _link(),
        readerReference: 'סריקת מקור, עמוד 40',
      );
      final dialog = await harness.open(captured);
      final target = dialog.draft!.target;
      final identity = target['linkContext'] as Map;

      expect(dialog.currentLineNumber, 2);
      expect(identity['sourceLines'], {'first': 2, 'last': 3});
      expect((identity['sourceBook'] as Map)['id'], 7);
      expect(target['contextText'], contains('סריקת מקור, עמוד 40'));
      expect(target['currentRef'], 'פרק מקור א — פרק מקור ב');
      expect(target['source'], isNull);
      expect(dialog.correctionTemplate, isNull);
      expect(tester.takeException(), isNull);
    },
  );

  /// The target book of [_link] (id 19) in the seeded library, from [provider].
  Future<void> seedTarget(
    WidgetTester tester,
    String provider, {
    String title = 'ספר יעד',
  }) => reportIo(tester, () async {
    final db = sqlite3.sqlite3.open(
      Settings.getValue<String>(SettingsRepository.keyDbEffectivePath)!,
    );
    try {
      db.execute('INSERT INTO source (id, name) VALUES (2, ?)', [provider]);
      db.execute(
        'INSERT INTO book (id, categoryId, sourceId, title, orderIndex, totalLines) '
        'VALUES (19, 2, 2, ?, 2, 20)',
        [title],
      );
    } finally {
      db.dispose();
    }
  });

  Map linkTargetBook(TabbedReportDialog dialog) =>
      (dialog.draft!.target['linkContext'] as Map)['targetBook'] as Map;

  reportTest('the report names the text provider of the target book (#8507)', (
    tester,
    harness,
  ) async {
    await seedTarget(tester, 'sefaria');
    final dialog = await harness.open(_capture());
    expect(linkTargetBook(dialog)['sourceFolder'], 'sefaria');
    expect(linkTargetBook(dialog)['id'], 19);
  });

  reportTest('a target id that names another book gives no provider', (
    tester,
    harness,
  ) async {
    await seedTarget(tester, 'sefaria', title: 'ספר אחר');
    final dialog = await harness.open(_capture());
    expect(linkTargetBook(dialog), isNot(contains('sourceFolder')));
  });

  reportTest('a personal target book gives no provider', (
    tester,
    harness,
  ) async {
    await seedTarget(tester, 'sefaria');
    final dialog = await harness.open(
      LinkTargetReportContext(
        sourceBook: TextBook(id: 7, title: _sourceTitle, categoryId: 2),
        link: _link(targetSource: BookSource.user),
      ),
    );
    expect(linkTargetBook(dialog), isNot(contains('sourceFolder')));
  });

  reportTest('report lookup does not use TOC of a namesake source', (
    tester,
    harness,
  ) async {
    final dialog = await harness.open(
      LinkTargetReportContext(
        sourceBook: TextBook(id: 999, title: _sourceTitle, categoryId: 2),
        link: _link(),
      ),
    );
    final target = dialog.draft!.target;
    expect(target['currentRef'], isEmpty);
    expect((target['linkContext'] as Map)['sourceBook']['id'], 999);
  });

  reportTest('closing the source window during lookup does not open a draft', (
    tester,
    harness,
  ) async {
    final reporting = ErrorReportHelper.showLinkTargetReportDialog(
      context: harness.context,
      linkContext: _capture(),
      fontSize: 20,
    );
    harness.pendingReports.add(reporting);
    await tester.pumpWidget(const SizedBox.shrink());
    await reportIo<void>(tester, () => reporting);

    expect(find.byType(TabbedReportDialog), findsNothing);
    expect(
      await reportIo(
        tester,
        () => ReportDraftStore.instance.list(kind: ReportDraftStore.bookKind),
      ),
      isEmpty,
    );
    expect(tester.takeException(), isNull);
  });

  reportTest(
    'the menu distinguishes link-target reporting from book reporting',
    (
      tester,
      harness,
    ) async {
      for (final targetSource in [
        BookSource.official,
        BookSource.attached('target'),
      ]) {
        final link = _link(targetSource: targetSource);
        final captured = LinkTargetReportContext(
          sourceBook: TextBook(id: 7, title: _sourceTitle, categoryId: 2),
          link: link,
        );
        List<AppContextMenuEntry>? reportItems({
          LinkTargetReportContext? source,
        }) =>
            ContextMenuUtils.buildCommentaryContextMenu(
                  context: harness.context,
                  link: link,
                  linkReportContext: source,
                  openBookCallback: (_) {},
                  onCopySelected: () {},
                  fontSize: 20,
                  displayProfile: TextDisplayProfile.defaults,
                )
                .where((entry) => entry.label == 'דווח על שגיאה')
                .firstOrNull
                ?.children;
        bool? enabled(List<AppContextMenuEntry>? items, String label) =>
            items?.singleWhere((entry) => entry.label == label).enabled;

        expect(enabled(reportItems(), 'על יעד הקישור'), isNot(isTrue));
        expect(
          enabled(reportItems(source: captured), 'על יעד הקישור'),
          isTrue,
        );
        expect(
          enabled(reportItems(source: captured), 'על טעות בספר'),
          targetSource.isOfficial,
        );
      }
    },
  );
  Future<Future<void> Function()> mountPdf(
    WidgetTester tester,
    _Harness harness,
    PdfBookTab tab,
  ) async {
    final library = Library(categories: const []);
    library.books.add(TextBook(id: 19, title: 'ספר יעד', heEra: 'ראשונים'));
    DataRepository.instance.library = Future.value(library);
    addTearDown(tab.dispose);
    Future<void> paint() async {
      await harness.mount(
        content: PdfCommentaryPanel(
          tab: tab,
          linksCount: tab.links.length,
          linksLoading: false,
          initialTabIndex: 1,
          openBookCallback: (_) {},
          fontSize: 16,
        ),
      );
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await paint();
    return paint;
  }

  LinksListView linksList(WidgetTester tester) =>
      tester.widget<LinksListView>(find.byType(LinksListView));

  Map<String, dynamic> sourceIdentity(Map<String, dynamic> report) =>
      (report['linkContext'] as Map)['sourceBook'] as Map<String, dynamic>;

  Map<String, dynamic> sourceLines(Map<String, dynamic> report) =>
      (report['linkContext'] as Map)['sourceLines'] as Map<String, dynamic>;

  reportTest('an old PDF menu reports the source paired with its own links', (
    tester,
    harness,
  ) async {
    final tab = _pdfTab();
    final first = _PdfReferenceLink();
    tab.setLinksForSource([first], sourceBook: _pdfSource());
    final paint = await mountPdf(tester, harness, tab);
    final oldBuilder = linksList(tester).reportActionForLink!;

    final second = _PdfReferenceLink(sourceLine: 3);
    tab.setLinksForSource(
      [second],
      sourceBook: _pdfSource(id: 8, source: BookSource.attached('private')),
    );
    tab.pageNumber = 41;
    tab.currentTextLinePageNumber = 41;
    // Invoke the old callback before its widget has been rebuilt.
    final oldAction = oldBuilder(harness.context, first)!;
    final old = await harness.inspectAction(oldAction);
    expect(sourceIdentity(old)['id'], 7);
    expect(sourceIdentity(old)['source'], BookSource.official.wireKey);
    expect(sourceLines(old), {'first': 2, 'last': 3});
    expect(old['lineNumber'], 2);

    await paint();
    final current = await harness.inspectAction(
      linksList(tester).reportActionForLink!(harness.context, second)!,
    );
    expect(sourceIdentity(current)['id'], 8);
    expect(
      sourceIdentity(current)['source'],
      BookSource.attached('private').wireKey,
    );
    expect(sourceLines(current), {'first': 3, 'last': 4});
    expect(current['lineNumber'], 3);
    expect(old['contextText'], contains('40'));
    expect(current['contextText'], contains('41'));
    final oldAgain = await harness.inspectAction(
      oldBuilder(harness.context, first)!,
    );
    expect(sourceIdentity(oldAgain)['id'], 7);
    expect(oldAgain['contextText'], old['contextText']);
    expect(tester.takeException(), isNull);
  });

  reportTest(
    'PDF links with too many anchors remain readable and report the limit safely',
    (tester, harness) async {
      final tab = _pdfTab();
      final link = _PdfReferenceLink(
        spans: List.generate(
          257,
          (index) => LinkAnchorSpan(start: index * 2, end: index * 2 + 1),
        ),
      );
      tab.setLinksForSource([link], sourceBook: _pdfSource());
      await mountPdf(tester, harness, tab);
      expect(linksList(tester).links, [link]);
      expect(tester.takeException(), isNull);
      final action = linksList(tester)
          .reportActionForLink!(harness.context, link)!;
      await reportIo(tester, action);
      await tester.pump();
      expect(find.byType(TabbedReportDialog), findsNothing);
      expect(
        find.text(
          UiSnack.normalizeFinalPeriod(ReportMessages.linkContextUnavailable),
        ),
        findsOneWidget,
      );
      expect(
        await reportIo(
          tester,
          () => ReportDraftStore.instance.list(kind: ReportDraftStore.bookKind),
        ),
        isEmpty,
      );
      expect(tester.takeException(), isNull);
    },
  );

  reportTest('reusing the PDF list still replaces the reported text source', (
    tester,
    harness,
  ) async {
    final tab = _pdfTab();
    final link = _PdfReferenceLink();
    final links = [link];
    tab.setLinksForSource(links, sourceBook: _pdfSource());
    final paint = await mountPdf(tester, harness, tab);
    final oldBuilder = linksList(tester).reportActionForLink!;

    tab.setLinksForSource(links, sourceBook: _pdfSource(id: 8));
    await paint();

    final old = await harness.inspectAction(oldBuilder(harness.context, link)!);
    final current = await harness.inspectAction(
      linksList(tester).reportActionForLink!(harness.context, link)!,
    );
    expect(sourceIdentity(old)['id'], 7);
    expect(sourceIdentity(current)['id'], 8);
    expect(tester.takeException(), isNull);
  });

  reportTest('a pending PDF page update does not relabel an old link range', (
    tester,
    harness,
  ) async {
    final tab = _pdfTab();
    final link = _PdfReferenceLink();
    tab.setLinksForSource([link], sourceBook: _pdfSource());
    final paint = await mountPdf(tester, harness, tab);

    tab.pageNumber = 41;
    await paint();
    final current = await harness.inspectAction(
      linksList(tester).reportActionForLink!(harness.context, link)!,
    );
    final linkContext = current['linkContext'] as Map;
    expect(linkContext['readerReference'], isNull);
    expect(sourceLines(current), {'first': 2, 'last': 3});
  });

  reportTest(
    'page-only PDF navigation refreshes the reported reader location',
    (
      tester,
      harness,
    ) async {
      final tab = _pdfTab();
      final link = _PdfReferenceLink();
      tab.setLinksForSource([link], sourceBook: _pdfSource());
      final paint = await mountPdf(tester, harness, tab);
      final oldBuilder = linksList(tester).reportActionForLink!;
      final old = await harness.inspectAction(
        oldBuilder(harness.context, link)!,
      );

      tab.pageNumber = 41;
      tab.currentTextLinePageNumber = 41;
      await paint();
      final current = await harness.inspectAction(
        linksList(tester).reportActionForLink!(harness.context, link)!,
      );

      expect(old['contextText'], contains('40'));
      expect(current['contextText'], contains('41'));
      expect(current['contextText'], isNot(old['contextText']));
      expect(current['lineNumber'], old['lineNumber']);
      expect(sourceIdentity(current)['id'], sourceIdentity(old)['id']);
      final oldAgain = await harness.inspectAction(
        oldBuilder(harness.context, link)!,
      );
      expect(oldAgain['contextText'], old['contextText']);
      expect(tester.takeException(), isNull);
    },
  );

  reportTest('unknown replacement source removes only the PDF report action', (
    tester,
    harness,
  ) async {
    final tab = _pdfTab();
    final link = _PdfReferenceLink();
    tab.setLinksForSource([link], sourceBook: _pdfSource());
    final paint = await mountPdf(tester, harness, tab);
    expect(
      linksList(tester).reportActionForLink!(harness.context, link),
      isNotNull,
    );

    tab.links = [link];
    await paint();

    expect(linksList(tester).links, [link]);
    expect(
      linksList(tester).reportActionForLink!(harness.context, link),
      isNull,
    );
    expect(tester.takeException(), isNull);
  });

  // #7372: "קישור חסר כאן" על טקסט מסומן. אין קישור, ולכן אין בחירת סוג;
  // היעד רשות, והדיווח הולך לאוצריא גם בספר מספריא (חוזה §2.6.1).
  LinkTargetReportContext missingCapture() =>
      LinkTargetReportContext.missingLink(
        sourceBook: TextBook(id: 7, title: _sourceTitle, categoryId: 2),
        lineIndex: 1,
        selectedText: 'ראה שם',
        sourceReference: 'פרק א',
        sourceLine: _sourceLine,
      );

  for (final typed in ['', 'ספר יעד, סימן ב']) {
    reportTest(
      'a missing link is queued with ${typed.isEmpty ? 'no' : 'a'} proposed target',
      (
        tester,
        harness,
      ) async {
        await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, true);
        await Settings.setValue<String>(
          SettingsRepository.keyErrorReportSenderEmail,
          'qa@example.com',
        );
        await harness.open(missingCapture());
        expect(find.text('דיווח על קישור חסר'), findsOneWidget);
        expect(find.text('הצעת יעד מדויק לקישור'), findsNothing);
        expect(find.byKey(const ValueKey('link-problem-choice')), findsNothing);
        expect(find.text('הטקסט שסומן'), findsOneWidget);
        final send = find.widgetWithText(ActionButton, 'שמור לשליחה מאוחרת');
        expect(tester.widget<ActionButton>(send).onPressed, isNotNull);
        if (typed.isNotEmpty) {
          await tester.enterText(
            find.byKey(const ValueKey('link-proposed-target-field')),
            typed,
          );
          await tester.pump();
        }
        await tester.ensureVisible(send);
        await tester.tap(send);
        await finishReportDialog(
          tester,
          dialog: find.byType(TabbedReportDialog),
          reporting: harness.pendingReports.last,
        );
        final queued = (await reportIo(
          tester,
          () => DirectErrorReportService().getPendingReports(),
        )).single;
        expect(queued.reportKind, DirectErrorReportKind.linkTarget);
        expect(
          queued.linkTarget!.linkProblem,
          LinkTargetReportData.missingLink,
        );
        expect(
          queued.linkTarget!.proposedTarget,
          typed.isEmpty ? isNull : typed,
        );
        final context = queued.linkTarget!.context;
        expect(context['selectedText'], 'ראה שם');
        expect(context['sourceLines'], {'first': 2, 'last': 2});
        expect(context.containsKey('targetBook'), isFalse);
        expect(queued.toApiPayload()['link_problem'], 'missing_link');
        expect(tester.takeException(), isNull);
      },
    );
  }

  reportTest('a queued missing link is edited without the problem choice', (
    tester,
    harness,
  ) async {
    final previousInline = UserStateDatabase.debugWriteInline;
    UserStateDatabase.debugWriteInline = true;
    addTearDown(() => UserStateDatabase.debugWriteInline = previousInline);
    final fixture = buildLinkTargetReport();
    final original = fixture.copyWith(
      linkTarget: LinkTargetReportData(
        context: missingCapture().data,
        proposedTarget: null,
        linkProblem: LinkTargetReportData.missingLink,
      ),
    );
    final service = DirectErrorReportService();
    await reportIo(tester, () => service.queueReport(original));
    await harness.mount(
      content: const SingleChildScrollView(
        child: ErrorReportsPanel(isOfflineMode: true),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('ניהול דיווחים שמורים'));
    await tester.pumpAndSettle();
    expect(find.textContaining('קישור חסר כאן'), findsWidgets);
    // בלי יעד מוצע, סוג הבעיה לא נכתב בשורת הסיכום פעמיים.
    final summary = tester
        .widgetList<Text>(find.textContaining(' · '))
        .map((text) => text.data ?? text.textSpan?.toPlainText() ?? '')
        .single;
    expect('קישור חסר כאן'.allMatches(summary), hasLength(1), reason: summary);
    final edit = find.text('ערוך');
    await tester.ensureVisible(edit);
    await tester.tap(edit);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('link-problem-choice')), findsNothing);
    await tester.enterText(
      find.byKey(const ValueKey('book-report-edit-proposed-target')),
      'ספר יעד, סימן ג',
    );
    await tester.pump();
    await tester.tap(find.text('שמור'));
    for (
      var i = 0;
      i < 100 && find.text('עריכת דיווח שמור').evaluate().isNotEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.text('עריכת דיווח שמור'), findsNothing);
    final updated = (await reportIo(
      tester,
      service.getPendingReportsSnapshot,
    )).reports.single;
    expect(updated.linkTarget!.linkProblem, LinkTargetReportData.missingLink);
    expect(updated.linkTarget!.proposedTarget, 'ספר יעד, סימן ג');
    expect(tester.takeException(), isNull);
  });
}
