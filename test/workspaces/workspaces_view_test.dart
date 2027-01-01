import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/title_bar_flyout/title_bar_flyout_header.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';
import 'package:otzaria/widgets/lists/compact_list_row.dart';
import 'package:otzaria/widgets/lists/compact_row_edit.dart';
import 'package:otzaria/widgets/feedback/scrollable_positioned_list_scrollbar.dart';
import 'package:otzaria/widgets/lists/reorder_handle.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/workspaces/bloc/workspace_event.dart';
import 'package:otzaria/workspaces/bloc/workspace_state.dart';
import 'package:otzaria/workspaces/view/workspaces_view.dart';
import 'package:otzaria/workspaces/workspace.dart';
import 'package:otzaria/workspaces/workspace_delete_cleanup.dart';

import '../helpers/memory_settings_cache.dart';

/// כמו בחלונית של שורת הכותרת: [docked] null = בלי חלונית.
Widget _inFlyout({
  required bool? docked,
  required SettingsLanguage? language,
  required Widget child,
}) {
  Widget result = docked == null
      ? child
      : TitleBarFlyoutScope(isDocked: docked, canPin: true, child: child);
  if (language != null) {
    result = SettingsTextScope(language: language, child: result);
  }
  return result;
}

Future<_TestWorkspaceBloc> _pumpSwitcherAt(
  WidgetTester tester,
  Size window,
  List<String> names, {
  Widget? above,
  bool? docked,
  SettingsLanguage? language,
}) async {
  final workspaces = [
    for (final name in names) Workspace(name: name, tabs: const []),
  ];
  final workspaceBloc = _TestWorkspaceBloc(
    WorkspaceState(
      workspaces: workspaces,
      isLoading: false,
      activeWorkspaceId: workspaces.first.id,
    ),
  );
  final tabsBloc = _TestTabsBloc(TabsState.initial());
  final navigationBloc = _TestNavigationBloc(
    const NavigationState(currentScreen: Screen.reading),
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await workspaceBloc.close();
    await tabsBloc.close();
    await navigationBloc.close();
  });
  tester.view.physicalSize = window;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<WorkspaceBloc>.value(value: workspaceBloc),
        BlocProvider<TabsBloc>.value(value: tabsBloc),
        BlocProvider<NavigationBloc>.value(value: navigationBloc),
      ],
      child: MaterialApp(
        locale: const Locale('he', 'IL'),
        localizationsDelegates: const [
          GlobalCupertinoLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        supportedLocales: const [Locale('he', 'IL')],
        home: _inFlyout(
          docked: docked,
          language: language,
          child: Scaffold(
            body: above == null
                ? const WorkspacesView()
                : Column(
                    children: [
                      above,
                      const Expanded(child: WorkspacesView()),
                    ],
                  ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(
    Directionality.of(tester.element(find.byType(WorkspacesView))),
    TextDirection.rtl,
  );
  return workspaceBloc;
}

FocusNode searchFocus(WidgetTester tester) => tester
    .widget<EditableText>(
      find.descendant(
        of: find.byType(OtzariaSearchField),
        matching: find.byType(EditableText),
      ),
    )
    .focusNode;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  group('שמירת פוקוס מקלדת בשינוי שם שולחן עבודה', () {
    testWidgets(
      'מצב העריכה שורד rebuild של ה-viewport (פתיחת מקלדת וירטואלית)',
      (tester) async {
        // רגרסיה: במצב עריכת שם, פתיחת המקלדת מכווצת את ה-viewport וגורמת
        // rebuild של הדיאלוג. בעבר מצב העריכה אוחסן במשתני closure בתוך Builder
        // ולכן התאפס ב-rebuild — שדה הקלט נעלם והמקלדת נסגרה מיד אחרי שנפתחה.
        final workspace = Workspace(name: 'שולחן א', tabs: const []);
        final workspaceBloc = _TestWorkspaceBloc(
          WorkspaceState(
            workspaces: [workspace],
            isLoading: false,
            activeWorkspaceId: workspace.id,
          ),
        );
        final tabsBloc = _TestTabsBloc(TabsState.initial());
        final navigationBloc = _TestNavigationBloc(
          const NavigationState(currentScreen: Screen.reading),
        );

        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          await workspaceBloc.close();
          await tabsBloc.close();
          await navigationBloc.close();
        });

        tester.view.physicalSize = const Size(1200, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MultiBlocProvider(
            providers: [
              BlocProvider<WorkspaceBloc>.value(value: workspaceBloc),
              BlocProvider<TabsBloc>.value(value: tabsBloc),
              BlocProvider<NavigationBloc>.value(value: navigationBloc),
            ],
            child: const MaterialApp(
              locale: Locale('he', 'IL'),
              localizationsDelegates: [
                GlobalCupertinoLocalizations.delegate,
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
              ],
              supportedLocales: [Locale('he', 'IL')],
              home: Scaffold(body: WorkspacesView()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // כניסה למצב עריכה — לחיצה על עיפרון העריכה.
        await tester.tap(
          find.byWidgetPredicate(
            (w) => w is Icon && w.icon == FluentIcons.edit_24_regular,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          _renameField,
          findsOneWidget,
          reason: 'שדה עריכת השם אמור להופיע אחרי לחיצה על עיפרון',
        );

        // כיווץ ה-viewport — מדמה פתיחת מקלדת וירטואלית שגורמת rebuild לדיאלוג.
        tester.view.physicalSize = const Size(1200, 700);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(
          _renameField,
          findsOneWidget,
          reason:
              'מצב העריכה אסור שיתאפס ב-rebuild — אחרת שדה הקלט נעלם '
              'והמקלדת נסגרת מיד',
        );
      },
    );

    testWidgets('שמירת השם שולחת RenameWorkspace לבלוק', (tester) async {
      final workspace = Workspace(name: 'שולחן א', tabs: const []);
      final workspaceBloc = _TestWorkspaceBloc(
        WorkspaceState(
          workspaces: [workspace],
          isLoading: false,
          activeWorkspaceId: workspace.id,
        ),
      );
      final tabsBloc = _TestTabsBloc(TabsState.initial());
      final navigationBloc = _TestNavigationBloc(
        const NavigationState(currentScreen: Screen.reading),
      );

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await workspaceBloc.close();
        await tabsBloc.close();
        await navigationBloc.close();
      });

      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<WorkspaceBloc>.value(value: workspaceBloc),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
            BlocProvider<NavigationBloc>.value(value: navigationBloc),
          ],
          child: const MaterialApp(
            locale: Locale('he', 'IL'),
            localizationsDelegates: [
              GlobalCupertinoLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
            ],
            supportedLocales: [Locale('he', 'IL')],
            home: Scaffold(body: WorkspacesView()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byWidgetPredicate(
          (w) => w is Icon && w.icon == FluentIcons.edit_24_regular,
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(_renameField, 'שם חדש');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      final renameEvents = workspaceBloc.addedEvents
          .whereType<RenameWorkspace>()
          .toList();
      expect(renameEvents, hasLength(1));
      expect(renameEvents.single.workspaceId, workspace.id);
      expect(renameEvents.single.newName, 'שם חדש');
    });
  });

  // issue #6993 — השם הקיים מסומן כולו, כך שהקלדה מחליפה אותו מיד.
  testWidgets(
    '"שנה שם" מעביר פוקוס לשדה השם ומסמן אותו',
    (tester) async {
      await _pumpSwitcherAt(tester, const Size(1200, 1600), ['שולחן לימוד']);
      final windows = defaultTargetPlatform == TargetPlatform.windows;
      expect(searchFocus(tester).hasFocus, windows);

      if (windows) {
        // בדסקטופ כפתורי השורה מוצגים רק בריחוף.
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        await mouse.moveTo(tester.getCenter(find.byType(CompactListRow)));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byIcon(FluentIcons.edit_24_regular));
      await tester.pumpAndSettle();

      final editable = tester.widget<EditableText>(
        find.descendant(of: _renameField, matching: find.byType(EditableText)),
      );
      expect(editable.focusNode.hasPrimaryFocus, isTrue);
      expect(searchFocus(tester).hasFocus, isFalse);
      expect(
        editable.controller.selection,
        const TextSelection(baseOffset: 0, extentOffset: 'שולחן לימוד'.length),
      );
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.android,
    }),
  );

  // issue #7245 — טקסט שדה העריכה היה בגודל ובמשקל אחרים משם השולחן שמוצג
  // אחרי השמירה, כך שהשם "קפץ" בכניסה לעריכה וביציאה ממנה.
  testWidgets('שינוי שם: טקסט השדה זהה לשם השולחן המוצג (#7245)', (
    tester,
  ) async {
    await _pumpSwitcherAt(tester, const Size(1200, 1600), ['שולחן לימוד']);
    TextStyle shownStyle() => tester
        .renderObject<RenderParagraph>(find.text('שולחן לימוד'))
        .text
        .style!;
    final shown = shownStyle();

    await tester.tap(
      find.byWidgetPredicate(
        (w) => w is Icon && w.icon == FluentIcons.edit_24_regular,
      ),
    );
    await tester.pumpAndSettle();
    final editable = tester.widget<EditableText>(
      find.descendant(of: _renameField, matching: find.byType(EditableText)),
    );
    expect(editable.style.fontSize, shown.fontSize);
    expect(editable.style.fontWeight, shown.fontWeight);

    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(shownStyle().fontSize, shown.fontSize);
    expect(shownStyle().fontWeight, shown.fontWeight);
  });

  // issue #2728 — אחרי שמירת השם הפוקוס נזרק, ו-Enter נוסף לא פתח את השולחן.
  for (final saveWithButton in [false, true]) {
    testWidgets(
      'Enter אחרי שמירת השם פותח את השולחן (issue #2728), '
      'שמירה ב${saveWithButton ? 'כפתור' : '-Enter'}',
      (tester) async {
        final active = Workspace(name: 'שולחן א', tabs: const []);
        final renamed = Workspace(name: 'שולחן ב', tabs: const []);
        final workspaceBloc = _TestWorkspaceBloc(
          WorkspaceState(
            workspaces: [active, renamed],
            isLoading: false,
            activeWorkspaceId: active.id,
          ),
        );
        final tabsBloc = _TestTabsBloc(TabsState.initial());
        final navigationBloc = _TestNavigationBloc(
          const NavigationState(currentScreen: Screen.reading),
        );

        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          await workspaceBloc.close();
          await tabsBloc.close();
          await navigationBloc.close();
        });

        tester.view.physicalSize = const Size(1200, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MultiBlocProvider(
            providers: [
              BlocProvider<WorkspaceBloc>.value(value: workspaceBloc),
              BlocProvider<TabsBloc>.value(value: tabsBloc),
              BlocProvider<NavigationBloc>.value(value: navigationBloc),
            ],
            child: const MaterialApp(
              locale: Locale('he', 'IL'),
              localizationsDelegates: [
                GlobalCupertinoLocalizations.delegate,
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
              ],
              supportedLocales: [Locale('he', 'IL')],
              home: Scaffold(body: WorkspacesView()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.descendant(
            of: find.ancestor(
              of: find.text('שולחן ב'),
              matching: find.byType(CompactListRow),
            ),
            matching: find.byIcon(FluentIcons.edit_24_regular),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(_renameField, 'שולחן לימוד');
        if (saveWithButton) {
          await tester.tap(find.byTooltip('שמור'));
        } else {
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.testTextInput.receiveAction(TextInputAction.done);
        }
        await tester.pumpAndSettle();

        expect(_renameField, findsNothing);
        expect(
          workspaceBloc.addedEvents.whereType<RenameWorkspace>().single.newName,
          'שולחן לימוד',
        );
        expect(
          workspaceBloc.addedEvents.whereType<SwitchToWorkspace>(),
          isEmpty,
          reason: 'שמירת השם לבדה אינה פותחת את השולחן',
        );
        // הבלוק מפרסם את השם החדש לפני ה-Enter השני.
        workspaceBloc.emit(
          workspaceBloc.state.copyWith(
            workspaces: [
              active,
              renamed.copyWith(name: 'שולחן לימוד'),
            ],
          ),
        );
        await tester.pumpAndSettle();

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        final switches = workspaceBloc.addedEvents
            .whereType<SwitchToWorkspace>()
            .toList();
        expect(switches, hasLength(1));
        expect(switches.single.targetWorkspaceId, renamed.id);
      },
    );
  }

  // issue #7248 — בבורר לא היה פוקוס בשדה החיפוש, והחיצים ו-Enter לא פעלו.
  group('מקלדת בבורר (#7248)', () {
    // האיפוס חייב לקרות בתוך הטסט, לפני בדיקת השמירה של flutter_test.
    void desktopTest(
      String name,
      Future<void> Function(WidgetTester tester) body,
    ) {
      testWidgets(name, (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        try {
          await body(tester);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });
    }

    desktopTest('שדה החיפוש מקבל פוקוס בפתיחה, וההקלדה נכנסת אליו ישר', (
      tester,
    ) async {
      await _pumpSwitcherAt(tester, const Size(1200, 1600), [
        'שולחן א',
        'שולחן ב',
      ]);
      expect(searchFocus(tester).hasFocus, isTrue);

      await tester.enterText(find.byType(OtzariaSearchField), 'ב');
      await tester.pumpAndSettle();
      expect(find.text('שולחן א'), findsNothing);
      expect(find.text('שולחן ב'), findsOneWidget);
    });

    desktopTest('Enter בשדה החיפוש פותח את השולחן הראשון שנמצא', (
      tester,
    ) async {
      final bloc = await _pumpSwitcherAt(tester, const Size(1200, 1600), [
        'שולחן א',
        'שולחן ב',
        'שולחן ג',
      ]);
      await tester.enterText(find.byType(OtzariaSearchField), 'ג');
      await tester.pumpAndSettle();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      final switches = bloc.addedEvents.whereType<SwitchToWorkspace>().toList();
      expect(switches, hasLength(1));
      expect(
        switches.single.targetWorkspaceId,
        bloc.state.workspaces[2].id,
      );
    });

    desktopTest('Enter בלי התאמות משאיר את הפוקוס בחיפוש', (tester) async {
      final bloc = await _pumpSwitcherAt(tester, const Size(1200, 1600), [
        'שולחן א',
        'שולחן ב',
      ]);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(bloc.addedEvents.whereType<SwitchToWorkspace>(), isEmpty);
      expect(searchFocus(tester).hasPrimaryFocus, isTrue);

      await tester.enterText(find.byType(OtzariaSearchField), 'לא קיים');
      await tester.pumpAndSettle();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(bloc.addedEvents.whereType<SwitchToWorkspace>(), isEmpty);
      expect(searchFocus(tester).hasPrimaryFocus, isTrue);
    });

    desktopTest('חץ למטה חוזר לשורה הראשונה גם אחרי גלילה', (tester) async {
      final bloc = await _pumpSwitcherAt(tester, const Size(1366, 768), [
        for (var i = 0; i < 60; i++) 'שולחן $i',
      ]);
      await tester.drag(find.text('שולחן 5'), const Offset(0, -900));
      await tester.pumpAndSettle();
      expect(find.text('שולחן 0'), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(find.text('שולחן 0'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      final switches = bloc.addedEvents.whereType<SwitchToWorkspace>();
      expect(switches.single.targetWorkspaceId, bloc.state.workspaces.first.id);
    });

    desktopTest('חצים מסמנים שורה כשהפוקוס בחיפוש, ו-Enter פותח אותה', (
      tester,
    ) async {
      final bloc = await _pumpSwitcherAt(tester, const Size(1200, 1600), [
        'שולחן א',
        'שולחן ב',
        'שולחן ג',
      ]);
      await tester.enterText(find.byType(OtzariaSearchField), 'שולחן');
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(searchFocus(tester).hasFocus, isTrue);
      expect(
        tester
            .widgetList<CompactListRow>(find.byType(CompactListRow))
            .map((row) => row.isMarked),
        [false, true, false],
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      final switches = bloc.addedEvents.whereType<SwitchToWorkspace>().toList();
      expect(switches, hasLength(1));
      expect(switches.single.targetWorkspaceId, bloc.state.workspaces[1].id);
    });
  });

  testWidgets('בחלון 1366x768 שנים עשר שולחנות נראים בלי גלילה (#3627)', (
    tester,
  ) async {
    await _pumpSwitcherAt(tester, const Size(1366, 768), [
      for (var i = 0; i < 12; i++) 'שולחן $i',
    ]);
    expect(find.byType(CompactListRow).hitTestable(), findsNWidgets(12));
  });

  group('חיפוש בבורר (#2841)', () {
    const names = [
      'לימוד יומי',
      'הִלְכוֹת שבת',
      'פרשת השבוע',
      'דף יומי',
      'הלכות ברכות',
      'מוסר',
      'שיעור ערב',
    ];

    testWidgets('שדה החיפוש מוצג תמיד, גם בשולחן אחד (#2841)', (tester) async {
      await _pumpSwitcherAt(
        tester,
        const Size(1366, 768),
        names.take(1).toList(),
      );
      expect(find.byType(OtzariaSearchField), findsOneWidget);
    });

    testWidgets('סינון לפי שם בלי ניקוד, ו"שולחן עבודה חדש" נשאר', (
      tester,
    ) async {
      await _pumpSwitcherAt(tester, const Size(1366, 768), names);
      expect(find.byType(OtzariaSearchField), findsOneWidget);
      await tester.enterText(find.byType(EditableText), 'הלכות');
      await tester.pumpAndSettle();
      expect(find.text('הִלְכוֹת שבת'), findsOneWidget);
      expect(find.text('הלכות ברכות'), findsOneWidget);
      expect(find.text('מוסר'), findsNothing);
      expect(find.text('שולחן עבודה חדש'), findsOneWidget);

      await tester.enterText(find.byType(EditableText), 'גמרא');
      await tester.pumpAndSettle();
      expect(find.text('לא נמצאו שולחנות עבודה'), findsOneWidget);
      expect(find.text('שולחן עבודה חדש'), findsOneWidget);
    });
  });

  // R7-1, #2841: "לבדוק גם שינוי שם בזמן סינון".
  testWidgets('שינוי שם בזמן סינון נשאר עם השולחן שלו כשהסינון משתנה', (
    tester,
  ) async {
    final bloc = await _pumpSwitcherAt(tester, const Size(1366, 768), [
      'גמרא',
      'שבת',
      'שבועות',
      'משנה',
      'הלכה',
      'מוסר',
      'תפילה',
    ]);
    final shabbat = bloc.state.workspaces[1];
    final search = find.descendant(
      of: find.byType(OtzariaSearchField),
      matching: find.byType(EditableText),
    );
    final renameField = find.descendant(
      of: find.byType(CompactRowEditor),
      matching: find.byType(EditableText),
    );

    await tester.enterText(search, 'שב');
    await tester.pumpAndSettle();
    expect(find.text('גמרא'), findsNothing);
    await tester.tap(
      find.descendant(
        of: find.ancestor(
          of: find.text('שבת'),
          matching: find.byType(CompactListRow),
        ),
        matching: find.byIcon(FluentIcons.edit_24_regular),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(renameField, 'שבת קודש');
    await tester.pumpAndSettle();

    // ניקוי החיפוש: הרשימה המלאה חוזרת, ו"גמרא" שוב באינדקס 0.
    await tester.enterText(search, '');
    await tester.pumpAndSettle();
    expect(renameField, findsOneWidget, reason: 'העריכה אבדה');

    await tester.showKeyboard(renameField);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    final renames = bloc.addedEvents.whereType<RenameWorkspace>().toList();
    expect(renames, hasLength(1));
    expect(
      renames.single.workspaceId,
      shabbat.id,
      reason: 'השם החדש הלך לשולחן אחר',
    );
    expect(renames.single.newName, 'שבת קודש');
  });

  group('שורת שולחן העבודה', () {
    Future<_TestWorkspaceBloc> pumpDialog(
      WidgetTester tester,
      Workspace active,
      Workspace other, {
      WorkspaceDeleteSummary summary = const WorkspaceDeleteSummary(),
    }) async {
      final workspaceBloc = _TestWorkspaceBloc(
        WorkspaceState(
          workspaces: [active, other],
          isLoading: false,
          activeWorkspaceId: active.id,
        ),
        deletionSummary: summary,
      );
      final tabsBloc = _TestTabsBloc(TabsState.initial());
      final navigationBloc = _TestNavigationBloc(
        const NavigationState(currentScreen: Screen.reading),
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await workspaceBloc.close();
        await tabsBloc.close();
        await navigationBloc.close();
      });
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<WorkspaceBloc>.value(value: workspaceBloc),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
            BlocProvider<NavigationBloc>.value(value: navigationBloc),
          ],
          child: const MaterialApp(
            locale: Locale('he', 'IL'),
            home: Scaffold(body: WorkspacesView()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return workspaceBloc;
    }

    Finder card(String name) => find.ancestor(
      of: find.text(name),
      matching: find.byType(CompactListRow),
    );

    IconButton deleteIn(WidgetTester tester, String name) =>
        tester.widget<IconButton>(
          find.ancestor(
            of: find.descendant(
              of: card(name),
              matching: find.byIcon(FluentIcons.delete_24_regular),
            ),
            matching: find.byType(IconButton),
          ),
        );

    testWidgets('פח בשורה: מושבת בשולחן הפעיל, עם הסבר', (
      tester,
    ) async {
      await pumpDialog(
        tester,
        Workspace(name: 'פעיל', tabs: const []),
        Workspace(name: 'אחר', tabs: const []),
      );
      expect(deleteIn(tester, 'פעיל').onPressed, isNull);
      expect(deleteIn(tester, 'אחר').onPressed, isNotNull);
      expect(
        deleteIn(tester, 'פעיל').tooltip,
        'לא ניתן למחוק שולחן עבודה פעיל',
      );
      expect(deleteIn(tester, 'אחר').tooltip, 'מחק שולחן עבודה');
      await tester.tap(
        find.descendant(
          of: card('אחר'),
          matching: find.byIcon(FluentIcons.delete_24_regular),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('למחוק את שולחן העבודה?'), findsOneWidget);
      expect(find.byType(Dialog), findsNothing);
    });

    testWidgets('אישור המחיקה מציג מה יועבר ומה יימחק ושולח את בקשת המחיקה', (
      tester,
    ) async {
      final active = Workspace(name: 'פעיל', tabs: const []);
      final other = Workspace(name: 'אחר', tabs: const []);
      final bloc = await pumpDialog(
        tester,
        active,
        other,
        summary: const WorkspaceDeleteSummary(
          bookmarks: 3,
          groups: 1,
          history: 5,
        ),
      );
      await tester.tap(
        find.descendant(
          of: card('אחר'),
          matching: find.byIcon(FluentIcons.delete_24_regular),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('3 סימניות וסימנייה מרוכזת אחת'),
        findsOneWidget,
      );
      expect(find.textContaining('יועברו לשולחן הפעיל'), findsOneWidget);
      expect(
        find.textContaining('היסטוריית הקריאה שלו (5) תימחק'),
        findsOneWidget,
      );

      await tester.tap(find.text('מחק'));
      await tester.pumpAndSettle();
      final removal = bloc.addedEvents.whereType<RemoveWorkspace>().single;
      expect(
        (removal.workspaceId, removal.targetWorkspaceId),
        (other.id, active.id),
      );
    });

    testWidgets('ביטול המחיקה לא נוגע בנתונים', (tester) async {
      final active = Workspace(name: 'פעיל', tabs: const []);
      final other = Workspace(name: 'אחר', tabs: const []);
      final bloc = await pumpDialog(
        tester,
        active,
        other,
        summary: const WorkspaceDeleteSummary(bookmarks: 1),
      );
      await tester.tap(
        find.descendant(
          of: card('אחר'),
          matching: find.byIcon(FluentIcons.delete_24_regular),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('סימנייה אחת תועבר לשולחן הפעיל'),
        findsOneWidget,
      );
      await tester.tap(find.text('ביטול'));
      await tester.pumpAndSettle();
      expect(bloc.addedEvents.whereType<RemoveWorkspace>(), isEmpty);
    });

    testWidgets('השולחן הפעיל, ורק הוא, מודגש כשורה נבחרת', (tester) async {
      await pumpDialog(
        tester,
        Workspace(name: 'פעיל', tabs: const []),
        Workspace(name: 'אחר', tabs: const []),
      );
      final cs = Theme.of(tester.element(card('פעיל'))).colorScheme;
      Color? background(String name) => tester
          .widget<Material>(
            find
                .ancestor(of: find.text(name), matching: find.byType(Material))
                .first,
          )
          .color;
      expect(tester.widget<CompactListRow>(card('פעיל')).isSelected, isTrue);
      expect(background('פעיל'), AppSurfaces.selectedRow(cs));
      expect(background('אחר'), Colors.transparent);
    });

    testWidgets('"שולחן עבודה חדש" מוסיף שולחן ופותח מיד את עריכת השם', (
      tester,
    ) async {
      final active = Workspace(name: 'פעיל', tabs: const []);
      final other = Workspace(name: 'אחר', tabs: const []);
      final bloc = await pumpDialog(tester, active, other);
      await tester.tap(find.text('שולחן עבודה חדש'));
      await tester.pumpAndSettle();
      final added = bloc.addedEvents.whereType<AddWorkspace>().single;
      expect(_renameField, findsNothing);

      final created = Workspace(name: added.name, tabs: const []);
      bloc.emit(bloc.state.copyWith(workspaces: [active, other, created]));
      await tester.pumpAndSettle();
      await tester.enterText(_renameField, 'סוגיות');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      final rename = bloc.addedEvents.whereType<RenameWorkspace>().single;
      expect((rename.workspaceId, rename.newName), (created.id, 'סוגיות'));
    });
  });

  group('תצוגת הכרטיסיות של שולחן העבודה הפעיל', () {
    testWidgets(
      'שולחן חדש ופעיל מציג את הכרטיסיות הפתוחות בו לפני שעוזבים אותו '
      '(issue #1984)',
      (tester) async {
        final other = Workspace(name: 'שולחן ישן', tabs: [_PreviewTab('ישן')]);
        // השמירה של השולחן הפעיל ריקה: הכרטיסיות נשמרות אליו רק ביציאה.
        final fresh = Workspace(name: 'שולחן חדש', tabs: const []);
        final workspaceBloc = _TestWorkspaceBloc(
          WorkspaceState(
            workspaces: [other, fresh],
            isLoading: false,
            activeWorkspaceId: fresh.id,
          ),
        );
        final tabsBloc = _TestTabsBloc(
          TabsState(
            tabs: [_PreviewTab('ברכות'), _PreviewTab('שבת')],
            currentTabIndex: 0,
          ),
        );
        final navigationBloc = _TestNavigationBloc(
          const NavigationState(currentScreen: Screen.reading),
        );

        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          await workspaceBloc.close();
          await tabsBloc.close();
          await navigationBloc.close();
        });

        tester.view.physicalSize = const Size(1200, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MultiBlocProvider(
            providers: [
              BlocProvider<WorkspaceBloc>.value(value: workspaceBloc),
              BlocProvider<TabsBloc>.value(value: tabsBloc),
              BlocProvider<NavigationBloc>.value(value: navigationBloc),
            ],
            child: const MaterialApp(
              locale: Locale('he', 'IL'),
              home: Scaffold(body: WorkspacesView()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        Iterable<String> previewTitles(String workspaceName) => tester
            .widget<CompactListRow>(
              find.ancestor(
                of: find.text(workspaceName),
                matching: find.byType(CompactListRow),
              ),
            )
            .subtitleTooltip!
            .split('\n');

        expect(previewTitles('שולחן חדש'), ['ברכות', 'שבת']);
        expect(previewTitles('שולחן ישן'), ['ישן']);
        expect(find.text('2 כרטיסיות: ברכות, שבת'), findsOneWidget);

        // כרטיסייה שנפתחת כשהחלונית פתוחה מתווספת מיד.
        tabsBloc.emit(
          TabsState(
            tabs: [
              _PreviewTab('ברכות'),
              _PreviewTab('שבת'),
              _PreviewTab('עירובין'),
            ],
            currentTabIndex: 0,
          ),
        );
        await tester.pumpAndSettle();
        expect(previewTitles('שולחן חדש'), ['ברכות', 'שבת', 'עירובין']);
      },
    );
  });

  group('סידור שולחנות בגרירה (#8467)', () {
    final handle = find.byIcon(FluentIcons.re_order_dots_vertical_24_regular);

    Finder row(String name) => find.descendant(
      of: find.byType(CompactListRow),
      matching: find.text(name),
    );

    Finder rowOf(String name) =>
        find.ancestor(of: row(name), matching: find.byType(CompactListRow));

    // הידית יושבת לפני השורה, ולכן היא אחות של השורה ולא צאצא שלה.
    Finder handleOf(String name) => find.descendant(
      of: find
          .ancestor(of: rowOf(name), matching: find.byType(ReorderHandleRow))
          .first,
      matching: handle,
    );

    Rect listRect(WidgetTester tester) => tester.getRect(
      find
          .descendant(
            of: find.byType(WorkspacesView),
            matching: find.byType(Scrollable),
          )
          .last,
    );

    List<(String, String, bool)> movesOf(_TestWorkspaceBloc bloc) => [
      for (final m in bloc.addedEvents.whereType<ReorderWorkspaces>())
        (m.workspaceId, m.targetWorkspaceId, m.insertAfter),
    ];

    /// לוחצים על [start], זזים [early] אחרי [moveAfter], ואחר כך אל [to].
    Future<void> dragFrom(
      WidgetTester tester,
      Offset start,
      String to, {
      PointerDeviceKind kind = PointerDeviceKind.mouse,
      Duration moveAfter = const Duration(milliseconds: 60),
      Offset early = const Offset(0, 4),
    }) async {
      final gesture = await tester.startGesture(start, kind: kind);
      await tester.pump(moveAfter);
      await gesture.moveBy(early);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      await gesture.moveTo(tester.getCenter(row(to)));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
    }

    Future<void> dragRow(WidgetTester tester, String from, String to) =>
        dragFrom(tester, tester.getCenter(handleOf(from)), to);

    testWidgets('גרירת שולחן מהידית אל שורה אחרת שולחת ReorderWorkspaces', (
      tester,
    ) async {
      final bloc = await _pumpSwitcherAt(tester, const Size(1200, 1600), [
        'אלף',
        'בית',
        'גימל',
      ]);
      final ids = [for (final w in bloc.state.workspaces) w.id];

      await dragRow(tester, 'גימל', 'אלף');
      await dragRow(tester, 'אלף', 'בית');

      expect(movesOf(bloc), [(ids[2], ids[0], false), (ids[0], ids[1], true)]);
      // אין שארית של הגרירה על המסך.
      for (final name in ['אלף', 'בית', 'גימל']) {
        expect(find.text(name), findsOneWidget, reason: name);
      }
      // גרירה ללא יעד אינה מזיזה.
      await dragRow(tester, 'בית', 'בית');
      expect(movesOf(bloc), hasLength(2));
    });

    testWidgets(
      'השולחן הנגרר מתחלף במופע חדש (שמירת כרטיסיות): הקו נשאר, ושחרור על עצמו לא שולח',
      (tester) async {
        final bloc = await _pumpSwitcherAt(tester, const Size(1200, 1600), [
          'אלף',
          'בית',
          'גימל',
        ]);
        bool markedOn(String name) => find
            .ancestor(
              of: rowOf(name),
              matching: find.byWidgetPredicate(
                (w) =>
                    w is DecoratedBox &&
                    w.decoration is BoxDecoration &&
                    (w.decoration as BoxDecoration).border != null,
              ),
            )
            .evaluate()
            .isNotEmpty;

        final gesture = await tester.startGesture(
          tester.getCenter(handleOf('גימל')),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump(const Duration(milliseconds: 60));
        await gesture.moveBy(const Offset(0, 4));
        await tester.pump();
        await gesture.moveTo(tester.getCenter(row('אלף')));
        await tester.pump();
        expect(markedOn('אלף'), isTrue);

        // שמירה אוטומטית של הכרטיסיות יוצרת מופע חדש של אותו שולחן.
        final current = bloc.state;
        // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
        bloc.emit(
          current.copyWith(
            workspaces: [
              for (final w in current.workspaces)
                w.name == 'גימל' ? w.copyWith(tabs: [_PreviewTab('חדש')]) : w,
            ],
          ),
        );
        await tester.pump();
        expect(markedOn('אלף'), isTrue);

        await gesture.moveTo(tester.getCenter(row('גימל')));
        await tester.pump();
        expect(markedOn('גימל'), isFalse);
        await gesture.up();
        await tester.pumpAndSettle();
        expect(movesOf(bloc), isEmpty);
      },
    );

    for (final (docked, kind) in [
      (false, PointerDeviceKind.mouse),
      (true, PointerDeviceKind.mouse),
      (false, PointerDeviceKind.touch),
    ]) {
      testWidgets(
        '60 שולחנות, ${docked ? 'עמודה נעוצה' : 'חלונית צפה'}, ${kind.name}: גרירה ליד הקצה גוללת ומשחררת על השורה שמתחת לסמן',
        (tester) async {
          final names = [for (var i = 0; i < 60; i++) 'שולחן $i'];
          final bloc = await _pumpSwitcherAt(
            tester,
            const Size(1200, 700),
            names,
            docked: docked,
          );
          final list = listRect(tester);
          final first = tester.getTopLeft(row('שולחן 5')).dy;
          final gesture = await tester.startGesture(
            tester.getCenter(handleOf('שולחן 0')),
            kind: kind,
          );
          await tester.pump(const Duration(milliseconds: 60));
          // במגע הגרירה מתחילה אחרי סף התזוזה של מגע (18).
          await gesture.moveBy(
            Offset(0, kind == PointerDeviceKind.touch ? 20 : 4),
          );
          await tester.pump();
          final y = list.bottom - 6;
          await gesture.moveTo(Offset(list.center.dx, y));
          for (var i = 0; i < 30; i++) {
            await tester.pump(const Duration(milliseconds: 16));
          }
          await gesture.moveTo(list.center);
          await tester.pump();
          await tester.pump();
          expect(
            row('שולחן 5').evaluate().isEmpty ||
                tester.getTopLeft(row('שולחן 5')).dy < first,
            isTrue,
            reason: 'לא נגלל',
          );
          final target = names.firstWhere((name) {
            final f = row(name);
            if (f.evaluate().isEmpty) return false;
            final r = tester.getRect(rowOf(name));
            return r.top <= list.center.dy && r.bottom > list.center.dy;
          });
          await gesture.up();
          await tester.pumpAndSettle();
          expect(movesOf(bloc), [
            (
              bloc.state.workspaces.first.id,
              bloc.state.workspaces[names.indexOf(target)].id,
              true,
            ),
          ]);
          expect(names.indexOf(target), greaterThan(5));
        },
      );
    }

    testWidgets('גרירה זרה (כרטיסייה) על שורה אינה מתקבלת ואינה זורקת', (
      tester,
    ) async {
      var canceled = false;
      final bloc = await _pumpSwitcherAt(
        tester,
        const Size(1200, 1600),
        ['אלף', 'בית'],
        above: Draggable<OpenedTab>(
          data: _PreviewTab('כרטיסייה'),
          feedback: const SizedBox(width: 20, height: 20),
          onDraggableCanceled: (_, _) => canceled = true,
          child: const SizedBox(width: 200, height: 40, child: Text('גרור')),
        ),
      );
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('גרור')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await gesture.moveTo(tester.getCenter(row('בית')));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      // הכרטיסייה מקבלת את "שוחררה בחוץ" שלה, כמו לפני הגרירה של #8467.
      expect(canceled, isTrue);
      expect(bloc.addedEvents.whereType<ReorderWorkspaces>(), isEmpty);
    });

    testWidgets('השורה עצמה, מחוץ לידית, אינה נגררת בעכבר ולא במגע', (
      tester,
    ) async {
      final bloc = await _pumpSwitcherAt(tester, const Size(1200, 1600), [
        'אלף',
        'בית',
        'גימל',
      ]);

      await dragFrom(tester, tester.getCenter(row('גימל')), 'אלף');
      await dragFrom(
        tester,
        tester.getCenter(row('גימל')),
        'אלף',
        kind: PointerDeviceKind.touch,
        moveAfter: kLongPressTimeout + const Duration(milliseconds: 100),
        early: const Offset(0, -20),
      );
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();

      expect(find.byType(Draggable<OpenedTab>), findsNothing);
      expect(bloc.addedEvents.whereType<ReorderWorkspaces>(), isEmpty);
    });

    testWidgets('במגע לחיצה ארוכה על השורה פותחת את התפריט, כמו לפני #8467', (
      tester,
    ) async {
      final bloc = await _pumpSwitcherAt(tester, const Size(1200, 1600), [
        'אלף',
        'בית',
        'גימל',
      ]);

      await tester.longPressAt(
        tester.getCenter(row('בית')),
        kind: PointerDeviceKind.touch,
      );
      await tester.pumpAndSettle();

      expect(find.text('הזז למעלה'), findsOneWidget);
      expect(bloc.addedEvents.whereType<ReorderWorkspaces>(), isEmpty);
    });

    testWidgets('"הזז למעלה" / "הזז למטה" בתפריט השורה', (tester) async {
      final bloc = await _pumpSwitcherAt(tester, const Size(1200, 1600), [
        'אלף',
        'בית',
        'גימל',
      ]);
      final ids = [for (final w in bloc.state.workspaces) w.id];

      Future<void> menuOf(String name) async {
        await tester.tapAt(
          tester.getCenter(row(name)),
          buttons: kSecondaryButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
      }

      await menuOf('בית');
      await tester.tap(find.text('הזז למעלה').last);
      await tester.pumpAndSettle();
      await menuOf('בית');
      await tester.tap(find.text('הזז למטה').last);
      await tester.pumpAndSettle();

      expect(movesOf(bloc), [(ids[1], ids[0], false), (ids[1], ids[2], true)]);
    });

    testWidgets('בזמן חיפוש אין גרירה ואין "הזז"', (tester) async {
      final bloc = await _pumpSwitcherAt(tester, const Size(1200, 1600), [
        'אלף',
        'בית',
        'אלף בית',
      ]);
      await tester.enterText(find.byType(OtzariaSearchField), 'אלף');
      await tester.pumpAndSettle();

      final start = tester.getTopRight(rowOf('אלף בית')) + const Offset(-6, 20);
      await dragFrom(tester, start, 'אלף');
      await tester.tapAt(
        tester.getCenter(row('אלף בית')),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();

      expect(find.text('הזז למעלה'), findsNothing);
      expect(bloc.addedEvents.whereType<ReorderWorkspaces>(), isEmpty);
    });

    group('ידית גרירה (שש נקודות)', () {
      testWidgets(
        'ידית בכל שורה, ברווח של 19 מתחת לקו של החלונית הצפה, והשורה '
        'מתחילה אחריו',
        (
          tester,
        ) async {
          await _pumpSwitcherAt(tester, const Size(1200, 1600), ['בית']);
          expect(handle, findsNothing);
          final alone = tester.getRect(rowOf('בית'));
          final titleAlone = tester.getRect(row('בית'));
          // שולחן אחד: אין מה לסדר, והשורה כמו ב-dev, 8 מהקצה.
          expect(listRect(tester).right - alone.right, AppTokens.spaceSM);

          await _pumpSwitcherAt(
            tester,
            const Size(1200, 1600),
            ['בית', 'אלף', 'גימל'],
            docked: false,
          );
          expect(handle, findsNWidgets(3));
          final list = listRect(tester);
          // RTL: קו החלונית (1) ופיקסל ריק, תיבת הנקודות (16), פיקסל ריק,
          // ואז הרקע של השורה.
          final handleRect = tester.getRect(handleOf('בית'));
          expect(list.right - handleRect.right, 2);
          expect(handleRect.width, AppTokens.iconSM);
          final rowRect = tester.getRect(rowOf('בית'));
          expect(list.right - rowRect.right, 19);
          expect(handleRect.left - rowRect.right, 1);
          expect(rowRect.left - list.left, AppTokens.spaceSM);
          // השם זז יחד עם השורה, באותו מרחק מהקצה שלה.
          expect(
            rowRect.right - tester.getRect(row('בית')).right,
            alone.right - titleAlone.right,
          );
          expect(
            find.ancestor(
              of: handleOf('בית'),
              matching: find.byWidgetPredicate(
                (w) => w is MouseRegion && w.cursor == SystemMouseCursors.grab,
              ),
            ),
            findsOneWidget,
          );
        },
      );

      for (final (docked, language, line) in [
        (true, SettingsLanguage.hebrew, false),
        (true, SettingsLanguage.english, true),
        (null, null, false),
      ]) {
        testWidgets(
          'הריווח לפי הקו של החלונית: נעוצה=$docked שפה=${language?.code}: '
          '${line ? 19 : 18}',
          (tester) async {
            await _pumpSwitcherAt(
              tester,
              const Size(1200, 1600),
              ['בית', 'אלף', 'גימל'],
              docked: docked,
              language: language,
            );
            final list = listRect(tester);
            final handleRect = tester.getRect(handleOf('בית'));
            final rowRect = tester.getRect(rowOf('בית'));
            // בעמודה נעוצה בעברית הקו בצד השמאלי, והקו מימין שייך לסרגל
            // הניווט, מחוץ לרשימה. באנגלית הקו של העמודה מימין, מעל הרשימה.
            expect(list.right - handleRect.right, line ? 2 : 1);
            expect(list.right - rowRect.right, line ? 19 : 18);
            expect(handleRect.left - rowRect.right, 1);
          },
        );
      }

      testWidgets(
        'הנקודות בצבע outline על רקע הלוח, ומתחזקות בריחוף; גם בפעיל',
        (
          tester,
        ) async {
          await _pumpSwitcherAt(tester, const Size(1200, 1600), [
            'אלף',
            'בית',
          ]);
          final cs = Theme.of(tester.element(handle.first)).colorScheme;
          Color? colorOf(String name) =>
              tester.widget<Icon>(handleOf(name)).color;

          // הנקודות על הרקע של הלוח ולא על הרקע של השורה, גם בשולחן הפעיל.
          expect(colorOf('בית'), cs.outline);
          expect(colorOf('אלף'), cs.outline); // השולחן הפעיל

          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          addTearDown(mouse.removePointer);
          await mouse.addPointer(location: tester.getCenter(handleOf('בית')));
          await tester.pump();
          expect(colorOf('בית'), cs.onSurfaceVariant);
          // מעל הידית השורה נשארת בריחוף (הפעולות שלה מוצגות).
          expect(
            find.descendant(
              of: rowOf('בית'),
              matching: find.byIcon(FluentIcons.delete_24_regular),
            ),
            findsOneWidget,
          );

          await mouse.moveTo(tester.getCenter(handleOf('אלף')));
          await tester.pump();
          expect(colorOf('אלף'), cs.onSurfaceVariant);
          expect(colorOf('בית'), cs.outline);
        },
      );

      testWidgets('שורת עריכת השם מתחילה איפה שהרקע של השורות מתחיל', (
        tester,
      ) async {
        await _pumpSwitcherAt(tester, const Size(1200, 1600), [
          'אלף',
          'בית',
          'גימל',
        ]);
        final rowRect = tester.getRect(rowOf('בית'));
        // לפני העריכה: גם לשדה העריכה יש Scrollable.
        final list = listRect(tester);
        await tester.tap(
          find.descendant(
            of: rowOf('בית'),
            matching: find.byIcon(FluentIcons.edit_24_regular),
          ),
        );
        await tester.pumpAndSettle();
        final editor = tester.getRect(find.byType(CompactRowEditor));
        expect(editor.right, rowRect.right);
        expect(list.right - editor.right, 18);
      });

      testWidgets('"שולחן עבודה חדש" בקו אחד עם האייקונים של השולחנות', (
        tester,
      ) async {
        double rowIconRight(String name) => tester
            .getRect(
              find
                  .descendant(of: rowOf(name), matching: find.byType(Icon))
                  .first,
            )
            .right;
        double addIconRight() => tester
            .getRect(
              find.descendant(
                of: find.byType(CompactListFooter),
                matching: find.byIcon(FluentIcons.add_24_regular),
              ),
            )
            .right;

        await _pumpSwitcherAt(tester, const Size(1200, 1600), ['בית']);
        expect(addIconRight(), rowIconRight('בית'));

        await _pumpSwitcherAt(tester, const Size(1200, 1600), [
          'בית',
          'אלף',
          'גימל',
        ]);
        expect(addIconRight(), rowIconRight('בית'));
        // הקו שמעל הכפתור נשאר לכל הרוחב.
        expect(
          tester.getRect(find.byType(CompactListFooter)).right,
          listRect(tester).right,
        );
      });

      testWidgets('אין ידית בזמן חיפוש, והיא חוזרת כשהחיפוש מתנקה', (
        tester,
      ) async {
        await _pumpSwitcherAt(tester, const Size(1200, 1600), [
          'אלף',
          'בית',
          'אלף בית',
        ]);
        await tester.enterText(find.byType(OtzariaSearchField), 'אלף');
        await tester.pumpAndSettle();
        expect(handle, findsNothing);

        await tester.enterText(find.byType(OtzariaSearchField), '');
        await tester.pumpAndSettle();
        expect(handle, findsNWidgets(3));
      });

      testWidgets('שולחן עבודה אחד: אין ידית', (tester) async {
        await _pumpSwitcherAt(tester, const Size(1200, 1600), ['אלף']);
        expect(handle, findsNothing);
      });

      for (final ms in [0, 20, 60]) {
        testWidgets('עכבר: לחיצה ותזוזה אחרי $ms ms גוררת מהידית', (
          tester,
        ) async {
          final bloc = await _pumpSwitcherAt(tester, const Size(1200, 1600), [
            'אלף',
            'בית',
            'גימל',
          ]);
          final ids = [for (final w in bloc.state.workspaces) w.id];

          await dragFrom(
            tester,
            tester.getCenter(handleOf('גימל')),
            'אלף',
            moveAfter: Duration(milliseconds: ms),
          );

          expect(movesOf(bloc), [(ids[2], ids[0], false)]);
        });
      }

      testWidgets('הגרירה מתחילה רק אחרי 50 ms של החזקה', (tester) async {
        await _pumpSwitcherAt(tester, const Size(1200, 1600), [
          'אלף',
          'בית',
        ]);
        final gesture = await tester.startGesture(
          tester.getCenter(handleOf('בית')),
          kind: PointerDeviceKind.mouse,
        );
        await gesture.moveBy(const Offset(0, -10));
        await tester.pump(const Duration(milliseconds: 40));
        expect(find.text('בית'), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 20));
        // תמונת הגרירה עם השם מופיעה עכשיו, עם התזוזה שכבר הייתה.
        expect(find.text('בית'), findsNWidgets(2));
        await gesture.up();
        await tester.pumpAndSettle();
      });

      testWidgets('במגע: החזקה קצרה על הידית ואז תזוזה גוררת', (tester) async {
        final bloc = await _pumpSwitcherAt(tester, const Size(1200, 1600), [
          'אלף',
          'בית',
          'גימל',
        ]);
        final ids = [for (final w in bloc.state.workspaces) w.id];

        await dragFrom(
          tester,
          tester.getCenter(handleOf('אלף')),
          'גימל',
          kind: PointerDeviceKind.touch,
          early: const Offset(0, 20),
        );

        expect(find.text('הזז למעלה'), findsNothing);
        expect(movesOf(bloc), [(ids[0], ids[2], true)]);
      });

      testWidgets('לחיצה על הידית בלי תזוזה פותחת את השולחן, בעכבר ובמגע', (
        tester,
      ) async {
        final bloc = await _pumpSwitcherAt(tester, const Size(1200, 1600), [
          'אלף',
          'בית',
          'גימל',
        ]);
        final ids = [for (final w in bloc.state.workspaces) w.id];

        await tester.tapAt(
          tester.getCenter(handleOf('בית')),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        final switches = bloc.addedEvents.whereType<SwitchToWorkspace>();
        expect([for (final s in switches) s.targetWorkspaceId], [ids[1]]);
        switches.single.onCompleted?.call(null);

        await tester.tapAt(
          tester.getCenter(handleOf('גימל')),
          kind: PointerDeviceKind.touch,
        );
        await tester.pumpAndSettle();
        expect(
          [
            for (final s in bloc.addedEvents.whereType<SwitchToWorkspace>())
              s.targetWorkspaceId,
          ],
          [ids[1], ids[2]],
        );
        expect(bloc.addedEvents.whereType<ReorderWorkspaces>(), isEmpty);
      });

      testWidgets('לחיצה ימנית על הידית פותחת את תפריט השורה', (tester) async {
        await _pumpSwitcherAt(tester, const Size(1200, 1600), ['אלף', 'בית']);
        await tester.tapAt(
          tester.getCenter(handleOf('בית')),
          buttons: kSecondaryButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        expect(find.text('הזז למעלה'), findsOneWidget);
      });

      testWidgets(
        'ברווח שבקצה הרשימה: ריחוף, לחיצה ולחיצה ימנית מגיעים לשורה',
        (
          tester,
        ) async {
          final bloc = await _pumpSwitcherAt(tester, const Size(1200, 1600), [
            'אלף',
            'בית',
            'גימל',
          ]);
          final ids = [for (final w in bloc.state.workspaces) w.id];
          final cs = Theme.of(tester.element(handle.first)).colorScheme;
          Offset edgeOf(String name) => Offset(
            listRect(tester).right - 1,
            tester.getCenter(row(name)).dy,
          );

          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          addTearDown(mouse.removePointer);
          await mouse.addPointer(location: edgeOf('בית'));
          await tester.pump();
          expect(
            tester.widget<Icon>(handleOf('בית')).color,
            cs.onSurfaceVariant,
          );
          expect(
            find.descendant(
              of: rowOf('בית'),
              matching: find.byIcon(FluentIcons.delete_24_regular),
            ),
            findsOneWidget,
          );
          await mouse.moveTo(Offset.zero);
          await tester.pump();

          await tester.tapAt(edgeOf('בית'), kind: PointerDeviceKind.mouse);
          await tester.pumpAndSettle();
          expect(
            [
              for (final s in bloc.addedEvents.whereType<SwitchToWorkspace>())
                s.targetWorkspaceId,
            ],
            [ids[1]],
          );

          await tester.tapAt(
            edgeOf('גימל'),
            buttons: kSecondaryButton,
            kind: PointerDeviceKind.mouse,
          );
          await tester.pumpAndSettle();
          expect(find.text('הזז למעלה'), findsOneWidget);
        },
      );

      testWidgets(
        'רשימה ארוכה: פס הגלילה מחוץ לרשימה, צמוד לרווח, וגרירה מהקצה עובדת',
        (tester) async {
          final bloc = await _pumpSwitcherAt(tester, const Size(500, 400), [
            for (var i = 1; i <= 30; i++) 'שולחן $i',
          ]);
          final ids = [for (final w in bloc.state.workspaces) w.id];
          final list = listRect(tester);
          // ב-dev המסילה בקצה ההתחלה (ימין ב-RTL), מחוץ לרשימה. הידית לא
          // נכנסת לשטח שלה, והמסילה לא מכסה את הנקודות.
          final track = tester.getRect(
            find.byKey(ScrollablePositionedListScrollbar.trackKey),
          );
          expect(track.left, greaterThanOrEqualTo(list.right));
          // הדיו של הנקודות: ‎6.7 פיקסלים במרכז האייקון של 16.
          final dots = tester.getCenter(handleOf('שולחן 1')).dx + 3.4;
          expect(dots, lessThanOrEqualTo(track.left));
          final result = HitTestResult();
          tester.binding.hitTestInView(
            result,
            Offset(track.center.dx, tester.getCenter(row('שולחן 3')).dy),
            tester.view.viewId,
          );
          expect(
            result.path.any(
              (e) => identical(
                e.target,
                tester.renderObject(handleOf('שולחן 3')),
              ),
            ),
            isFalse,
          );

          await dragFrom(
            tester,
            Offset(list.right - 1, tester.getCenter(row('שולחן 3')).dy),
            'שולחן 1',
          );
          expect(movesOf(bloc), [(ids[2], ids[0], false)]);
        },
      );

      testWidgets('במגע החלקה על השורה מחוץ לידית גוללת ואינה גוררת', (
        tester,
      ) async {
        final bloc = await _pumpSwitcherAt(tester, const Size(500, 400), [
          for (var i = 1; i <= 30; i++) 'שולחן $i',
        ]);
        final scrollable = find
            .descendant(
              of: find.byType(WorkspacesView),
              matching: find.byType(Scrollable),
            )
            .last;
        double offset() =>
            tester.state<ScrollableState>(scrollable).position.pixels;
        expect(offset(), 0);

        final gesture = await tester.startGesture(
          tester.getCenter(row('שולחן 3')),
          kind: PointerDeviceKind.touch,
        );
        for (var i = 0; i < 10; i++) {
          await gesture.moveBy(const Offset(0, -15));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await gesture.up();
        await tester.pumpAndSettle();

        expect(offset(), greaterThan(0));
        expect(bloc.addedEvents.whereType<ReorderWorkspaces>(), isEmpty);
      });
    });
  });
}

class _PreviewTab extends OpenedTab {
  _PreviewTab(super.title);

  @override
  OpenedTab clone() => this;

  @override
  Map<String, dynamic> toJson() => {'title': title};
}

class _TestWorkspaceBloc extends Cubit<WorkspaceState>
    implements WorkspaceBloc {
  _TestWorkspaceBloc(
    super.initialState, {
    this.deletionSummary = const WorkspaceDeleteSummary(),
  });

  final List<WorkspaceEvent> addedEvents = [];
  final WorkspaceDeleteSummary deletionSummary;

  @override
  void add(WorkspaceEvent event) => addedEvents.add(event);

  @override
  Future<WorkspaceDeleteSummary> summarizeDeletion(Workspace workspace) async =>
      deletionSummary;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestTabsBloc extends Cubit<TabsState> implements TabsBloc {
  _TestTabsBloc(super.initialState);

  @override
  void add(TabsEvent event) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestNavigationBloc extends Cubit<NavigationState>
    implements NavigationBloc {
  _TestNavigationBloc(super.initialState);

  @override
  void add(NavigationEvent event) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// שדה שינוי השם שבשורה; שדה החיפוש שמעל הרשימה מוצג תמיד (#2841).
Finder get _renameField => find.descendant(
  of: find.byType(CompactRowEditor),
  matching: find.byType(RtlTextField),
);
