import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/personal_notes/services/personal_notes_service.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/personal_notes/view/personal_notes_screen.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_content_view.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_view_dialog.dart';
import 'package:otzaria/personal_notes/widgets/personal_notes_export_dialog.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/navigation/nav_side_panel.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';
import 'package:path/path.dart' as p;

import '../support/golden_fonts.dart';
import '../test_helpers/memory_cache_provider.dart';

class _LibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {}

class _Repository extends PersonalNotesRepository {
  final reconciledBooks = <String>[];
  String content = 'לפני מילה אחרי';

  @override
  Future<List<PersonalNote>> loadNotes(String bookId, {int? categoryId}) {
    reconciledBooks.add(bookId);
    return PersonalNotesService().loadNotes(
      bookId: bookId,
      bookContent: content,
    );
  }
}

PersonalNote _note(
  String id,
  String text, {
  String book = PersonalNote.generalBookId,
}) => PersonalNote(
  id: id,
  bookId: book,
  lineNumber: null,
  lastKnownLineNumber: null,
  status: PersonalNoteStatus.book,
  content: text,
  contentPlain: text,
  contentFormat: PersonalNoteContentFormat.plain,
  createdAt: DateTime.utc(2025),
  updatedAt: DateTime.utc(2026),
);

Future<void> _until(WidgetTester tester, bool Function() ready) async {
  final watch = Stopwatch()..start();
  while (!ready()) {
    if (watch.elapsed > const Duration(seconds: 15)) {
      fail('The requested notes state did not complete in 15 seconds');
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final database = PersonalNotesDatabase.instance;
  late Directory root;

  setUpAll(loadGoldenFonts);

  setUp(() async {
    await database.close();
    expect(
      AppPaths.debugProfileDataRootPath,
      startsWith(
        '${Directory.systemTemp.path}${Platform.pathSeparator}otzaria_test_data_',
      ),
      reason: 'Run this fixture under test/ with flutter_test_config.dart.',
    );
    await Settings.init(cacheProvider: MemoryCacheProvider());
    root = await Directory.systemTemp.createTemp('notes_search_manager_');
    AppPaths.debugOverrideDataRootPath(root.path);
    final databasesPath = p.join(root.path, 'databases');
    await Settings.setValue(
      SettingsRepository.keyDatabasesPath,
      databasesPath,
    );
    expect(await AppPaths.getDataRootPath(), root.path);
    expect(await AppPaths.getDatabasesPath(), databasesPath);
    expect(
      await AppPaths.resolveNotesDbPath('personal_notes.db'),
      p.join(databasesPath, 'personal_notes.db'),
    );
    await database.database;
  });

  tearDown(() async {
    await database.close();
    AppPaths.debugOverrideDataRootPath(null);
    await Settings.setValue(SettingsRepository.keyDatabasesPath, '');
    await root.delete(recursive: true);
  });

  Future<void> mount(
    WidgetTester tester,
    _Repository repository, {
    Size size = const Size(1400, 1000),
    ThemeData? theme,
    GlobalKey? boundaryKey,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final settingsRepository = SettingsRepository();
    final settings = SettingsBloc(repository: settingsRepository);
    final library = _LibraryBloc();
    whenListen(
      library,
      const Stream<LibraryState>.empty(),
      initialState: LibraryState(
        library: Library(categories: []),
        isLoading: false,
      ),
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      var closed = false;
      final close = database.close().whenComplete(() => closed = true);
      await _until(tester, () => closed);
      await close;
      await settings.close();
      await library.close();
    });
    await tester.pumpWidget(
      RepositoryProvider<SettingsRepository>.value(
        value: settingsRepository,
        child: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<LibraryBloc>.value(value: library),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: theme,
            locale: const Locale('he', 'IL'),
            supportedLocales: const [Locale('he', 'IL')],
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(1.3)),
              child: Directionality(
                textDirection: TextDirection.rtl,
                child: child!,
              ),
            ),
            home: RepaintBoundary(
              key: boundaryKey,
              child: Scaffold(
                body: PersonalNotesManagerScreen(repository: repository),
              ),
            ),
          ),
        ),
      ),
    );
    await _until(
      tester,
      () =>
          find.byType(OtzariaSearchField).evaluate().isNotEmpty &&
          find.byType(LinearProgressIndicator).evaluate().isEmpty,
    );
  }

  testWidgets(
    'manager searches pointed content using the shared normalization',
    (tester) async {
      await database.batchInsertNotes([
        _note('match', 'בֵּירוּר־הַסּוּגְיָה'),
        _note('other', 'עניין אחר'),
      ]);
      await mount(tester, _Repository());
      await tester.enterText(
        find.descendant(
          of: find.byType(OtzariaSearchField),
          matching: find.byType(TextField),
        ),
        'בירור הסוגיה',
      );
      await tester.pump(const Duration(milliseconds: 200));
      await _until(
        tester,
        () => find.byType(LinearProgressIndicator).evaluate().isEmpty,
      );
      expect(
        tester
            .widgetList<PersonalNoteContentView>(
              find.byType(PersonalNoteContentView),
            )
            .map((view) => view.note.id),
        ['match'],
      );
    },
  );

  testWidgets(
    'opening the manager queries notes without loading every source book',
    (tester) async {
      await database.batchInsertNotes([
        for (final book in ['ספר א', 'ספר ב', 'ספר ג'])
          _note(book, 'תוכן $book', book: book),
      ]);
      final repository = _Repository();
      await mount(tester, repository);
      expect(
        tester.widgetList<PersonalNoteContentView>(
          find.byType(PersonalNoteContentView),
        ),
        hasLength(3),
      );
      expect(repository.reconciledBooks, isEmpty);
    },
  );

  testWidgets(
    'export captures all notes even when the page and search show a subset',
    (tester) async {
      await database.batchInsertNotes([
        for (var i = 0; i < 75; i++)
          _note('note-$i', i == 74 ? 'סימן ייחודי' : 'הערה $i'),
        _note('book', 'הערת ספר', book: 'ספר א'),
        _note(
          'missing',
          'הערה חסרה',
          book: 'ספר א',
        ).copyWith(status: PersonalNoteStatus.missing),
      ]);
      await mount(tester, _Repository());
      await tester.enterText(
        find.descendant(
          of: find.byType(OtzariaSearchField),
          matching: find.byType(TextField),
        ),
        'סימן ייחודי',
      );
      await tester.pump(const Duration(milliseconds: 200));
      await _until(
        tester,
        () => find.byType(LinearProgressIndicator).evaluate().isEmpty,
      );
      expect(find.byType(PersonalNoteContentView), findsOneWidget);
      await tester.tap(find.byTooltip('גיבוי הערות'));
      await _until(
        tester,
        () => find.byType(PersonalNotesExportDialog).evaluate().isNotEmpty,
      );
      final dialog = tester.widget<PersonalNotesExportDialog>(
        find.byType(PersonalNotesExportDialog),
      );
      expect(dialog.allNotes, hasLength(77));
      expect(
        dialog.allNotes.map((note) => note.id),
        containsAll(['note-0', 'note-74', 'book', 'missing']),
      );
    },
  );

  testWidgets(
    'opening a stored result reconciles a moved anchor before showing it',
    (tester) async {
      final previousHitTestPolicy =
          WidgetController.hitTestWarningShouldBeFatal;
      WidgetController.hitTestWarningShouldBeFatal = true;
      addTearDown(() {
        WidgetController.hitTestWarningShouldBeFatal = previousHitTestPolicy;
      });
      final note = await PersonalNotesService().createNote(
        bookId: 'ספר א',
        bookContent: 'לפני מילה אחרי',
        lineNumber: 1,
        selectedText: 'מילה',
        content: 'הערה מעוגנת',
        contentPlain: 'הערה מעוגנת',
        contentFormat: PersonalNoteContentFormat.plain,
      );
      final repository = _Repository()
        ..content = 'הקדמה\nפתיחה\nלפני מילה אחרי';
      await mount(tester, repository);
      expect(repository.reconciledBooks, isEmpty);
      final cardContent = tester.widget<PersonalNoteContentView>(
        find.byType(PersonalNoteContentView),
      );
      expect(cardContent.note.lineNumber, 1);
      expect(find.byType(PersonalNoteViewDialog), findsNothing);
      await tester.tap(
        find
            .ancestor(
              of: find.byType(PersonalNoteContentView),
              matching: find.byType(InkWell),
            )
            .first,
      );
      await _until(
        tester,
        () => find.byType(PersonalNoteViewDialog).evaluate().isNotEmpty,
      );
      expect(find.byType(PersonalNoteViewDialog), findsOneWidget);
      expect(
        tester
            .widget<PersonalNoteViewDialog>(find.byType(PersonalNoteViewDialog))
            .note
            .lineNumber,
        3,
      );
      expect((await database.getNote(note.id))!.lineNumber, 3);
      expect(repository.reconciledBooks, ['ספר א']);
    },
  );

  testWidgets(
    'viewing a result preserves the loaded page and scroll position',
    (
      tester,
    ) async {
      await database.batchInsertNotes([
        for (var i = 0; i < 75; i++)
          _note('note-${i.toString().padLeft(3, '0')}', 'הערה $i'),
      ]);
      await mount(tester, _Repository());
      final list = find.byWidgetPredicate(
        (widget) => widget is ListView && widget.controller != null,
      );
      final controller = tester.widget<ListView>(list).controller!;
      controller.jumpTo(controller.position.maxScrollExtent);
      await tester.pump();
      await _until(
        tester,
        () => find.byType(LinearProgressIndicator).evaluate().isEmpty,
      );
      final lateNote = find.descendant(
        of: list,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is PersonalNoteContentView && widget.note.id == 'note-074',
        ),
      );
      await tester.scrollUntilVisible(
        lateNote,
        450,
        scrollable: find.descendant(
          of: list,
          matching: find.byType(Scrollable),
        ),
      );
      final card = find.ancestor(of: lateNote, matching: find.byType(InkWell));
      expect(card.hitTestable(), findsOneWidget);
      final offset = controller.offset;
      await tester.tap(card, warnIfMissed: true);
      final dialog = find.byType(PersonalNoteViewDialog);
      await _until(tester, () => dialog.evaluate().isNotEmpty);
      expect(tester.widget<PersonalNoteViewDialog>(dialog).note.id, 'note-074');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('סגור'));
      await tester.pump(const Duration(milliseconds: 300));
      await _until(
        tester,
        () =>
            dialog.evaluate().isEmpty &&
            find.byType(LinearProgressIndicator).evaluate().isEmpty,
      );
      expect(lateNote, findsOneWidget);
      expect(controller.offset, offset);
    },
  );

  for (final palette in ['light', 'dark', 'white']) {
    for (final width in [360.0, 1200.0]) {
      testWidgets('notes search visual $palette ${width.toInt()} RTL 1.3', (
        tester,
      ) async {
        final brightness = palette == 'dark'
            ? Brightness.dark
            : Brightness.light;
        final seed = palette == 'white'
            ? AppSeedColors.white
            : AppSeedColors.defaultLight;
        final theme = AppThemeData.light(
          AppThemeData.createColorScheme(seed, brightness),
          compactMenuMode: false,
          variant: palette == 'white'
              ? AppThemeVariant.white
              : AppThemeVariant.standard,
        );
        await database.batchInsertNotes([
          _note(
            'pointed',
            '${List.filled(70, 'דברי פתיחה').join(' ')} בֵּירוּר־הַסּוּגְיָה: כאן נמצא הקטע המבוקש בתוך ההערה האישית.',
          ),
          _note('other', 'הערה נוספת בנושא אחר'),
        ]);
        final boundaryKey = GlobalKey();
        await mount(
          tester,
          _Repository(),
          size: Size(width, 800),
          theme: theme,
          boundaryKey: boundaryKey,
        );
        if (width == 360) {
          await tester.tap(find.byType(NavPanelToggleButton));
          await tester.pumpAndSettle();
        }
        await tester.enterText(
          find.descendant(
            of: find.byType(OtzariaSearchField),
            matching: find.byType(TextField),
          ),
          'בירור הסוגיה',
        );
        await tester.pump(const Duration(milliseconds: 200));
        await _until(
          tester,
          () => find.byType(LinearProgressIndicator).evaluate().isEmpty,
        );
        await tester.pumpAndSettle();
        const before = bool.fromEnvironment('ISSUE2167_BEFORE');
        expect(
          find.byType(PersonalNoteContentView),
          before ? findsNothing : findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        if (!before) {
          final content = find.byType(PersonalNoteContentView);
          final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(of: content, matching: find.byType(RichText)),
          );
          const match = 'בֵּירוּר־הַסּוּגְיָה';
          final start = paragraph.text.toPlainText().indexOf(match);
          expect(start, greaterThanOrEqualTo(0));
          final visible = tester.getRect(
            // התצוגה המקדימה נחתכת בגובה שלוש שורות (#7982).
            find
                .ancestor(of: content, matching: find.byType(UnconstrainedBox))
                .first,
          );
          final boxes = paragraph.getBoxesForSelection(
            TextSelection(
              baseOffset: start,
              extentOffset: start + match.length,
            ),
          );
          expect(boxes, isNotEmpty);
          for (final box in boxes) {
            final bounds = box.toRect().shift(
              paragraph.localToGlobal(Offset.zero),
            );
            expect(bounds.top, greaterThanOrEqualTo(visible.top - 0.1));
            expect(
              bounds.bottom,
              lessThanOrEqualTo(visible.bottom + 0.1),
              reason:
                  'The whole matched phrase must be visible inside the card.',
            );
          }
        }

        const output = String.fromEnvironment('ISSUE2167_SCREENSHOTS');
        if (output.isNotEmpty) {
          final boundary =
              boundaryKey.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          await tester.runAsync(() async {
            final image = await boundary.toImage();
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            final file = File(
              '$output/${before ? 'before' : 'after'}-$palette-${width.toInt()}.png',
            );
            await file.parent.create(recursive: true);
            await file.writeAsBytes(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }
      }, variant: TargetPlatformVariant.only(goldenPlatform));
    }
  }
}
