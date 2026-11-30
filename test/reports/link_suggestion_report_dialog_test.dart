import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart'
    show RenderParagraph, RenderRepaintBoundary, SelectedContent;
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/reports/repository/report_draft_store.dart';
import 'package:otzaria/services/direct_error_report_service.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/models/link_suggestion_report_context.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/text_book/view/error_report_dialog.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/misc/app_context_menu.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';
import 'package:path/path.dart' as path;

import '../test_helpers/memory_cache_provider.dart';
import '../test_helpers/stub_personal_notes_bloc.dart';
import '../test_helpers/stub_settings_bloc.dart';
import 'reporting_test_pump.dart';

const _visualBoundaryKey = ValueKey('link-suggestion-visual-boundary');

const _sourceTitle = 'ספר מקור להצעת קישור';
const _sourceLine = '<b>ראה</b> &lt;שם&gt; [א, ב] &amp; ג';
const _plainLine = 'ראה <שם> [א, ב] & ג';
const _lines = ['כותרת', _sourceLine, 'המשך המקור'];
const _titles = {
  7: _sourceTitle,
  8: 'ספר דיקטה להצעת קישור',
  9: 'ספר ספריא להצעת קישור',
};

TextBook _book([int id = 7]) =>
    TextBook(id: id, title: _titles[id] ?? _sourceTitle, categoryId: 2);

LinkSuggestionReportContext _capture([int id = 7]) =>
    LinkSuggestionReportContext.capture(
      book: _book(id),
      content: _lines,
      paragraphIndex: 1,
      selectedText: _plainLine,
      lineStart: 1,
      lineEnd: 2,
    )!;

Finder _details() => find.byKey(const ValueKey('report-details-field'));

Finder _action(String label) => find.byWidgetPredicate(
  (widget) => widget is ActionButton && widget.text == label,
);

Finder _footerButtons() => find.descendant(
  of: find
      .ancestor(
        of: find.byKey(const ValueKey('book-report-save-draft')),
        matching: find.byType(Wrap),
      )
      .first,
  matching: find.byType(ActionButton),
);

class _Harness {
  _Harness(
    this.tester, {
    this.language = 'he',
    this.seed = AppSeedColors.defaultLight,
    this.brightness = Brightness.light,
    this.renderEvidence = false,
  }) : settings = StubSettingsBloc(
         SettingsState.initial().copyWith(
           settingsLanguageCode: language,
           isDarkMode: brightness == Brightness.dark,
         ),
       );

  final WidgetTester tester;
  final String language;
  final Color seed;
  final Brightness brightness;
  final bool renderEvidence;
  final StubSettingsBloc settings;
  final notes = StubPersonalNotesBloc();
  final pendingReports = <Future<void>>[];
  final readers = <_TextBookBloc>[];
  final tabs = <TextBookTab>[];
  late BuildContext context;

  Future<void> mount({Widget? content}) async {
    await reportIo(
      tester,
      () => Settings.setValue<String>(
        SettingsRepository.keySettingsLanguage,
        language,
      ),
    );
    final baseTheme = AppThemeData.light(
      AppThemeData.createColorScheme(seed, brightness),
      compactMenuMode: false,
      variant: AppThemeVariant.ofSeed(seed),
    );
    final app = MultiBlocProvider(
      providers: [
        BlocProvider<SettingsBloc>.value(value: settings),
        BlocProvider<PersonalNotesBloc>.value(value: notes),
      ],
      child: MaterialApp(
        navigatorKey: navigatorKey,
        debugShowCheckedModeBanner: !renderEvidence,
        // Match the existing reporting visual QA font environment. The host
        // widget runner has no platform Hebrew font available for UI fallback.
        theme: renderEvidence
            ? baseTheme.copyWith(
                textTheme: baseTheme.textTheme.apply(
                  fontFamily: 'Roboto',
                  fontFamilyFallback: const ['Rubik'],
                ),
                primaryTextTheme: baseTheme.primaryTextTheme.apply(
                  fontFamily: 'Roboto',
                  fontFamilyFallback: const ['Rubik'],
                ),
              )
            : baseTheme,
        home: Scaffold(
          body: Builder(
            builder: (value) {
              context = value;
              return content ?? const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    await tester.pumpWidget(
      renderEvidence
          ? RepaintBoundary(key: _visualBoundaryKey, child: app)
          : app,
    );
  }

  Future<TabbedReportDialog> open(LinkSuggestionReportContext captured) async {
    pendingReports.add(
      ErrorReportHelper.showLinkSuggestionReportDialog(
        context: context,
        captured: captured,
        fontSize: 20,
      ),
    );
    await waitForReportDialog(tester, dialog: find.byType(TabbedReportDialog));
    return tester.widget<TabbedReportDialog>(find.byType(TabbedReportDialog));
  }

  Future<TabbedReportDialog> openOrdinary() async {
    pendingReports.add(
      ErrorReportHelper.showErrorReportDialog(
        context: context,
        selectedText: _plainLine,
        state: null,
        fontSize: 20,
        bookTitle: _sourceTitle,
        savedSelectedIndex: 1,
        reportContent: _lines,
        reportBook: _book(),
      ),
    );
    await waitForReportDialog(tester, dialog: find.byType(TabbedReportDialog));
    return tester.widget<TabbedReportDialog>(find.byType(TabbedReportDialog));
  }

  Future<void> dismissEmpty() async {
    Navigator.of(tester.element(find.byType(TabbedReportDialog))).pop();
    await finishReportDialog(
      tester,
      dialog: find.byType(TabbedReportDialog),
      reporting: pendingReports.last,
    );
    await tester.pumpAndSettle();
    expect(find.byType(TabbedReportDialog), findsNothing);
  }

  Future<TabbedReportDialog> resume(ReportDraftRecord record) async {
    pendingReports.add(ErrorReportHelper.resumeDraft(context, record));
    await waitForReportDialog(tester, dialog: find.byType(TabbedReportDialog));
    return tester.widget<TabbedReportDialog>(find.byType(TabbedReportDialog));
  }

  Future<TabbedReportDialog> observeMenuReport() async {
    await waitForReportDialog(tester, dialog: find.byType(TabbedReportDialog));
    final dialog = tester.widget<TabbedReportDialog>(
      find.byType(TabbedReportDialog),
    );
    // The menu owns its void callback. Observe the draft's actual close.
    pendingReports.add(dialog.draft!.stream.drain<void>());
    return dialog;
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
    await tester.pumpAndSettle();
    expect(find.byType(TabbedReportDialog), findsNothing);
  }

  Future<void> finishReads() async {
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
    fail('Report source reads must finish before closing the fixture.');
  }

  Future<void> close() async {
    try {
      if (find.byType(TabbedReportDialog).evaluate().isNotEmpty) {
        Navigator.of(tester.element(find.byType(TabbedReportDialog))).pop();
        await tester.pump();
      }
      await reportIo(tester, () => Future.wait(pendingReports));
      await tester.pumpAndSettle();
    } finally {
      UiSnack.hide();
      try {
        await tester.pumpWidget(const SizedBox.shrink());
      } finally {
        try {
          await reportIo(
            tester,
            () => Future.wait([
              for (final reader in readers) reader.close(),
              settings.close(),
              notes.close(),
            ]),
          );
        } finally {
          try {
            for (final tab in tabs) {
              tab.dispose();
            }
            await finishReads();
          } finally {
            await reportIo<void>(tester, SqliteDataProvider.instance.dispose);
          }
        }
      }
    }
  }
}

Future<void> _loadVisualFonts() async {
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
  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  final sdkFonts = flutterRoot == null
      ? path.normalize(
          path.join(
            path.dirname(Platform.resolvedExecutable),
            '..',
            '..',
            'material_fonts',
          ),
        )
      : path.join(flutterRoot, 'bin', 'cache', 'artifacts', 'material_fonts');
  final roboto = FontLoader('Roboto');
  for (final name in ['Roboto-Regular.ttf', 'Roboto-Bold.ttf']) {
    roboto.addFont(
      File('$sdkFonts/$name').readAsBytes().then(ByteData.sublistView),
    );
  }
  await roboto.load();
  final material = FontLoader('MaterialIcons')
    ..addFont(
      File('$sdkFonts/MaterialIcons-Regular.otf')
          .readAsBytes()
          .then(ByteData.sublistView),
    );
  await material.load();
}

Future<void> _captureVisual(WidgetTester tester, String name) async {
  await tester.pumpAndSettle();
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_visualBoundaryKey),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      expect(data, isNotNull);
      final png = data!.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      // Fixture-only evidence; the existing Reporting QA job uploads this path.
      final output = Platform.environment['REPORT_QA_OUTPUT_DIR'];
      if (output == null) return;
      expect(png.length, lessThanOrEqualTo(384 * 1024));
      await Directory(output).create(recursive: true);
      await File(path.join(output, '$name.png')).writeAsBytes(png);
      await File(path.join(output, '$name.json')).writeAsString(
        jsonEncode({
          'renderer': 'Flutter widget test',
          'commit': Platform.environment['REPORT_QA_COMMIT'],
          'scene': name,
          'width': image.width,
          'height': image.height,
          'pixelRatio': 1,
          'nativeManualRun': false,
          'baseline': 'Existing ordinary report flow on the same commit',
          'uiFont': 'Roboto with Rubik fallback, as in reporting_visual_qa',
        }),
      );
    } finally {
      image.dispose();
    }
  });
  expect(tester.takeException(), isNull);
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
    // tocText is normalized across books; entries retain their own source lines.
    for (var i = 1; i <= 2; i++) {
      db.execute('INSERT INTO tocText (id, text) VALUES (?, ?)', [
        70 + i,
        i == 1 ? 'פרק מקור א' : 'פרק מקור ב',
      ]);
    }
    for (final (id, sourceName) in [
      (7, 'אוצריא'),
      (8, 'דיקטה'),
      (9, 'ספריא'),
    ]) {
      db.execute('INSERT INTO source (id, name) VALUES (?, ?)', [
        id,
        sourceName,
      ]);
      db.execute(
        'INSERT INTO book (id, categoryId, sourceId, title, orderIndex, totalLines) '
        'VALUES (?, 2, ?, ?, 1, 3)',
        [id, id, _titles[id]!],
      );
      for (var i = 0; i < _lines.length; i++) {
        db.execute(
          'INSERT INTO line (id, bookId, lineIndex, content, heRef) '
          'VALUES (?, ?, ?, ?, ?)',
          [id * 10 + i, id, i, _lines[i], 'ספר מקור פרק א'],
        );
      }
      for (var i = 1; i <= 2; i++) {
        final entryId = id * 10 + i;
        final textId = 70 + i;
        db.execute(
          'INSERT INTO tocEntry '
          '(id, bookId, parentId, textId, level, lineId, lineIndex, '
          'isLastChild, hasChildren) VALUES (?, ?, NULL, ?, 1, ?, ?, ?, 0)',
          [entryId, id, textId, id * 10 + i, i, i == 2 ? 1 : 0],
        );
      }
    }
  } finally {
    await database.closeInBackground();
  }
  return dbPath;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp(
      'link-suggestion-report-',
    );
    await Settings.init(cacheProvider: MemoryCacheProvider());
    AppPaths.debugOverrideDataRootPath(path.join(directory.path, 'data'));
    UserStateDatabase.instance.overridePath(
      path.join(directory.path, 'user_state.db'),
    );
    await UserBooksDatabaseHolder.instance.close();
    await SqliteDataProvider.instance.dispose();
    await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, false);
    await Settings.setValue<String>(
      SettingsRepository.keyErrorReportSenderEmail,
      'reporter@example.com',
    );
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
    Color seed = AppSeedColors.defaultLight,
    Brightness brightness = Brightness.light,
    bool renderEvidence = false,
  }) {
    testWidgets(name, (tester) async {
      final harness = _Harness(
        tester,
        language: language,
        seed: seed,
        brightness: brightness,
        renderEvidence: renderEvidence,
      );
      try {
        if (renderEvidence) {
          await tester.runAsync(_loadVisualFonts);
        }
        await harness.mount();
        await body(tester, harness);
      } finally {
        await harness.close();
      }
    });
  }

  for (final language in ['he', 'en']) {
    reportTest(
      'a new link suggestion has a frozen source and requires a target: $language',
      (tester, harness) async {
        final captured = _capture();
        final dialog = await harness.open(captured);
        final draft = dialog.draft!;
        final target = draft.target;

        expect(dialog.purpose, BookReportPurpose.linkSuggestion);
        expect(dialog.bookTitle, _sourceTitle);
        expect(dialog.currentLineNumber, 2);
        expect(dialog.selectedText, _plainLine);
        expect(dialog.selectionSource, '$_plainLine\nהמשך המקור');
        expect(dialog.correctionTemplate, isNull);
        expect(draft.state.form['mode'], 'freeText');
        expect(draft.state.form['details'], isEmpty);
        expect(draft.hasContent, isFalse);
        expect(target['purpose'], 'linkSuggestion');
        expect(target['currentRef'], 'פרק מקור א — פרק מקור ב');
        expect(target['contextText'], contains(captured.sourceIdentity));
        expect((target['source'] as Map)['bookId'], 7);
        expect((target['source'] as Map)['lineIndex'], 1);
        expect((target['source'] as Map)['originalLine'], _sourceLine);
        expect(
          tester.widget<RtlTextField>(_details()).decoration!.labelText,
          language == 'he'
              ? 'יעד הקישור המוצע (חובה)'
              : 'Suggested link target (required)',
        );
        final buttons = tester
            .widgetList<ActionButton>(_footerButtons())
            .toList();
        expect(buttons, hasLength(4));
        expect(buttons[1].onPressed, isNotNull);
        expect(buttons[2].onPressed, isNull);
        expect(buttons[3].onPressed, isNull);
        expect(tester.takeException(), isNull);
      },
      language: language,
    );
  }

  for (final id in [8, 9]) {
    reportTest(
      'a source from another provider still sends link suggestions to Otzaria: $id',
      (tester, harness) async {
        final dialog = await harness.open(_capture(id));

        expect(dialog.bookTitle, _titles[id]);
        expect(dialog.directReportTargetLabel, 'אוצריא');
        expect(dialog.isDictaSource, isFalse);
        expect(dialog.isSefariaSource, isFalse);
        expect(dialog.correctionTemplate, isNull);
        expect(dialog.purpose, BookReportPurpose.linkSuggestion);
        expect((dialog.draft!.target['source'] as Map)['bookId'], id);
        expect(dialog.draft!.state.form['details'], isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final details in ['ספר היעד, סימן ג: ראיה לאותו עניין', '']) {
    reportTest(
      'restoring a suggestion preserves its exact edited form: $details',
      (tester, harness) async {
        final first = await harness.open(_capture());
        final id = first.draft!.id;
        final target = Map<String, dynamic>.of(first.draft!.target);
        await tester.enterText(_details(), 'יעד ראשוני לשמירת טיוטה');
        await harness.saveAndClose();
        final initial = await reportIo(
          tester,
          () => ReportDraftStore.instance.read(id),
        );
        expect(initial, isNotNull);
        await harness.resume(initial!);
        await tester.enterText(_details(), details);
        await harness.saveAndClose();
        final edited = await reportIo(
          tester,
          () => ReportDraftStore.instance.read(id),
        );
        expect(edited, isNotNull);
        expect((edited!.payload['form'] as Map)['details'], details);

        final restored = await harness.resume(edited);
        expect(restored.draft!.id, id);
        expect(restored.draft!.state.form['details'], details);
        expect(restored.draft!.target, target);
        expect(restored.purpose, BookReportPurpose.linkSuggestion);
        expect(restored.bookTitle, _sourceTitle);
        expect(restored.selectedText, _plainLine);
        expect(
          tester.widget<RtlTextField>(_details()).controller!.text,
          details,
        );
      },
    );
  }

  reportTest('queueing preserves the proposal purpose and structured source', (
    tester,
    harness,
  ) async {
    final dialog = await harness.open(_capture());
    final id = dialog.draft!.id;
    const details = 'ספר היעד, סימן ג: שתי הפסקאות דנות באותה הלכה';
    await tester.enterText(_details(), details);
    await tester.pump();
    final queue = _action('שמור לשליחה מאוחרת');
    await tester.ensureVisible(queue);
    await tester.tap(queue);
    await finishReportDialog(
      tester,
      dialog: find.byType(TabbedReportDialog),
      reporting: harness.pendingReports.last,
    );
    await tester.pumpAndSettle();

    final service = DirectErrorReportService();
    try {
      final pending = await reportIo(tester, service.getPendingReports);
      expect(pending, hasLength(1));
      final report = pending.single;
      expect(report.subject, 'הצעת קישור חדש: $_sourceTitle');
      expect(report.reportKind, DirectErrorReportKind.freeText);
      expect(report.correction, isNull);
      expect(report.bookTitle, _sourceTitle);
      expect(report.currentRef, 'פרק מקור א — פרק מקור ב');
      expect(report.lineNumber, 2);
      expect(report.location!.bookId, 7);
      expect(report.location!.lineIndex, 1);
      expect(report.selectedText, _plainLine);
      expect(report.errorDetails, details);
      expect(report.contextText, contains(_capture().sourceIdentity));
      expect(report.contextText, contains('$_plainLine\nהמשך המקור'));
      expect(
        await reportIo(tester, () => ReportDraftStore.instance.read(id)),
        isNull,
      );

      final ordinary = ErrorReportHelper.buildDirectReport(
        senderEmail: 'reporter@example.com',
        reportData: const ReportedErrorData(
          selectedText: _plainLine,
          errorDetails: 'טעות במילה',
        ),
        bookTitle: _sourceTitle,
        currentRef: 'פרק מקור א',
        bookDetails: const {},
        lineNumber: 2,
        contextText: _plainLine,
        libraryVersion: '',
      );
      expect(ordinary.subject, 'דיווח על טעות: $_sourceTitle');
    } finally {
      await service.closeHttpClient();
    }
    expect(tester.takeException(), isNull);
  });

  reportTest('unmounting during source lookup does not open or save a draft', (
    tester,
    harness,
  ) async {
    final reporting = ErrorReportHelper.showLinkSuggestionReportDialog(
      context: harness.context,
      captured: _capture(),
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

  reportTest('an obsolete id does not acquire a different structured source', (
    tester,
    harness,
  ) async {
    final captured = _capture(999);
    final dialog = await harness.open(captured);

    expect(dialog.draft!.target['source'], isNull);
    expect(dialog.correctionTemplate, isNull);
    expect(
      dialog.draft!.target['contextText'],
      contains(captured.sourceIdentity),
    );
    expect((jsonDecode(captured.sourceIdentity) as Map)['bookId'], 999);
  });

  for (final pageShape in [false, true]) {
    reportTest(
      'an old reader menu retains its source and selection: pageShape=$pageShape',
      (tester, harness) async {
        final reader = _TextBookBloc(_loadedState(_book(), pageShape));
        harness.readers.add(reader);
        final tab = TextBookTab(book: _book(), index: 0);
        harness.tabs.add(tab);
        await harness.mount(
          content: BlocProvider<TextBookBloc>.value(
            value: reader,
            child: pageShape
                ? SimpleTextViewer(
                    content: _lines,
                    fontSize: 18,
                    isMainText: true,
                    openBookCallback: (_) {},
                  )
                : CombinedView(
                    data: _lines,
                    openBookCallback: (_) {},
                    openLeftPaneTab: (_, {searchText}) {},
                    textSize: 18,
                    showCommentaryAsExpansionTiles: true,
                    tab: tab,
                  ),
          ),
        );
        await tester.pump();
        final selection = find.bySubtype<SelectableRegion>();
        tester.widget<SelectableRegion>(selection).onSelectionChanged!(
          const SelectedContent(plainText: _plainLine),
        );
        await tester.pump();
        final regionFinder = find.byType(AppContextMenuRegion).at(1);
        final region = tester.widget<AppContextMenuRegion>(regionFinder);
        final AppContextMenuEntry entry = region
            .menuBuilder(
              tester.element(regionFinder),
              tester.getCenter(regionFinder),
            )
            .singleWhere((entry) => entry.label == 'הצע קישור חדש');
        expect(entry.onTap, isNotNull);

        reader.emitForTest(_loadedState(_book(8), pageShape));
        await tester.pump();
        tester.widget<SelectableRegion>(selection).onSelectionChanged!(
          const SelectedContent(plainText: 'בחירה חדשה'),
        );
        await tester.pump();
        expect((reader.state as TextBookLoaded).book.id, 8);
        entry.onTap!();
        final dialog = await harness.observeMenuReport();

        expect(dialog.bookTitle, _sourceTitle);
        expect(dialog.selectedText, _plainLine);
        expect(dialog.currentLineNumber, 2);
        expect((dialog.draft!.target['source'] as Map)['bookId'], 7);
        expect(dialog.draft!.target['contextText'], contains('"bookId":7'));
        expect(
          dialog.draft!.target['contextText'],
          isNot(contains('בחירה חדשה')),
        );
        expect(dialog.purpose, BookReportPurpose.linkSuggestion);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final language in ['he', 'en']) {
    for (final theme in [
      (
        name: 'light',
        seed: AppSeedColors.defaultLight,
        brightness: Brightness.light,
      ),
      (
        name: 'dark',
        seed: AppSeedColors.defaultDark,
        brightness: Brightness.dark,
      ),
      (name: 'white', seed: AppSeedColors.white, brightness: Brightness.light),
    ]) {
      reportTest(
        'the suggestion form fits 360px at 1.3 scale: $language/${theme.name}',
        (tester, harness) async {
          tester.view.physicalSize = const Size(360, 800);
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = 1.3;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await tester.pump();
          final dialog = await harness.open(_capture());
          await tester.enterText(_details(), 'ספר היעד, סימן ג — הסבר ההצעה');
          await tester.pump();

          final form = find.byType(RegularReportTab);
          final bounds = tester.getRect(form);
          final buttons = _footerButtons();
          expect(buttons, findsNWidgets(4));
          for (var i = 0; i < 4; i++) {
            final button = buttons.at(i);
            final rect = tester.getRect(button);
            expect(rect.left, greaterThanOrEqualTo(bounds.left));
            expect(rect.right, lessThanOrEqualTo(bounds.right));
            expect(rect.top, greaterThanOrEqualTo(bounds.top));
            expect(rect.bottom, lessThanOrEqualTo(bounds.bottom));
            expect(button.hitTestable(), findsOneWidget);
          }
          expect(
            tester.widget<RtlTextField>(_details()).decoration!.labelText,
            language == 'he'
                ? 'יעד הקישור המוצע (חובה)'
                : 'Suggested link target (required)',
          );
          final quote = find.byKey(const ValueKey('report-location-quote'));
          final quoteText = find.descendant(
            of: quote,
            matching: find.byType(RichText),
          );
          expect(quoteText, findsOneWidget);
          final paragraph = tester.renderObject<RenderParagraph>(quoteText);
          final originalText = paragraph.text.toPlainText();
          final highlighted = _paintedQuoteSpans(paragraph.text)
              .where((span) => span.style.backgroundColor != null)
              .toList();
          expect(highlighted, hasLength(1));
          expect(highlighted.single.text, _plainLine);
          final selection = dialog.draft!.state.form;
          expect(selection['selectionStart'], 0);
          expect(selection['selectionEnd'], _plainLine.length);
          final style = highlighted.single.style;
          final foreground = style.foreground?.color ?? style.color!;
          final background = style.backgroundColor!;
          expect(
            _contrast(foreground, background),
            greaterThanOrEqualTo(4.5),
            reason:
                'The selected quotation must remain readable in ${theme.name}.',
          );

          final clearSelection = find.descendant(
            of: _action(language == 'he' ? 'נקה סימון' : 'Clear selection'),
            matching: find.byType(TextButton),
          );
          await tester.ensureVisible(clearSelection);
          await tester.pumpAndSettle();
          expect(clearSelection.hitTestable(), findsOneWidget);
          await tester.tap(clearSelection);
          await tester.pump();
          final cleared = tester.renderObject<RenderParagraph>(quoteText);
          expect(cleared.text.toPlainText(), originalText);
          expect(
            _paintedQuoteSpans(cleared.text)
                .where((span) => span.style.backgroundColor != null),
            isEmpty,
          );
          expect(dialog.draft!.state.form['selectionStart'], isNull);
          expect(dialog.draft!.state.form['selectionEnd'], isNull);
          expect(tester.takeException(), isNull);
        },
        language: language,
        seed: theme.seed,
        brightness: theme.brightness,
      );
    }
  }
  for (final language in ['he', 'en']) {
    reportTest(
      'visual evidence compares the ordinary and suggestion flows: $language',
      (tester, harness) async {
        tester.view.physicalSize = const Size(1100, 760);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pump();

        final ordinary = await harness.openOrdinary();
        expect(ordinary.purpose, BookReportPurpose.error);
        expect(ordinary.bookTitle, _sourceTitle);
        await _captureVisual(tester, 'link-proposal-$language-existing-report');
        await harness.dismissEmpty();

        final suggestion = await harness.open(_capture());
        expect(suggestion.purpose, BookReportPurpose.linkSuggestion);
        expect(suggestion.bookTitle, _sourceTitle);
        expect(
          suggestion.draft!.target['currentRef'],
          'פרק מקור א — פרק מקור ב',
        );
        expect(
          tester.widget<RtlTextField>(_details()).decoration!.labelText,
          language == 'he'
              ? 'יעד הקישור המוצע (חובה)'
              : 'Suggested link target (required)',
        );
        await _captureVisual(
          tester,
          'link-proposal-$language-proposed-link',
        );

        tester.view.physicalSize = const Size(360, 800);
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        await tester.pump();
        await tester.enterText(_details(), 'ספר היעד, סימן ג — הסבר ההצעה');
        await tester.pumpAndSettle();
        expect(_footerButtons(), findsNWidgets(4));
        for (final element in _footerButtons().evaluate()) {
          final button = find.byWidget(element.widget);
          expect(button.hitTestable(), findsOneWidget);
          final bounds = tester.getRect(button);
          expect(bounds.left, greaterThanOrEqualTo(0));
          expect(bounds.right, lessThanOrEqualTo(360));
        }
        await _captureVisual(
          tester,
          'link-proposal-$language-proposed-link-compact',
        );
        final email = find.byKey(const ValueKey('report-sender-email-field'));
        await tester.ensureVisible(email);
        await tester.pumpAndSettle();
        expect(email.hitTestable(), findsOneWidget);
        expect(
          tester.getRect(email).bottom,
          lessThanOrEqualTo(tester.getRect(_footerButtons().first).top),
        );
        await tester.tap(email);
        await tester.pump();
        final editable = tester.widget<EditableText>(
          find.descendant(of: email, matching: find.byType(EditableText)),
        );
        expect(editable.focusNode.hasFocus, isTrue);
        expect(editable.controller.text, 'reporter@example.com');
      },
      language: language,
      renderEvidence: true,
    );
  }
}

TextBookLoaded _loadedState(TextBook book, bool pageShape) => TextBookLoaded(
  book: book,
  showLeftPane: false,
  content: _lines,
  fontSize: 18,
  showSplitView: false,
  showPageShapeView: pageShape,
  activeCommentators: const [],
  commentatorGroups: const [],
  availableCommentators: const [],
  links: const [],
  visibleLinks: const [],
  linksByLine: const {},
  tableOfContents: const [],
  removeNikud: false,
  visibleIndices: const [0, 1, 2],
  selectedIndex: null,
  searchText: '',
);

class _TextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _TextBookBloc(super.initialState) {
    on<TextBookEvent>((event, emit) {});
  }

  void emitForTest(TextBookState value) => emit(value);

  @override
  final TextBookRepository repository = _TextBookRepository();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TextBookRepository implements TextBookRepository {
  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Iterable<({String text, TextStyle style})> _paintedQuoteSpans(
  InlineSpan span, [
  TextStyle inherited = const TextStyle(),
]) sync* {
  if (span is! TextSpan) return;
  final style = inherited.merge(span.style);
  if (span.text case final text? when text.isNotEmpty) {
    yield (text: text, style: style);
  }
  for (final child in span.children ?? <InlineSpan>[]) {
    yield* _paintedQuoteSpans(child, style);
  }
}

double _contrast(Color foreground, Color background) {
  final a = foreground.computeLuminance();
  final b = background.computeLuminance();
  return a > b ? (a + 0.05) / (b + 0.05) : (b + 0.05) / (a + 0.05);
}
