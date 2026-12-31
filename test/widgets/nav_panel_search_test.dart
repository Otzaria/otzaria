import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';
import 'package:otzaria/navigation/view/main_window_screen.dart'
    show KeepAlivePage;
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/view/split_pane_view.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/navigation/nav_panel_search.dart';
import 'package:otzaria/widgets/navigation/panel_tab_header.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';

import '../helpers/key_chords.dart';

/// לשונית מדומה עם חיפוש משני: כותרת עם אייקון החיפוש ושלוש שורות.
class _Host extends StatefulWidget {
  final String initialText;
  final VoidCallback? onArrowDown;
  final VoidCallback? onArrowUp;
  final VoidCallback? onClear;
  final int rowCount;
  final NavPanelSearchPresentation presentation;
  final VoidCallback? onFloatingAction;

  const _Host({
    this.initialText = '',
    this.onArrowDown,
    this.onArrowUp,
    this.onClear,
    this.rowCount = 3,
    this.presentation = NavPanelSearchPresentation.collapsible,
    this.onFloatingAction,
  });

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  final host = NavPanelSearchHost();
  late final controller = TextEditingController(text: widget.initialText);
  final focus = FocusNode();

  @override
  void dispose() {
    host.dispose();
    controller.dispose();
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return NavPanelSearchScope(
      host: host,
      child: NavPanelSearchSlot(
        index: 0,
        child: NavPanelCollapsibleSearch(
          presentation: widget.presentation,
          floatingActions: [
            if (widget.onFloatingAction != null)
              IconButton(
                tooltip: 'פעולת כותרת',
                onPressed: widget.onFloatingAction,
                icon: const Icon(FluentIcons.chevron_up_24_regular),
              ),
          ],
          delegate: NavPanelSearchDelegate(
            controller: controller,
            focusNode: focus,
            hintText: 'איתור כותרת...',
            onClear: widget.onClear,
            onArrowDown: widget.onArrowDown,
            onArrowUp: widget.onArrowUp,
          ),
          child: NavTreeFocusGroup(
            child: ListView(
              children: [
                const NavTreeHeader(
                  title: 'בראשית',
                  trailing: NavPanelSearchToggle(),
                ),
                for (var i = 0; i < widget.rowCount; i++)
                  NavTreeGroupCard(
                    isGroupStart: i == 0,
                    isGroupEnd: i == widget.rowCount - 1,
                    child: NavTreeTile.category(
                      title: 'שורה $i',
                      level: 0,
                      isSelected: i == 1,
                      onTap: () {},
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Widget wrap(Widget child) => MaterialApp(
  home: Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(body: SizedBox(width: 400, height: 700, child: child)),
  ),
);

Future<void> _openField(WidgetTester tester) async {
  await tester.tap(find.byType(NavPanelSearchToggle));
  await tester.pumpAndSettle();
}

bool _fieldHasFocus(WidgetTester tester) =>
    tester.binding.focusManager.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<OtzariaSearchField>() !=
    null;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('חיפוש משני בלשונית', () {
    testWidgets('השדה סגור, והאייקון יושב בכותרת הרשימה', (tester) async {
      await tester.pumpWidget(wrap(const _Host()));
      await tester.pumpAndSettle();

      expect(find.byType(OtzariaSearchField), findsNothing);
      expect(
        find.descendant(
          of: find.byType(NavTreeHeader),
          matching: find.byIcon(FluentIcons.search_24_regular),
        ),
        findsOneWidget,
      );
    });

    testWidgets('ה-host פותח וממקד את השדה של הלשונית שלו (#4467)', (
      tester,
    ) async {
      await tester.pumpWidget(wrap(const _Host()));
      await tester.pumpAndSettle();
      final host = tester.state<_HostState>(find.byType(_Host)).host;

      expect(host.openCollapsibleSearch(1), isFalse, reason: 'אין לשונית 1');
      expect(find.byType(OtzariaSearchField), findsNothing);

      expect(host.openCollapsibleSearch(0), isTrue);
      await tester.pumpAndSettle();
      expect(find.byType(OtzariaSearchField), findsOneWidget);
      expect(_fieldHasFocus(tester), isTrue);
    });

    testWidgets('לחיצה על האייקון פותחת שדה ממוקד ומסתירה את האייקון', (
      tester,
    ) async {
      await tester.pumpWidget(wrap(const _Host()));
      await tester.pumpAndSettle();

      await _openField(tester);

      expect(find.byType(OtzariaSearchField), findsOneWidget);
      expect(_fieldHasFocus(tester), isTrue);
      expect(find.byType(IconButton).hitTestable(), findsOneWidget);
      expect(find.byIcon(FluentIcons.search_24_regular), findsNothing);
    });

    testWidgets('X סוגר את השדה, מנקה אותו ומפעיל onClear', (tester) async {
      var clears = 0;
      await tester.pumpWidget(wrap(_Host(onClear: () => clears++)));
      await tester.pumpAndSettle();

      await _openField(tester);
      await tester.enterText(find.byType(OtzariaSearchField), 'אבג');
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(FluentIcons.dismiss_24_regular));
      await tester.pumpAndSettle();

      expect(find.byType(OtzariaSearchField), findsNothing);
      expect(clears, 1);
      final state = tester.state<_HostState>(find.byType(_Host));
      expect(state.controller.text, isEmpty);
    });

    testWidgets('Escape בשדה סוגר אותו', (tester) async {
      await tester.pumpWidget(wrap(const _Host()));
      await tester.pumpAndSettle();

      await _openField(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(find.byType(OtzariaSearchField), findsNothing);
    });

    testWidgets('סינון קיים — השדה מוצג פתוח בלי לחטוף פוקוס', (tester) async {
      await tester.pumpWidget(wrap(const _Host(initialText: 'פרק')));
      await tester.pumpAndSettle();

      expect(find.byType(OtzariaSearchField), findsOneWidget);
      expect(_fieldHasFocus(tester), isFalse);
    });

    testWidgets('טקסט שהוחל מבחוץ על שדה סגור פותח אותו', (tester) async {
      await tester.pumpWidget(wrap(const _Host()));
      await tester.pumpAndSettle();

      tester.state<_HostState>(find.byType(_Host)).controller.text = 'פרק';
      await tester.pumpAndSettle();

      expect(find.byType(OtzariaSearchField), findsOneWidget);
    });

    testWidgets('אייקון מחוץ לחיפוש מתקפל אינו מצויר', (tester) async {
      await tester.pumpWidget(wrap(const NavPanelSearchToggle()));

      expect(find.byType(IconButton), findsNothing);
    });
  });

  group('חיפוש קבוע', () {
    testWidgets('גלוי מיד, בלי כפתור סגירה ובלי לבקש פוקוס בבנייה', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrap(const _Host(presentation: NavPanelSearchPresentation.persistent)),
      );
      await tester.pumpAndSettle();

      expect(find.byType(OtzariaSearchField).hitTestable(), findsOneWidget);
      expect(find.byTooltip('סגור חיפוש'), findsNothing);
      expect(find.byIcon(FluentIcons.search_24_regular), findsNothing);
      expect(_fieldHasFocus(tester), isFalse);

      final state = tester.state<_HostState>(find.byType(_Host));
      expect(state.host.openCollapsibleSearch(0), isTrue);
      await tester.pump();
      expect(_fieldHasFocus(tester), isTrue);
    });

    testWidgets('ניקוי מעדכן את המסנן ומשאיר שדה פתוח וממוקד', (
      tester,
    ) async {
      var clears = 0;
      await tester.pumpWidget(
        wrap(
          _Host(
            presentation: NavPanelSearchPresentation.persistent,
            onClear: () => clears++,
          ),
        ),
      );
      await tester.enterText(find.byType(OtzariaSearchField), 'כותרת');
      await tester.pump();
      await tester.tap(find.byTooltip('נקה'));
      await tester.pumpAndSettle();

      expect(clears, 1);
      expect(find.byType(OtzariaSearchField).hitTestable(), findsOneWidget);
      expect(_fieldHasFocus(tester), isTrue);
      expect(tester.state<_HostState>(find.byType(_Host)).controller.text, '');
    });

    testWidgets('Escape מנקה פעם אחת בלי לסגור את השדה', (tester) async {
      var clears = 0;
      await tester.pumpWidget(
        wrap(
          _Host(
            presentation: NavPanelSearchPresentation.persistent,
            onClear: () => clears++,
          ),
        ),
      );
      await tester.enterText(find.byType(OtzariaSearchField), 'כותרת');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(clears, 1);
      expect(tester.state<_HostState>(find.byType(_Host)).controller.text, '');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(clears, 1);
      expect(find.byType(OtzariaSearchField).hitTestable(), findsOneWidget);
    });

    testWidgets('השדה נשאר קבוע בגלילה ופעולות הכותרת נשארות נגישות', (
      tester,
    ) async {
      var actions = 0;
      final contentFocus = FocusNode();
      addTearDown(contentFocus.dispose);
      await tester.pumpWidget(
        wrap(
          Focus(
            focusNode: contentFocus,
            child: _Host(
              presentation: NavPanelSearchPresentation.persistent,
              rowCount: 80,
              onFloatingAction: () => actions++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final field = find.byType(OtzariaSearchField);
      final fieldRect = tester.getRect(field);
      final state = tester.state<_HostState>(find.byType(_Host));
      state.host.openCollapsibleSearch(0);
      await tester.pump();
      contentFocus.requestFocus();
      await tester.pump();
      expect(_fieldHasFocus(tester), isFalse);

      await tester.drag(find.byType(ListView), const Offset(0, -1500));
      await tester.pumpAndSettle();

      expect(tester.getRect(field), fieldRect);
      expect(field.hitTestable(), findsOneWidget);
      expect(_fieldHasFocus(tester), isFalse);
      expect(contentFocus.hasPrimaryFocus, isTrue);
      expect(find.byType(NavTreeHeader), findsNothing);
      await tester.tap(find.byTooltip('פעולת כותרת'));
      expect(actions, 1);
    });
  });

  // issue #1725 — האייקון נגלל עם הכותרת; במקומו מופיע אייקון צף.
  group('אייקון צף כשהכותרת נגללה', () {
    Finder searchIcon() => find.byIcon(FluentIcons.search_24_regular);
    Finder listScrollable() => find.descendant(
      of: find.byType(ListView),
      matching: find.byType(Scrollable),
    );

    Future<void> scrollBy(WidgetTester tester, double dy) async {
      await tester.drag(find.byType(ListView), Offset(0, dy));
      await tester.pumpAndSettle();
    }

    testWidgets('מופיע רק אחרי שהכותרת יצאה מהתחום ונעלם כשהיא חוזרת', (
      tester,
    ) async {
      await tester.pumpWidget(wrap(const _Host(rowCount: 80)));
      await tester.pumpAndSettle();
      expect(searchIcon(), findsOneWidget);

      await scrollBy(tester, -20);
      expect(searchIcon(), findsOneWidget, reason: 'הכותרת עדיין בתחום');

      await scrollBy(tester, -1500);
      expect(find.byType(NavTreeHeader), findsNothing);
      expect(searchIcon().hitTestable(), findsOneWidget);

      await scrollBy(tester, 3000);
      expect(searchIcon(), findsOneWidget);
      expect(
        find.descendant(of: find.byType(NavTreeHeader), matching: searchIcon()),
        findsOneWidget,
      );
    });

    testWidgets('לחיצה עליו פותחת שדה ממוקד בלי לגלול', (tester) async {
      await tester.pumpWidget(wrap(const _Host(rowCount: 80)));
      await tester.pumpAndSettle();
      await scrollBy(tester, -1500);
      final offset = tester
          .state<ScrollableState>(listScrollable())
          .position
          .pixels;

      await tester.tap(searchIcon());
      await tester.pumpAndSettle();

      expect(find.byType(OtzariaSearchField), findsOneWidget);
      expect(_fieldHasFocus(tester), isTrue);
      expect(searchIcon(), findsNothing);
      expect(
        tester.state<ScrollableState>(listScrollable()).position.pixels,
        offset,
      );
    });

    // issue #1942 — רקע צף עגול חרג מריבוע הריחוף של ה-IconButton.
    testWidgets('הרקע הצף בצורת IconButton של ערכת הנושא', (tester) async {
      final theme = AppThemeData.light(
        ColorScheme.fromSeed(seedColor: Colors.brown),
        compactMenuMode: false,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 700,
              child: const _Host(rowCount: 80),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await scrollBy(tester, -1500);

      final background = tester
          .widgetList<Material>(
            find.ancestor(of: searchIcon(), matching: find.byType(Material)),
          )
          .firstWhere((m) => m.elevation > 0);
      expect(
        background.shape,
        theme.iconButtonTheme.style!.shape!.resolve(const {}),
      );
    });
  });

  group('מקלדת בשדה החיפוש', () {
    testWidgets('חץ למטה מעביר פוקוס לשורה המסומנת', (tester) async {
      await tester.pumpWidget(wrap(const _Host()));
      await tester.pumpAndSettle();
      await _openField(tester);
      expect(_fieldHasFocus(tester), isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();

      String? focusedRowTitle() => tester
          .binding
          .focusManager
          .primaryFocus
          ?.context
          ?.findAncestorWidgetOfExactType<NavTreeTile>()
          ?.title;

      expect(focusedRowTitle(), 'שורה 1');

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(focusedRowTitle(), 'שורה 2');
    });

    testWidgets('onArrowDown/Up — דפדוף בתוצאות בלי לעזוב את השדה', (
      tester,
    ) async {
      var downs = 0;
      var ups = 0;
      await tester.pumpWidget(
        wrap(_Host(onArrowDown: () => downs++, onArrowUp: () => ups++)),
      );
      await tester.pumpAndSettle();
      await _openField(tester);
      final beforeFocus = tester.binding.focusManager.primaryFocus;

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();

      expect(downs, 2);
      expect(ups, 1);
      expect(tester.binding.focusManager.primaryFocus, beforeFocus);
    });

    testWidgets('חץ עם מקש צירוף אינו מדפדף ואינו יוצא מהשדה', (tester) async {
      var steps = 0;
      var shortcutRuns = 0;
      for (final host in [
        _Host(onArrowDown: () => steps++, onArrowUp: () => steps++),
        const _Host(),
      ]) {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(
          wrap(
            CallbackShortcuts(
              bindings: {
                ShortcutHelper.activatorFromShortcut('alt+arrowdown')!: () =>
                    shortcutRuns++,
              },
              child: host,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await _openField(tester);

        for (final modifier in const [
          LogicalKeyboardKey.altLeft,
          LogicalKeyboardKey.shiftLeft,
          LogicalKeyboardKey.controlLeft,
          LogicalKeyboardKey.metaLeft,
        ]) {
          await tester.sendKeyChord(LogicalKeyboardKey.arrowDown, [modifier]);
          await tester.sendKeyChord(LogicalKeyboardKey.arrowUp, [modifier]);
          await tester.pumpAndSettle();
          expect(steps, 0, reason: '${modifier.debugName}');
          expect(
            _fieldHasFocus(tester),
            isTrue,
            reason: '${modifier.debugName}',
          );
        }
      }
      expect(shortcutRuns, 2);
    });

    testWidgets('Shift+חץ למעלה בוחר טקסט, וחץ מוחזק ממשיך לדפדף', (
      tester,
    ) async {
      var downs = 0;
      await tester.pumpWidget(
        wrap(_Host(onArrowDown: () => downs++, onArrowUp: () {})),
      );
      await tester.pumpAndSettle();
      await _openField(tester);
      await tester.enterText(find.byType(OtzariaSearchField), 'אבג');
      await tester.pumpAndSettle();
      final controller = tester
          .state<_HostState>(find.byType(_Host))
          .controller;

      await tester.sendKeyChord(LogicalKeyboardKey.arrowUp, const [
        LogicalKeyboardKey.shiftLeft,
      ]);
      expect(
        controller.selection,
        const TextSelection(baseOffset: 3, extentOffset: 0),
      );

      await tester.sendKeyChord(
        LogicalKeyboardKey.arrowDown,
        const [],
        repeats: 2,
      );
      expect(downs, 3);
    });

    testWidgets('חץ ימין/שמאל נשארים בטקסט', (tester) async {
      await tester.pumpWidget(wrap(const _Host()));
      await tester.pumpAndSettle();
      await _openField(tester);
      await tester.enterText(find.byType(OtzariaSearchField), 'אבג');
      await tester.pumpAndSettle();
      final beforeFocus = tester.binding.focusManager.primaryFocus;

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();

      expect(tester.binding.focusManager.primaryFocus, beforeFocus);
      expect(find.text('אבג'), findsOneWidget);
    });
  });

  // issue #1268 — בתצוגה מפוצלת החלון רחב אך החלונית צרה; החלטות רוחב
  // (מיקוד יזום של שדה) חייבות להימדד לפי החלונית.
  testWidgets('השדה ממוקד גם כשהפוקוס בטקסט הספר (issue #1994)', (
    tester,
  ) async {
    final bookFocus = FocusNode();
    addTearDown(bookFocus.dispose);
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      wrap(
        Column(
          children: [
            Focus(focusNode: bookFocus, child: const SizedBox(height: 10)),
            Expanded(
              child: NavPanelCollapsibleSearch(
                delegate: NavPanelSearchDelegate(
                  controller: controller,
                  hintText: 'סינון מפרשים...',
                ),
                child: ListView(
                  children: const [
                    NavTreeHeader(
                      title: 'מפרשים',
                      trailing: NavPanelSearchToggle(),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
    bookFocus.requestFocus();
    await tester.pumpAndSettle();

    await _openField(tester);

    expect(_fieldHasFocus(tester), isTrue);
  });

  group('רוחב לפי החלונית ולא לפי החלון (issue #1268)', () {
    testWidgets('חלונית צרה בתוך חלון רחב — אינה רחבה', (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      bool? isWide;
      await tester.pumpWidget(
        MaterialApp(
          home: NavPanelPaneWidthScope(
            width: 300,
            child: Builder(
              builder: (context) {
                isWide = NavPanelSearch.isWide(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      expect(isWide, isFalse);
    });

    testWidgets('כל חלונית ב-SplitPaneView מקבלת את רוחבה', (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      double? paneWidth;
      await tester.pumpWidget(
        MaterialApp(
          home: Row(
            children: [
              SizedBox(
                width: 320,
                child: SplitPaneView.buildPane(
                  _FakePane('א'),
                  (_) => Builder(
                    builder: (context) {
                      paneWidth = NavPanelPaneWidthScope.maybeOf(context);
                      return const SizedBox.shrink();
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      );

      expect(paneWidth, 320);
    });
  });

  group('לשונית חיה שאינה מוצגת', () {
    late TabController tabs;
    final host = NavPanelSearchHost();
    final fields = [FocusNode(), FocusNode()];
    final controllers = [TextEditingController(), TextEditingController()];

    tearDownAll(() {
      host.dispose();
      for (var i = 0; i < 2; i++) {
        fields[i].dispose();
        controllers[i].dispose();
      }
    });

    /// שתי לשוניות עם שדה ושורות, אחרי ביקור בשתיהן; מוצגת השנייה.
    Future<void> pumpTabs(WidgetTester tester) async {
      tabs = TabController(length: 2, vsync: tester);
      addTearDown(tabs.dispose);
      await tester.pumpWidget(
        wrap(
          NavPanelSearchScope(
            host: host,
            child: PanelTabView(
              controller: tabs,
              children: [
                for (var i = 0; i < 2; i++)
                  NavPanelSearchSlot(
                    index: i,
                    child: KeepAlivePage(
                      child: NavPanelCollapsibleSearch(
                        presentation: NavPanelSearchPresentation.persistent,
                        delegate: NavPanelSearchDelegate(
                          controller: controllers[i],
                          focusNode: fields[i],
                          hintText: 'שדה $i',
                        ),
                        child: ListView(
                          children: [
                            for (var row = 0; row < 2; row++)
                              NavTreeTile.category(
                                title: 'לשונית $i שורה $row',
                                level: 0,
                                onTap: () {},
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
      tabs.index = 1;
      await tester.pumpAndSettle();
    }

    bool focusInTab(int tab) {
      final context = FocusManager.instance.primaryFocus!.context!;
      return NavPanelSearchSlot.indexOf(context) == tab;
    }

    testWidgets('סבב Tab ו-Shift+Tab נשאר בלשונית המוצגת', (tester) async {
      await pumpTabs(tester);
      fields[1].requestFocus();
      await tester.pump();
      for (final backwards in [false, true]) {
        for (var i = 0; i < 8; i++) {
          if (backwards) {
            await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
          }
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          if (backwards) {
            await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
          }
          await tester.pumpAndSettle();
          expect(focusInTab(1), isTrue, reason: 'Tab מספר $i');
        }
      }
    });

    testWidgets('חץ למטה מהשדה מגיע לשורה של הלשונית המוצגת', (tester) async {
      await pumpTabs(tester);
      fields[1].requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(fields[1].hasPrimaryFocus, isFalse);
      expect(focusInTab(1), isTrue);
    });

    testWidgets('שדה בלשונית שנבחרה באותו אירוע מקבל פוקוס', (tester) async {
      await pumpTabs(tester);
      tabs.index = 0;
      host.openCollapsibleSearch(0);
      await tester.pumpAndSettle();
      expect(fields[0].hasPrimaryFocus, isTrue);

      // הפוקוס אינו נשאר בשדה של לשונית שעזבו.
      tabs.index = 1;
      await tester.pumpAndSettle();
      expect(fields[0].hasFocus, isFalse);
    });
  });
}

class _FakePane extends OpenedTab {
  _FakePane(super.title);
  @override
  OpenedTab clone() => this;
  @override
  Map<String, dynamic> toJson() => {'type': '_FakePane', 'title': title};
}
