import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/models/library_navigation_history.dart';
import 'package:otzaria/library/view/library_browser.dart';
import 'package:otzaria/library_update/bloc/library_update_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/services/custom_folders/bloc/custom_folders_bloc.dart';
import 'package:otzaria/settings/services/custom_folders/custom_folder.dart';
import 'package:otzaria/migration/sync/file_sync_service.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:provider/provider.dart';

import '../../test_helpers/memory_cache_provider.dart';

class _LibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {
  @override
  final navigationHistory = LibraryNavigationHistory();
}

class _SettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _NavigationBloc extends MockBloc<NavigationEvent, NavigationState>
    implements NavigationBloc {}

class _LibraryUpdateBloc
    extends MockBloc<LibraryUpdateEvent, LibraryUpdateState>
    implements LibraryUpdateBloc {}

class _CalendarCubit extends Cubit<CalendarState> implements CalendarCubit {
  _CalendarCubit() : super(CalendarState.initial());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  Future<List<LibraryEvent>> pumpLibrary(
    WidgetTester tester, {
    List<CustomFolder> folders = const [],
    Future<FileSyncResult> Function()? sync,
    void Function(CustomFoldersBloc bloc)? onFoldersBloc,
  }) async {
    final library = Library(categories: []);
    final libraryBloc = _LibraryBloc();
    final settingsBloc = _SettingsBloc();
    final navigationBloc = _NavigationBloc();
    final updatesBloc = _LibraryUpdateBloc();
    final calendarCubit = _CalendarCubit();
    final focusRepository = FocusRepository();
    final refreshEvents = <LibraryEvent>[];
    final foldersBloc = CustomFoldersBloc(
      addLibraryEvent: refreshEvents.add,
      loadFolders: () => folders,
      syncFolders: (_, {String? onlyFolderPath}) async => sync != null
          ? await sync()
          : throw StateError('No personal folders should be synchronized'),
    );
    onFoldersBloc?.call(foldersBloc);
    whenListen(
      libraryBloc,
      const Stream<LibraryState>.empty(),
      initialState: LibraryState(library: library, currentCategory: library),
    );
    whenListen(
      settingsBloc,
      const Stream<SettingsState>.empty(),
      initialState: SettingsState.initial().copyWith(
        libraryShowPreview: false,
        hebrewBooksPath: '',
      ),
    );
    whenListen(
      navigationBloc,
      const Stream<NavigationState>.empty(),
      initialState: const NavigationState(currentScreen: Screen.library),
    );
    whenListen(
      updatesBloc,
      const Stream<LibraryUpdateState>.empty(),
      initialState: const LibraryUpdateState(),
    );
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 900);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      tester.view.reset();
      await foldersBloc.close();
      await libraryBloc.close();
      await settingsBloc.close();
      await navigationBloc.close();
      await updatesBloc.close();
      await calendarCubit.close();
    });
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        locale: const Locale('he', 'IL'),
        supportedLocales: const [Locale('he', 'IL')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: MultiProvider(
          providers: [
            Provider<FocusRepository>.value(value: focusRepository),
            BlocProvider<LibraryBloc>.value(value: libraryBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<NavigationBloc>.value(value: navigationBloc),
            BlocProvider<LibraryUpdateBloc>.value(value: updatesBloc),
            BlocProvider<CalendarCubit>.value(value: calendarCubit),
            BlocProvider<CustomFoldersBloc>.value(value: foldersBloc),
          ],
          child: const Scaffold(body: LibraryBrowser()),
        ),
      ),
    );
    // בשולחן העבודה שדה החיפוש מקבל פוקוס בכל מעבר לספרייה
    // (main_window_screen), ולכן הקיצור מגיע למסך הספרייה.
    focusRepository.requestLibrarySearchFocus(selectAll: true);
    await tester.pump();
    return refreshEvents;
  }

  testWidgets('F5 במסך הספרייה טוען מחדש את הספרייה (issue #7370)', (
    tester,
  ) async {
    final refreshEvents = await pumpLibrary(tester);
    expect(refreshEvents, isEmpty);

    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await tester.pump();
    await tester.pump();

    expect(refreshEvents.whereType<RefreshLibrary>(), hasLength(1));
  });

  testWidgets('קיצור הרענון שהמשתמש הקצה פועל גם במסך הספרייה', (
    tester,
  ) async {
    await Settings.setValue<String>(
      ShortcutValidator.refreshBookKey,
      'ctrl+f5',
    );
    final refreshEvents = await pumpLibrary(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await tester.pump();
    expect(refreshEvents, isEmpty);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    await tester.pump();
    expect(refreshEvents.whereType<RefreshLibrary>(), hasLength(1));
  });

  testWidgets('F5 שהוקצה לפעולה אחרת לא מרענן את הספרייה', (tester) async {
    await Settings.setValue<String>('key-shortcut-open-tool-notes', 'f5');
    final refreshEvents = await pumpLibrary(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await tester.pump();
    await tester.pump();
    expect(refreshEvents, isEmpty);
  });

  group('סריקה שכבר רצה', () {
    late Completer<FileSyncResult> scan;
    late int scans;
    late CustomFoldersBloc foldersBloc;
    late List<LibraryEvent> refreshEvents;

    Future<void> pumpScanning(WidgetTester tester) async {
      scan = Completer<FileSyncResult>();
      scans = 0;
      refreshEvents = await pumpLibrary(
        tester,
        folders: [CustomFolder(path: '/personal', addedAt: DateTime(2026))],
        sync: () {
          scans++;
          return scan.future;
        },
        onFoldersBloc: (bloc) => foldersBloc = bloc,
      );
      // נרשם אחרי הניקוי של pumpLibrary ולכן רץ לפניו: סריקה פתוחה הייתה
      // מעכבת את סגירת ה-bloc.
      addTearDown(() {
        if (!scan.isCompleted) scan.complete(const FileSyncResult());
      });
    }

    Future<void> finishScan(WidgetTester tester) async {
      scan.complete(const FileSyncResult());
      await tester.pump();
      await tester.pump();
    }

    testWidgets('F5 נוסף בזמן הסריקה של F5 לא מתחיל סריקה נוספת', (
      tester,
    ) async {
      await pumpScanning(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.f5);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.f5);
      await tester.pump();
      expect(scans, 1);

      await finishScan(tester);
      expect(refreshEvents.whereType<RefreshLibrary>(), hasLength(1));
    });

    testWidgets('F5 בזמן סריקה שהתחילה בהגדרות לא מתחיל סריקה נוספת', (
      tester,
    ) async {
      await pumpScanning(tester);
      foldersBloc.add(const RescanCustomFolders());
      await tester.pump();
      expect(scans, 1);

      await tester.sendKeyEvent(LogicalKeyboardKey.f5);
      await tester.pump();
      expect(scans, 1);

      await finishScan(tester);
      expect(refreshEvents.whereType<RefreshLibrary>(), hasLength(1));
    });
  });

  testWidgets('F5 בתוך דיאלוג שנפתח מעל הספרייה לא מרענן אותה', (
    tester,
  ) async {
    final refreshEvents = await pumpLibrary(tester);
    unawaited(
      showDialog<void>(
        context: navigatorKey.currentContext!,
        builder: (_) => const AlertDialog(content: TextField(autofocus: true)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await tester.pump();
    await tester.pump();
    expect(refreshEvents, isEmpty);
  });
}
