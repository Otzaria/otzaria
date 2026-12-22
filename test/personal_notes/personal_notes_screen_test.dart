import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:file_picker/file_picker.dart';
// ignore: depend_on_referenced_packages
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/core/windowing/dialog_owner.dart';
import 'package:otzaria/personal_notes/services/personal_notes_import_export_service.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/foundation.dart' hide Category;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/personal_notes/view/personal_notes_screen.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_content_view.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_link_dialog.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_date_helpers.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/widgets/layout/app_card.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';

import '../test_helpers/memory_cache_provider.dart';
import '../test_helpers/memory_personal_notes_search.dart';

final class _ImportFile extends PlatformFile {
  _ImportFile(this.path);
  @override
  final String path;
  @override
  String get name => 'notes.json';
  @override
  Uri get uri => Uri.file(path);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ImportPicker extends FilePickerPlatform with MockPlatformInterfaceMixin {
  _ImportPicker(this.path);
  final String path;
  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => _ImportFile(path);
}

class _ImportDialogObserver extends NavigatorObserver {
  late final Completer<void> opened;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is DialogRoute<NotesImportConflictStrategy>) {
      opened.complete();
    }
  }
}

class _ImportedNotesService extends PersonalNotesImportExportService {
  @override
  Future<NotesImportSummary> importFromFile({
    required String path,
    required NotesImportConflictStrategy strategy,
  }) async => const NotesImportSummary(
    inserted: 1,
    updated: 0,
    skipped: 0,
    duplicated: 0,
  );
}

class MockLibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {}

class FakePersonalNotesRepository extends PersonalNotesRepository {
  FakePersonalNotesRepository({
    required this.books,
    required this.notesByBookId,
  });

  final List<BookNotesInfo> books;
  final Map<String, List<PersonalNote>> notesByBookId;

  @override
  MemoryPersonalNotesSearch createSearch() => MemoryPersonalNotesSearch(
    () => notesByBookId.values.expand((notes) => notes),
  );

  @override
  Future<List<BookNotesInfo>> listBooksWithNotes() async => books;

  @override
  Future<List<PersonalNote>> loadNotes(
    String bookId, {
    int? categoryId,
  }) async {
    return notesByBookId[bookId] ?? const [];
  }
}

class DelayedTocProvider implements LibraryProvider {
  final secondBookToc = Completer<List<TocEntry>?>();
  final calls = <String>[];

  @override
  Future<List<TocEntry>?> getBookToc(
    String title,
    int categoryId,
    String fileType, {
    BookSource preferSource = BookSource.official,
  }) async {
    calls.add(title);
    if (title == 'ספר א') {
      return [TocEntry(text: 'פרק ייחודי של ספר א', index: 0, level: 2)];
    }
    return secondBookToc.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class DelayedPersonalNotesRepository extends PersonalNotesRepository {
  DelayedPersonalNotesRepository({required this.books});

  final List<BookNotesInfo> books;
  final Map<String, Completer<List<PersonalNote>>> requests = {};

  @override
  DelayedMemoryPersonalNotesSearch createSearch() =>
      DelayedMemoryPersonalNotesSearch(
        listBooks: listBooksWithNotes,
        loadBook: (bookId) => loadNotes(bookId),
      );

  @override
  Future<List<BookNotesInfo>> listBooksWithNotes() async => books;

  @override
  Future<List<PersonalNote>> loadNotes(
    String bookId, {
    int? categoryId,
  }) {
    return requests.putIfAbsent(bookId, Completer.new).future;
  }
}

class RefreshingDelayedPersonalNotesRepository extends PersonalNotesRepository {
  RefreshingDelayedPersonalNotesRepository({required this.bookLists});

  final List<List<BookNotesInfo>> bookLists;
  final Map<String, List<Completer<List<PersonalNote>>>> requests = {};
  int _listCall = 0;

  @override
  DelayedMemoryPersonalNotesSearch createSearch() =>
      DelayedMemoryPersonalNotesSearch(
        listBooks: listBooksWithNotes,
        loadBook: (bookId) => loadNotes(bookId),
      );

  @override
  Future<List<BookNotesInfo>> listBooksWithNotes() async {
    final index = _listCall < bookLists.length
        ? _listCall
        : bookLists.length - 1;
    _listCall++;
    return bookLists[index];
  }

  @override
  Future<List<PersonalNote>> loadNotes(
    String bookId, {
    int? categoryId,
  }) {
    final request = Completer<List<PersonalNote>>();
    requests.putIfAbsent(bookId, () => []).add(request);
    return request.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  /// מסך ההערות על מסד זמני: בוחר את [path] בייבוא ומאשר "מזג".
  Future<void> importThroughScreen(
    WidgetTester tester, {
    required LibraryState libraryState,
    required PersonalNotesImportExportService service,
    required Future<void> Function(Directory root) prepare,
  }) async {
    final database = PersonalNotesDatabase.instance;
    late Directory root;
    await tester.runAsync(() async {
      await database.close();
      root = await Directory.systemTemp.createTemp('notes_import_');
      // מסד נפרד לכל בדיקה: בלי התיקייה המסד נפתח ליד נתיב הספרייה המשותף.
      await Directory('${root.path}/databases').create();
      AppPaths.debugOverrideDataRootPath(root.path);
      await prepare(root);
    });
    final path = '${root.path}${Platform.pathSeparator}notes.json';
    final importDialog = _ImportDialogObserver();
    final previousPicker = FilePickerPlatform.instance;
    final previousOwner = DialogOwner.hwnd();
    FilePickerPlatform.instance = _ImportPicker(path);
    DialogOwner.mainWindowHwnd = 7;
    if (Platform.isMacOS) {
      const channel = MethodChannel('miguelruivo.flutter.plugins.filepicker');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect((call.arguments as Map)['viewId'], tester.view.viewId);
        return [
          {'path': path},
        ];
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }
    addTearDown(() async {
      FilePickerPlatform.instance = previousPicker;
      DialogOwner.mainWindowHwnd = previousOwner;
      await database.close();
      AppPaths.debugOverrideDataRootPath(null);
      await root.delete(recursive: true);
    });
    final repository = FakePersonalNotesRepository(
      books: [],
      notesByBookId: {},
    );
    final notesBloc = PersonalNotesBloc(repository: repository);
    final settingsBloc = SettingsBloc(repository: SettingsRepository());
    final libraryBloc = MockLibraryBloc();
    addTearDown(notesBloc.close);
    addTearDown(settingsBloc.close);
    addTearDown(libraryBloc.close);
    whenListen(
      libraryBloc,
      const Stream<LibraryState>.empty(),
      initialState: libraryState,
    );
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          RepositoryProvider<SettingsRepository>.value(
            value: SettingsRepository(),
          ),
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
          BlocProvider<LibraryBloc>.value(value: libraryBloc),
          BlocProvider<PersonalNotesBloc>.value(value: notesBloc),
        ],
        child: MaterialApp(
          navigatorKey: navigatorKey,
          navigatorObservers: [importDialog],
          home: Scaffold(
            body: PersonalNotesManagerScreen(
              repository: repository,
              importExportService: service,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    // הבורר והעד לפתיחת הדיאלוג צריכים להשלים באזור האסינכרוני האמיתי.
    expect(
      await tester.runAsync(() async {
        importDialog.opened = Completer<void>();
        await tester.tap(find.byTooltip('ייבוא הערות'));
        await importDialog.opened.future.timeout(const Duration(seconds: 10));
        return true;
      }),
      isTrue,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('מזג'));
    await tester.pump();
    // קריאת הקובץ היא IO אמיתי: כל שלב שלו ממתין לתור האירועים האמיתי.
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(Durations.short1));
      await tester.pump(const Duration(milliseconds: 30));
    }
  }

  Future<void> closeScreen(WidgetTester tester) async {
    UiSnack.hide();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  }

  PersonalNote plainNote(String id, String bookId) => PersonalNote(
    id: id,
    bookId: bookId,
    lineNumber: 1,
    displayTitle: 'שורה',
    lastKnownLineNumber: null,
    status: PersonalNoteStatus.located,
    content: 'הערה',
    contentPlain: 'הערה',
    contentFormat: PersonalNoteContentFormat.plain,
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
  );

  for (final readiness in ['loading', 'error', 'ready']) {
    testWidgets('import waits for a complete catalog: $readiness', (
      tester,
    ) async {
      final database = PersonalNotesDatabase.instance;
      await importThroughScreen(
        tester,
        libraryState: LibraryState(
          library: Library(categories: [])
            ..books.add(TextBook(title: 'יומן', source: BookSource.user)),
          isLoading: readiness == 'loading',
          error: readiness == 'error' ? 'טעינת הקטלוג נכשלה' : null,
        ),
        service: _ImportedNotesService(),
        prepare: (_) => database.insertNote(plainNote('legacy', 'יומן')),
      );

      final target = readiness == 'ready' ? 'יומן|user' : 'יומן';
      expect((await database.loadNotes(target)).map((note) => note.id), [
        'legacy',
      ]);
      expect(await database.userBookKeysPending(), readiness != 'ready');
      await closeScreen(tester);
    });
  }

  // קובץ גיבוי מקבץ את ההערות לפי ספר, וב-1.0 בלי שדות העיגון. ייצוא 1.0
  // שייך למערכת ההערות הקודמת ונדחה.
  for (final (kind, version) in [
    ('גיבוי', '1.0'),
    ('גיבוי', '2.0'),
    ('ייצוא', '1.0'),
  ]) {
    testWidgets('ייבוא הערות מקובץ $kind בגרסה $version (issue #4142)', (
      tester,
    ) async {
      final database = PersonalNotesDatabase.instance;
      final supported = kind == 'גיבוי';
      await importThroughScreen(
        tester,
        libraryState: LibraryState(
          library: Library(categories: [])..books.add(TextBook(title: 'יומן')),
        ),
        service: PersonalNotesImportExportService(),
        prepare: (root) async {
          await database.database; // פתיחת המסד היא IO אמיתי.
          final json = plainNote('backup', 'יומן').toJson()
            ..removeWhere(
              (key, _) => version == '1.0' && key.startsWith('anchor'),
            );
          await File(
            '${root.path}${Platform.pathSeparator}notes.json',
          ).writeAsString(
            jsonEncode({
              'version': version,
              if (supported) 'includes': {'notes': true},
              'notes': [
                {
                  'bookId': 'יומן',
                  'notes': [json],
                },
              ],
            }),
          );
        },
      );

      expect(
        (await database.loadNotes('יומן')).map((note) => note.id),
        supported ? ['backup'] : isEmpty,
      );
      expect(
        find.textContaining(supported ? 'נוספו 1' : 'גרסת ייצוא לא נתמכת'),
        findsOneWidget,
      );
      await closeScreen(tester);
    });
  }

  testWidgets('טוען הערות כבר בכניסה הראשונה למסך', (tester) async {
    final note = PersonalNote(
      id: 'note-1',
      bookId: 'ספר בדיקה',
      lineNumber: 12,
      displayTitle: 'כותרת הערה',
      lastKnownLineNumber: null,
      status: PersonalNoteStatus.located,
      content: 'תוכן הערה ראשונית',
      contentPlain: 'תוכן הערה ראשונית',
      contentFormat: PersonalNoteContentFormat.plain,
      createdAt: DateTime(2025, 1, 1),
      updatedAt: DateTime(2025, 1, 2),
    );
    final repository = FakePersonalNotesRepository(
      books: [
        BookNotesInfo(
          bookId: 'ספר בדיקה',
          noteCount: 1,
          lastUpdated: DateTime(2025, 1, 2),
        ),
      ],
      notesByBookId: {
        'ספר בדיקה': [note],
      },
    );
    final personalNotesBloc = PersonalNotesBloc(repository: repository);
    final settingsBloc = SettingsBloc(repository: SettingsRepository());
    final libraryBloc = MockLibraryBloc();
    final libraryState = LibraryState(
      library: Library(categories: []),
      isLoading: false,
      currentCategory: null,
    );

    whenListen(
      libraryBloc,
      const Stream<LibraryState>.empty(),
      initialState: libraryState,
    );

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
          BlocProvider<LibraryBloc>.value(value: libraryBloc),
          BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
        ],
        child: MaterialApp(
          navigatorKey: navigatorKey,
          home: Scaffold(
            body: PersonalNotesManagerScreen(repository: repository),
          ),
        ),
      ),
    );

    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('ספר בדיקה'), findsOneWidget);
    expect(find.text('כותרת הערה'), findsOneWidget);
    expect(find.text('תוכן הערה ראשונית'), findsOneWidget);
  });

  testWidgets('טוען שני ספרים בסדר ומציג כל הערה תחת ספרה', (tester) async {
    PersonalNote note(String id, String bookId, String content) => PersonalNote(
      id: id,
      bookId: bookId,
      lineNumber: 1,
      displayTitle: 'כותרת $bookId',
      lastKnownLineNumber: null,
      status: PersonalNoteStatus.located,
      content: content,
      contentPlain: content,
      contentFormat: PersonalNoteContentFormat.plain,
      createdAt: DateTime(2025, 1, 1),
      updatedAt: DateTime(2025, 1, 2),
    );

    final repository = DelayedPersonalNotesRepository(
      books: [
        BookNotesInfo(
          bookId: 'ספר א',
          noteCount: 1,
          lastUpdated: DateTime(2025, 1, 2),
        ),
        BookNotesInfo(
          bookId: 'ספר ב',
          noteCount: 1,
          lastUpdated: DateTime(2025, 1, 2),
        ),
      ],
    );
    final personalNotesBloc = PersonalNotesBloc(repository: repository);
    final settingsBloc = SettingsBloc(repository: SettingsRepository());
    final libraryBloc = MockLibraryBloc();
    final libraryState = LibraryState(
      library: Library(categories: []),
      isLoading: false,
      currentCategory: null,
    );

    whenListen(
      libraryBloc,
      const Stream<LibraryState>.empty(),
      initialState: libraryState,
    );
    addTearDown(personalNotesBloc.close);
    addTearDown(settingsBloc.close);

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
          BlocProvider<LibraryBloc>.value(value: libraryBloc),
          BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
        ],
        child: MaterialApp(
          navigatorKey: navigatorKey,
          home: Scaffold(
            body: PersonalNotesManagerScreen(repository: repository),
          ),
        ),
      ),
    );

    await tester.pump();
    await tester.pump();
    expect(repository.requests.keys, contains('ספר א'));
    expect(repository.requests.keys, isNot(contains('ספר ב')));

    repository.requests['ספר א']!.complete([
      note('note-a', 'ספר א', 'תוכן א ייחודי'),
    ]);
    for (var i = 0; i < 10 && repository.requests['ספר ב'] == null; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
    expect(repository.requests.keys, contains('ספר ב'));

    repository.requests['ספר ב']!.complete([
      note('note-b', 'ספר ב', 'תוכן ב ייחודי'),
    ]);
    await tester.pumpAndSettle();

    expect(find.text('תוכן א ייחודי'), findsOneWidget);
    expect(find.text('תוכן ב ייחודי'), findsOneWidget);

    final firstBook = tester.getTopLeft(find.text('ספר א')).dy;
    final firstNote = tester.getTopLeft(find.text('תוכן א ייחודי')).dy;
    final secondBook = tester.getTopLeft(find.text('ספר ב')).dy;
    final secondNote = tester.getTopLeft(find.text('תוכן ב ייחודי')).dy;
    expect(firstBook, lessThan(firstNote));
    expect(firstNote, lessThan(secondBook));
    expect(secondBook, lessThan(secondNote));
  });

  testWidgets('קישור להערה מתוך עריכה במסך הכלי מציג הערות מכל הספרים', (
    tester,
  ) async {
    PersonalNote note(String id, String bookId, String content) => PersonalNote(
      id: id,
      bookId: bookId,
      lineNumber: 1,
      displayTitle: 'כותרת $bookId',
      lastKnownLineNumber: null,
      status: PersonalNoteStatus.located,
      content: content,
      contentPlain: content,
      contentFormat: PersonalNoteContentFormat.plain,
      createdAt: DateTime(2025, 1, 1),
      updatedAt: DateTime(2025, 1, 2),
    );

    final repository = DelayedPersonalNotesRepository(
      books: [
        BookNotesInfo(
          bookId: 'ספר א',
          noteCount: 1,
          lastUpdated: DateTime(2025, 1, 2),
        ),
        BookNotesInfo(
          bookId: 'ספר ב',
          noteCount: 1,
          lastUpdated: DateTime(2025, 1, 2),
        ),
      ],
    );
    final personalNotesBloc = PersonalNotesBloc(repository: repository);
    final settingsBloc = SettingsBloc(repository: SettingsRepository());
    final libraryBloc = MockLibraryBloc();
    whenListen(
      libraryBloc,
      const Stream<LibraryState>.empty(),
      initialState: LibraryState(
        library: Library(categories: []),
        isLoading: false,
        currentCategory: null,
      ),
    );
    addTearDown(personalNotesBloc.close);
    addTearDown(settingsBloc.close);

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
          BlocProvider<LibraryBloc>.value(value: libraryBloc),
          BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
        ],
        child: MaterialApp(
          navigatorKey: navigatorKey,
          home: Scaffold(
            body: PersonalNotesManagerScreen(repository: repository),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    repository.requests['ספר א']!.complete([note('a', 'ספר א', 'תוכן א')]);
    for (var i = 0; i < 10 && repository.requests['ספר ב'] == null; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
    repository.requests['ספר ב']!.complete([note('b', 'ספר ב', 'תוכן ב')]);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('עריכה').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('הוסף קישור'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('קישור להערה'));
    await tester.pumpAndSettle();

    final linkDialog = find.byType(PersonalNoteLinkDialog);
    for (final content in ['תוכן א', 'תוכן ב']) {
      expect(
        find.descendant(of: linkDialog, matching: find.text(content)),
        findsOneWidget,
        reason: content,
      );
    }

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('רענון מציג תוצאות חדשות ומתעלם מתשובה ישנה שנתקעה', (
    tester,
  ) async {
    BookNotesInfo book(String id) => BookNotesInfo(
      bookId: id,
      noteCount: 0,
      lastUpdated: DateTime(2025, 1, 2),
    );

    final repository = RefreshingDelayedPersonalNotesRepository(
      bookLists: [
        [book('ספר א'), book('ספר ב')],
        [book('ספר ג')],
      ],
    );
    PersonalNote note(String bookId, String content) => PersonalNote(
      id: 'note-$bookId',
      bookId: bookId,
      lineNumber: 1,
      lastKnownLineNumber: null,
      status: PersonalNoteStatus.located,
      content: content,
      contentPlain: content,
      contentFormat: PersonalNoteContentFormat.plain,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
    final personalNotesBloc = PersonalNotesBloc(
      repository: repository,
    );
    final settingsBloc = SettingsBloc(repository: SettingsRepository());
    final libraryBloc = MockLibraryBloc();
    whenListen(
      libraryBloc,
      const Stream<LibraryState>.empty(),
      initialState: LibraryState(
        library: Library(categories: []),
        isLoading: false,
        currentCategory: null,
      ),
    );
    addTearDown(personalNotesBloc.close);
    addTearDown(settingsBloc.close);
    addTearDown(() {
      for (final requests in repository.requests.values) {
        for (final request in requests) {
          if (!request.isCompleted) request.complete(const []);
        }
      }
    });

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
          BlocProvider<LibraryBloc>.value(value: libraryBloc),
          BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
        ],
        child: MaterialApp(
          navigatorKey: navigatorKey,
          home: Scaffold(
            body: PersonalNotesManagerScreen(repository: repository),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(repository.requests['ספר א'], hasLength(1));

    await tester.tap(find.byTooltip('רענן'));
    await tester.pump();
    await tester.pump();
    for (var i = 0; i < 10 && repository.requests['ספר ג'] == null; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }

    expect(repository.requests['ספר ב'], isNull);
    expect(repository.requests['ספר ג'], hasLength(1));
    repository.requests['ספר ג']!.single.complete([
      note('ספר ג', 'תוכן מרענון חדש'),
    ]);
    await tester.pumpAndSettle();
    expect(find.text('תוכן מרענון חדש'), findsOneWidget);
    repository.requests['ספר א']!.single.complete([
      note('ספר א', 'תוכן מתשובה ישנה'),
    ]);
    await tester.pumpAndSettle();
    expect(find.text('תוכן מרענון חדש'), findsOneWidget);
    expect(find.text('תוכן מתשובה ישנה'), findsNothing);
    expect(repository.requests['ספר ב'], isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dispose מתעלם מהשלמת טעינה שהמתינה בזמן סגירת המסך', (
    tester,
  ) async {
    final repository = DelayedPersonalNotesRepository(
      books: [
        BookNotesInfo(
          bookId: 'ספר תקוע',
          noteCount: 0,
          lastUpdated: DateTime(2025, 1, 2),
        ),
      ],
    );
    final personalNotesBloc = PersonalNotesBloc(
      repository: repository,
    );
    final settingsBloc = SettingsBloc(repository: SettingsRepository());
    final libraryBloc = MockLibraryBloc();
    whenListen(
      libraryBloc,
      const Stream<LibraryState>.empty(),
      initialState: LibraryState(
        library: Library(categories: []),
        isLoading: false,
        currentCategory: null,
      ),
    );
    addTearDown(personalNotesBloc.close);
    addTearDown(settingsBloc.close);
    addTearDown(() {
      final request = repository.requests['ספר תקוע'];
      if (request != null && !request.isCompleted) request.complete(const []);
    });

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
          BlocProvider<LibraryBloc>.value(value: libraryBloc),
          BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
        ],
        child: MaterialApp(
          navigatorKey: navigatorKey,
          home: Scaffold(
            body: PersonalNotesManagerScreen(repository: repository),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(repository.requests['ספר תקוע'], isNotNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    repository.requests['ספר תקוע']!.complete(const []);
    await tester.pump();
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(repository.requests.keys, ['ספר תקוע']);
  });

  Future<void> pumpScreenWithManyNotes(
    WidgetTester tester, {
    int books = 1,
    required int count,
    Stream<LibraryState> libraryStates = const Stream.empty(),
    String Function(int i)? contentFor,
  }) async {
    String bookIdAt(int b) => books == 1 ? 'ספר עמוס' : 'ספר עמוס $b';
    final notesByBookId = {
      for (var b = 0; b < books; b++)
        bookIdAt(b): [
          for (var i = 0; i < count; i++)
            PersonalNote(
              id: 'note-$b-$i',
              bookId: bookIdAt(b),
              lineNumber: i,
              displayTitle: 'כותרת $i',
              lastKnownLineNumber: null,
              status: PersonalNoteStatus.located,
              content: jsonEncode([
                {'insert': '${contentFor?.call(i) ?? 'תוכן הערה מספר $i'}\n'},
              ]),
              contentPlain: contentFor?.call(i) ?? 'תוכן הערה מספר $i',
              contentFormat: PersonalNoteContentFormat.quillDelta,
              createdAt: DateTime(2025, 1, 1),
              updatedAt: DateTime(2025, 1, 2),
            ),
        ],
    };
    final repository = FakePersonalNotesRepository(
      books: [
        for (var b = 0; b < books; b++)
          BookNotesInfo(
            bookId: bookIdAt(b),
            noteCount: count,
            lastUpdated: DateTime(2025, 1, 2),
          ),
      ],
      notesByBookId: notesByBookId,
    );
    final personalNotesBloc = PersonalNotesBloc(repository: repository);
    final settingsBloc = SettingsBloc(repository: SettingsRepository());
    final libraryBloc = MockLibraryBloc();
    whenListen(
      libraryBloc,
      libraryStates,
      initialState: LibraryState(
        library: Library(categories: []),
        isLoading: false,
        currentCategory: null,
      ),
    );
    addTearDown(personalNotesBloc.close);
    addTearDown(settingsBloc.close);

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
          BlocProvider<LibraryBloc>.value(value: libraryBloc),
          BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
        ],
        child: MaterialApp(
          navigatorKey: navigatorKey,
          home: Scaffold(
            body: PersonalNotesManagerScreen(repository: repository),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('עץ ההערות: ספר מוביל, תיקייה, שאר הספרים, ובלי כפילות (#6232)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Category category(String title, {List<Category> subs = const []}) =>
        Category(
          title: title,
          description: '',
          shortDescription: '',
          order: 1,
          subCategories: [...subs],
          books: [],
          parent: null,
        );
    final commentaries = category('מפרשים');
    final shelf = category('מחשבה', subs: [commentaries]);
    commentaries
      ..parent = shelf
      ..books.add(TextBook(title: 'מרפא לנפש', category: commentaries));
    shelf.books.addAll([
      TextBook(title: 'ספר אחר', category: shelf),
      TextBook(title: 'חובות הלבבות', category: shelf, leadsShelf: true),
      // תאום PDF שאינו מוביל: באותו מפתח, ולכן לא מוצג שוב אחרי התיקייה.
      PdfBook(title: 'חובות הלבבות', category: shelf, path: 'x.pdf'),
    ]);
    final library = Library(categories: [shelf]);
    shelf.parent = library;

    PersonalNote note(String bookId) => PersonalNote(
      id: 'note-$bookId',
      bookId: bookId,
      lineNumber: 1,
      displayTitle: 'כותרת',
      lastKnownLineNumber: null,
      status: PersonalNoteStatus.located,
      content: 'תוכן',
      contentPlain: 'תוכן',
      contentFormat: PersonalNoteContentFormat.plain,
      createdAt: DateTime(2025, 1, 1),
      updatedAt: DateTime(2025, 1, 2),
    );
    const titles = ['חובות הלבבות', 'מרפא לנפש', 'ספר אחר'];
    final repository = FakePersonalNotesRepository(
      books: [
        for (final title in titles)
          BookNotesInfo(
            bookId: title,
            noteCount: 1,
            lastUpdated: DateTime(2025, 1, 2),
          ),
      ],
      notesByBookId: {
        for (final title in titles) title: [note(title)],
      },
    );
    final personalNotesBloc = PersonalNotesBloc(repository: repository);
    final settingsBloc = SettingsBloc(repository: SettingsRepository());
    final libraryBloc = MockLibraryBloc();
    whenListen(
      libraryBloc,
      const Stream<LibraryState>.empty(),
      initialState: LibraryState(
        library: library,
        isLoading: false,
        currentCategory: null,
      ),
    );
    addTearDown(personalNotesBloc.close);
    addTearDown(settingsBloc.close);
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
          BlocProvider<LibraryBloc>.value(value: libraryBloc),
          BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: PersonalNotesManagerScreen(repository: repository),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final rows = [
      for (final tile in tester.widgetList<NavTreeTile>(
        find.byType(NavTreeTile),
      ))
        tile.title,
    ];
    expect(
      rows.where({'מחשבה', 'חובות הלבבות', 'מפרשים', 'ספר אחר'}.contains),
      ['מחשבה', 'חובות הלבבות', 'מפרשים', 'ספר אחר'],
    );
  });

  testWidgets('ספר עם מאות הערות בונה רק את הכרטיסים שבתצוגה', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await pumpScreenWithManyNotes(tester, count: 300);

    final built = find
        .byType(
          PersonalNoteContentView,
          skipOffstage: false,
        )
        .evaluate()
        .length;
    expect(built, greaterThan(0));
    expect(built, lessThan(60));
  });

  testWidgets('מאות ספרים עם הערה אחת בונים רק את הקבוצות שבתצוגה', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await pumpScreenWithManyNotes(tester, books: 300, count: 1);

    int builtCount(Finder finder) => finder.evaluate().length;
    final headers = builtCount(
      find.byIcon(
        FluentIcons.text_align_right_24_regular,
        skipOffstage: false,
      ),
    );
    final tocBuilders = builtCount(
      find.byWidgetPredicate(
        (w) => w is FutureBuilder,
        skipOffstage: false,
      ),
    );
    final cards = builtCount(
      find.byType(PersonalNoteContentView, skipOffstage: false),
    );
    expect(headers, inInclusiveRange(1, 20));
    expect(tocBuilders, inInclusiveRange(1, 20));
    expect(cards, inInclusiveRange(1, 20));
  });

  testWidgets(
    'סינון ופריסה מחדש אינם מציגים מיקום מספר אחר בזמן טעינת תוכן העניינים',
    (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final provider = DelayedTocProvider();
      final books = [
        TextBook(title: 'ספר א', categoryId: 1),
        TextBook(title: 'ספר ב', categoryId: 2),
      ];
      LibraryProviderManager.instance.seedMappingsForTesting(
        mapping: {
          for (final book in books) BookCompositeKey.fromBook(book)!: provider,
        },
        providers: [provider],
      );
      addTearDown(LibraryProviderManager.instance.resetForTesting);
      addTearDown(() {
        if (!provider.secondBookToc.isCompleted) {
          provider.secondBookToc.complete([]);
        }
      });

      PersonalNote note(String bookId, int index, String content) =>
          PersonalNote(
            id: '$bookId-$index',
            bookId: bookId,
            lineNumber: index + 1,
            displayTitle: 'כותרת $bookId $index',
            lastKnownLineNumber: null,
            status: PersonalNoteStatus.located,
            content: content,
            contentPlain: content,
            contentFormat: PersonalNoteContentFormat.plain,
            createdAt: DateTime(2025, 1, 1),
            updatedAt: DateTime(2025, 1, 2),
          );
      final repository = FakePersonalNotesRepository(
        books: [
          BookNotesInfo(
            bookId: 'ספר א',
            noteCount: 40,
            lastUpdated: DateTime(2025),
          ),
          BookNotesInfo(
            bookId: 'ספר ב',
            noteCount: 1,
            lastUpdated: DateTime(2025),
          ),
        ],
        notesByBookId: {
          'ספר א': [
            for (var i = 0; i < 40; i++)
              note('ספר א', i, i == 0 ? 'מחט' : 'תוכן אחר'),
          ],
          'ספר ב': [note('ספר ב', 0, 'מחט')],
        },
      );
      final personalNotesBloc = PersonalNotesBloc(repository: repository);
      final settingsBloc = SettingsBloc(repository: SettingsRepository());
      final libraryBloc = MockLibraryBloc();
      whenListen(
        libraryBloc,
        const Stream<LibraryState>.empty(),
        initialState: LibraryState(
          library: Library(categories: [])..books.addAll(books),
          isLoading: false,
          currentCategory: null,
        ),
      );
      addTearDown(personalNotesBloc.close);
      addTearDown(settingsBloc.close);
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<LibraryBloc>.value(value: libraryBloc),
          ],
          child: MaterialApp(
            home: Directionality(
              textDirection: TextDirection.rtl,
              child: Scaffold(
                body: PersonalNotesManagerScreen(repository: repository),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(provider.calls, ['ספר א']);

      await tester.enterText(find.byType(EditableText).first, 'מחט');
      await tester.pumpAndSettle();
      expect(provider.calls, ['ספר א', 'ספר ב']);
      final secondTitle = find.text('כותרת ספר ב 0');
      final secondCard = find
          .ancestor(of: secondTitle, matching: find.byType(Column))
          .first;
      void expectNoForeignLocation() {
        expect(secondTitle, findsOneWidget);
        expect(
          find.descendant(
            of: secondCard,
            matching: find.text('פרק ייחודי של ספר א'),
          ),
          findsNothing,
        );
      }

      expectNoForeignLocation();
      tester.view.physicalSize = const Size(700, 800);
      await tester.pumpAndSettle();
      expectNoForeignLocation();

      provider.secondBookToc.complete([
        TocEntry(text: 'פרק ייחודי של ספר ב', index: 0, level: 2),
      ]);
      await tester.pumpAndSettle();
      expectNoForeignLocation();
      expect(
        find.descendant(
          of: secondCard,
          matching: find.text('פרק ייחודי של ספר ב'),
        ),
        findsOneWidget,
      );
      expect(provider.calls, ['ספר א', 'ספר ב']);
    },
  );

  testWidgets('הקלדה בחיפוש מסננת את ההערות בלי לבנות מחדש את העץ', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await pumpScreenWithManyNotes(tester, books: 3, count: 2);
    final cards = find.byType(PersonalNoteContentView, skipOffstage: false);
    final tree = tester.widget(find.byType(NavTreeHeader));
    expect(cards, findsNWidgets(6));

    final field = find.byType(EditableText).first;
    await tester.enterText(field, 'מספר 1');
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump();
    expect(cards, findsNWidgets(3));
    expect(identical(tester.widget(find.byType(NavTreeHeader)), tree), isTrue);

    await tester.enterText(field, 'אין כזה');
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump();
    expect(cards, findsNothing);
    expect(find.text('אין הערות להצגה'), findsOneWidget);

    await tester.enterText(field, '');
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump();
    expect(cards, findsNWidgets(6));
  });

  testWidgets('איתור ועיון במסך הספרייה אינם בונים מחדש את עץ ההערות', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final libraryStates = StreamController<LibraryState>.broadcast();
    addTearDown(libraryStates.close);

    await pumpScreenWithManyNotes(
      tester,
      count: 2,
      libraryStates: libraryStates.stream,
    );
    final initial = tester
        .element(find.byType(PersonalNotesManagerScreen))
        .read<LibraryBloc>()
        .state;
    final tree = tester.widget(find.byType(NavTreeHeader));
    Future<void> emit(LibraryState state) async {
      libraryStates.add(state);
      await tester.pump();
      await tester.pump();
    }

    final book = TextBook(title: 'בראשית');
    var state = initial;
    for (final query in ['בר', 'ברא', 'בראשית']) {
      state = state.copyWith(searchQuery: query, isSearching: true);
      await emit(state);
      state = state.copyWith(isSearching: false, searchResults: [book]);
      await emit(state);
    }
    await emit(state.copyWith(previewBook: book));
    await emit(state.copyWith(currentCategory: initial.library));
    expect(identical(tester.widget(find.byType(NavTreeHeader)), tree), isTrue);

    await emit(initial.copyWith(isLoading: true));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await emit(initial.copyWith(error: 'שגיאה'));
    expect(find.text(CommonMessages.loadFailed), findsOneWidget);
    // copyWith מאפס את השגיאה, ולכן ההקשה הבאה במסך הספרייה מחזירה את העץ.
    await emit(initial.copyWith(searchQuery: 'ב'));
    expect(find.byType(NavTreeHeader), findsOneWidget);

    final kabbalah = Category(
      title: 'קבלה',
      description: '',
      shortDescription: '',
      order: 1,
      subCategories: [],
      books: [],
      parent: null,
    );
    kabbalah.books.add(TextBook(title: 'ספר עמוס', category: kabbalah));
    final refreshed = Library(categories: [kabbalah]);
    kabbalah.parent = refreshed;
    await emit(initial.copyWith(library: refreshed));
    expect(find.text('קבלה'), findsOneWidget);
  });

  // שאלה פתוחה 5 (הוכרע B): במגע הכרטיס 188 וכפתורים של 48; במחשב 170 ו-32.
  testWidgets(
    'כפתורי כרטיס ההערה: 48 במגע בכרטיס גבוה יותר, צמודים במחשב',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await pumpScreenWithManyNotes(tester, count: 3);

      final touch = defaultTargetPlatform == TargetPlatform.android;
      final delete = find
          .ancestor(
            of: find.byTooltip('מחיקה').first,
            matching: find.byType(IconButton),
          )
          .first;
      expect(tester.getSize(delete), Size.square(touch ? 48 : 32));
      final row = find
          .ancestor(
            of: find.text('כותרת 0'),
            matching: find.byWidgetPredicate(
              (w) => w is SizedBox && w.height != null && w.height! > 100,
            ),
          )
          .first;
      expect(tester.getSize(row).height, touch ? 188 : 170);
      // שלושת הכפתורים נכנסים בכרטיס, בלי גלישה.
      expect(tester.takeException(), isNull);
      expect(
        tester.getRect(delete).bottom,
        lessThanOrEqualTo(tester.getRect(row).bottom),
      );
    },
    variant: const TargetPlatformVariant(<TargetPlatform>{
      TargetPlatform.android,
      TargetPlatform.windows,
    }),
  );

  testWidgets('כרטיסי ההערות נשארים שלושה בשורה ובסדר השורות', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await pumpScreenWithManyNotes(tester, count: 40);

    final first = tester.getTopLeft(find.text('כותרת 0'));
    final second = tester.getTopLeft(find.text('כותרת 1'));
    final third = tester.getTopLeft(find.text('כותרת 2'));
    final fourth = tester.getTopLeft(find.text('כותרת 3'));
    expect(second.dy, first.dy);
    expect(third.dy, first.dy);
    expect({first.dx, second.dx, third.dx}, hasLength(3));
    expect(fourth.dy, greaterThan(first.dy));
    expect(fourth.dx, first.dx);

    await tester.scrollUntilVisible(
      find.text('כותרת 39'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('כותרת 39'), findsOneWidget);
  });

  testWidgets(
    'ספר עם פחות הערות משורה מלאה פורש את כרטיסיו לכל הרוחב (#7982)',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await pumpScreenWithManyNotes(tester, books: 2, count: 1);

      final list = tester.getRect(find.byType(ListView).last);
      final card = tester.getRect(
        find
            .ancestor(of: find.text('כותרת 0'), matching: find.byType(AppCard))
            .first,
      );
      // ריפוד הרשימה 16 מכל צד; הכרטיס היחיד של הספר תופס את כל השורה.
      expect(card.width, moreOrLessEquals(list.width - 32, epsilon: 1));
    },
  );

  testWidgets(
    'כפתור "פתח" בכרטיס מציג את כל נוסח ההערה ו"סגור" מקצר שוב (#7982)',
    (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      String longText(int i) =>
          '${List.filled(60, 'מילה').join(' ')} סוף ההערה $i';
      await pumpScreenWithManyNotes(tester, count: 4, contentFor: longText);

      final tail = find.textContaining('סוף ההערה 1', findRichText: true);
      expect(tail, findsNothing);

      final expand = find.ancestor(
        of: find.text('כותרת 1'),
        matching: find.byType(AppCard),
      );
      Finder toggle(String tooltip) =>
          find.descendant(of: expand.first, matching: find.byTooltip(tooltip));
      final rowHeight = tester.getSize(expand.first).height;

      await tester.tap(toggle('פתח'));
      await tester.pumpAndSettle();
      expect(tail, findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(tester.getSize(expand.first).height, greaterThan(rowHeight));
      // שאר הכרטיסים בשורה נשארים בגובהם ובתצוגה המקוצרת.
      expect(
        find.textContaining('סוף ההערה 0', findRichText: true),
        findsNothing,
      );

      await tester.tap(toggle('סגור'));
      await tester.pumpAndSettle();
      expect(tail, findsNothing);
      expect(tester.getSize(expand.first).height, rowHeight);
    },
  );

  testWidgets(
    'PageDown, PageUp ו-Ctrl+חצים גוללים את רשימת ההערות כשהסרגל פתוח',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await pumpScreenWithManyNotes(tester, count: 40);
      final list = tester
          .state<ScrollableState>(
            find
                .ancestor(
                  of: find.text('כותרת 0'),
                  matching: find.byType(Scrollable),
                )
                .last,
          )
          .position;
      // Ctrl+חצים (Cmd ב-macOS) הם קיצורי הגלילה המובנים של Flutter.
      final modifier = defaultTargetPlatform == TargetPlatform.macOS
          ? LogicalKeyboardKey.metaLeft
          : LogicalKeyboardKey.controlLeft;
      Future<void> press(
        LogicalKeyboardKey key, {
        bool modified = false,
      }) async {
        if (modified) await tester.sendKeyDownEvent(modifier);
        await tester.sendKeyEvent(key);
        if (modified) await tester.sendKeyUpEvent(modifier);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      await press(LogicalKeyboardKey.pageDown);
      expect(list.pixels, greaterThan(0));
      await press(LogicalKeyboardKey.pageUp);
      expect(list.pixels, 0);
      await press(LogicalKeyboardKey.arrowDown, modified: true);
      expect(list.pixels, greaterThan(0));
      await press(LogicalKeyboardKey.arrowUp, modified: true);
      expect(list.pixels, 0);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.android,
    }),
  );

  group('formatNotesFilterDate - תאריך בבאנר לפי סוג הלוח', () {
    final date = DateTime(2026, 12, 6);
    final hebrew = getHebrewDateFormattedAsString(date);

    test('לועזי', () {
      expect(formatNotesFilterDate(date, CalendarType.gregorian), '6/12/2026');
    });

    test('עברי בלבד', () {
      final text = formatNotesFilterDate(date, CalendarType.hebrew);
      expect(text, hebrew);
      expect(text, isNot(contains('/')));
    });

    test('משולב: עברי ואחריו לועזי בסוגריים', () {
      expect(
        formatNotesFilterDate(date, CalendarType.combined),
        '$hebrew (6/12/2026)',
      );
    });
  });

  group('noteWithinDateRange - סינון לפי טווח תאריכים', () {
    PersonalNote noteUpdatedAt(DateTime updatedAt) => PersonalNote(
      id: 'n',
      bookId: 'ספר',
      lineNumber: 1,
      lastKnownLineNumber: null,
      status: PersonalNoteStatus.located,
      content: 'תוכן',
      contentPlain: 'תוכן',
      contentFormat: PersonalNoteContentFormat.plain,
      createdAt: DateTime(2025, 1, 1),
      updatedAt: updatedAt,
    );

    test('טווח null כולל כל הערה', () {
      expect(
        noteWithinDateRange(noteUpdatedAt(DateTime(2020, 5, 5)), null),
        isTrue,
      );
    });

    test('הערה בתוך הטווח נכללת', () {
      final range = DateTimeRange(
        start: DateTime(2025, 3, 1),
        end: DateTime(2025, 3, 31),
      );
      expect(
        noteWithinDateRange(noteUpdatedAt(DateTime(2025, 3, 15)), range),
        isTrue,
      );
    });

    test('הערה לפני תחילת הטווח לא נכללת', () {
      final range = DateTimeRange(
        start: DateTime(2025, 3, 1),
        end: DateTime(2025, 3, 31),
      );
      expect(
        noteWithinDateRange(noteUpdatedAt(DateTime(2025, 2, 28)), range),
        isFalse,
      );
    });

    test('הערה אחרי סוף הטווח לא נכללת', () {
      final range = DateTimeRange(
        start: DateTime(2025, 3, 1),
        end: DateTime(2025, 3, 31),
      );
      expect(
        noteWithinDateRange(noteUpdatedAt(DateTime(2025, 4, 1)), range),
        isFalse,
      );
    });

    test('הגבולות נכללים (כולל קצוות), בהתעלם מהשעה', () {
      final range = DateTimeRange(
        start: DateTime(2025, 3, 1),
        end: DateTime(2025, 3, 31),
      );
      // קצה תחתון, אפילו עם שעה מאוחרת באותו יום
      expect(
        noteWithinDateRange(noteUpdatedAt(DateTime(2025, 3, 1, 23, 59)), range),
        isTrue,
      );
      // קצה עליון, אפילו עם שעה מאוחרת באותו יום
      expect(
        noteWithinDateRange(
          noteUpdatedAt(DateTime(2025, 3, 31, 23, 59)),
          range,
        ),
        isTrue,
      );
    });
  });
}
