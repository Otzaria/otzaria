import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/models/library_navigation_history.dart';
import 'package:otzaria/library/view/library_browser.dart';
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
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:provider/provider.dart';

import '../../test_helpers/memory_cache_provider.dart';

/// מסך הספרייה כשהצפיפות משתנה תוך כדי שימוש (חיפוש, תיקיות פתוחות, פוקוס),
/// עץ תיקיות עמוק בחלונית צרה, ושטחי הלחיצה של השורות במגע ובדסקטופ.

class _MockLibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {
  @override
  final navigationHistory = LibraryNavigationHistory();
}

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

ThemeData _theme(bool compact) => AppThemeData.light(
  AppThemeData.createColorScheme(AppSeedColors.defaultLight, Brightness.light),
  compactMenuMode: compact,
);

const _depth = 8;

/// שרשרת של [_depth] תיקיות מקוננות, ובכל אחת ספר בלי מחבר (השורה הנמוכה).
Library _library() {
  Category cat(String title, List<Category> subs, List<Book> books) => Category(
    title: title,
    description: '',
    shortDescription: '',
    order: 1,
    subCategories: subs,
    books: books,
    parent: null,
  );
  var inner = cat('רמה $_depth', [], [
    TextBook(title: 'ספר עמוק עם שם ארוך שלא נכנס בשורה אחת בחלונית צרה'),
  ]);
  for (var i = _depth - 1; i >= 1; i--) {
    final parent = cat('רמה $i', [inner], [TextBook(title: 'ספר רמה $i')]);
    inner.parent = parent;
    inner = parent;
  }
  final other = cat('חסידות', [], [TextBook(title: 'תניא')]);
  final library = Library(categories: [inner, other]);
  inner.parent = library;
  other.parent = library;
  return library;
}

/// המסך עם bloc-ים קבועים; [pump] חוזר מחליף ערכה, רוחב והגדלה במקום.
class _Host {
  _Host(this.tester, {String viewMode = 'list', Library? library})
    : library = library ?? _library() {
    whenListen(
      libraryBloc,
      const Stream<LibraryState>.empty(),
      initialState: LibraryState(
        library: this.library,
        currentCategory: this.library,
      ),
    );
    whenListen(
      settingsBloc,
      const Stream<SettingsState>.empty(),
      initialState: SettingsState.initial().copyWith(
        libraryViewMode: viewMode,
      ),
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
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      tester.view.reset();
      await libraryBloc.close();
      await settingsBloc.close();
      await navigationBloc.close();
      await updateBloc.close();
      await calendarCubit.close();
    });
  }

  final WidgetTester tester;
  final Library library;
  final libraryBloc = _MockLibraryBloc();
  final settingsBloc = _MockSettingsBloc();
  final navigationBloc = _MockNavigationBloc();
  final updateBloc = _MockLibraryUpdateBloc();
  final calendarCubit = _StubCalendarCubit(CalendarState.initial());
  final focusRepository = FocusRepository();

  Future<void> pump({
    required bool compact,
    Size size = const Size(1400, 900),
    double textScale = 1,
    TextDirection direction = TextDirection.rtl,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    await tester.pumpWidget(
      MaterialApp(
        themeAnimationDuration: Duration.zero,
        theme: _theme(compact),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: Directionality(textDirection: direction, child: child!),
        ),
        home: MultiProvider(
          providers: [
            Provider<FocusRepository>.value(value: focusRepository),
            BlocProvider<LibraryBloc>.value(value: libraryBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<NavigationBloc>.value(value: navigationBloc),
            BlocProvider<LibraryUpdateBloc>.value(value: updateBloc),
            BlocProvider<CalendarCubit>.value(value: calendarCubit),
            BlocProvider<CustomFoldersBloc>(
              create: (_) => CustomFoldersBloc(addLibraryEvent: (_) {}),
            ),
          ],
          child: const Material(child: LibraryBrowser()),
        ),
      ),
    );
    await tester.pump();
    // כפתור הדף היומי גולש עם CalendarState מדומה — לא נושא הבדיקה.
    tester.takeException();
  }

  Future<void> expandAll() async {
    for (var i = 1; i <= _depth; i++) {
      final folder = find.text('רמה $i');
      await tester.ensureVisible(folder);
      await tester.tap(folder);
      await tester.pumpAndSettle();
      tester.takeException();
    }
  }
}

Rect _row(WidgetTester tester, String title) => tester.getRect(
  find.ancestor(of: find.text(title), matching: find.byType(InkWell)).first,
);

void main() {
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  for (final (from, to) in [(false, true), (true, false)]) {
    testWidgets('החלפה ${from ? 'ממצומצם לרגיל' : 'מרגיל למצומצם'}: התיקיות '
        'הפתוחות, טקסט החיפוש והפוקוס נשמרים', (tester) async {
      final host = _Host(tester);
      await host.pump(compact: from);
      final state = tester.state(find.byType(LibraryBrowser));
      await host.expandAll();
      expect(find.text('ספר רמה 5'), findsOneWidget);

      final field = find.byType(EditableText).first;
      await tester.tap(field);
      await tester.enterText(field, 'תנ');
      await tester.pump();
      tester.takeException();
      final focus = tester.widget<EditableText>(field).focusNode;
      expect(focus.hasFocus, isTrue);

      await host.pump(compact: to);
      await tester.pump(const Duration(seconds: 1));
      tester.takeException();

      expect(
        identical(tester.state(find.byType(LibraryBrowser)), state),
        isTrue,
      );
      expect(find.text('ספר רמה 5'), findsOneWidget);
      expect(tester.widget<EditableText>(field).controller.text, 'תנ');
      expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
    });
  }

  // DESIGN_SYSTEM §2.5.6: 40 בדסקטופ, 48 במגע. השורה הרגילה היא 42, ולכן גם
  // במצומצם אין סיבה לרדת מתחת ל-40 (כמו NavTreeTile).
  for (final platform in [TargetPlatform.windows, TargetPlatform.android]) {
    testWidgets(
      'מצומצם: שורות הרשימה לא יורדות מתחת ל-40 (${platform.name})',
      (tester) async {
        final host = _Host(tester);
        await host.pump(compact: false);
        await host.expandAll();
        await host.pump(compact: true);
        final folder = _row(tester, 'רמה 2').height;
        final book = _row(tester, 'ספר רמה 2').height;
        expect(folder, greaterThanOrEqualTo(40));
        expect(book, greaterThanOrEqualTo(40));
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  for (final platform in [TargetPlatform.windows, TargetPlatform.android]) {
    testWidgets(
      'שורת "הצג עוד" לא יורדת מתחת ל-40 במצומצם, וברגיל לא משתנה '
      '(${platform.name})',
      (tester) async {
        final library = Library(categories: []);
        library.subCategories.add(
          Category(
            title: 'קטגוריה גדולה',
            description: '',
            shortDescription: '',
            order: 0,
            subCategories: [],
            books: [for (var i = 0; i < 510; i++) TextBook(title: 'ספר $i')],
            parent: library,
          ),
        );
        final host = _Host(tester, library: library);
        await host.pump(compact: false);
        await tester.tap(find.text('קטגוריה גדולה'));
        await tester.pumpAndSettle();
        final label = find.text('הצג עוד 10 פריטים');
        Future<void> scrollToEnd() async {
          final position = tester
              .stateList<ScrollableState>(find.byType(Scrollable))
              .map((state) => state.position)
              .reduce((a, b) => a.maxScrollExtent > b.maxScrollExtent ? a : b);
          // האורך משוער עד שהשורות נבנות, ולכן קופצים עד שהשורה נבנתה.
          for (var i = 0; i < 20 && label.evaluate().isEmpty; i++) {
            position.jumpTo(position.maxScrollExtent);
            await tester.pumpAndSettle();
          }
        }

        await scrollToEnd();
        final text = tester.getSize(label);
        final row = _row(tester, 'הצג עוד 10 פריטים');
        // ריפוד 10 מעל ומתחת, 16 ועוד הזחה של רמה אחת בצדדים.
        expect(row.height, text.height + 20);
        expect(row.width, text.width + 32 + 18);

        await host.pump(compact: true);
        await scrollToEnd();
        final compact = _row(tester, 'הצג עוד 10 פריטים');
        expect(compact.height, greaterThanOrEqualTo(40));
        expect(tester.getRect(label).center.dy, compact.center.dy);
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  for (final width in [360.0, 520.0, 800.0]) {
    for (final textScale in [1.0, 1.3, 2.0]) {
      for (final direction in TextDirection.values) {
        testWidgets(
          'עץ של $_depth רמות, רוחב $width, טקסט $textScale, '
          '${direction.name}: שם התיקייה והספר העמוקים נראים',
          (tester) async {
            final host = _Host(tester);
            await host.pump(
              compact: true,
              size: Size(width, 1400),
              textScale: textScale,
              direction: direction,
            );
            await host.expandAll();
            final deep = find.textContaining('ספר עמוק');
            await tester.ensureVisible(deep);
            await tester.pump();
            tester.takeException();
            final title = tester.getRect(deep);
            expect(title.width, greaterThan(80));
            expect(title.left, greaterThanOrEqualTo(0));
            expect(title.right, lessThanOrEqualTo(width));
          },
        );
      }
    }
  }
}
