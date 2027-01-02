import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_bloc.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_state.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/bookmarks/models/bookmark_group.dart';
import 'package:otzaria/bookmarks/view/bookmark_screen.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/history/view/history_screen.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/title_bar_flyout/title_bar_flyout_controller.dart';
import 'package:otzaria/navigation/title_bar_flyout/title_bar_flyout_dock.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/lists/compact_list_row.dart';
import 'package:otzaria/workspaces/workspace_scope.dart';

import '../helpers/memory_settings_cache.dart';

class _HistoryBloc extends Cubit<HistoryState> implements HistoryBloc {
  _HistoryBloc(super.state);

  final sent = <HistoryEvent>[];

  @override
  void add(HistoryEvent event) => sent.add(event);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TabsBloc extends Cubit<TabsState> implements TabsBloc {
  _TabsBloc(super.state);

  final sent = <TabsEvent>[];

  @override
  List<OpenedTab> recentlyClosedTabs = [];

  @override
  void add(TabsEvent event) => sent.add(event);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _BookmarkBloc extends Cubit<BookmarkState> implements BookmarkBloc {
  _BookmarkBloc() : super(BookmarkState(bookmarks: const []));

  final groups = <BookmarkGroup>[];

  @override
  BookmarkGroup? findSimilarGroup(
    Set<String> identities, {
    WorkspaceScope scope = WorkspaceScope.all,
  }) => null;

  @override
  void addGroup(BookmarkGroup group) => groups.add(group);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NavigationBloc extends Cubit<NavigationState> implements NavigationBloc {
  _NavigationBloc()
    : super(const NavigationState(currentScreen: Screen.settings));

  final sent = <NavigationEvent>[];

  @override
  void add(NavigationEvent event) => sent.add(event);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Bookmark _entry(String title, {DateTime? at, bool isSearch = false}) =>
    Bookmark(
      ref: title,
      book: TextBook(title: title, filePath: '/fake/$title.txt'),
      index: 1,
      isSearch: isSearch,
      createdAt: at,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => Settings.init(cacheProvider: MemorySettingsCache()));

  late TitleBarFlyoutController controller;
  late _HistoryBloc history;
  late _TabsBloc tabs;
  late _BookmarkBloc bookmarks;
  late _NavigationBloc navigation;
  late FocusNode textFocus;

  /// פס כותרת עם שלושת הכפתורים, המארח, ו"טקסט" שמקבל פוקוס.
  Future<void> pump(
    WidgetTester tester, {
    List<Bookmark> entries = const [],
    List<OpenedTab> openTabs = const [],
    List<OpenedTab> closedTabs = const [],
    Size window = const Size(1400, 900),
    bool showButtons = true,
    SettingsLanguage language = SettingsLanguage.hebrew,
    bool compact = false,
  }) async {
    controller = TitleBarFlyoutController.current;
    history = _HistoryBloc(HistoryLoaded(entries));
    tabs = _TabsBloc(TabsState(tabs: openTabs, currentTabIndex: 0))
      ..recentlyClosedTabs = closedTabs;
    bookmarks = _BookmarkBloc();
    navigation = _NavigationBloc();
    textFocus = FocusNode();
    addTearDown(() async {
      if (controller.isPinned) controller.togglePin();
      controller.close();
      textFocus.dispose();
      await history.close();
      await tabs.close();
      await bookmarks.close();
      await navigation.close();
    });
    tester.view.physicalSize = window;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<HistoryBloc>.value(value: history),
          BlocProvider<TabsBloc>.value(value: tabs),
          BlocProvider<BookmarkBloc>.value(value: bookmarks),
          BlocProvider<NavigationBloc>.value(value: navigation),
        ],
        child: MaterialApp(
          theme: compact
              ? AppThemeData.light(
                  AppThemeData.createColorScheme(
                    AppSeedColors.defaultLight,
                    Brightness.light,
                  ),
                  compactMenuMode: true,
                )
              : null,
          locale: const Locale('he', 'IL'),
          supportedLocales: const [Locale('he', 'IL')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          // כמו בחלון הראשי: המארח יושב בתוך כרום שכיוונו לפי שפת הממשק.
          home: SettingsTextScope(
            language: language,
            child: ChromeDirectionality(
              child: Scaffold(
                body: Column(
                  children: [
                    SizedBox(
                      height: 40,
                      child: Row(
                        children: [
                          const SizedBox(width: 100),
                          if (showButtons)
                            for (final flyout in TitleBarFlyout.values)
                              TapRegion(
                                groupId: controller,
                                child: IconButton(
                                  key: controller.anchorKey(flyout),
                                  tooltip: flyout.name,
                                  onPressed: () => controller.toggle(flyout),
                                  icon: const Icon(Icons.circle),
                                ),
                              ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Row(
                        children: [
                          const TitleBarFlyoutDock(),
                          Expanded(
                            child: Focus(
                              focusNode: textFocus,
                              child: const Align(
                                alignment: Alignment.bottomLeft,
                                child: Text('הטקסט'),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Finder button(TitleBarFlyout flyout) => find.byTooltip(flyout.name);
  final desktop = TargetPlatformVariant.only(TargetPlatform.windows);

  Future<void> openHistory(WidgetTester tester) async {
    await tester.tap(button(TitleBarFlyout.history));
    await tester.pumpAndSettle();
    expect(find.byType(HistoryView), findsOneWidget);
  }

  for (final (count, name) in [(0, 'ריקה'), (2, 'קצרה'), (300, 'ארוכה')]) {
    testWidgets('רשימה $name: הגודל והמקום הסופיים כבר בפריים הראשון', (
      tester,
    ) async {
      await pump(
        tester,
        entries: [for (var i = 0; i < count; i++) _entry('ספר $i')],
      );
      final anchor = tester.getRect(button(TitleBarFlyout.history));
      final barriers = find.byType(ModalBarrier).evaluate().length;

      await tester.tap(button(TitleBarFlyout.history));
      await tester.pump();
      final first = tester.getRect(find.byType(HistoryView));
      final rows = find.byType(CompactListRow).evaluate().length;
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.getRect(find.byType(HistoryView)), first);
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(HistoryView)), first);
      expect(find.byType(CompactListRow).evaluate(), hasLength(rows));

      expect(first.width, 384);
      expect(first.height, lessThanOrEqualTo(640));
      if (count == 300) expect(first.height, 640);
      if (count == 2) expect(first.height, lessThan(320));
      expect(first.right, anchor.right);
      expect(first.top, anchor.bottom + 4);
      expect(
        find.byType(ModalBarrier).evaluate(),
        hasLength(barriers),
        reason: 'בלי רקע מוחשך',
      );
    }, variant: desktop);
  }

  testWidgets('לחיצה שנייה סוגרת, וכפתור אחר מחליף חלונית', (tester) async {
    await pump(tester);
    await openHistory(tester);
    await tester.tap(button(TitleBarFlyout.bookmarks));
    await tester.pumpAndSettle();
    expect(find.byType(HistoryView), findsNothing);
    expect(find.byType(BookmarkView), findsOneWidget);

    await tester.tap(button(TitleBarFlyout.bookmarks));
    await tester.pumpAndSettle();
    expect(find.byType(BookmarkView), findsNothing);
    expect(controller.flyout, isNull);
  }, variant: desktop);

  testWidgets('לחיצה מחוץ לחלונית סוגרת אותה', (tester) async {
    await pump(tester);
    await openHistory(tester);
    await tester.tap(find.text('היסטוריה'));
    await tester.pumpAndSettle();
    expect(find.byType(HistoryView), findsOneWidget);
    await tester.tap(find.text('הטקסט'));
    await tester.pumpAndSettle();
    expect(find.byType(HistoryView), findsNothing);
  }, variant: desktop);

  testWidgets('Escape סוגר ומחזיר את הפוקוס לטקסט', (tester) async {
    await pump(tester);
    textFocus.requestFocus();
    await tester.pump();
    await openHistory(tester);
    expect(textFocus.hasFocus, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(HistoryView), findsNothing);
    expect(textFocus.hasFocus, isTrue);

    // גם כשהפוקוס נשאר מחוץ לחלונית.
    await openHistory(tester);
    textFocus.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(HistoryView), findsNothing);
  }, variant: desktop);

  testWidgets('אישור מחיקה בתוך החלונית: Escape מבטל רק אותו', (tester) async {
    await pump(tester, entries: [_entry('ברכות')]);
    await openHistory(tester);
    Future<void> ask() async {
      await tester.tap(find.byTooltip('נקה את כל ההיסטוריה'));
      await tester.pumpAndSettle();
    }

    await ask();
    expect(find.text('למחוק את כל ההיסטוריה?'), findsOneWidget);
    expect(find.byType(Dialog), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('למחוק את כל ההיסטוריה?'), findsNothing);
    expect(find.byType(HistoryView), findsOneWidget);
    expect(history.sent, isEmpty);

    await ask();
    await tester.tap(find.text('מחק'));
    await tester.pumpAndSettle();
    expect(history.sent.single, isA<ClearHistory>());
    expect(find.byType(HistoryView), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  }, variant: desktop);

  for (final (window, width) in [(1400.0, 340.0), (1000.0, 290.0)]) {
    testWidgets('נעיצה בחלון $window: עמודה ברוחב $width לצד הטקסט', (
      tester,
    ) async {
      await pump(
        tester,
        entries: [_entry('ברכות')],
        window: Size(window, 900),
      );
      await openHistory(tester);
      await tester.enterText(find.byType(EditableText), 'ברכ');
      await tester.tap(find.byTooltip('נעיצה לצד הטקסט'));
      await tester.pumpAndSettle();

      final column = tester.getRect(find.byType(HistoryView));
      expect(column.width, width);
      expect(column.right, window);
      expect(column.bottom, 900);
      expect(tester.getSize(find.byType(TitleBarFlyoutDock)).width, width);
      expect(find.text('ברכ'), findsOneWidget, reason: 'החיפוש נשמר');

      // לחיצה בטקסט ופתיחת פריט משאירות אותה; מעבר לחלונית אחרת שומר נעיצה.
      await tester.tap(find.text('הטקסט'));
      await tester.tap(find.byType(CompactListRow));
      await tester.pumpAndSettle();
      expect(find.byType(HistoryView), findsOneWidget);
      await tester.tap(button(TitleBarFlyout.bookmarks));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(BookmarkView)).width, width);

      await tester.tap(find.byTooltip('ביטול הנעיצה'));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(BookmarkView)).width, 384);
      expect(tester.getSize(find.byType(TitleBarFlyoutDock)).width, 0);
    }, variant: desktop);
  }

  for (final (window, width) in [
    (1400.0, 384.0),
    (1000.0, 331.0),
    (700.0, 320.0),
  ]) {
    testWidgets('במצומצם, חלון $window: החלונית הצפה ברוחב $width', (
      tester,
    ) async {
      await pump(tester, window: Size(window, 900), compact: true);
      await openHistory(tester);
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(HistoryView)).width, width);
    }, variant: desktop);
  }

  testWidgets('בחלון צר אין נעיצה, וחלונית נעוצה חוזרת לצוף', (tester) async {
    await pump(tester);
    await openHistory(tester);
    await tester.tap(find.byTooltip('נעיצה לצד הטקסט'));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(700, 900);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(TitleBarFlyoutDock)).width, 0);
    expect(tester.getSize(find.byType(HistoryView)).width, 384);
    expect(find.byTooltip('נעיצה לצד הטקסט'), findsNothing);
    expect(find.byTooltip('ביטול הנעיצה'), findsNothing);
  }, variant: desktop);

  testWidgets('לחיצה פותחת וסוגרת; גלגל ו-Ctrl פותחים ברקע ומשאירים פתוח', (
    tester,
  ) async {
    await pump(tester, entries: [_entry('ברכות')]);
    await openHistory(tester);
    final row = find.byType(CompactListRow);
    await tester.tap(row, buttons: kMiddleMouseButton);
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.tap(row);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    final opened = tabs.sent.whereType<OpenOrFocusTab>().toList();
    expect(opened.map((e) => e.inBackground), [true, true]);
    expect(navigation.sent, isEmpty);
    expect(find.byType(HistoryView), findsOneWidget);

    await tester.tap(row);
    await tester.pumpAndSettle();
    final last = tabs.sent.whereType<OpenOrFocusTab>().last;
    expect(last.inBackground, isFalse);
    expect(navigation.sent, isNotEmpty);
    expect(find.byType(HistoryView), findsNothing);
    for (final event in tabs.sent.whereType<OpenOrFocusTab>()) {
      event.tab.dispose();
    }
  }, variant: desktop);

  testWidgets('קליק ימני על שורה: התפריט עובד והחלונית לא נסגרת מתחתיו', (
    tester,
  ) async {
    await pump(tester, entries: [_entry('ברכות')]);
    await openHistory(tester);
    await tester.tap(
      find.byType(CompactListRow),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('מחק'));
    await tester.pumpAndSettle();
    expect(history.sent.single, isA<RemoveHistory>());
    expect(find.byType(HistoryView), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  }, variant: desktop);

  testWidgets('היסטוריה: קבוצות ימים, שעה בשורה ורשומה ישנה בלי תאריך', (
    tester,
  ) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    await pump(
      tester,
      entries: [
        _entry('ברכות', at: today),
        _entry('שבת', at: today.subtract(const Duration(hours: 12))),
        _entry('עירובין'),
      ],
    );
    await openHistory(tester);
    double y(String text) => tester.getTopLeft(find.text(text)).dy;
    final order = [
      'היום',
      'ברכות',
      'אתמול',
      'שבת',
      'ישן יותר',
      'עירובין',
    ].map(y).toList();
    expect(order, [...order]..sort());
    CompactListRow row(String title) => tester.widget(
      find.ancestor(
        of: find.text(title),
        matching: find.byType(CompactListRow),
      ),
    );
    expect(row('ברכות').trailingText, isNotEmpty);
    expect(row('עירובין').trailingText, isNull);
  }, variant: desktop);

  testWidgets('היסטוריה: לשוניות הספרים, החיפושים והכרטיסיות שנסגרו', (
    tester,
  ) async {
    final closed = PdfBookTab(
      book: PdfBook(title: 'נסגר', path: '/fake.pdf'),
      pageNumber: 1,
    );
    addTearDown(closed.dispose);
    await pump(
      tester,
      entries: [_entry('ברכות'), _entry('שאילתה', isSearch: true)],
      closedTabs: [closed],
    );
    await openHistory(tester);
    Future<List<String>> shown(String tab) async {
      await tester.ensureVisible(find.text(tab));
      await tester.pumpAndSettle();
      await tester.tap(find.text(tab));
      await tester.pumpAndSettle();
      return [
        for (final title in ['ברכות', 'שאילתה', 'נסגר'])
          if (find.text(title).evaluate().isNotEmpty) title,
      ];
    }

    expect(await shown('ספרים'), ['ברכות']);
    expect(await shown('חיפושים'), ['שאילתה']);
    expect(await shown('הכול'), ['ברכות', 'שאילתה']);
    expect(await shown('נסגרו לאחרונה'), ['נסגר']);
    await tester.tap(find.text('נסגר'));
    await tester.pumpAndSettle();
    expect((tabs.sent.single as RestoreClosedTab).tab, same(closed));
  }, variant: desktop);

  testWidgets('היסטוריה: יש רווח בין הלשוניות, וכל אחת נלחצת בכל שטחה', (
    tester,
  ) async {
    await pump(tester, entries: [_entry('ברכות')]);
    await openHistory(tester);
    Rect area(String label) => tester.getRect(
      find.ancestor(of: find.text(label), matching: find.byType(InkWell)).first,
    );
    final labels = ['הכול', 'ספרים', 'חיפושים', 'נסגרו לאחרונה'];
    for (var i = 1; i < labels.length; i++) {
      expect(area(labels[i - 1]).left - area(labels[i]).right, 4);
      expect(area(labels[i]).height, area(labels.first).height);
    }
  }, variant: desktop);

  testWidgets('כרטיסייה שנסגרה: גם פתיחה ברקע עוברת אליה וסוגרת', (
    tester,
  ) async {
    final closed = PdfBookTab(
      book: PdfBook(title: 'נסגר', path: '/fake.pdf'),
      pageNumber: 1,
    );
    addTearDown(closed.dispose);
    await pump(tester, closedTabs: [closed]);
    await openHistory(tester);
    await tester.ensureVisible(find.text('נסגרו לאחרונה'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('נסגרו לאחרונה'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byType(CompactListRow),
      buttons: kMiddleMouseButton,
    );
    await tester.pumpAndSettle();
    expect(tabs.sent.single, isA<RestoreClosedTab>());
    expect(
      (navigation.sent.single as NavigateToScreen).screen,
      Screen.reading,
    );
    expect(find.byType(HistoryView), findsNothing);
  }, variant: desktop);

  testWidgets('סימנייה מרוכזת בלי כפתור על המסך: בפינת ההתחלה, עם עריכת שם', (
    tester,
  ) async {
    final open = PdfBookTab(
      book: PdfBook(title: 'מקורות', path: '/fake.pdf'),
      pageNumber: 1,
    );
    addTearDown(open.dispose);
    await pump(tester, openTabs: [open], showButtons: false);
    controller.openNewGroupBookmark();
    await tester.pumpAndSettle();
    final rect = tester.getRect(find.byType(BookmarkView));
    expect((rect.top, rect.right), (8, 1392));
    expect(find.text('מקורות'), findsWidgets);

    await tester.enterText(find.byType(EditableText).last, 'שיעור');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(bookmarks.groups.single.name, 'שיעור');
    expect(bookmarks.groups.single.items.single.book.title, 'מקורות');
    await tester.pump(const Duration(seconds: 5));
  }, variant: desktop);

  // issue #8372 אחרי #8306: ההיסטוריה, הסימניות ושולחנות העבודה עברו מדיאלוג
  // (RTL) לחלונית בכרום, שבממשק באנגלית הוא LTR. השורות הן תוכן עברי.
  testWidgets('ממשק באנגלית: נקודתיים בסוף שם עברי נשארות בסופו', (
    tester,
  ) async {
    const title = 'טורי אבן ראש השנה ה:';
    await pump(
      tester,
      entries: [_entry(title)],
      language: SettingsLanguage.english,
    );
    await openHistory(tester);
    final paragraph = tester
        .renderObjectList<RenderParagraph>(find.byType(RichText))
        .firstWhere((p) => p.text.toPlainText() == title);
    double leftOf(int index) => paragraph
        .getBoxesForSelection(
          TextSelection(baseOffset: index, extentOffset: index + 1),
        )
        .single
        .left;
    final colon = leftOf(title.length - 1);
    for (var i = 0; i < title.length - 1; i++) {
      if (title[i] != ' ') expect(colon, lessThan(leftOf(i)));
    }
  }, variant: desktop);
}
