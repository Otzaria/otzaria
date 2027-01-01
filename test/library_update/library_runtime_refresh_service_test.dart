import 'dart:io';
import 'dart:isolate';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/app_runtime_reset.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/data/cache/books_cache.dart';
import 'package:otzaria/data/data_providers/cache_database_holder.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart';
import 'package:otzaria/find_ref/repository/find_ref_db_isolate.dart';
import 'package:otzaria/indexing/utils/book_facet_metadata_cache.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library_update/services/library_access_gate.dart';
import 'package:otzaria/library_update/services/library_runtime_refresh_service.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/query_loader.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/plugins/repository/plugin_correction_draft_repository.dart';
import 'package:otzaria/plugins/services/plugin_correction_session_service.dart';
import 'package:otzaria/plugins/services/plugin_runtime_dispatcher.dart';
import 'package:otzaria/plugins/services/plugin_webview_runtime.dart';
import 'package:otzaria/plugins/storage/plugin_correction_draft_store.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:path/path.dart' as p;

import '../test_helpers/memory_cache_provider.dart';

class _Controller extends Fake implements InAppWebViewController {
  int navigations = 0;

  @override
  Future<void> loadUrl({
    required URLRequest urlRequest,
    WebUri? allowingReadAccessTo,
    Uri? iosAllowingReadAccessTo,
  }) async => navigations++;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const refresh = LibraryRuntimeRefreshService();
  final corrections = PluginCorrectionSessionService.instance;
  final runtime = PluginRuntimeDispatcher.instance;
  late Directory temp;
  late String dbPath;
  late Database userState;
  late Database notes;
  late Database plugins;
  late SeforimRepository userBooks;
  late Database userBooksConnection;
  late Database cacheConnection;
  late SeforimRepository cache;
  late _Controller controller;
  FindRefDbIsolate? findRefWorker;

  Future<void> writeLibrary(
    String path,
    String author, {
    List<String> contents = const [],
    String bookTitle = 'ספר',
  }) async {
    final database = MyDatabase.withPath(path);
    await SeforimRepository(database).ensureInitialized();
    final db = await database.database;
    db.execute('INSERT INTO category (id, title) VALUES (1, ?)', [author]);
    db.execute("INSERT INTO source (id, name) VALUES (1, 'מקור')");
    db.execute(
      'INSERT INTO book (id, categoryId, sourceId, title) VALUES (5, 1, 1, ?)',
      [bookTitle],
    );
    db.execute('INSERT INTO author (id, name) VALUES (1, ?)', [author]);
    db.execute('INSERT INTO book_author (bookId, authorId) VALUES (5, 1)');
    for (var i = 0; i < contents.length; i++) {
      db.execute(
        'INSERT INTO line (id, bookId, lineIndex, content) VALUES (?, 5, ?, ?)',
        [i + 1, i, contents[i]],
      );
    }
    database.close();
  }

  Future<void> expectUserDatabasesPreserved() async {
    expect(UserStateDatabase.instance.openDatabase, same(userState));
    expect(PersonalNotesDatabase.instance.openDatabase, same(notes));
    expect(PluginSystemDatabase.instance.openDatabase, same(plugins));
    expect(
      UserBooksDatabaseHolder.instance.repositoryIfInitialized,
      same(userBooks),
    );
    expect(CacheDatabaseHolder.instance.repositoryIfInitialized, same(cache));
    expect(await userBooks.database.database, same(userBooksConnection));
    expect(await cache.database.database, same(cacheConnection));
    userBooksConnection.select('SELECT 1');
    cacheConnection.select('SELECT 1');
    expect(
      userState
          .select('SELECT tabs_json FROM window_sessions')
          .single['tabs_json'],
      '["טאב שמור"]',
    );
  }

  Future<Map<String, dynamic>> beginCorrection({
    void Function(String, Map<String, dynamic>)? onEvent,
  }) {
    corrections.draftRepository = PluginCorrectionDraftRepository.isolate();
    return corrections.begin(
      owner: 'test.plugin',
      tabId: 'test.tab',
      bookId: 'ספר',
      bookUid: 'id:5',
      libraryVersion: 'v1',
      loadSource: (_) async => 'מקור',
      onEvent: onEvent,
    );
  }

  setUpAll(QueryLoader.initialize);

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('library_runtime_refresh_');
    AppPaths.debugOverrideDataRootPath(temp.path);
    await Settings.init(cacheProvider: MemoryCacheProvider());
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryPath,
      temp.path,
    );
    await Settings.setValue<String>(
      SettingsRepository.keyDatabasesPath,
      p.join(temp.path, 'databases'),
    );
    dbPath = p.join(temp.path, 'seforim.db');
    await Settings.setValue<String>(
      SettingsRepository.keyDbEffectivePath,
      dbPath,
    );
    await writeLibrary(dbPath, 'מחבר א');
    await SqliteDataProvider.instance.initialize();
    FileSystemData.instance.libraryPath = temp.path;
    FileSystemData.instance.clearBookCache();
    userState = await UserStateDatabase.instance.database;
    userState.execute(
      'INSERT INTO window_sessions (slot, tabs_json, current_index, updated_at) VALUES (1, ?, 0, 0)',
      ['["טאב שמור"]'],
    );
    notes = await PersonalNotesDatabase.instance.database;
    plugins = await PluginSystemDatabase.instance.database;
    userBooks = await UserBooksDatabaseHolder.instance.repository;
    cache = await CacheDatabaseHolder.instance.repository;
    userBooksConnection = await userBooks.database.database;
    cacheConnection = await cache.database.database;
    controller = _Controller();
    runtime.registerController('test.plugin', controller);
  });

  tearDown(() async {
    plugins.execute('DROP TRIGGER IF EXISTS fail_draft_write');
    await corrections.prepareForRuntimeReset();
    await runtime.prepareForAppRestart();
    await SqliteDataProvider.instance.closeForExternalWrite();
    findRefWorker?.disposeForTesting();
    findRefWorker = null;
    await SqliteDataProvider.instance.reopenAfterExternalWrite(
      reopenDatabase: false,
    );
    DbReadWorker.disposeForTesting();
    await UserBooksDatabaseHolder.instance.close();
    await CacheDatabaseHolder.instance.close();
    await PersonalNotesDatabase.instance.close();
    await PluginSystemDatabase.instance.close();
    UserStateDatabase.instance.close();
    BookFacetMetadataCache.instance.clear();
    BooksCache.instance.clear();
    AppPaths.debugOverrideDataRootPath(null);
    await temp.delete(recursive: true);
  });

  test(
    'החלפה חוזרת מרעננת מקור ומפרקת תוספים תוך שימור מסדי המשתמש',
    () async {
      final book = TextBook(id: 5, title: 'ספר');
      List<String> authors() => BookFacetMetadataCache.instance
          .extraFacetsForBook(book, isFoundational: false)
          .where((facet) => facet.startsWith('/author/'))
          .toList();
      await BookFacetMetadataCache.instance.warmUp();
      expect(authors(), ['/author/מחבר א']);
      expect((await FileSystemData.instance.titleToPath)['ספר'], 'מחבר א');
      findRefWorker = await FindRefDbIsolate.instance();
      await findRefWorker!.getTocEntries(5, 'ספר');
      await DbReadWorker.lines(dbPath, 5, 0, 0);

      for (final author in ['מחבר ב', 'מחבר ג']) {
        final oldLibrary = Library(categories: []);
        DataRepository.instance.library = Future.value(oldLibrary);
        await DataRepository.instance.library;
        final newPath = '$dbPath.new';
        await writeLibrary(newPath, author);
        await LibraryAccessGate(renameProbe: true).runExclusive(
          dbPath: dbPath,
          body: (scope) async {
            await File(dbPath).delete();
            await File(newPath).rename(dbPath);
            scope.markDbReplaced();
          },
        );
        await refresh.refreshAfterDbUpdate();

        expect(DataRepository.instance.cachedLibraryFutureForTesting, isNull);
        expect(DataRepository.instance.lastSuccessfulLibrary, isNull);
        expect(authors(), isEmpty);
        await BookFacetMetadataCache.instance.warmUp();
        expect(authors(), ['/author/$author']);
        expect((await FileSystemData.instance.titleToPath)['ספר'], author);
        expect(SqliteDataProvider.instance.isInitialized, isTrue);
        await expectUserDatabasesPreserved();
        expect(runtime.ownsController('test.plugin', controller), isFalse);
        expect(controller.navigations, 1);
      }
    },
  );

  for (final reader in ['text', 'lines', 'link']) {
    test('תוכן קישור זמין אחרי רענון ולפני טעינת הקטלוג ($reader)', () async {
      final manager = LibraryProviderManager.instance;
      await manager.initialize();
      final link = Link(
        heRef: 'ספר א',
        index1: 1,
        path2: 'ספר',
        index2: 1,
        index2End: 2,
        connectionType: 'commentary',
        targetCategoryId: 1,
        targetBookId: 5,
      );

      Future<Object> read() => switch (reader) {
        'text' => manager.getLinkContent(link),
        'lines' => manager.getLinkContentLines(link),
        _ => link.content,
      };
      Object expected(String version) => reader == 'lines'
          ? [
              (lineIndex: 0, content: '$version<br>פסקה א'),
              (lineIndex: 1, content: '$version פסקה ב'),
            ]
          : '$version<br>פסקה א<br>$version פסקה ב';

      final writer = sqlite3.open(dbPath);
      try {
        writer.execute(
          'INSERT INTO line (id, bookId, lineIndex, content) VALUES '
          '(1, 5, 0, ?), (2, 5, 1, ?)',
          ['ישן<br>פסקה א', 'ישן פסקה ב'],
        );
      } finally {
        writer.close();
      }
      expect(await read(), expected('ישן'));

      final nextPath = '$dbPath.new';
      await writeLibrary(
        nextPath,
        'מחבר ב',
        contents: ['חדש<br>פסקה א', 'חדש פסקה ב'],
      );
      await LibraryAccessGate(renameProbe: true).runExclusive(
        dbPath: dbPath,
        body: (scope) async {
          await File(dbPath).delete();
          await File(nextPath).rename(dbPath);
          scope.markDbReplaced();
        },
      );
      await refresh.refreshAfterDbUpdate();

      expect(SqliteDataProvider.instance.isInitialized, isTrue);
      expect(manager.providers, isEmpty);
      expect(DataRepository.instance.cachedLibraryFutureForTesting, isNull);
      expect(await read(), expected('חדש'));
      expect(DataRepository.instance.cachedLibraryFutureForTesting, isNull);
    });
  }

  test(
    'חיפוש FindRef שרץ בזמן החלפת הספרייה משחרר את המסד לפני הכתיבה ומתבטל',
    () async {
      const timeout = Duration(seconds: 10);
      FindRefDbIsolate.debugTocBatchBookDelay = const Duration(
        milliseconds: 50,
      );
      addTearDown(() => FindRefDbIsolate.debugTocBatchBookDelay = null);
      findRefWorker = await FindRefDbIsolate.instance();
      final searchScope = FindRefDbIsolate.allocateSearchScope();
      addTearDown(() => FindRefDbIsolate.releaseSearchScope(searchScope));
      final newPath = '$dbPath.new';
      await writeLibrary(newPath, 'מחבר ב', bookTitle: 'ספר מעודכן');

      var searchCompleted = false;
      final search = findRefWorker!
          .getTocForBooks(
            [
              for (var i = 0; i < 40; i++)
                (
                  bookId: 5,
                  bookTitle: 'ספר',
                  queryTokens: ['א'],
                  fallbackTokens: null,
                  altTocTokens: null,
                  responsaUnitAlias: false,
                ),
            ],
            searchScope: searchScope,
            searchEpoch: 1,
          )
          .then<Object?>((value) => value, onError: (Object error) => error)
          .whenComplete(() => searchCompleted = true);

      // הבקשות נשלחות באותו תור. הקטלוג נענה אחרי צעד האצווה הראשון.
      final before = await findRefWorker!.getAllLocalBooksSlim().timeout(
        timeout,
      );
      expect(before.single['title'], 'ספר');
      expect(searchCompleted, isFalse);

      await LibraryAccessGate(renameProbe: true).runExclusive(
        dbPath: dbPath,
        body: (scope) async {
          await expectLater(
            findRefWorker!.getAllLocalBooksSlim().timeout(timeout),
            throwsA(
              isA<StateError>().having(
                (error) => error.message,
                'message',
                contains('seforim.db unavailable for allLocalBooksSlim'),
              ),
            ),
          );
          // ההשהיה עצמה ביטלה את האצווה, לפני החלפת הקובץ והרענון.
          expect(await search.timeout(timeout), isA<FindRefQueryCancelled>());
          await File(dbPath).delete();
          await File(newPath).rename(dbPath);
          scope.markDbReplaced();
        },
      );

      final after = await findRefWorker!.getAllLocalBooksSlim().timeout(
        timeout,
      );
      expect(after.single['title'], 'ספר מעודכן');
      await refresh.refreshAfterDbUpdate();
      expect(
        (await FileSystemData.instance.titleToPath)['ספר מעודכן'],
        'מחבר ב',
      );
    },
  );

  test('תור בקרה מלא מכשיל רענון עם הודעת ניסיון חוזר', () async {
    final writer = sqlite3.open(dbPath);
    try {
      writer.execute(
        "INSERT INTO line (id, bookId, lineIndex, content) "
        "WITH RECURSIVE rows(n) AS (VALUES (0) UNION ALL "
        "SELECT n + 1 FROM rows WHERE n < 4096) "
        "SELECT n + 1, 5, n, 'שורה' FROM rows",
      );
    } finally {
      writer.close();
    }

    final cachedLibrary = Future.value(Library(categories: []));
    DataRepository.instance.library = cachedLibrary;
    final checkpoint = ReceivePort();
    addTearDown(checkpoint.close);
    DbReadWorker.bookReadCheckpointPort = checkpoint.sendPort;
    final read = DbReadWorker.request('bookTextBytes', {
      'dbPath': dbPath,
      'bookId': 5,
      'title': 'ספר',
    }).then<Object?>((result) => result, onError: (Object error) => error);
    const timeout = Duration(seconds: 10);
    final release = await checkpoint.first.timeout(timeout) as SendPort;
    try {
      for (var i = 0; i < 4; i++) {
        DbReadWorker.allowReopen();
      }
      await expectLater(
        refresh.refreshAfterDbUpdate().timeout(timeout),
        throwsA(
          isA<LibraryDbNotReleased>().having(
            (error) => error.message,
            'message',
            'מסד הספרייה בשימוש כרגע. יש לנסות לרענן את הספרייה בעוד רגע.',
          ),
        ),
      );
      expect(
        DataRepository.instance.lastSuccessfulLibrary,
        await cachedLibrary,
      );
    } finally {
      release.send(null);
      expect(await read.timeout(timeout), isA<DbReadWorkerSuspended>());
      // פתיחת קורא ממתינה להשלמת פקודת ההתאוששות.
      await SqliteDataProvider.instance.initialize();
      expect(
        await DbReadWorker.request('bookText', {
          'dbPath': dbPath,
          'bookId': 99,
          'title': 'ספר חסר',
        }).timeout(timeout),
        isNull,
      );
    }

    await refresh.refreshAfterDbUpdate().timeout(timeout);
    expect(DataRepository.instance.lastSuccessfulLibrary, isNull);
    expect(SqliteDataProvider.instance.isInitialized, isTrue);
    expect(await DbReadWorker.lines(dbPath, 5, 0, 0), [
      (content: 'שורה', heRef: null),
    ]);
    await expectUserDatabasesPreserved();
  });

  test('רענון מסיים תיקונים על המקור הישן ושומר טיוטה ואירוע סיום', () async {
    final events = <String>[];
    final ownerAtSessionEnd = <bool>[];
    await beginCorrection(
      onEvent: (topic, _) {
        events.add(topic);
        if (topic == 'reader.correctionSessionEnded') {
          ownerAtSessionEnd.add(
            runtime.ownsController('test.plugin', controller),
          );
        }
      },
    );
    corrections.editParagraph('test.tab', 0, 'מקור', 'תיקון');

    await refresh.refreshAfterDbUpdate();

    expect(corrections.hasSessionForTab('test.tab'), isFalse);
    expect(events, contains('reader.correctionSessionEnded'));
    expect(ownerAtSessionEnd, [true]);
    final draft = plugins
        .select(
          'SELECT changes_json, holder FROM ${PluginCorrectionDraftStore.table}',
        )
        .single;
    expect(draft['changes_json'], contains('תיקון'));
    expect(draft['holder'], isNull);
    await expectUserDatabasesPreserved();
    expect(runtime.ownsController('test.plugin', controller), isFalse);
    expect(controller.navigations, 1);
  });

  test(
    'כשל בשמירת תיקון עוצר רענון ומשאיר סשן ומאגרים זמינים לניסיון חוזר',
    () async {
      await beginCorrection();
      final oldRepository = SqliteDataProvider.instance.repository;
      plugins.execute(
        "CREATE TRIGGER fail_draft_write BEFORE UPDATE ON ${PluginCorrectionDraftStore.table} BEGIN SELECT RAISE(ABORT, 'write failed'); END",
      );
      corrections.editParagraph('test.tab', 0, 'מקור', 'תיקון שלא נשמר');

      await expectLater(refresh.refreshAfterDbUpdate(), throwsStateError);

      expect(corrections.hasSessionForTab('test.tab'), isTrue);
      expect(corrections.displayText('test.tab', 0, 'מקור'), 'תיקון שלא נשמר');
      expect(SqliteDataProvider.instance.repository, same(oldRepository));
      expect(corrections.processQuitPending, isFalse);
      await expectUserDatabasesPreserved();
      expect(runtime.ownsController('test.plugin', controller), isTrue);
      expect(controller.navigations, 0);

      plugins.execute('DROP TRIGGER fail_draft_write');
      await refresh.refreshAfterDbUpdate();
      expect(corrections.hasSessionForTab('test.tab'), isFalse);
      await expectUserDatabasesPreserved();
      expect(runtime.ownsController('test.plugin', controller), isFalse);
      expect(controller.navigations, 1);
    },
  );

  test(
    'restart מלא עדיין סוגר מסדי משתמש ו-WebViews ופותח מחדש את מצב המשתמש',
    () async {
      await resetRuntimeStateForAppRestart();

      expect(UserStateDatabase.instance.openDatabase, isNot(same(userState)));
      expect(PersonalNotesDatabase.instance.openDatabase, isNull);
      expect(PluginSystemDatabase.instance.openDatabase, isNull);
      expect(UserBooksDatabaseHolder.instance.repositoryIfInitialized, isNull);
      expect(CacheDatabaseHolder.instance.repositoryIfInitialized, isNull);
      expect(runtime.ownsController('test.plugin', controller), isFalse);
      expect(controller.navigations, 1);
      plugins = await PluginSystemDatabase.instance.database;
    },
  );
}
