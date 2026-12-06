import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/focus_repository.dart';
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
import 'package:otzaria/widgets/controls/bar_button.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/services/custom_folders/bloc/custom_folders_bloc.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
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

/// כפתור עדכון הספרייה בסרגל בזמן "בודק עדכונים": הספינר במקום האייקון
/// הוא החיווי, ואין רקע של מצב נבחר שלא היה לכפתור במנוחה (issue #6787).
void main() {
  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  for (final brightness in Brightness.values) {
    testWidgets('בבדיקת עדכוני ספרייה אין רקע לכפתור: ${brightness.name}', (
      tester,
    ) async {
      final library = Library(categories: []);
      final libraryBloc = _LibraryBloc();
      final settingsBloc = _SettingsBloc();
      final navigationBloc = _NavigationBloc();
      final updatesBloc = _LibraryUpdateBloc();
      final updateStates = StreamController<LibraryUpdateState>();
      final calendarCubit = _CalendarCubit();
      final foldersBloc = CustomFoldersBloc(
        addLibraryEvent: (_) {},
        loadFolders: () => [],
        syncFolders: (_, {String? onlyFolderPath}) async =>
            throw StateError('No personal folders should be synchronized'),
      );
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
        ),
      );
      whenListen(
        navigationBloc,
        const Stream<NavigationState>.empty(),
        initialState: const NavigationState(currentScreen: Screen.library),
      );
      whenListen(
        updatesBloc,
        updateStates.stream,
        initialState: const LibraryUpdateState(),
      );
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 900);
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        tester.view.reset();
        await foldersBloc.close();
        await updateStates.close();
        await libraryBloc.close();
        await settingsBloc.close();
        await navigationBloc.close();
        await updatesBloc.close();
        await calendarCubit.close();
      });
      final scheme = AppThemeData.createColorScheme(
        AppSeedColors.blue,
        brightness,
      );
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('he', 'IL'),
          supportedLocales: const [Locale('he', 'IL')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: brightness == Brightness.light
              ? AppThemeData.light(scheme, compactMenuMode: false)
              : AppThemeData.dark(scheme, compactMenuMode: false),
          home: MultiProvider(
            providers: [
              Provider<FocusRepository>.value(value: FocusRepository()),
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
      await tester.pump();

      final syncButton = find.descendant(
        of: find.byWidgetPredicate(
          (w) => w is BlocBuilder<LibraryUpdateBloc, LibraryUpdateState>,
        ),
        matching: find.byType(BarButton),
      );
      Color? background() => tester
          .widget<Material>(
            find
                .descendant(of: syncButton, matching: find.byType(Material))
                .first,
          )
          .color;

      expect(syncButton, findsOneWidget);
      final idle = background();

      updateStates.add(
        const LibraryUpdateState(
          status: LibraryUpdateStatus.checking,
          message: 'בודק עדכוני ספרייה',
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.byTooltip('בודק עדכוני ספרייה'), findsOneWidget);
      expect(background(), idle);
    });
  }
}
