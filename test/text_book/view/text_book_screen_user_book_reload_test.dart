import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_bloc.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_state.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/core/messages/settings_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/migration/sync/file_sync_service.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/personal_notes/personal_notes_system.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/services/custom_folders/bloc/custom_folders_bloc.dart';
import 'package:otzaria/settings/services/custom_folders/custom_folder.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/text_book_screen.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_data_provider.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_progress_provider.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/widgets/navigation/responsive_action_bar.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_settings_bloc.dart';

/// issue #4609 — רענון הספרים האישיים או ייבוא כותרות חייבים להגיע לספר
/// אישי שכבר פתוח, ולא לספר שלא השתנה.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final previousDataRoot = AppPaths.cachedDataRootPath;
  late Directory tempDir;
  late PersonalNotesBloc personalNotesBloc;

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    tempDir = await Directory.systemTemp.createTemp('otzaria_user_reload');
    AppPaths.debugOverrideDataRootPath(p.join(tempDir.path, 'data_root'));
    personalNotesBloc = PersonalNotesBloc();
    DataRepository.instance.library = Future.value(
      Library(categories: const []),
    );
  });

  tearDown(() async {
    await personalNotesBloc.close();
    AppPaths.debugOverrideDataRootPath(previousDataRoot);
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  final userBook = TextBook(id: 5, title: 'ספר אישי', source: BookSource.user);
  final otherUserBook = TextBook(
    id: 6,
    title: 'ספר אישי אחר',
    source: BookSource.user,
  );
  final officialBook = TextBook(id: 5, title: 'ספר רשמי');

  Future<_TestTabsBloc> pumpReader(
    WidgetTester tester,
    TextBook openBook, {
    required _TestLibraryBloc libraryBloc,
    CustomFoldersBloc? customFoldersBloc,
    Size size = const Size(1600, 900),
    ThemeData? theme,
    TextScaler textScaler = TextScaler.noScaling,
    List<String> content = const ['שורה א', 'שורה ב'],
  }) async {
    final bloc = _TestTextBookBloc(_loadedState(openBook, content: content));
    final tab = TextBookTab(book: openBook, index: 0, blocOverride: bloc);
    final tabsBloc = _TestTabsBloc(TabsState(tabs: [tab], currentTabIndex: 0));
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    final bookmarkBloc = _TestBookmarkBloc();
    final tourCubit = TourCubit();
    final historyBloc = _TestHistoryBloc();
    final navigationBloc = _TestNavigationBloc();
    final focusRepository = FocusRepository()..resetForTesting();

    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      for (final closable in <BlocBase<Object?>>[
        bloc,
        tabsBloc,
        libraryBloc,
        ?customFoldersBloc,
        settingsBloc,
        bookmarkBloc,
        tourCubit,
        historyBloc,
        navigationBloc,
      ]) {
        await closable.close();
      }
      for (final event in tabsBloc.events.whereType<ReplaceTab>()) {
        event.newTab.dispose();
      }
      tab.dispose();
      focusRepository.resetForTesting();
    });

    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<FocusRepository>.value(value: focusRepository),
          ChangeNotifierProvider<ShamorZachorDataProvider>.value(
            value: _FakeShamorZachorDataProvider(),
          ),
          ChangeNotifierProvider<ShamorZachorProgressProvider>.value(
            value: _FakeShamorZachorProgressProvider(),
          ),
        ],
        child: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: bloc),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
            BlocProvider<LibraryBloc>.value(value: libraryBloc),
            if (customFoldersBloc != null)
              BlocProvider<CustomFoldersBloc>.value(value: customFoldersBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<BookmarkBloc>.value(value: bookmarkBloc),
            BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
            BlocProvider<TourCubit>.value(value: tourCubit),
            BlocProvider<HistoryBloc>.value(value: historyBloc),
            BlocProvider<NavigationBloc>.value(value: navigationBloc),
          ],
          child: MaterialApp(
            navigatorKey: navigatorKey,
            theme: theme,
            builder: (context, child) => Directionality(
              textDirection: TextDirection.rtl,
              child: MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: textScaler),
                child: child!,
              ),
            ),
            home: TextBookViewerBloc(
              tab: tab,
              isInCombinedView: false,
              openBookCallback: (_) {},
            ),
          ),
        ),
      ),
    );
    await _settleRealAsync(tester);
    tabsBloc.events.clear();
    return tabsBloc;
  }

  Future<List<TabsEvent>> reloadLibrary(
    WidgetTester tester, {
    required TextBook openBook,
    List<Book>? changedBooks,
    bool userContentChanged = false,
  }) async {
    final libraryBloc = _TestLibraryBloc();
    final tabsBloc = await pumpReader(
      tester,
      openBook,
      libraryBloc: libraryBloc,
    );

    final library = Library(categories: const []);
    libraryBloc.emitForTest(LibraryState(library: library, isLoading: true));
    libraryBloc.emitForTest(
      LibraryState(
        library: library,
        changedBooksToIndex: changedBooks,
        userContentChanged: userContentChanged,
      ),
    );
    await _settleRealAsync(tester);
    return List.of(tabsBloc.events);
  }

  testWidgets('ספר אישי שתוכנו השתנה נטען מחדש בטאב חדש באותו מיקום', (
    tester,
  ) async {
    final events = await reloadLibrary(
      tester,
      openBook: userBook,
      changedBooks: [
        TextBook(id: 5, title: 'ספר אישי', source: BookSource.user),
      ],
    );

    final replace = events.whereType<ReplaceTab>().single;
    expect(replace.oldTab.title, userBook.title);
    expect(replace.newTab, isA<TextBookTab>());
    expect(identical(replace.newTab, replace.oldTab), isFalse);
  });

  testWidgets('ייבוא נתוני משתמש (כותרות) טוען מחדש ספר אישי פתוח', (
    tester,
  ) async {
    final events = await reloadLibrary(
      tester,
      openBook: userBook,
      userContentChanged: true,
    );

    expect(events.whereType<ReplaceTab>(), hasLength(1));
  });

  testWidgets('ספר אישי שלא השתנה אינו נטען מחדש', (tester) async {
    final events = await reloadLibrary(
      tester,
      openBook: userBook,
      changedBooks: [otherUserBook],
    );

    expect(events.whereType<ReplaceTab>(), isEmpty);
  });

  testWidgets('ספר רשמי אינו נטען מחדש גם בייבוא נתוני משתמש', (tester) async {
    final events = await reloadLibrary(
      tester,
      openBook: officialBook,
      changedBooks: [officialBook],
      userContentChanged: true,
    );

    expect(events.whereType<ReplaceTab>(), isEmpty);
  });

  group('רענון ספר אישי מתפריט הקורא (issue #1535)', () {
    final folder = p.join('ספרים', 'אישיים');
    const refreshLabel = 'רענון ספר אישי';

    TextBook bookAt(String extension) => TextBook(
      id: 5,
      title: 'ספר אישי',
      source: BookSource.user,
      filePath: p.join(folder, 'משנה', 'ספר אישי.$extension'),
    );

    Future<void> openMenu(WidgetTester tester) async {
      await tester.tap(find.byTooltip('עוד פעולות'));
      await tester.pumpAndSettle();
    }

    Future<void> refreshFromMenu(WidgetTester tester) async {
      await openMenu(tester);
      expect(find.text(refreshLabel), findsOneWidget);
      await tester.tap(find.text(refreshLabel));
      await _settleRealAsync(tester);
    }

    Future<void> hideSnack(WidgetTester tester) async {
      UiSnack.hide();
      await tester.pump(const Duration(seconds: 1));
    }

    for (final extension in ['txt', 'docx']) {
      testWidgets(
        'פעולת התפריט סורקת את תיקיית קובץ $extension ומדווחת הצלחה',
        (
          tester,
        ) async {
          final scannedFolders = <String?>[];
          final refreshes = <RefreshLibrary>[];
          final libraryBloc = _TestLibraryBloc();
          final book = bookAt(extension);
          final customFolders = CustomFoldersBloc(
            addLibraryEvent: (event) => refreshes.add(event as RefreshLibrary),
            loadFolders: () => [
              CustomFolder(path: folder, addedAt: DateTime(2026)),
            ],
            syncFolders: (folders, {String? onlyFolderPath}) async {
              scannedFolders.add(onlyFolderPath);
              return const FileSyncResult(updatedBooks: 1, updatedBookIds: [5]);
            },
          );
          // ההתנגשות חוסמת רק את F5, לא את פעולת התפריט.
          await Settings.setValue('key-shortcut-open-library-browser', 'f5');
          final tabs = await pumpReader(
            tester,
            book,
            libraryBloc: libraryBloc,
            customFoldersBloc: customFolders,
            content: List.generate(150, (index) => 'שורה $index'),
          );
          final oldTab = tabs.state.currentTab as TextBookTab;
          final landing = oldTab.lines.jumpToLine(30);
          await tester.pumpAndSettle();
          await landing;
          await _settleRealAsync(tester);
          expect(oldTab.lines.captureAnchor()?.line, 30);

          await refreshFromMenu(tester);

          expect(scannedFolders, [folder]);
          expect(refreshes.single.changedBookKeys, {BookIdentity.keyOf(book)});
          expect(
            find.text(SettingsMessages.customFolderScanDone(0, 1)),
            findsOneWidget,
          );
          final library = Library(categories: const []);
          libraryBloc.emitForTest(
            LibraryState(library: library, isLoading: true),
          );
          libraryBloc.emitForTest(
            LibraryState(library: library, changedBooksToIndex: [book]),
          );
          await _settleRealAsync(tester);
          final replacement = tabs.events.whereType<ReplaceTab>().single;
          expect(replacement.oldTab, same(oldTab));
          expect((replacement.newTab as TextBookTab).index, 30);
          await hideSnack(tester);
        },
      );
    }

    for (final firstFromKeyboard in [false, true]) {
      testWidgets(
        'בקשה פעילה משותפת לתפריט ול־F5: התחלה ${firstFromKeyboard ? "במקלדת" : "בתפריט"}',
        (
          tester,
        ) async {
          final firstScan = Completer<FileSyncResult>();
          var scans = 0;
          final customFolders = CustomFoldersBloc(
            addLibraryEvent: (_) {},
            loadFolders: () => [
              CustomFolder(path: folder, addedAt: DateTime(2026)),
            ],
            syncFolders: (folders, {String? onlyFolderPath}) {
              scans++;
              return scans == 1
                  ? firstScan.future
                  : Future.value(const FileSyncResult());
            },
          );
          await pumpReader(
            tester,
            bookAt('txt'),
            libraryBloc: _TestLibraryBloc(),
            customFoldersBloc: customFolders,
          );
          if (firstFromKeyboard) {
            await tester.sendKeyEvent(LogicalKeyboardKey.f5);
            await _settleRealAsync(tester);
          } else {
            await refreshFromMenu(tester);
          }
          await tester.sendKeyEvent(LogicalKeyboardKey.f5);
          await tester.sendKeyEvent(LogicalKeyboardKey.f5);
          await _settleRealAsync(tester);
          await openMenu(tester);
          await tester.tap(find.text(refreshLabel));
          await _settleRealAsync(tester);
          expect(scans, 1);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();

          firstScan.complete(const FileSyncResult());
          await _settleRealAsync(tester);
          expect(
            find.text(SettingsMessages.customFolderScanNoNewBooks),
            findsOneWidget,
          );
          await hideSnack(tester);
          await refreshFromMenu(tester);
          expect(scans, 2);
          await hideSnack(tester);
        },
      );
    }

    testWidgets('תוצאת סריקת רקע אינה מסיימת את פעולת התפריט', (tester) async {
      final background = Completer<FileSyncResult>();
      final targeted = Completer<FileSyncResult>();
      var targetedScans = 0;
      final customFolders = CustomFoldersBloc(
        addLibraryEvent: (_) {},
        loadFolders: () => [
          CustomFolder(path: folder, addedAt: DateTime(2026)),
        ],
        syncFolders: (folders, {String? onlyFolderPath}) {
          if (onlyFolderPath == null) return background.future;
          targetedScans++;
          return targeted.future;
        },
      );
      await pumpReader(
        tester,
        bookAt('docx'),
        libraryBloc: _TestLibraryBloc(),
        customFoldersBloc: customFolders,
      );
      customFolders.add(const RescanCustomFolders());
      await _settleRealAsync(tester);
      await refreshFromMenu(tester);
      background.complete(const FileSyncResult(addedBooks: 3));
      await _settleRealAsync(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.f5);
      await _settleRealAsync(tester);
      expect(targetedScans, 1);
      expect(
        find.text(SettingsMessages.customFolderScanDone(3, 0)),
        findsNothing,
      );

      targeted.completeError(const FileSystemException('locked'));
      await _settleRealAsync(tester);
      expect(
        find.text(SettingsMessages.customFolderSyncFailed),
        findsOneWidget,
      );
      await hideSnack(tester);
      await openMenu(tester);
      expect(find.text(refreshLabel), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    });

    testWidgets('רענון אישי אינו מופיע בתפריט של ספר רשמי', (tester) async {
      await pumpReader(tester, officialBook, libraryBloc: _TestLibraryBloc());
      await openMenu(tester);
      expect(find.text(refreshLabel), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    });

    for (final width in [360.0, 1200.0]) {
      for (final (seed, brightness) in [
        (AppSeedColors.defaultLight, Brightness.light),
        (AppSeedColors.defaultLight, Brightness.dark),
        (AppSeedColors.white, Brightness.light),
      ]) {
        testWidgets(
          'פריט רענון ב־RTL ברוחב $width, ערכה $seed/$brightness וטקסט ×1.3',
          (
            tester,
          ) async {
            await pumpReader(
              tester,
              bookAt('txt'),
              libraryBloc: _TestLibraryBloc(),
              size: Size(width, 900),
              textScaler: const TextScaler.linear(1.3),
              theme: AppThemeData.light(
                AppThemeData.createColorScheme(seed, brightness),
                compactMenuMode: false,
                variant: AppThemeVariant.ofSeed(seed),
              ),
            );
            await openMenu(tester);
            expect(find.text(refreshLabel), findsOneWidget);
            expect(tester.takeException(), isNull);
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
            await tester.pumpAndSettle();
          },
        );
      }
    }

    testWidgets('פעולת תפריט שנשמרה לפני סגירת הקורא אינה מתחילה סריקה אחריו', (
      tester,
    ) async {
      var scans = 0;
      final customFolders = CustomFoldersBloc(
        addLibraryEvent: (_) {},
        loadFolders: () => [
          CustomFolder(path: folder, addedAt: DateTime(2026)),
        ],
        syncFolders: (folders, {String? onlyFolderPath}) async {
          scans++;
          return const FileSyncResult();
        },
      );
      await pumpReader(
        tester,
        bookAt('txt'),
        libraryBloc: _TestLibraryBloc(),
        customFoldersBloc: customFolders,
      );
      final refresh = tester
          .widgetList<ResponsiveActionBar>(find.byType(ResponsiveActionBar))
          .expand((bar) => bar.alwaysInMenu ?? const <ActionButtonData>[])
          .singleWhere((action) => action.tooltip == refreshLabel)
          .onPressed!;
      await tester.pumpWidget(const SizedBox.shrink());
      refresh();
      await _settleRealAsync(tester);
      expect(scans, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('סיום סריקה אחרי סגירת הקורא אינו מעדכן widget שפורק', (
      tester,
    ) async {
      final scan = Completer<FileSyncResult>();
      final customFolders = CustomFoldersBloc(
        addLibraryEvent: (_) {},
        loadFolders: () => [
          CustomFolder(path: folder, addedAt: DateTime(2026)),
        ],
        syncFolders: (folders, {String? onlyFolderPath}) => scan.future,
      );
      await pumpReader(
        tester,
        bookAt('txt'),
        libraryBloc: _TestLibraryBloc(),
        customFoldersBloc: customFolders,
      );
      await refreshFromMenu(tester);
      await tester.pumpWidget(const SizedBox.shrink());
      scan.complete(const FileSyncResult());
      await _settleRealAsync(tester);
      expect(tester.takeException(), isNull);
    });
  });

  group('F5 מרענן ספר אישי פתוח (issue #5296)', () {
    final folder = p.join('ספרים', 'אישיים');
    late List<String?> scannedFolders;
    late List<RefreshLibrary> refreshes;

    /// ההודעה נשארת עם טיימר; מסתירים לפני פירוק העץ.
    Future<void> hideSnack(WidgetTester tester) async {
      UiSnack.hide();
      await tester.pump(const Duration(seconds: 1));
    }

    Future<void> pressF5(WidgetTester tester, TextBook openBook) async {
      scannedFolders = [];
      refreshes = [];
      final customFolders = CustomFoldersBloc(
        addLibraryEvent: (event) => refreshes.add(event as RefreshLibrary),
        loadFolders: () => [
          CustomFolder(path: folder, addedAt: DateTime(2026)),
        ],
        syncFolders: (folders, {String? onlyFolderPath}) async {
          scannedFolders.add(onlyFolderPath);
          return const FileSyncResult(updatedBooks: 1, updatedBookIds: [5]);
        },
      );
      await pumpReader(
        tester,
        openBook,
        libraryBloc: _TestLibraryBloc(),
        customFoldersBloc: customFolders,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.f5);
      await _settleRealAsync(tester);
    }

    testWidgets('סורק את תיקיית הספר, והרענון מסמן את הספר כשהשתנה', (
      tester,
    ) async {
      await pressF5(
        tester,
        TextBook(
          id: 5,
          title: 'ספר אישי',
          source: BookSource.user,
          filePath: p.join(folder, 'משנה', 'ספר אישי.docx'),
        ),
      );

      expect(scannedFolders, [folder]);
      expect(refreshes.single.changedBookKeys, {
        BookIdentity.keyOf(userBook),
      });
      await hideSnack(tester);
    });

    testWidgets('מציג את תוצאת הסריקה של F5 ולא של סריקה שכבר רצה', (
      tester,
    ) async {
      final background = Completer<FileSyncResult>();
      final targeted = Completer<FileSyncResult>();
      final customFolders = CustomFoldersBloc(
        addLibraryEvent: (_) {},
        loadFolders: () => [
          CustomFolder(path: folder, addedAt: DateTime(2026)),
        ],
        syncFolders: (folders, {String? onlyFolderPath}) =>
            onlyFolderPath == null ? background.future : targeted.future,
      );
      await pumpReader(
        tester,
        TextBook(
          id: 5,
          title: 'ספר אישי',
          source: BookSource.user,
          filePath: p.join(folder, 'ספר אישי.docx'),
        ),
        libraryBloc: _TestLibraryBloc(),
        customFoldersBloc: customFolders,
      );
      // סריקת רקע שעדיין רצה בזמן ההקשה.
      customFolders.add(const RescanCustomFolders());
      await _settleRealAsync(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.f5);
      await _settleRealAsync(tester);

      background.complete(
        const FileSyncResult(addedBooks: 3, updatedBookIds: []),
      );
      await _settleRealAsync(tester);
      targeted.completeError(const FileSystemException('locked'));
      await _settleRealAsync(tester);

      expect(
        find.text(SettingsMessages.customFolderScanDone(3, 0)),
        findsNothing,
      );
      expect(
        find.text(SettingsMessages.customFolderSyncFailed),
        findsOneWidget,
      );
      await hideSnack(tester);
    });

    testWidgets('ספר מהספרייה הרשמית אינו נסרק', (tester) async {
      await pressF5(tester, officialBook);

      expect(scannedFolders, isEmpty);
    });

    testWidgets('F5 שכבר הוגדר לפתיחת הספרייה אינו סורק ספר אישי', (
      tester,
    ) async {
      await Settings.setValue('key-shortcut-open-library-browser', 'f5');
      await pressF5(tester, userBook);

      expect(scannedFolders, isEmpty);
    });
  });
}

Future<void> _settleRealAsync(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
  }
}

TextBookLoaded _loadedState(
  TextBook book, {
  List<String> content = const ['שורה א', 'שורה ב'],
}) {
  return TextBookLoaded(
    book: book,
    showLeftPane: false,
    content: content,
    fontSize: 18,
    showSplitView: false,
    activeCommentators: const [],
    commentatorGroups: const [],
    availableCommentators: const [],
    links: const <Link>[],
    visibleLinks: const <Link>[],
    linksByLine: const {},
    tableOfContents: [TocEntry(text: 'פרק', index: 0)],
    removeNikud: false,
    removePunctuation: false,
    visibleIndices: const [0],
    selectedIndex: 0,
    searchText: '',
    currentTitle: 'פרק',
    searchMode: SearchMode.exact,
  );
}

class _TestTextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _TestTextBookBloc(super.initialState) {
    on<TextBookEvent>((event, emit) {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestTabsBloc extends Cubit<TabsState> implements TabsBloc {
  _TestTabsBloc(super.initialState);

  final List<TabsEvent> events = [];

  @override
  void add(TabsEvent event) => events.add(event);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestLibraryBloc extends Cubit<LibraryState> implements LibraryBloc {
  _TestLibraryBloc() : super(const LibraryState());

  void emitForTest(LibraryState state) => emit(state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestBookmarkBloc extends Cubit<BookmarkState> implements BookmarkBloc {
  _TestBookmarkBloc() : super(BookmarkState.initial());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestHistoryBloc extends Cubit<HistoryState> implements HistoryBloc {
  _TestHistoryBloc() : super(HistoryInitial());

  @override
  void add(HistoryEvent event) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestNavigationBloc extends Cubit<NavigationState>
    implements NavigationBloc {
  _TestNavigationBloc()
    : super(const NavigationState(currentScreen: Screen.reading));

  @override
  void add(NavigationEvent event) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeShamorZachorDataProvider extends ShamorZachorDataProvider {
  @override
  bool get hasData => false;

  @override
  Future<void> ensureLoaded() async {}
}

class _FakeShamorZachorProgressProvider extends ShamorZachorProgressProvider {
  @override
  Future<void> ensureLoaded() async {}
}
