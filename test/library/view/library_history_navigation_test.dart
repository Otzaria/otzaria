import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/view/grid_items.dart';
import 'package:otzaria/library/view/library_breadcrumb_bar.dart';
import 'package:otzaria/library/view/library_browser.dart';
import 'package:otzaria/widgets/controls/bar_button.dart';
import 'package:otzaria/library_update/bloc/library_update_bloc.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/services/custom_folders/bloc/custom_folders_bloc.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:provider/provider.dart';

import '../../test_helpers/memory_cache_provider.dart';

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _MockNavigationBloc extends MockBloc<NavigationEvent, NavigationState>
    implements NavigationBloc {}

class _MockLibraryUpdateBloc
    extends MockBloc<LibraryUpdateEvent, LibraryUpdateState>
    implements LibraryUpdateBloc {}

class _StubCalendarCubit extends Cubit<CalendarState> implements CalendarCubit {
  _StubCalendarCubit(super.initialState);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Category _folder(String title, {List<Book> books = const []}) => Category(
  title: title,
  description: '',
  shortDescription: '',
  order: 1,
  subCategories: [],
  books: List.of(books),
  parent: null,
);

/// היסטוריית ביקורים בספרייה: כפתורים, לחצני הצד של העכבר והחלקה במשטח מגע
/// (issues #4012, #5078).
void main() {
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  late Library library;
  late Category halacha;
  late Category tanach;
  late LibraryBloc bloc;

  Future<void> pump(
    WidgetTester tester, {
    String? viewMode,
    TextDirection direction = TextDirection.rtl,
  }) async {
    halacha = _folder(
      'הלכה',
      books: [TextBook(title: 'שולחן ערוך', author: 'יוסף קארו')],
    );
    tanach = _folder('תנ״ך', books: [TextBook(title: 'בראשית')]);
    library = Library(categories: [tanach, halacha]);
    for (final c in library.subCategories) {
      c.parent = library;
    }
    bloc = LibraryBloc()
      ..emit(LibraryState(library: library, currentCategory: library));

    final settingsBloc = _MockSettingsBloc();
    final navigationBloc = _MockNavigationBloc();
    final updateBloc = _MockLibraryUpdateBloc();
    final calendarCubit = _StubCalendarCubit(CalendarState.initial());
    whenListen(
      settingsBloc,
      const Stream<SettingsState>.empty(),
      initialState: SettingsState.initial().copyWith(libraryViewMode: viewMode),
    );
    whenListen(
      navigationBloc,
      const Stream<NavigationState>.empty(),
      initialState: const NavigationState(currentScreen: Screen.library),
    );
    whenListen(
      updateBloc,
      const Stream<LibraryUpdateState>.empty(),
      initialState: const LibraryUpdateState(),
    );

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1400, 900);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      tester.view.reset();
      await settingsBloc.close();
      await navigationBloc.close();
      await updateBloc.close();
      await calendarCubit.close();
    });

    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) =>
            Directionality(textDirection: direction, child: child!),
        home: MultiProvider(
          providers: [
            Provider<FocusRepository>.value(value: FocusRepository()),
            BlocProvider<LibraryBloc>(create: (_) => bloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<NavigationBloc>.value(value: navigationBloc),
            BlocProvider<LibraryUpdateBloc>.value(value: updateBloc),
            BlocProvider<CalendarCubit>.value(value: calendarCubit),
            BlocProvider<CustomFoldersBloc>(
              create: (_) => CustomFoldersBloc(addLibraryEvent: (_) {}),
            ),
          ],
          child: const LibraryBrowser(),
        ),
      ),
    );
    await tester.pump();
    // כפתור הדף היומי גולש עם CalendarState מדומה — לא נושא הבדיקה.
    tester.takeException();
  }

  final backButton = find.byKey(const ValueKey('library-history-back'));
  final forwardButton = find.byKey(const ValueKey('library-history-forward'));

  bool enabled(WidgetTester tester, Finder button) =>
      tester.widget<BarButton>(button).onPressed != null;

  Future<void> navigateTo(WidgetTester tester, Category category) async {
    bloc.add(NavigateToCategory(category));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('לחיצות חזרה רצופות לפני עיבוד האירועים שומרות קדימה', (
    tester,
  ) async {
    await pump(tester);
    await navigateTo(tester, halacha);
    await navigateTo(tester, tanach);
    final center = tester.getCenter(find.byType(MyGridView));
    final pointer = TestPointer(24, PointerDeviceKind.mouse, 24);
    for (var i = 0; i < 2; i++) {
      tester.binding.handlePointerEvent(
        pointer.down(center, buttons: kBackMouseButton),
      );
      tester.binding.handlePointerEvent(pointer.up());
    }
    await settle(tester);
    expect(bloc.state.currentCategory, same(library));
    expect(enabled(tester, forwardButton), isTrue);
    expect(enabled(tester, backButton), isFalse);
    for (var i = 0; i < 2; i++) {
      tester.binding.handlePointerEvent(
        pointer.down(center, buttons: kForwardMouseButton),
      );
      tester.binding.handlePointerEvent(pointer.up());
    }
    await settle(tester);
    expect(bloc.state.currentCategory, same(tanach));
    expect(enabled(tester, forwardButton), isFalse);
    expect(enabled(tester, backButton), isTrue);
  });

  testWidgets('כפתורי חזרה וקדימה עוברים בין התיקיות שבוקרו', (tester) async {
    await pump(tester);
    expect(enabled(tester, backButton), isFalse);
    expect(enabled(tester, forwardButton), isFalse);

    await navigateTo(tester, halacha);
    await navigateTo(tester, tanach);
    expect(enabled(tester, backButton), isTrue);
    expect(
      tester.widget<BarButton>(backButton).tooltip,
      contains('הלכה'),
    );

    await tester.tap(backButton);
    await settle(tester);
    expect(bloc.state.currentCategory, same(halacha));
    expect(enabled(tester, forwardButton), isTrue);

    await tester.tap(backButton);
    await settle(tester);
    expect(bloc.state.currentCategory, same(library));
    expect(enabled(tester, backButton), isFalse);

    await tester.tap(forwardButton);
    await settle(tester);
    expect(bloc.state.currentCategory, same(halacha));

    // ניווט חדש מבטל את מסלול הקדימה.
    await navigateTo(tester, library);
    expect(enabled(tester, forwardButton), isFalse);
    expect(enabled(tester, backButton), isTrue);
  });

  testWidgets('חזרה מדלגת על תיקייה שנמחקה מהספרייה', (tester) async {
    await pump(tester);
    await navigateTo(tester, halacha);
    await navigateTo(tester, tanach);
    library.subCategories.remove(halacha);

    await tester.tap(backButton);
    await settle(tester);
    expect(bloc.state.currentCategory, same(library));
  });

  testWidgets('חזרה למחבר מאפסת את שדה החיפוש ואת ההקלדה הממתינה', (
    tester,
  ) async {
    await pump(tester);
    await navigateTo(tester, halacha);
    bloc.add(const ShowAuthorBooks('יוסף קארו'));
    await settle(tester);
    await navigateTo(tester, tanach);
    expect(tester.widget<BarButton>(backButton).tooltip, contains('יוסף קארו'));

    final searchField = find.byType(EditableText);
    await tester.enterText(searchField, 'בראשית');
    await tester.pump();
    await tester.tap(backButton);
    await settle(tester);

    expect(bloc.state.currentCategory, same(halacha));
    expect(bloc.state.activeAuthorFilter, 'יוסף קארו');
    expect(bloc.state.searchResults?.single.title, 'שולחן ערוך');
    expect(tester.widget<EditableText>(searchField).controller.text, isEmpty);
    expect(tester.widget<BarButton>(forwardButton).tooltip, contains('תנ״ך'));
  });

  testWidgets('לחצני הצד של העכבר חוזרים וממשיכים', (tester) async {
    await pump(tester);
    await navigateTo(tester, halacha);
    final center = tester.getCenter(find.byType(MyGridView));

    Future<void> click(int buttons) async {
      final gesture = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: buttons,
      );
      await gesture.down(center);
      await gesture.up();
      await settle(tester);
    }

    await click(kBackMouseButton);
    expect(bloc.state.currentCategory, same(library));
    await click(kForwardMouseButton);
    expect(bloc.state.currentCategory, same(halacha));
  });

  testWidgets('החלקה אופקית בשתי אצבעות מנווטת פעם אחת, ואנכית לא', (
    tester,
  ) async {
    await pump(tester);
    await navigateTo(tester, halacha);
    await navigateTo(tester, tanach);
    final center = tester.getCenter(find.byType(MyGridView));
    final pointer = TestPointer(1, PointerDeviceKind.trackpad);

    Future<void> swipe(List<Offset> pans) async {
      await tester.sendEventToBinding(pointer.panZoomStart(center));
      for (final pan in pans) {
        await tester.sendEventToBinding(
          pointer.panZoomUpdate(center, pan: pan),
        );
      }
      await tester.sendEventToBinding(pointer.panZoomEnd());
      await settle(tester);
    }

    await swipe(const [Offset(0, 40), Offset(5, 160), Offset(10, 300)]);
    expect(bloc.state.currentCategory, same(tanach));

    // אצבעות ימינה = חזרה; המשך התנועה באותה מחווה אינו מנווט שוב.
    await swipe(const [Offset(40, 2), Offset(120, 5), Offset(260, 8)]);
    expect(bloc.state.currentCategory, same(halacha));

    await swipe(const [Offset(-50, 0), Offset(-150, 4), Offset(-300, 6)]);
    expect(bloc.state.currentCategory, same(tanach));
  });

  testWidgets('החלקה על נתיב התיקיות אינה מנווטת, ואחריה החלקה רגילה כן', (
    tester,
  ) async {
    await pump(tester);
    await navigateTo(tester, halacha);
    await navigateTo(tester, tanach);
    final pointer = TestPointer(1, PointerDeviceKind.trackpad);

    Future<void> swipeRight(Offset at) async {
      await tester.sendEventToBinding(pointer.panZoomStart(at));
      await tester.sendEventToBinding(
        pointer.panZoomUpdate(at, pan: const Offset(260, 4)),
      );
      await tester.sendEventToBinding(pointer.panZoomEnd());
      await settle(tester);
    }

    await swipeRight(tester.getCenter(find.byType(LibraryBreadcrumbBar)));
    expect(bloc.state.currentCategory, same(tanach));

    await swipeRight(tester.getCenter(find.byType(MyGridView)));
    expect(bloc.state.currentCategory, same(halacha));
  });

  for (final scenario
      in <String, List<({Offset pan, double scale, double rotation})>>{
        'צביטה לפני סף ההחלקה': [
          (pan: const Offset(40, 0), scale: 1.2, rotation: 0),
          (pan: const Offset(160, 0), scale: 1.2, rotation: 0),
        ],
        'צביטה אחרי סף ההחלקה': [
          (pan: const Offset(100, 0), scale: 1, rotation: 0),
          (pan: const Offset(160, 0), scale: 1.2, rotation: 0),
        ],
        'צביטה שחזרה לגודל המקורי': [
          (pan: const Offset(40, 0), scale: 0.8, rotation: 0),
          (pan: const Offset(160, 0), scale: 1, rotation: 0),
        ],
        'סיבוב לפני סף ההחלקה': [
          (pan: const Offset(40, 0), scale: 1, rotation: 0.15),
          (pan: const Offset(160, 0), scale: 1, rotation: 0.15),
        ],
        'סיבוב אחרי סף ההחלקה': [
          (pan: const Offset(100, 0), scale: 1, rotation: 0),
          (pan: const Offset(160, 0), scale: 1, rotation: 0.15),
        ],
        'סיבוב שחזר לזווית המקורית': [
          (pan: const Offset(40, 0), scale: 1, rotation: 0.15),
          (pan: const Offset(160, 0), scale: 1, rotation: 0),
        ],
      }.entries) {
    testWidgets('${scenario.key} אינו מנווט, והמחווה הבאה נשמרת', (
      tester,
    ) async {
      await pump(tester);
      await navigateTo(tester, halacha);
      await navigateTo(tester, tanach);
      final center = tester.getCenter(find.byType(MyGridView));
      final pointer = TestPointer(32, PointerDeviceKind.trackpad);

      await tester.sendEventToBinding(pointer.panZoomStart(center));
      for (final step in scenario.value) {
        await tester.sendEventToBinding(
          pointer.panZoomUpdate(
            center,
            pan: step.pan,
            scale: step.scale,
            rotation: step.rotation,
          ),
        );
      }
      await tester.sendEventToBinding(pointer.panZoomEnd());
      await settle(tester);
      expect(bloc.state.currentCategory, same(tanach));

      await tester.sendEventToBinding(pointer.panZoomStart(center));
      await tester.sendEventToBinding(
        pointer.panZoomUpdate(center, pan: const Offset(160, 0)),
      );
      await tester.sendEventToBinding(
        pointer.panZoomUpdate(center, pan: const Offset(280, 0)),
      );
      await tester.sendEventToBinding(pointer.panZoomEnd());
      await settle(tester);
      expect(bloc.state.currentCategory, same(halacha));
    });
  }

  for (final viewMode in ['grid', 'list']) {
    for (final direction in TextDirection.values) {
      testWidgets(
        'pan נקי עם רעש scale זעיר מנווט בסיום: $viewMode $direction',
        (
          tester,
        ) async {
          await pump(tester, viewMode: viewMode, direction: direction);
          await navigateTo(tester, halacha);
          await navigateTo(tester, tanach);
          final center = tester.getCenter(find.byType(LibraryBrowser));
          final pointer = TestPointer(41, PointerDeviceKind.trackpad);
          await tester.sendEventToBinding(pointer.panZoomStart(center));
          await tester.sendEventToBinding(
            pointer.panZoomUpdate(
              center,
              pan: const Offset(100, 0),
              scale: 1.0005,
            ),
          );
          await settle(tester);
          expect(bloc.state.currentCategory, same(tanach));

          await tester.sendEventToBinding(
            pointer.panZoomUpdate(
              center,
              pan: const Offset(280, 2),
              scale: 1.0004,
            ),
          );
          await tester.sendEventToBinding(pointer.panZoomEnd());
          await settle(tester);
          expect(bloc.state.currentCategory, same(halacha));
        },
      );
    }
  }

  for (final ending in [const Offset(30, 0), const Offset(120, 200)]) {
    testWidgets('מחווה שהסתיימה ללא כוונה אופקית אינה מנווטת: $ending', (
      tester,
    ) async {
      await pump(tester);
      await navigateTo(tester, halacha);
      await navigateTo(tester, tanach);
      final center = tester.getCenter(find.byType(MyGridView));
      final pointer = TestPointer(42, PointerDeviceKind.trackpad);
      await tester.sendEventToBinding(pointer.panZoomStart(center));
      await tester.sendEventToBinding(
        pointer.panZoomUpdate(center, pan: const Offset(100, 0)),
      );
      await tester.sendEventToBinding(
        pointer.panZoomUpdate(center, pan: ending),
      );
      await tester.sendEventToBinding(pointer.panZoomEnd());
      await settle(tester);
      expect(bloc.state.currentCategory, same(tanach));
    });
  }

  testWidgets('מחווה חדשה מתחילה נקי וסיום ישן אינו מנווט', (
    tester,
  ) async {
    await pump(tester);
    await navigateTo(tester, halacha);
    await navigateTo(tester, tanach);
    final center = tester.getCenter(find.byType(MyGridView));
    final previous = TestPointer(43, PointerDeviceKind.trackpad);
    await tester.sendEventToBinding(previous.panZoomStart(center));
    await tester.sendEventToBinding(
      previous.panZoomUpdate(center, pan: const Offset(160, 0)),
    );
    final next = TestPointer(44, PointerDeviceKind.trackpad);
    await tester.sendEventToBinding(next.panZoomStart(center));
    await tester.sendEventToBinding(next.panZoomEnd());
    await settle(tester);
    expect(bloc.state.currentCategory, same(tanach));

    await tester.sendEventToBinding(next.panZoomStart(center));
    await tester.sendEventToBinding(
      next.panZoomUpdate(center, pan: const Offset(160, 0)),
    );
    await tester.sendEventToBinding(previous.panZoomEnd());
    await settle(tester);
    expect(bloc.state.currentCategory, same(tanach));

    await tester.sendEventToBinding(next.panZoomEnd());
    await settle(tester);
    expect(bloc.state.currentCategory, same(halacha));
  });
}
