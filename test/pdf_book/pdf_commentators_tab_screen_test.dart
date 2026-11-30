import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/view/commentary_search_pane.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/models/pdf_headings.dart';
import 'package:otzaria/pdf_book/view/pdf_commentary_panel.dart';
import 'package:otzaria/pdf_book/view/pdf_commentators_tab_screen.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_event.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/tabs/models/pdf_commentators_tab.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';
import 'package:otzaria/widgets/feedback/scrollable_positioned_list_scrollbar.dart';
import 'package:otzaria/widgets/navigation/nav_side_panel.dart';
import 'package:positioned_sliver_list/positioned_list.dart';

import '../helpers/memory_settings_cache.dart';

class _FakeSettingsBloc extends Bloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  _FakeSettingsBloc([SettingsState? initial])
    : super(initial ?? SettingsState.initial()) {
    on<SettingsEvent>((event, _) => events.add(event));
  }

  final events = <SettingsEvent>[];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePersonalNotesBloc
    extends Bloc<PersonalNotesEvent, PersonalNotesState>
    implements PersonalNotesBloc {
  _FakePersonalNotesBloc()
    : super(
        const PersonalNotesState(
          isLoading: false,
          bookId: '',
          locatedNotes: [],
          missingNotes: [],
          errorMessage: null,
          filteredLocatedNotes: [],
          filteredMissingNotes: [],
        ),
      ) {
    on<PersonalNotesEvent>((_, _) {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _wrap(
  Widget child, {
  SettingsState? settings,
  _FakeSettingsBloc? settingsBloc,
}) => MaterialApp(
  home: MultiBlocProvider(
    providers: [
      BlocProvider<SettingsBloc>.value(
        value: settingsBloc ?? _FakeSettingsBloc(settings),
      ),
      BlocProvider<PersonalNotesBloc>.value(
        value: _FakePersonalNotesBloc(),
      ),
    ],
    child: Scaffold(body: child),
  ),
);

Future<void> _tapQuickAction(WidgetTester tester, String label) async {
  final button = find.byTooltip(label).hitTestable();
  if (button.evaluate().isNotEmpty) {
    await tester.tap(button.first);
  } else {
    await tester.tap(find.byTooltip('עוד פעולות'));
    await tester.pumpAndSettle();
    final item = find.text(label).last;
    await tester.ensureVisible(item);
    await tester.tap(item);
  }
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  for (final width in [360.0, 1600.0]) {
    testWidgets('6162 דלג למקום חוזר לניווט וממקד במפרשי PDF: $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final source = PdfBookTab(
        book: PdfBook(title: 'PDF ניווט', path: '/tmp/navigation.pdf'),
        pageNumber: 1,
      );
      source.pdfHeadings = PdfHeadings(
        bookTitle: 'PDF ניווט',
        headingsMap: {'פרק א': 1, 'פרק ב': 10},
      );
      source.currentTitle.value = 'פרק א';
      source.currentTextLineNumber = 1;
      source.currentTextLineNumberEnd = 9;
      final tab = PdfCommentatorsTab(sourceTab: source);
      final settings = _FakeSettingsBloc();
      final notes = _FakePersonalNotesBloc();
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        tab.dispose();
        source.dispose();
        await settings.close();
        await notes.close();
      });
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => Directionality(
            textDirection: TextDirection.rtl,
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(1.3),
              ),
              child: child!,
            ),
          ),
          home: MultiBlocProvider(
            providers: [
              BlocProvider<SettingsBloc>.value(value: settings),
              BlocProvider<PersonalNotesBloc>.value(value: notes),
            ],
            child: Scaffold(body: PdfCommentatorsTabScreen(tab: tab)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _tapQuickAction(tester, 'חיפוש');
      expect(
        tester
            .widget<NavPanelTabHeader>(find.byType(NavPanelTabHeader))
            .controller
            .index,
        2,
      );
      await _tapQuickAction(tester, 'דלג למקום');
      expect(
        tester
            .widget<NavPanelTabHeader>(find.byType(NavPanelTabHeader))
            .controller
            .index,
        0,
      );
      final field = find.widgetWithText(TextField, 'איתור כותרת...');
      EditableText editor() => tester.widget<EditableText>(
        find.descendant(of: field, matching: find.byType(EditableText)),
      );
      expect(editor().focusNode.hasFocus, isTrue);
      await tester.enterText(field, 'פרק ב');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NavTreeTile, 'פרק ב'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<PdfCommentaryPanel>(find.byType(PdfCommentaryPanel))
            .lineStartOverride,
        10,
      );
      // בחירת כותרת במפרשי PDF נשמרת ב-sourceTab לצורך שחזור והיסטוריה.
      expect(source.currentTitle.value, 'פרק ב');
      await tester.tap(find.byType(NavPanelToggleButton));
      await tester.pumpAndSettle();
      await _tapQuickAction(tester, 'דלג למקום');
      expect(editor().controller.text, 'פרק ב');
      expect(editor().focusNode.hasFocus, isTrue);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('זום בכרטיסיית מפרשי PDF שולח צעדים לשני הכיוונים', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final sourceTab = PdfBookTab(
      book: PdfBook(title: 'PDF בדיקה', path: '/tmp/book.pdf'),
      pageNumber: 1,
    );
    addTearDown(sourceTab.dispose);
    final settingsBloc = _FakeSettingsBloc();
    addTearDown(settingsBloc.close);
    final tab = PdfCommentatorsTab(sourceTab: sourceTab);

    await tester.pumpWidget(
      _wrap(PdfCommentatorsTabScreen(tab: tab), settingsBloc: settingsBloc),
    );
    await tester.pump();
    await tester.tap(find.byTooltip('הגדל את גודל הטקסט').first);
    await tester.pump();
    await tester.tap(find.byTooltip('הקטן את גודל הטקסט').first);
    await tester.pump();

    expect(
      settingsBloc.events.whereType<AdjustCommentatorsFontSize>().map(
        (event) => event.delta,
      ),
      [2.0, -2.0],
    );
  });

  testWidgets('כותרת כרטיסיית מפרשי PDF מציינת את הכותרת הנוכחית '
      '(issue #5794)', (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final sourceTab = PdfBookTab(
      book: PdfBook(title: 'PDF בדיקה', path: '/tmp/book.pdf'),
      pageNumber: 1,
    );
    addTearDown(sourceTab.dispose);
    sourceTab.pdfHeadings = PdfHeadings(
      bookTitle: 'PDF בדיקה',
      headingsMap: {'PDF בדיקה': 1, 'פרק ב': 10},
    );
    sourceTab.currentTitle.value = 'PDF בדיקה';

    final tab = PdfCommentatorsTab(sourceTab: sourceTab);
    await tester.pumpWidget(_wrap(PdfCommentatorsTabScreen(tab: tab)));
    await tester.pump();

    expect(find.text('מפרשים על PDF בדיקה'), findsOneWidget);

    sourceTab.currentTitle.value = 'פרק ב';
    await tester.pump();

    expect(find.text('מפרשים על PDF בדיקה, פרק ב'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    sourceTab.pdfHeadings = null;
    sourceTab.currentTitle.value = '';
    sourceTab.pageNumber = 7;
    await tester.pumpWidget(_wrap(PdfCommentatorsTabScreen(tab: tab)));
    await tester.pump();

    expect(find.text('מפרשים על PDF בדיקה, עמוד 7'), findsOneWidget);
  });

  testWidgets('כרטסיית מפרשי PDF מסתנכרנת עם currentTitle של sourceTab', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final sourceTab = PdfBookTab(
      book: PdfBook(title: 'PDF בדיקה', path: '/tmp/book.pdf'),
      pageNumber: 1,
    );
    addTearDown(sourceTab.dispose);

    sourceTab.pdfHeadings = PdfHeadings(
      bookTitle: 'PDF בדיקה',
      headingsMap: {
        'פרק א': 1,
        'פרק ב': 10,
      },
    );
    sourceTab.currentTitle.value = 'פרק א';
    sourceTab.currentTextLineNumber = 1;
    sourceTab.currentTextLineNumberEnd = 9;

    final tab = PdfCommentatorsTab(sourceTab: sourceTab);

    await tester.pumpWidget(
      _wrap(PdfCommentatorsTabScreen(tab: tab)),
    );
    await tester.pump();

    // הסנכרון משתקף בטווח השורות שמועבר ל-PdfCommentaryPanel:
    // 'פרק א' מתחיל בשורה 1.
    PdfCommentaryPanel panel() =>
        tester.widget<PdfCommentaryPanel>(find.byType(PdfCommentaryPanel));
    expect(panel().lineStartOverride, 1);

    sourceTab.currentTitle.value = 'פרק ב';
    sourceTab.currentTextLineNumber = 10;
    sourceTab.currentTextLineNumberEnd = 19;
    await tester.pump();

    // הבחירה התעדכנה ל'פרק ב' (מתחיל בשורה 10)
    expect(panel().lineStartOverride, 10);
  });

  testWidgets(
    'תצוגת ספר: כותרת משולבת נפתחת על העמוד הראשון ומציגה גם את העמוד השני',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final sourceTab = PdfBookTab(
        book: PdfBook(title: 'PDF בדיקה', path: '/tmp/book.pdf'),
        pageNumber: 2,
      );
      addTearDown(sourceTab.dispose);

      sourceTab.pdfHeadings = PdfHeadings(
        bookTitle: 'PDF בדיקה',
        headingsMap: {
          'פרק א': 1,
          'פרק ב': 10,
          'פרק ג': 20,
        },
      );
      // כותרת ספירייד משולבת (כפי שנוצרת בתצוגת ספר)
      sourceTab.currentTitle.value = 'פרק ב — פרק ג';

      final tab = PdfCommentatorsTab(sourceTab: sourceTab);

      await tester.pumpWidget(
        _wrap(PdfCommentatorsTabScreen(tab: tab)),
      );
      await tester.pump();

      PdfCommentaryPanel panel() =>
          tester.widget<PdfCommentaryPanel>(find.byType(PdfCommentaryPanel));

      // לא נופל ל'פרק א' (שורה 1) — נבחר העמוד הראשון בספירייד, 'פרק ב' (שורה 10)
      expect(panel().lineStartOverride, 10);
      // העמוד השני בספירייד ('פרק ג', שורה 20) נכלל דרך extraLineIndices
      expect(panel().extraLineIndices, contains(20));
    },
  );

  testWidgets('כותרת חוקית עם מקף ארוך אינה מפוצלת בטעות לספירייד', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final sourceTab = PdfBookTab(
      book: PdfBook(title: 'PDF בדיקה', path: '/tmp/book.pdf'),
      pageNumber: 3,
    );
    addTearDown(sourceTab.dispose);

    sourceTab.pdfHeadings = PdfHeadings(
      bookTitle: 'PDF בדיקה',
      headingsMap: {
        'שער': 1,
        'שער — מבוא': 30,
        'פרק א': 40,
      },
    );
    // כותרת בודדת חוקית שמכילה מקף ארוך — אינה ספירייד
    sourceTab.currentTitle.value = 'שער — מבוא';

    final tab = PdfCommentatorsTab(sourceTab: sourceTab);

    await tester.pumpWidget(
      _wrap(PdfCommentatorsTabScreen(tab: tab)),
    );
    await tester.pump();

    PdfCommentaryPanel panel() =>
        tester.widget<PdfCommentaryPanel>(find.byType(PdfCommentaryPanel));

    // נבחרה הכותרת המלאה (שורה 30), לא 'שער' (שורה 1)
    expect(panel().lineStartOverride, 30);
    // אין הוספת עמוד שני — זו כותרת בודדת
    expect(panel().extraLineIndices, isNull);
  });

  testWidgets('ספירייד שכותרתו הראשונה מכילה מקף — מתפצל במקום הנכון', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final sourceTab = PdfBookTab(
      book: PdfBook(title: 'PDF בדיקה', path: '/tmp/book.pdf'),
      pageNumber: 2,
    );
    addTearDown(sourceTab.dispose);

    sourceTab.pdfHeadings = PdfHeadings(
      bookTitle: 'PDF בדיקה',
      headingsMap: {
        'שער — מבוא': 10,
        'פרק א': 20,
        'פרק ב': 30,
      },
    );
    // העמוד הראשון בספירייד הוא הכותרת 'שער — מבוא' (מכילה מקף בעצמה)
    sourceTab.currentTitle.value = 'שער — מבוא — פרק א';

    final tab = PdfCommentatorsTab(sourceTab: sourceTab);

    await tester.pumpWidget(
      _wrap(PdfCommentatorsTabScreen(tab: tab)),
    );
    await tester.pump();

    PdfCommentaryPanel panel() =>
        tester.widget<PdfCommentaryPanel>(find.byType(PdfCommentaryPanel));

    // העמוד הראשון נבחר נכון ('שער — מבוא', שורה 10) ולא פוצל ל'שער'
    expect(panel().lineStartOverride, 10);
    // העמוד השני ('פרק א', שורה 20) נכלל
    expect(panel().extraLineIndices, contains(20));
  });

  testWidgets(
    'כרטסיית מפרשי PDF מציגה "טוען מפרשים..." בזמן טעינת links של sourceTab',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final sourceTab = PdfBookTab(
        book: PdfBook(title: 'PDF בדיקה', path: '/tmp/book.pdf'),
        pageNumber: 1,
      );
      addTearDown(sourceTab.dispose);

      sourceTab.pdfHeadings = PdfHeadings(
        bookTitle: 'PDF בדיקה',
        headingsMap: {
          'פרק א': 1,
        },
      );
      sourceTab.currentTitle.value = 'פרק א';
      sourceTab.currentTextLineNumber = 1;
      sourceTab.currentTextLineNumberEnd = 9;
      sourceTab.linksLoadingNotifier.value = true;

      final tab = PdfCommentatorsTab(sourceTab: sourceTab);

      await tester.pumpWidget(
        _wrap(PdfCommentatorsTabScreen(tab: tab)),
      );
      await tester.pump();

      expect(find.text('טוען מפרשים...'), findsOneWidget);
      expect(find.text('לא נמצאו מפרשים לקטע הנבחר'), findsNothing);

      sourceTab.linksLoadingNotifier.value = false;
      await tester.pump();

      expect(find.text('לא נמצאו מפרשים לקטע הנבחר'), findsOneWidget);
    },
  );

  for (final isMac in [false, true]) {
    testWidgets(
      '${isMac ? 'Command' : 'Ctrl'}+F פותח את לשונית החיפוש וממקד את השדה',
      (tester) async {
        final previousMacOverride = ShortcutHelper.isMacForTesting;
        ShortcutHelper.isMacForTesting = isMac;
        addTearDown(() => ShortcutHelper.isMacForTesting = previousMacOverride);
        tester.view.physicalSize = const Size(1600, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final sourceTab = PdfBookTab(
          book: PdfBook(title: 'PDF בדיקה', path: '/tmp/book.pdf'),
          pageNumber: 1,
        );
        addTearDown(sourceTab.dispose);
        final tab = PdfCommentatorsTab(sourceTab: sourceTab);
        await tester.pumpWidget(_wrap(PdfCommentatorsTabScreen(tab: tab)));
        await tester.pump();
        expect(find.byType(NavPanelTabHeader), findsNothing);

        final modifier = ShortcutHelper.usesMacModifiers
            ? LogicalKeyboardKey.metaLeft
            : LogicalKeyboardKey.controlLeft;
        await tester.sendKeyDownEvent(modifier);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
        await tester.sendKeyUpEvent(modifier);
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<NavPanelTabHeader>(find.byType(NavPanelTabHeader))
              .controller
              .index,
          2,
        );
        expect(
          tester
              .widget<CommentarySearchPane>(find.byType(CommentarySearchPane))
              .focusNode
              .hasFocus,
          isTrue,
        );
      },
    );
  }

  for (final isMac in [false, true]) {
    testWidgets('קיצור ניווט מכבד עריכת חיפוש עברי (macOS: $isMac)', (
      tester,
    ) async {
      ShortcutHelper.isMacForTesting = isMac;
      addTearDown(() => ShortcutHelper.isMacForTesting = null);
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final previousShortcut = Settings.getValue<String>(
        'key-shortcut-toggle-nav-pane',
      );
      addTearDown(
        () => Settings.setValue<String?>(
          'key-shortcut-toggle-nav-pane',
          previousShortcut,
        ),
      );
      await Settings.setValue<String>('key-shortcut-toggle-nav-pane', 'l');
      final sourceTab = PdfBookTab(
        book: PdfBook(title: 'ספר בדיקה', path: '/tmp/book.pdf'),
        pageNumber: 1,
      );
      addTearDown(sourceTab.dispose);
      await tester.pumpWidget(
        _wrap(
          PdfCommentatorsTabScreen(
            tab: PdfCommentatorsTab(sourceTab: sourceTab),
          ),
        ),
      );
      await tester.pump();
      bool paneOpen() =>
          tester.widget<NavSidePanel>(find.byType(NavSidePanel)).isOpen;
      expect(paneOpen(), isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyL, character: 'ל');
      await tester.pumpAndSettle();
      expect(paneOpen(), isTrue);

      final modifier = isMac
          ? LogicalKeyboardKey.metaLeft
          : LogicalKeyboardKey.controlLeft;
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(modifier);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<CommentarySearchPane>(find.byType(CommentarySearchPane))
            .focusNode
            .hasFocus,
        isTrue,
      );
      for (final shifted in [false, true]) {
        await Settings.setValue<String>(
          'key-shortcut-toggle-nav-pane',
          shifted ? 'shift+l' : 'l',
        );
        if (shifted) {
          await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.keyL, character: 'ל');
        if (shifted) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pumpAndSettle();
        expect(
          paneOpen(),
          isTrue,
          reason: 'הקלדה בשדה אינה מפעילה קיצור ניווט',
        );
      }
      await Settings.setValue<String>('key-shortcut-toggle-nav-pane', 'meta+l');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      expect(paneOpen(), isFalse, reason: 'קיצור עם modifier פועל גם מתוך שדה');
    });
  }

  testWidgets('קיצור חלונית הניווט פותח וסוגר אותה (issue #2678)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final sourceTab = PdfBookTab(
      book: PdfBook(title: 'PDF בדיקה', path: '/tmp/book.pdf'),
      pageNumber: 1,
    );
    addTearDown(sourceTab.dispose);
    final tab = PdfCommentatorsTab(sourceTab: sourceTab);
    await tester.pumpWidget(_wrap(PdfCommentatorsTabScreen(tab: tab)));
    await tester.pump();

    final modifier = ShortcutHelper.usesMacModifiers
        ? LogicalKeyboardKey.metaLeft
        : LogicalKeyboardKey.controlLeft;
    for (final expected in [true, false]) {
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(modifier);
      await tester.pumpAndSettle();
      expect(
        tester.widget<NavSidePanel>(find.byType(NavSidePanel)).isOpen,
        expected,
      );
    }
  });

  testWidgets('קיצורי הזום והכותרות פועלים בכרטיסיית מפרשי PDF '
      '(issue #5796)', (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final sourceTab = PdfBookTab(
      book: PdfBook(title: 'PDF בדיקה', path: '/tmp/book.pdf'),
      pageNumber: 1,
    );
    addTearDown(sourceTab.dispose);
    sourceTab.pdfHeadings = PdfHeadings(
      bookTitle: 'PDF בדיקה',
      headingsMap: {'פרק א': 1, 'פרק ב': 10},
    );
    sourceTab.currentTitle.value = 'פרק א';
    final settingsBloc = _FakeSettingsBloc();
    addTearDown(settingsBloc.close);
    await tester.pumpWidget(
      _wrap(
        PdfCommentatorsTabScreen(tab: PdfCommentatorsTab(sourceTab: sourceTab)),
        settingsBloc: settingsBloc,
      ),
    );
    await tester.pump();
    int? lineStart() => tester
        .widget<PdfCommentaryPanel>(find.byType(PdfCommentaryPanel))
        .lineStartOverride;
    expect(lineStart(), 1);

    Future<void> press(
      LogicalKeyboardKey modifier,
      LogicalKeyboardKey key,
    ) async {
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(modifier);
      await tester.pump();
    }

    await press(LogicalKeyboardKey.altLeft, LogicalKeyboardKey.pageDown);
    expect(lineStart(), 10);
    await press(LogicalKeyboardKey.altLeft, LogicalKeyboardKey.pageUp);
    expect(lineStart(), 1);

    final ctrl = ShortcutHelper.usesMacModifiers
        ? LogicalKeyboardKey.metaLeft
        : LogicalKeyboardKey.controlLeft;
    await press(ctrl, LogicalKeyboardKey.equal);
    await press(ctrl, LogicalKeyboardKey.minus);
    expect(
      settingsBloc.events.whereType<AdjustCommentatorsFontSize>().map(
        (event) => event.delta,
      ),
      [2.0, -2.0],
    );

    // קיצור בלי modifier אינו פועל בזמן הקלדה בשדה החיפוש.
    final previousShortcut = Settings.getValue<String>(
      'key-shortcut-next-toc',
    );
    addTearDown(
      () => Settings.setValue<String?>(
        'key-shortcut-next-toc',
        previousShortcut,
      ),
    );
    await Settings.setValue<String>('key-shortcut-next-toc', 'n');
    await press(ctrl, LogicalKeyboardKey.keyF);
    await tester.pumpAndSettle();
    expect(ShortcutHelper.isEditingText, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN, character: 'n');
    await tester.pump();
    expect(lineStart(), 1);

    await Settings.setValue<String>('key-shortcut-next-toc', 'alt+pagedown');
    await press(LogicalKeyboardKey.altLeft, LogicalKeyboardKey.pageDown);
    expect(lineStart(), 1);
  });

  testWidgets('חלונית הניווט בעיצוב האחיד: NavSidePanel, כותרת ועץ כרטיסים', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final sourceTab = PdfBookTab(
      book: PdfBook(title: 'PDF בדיקה', path: '/tmp/book.pdf'),
      pageNumber: 1,
    );
    addTearDown(sourceTab.dispose);
    sourceTab.pdfHeadings = PdfHeadings(
      bookTitle: 'PDF בדיקה',
      headingsMap: {'פרק א': 1, 'פרק ב': 10},
    );
    sourceTab.currentTitle.value = 'פרק א';

    final tab = PdfCommentatorsTab(sourceTab: sourceTab);
    await tester.pumpWidget(_wrap(PdfCommentatorsTabScreen(tab: tab)));
    await tester.pump();

    expect(find.byType(NavSidePanel), findsOneWidget);
    // פתיחת החלונית דרך הכפתור האחיד של כל המסכים.
    await tester.tap(find.byType(NavPanelToggleButton));
    await tester.pumpAndSettle();

    expect(find.byType(NavPanelTabHeader), findsOneWidget);
    // שורות העץ בעיצוב הספרייה: כרטיס מקובץ + שורת ניווט.
    expect(find.byType(NavTreeGroupCard), findsWidgets);
    expect(find.widgetWithText(NavTreeTile, 'פרק א'), findsOneWidget);
  });

  testWidgets('בחירת כותרת בעץ הניווט שומרת את החיפוש במפרשים', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final sourceTab = PdfBookTab(
      book: PdfBook(title: 'PDF בדיקה', path: '/tmp/book.pdf'),
      pageNumber: 1,
    );
    addTearDown(sourceTab.dispose);
    sourceTab.pdfHeadings = PdfHeadings(
      bookTitle: 'PDF בדיקה',
      headingsMap: {'פרק א': 1, 'פרק ב': 10},
    );
    sourceTab.currentTitle.value = 'פרק א';
    final tab = PdfCommentatorsTab(sourceTab: sourceTab);
    await tester.pumpWidget(_wrap(PdfCommentatorsTabScreen(tab: tab)));
    await tester.pump();

    await tester.tap(find.byTooltip('חיפוש').first);
    await tester.pumpAndSettle();
    final searchField = find.widgetWithText(TextField, 'חיפוש במפרשים...');
    await tester.enterText(searchField, 'אמר');
    await tester.pumpAndSettle();

    await tester.tap(find.text('ניווט'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(NavTreeTile, 'פרק ב'));
    await tester.pumpAndSettle();

    // המיקוד עבר לשדה הניווט, ולכן PageView רשאי לפרוק את לשונית החיפוש.
    // בודקים שהשאילתה נשמרה כאשר המשתמש חוזר אליה.
    await tester.tap(
      find.descendant(
        of: find.byType(NavPanelTabHeader),
        matching: find.text('חיפוש'),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<EditableText>(
            find.descendant(
              of: searchField,
              matching: find.byType(EditableText),
            ),
          )
          .controller
          .text,
      'אמר',
    );
  });

  testWidgets('חיפוש הכותרות מתמקד בפתיחה ובחזרה לניווט ושומר את השאילתה', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final sourceTab = PdfBookTab(
      book: PdfBook(title: 'PDF בדיקה', path: '/tmp/book.pdf'),
      pageNumber: 1,
    );
    addTearDown(sourceTab.dispose);
    sourceTab.pdfHeadings = PdfHeadings(
      bookTitle: 'PDF בדיקה',
      headingsMap: {'כותרת א': 1, 'כותרת ב': 10},
    );
    sourceTab.currentTitle.value = 'כותרת א';
    final tab = PdfCommentatorsTab(sourceTab: sourceTab);
    await tester.pumpWidget(_wrap(PdfCommentatorsTabScreen(tab: tab)));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(NavPanelToggleButton));
    await tester.pumpAndSettle();
    final navigationField = find.widgetWithText(TextField, 'איתור כותרת...');
    EditableText field() => tester.widget<EditableText>(
      find.descendant(of: navigationField, matching: find.byType(EditableText)),
    );
    expect(navigationField, findsOneWidget);
    expect(field().focusNode.hasFocus, isTrue);
    await tester.enterText(navigationField, 'כותרת');
    await tester.tap(
      find.descendant(
        of: find.byType(NavPanelTabHeader),
        matching: find.text('חיפוש'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('ניווט'));
    await tester.pumpAndSettle();
    expect(field().focusNode.hasFocus, isTrue);
    expect(field().controller.text, 'כותרת');
    await tester.tap(find.byType(NavPanelToggleButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(NavPanelToggleButton));
    await tester.pumpAndSettle();
    expect(field().focusNode.hasFocus, isTrue);
    expect(field().controller.text, 'כותרת');
  });

  // issue #1112 — פערים מול כרטיסיית המפרשים של ספר טקסט.
  group('התאמה לכרטיסיית המפרשים של טקסט (issue #1112)', () {
    PdfBookTab sourceTab() {
      final tab = PdfBookTab(
        book: PdfBook(title: 'PDF בדיקה', path: '/tmp/book.pdf'),
        pageNumber: 1,
      );
      tab.pdfHeadings = PdfHeadings(
        bookTitle: 'PDF בדיקה',
        headingsMap: {'פרק א': 1, 'פרק ב': 10},
      );
      tab.currentTitle.value = 'פרק א';
      return tab;
    }

    testWidgets(
      'חלונית מעל התוכן במסך צר: גלילה אינה סוגרת, לחיצה על התוכן סוגרת',
      (
        tester,
      ) async {
        tester.view.physicalSize = const Size(700, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final source = sourceTab();
        addTearDown(source.dispose);

        await tester.pumpWidget(
          _wrap(
            PdfCommentatorsTabScreen(
              tab: PdfCommentatorsTab(sourceTab: source),
            ),
          ),
        );
        await tester.pump();

        await tester.tap(find.byType(NavPanelToggleButton));
        await tester.pumpAndSettle();
        NavSidePanel panel() =>
            tester.widget<NavSidePanel>(find.byType(NavSidePanel));
        expect(panel().isOpen, isTrue);

        // גלילת המשתמש ברשימת המפרשים, כפי שהיא עולה מהרשימה אל המסך.
        final context = tester.element(find.byType(PdfCommentaryPanel));
        UserScrollNotification(
          metrics: FixedScrollMetrics(
            minScrollExtent: 0,
            maxScrollExtent: 1000,
            pixels: 100,
            viewportDimension: 500,
            axisDirection: AxisDirection.down,
            devicePixelRatio: 1,
          ),
          context: context,
          direction: ScrollDirection.forward,
        ).dispatch(context);
        await tester.pumpAndSettle();

        expect(panel().isOpen, isTrue, reason: 'גלילה אינה סגירה מפורשת');

        // ההצללה מכסה את המפרשים; לחיצה עליה סוגרת את החלונית.
        await tester.tapAt(const Offset(100, 450));
        await tester.pumpAndSettle();

        expect(panel().isOpen, isFalse);
      },
    );

    testWidgets('הגדרת רוחב הטקסט חלה על רשימת המפרשים', (tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final source = sourceTab();
      source.links = [
        Link(
          heRef: 'מפרש בדיקה',
          index1: 1,
          path2: '/tmp/commentary.txt',
          index2: 0,
          connectionType: 'COMMENTARY',
        ),
      ];
      addTearDown(source.dispose);

      await tester.pumpWidget(
        _wrap(
          PdfCommentatorsTabScreen(tab: PdfCommentatorsTab(sourceTab: source)),
          settings: SettingsState.initial().copyWith(textMaxWidth: 600),
        ),
      );
      await tester.pumpAndSettle();

      final list = find.descendant(
        of: find.byType(PdfCommentaryPanel),
        matching: find.byType(ScrollablePositionedList),
      );
      expect(
        list,
        findsOneWidget,
      );
      expect(tester.getSize(list).width, lessThanOrEqualTo(600.0));

      final panelRect = tester.getRect(find.byType(PdfCommentaryPanel));
      final scrollbarRect = tester.getRect(
        find.byType(ScrollablePositionedListScrollbar),
      );
      expect(scrollbarRect.right, panelRect.right);
    });
  });
  testWidgets('אפשר לסגור את חלונית הניווט במפרשי PDF אחרי הקטנת החלון', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final sourceTab = PdfBookTab(
      book: PdfBook(title: 'PDF probe', path: '/tmp/book.pdf'),
      pageNumber: 1,
    );
    addTearDown(sourceTab.dispose);
    sourceTab.pdfHeadings = PdfHeadings(
      bookTitle: 'PDF probe',
      headingsMap: {'פרק א': 1, 'פרק ב': 10},
    );
    sourceTab.currentTitle.value = 'פרק א';
    final tab = PdfCommentatorsTab(sourceTab: sourceTab);
    await tester.pumpWidget(_wrap(PdfCommentatorsTabScreen(tab: tab)));
    await tester.pump();
    await tester.tap(find.byType(NavPanelToggleButton));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(700, 900);
    await tester.pumpAndSettle();
    // מסך צר סוגר את החלונית; הכפתור פותח אותה מעל התוכן וסוגר שוב.
    expect(
      tester.widget<NavSidePanel>(find.byType(NavSidePanel)).isOpen,
      isFalse,
    );
    await tester.tap(find.byType(NavPanelToggleButton));
    await tester.pumpAndSettle();
    expect(
      tester.widget<NavSidePanel>(find.byType(NavSidePanel)).isOpen,
      isTrue,
    );
    await tester.tap(find.byType(NavPanelToggleButton));
    await tester.pumpAndSettle();
    final panel = tester.widget<NavSidePanel>(find.byType(NavSidePanel));
    expect(panel.isOpen, isFalse);
  });
}
