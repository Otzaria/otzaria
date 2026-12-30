import 'dart:async';
import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:otzaria/app_scope/external_activation_service.dart';
import 'package:otzaria/attached_libraries/models/attached_library.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_portability.dart';
import 'package:otzaria/attached_libraries/repository/attached_libraries_repository.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_store.dart';
import 'package:path/path.dart' as p;
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/database/query_loader.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_data_provider.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_progress_provider.dart';

import '../helpers/seforim_fixture_db.dart';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/core/windowing/app_window_controller.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:otzaria/core/windowing/app_window_scope.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/indexing/bloc/indexing_bloc.dart';
import 'package:otzaria/indexing/bloc/indexing_event.dart';
import 'package:otzaria/indexing/bloc/indexing_state.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library_update/bloc/library_update_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/view/main_window_screen.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/services/plugin_tab_closures.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/work_status/work_status_cubit.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/workspaces/bloc/workspace_event.dart';
import 'package:otzaria/workspaces/bloc/workspace_state.dart';
import 'package:otzaria/core/windowing/window_fullscreen_cubit.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:window_manager/window_manager.dart' show TitleBarStyle;

import '../test_helpers/memory_cache_provider.dart';

void main() {
  tz.initializeTimeZones();
  late Directory dataRoot;
  setUpAll(() async {
    dataRoot = await Directory.systemTemp.createTemp('attached-reveal-test-');
    AppPaths.debugOverrideDataRootPath(dataRoot.path);
    await QueryLoader.initialize();
  });
  tearDownAll(() async {
    final currentDirectory = p.normalize(p.absolute(Directory.current.path));
    final root = p.normalize(p.absolute(dataRoot.path));
    expect(
      p.equals(root, currentDirectory) || p.isWithin(root, currentDirectory),
      isFalse,
      reason: 'תיקיית העבודה אינה יכולה להישאר בתוך תיקיית הבדיקה',
    );
    AppPaths.debugOverrideDataRootPath(null);
    await dataRoot.delete(recursive: true);
  });
  for (final source in [
    BookSource.attached('a'),
    BookSource.official,
    BookSource.user,
  ]) {
    testWidgets(
      'חשיפת ספר ${source.identitySuffix} משחררת את שער SQLite אחרי הציור',
      (tester) async {
        await Settings.init(cacheProvider: MemoryCacheProvider());
        await tester.binding.setSurfaceSize(const Size(1200, 900));
        final book = TextBook(
          id: SeforimFixtureIds.bereshitId,
          title: 'בראשית',
          source: source,
        );
        final bookChanges = StreamController<TextBookState>.broadcast();
        final bookBloc = _TextBookBloc();
        whenListen(
          bookBloc,
          bookChanges.stream,
          initialState: TextBookLoading(book, 0, false, const []),
        );
        final tab = TextBookTab(book: book, index: 0, blocOverride: bookBloc)
          ..currentTitle.value = 'בראשית פרק א';
        final gate = Completer<void>();
        final nativeClose = Completer<void>();
        final previousGate = AttachedLibraryRegistry.startupGate;
        final previousMigrationGate =
            AttachedLibrariesRepository.portableMigrationGate;
        final previousPortability = AttachedLibraryPortability.instance;
        AttachedLibrariesRepository? migrationRepository;
        AttachedLibrariesRepository.portableMigrationGate = () => gate.future;
        AttachedLibraryRegistry.startupGate = () async {
          await gate.future;
          final migration = migrationRepository;
          if (migration != null) await migration.preparePortablePaths();
        };
        final dbDir = Directory.systemTemp.createTempSync(
          'attached-reveal-db-',
        );
        final path = SeforimFixtureDb.create(dbDir, SeforimFixtureVariant.full);
        final registry = AttachedLibraryRegistry(idleTimeout: null);
        var opened = false;
        late Future<SeforimRepository?> pending;
        await tester.runAsync(() async {
          // אתחול ה-worker וההמתנה לסגירתו צריכים להישאר מחוץ ל-fakeAsync.
          final oldRoot = p.join(dbDir.path, 'previous-location');
          final libraries = [
            AttachedLibrary(
              slug: 'a',
              displayName: 'ספרייה',
              path: source.isAttached
                  ? p.join(oldRoot, p.basename(path))
                  : path,
              priority: 0,
              hidden: false,
              status: AttachedLibraryStatus.ok,
              addedAt: DateTime(2026),
            ),
          ];
          registry.update(libraries);
          if (source.isAttached) {
            await const AttachedLibraryStore().saveLibraries(libraries);
            final portability = AttachedLibraryPortability();
            AttachedLibraryPortability.instance = portability;
            migrationRepository = AttachedLibrariesRepository(
              registry: registry,
              probe: (_) => throw StateError('internal move must not probe'),
            );
            await portability.recordMove(oldRoot, dbDir.path);
          }
          pending = registry.repositoryFor('a').then((repository) {
            opened = true;
            return repository;
          });
        });
        // MainWindow הוא בעל התהליך גם כאן. משאירים את ניטור הקבצים אמיתי,
        // אבל מודדים את סוף הביטול כדי שה-fixture לא ימחק תיקייה בעודו פעיל.
        Future<void>? watcherStopped;
        Stream<FileSystemEvent> watchDirectory(Directory directory) async* {
          final stopped = Completer<void>();
          watcherStopped = stopped.future;
          try {
            if (FileSystemEntity.isWatchSupported) {
              yield* directory.watch();
            }
          } catch (error, stack) {
            stopped.completeError(error, stack);
            rethrow;
          } finally {
            if (!stopped.isCompleted) stopped.complete();
          }
        }

        final activation = _TrackedExternalActivationService(
          watchDirectory: watchDirectory,
        );
        final calls = <String>[];
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          const MethodChannel('window_manager'),
          (call) async {
            calls.add(call.method);
            if (call.method == 'isVisible') return true;
            if (call.method.startsWith('is')) return false;
            return null;
          },
        );
        messenger.setMockMethodCallHandler(
          const MethodChannel('otzaria/splash'),
          (call) async {
            calls.add('splash:${call.method}');
            if (call.method == 'close') {
              expect(opened, isFalse);
              expect(registry.isOpen('a'), isFalse);
              if (source.isAttached) {
                expect(AttachedLibraryPortability.instance.hasPending, isTrue);
              }
              await nativeClose.future;
              gate.complete();
            }
            return null;
          },
        );
        final navigation = _NavigationBloc();
        final changes = StreamController<NavigationState>.broadcast();
        whenListen(
          navigation,
          changes.stream,
          initialState: const NavigationState(currentScreen: Screen.reading),
        );
        final focus = FocusRepository();
        final workStatus = WorkStatusCubit();
        final settings = _SettingsBloc();
        whenListen(
          settings,
          const Stream<SettingsState>.empty(),
          initialState: SettingsState.initial().copyWith(isOfflineMode: true),
        );
        final indexing = _IndexingBloc();
        whenListen(
          indexing,
          const Stream<IndexingState>.empty(),
          initialState: IndexingInitial(),
        );
        final history = _HistoryBloc();
        whenListen(
          history,
          const Stream<HistoryState>.empty(),
          initialState: HistoryLoaded([]),
        );
        final library = _LibraryBloc();
        whenListen(
          library,
          const Stream<LibraryState>.empty(),
          initialState: LibraryState(library: Library(categories: [])),
        );
        final tabs = _TabsBloc();
        whenListen(
          tabs,
          const Stream<TabsState>.empty(),
          initialState: TabsState(tabs: [tab], currentTabIndex: 0),
        );
        final workspace = _WorkspaceBloc();
        whenListen(
          workspace,
          const Stream<WorkspaceState>.empty(),
          initialState: const WorkspaceState(workspaces: []),
        );
        final pluginSystem = _PluginSystemBloc();
        whenListen(
          pluginSystem,
          const Stream<PluginSystemState>.empty(),
          initialState: const PluginSystemLoaded([]),
        );
        final libraryUpdate = _LibraryUpdateBloc();
        whenListen(
          libraryUpdate,
          const Stream<LibraryUpdateState>.empty(),
          initialState: const LibraryUpdateState(),
        );

        addTearDown(() async {
          try {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump();
            // ה-Provider כבר קרא dispose. הקריאה השנייה עדיין ממתינה
            // לאותו ביטול, גם אם start היה באמצע I/O בזמן unmount.
            await _completeWithFrames(tester, activation.dispose());
            final activationStarted = activation.started;
            if (activationStarted != null) {
              await _completeWithFrames(tester, activationStarted);
            }
            final stopped = watcherStopped;
            if (stopped != null) {
              await _completeWithFrames(tester, stopped);
            }
            tab.dispose();
            await bookChanges.close();
            await changes.close();
            for (final bloc in [
              navigation,
              settings,
              indexing,
              history,
              library,
              tabs,
              workspace,
              pluginSystem,
              libraryUpdate,
              workStatus,
            ]) {
              await bloc.close();
            }
            if (!nativeClose.isCompleted) nativeClose.complete();
            if (!gate.isCompleted) gate.complete();
            await tester.pump();
            await _completeWithFrames(tester, pending);
            await tester.runAsync(registry.closeAll);
            // לוח השנה של MainWindow פותח גם את מסד התוספים. הוא אינו
            // שייך ל-registry המקומי, והחיבור נשאר נעול ב-Windows אחרי unmount.
            // הסגירה ממתינה גם לפתיחה ולקריאות שהתחילו בשעון הווידג'ט.
            await _completeWithFrames(
              tester,
              PluginSystemDatabase.instance.close(),
            );
            expect(PluginSystemDatabase.instance.openDatabase, isNull);
            // MainWindow קורא את יומן סגירות התוספים ממסד מצב המשתמש, וגם
            // החיבור הזה נועל את תיקיית הבדיקה ב-Windows.
            await _completeWithFrames(
              tester,
              PluginTabClosures.instance.ensureLoaded(),
            );
            UserStateDatabase.instance.close();
            // יצירת IndexingRepository ב-MainWindow מתחילה את מנוע החיפוש
            // המשותף. חיבוריו לא שייכים ל-registry של מסד הספר שבבדיקה.
            final search = TantivyDataProvider.instanceIfCreated;
            if (search != null) {
              await _completeWithFrames(tester, search.dispose());
            }
          } finally {
            AttachedLibraryRegistry.startupGate = previousGate;
            AttachedLibrariesRepository.portableMigrationGate =
                previousMigrationGate;
            AttachedLibraryPortability.instance = previousPortability;
            messenger.setMockMethodCallHandler(
              const MethodChannel('window_manager'),
              null,
            );
            messenger.setMockMethodCallHandler(
              const MethodChannel('otzaria/splash'),
              null,
            );
            await migrationRepository?.dispose();
            await tester.binding.setSurfaceSize(null);
            dbDir.deleteSync(recursive: true);
          }
        });
        const window = _FakeWindow(AppWindowId('test-window'));
        await tester.pumpWidget(
          AppWindowScope(
            controller: window,
            geometry: window,
            child: RepositoryProvider<FocusRepository>.value(
              value: focus,
              child: MultiBlocProvider(
                providers: [
                  BlocProvider<NavigationBloc>.value(value: navigation),
                  BlocProvider<WorkStatusCubit>.value(value: workStatus),
                  BlocProvider<SettingsBloc>.value(value: settings),
                  BlocProvider<WindowFullscreenCubit>(
                    create: (_) => WindowFullscreenCubit(
                      initial: false,
                      persist: (_) async {},
                    ),
                  ),
                  BlocProvider<IndexingBloc>.value(value: indexing),
                  BlocProvider<HistoryBloc>.value(value: history),
                  BlocProvider<LibraryBloc>.value(value: library),
                  BlocProvider<TabsBloc>.value(value: tabs),
                  BlocProvider<WorkspaceBloc>.value(value: workspace),
                  BlocProvider<PluginSystemBloc>.value(value: pluginSystem),
                  BlocProvider<LibraryUpdateBloc>.value(value: libraryUpdate),
                ],
                child: RepositoryProvider<SettingsRepository>(
                  create: (_) => SettingsRepository(),
                  child: MultiProvider(
                    providers: [
                      ChangeNotifierProvider<ShamorZachorDataProvider>(
                        create: (_) => _ShamorData(),
                      ),
                      ChangeNotifierProvider<ShamorZachorProgressProvider>(
                        create: (_) => _ShamorProgress(),
                      ),
                      Provider<ExternalActivationService>(
                        create: (_) => activation,
                        dispose: (_, service) => service.dispose(),
                      ),
                    ],
                    child: const MaterialApp(home: MainWindowScreen()),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump();
        if (!source.isAttached) {
          expect(calls, isNot(contains('show')));
          expect(gate.isCompleted, isFalse);
          expect(opened, isFalse);
          bookChanges.add(
            TextBookError('שגיאת טעינה', book, 0, false, const []),
          );
          await tester.pump();
          await tester.pump();
        }
        expect(calls, contains('show'));
        expect(calls, contains('splash:close'));
        expect(gate.isCompleted, isFalse);
        expect(opened, isFalse);
        // קריאת UI באותו שעון מדומה נכנסת ראשונה לתור, לפני שה-native
        // מאשר חשיפה. הפתיחה שנוצרה ב-runAsync חייבת להמתין לה בלי לקפוא.
        Future<void>? uiMigration;
        if (source.isAttached) {
          uiMigration = migrationRepository!.preparePortablePaths();
          await tester.pump();
          expect(opened, isFalse);
          expect(AttachedLibraryPortability.instance.hasPending, isTrue);
        }
        nativeClose.complete();
        await tester.pump();
        expect(gate.isCompleted, isTrue);
        final repository = await _completeWithFrames(tester, pending);
        if (uiMigration != null) {
          await _completeWithFrames(tester, uiMigration);
        }
        expect(repository, isNotNull);
        expect(
          await tester.runAsync(() => repository!.getBookToc(book.id!)),
          isNotEmpty,
        );
        expect(opened, isTrue);
        expect(registry.libraries.single.path, path);
        expect(AttachedLibraryPortability.instance.hasPending, isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  }
}

/// בקשת UI יכולה להיכנס לתור המיגרציה מתוך FakeAsync לפני בקשת הפתיחה
/// שנוצרה ב-runAsync. ממתינים ל-I/O האמיתי ומקדמים גם את המשכי התור
/// בשעון הווידג'ט; await על כל הבקשה בתוך runAsync היה מקפיא אותם.
Future<T> _completeWithFrames<T>(
  WidgetTester tester,
  Future<T> pending,
) async {
  var completed = false;
  late T value;
  Object? error;
  StackTrace? errorStack;
  unawaited(
    pending.then<void>(
      (result) {
        value = result;
        completed = true;
      },
      onError: (Object cause, StackTrace stack) {
        error = cause;
        errorStack = stack;
        completed = true;
      },
    ),
  );
  final elapsed = Stopwatch()..start();
  do {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    // משלימים גם Timer(Duration.zero) שנוצר בהמשך פתיחה או סגירה.
    await tester.pump(Duration.zero);
  } while (!completed && elapsed.elapsed < const Duration(seconds: 10));
  expect(
    completed,
    isTrue,
    reason: 'פתיחת המסד והמיגרציה צריכות להסתיים אחרי חשיפת החלון',
  );
  if (error != null) Error.throwWithStackTrace(error!, errorStack!);
  return value;
}

class _TrackedExternalActivationService extends ExternalActivationService {
  _TrackedExternalActivationService({super.watchDirectory});

  Future<void>? started;

  @override
  Future<void> start() => started ??= super.start();
}

class _TextBookBloc extends MockBloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  @override
  bool get isClosed => false;
}

class _ShamorData extends ShamorZachorDataProvider {
  @override
  Future<void> ensureLoaded() async {}
}

class _ShamorProgress extends ShamorZachorProgressProvider {
  @override
  Future<void> ensureLoaded() async {}
}

class _NavigationBloc extends MockBloc<NavigationEvent, NavigationState>
    implements NavigationBloc {}

class _SettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _IndexingBloc extends MockBloc<IndexingEvent, IndexingState>
    implements IndexingBloc {}

class _HistoryBloc extends MockBloc<HistoryEvent, HistoryState>
    implements HistoryBloc {}

class _LibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {}

class _TabsBloc extends MockBloc<TabsEvent, TabsState> implements TabsBloc {}

class _WorkspaceBloc extends MockBloc<WorkspaceEvent, WorkspaceState>
    implements WorkspaceBloc {}

class _PluginSystemBloc extends MockBloc<PluginSystemEvent, PluginSystemState>
    implements PluginSystemBloc {}

class _LibraryUpdateBloc
    extends MockBloc<LibraryUpdateEvent, LibraryUpdateState>
    implements LibraryUpdateBloc {}

class _FakeWindow implements AppWindowController, AppWindowGeometry {
  const _FakeWindow(this.id);

  @override
  final AppWindowId id;

  @override
  Future<void> center() async {}
  @override
  Future<void> close() async {}
  @override
  Future<void> quitApplication() async {}
  @override
  Future<void> focus() async {}
  @override
  Future<Rect> getBounds() async => Rect.zero;
  @override
  Future<bool> isFullScreen() async => false;
  @override
  Listenable get stateChanges => Listenable.merge(const []);
  @override
  Future<bool> isMaximized() async => false;
  @override
  Future<bool> isMinimized() async => false;
  @override
  Future<bool> isVisible() async => true;
  @override
  Future<void> maximize() async {}
  @override
  Future<void> minimize() async {}
  @override
  Future<void> setBounds(Rect bounds) async {}
  @override
  Future<void> setFullScreen(bool value) async {}
  @override
  Future<void> setMinimumSize(Size size) async {}
  @override
  Future<void> setProgressBar(double progress) async {}
  @override
  Future<void> setSize(Size size) async {}
  @override
  Future<void> setTitleBarStyle(
    TitleBarStyle style, {
    required bool windowButtonVisibility,
  }) async {}
  @override
  Future<void> show() async {}
  @override
  Future<void> startDragging() async {}
  @override
  Future<void> unmaximize() async {}
}
