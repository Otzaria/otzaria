import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:otzaria/settings/l10n/settings_text_scope.dart';
import 'package:otzaria/settings/l10n/settings_language.dart';
import 'package:flutter/rendering.dart'
    show SelectedContent, RenderRepaintBoundary;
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
import '../support/golden_fonts.dart';

const _phase = String.fromEnvironment('CAPTURE_PHASE', defaultValue: 'after');
const _formsOnly = bool.fromEnvironment(
  'CAPTURE_FORMS_ONLY',
  defaultValue: true,
);
final _captureBoundary = GlobalKey();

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
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<SettingsBloc>.value(value: settings),
          BlocProvider<PersonalNotesBloc>.value(value: notes),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: const Locale('he', 'IL'),
          supportedLocales: const [Locale('he', 'IL')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (context, child) => RepaintBoundary(
            key: _captureBoundary,
            child: SettingsTextScope(
              language: resolveSettingsLanguage(language),
              child: child!,
            ),
          ),
          navigatorKey: navigatorKey,
          theme: AppThemeData.light(
            AppThemeData.createColorScheme(seed, brightness),
            compactMenuMode: false,
            variant: AppThemeVariant.ofSeed(seed),
          ),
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
  setUpAll(() async {
    await loadGoldenFonts();
    for (final family in ['Roboto', 'Rubik']) {
      await (FontLoader(
        family,
      )..addFont(rootBundle.load('fonts/Rubik-VariableFont_wght.ttf'))).load();
    }
    await (FontLoader('FrankRuhlCLM')
          ..addFont(rootBundle.load('fonts/FrankRuehlCLM-Medium.ttf'))
          ..addFont(rootBundle.load('fonts/FrankRuehlCLM-Bold.ttf')))
        .load();
    await (FontLoader(
      'Tinos',
    )..addFont(rootBundle.load('fonts/Tinos-Regular.ttf'))).load();
  });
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
  }) {
    testWidgets(name, (tester) async {
      final harness = _Harness(
        tester,
        language: language,
        seed: seed,
        brightness: brightness,
      );
      try {
        await harness.mount();
        await body(tester, harness);
      } finally {
        await harness.close();
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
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
          await harness.open(_capture());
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
          expect(tester.takeException(), isNull);
        },
        language: language,
        seed: theme.seed,
        brightness: theme.brightness,
      );
    }
  }
  for (final pageShape in [false, true]) {
    for (final scenario in [
      (
        name: 'he-light-360',
        language: 'he',
        seed: AppSeedColors.defaultLight,
        brightness: Brightness.light,
        width: 360.0,
        scale: 1.3,
      ),
      (
        name: 'he-dark-360',
        language: 'he',
        seed: AppSeedColors.defaultDark,
        brightness: Brightness.dark,
        width: 360.0,
        scale: 1.3,
      ),
      (
        name: 'he-white-360',
        language: 'he',
        seed: AppSeedColors.white,
        brightness: Brightness.light,
        width: 360.0,
        scale: 1.3,
      ),
      (
        name: 'en-light-360',
        language: 'en',
        seed: AppSeedColors.defaultLight,
        brightness: Brightness.light,
        width: 360.0,
        scale: 1.3,
      ),
      (
        name: 'en-dark-360',
        language: 'en',
        seed: AppSeedColors.defaultDark,
        brightness: Brightness.dark,
        width: 360.0,
        scale: 1.3,
      ),
      (
        name: 'en-white-360',
        language: 'en',
        seed: AppSeedColors.white,
        brightness: Brightness.light,
        width: 360.0,
        scale: 1.3,
      ),
      (
        name: 'he-light-1000',
        language: 'he',
        seed: AppSeedColors.defaultLight,
        brightness: Brightness.light,
        width: 1000.0,
        scale: 1.0,
      ),
    ]) {
      reportTest(
        'capture6359 ${pageShape ? "page" : "combined"} ${scenario.name}',
        (tester, harness) async {
          tester.view.physicalSize = Size(scenario.width, 800);
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = scenario.scale;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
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
          await tester.pumpAndSettle();
          final region = find.byType(AppContextMenuRegion).at(1);
          final rect = tester.getRect(region);
          final point = Offset(rect.center.dx, rect.center.dy);
          await tester.tapAt(
            point,
            kind: ui.PointerDeviceKind.mouse,
            buttons: kSecondaryMouseButton,
          );
          await tester.pumpAndSettle();
          // App keeps the reader's context menu and base locale Hebrew; the report
          // dialog separately follows SettingsTextScope for translated form chrome.
          const label = 'הצע קישור חדש';
          final action = find.text(label);
          final ordinaryReport = find.text('דווח על טעות בספר');
          expect(ordinaryReport.hitTestable(), findsOneWidget);
          expect(action, _phase == 'before' ? findsNothing : findsOneWidget);
          expect(tester.takeException(), isNull);
          final name = '${pageShape ? "page" : "combined"}-${scenario.name}';
          if (!_formsOnly) await _captureImage(tester, '$_phase-menu-$name');
          if (_phase == 'before') {
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
            await tester.pumpAndSettle();
            return;
          }
          expect(action.hitTestable(), findsOneWidget);
          await tester.tap(action);
          final dialog = await harness.observeMenuReport();
          expect(dialog.purpose, BookReportPurpose.linkSuggestion);
          expect(dialog.bookTitle, _sourceTitle);
          expect((dialog.draft!.target['source'] as Map)['bookId'], 7);
          expect(
            Directionality.of(tester.element(find.byType(RegularReportTab))),
            scenario.language == 'he' ? TextDirection.rtl : TextDirection.ltr,
          );
          await tester.enterText(
            _details(),
            scenario.language == 'he'
                ? 'שולחן ערוך אורח חיים, סימן ג — קישור לדיון באותו נושא'
                : 'Shulchan Arukh, Orach Chayim 3 — a related discussion',
          );
          await tester.pumpAndSettle();
          final form = find.byType(RegularReportTab);
          final bounds = tester.getRect(form);
          final buttons = _footerButtons();
          expect(buttons, findsNWidgets(4));
          for (var i = 0; i < 4; i++) {
            final button = buttons.at(i);
            final buttonRect = tester.getRect(button);
            expect(buttonRect.left, greaterThanOrEqualTo(bounds.left));
            expect(buttonRect.right, lessThanOrEqualTo(bounds.right));
            expect(buttonRect.top, greaterThanOrEqualTo(bounds.top));
            expect(buttonRect.bottom, lessThanOrEqualTo(bounds.bottom));
            expect(button.hitTestable(), findsOneWidget);
          }
          expect(
            tester.widget<RtlTextField>(_details()).decoration!.labelText,
            scenario.language == 'he'
                ? 'יעד הקישור המוצע (חובה)'
                : 'Suggested link target (required)',
          );
          expect(tester.takeException(), isNull);
          await _captureImage(tester, 'after-form-$name');
          await harness.saveAndClose();
          expect(tester.takeException(), isNull);
        },
        language: scenario.language,
        seed: scenario.seed,
        brightness: scenario.brightness,
      );
    }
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

Future<void> _captureImage(WidgetTester tester, String name) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_captureBoundary),
  );
  await tester.runAsync(() async {
    final captured = await boundary.toImage(pixelRatio: 1);
    final data = await captured.toByteData(format: ui.ImageByteFormat.png);
    final directory = Directory(
      path.join(
        Platform.environment['REPORT_QA_OUTPUT_DIR'] ?? 'build/report-forms-qa',
        'pr-6359',
      ),
    );
    await directory.create(recursive: true);
    await File(path.join(directory.path, '$name.png')).writeAsBytes(
      data!.buffer.asUint8List(),
    );
    captured.dispose();
  });
}
