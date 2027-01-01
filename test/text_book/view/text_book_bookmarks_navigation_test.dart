import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_bloc.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/bookmarks/models/bookmark_group.dart';
import 'package:otzaria/bookmarks/repository/bookmark_repository.dart';
import 'package:otzaria/bookmarks/view/bookmark_screen.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/title_bar_flyout/title_bar_flyout_controller.dart';
import 'package:otzaria/navigation/title_bar_flyout/title_bar_flyout_dock.dart';
import 'package:otzaria/widgets/lists/compact_row_edit.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/text_book_screen.dart';
import 'package:otzaria/text_book/view/text_book_search_screen.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_data_provider.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_progress_provider.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/widgets/navigation/nav_side_panel.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/workspaces/bloc/workspace_state.dart';
import 'package:otzaria/workspaces/workspace.dart';
import 'package:provider/provider.dart';

import '../../helpers/inline_bookmark_removal.dart';
import '../../helpers/memory_settings_cache.dart';
import '../../support/golden_fonts.dart';
import '../../test_helpers/stub_personal_notes_bloc.dart';
import '../../test_helpers/stub_settings_bloc.dart';

const _baseline = bool.fromEnvironment('ISSUE4453_BASELINE');
const _screenshots = String.fromEnvironment('ISSUE4453_SCREENSHOTS');
const _bookmarksTooltip = 'סימניות בספר זה';

final _book = TextBook(id: 701, title: 'ספר הלימוד');
final _otherEdition = TextBook(id: 702, title: _book.title);
final _attachedEdition = TextBook(
  id: 701,
  title: _book.title,
  source: BookSource.attached('test-edition'),
);
final _bookmarks = [
  Bookmark(
    ref: 'ספר הלימוד פרק א',
    book: _book,
    index: 0,
    label: 'תחילת הלימוד',
  ),
  Bookmark(
    ref: 'ספר הלימוד פרק ב',
    book: _book,
    index: 2,
    label: 'להמשך העיון',
  ),
  Bookmark(
    ref: 'מהדורה אחרת',
    book: _otherEdition,
    index: 2,
    label: 'מהדורה נפרדת',
  ),
  Bookmark(
    ref: 'מקור מצורף',
    book: _attachedEdition,
    index: 2,
    label: 'מקור נפרד',
  ),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await loadGoldenFonts();
    await (FontLoader('FrankRuhlCLM')
          ..addFont(rootBundle.load('fonts/FrankRuehlCLM-Medium.ttf'))
          ..addFont(rootBundle.load('fonts/FrankRuehlCLM-Bold.ttf')))
        .load();
  });
  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    DataRepository.instance.library = Future.value(
      Library(categories: const []),
    );
  });

  testWidgets('לשונית הסימניות מופיעה רק בשולחן שבו הסימנייה גלויה', (
    tester,
  ) async {
    final workspaces = _WorkspaceBloc(
      WorkspaceState(
        workspaces: [
          Workspace(id: 'a', name: 'א', tabs: []),
          Workspace(id: 'b', name: 'ב', tabs: []),
        ],
        isLoading: false,
        activeWorkspaceId: 'a',
      ),
    );
    addTearDown(workspaces.close);
    await _pumpReader(
      tester,
      workspaces: workspaces,
      repository: _BookmarkRepository([
        Bookmark(
          ref: 'ספר הלימוד פרק א',
          book: _book,
          index: 0,
          workspaceId: 'b',
        ),
      ]),
    );
    expect(_bookmarksIcon(), findsNothing);

    workspaces.switchTo('b');
    await tester.pumpAndSettle();
    await _openBookmarks(tester);

    workspaces.switchTo('a');
    await tester.pumpAndSettle();
    expect(_bookmarksIcon(), findsNothing);
    expect(_selectedLabel(tester), 'ניווט');
    expect(tester.takeException(), isNull);
  });

  testWidgets('ספר בלי סימניות אינו מציג את אייקון הסימניות', (tester) async {
    await _pumpReader(tester, book: TextBook(id: 703, title: 'ספר אחר'));
    expect(_bookmarksIcon(), findsNothing);
    expect(find.byType(BookmarkView), findsNothing);
    final header = _header(tester);
    expect(header.leadingTab, isNull);
    expect(header.controller.length, header.tabs.length);
  });

  testWidgets('סימנייה שנוספת לספר הפתוח מציגה את האייקון מיד', (
    tester,
  ) async {
    final book = TextBook(id: 703, title: 'ספר אחר');
    await _pumpReader(tester, book: book);
    expect(_bookmarksIcon(), findsNothing);
    tester
        .element(find.byType(TextBookViewerBloc))
        .read<BookmarkBloc>()
        .addBookmark(
          ref: 'ספר אחר פרק א',
          book: book,
          index: 0,
          label: 'סימנייה חדשה',
        );
    await tester.pumpAndSettle();
    await _openBookmarks(tester);
    expect(find.text('סימנייה חדשה'), findsOneWidget);
  });

  testWidgets('הופעת האייקון והיעלמותו אינן מזיזות את הלשונית הנבחרת', (
    tester,
  ) async {
    final book = TextBook(id: 703, title: 'ספר אחר');
    await _pumpReader(tester, book: book, searchText: 'שורה');
    expect(_selectedLabel(tester), 'חיפוש');
    final bloc = tester
        .element(find.byType(TextBookViewerBloc))
        .read<BookmarkBloc>();
    bloc.addBookmark(ref: 'ספר אחר פרק א', book: book, index: 0);
    await tester.pumpAndSettle();
    expect(_bookmarksIcon(), findsOneWidget);
    expect(_selectedLabel(tester), 'חיפוש');
    expect(find.byType(TextBookSearchView), findsOneWidget);
    bloc.removeBookmark(
      bloc.state.bookmarks.indexWhere((b) => b.book.id == book.id),
    );
    await tester.pumpAndSettle();
    expect(_bookmarksIcon(), findsNothing);
    expect(_selectedLabel(tester), 'חיפוש');
    expect(find.byType(TextBookSearchView), findsOneWidget);
  });

  testWidgets('הסימניות מוצגות כאייקון בלבד בקצה שורת הלשוניות', (
    tester,
  ) async {
    await _pumpReader(tester);
    final header = _header(tester);
    expect(header.tabs.map((tab) => tab.label), isNot(contains('סימניות')));
    expect(header.leadingTab?.label, _bookmarksTooltip);
    expect(header.controller.length, header.tabs.length + 1);
    expect(
      find.descendant(
        of: find.byType(NavPanelTabHeader),
        matching: find.textContaining('סימניות'),
      ),
      findsNothing,
      reason: 'אין תווית טקסט; השם מופיע רק ב-tooltip',
    );
    final icon = tester.getSize(
      find.ancestor(of: _bookmarksIcon(), matching: find.byType(Tab)),
    );
    final navTab = tester.getSize(
      find.ancestor(of: find.text('ניווט'), matching: find.byType(Tab)),
    );
    expect(icon.width, lessThan(navTab.width));
  });

  for (final width in [1200.0, 360.0]) {
    testWidgets('אייקון הסימניות בקצה הימני של שורת הלשוניות ($width)', (
      tester,
    ) async {
      await _pumpReader(tester, width: width);
      final header = tester.getRect(find.byType(NavPanelTabHeader));
      final icon = tester.getRect(
        find.ancestor(of: _bookmarksIcon(), matching: find.byType(Tab)),
      );
      expect(icon.right, moreOrLessEquals(header.right, epsilon: 1));
      for (final label in ['ניווט', 'חיפוש']) {
        final tab = tester.getRect(
          find.ancestor(of: find.text(label), matching: find.byType(Tab)),
        );
        expect(tab.right, lessThan(icon.left), reason: label);
      }
      expect(
        _header(tester).controller.length,
        _header(tester).tabs.length + 1,
      );
    });
  }

  testWidgets('מחיקת הסימנייה האחרונה מסתירה את האייקון וחוזרת לניווט', (
    tester,
  ) async {
    final fixture = await _pumpReader(
      tester,
      repository: _BookmarkRepository([_bookmarks.first, _bookmarks[2]]),
    );
    await _openBookmarks(tester);
    expect(_header(tester).controller.index, 0);
    await tester.tap(
      find.descendant(
        of: find.byType(BookmarkView),
        matching: find.byTooltip('מחק'),
      ),
    );
    await tester.pumpAndSettle();
    expect(_bookmarksIcon(), findsNothing);
    expect(find.byType(BookmarkView), findsNothing);
    expect(_selectedLabel(tester), 'ניווט');
    expect(_header(tester).leadingTab, isNull);
    expect((fixture.reader.state as TextBookLoaded).showLeftPane, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('לשונית סימניות מסננת מהדורה ומקור ופותחת את המיקום המדויק', (
    tester,
  ) async {
    final fixture = await _pumpReader(tester);
    await _openBookmarks(tester);
    expect(find.text('תחילת הלימוד'), findsOneWidget);
    expect(find.text('להמשך העיון'), findsOneWidget);
    expect(find.text('מהדורה נפרדת'), findsNothing);
    expect(find.text('מקור נפרד'), findsNothing);

    await tester.tap(find.text('להמשך העיון'));
    await tester.pumpAndSettle();
    final event = fixture.tabs.opened.single;
    expect(event.navigateToPositionIfReused, isTrue);
    expect(event.targetTitle, 'ספר הלימוד פרק ב');
    expect((event.tab as TextBookTab).index, 2);
    expect(bookIdentity((event.tab as TextBookTab).book), bookIdentity(_book));
    expect(
      fixture.navigator.currentState!.canPop(),
      isTrue,
      reason: 'פתיחת סימניה בחלונית אינה סוגרת את מסך הקריאה',
    );
    expect(find.byType(TextBookViewerBloc), findsOneWidget);
    expect(
      (fixture.reader.state as TextBookLoaded).showLeftPane,
      isTrue,
      reason: 'חלונית שדוחקת את הטקסט נשארת פתוחה',
    );
  });

  testWidgets('סימניות בטלפון אינן פותחות מקלדת וסוגרות רק את החלונית הצפה', (
    tester,
  ) async {
    final fixture = await _pumpReader(tester, width: 360);
    await _openBookmarks(tester);
    expect(
      tester
          .widgetList<EditableText>(find.byType(EditableText))
          .any((field) => field.focusNode.hasFocus),
      isFalse,
    );

    await tester.tap(find.text('תחילת הלימוד'));
    await tester.pumpAndSettle();
    expect(fixture.tabs.opened.single.navigateToPositionIfReused, isTrue);
    expect((fixture.reader.state as TextBookLoaded).showLeftPane, isFalse);
    expect(fixture.navigator.currentState!.canPop(), isTrue);
    expect(find.byType(TextBookViewerBloc), findsOneWidget);
  });

  testWidgets('חיפוש סימניות נרשם מחדש בפתיחת החלונית ומסנן לפי תיאור אישי', (
    tester,
  ) async {
    final fixture = await _pumpReader(tester);
    await _openBookmarks(tester);
    final field = find.descendant(
      of: find.byType(BookmarkView),
      matching: find.byType(OtzariaSearchField),
    );
    expect(field, findsOneWidget);
    expect(
      tester.widget<OtzariaSearchField>(field).focusNode!.hasFocus,
      isTrue,
    );
    await tester.enterText(
      find.descendant(of: field, matching: find.byType(EditableText)),
      'להמשך',
    );
    await tester.pumpAndSettle();
    expect(find.text('תחילת הלימוד'), findsNothing);
    expect(find.text('להמשך העיון'), findsOneWidget);

    FocusManager.instance.primaryFocus?.unfocus();
    fixture.reader.add(const ToggleLeftPane(false));
    await tester.pumpAndSettle();
    fixture.reader.add(const ToggleLeftPane(true));
    await tester.pumpAndSettle();
    expect(
      tester.widget<OtzariaSearchField>(field).focusNode!.hasFocus,
      isTrue,
    );
    expect(find.text('להמשך העיון'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect((fixture.tabs.opened.single.tab as TextBookTab).index, 2);
  });

  testWidgets(
    'פתיחה מתוצאת חיפוש נשארת בלשונית החיפוש אחרי גילוי שאין כותרות נוספות',
    (tester) async {
      await _pumpReader(tester, searchText: 'שורה');
      expect(_selectedLabel(tester), 'חיפוש');
      expect(find.byType(TextBookSearchView), findsOneWidget);
    },
  );

  testWidgets('החלפת ספר אינה מציגה סימניות או סינון מהספר הקודם', (
    tester,
  ) async {
    final first = await _pumpReader(tester);
    await _openBookmarks(tester);
    await tester.enterText(
      find.descendant(
        of: find.byType(BookmarkView),
        matching: find.byType(EditableText),
      ),
      'להמשך',
    );
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await _pumpReader(
      tester,
      book: _otherEdition,
      repository: first.repository,
    );
    await _openBookmarks(tester);
    expect(find.text('מהדורה נפרדת'), findsOneWidget);
    expect(find.text('להמשך העיון'), findsNothing);
    expect(find.text('תחילת הלימוד'), findsNothing);
    final field = tester.widget<EditableText>(
      find.descendant(
        of: find.byType(BookmarkView),
        matching: find.byType(EditableText),
      ),
    );
    expect(field.controller.text, isEmpty);
  });

  testWidgets('עריכת תיאור בחלונית נשמרת ב־JSON ובטעינה חדשה', (tester) async {
    final fixture = await _pumpReader(tester);
    await _openBookmarks(tester);
    await tester.tap(find.text('תחילת הלימוד'), buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('ערוך תיאור'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(CompactRowEditor),
        matching: find.byType(EditableText),
      ),
      'חזרה לפני השיעור',
    );
    await tester.tap(find.byTooltip('שמור'));
    await tester.pumpAndSettle();
    expect(find.text('חזרה לפני השיעור'), findsOneWidget);
    expect(fixture.tabs.opened, isEmpty);

    final saved = await fixture.repository.loadBookmarks();
    final edited = saved.singleWhere(
      (b) => bookIdentity(b.book) == bookIdentity(_book) && b.index == 0,
    );
    expect(edited.label, 'חזרה לפני השיעור');
    expect(edited.ref, 'ספר הלימוד פרק א');
    expect(saved, hasLength(_bookmarks.length));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await _pumpReader(tester, repository: fixture.repository);
    await _openBookmarks(tester);
    expect(find.text('חזרה לפני השיעור'), findsOneWidget);
    expect(find.text('תחילת הלימוד'), findsNothing);
    expect(find.text('להמשך העיון'), findsOneWidget);
  });

  testWidgets('חלונית "סימניות בספר זה" נסגרת אחרי פתיחת סימניה', (
    tester,
  ) async {
    final fixture = await _pumpReader(tester);
    TitleBarFlyoutController.current.toggleBookBookmarks(_book);
    await tester.pumpAndSettle();
    expect(find.byType(BookmarkView), findsOneWidget);
    await tester.tap(find.text('תחילת הלימוד'));
    await tester.pumpAndSettle();
    expect(find.byType(BookmarkView), findsNothing);
    expect(find.byType(TextBookViewerBloc), findsOneWidget);
    expect(fixture.navigator.currentState!.canPop(), isTrue);
    expect(fixture.tabs.opened.single.navigateToPositionIfReused, isTrue);
  });

  testWidgets('החיפוש בחלונית הצפה מוצא תיאור אישי וגם מיקום מקורי', (
    tester,
  ) async {
    await _pumpReader(tester);
    TitleBarFlyoutController.current.toggleBookBookmarks(_book);
    await tester.pumpAndSettle();
    final field = find.descendant(
      of: find.byType(BookmarkView),
      matching: find.byType(EditableText),
    );
    await tester.enterText(field, 'להמשך');
    await tester.pumpAndSettle();
    expect(find.text('להמשך העיון'), findsOneWidget);
    expect(find.text('תחילת הלימוד'), findsNothing);
    await tester.enterText(field, 'פרק א');
    await tester.pumpAndSettle();
    expect(find.text('תחילת הלימוד'), findsOneWidget);
    expect(find.text('להמשך העיון'), findsNothing);
    expect(find.text('מהדורה נפרדת'), findsNothing);
    expect(find.text('מקור נפרד'), findsNothing);
  });

  for (final scenario in [
    (
      name: 'desktop-light',
      width: 1200.0,
      seed: AppSeedColors.defaultLight,
      brightness: Brightness.light,
    ),
    (
      name: 'mobile-dark',
      width: 360.0,
      seed: AppSeedColors.defaultDark,
      brightness: Brightness.dark,
    ),
    (
      name: 'mobile-white',
      width: 360.0,
      seed: AppSeedColors.white,
      brightness: Brightness.light,
    ),
  ]) {
    testWidgets('תצוגה של חלונית הסימניות: ${scenario.name}', (tester) async {
      final boundaryKey = GlobalKey();
      final theme = AppThemeData.light(
        AppThemeData.createColorScheme(scenario.seed, scenario.brightness),
        compactMenuMode: false,
        variant: AppThemeVariant.ofSeed(scenario.seed),
      ).copyWith(platform: goldenPlatform);
      await _pumpReader(
        tester,
        width: scenario.width,
        theme: theme,
        textScale: 1.3,
        boundaryKey: boundaryKey,
      );
      if (_baseline) {
        expect(_bookmarksIcon(), findsNothing);
      } else {
        await _openBookmarks(tester);
        expect(find.text('תחילת הלימוד').hitTestable(), findsOneWidget);
        expect(find.text('להמשך העיון').hitTestable(), findsOneWidget);
        expect(find.text('מחק סימניות הספר').hitTestable(), findsOneWidget);
        expect(find.text('מהדורה נפרדת'), findsNothing);
      }
      expect(tester.takeException(), isNull);
      if (_screenshots.isNotEmpty) {
        final boundary =
            boundaryKey.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await boundary.toImage();
          try {
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            final file = File('$_screenshots/${scenario.name}.png');
            await file.parent.create(recursive: true);
            await file.writeAsBytes(bytes!.buffer.asUint8List());
          } finally {
            image.dispose();
          }
        });
      }
    }, variant: TargetPlatformVariant.only(goldenPlatform));
  }
}

Finder _bookmarksIcon() => find.descendant(
  of: find.byType(NavPanelTabHeader),
  matching: find.byTooltip(_bookmarksTooltip),
);

Future<void> _openBookmarks(WidgetTester tester) async {
  expect(
    _bookmarksIcon(),
    findsOneWidget,
    reason: 'סימניות הספר זמינות מתוך חלונית הניווט',
  );
  await tester.tap(_bookmarksIcon());
  await tester.pumpAndSettle();
}

NavPanelTabHeader _header(WidgetTester tester) =>
    tester.widget<NavPanelTabHeader>(find.byType(NavPanelTabHeader));

String? _selectedLabel(WidgetTester tester) {
  final header = _header(tester);
  final index = header.controller.index;
  if (header.leadingTab == null) return header.tabs[index].label;
  return index == 0 ? header.leadingTab!.label : header.tabs[index - 1].label;
}

Future<_ReaderFixture> _pumpReader(
  WidgetTester tester, {
  double width = 1200,
  String searchText = '',
  TextBook? book,
  _BookmarkRepository? repository,
  ThemeData? theme,
  WorkspaceBloc? workspaces,
  double textScale = 1,
  GlobalKey? boundaryKey,
}) async {
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(TitleBarFlyoutController.current.close);
  final currentBook = book ?? _book;
  final currentRepository = repository ?? _BookmarkRepository(_bookmarks);
  final reader = _ReaderBloc(_loaded(currentBook));
  final tab = TextBookTab(
    book: currentBook,
    index: 0,
    searchText: searchText,
    blocOverride: reader,
  );
  final tabs = _TabsBloc(TabsState(tabs: [tab], currentTabIndex: 0));
  final bookmarks = BookmarkBloc(currentRepository);
  final navigation = _NavigationBloc();
  final settings = StubSettingsBloc(SettingsState.initial());
  final notes = StubPersonalNotesBloc();
  final tour = TourCubit();
  final focus = FocusRepository()..resetForTesting();
  final navigator = GlobalKey<NavigatorState>();
  final data = _ShamorData();
  final progress = _ShamorProgress();
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.runAsync(() async {
      for (final bloc in <BlocBase<Object?>>[
        reader,
        tabs,
        bookmarks,
        navigation,
        settings,
        notes,
        tour,
      ]) {
        await bloc.close();
      }
    });
    for (final event in tabs.opened) {
      event.tab.dispose();
    }
    tab.dispose();
    data.dispose();
    progress.dispose();
    focus.resetForTesting();
  });
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<FocusRepository>.value(value: focus),
        ChangeNotifierProvider<ShamorZachorDataProvider>.value(value: data),
        ChangeNotifierProvider<ShamorZachorProgressProvider>.value(
          value: progress,
        ),
      ],
      child: MultiBlocProvider(
        providers: [
          BlocProvider<TextBookBloc>.value(value: reader),
          BlocProvider<TabsBloc>.value(value: tabs),
          BlocProvider<BookmarkBloc>.value(value: bookmarks),
          if (workspaces != null)
            BlocProvider<WorkspaceBloc>.value(value: workspaces),
          BlocProvider<NavigationBloc>.value(value: navigation),
          BlocProvider<SettingsBloc>.value(value: settings),
          BlocProvider<PersonalNotesBloc>.value(value: notes),
          BlocProvider<TourCubit>.value(value: tour),
        ],
        child: RepaintBoundary(
          key: boundaryKey,
          child: MaterialApp(
            navigatorKey: navigator,
            debugShowCheckedModeBanner: false,
            locale: const Locale('he'),
            supportedLocales: const [Locale('he')],
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            theme: theme ?? ThemeData(platform: goldenPlatform),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(textScale)),
              child: Directionality(
                textDirection: TextDirection.rtl,
                child: child!,
              ),
            ),
            home: const Scaffold(body: Text('מסך קודם')),
          ),
        ),
      ),
    ),
  );
  unawaited(
    navigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => Row(
          children: [
            const TitleBarFlyoutDock(),
            Expanded(
              child: TextBookViewerBloc(tab: tab, openBookCallback: (_) {}),
            ),
          ],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return _ReaderFixture(reader, tabs, navigator, currentRepository);
}

TextBookLoaded _loaded(TextBook book) => TextBookLoaded(
  book: book,
  showLeftPane: true,
  content: const [
    '<h1>פרק א</h1>',
    'שורה לעיון',
    '<h1>פרק ב</h1>',
    'שורה נוספת',
  ],
  fontSize: 18,
  showSplitView: false,
  activeCommentators: const [],
  commentatorGroups: const [],
  availableCommentators: const [],
  links: const [],
  visibleLinks: const [],
  linksByLine: const {},
  tableOfContents: [
    TocEntry(text: 'פרק א', index: 0, level: 1),
    TocEntry(text: 'פרק ב', index: 2, level: 1),
  ],
  removeNikud: false,
  visibleIndices: const [0],
  selectedIndex: 0,
  searchText: '',
  currentTitle: 'פרק א',
);

class _ReaderFixture {
  const _ReaderFixture(this.reader, this.tabs, this.navigator, this.repository);
  final _ReaderBloc reader;
  final _TabsBloc tabs;
  final GlobalKey<NavigatorState> navigator;
  final _BookmarkRepository repository;
}

class _ReaderBloc extends Cubit<TextBookState> implements TextBookBloc {
  _ReaderBloc(super.initialState);
  @override
  final repository = TextBookRepository(fileSystem: FileSystemData.instance);
  @override
  void add(TextBookEvent event) {
    final current = state as TextBookLoaded;
    if (event is ToggleLeftPane) {
      emit(current.copyWith(showLeftPane: event.show));
    } else if (event is UpdateSelectedIndex) {
      emit(
        current.copyWith(
          selectedIndex: event.index,
          selectedIndices: {event.index!},
        ),
      );
    } else if (event is HighlightLine) {
      emit(current.copyWith(highlightedLine: event.lineIndex));
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TabsBloc extends Cubit<TabsState> implements TabsBloc {
  _TabsBloc(super.initialState);
  final opened = <OpenOrFocusTab>[];
  @override
  void add(TabsEvent event) {
    if (event is OpenOrFocusTab) opened.add(event);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NavigationBloc extends Cubit<NavigationState> implements NavigationBloc {
  _NavigationBloc()
    : super(const NavigationState(currentScreen: Screen.reading));
  @override
  void add(NavigationEvent event) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _BookmarkRepository
    with InlineBookmarkRemoval
    implements BookmarkRepository {
  _BookmarkRepository(List<Bookmark> initial)
    : _saved = initial.map((b) => b.toJson()).toList();
  List<Map<String, dynamic>> _saved;
  @override
  Future<List<Bookmark>> loadBookmarks() async =>
      _saved.map(Bookmark.fromJson).toList();
  @override
  Future<List<Bookmark>> mutateBookmarks(
    List<Bookmark> Function(List<Bookmark>) apply,
  ) async {
    final result = apply(await loadBookmarks());
    _saved = result.map((b) => b.toJson()).toList();
    return loadBookmarks();
  }

  @override
  Future<List<BookmarkGroup>> loadGroups() async => const [];
  @override
  Stream<void> get remoteChanges => const Stream.empty();
  @override
  Stream<void> get groupsRemoteChanges => const Stream.empty();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ShamorData extends ShamorZachorDataProvider {
  @override
  bool get hasData => false;
  @override
  Future<void> ensureLoaded() async {}
}

class _ShamorProgress extends ShamorZachorProgressProvider {
  @override
  Future<void> ensureLoaded() async {}
}

class _WorkspaceBloc extends Cubit<WorkspaceState> implements WorkspaceBloc {
  _WorkspaceBloc(super.state);

  void switchTo(String id) => emit(state.copyWith(activeWorkspaceId: id));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
