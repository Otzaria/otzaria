part of 'app_context_menu_test.dart';

void _touchAndKeyboardTests() {
  // ───────────────────────────────────────────────────────────────────────
  // לחיצה ארוכה פותחת תפריט הקשר רק במגע/עט — בעכבר משתמשים בלחיצה ימנית
  // ───────────────────────────────────────────────────────────────────────
  group('לחיצה ארוכה פותחת תפריט הקשר רק במגע', () {
    Future<void> pumpRegion(WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: AppContextMenuRegion(
                menuBuilder: (_, _) => [
                  AppContextMenuEntry(label: 'העתק', onTap: () {}),
                ],
                child: const SizedBox(
                  width: 100,
                  height: 100,
                  child: ColoredBox(color: Colors.amber),
                ),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('לחיצה ארוכה במגע פותחת את התפריט', (tester) async {
      await pumpRegion(tester);

      final center = tester.getCenter(find.byType(AppContextMenuRegion));
      final gesture = await tester.startGesture(
        center,
        kind: PointerDeviceKind.touch,
      );
      addTearDown(() async => gesture.up());
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();

      expect(
        find.text('העתק'),
        findsOneWidget,
        reason: 'לחיצה ארוכה במגע צריכה לפתוח את תפריט ההקשר',
      );
    });

    testWidgets('החזקת לחיצה שמאלית בעכבר אינה פותחת את התפריט', (
      tester,
    ) async {
      await pumpRegion(tester);

      final center = tester.getCenter(find.byType(AppContextMenuRegion));
      final gesture = await tester.startGesture(
        center,
        kind: PointerDeviceKind.mouse,
        buttons: kPrimaryButton,
      );
      addTearDown(() async => gesture.up());
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();

      expect(
        find.text('העתק'),
        findsNothing,
        reason: 'החזקת לחיצה שמאלית בעכבר אסור שתפתח תפריט — רק לחיצה ימנית',
      );
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  // AppContextMenuEntry.iconRow — שורת כפתורי אייקון בראש התפריט (Windows 11)
  // ───────────────────────────────────────────────────────────────────────

  group('iconRow', () {
    Future<void> pumpWithIconRow(
      WidgetTester tester, {
      required GlobalKey<AppContextMenuRegionState> key,
      required List<AppContextMenuIconAction> actions,
      List<AppContextMenuEntry> trailingEntries = const [],
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AppContextMenuRegion(
              key: key,
              menuBuilder: (_, _) => [
                AppContextMenuEntry.iconRow(actions),
                const AppContextMenuEntry.divider(),
                ...trailingEntries,
              ],
              child: const SizedBox(
                width: 200,
                height: 200,
                child: ColoredBox(color: Colors.amber),
              ),
            ),
          ),
        ),
      );
      await key.currentState!.openMenuAt(const Offset(100, 100));
      await tester.pumpAndSettle();
    }

    testWidgets('כל האייקונים מרונדרים בראש התפריט', (tester) async {
      final key = GlobalKey<AppContextMenuRegionState>();
      await pumpWithIconRow(
        tester,
        key: key,
        actions: const [
          AppContextMenuIconAction(
            label: 'חיפוש',
            tooltip: 'חיפוש בכל המאגר',
            icon: OtzariaIcons.bookshelf_24_regular,
          ),
          AppContextMenuIconAction(
            label: 'העתקה',
            tooltip: 'העתק',
            icon: FluentIcons.copy_24_regular,
          ),
          AppContextMenuIconAction(
            label: 'הערה',
            tooltip: 'הוסף הערה אישית',
            icon: FluentIcons.note_add_24_regular,
          ),
        ],
        trailingEntries: [AppContextMenuEntry(label: 'פריט', onTap: () {})],
      );

      expect(find.byIcon(OtzariaIcons.bookshelf_24_regular), findsOneWidget);
      expect(find.byIcon(FluentIcons.copy_24_regular), findsOneWidget);
      expect(find.byIcon(FluentIcons.note_add_24_regular), findsOneWidget);
      expect(
        find.text('פריט'),
        findsOneWidget,
        reason: 'הרשימה הרגילה נשארת מתחת לשורת האייקונים',
      );
    });

    test('AppContextMenuEntry.iconRow דורש לפחות פעולה אחת', () {
      expect(
        () => AppContextMenuEntry.iconRow(const []),
        throwsAssertionError,
        reason: 'שורת אייקונים ריקה חסרת משמעות — assert חוסם אותה',
      );
    });

    testWidgets('שורת אייקונים עם פעולה אחת מרונדרת ונלחצת', (tester) async {
      final key = GlobalKey<AppContextMenuRegionState>();
      var tapped = false;
      await pumpWithIconRow(
        tester,
        key: key,
        actions: [
          AppContextMenuIconAction(
            label: 'יחיד',
            icon: FluentIcons.copy_24_regular,
            onTap: () => tapped = true,
          ),
        ],
        trailingEntries: [AppContextMenuEntry(label: 'פריט', onTap: () {})],
      );

      expect(find.byIcon(FluentIcons.copy_24_regular), findsOneWidget);
      await tester.tap(find.byIcon(FluentIcons.copy_24_regular));
      await tester.pumpAndSettle();

      expect(tapped, isTrue);
      expect(
        find.text('פריט'),
        findsNothing,
        reason: 'התפריט נסגר אחרי לחיצה על האייקון היחיד',
      );
    });

    testWidgets('לחיצה על אייקון מפעילה רק את ה-onTap שלו עצמו', (
      tester,
    ) async {
      final key = GlobalKey<AppContextMenuRegionState>();
      final tapped = <String>[];
      await pumpWithIconRow(
        tester,
        key: key,
        actions: [
          AppContextMenuIconAction(
            label: 'א',
            icon: OtzariaIcons.bookshelf_24_regular,
            onTap: () => tapped.add('a'),
          ),
          AppContextMenuIconAction(
            label: 'ב',
            icon: FluentIcons.copy_24_regular,
            onTap: () => tapped.add('b'),
          ),
          AppContextMenuIconAction(
            label: 'ג',
            icon: FluentIcons.note_add_24_regular,
            onTap: () => tapped.add('c'),
          ),
        ],
      );

      await tester.tap(find.byIcon(FluentIcons.copy_24_regular));
      await tester.pumpAndSettle();

      expect(tapped, ['b'], reason: 'רק ה-onTap של האייקון האמצעי שנלחץ הופעל');
    });

    testWidgets('בשורה מעורבת — אייקון מושבת אינו סוגר/מפעיל, מאופשר כן', (
      tester,
    ) async {
      final key = GlobalKey<AppContextMenuRegionState>();
      var enabledTapped = false;
      var disabledTapped = false;
      await pumpWithIconRow(
        tester,
        key: key,
        actions: [
          AppContextMenuIconAction(
            label: 'מאופשר',
            icon: FluentIcons.copy_24_regular,
            onTap: () => enabledTapped = true,
          ),
          AppContextMenuIconAction(
            label: 'מושבת',
            icon: OtzariaIcons.bookshelf_24_regular,
            enabled: false,
            onTap: () => disabledTapped = true,
          ),
        ],
        trailingEntries: [AppContextMenuEntry(label: 'פריט', onTap: () {})],
      );

      await tester.tap(find.byIcon(OtzariaIcons.bookshelf_24_regular));
      await tester.pumpAndSettle();
      expect(disabledTapped, isFalse);
      expect(
        find.text('פריט'),
        findsOneWidget,
        reason: 'לחיצה על אייקון מושבת אינה סוגרת את התפריט',
      );

      await tester.tap(find.byIcon(FluentIcons.copy_24_regular));
      await tester.pumpAndSettle();
      expect(enabledTapped, isTrue);
    });

    testWidgets('label ארוך נחתך ואינו גורם ל-overflow', (tester) async {
      final key = GlobalKey<AppContextMenuRegionState>();
      await pumpWithIconRow(
        tester,
        key: key,
        actions: const [
          AppContextMenuIconAction(
            label: 'כיתוב ארוך מאוד שלא נכנס לכפתור צר',
            icon: OtzariaIcons.bookshelf_24_regular,
          ),
          AppContextMenuIconAction(
            label: 'עוד כיתוב ארוך במיוחד לבדיקה',
            icon: FluentIcons.copy_24_regular,
          ),
          AppContextMenuIconAction(
            label: 'כיתוב שלישי ארוך מאוד מאוד',
            icon: FluentIcons.note_add_24_regular,
          ),
        ],
      );

      expect(
        tester.takeException(),
        isNull,
        reason: 'maxWidth חותך label ארוך במקום לגרום ל-RenderFlex overflow',
      );
      expect(find.byIcon(FluentIcons.copy_24_regular), findsOneWidget);
    });

    testWidgets('label מוצג ככיתוב מתחת לאייקון, נפרד מה-tooltip', (
      tester,
    ) async {
      final key = GlobalKey<AppContextMenuRegionState>();
      await pumpWithIconRow(
        tester,
        key: key,
        actions: const [
          AppContextMenuIconAction(
            label: 'חיפוש',
            tooltip: 'חיפוש בכל המאגר',
            icon: OtzariaIcons.bookshelf_24_regular,
          ),
        ],
      );

      expect(
        find.text('חיפוש'),
        findsOneWidget,
        reason: 'label הקצר מוצג ככיתוב מתחת לאייקון',
      );
      expect(
        find.text('חיפוש בכל המאגר'),
        findsNothing,
        reason: 'ה-tooltip המלא אינו מוצג ככיתוב (מופיע רק בריחוף)',
      );
    });

    testWidgets('בהיעדר label, ה-tooltip משמש ככיתוב', (tester) async {
      final key = GlobalKey<AppContextMenuRegionState>();
      await pumpWithIconRow(
        tester,
        key: key,
        actions: const [
          AppContextMenuIconAction(
            tooltip: 'העתק',
            icon: FluentIcons.copy_24_regular,
          ),
        ],
      );

      expect(
        find.text('העתק'),
        findsOneWidget,
        reason: 'בהיעדר label, ה-tooltip מוצג ככיתוב',
      );
    });

    testWidgets('Tooltip נוצר רק לפעולה עם tooltip מוגדר', (tester) async {
      final key = GlobalKey<AppContextMenuRegionState>();
      await pumpWithIconRow(
        tester,
        key: key,
        actions: const [
          AppContextMenuIconAction(
            label: 'הערה',
            icon: FluentIcons.note_add_24_regular,
          ),
          AppContextMenuIconAction(
            label: 'חיפוש',
            tooltip: 'חיפוש בכל הספרים',
            icon: OtzariaIcons.bookshelf_24_regular,
          ),
        ],
      );

      expect(
        find.byType(Tooltip),
        findsOneWidget,
        reason: 'רק לאייקון עם tooltip מוגדר נוצר Tooltip; להערה אין',
      );
    });

    testWidgets('לחיצה על כפתור אייקון מפעילה onTap וסוגרת את התפריט', (
      tester,
    ) async {
      final key = GlobalKey<AppContextMenuRegionState>();
      var tapped = false;
      await pumpWithIconRow(
        tester,
        key: key,
        actions: [
          AppContextMenuIconAction(
            tooltip: 'העתק',
            icon: FluentIcons.copy_24_regular,
            onTap: () => tapped = true,
          ),
        ],
        trailingEntries: [AppContextMenuEntry(label: 'פריט', onTap: () {})],
      );

      await tester.tap(find.byIcon(FluentIcons.copy_24_regular));
      await tester.pumpAndSettle();

      expect(
        tapped,
        isTrue,
        reason: 'לחיצה על כפתור האייקון חייבת להפעיל את ה-onTap שלו',
      );
      expect(
        find.text('פריט'),
        findsNothing,
        reason: 'התפריט חייב להיסגר אחרי לחיצה על כפתור בשורת האייקונים',
      );
    });

    testWidgets('כפתור אייקון מושבת (enabled:false) אינו מפעיל onTap', (
      tester,
    ) async {
      final key = GlobalKey<AppContextMenuRegionState>();
      var tapped = false;
      await pumpWithIconRow(
        tester,
        key: key,
        actions: [
          AppContextMenuIconAction(
            tooltip: 'חיפוש בכל המאגר',
            icon: OtzariaIcons.bookshelf_24_regular,
            enabled: false,
            onTap: () => tapped = true,
          ),
        ],
      );

      await tester.tap(find.byIcon(OtzariaIcons.bookshelf_24_regular));
      await tester.pumpAndSettle();

      expect(
        tapped,
        isFalse,
        reason: 'פעולת אייקון מושבתת לא צריכה להגיב ללחיצה',
      );
    });

    Future<void> pumpFullScreenIconRow(
      WidgetTester tester, {
      required GlobalKey<AppContextMenuRegionState> key,
      required Offset openAt,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AppContextMenuRegion(
              key: key,
              menuBuilder: (_, _) => [
                AppContextMenuEntry.iconRow(const [
                  AppContextMenuIconAction(
                    tooltip: 'העתק',
                    icon: FluentIcons.copy_24_regular,
                  ),
                ]),
                const AppContextMenuEntry.divider(),
                AppContextMenuEntry(label: 'פריט', onTap: () {}),
              ],
              child: const SizedBox.expand(
                child: ColoredBox(color: Colors.amber),
              ),
            ),
          ),
        ),
      );
      await key.currentState!.openMenuAt(openAt);
      await tester.pumpAndSettle();
    }

    testWidgets('בפתיחה כלפי מעלה שורת האייקונים עוברת לתחתית (צמודה לעכבר)', (
      tester,
    ) async {
      final key = GlobalKey<AppContextMenuRegionState>();
      // פתיחה סמוך לתחתית (ברירת מחדל 800x600) — אין מקום מתחת, נפתח כלפי מעלה
      await pumpFullScreenIconRow(
        tester,
        key: key,
        openAt: const Offset(100, 590),
      );

      final iconDy = tester
          .getCenter(find.byIcon(FluentIcons.copy_24_regular))
          .dy;
      final itemDy = tester.getCenter(find.text('פריט')).dy;
      expect(
        iconDy,
        greaterThan(itemDy),
        reason: 'בפתיחה כלפי מעלה שורת האייקונים צריכה להיות מתחת לרשימה',
      );
    });

    testWidgets('בפתיחה כלפי מטה שורת האייקונים נשארת בראש', (tester) async {
      final key = GlobalKey<AppContextMenuRegionState>();
      await pumpFullScreenIconRow(
        tester,
        key: key,
        openAt: const Offset(100, 10),
      );

      final iconDy = tester
          .getCenter(find.byIcon(FluentIcons.copy_24_regular))
          .dy;
      final itemDy = tester.getCenter(find.text('פריט')).dy;
      expect(
        iconDy,
        lessThan(itemDy),
        reason: 'בפתיחה כלפי מטה שורת האייקונים נשארת בראש התפריט',
      );
    });

    testWidgets('פעולת אייקון עם submenuBuilder מציגה חץ ופותחת תת-תפריט', (
      tester,
    ) async {
      final key = GlobalKey<AppContextMenuRegionState>();
      var optionTapped = false;
      await pumpWithIconRow(
        tester,
        key: key,
        actions: [
          AppContextMenuIconAction(
            label: 'קישור ישיר',
            tooltip: 'העתק קישור ישיר',
            icon: OtzariaIcons.links_24_regular,
            submenuBuilder: () => [
              AppContextMenuSubAction(
                label: 'העתק קישור למקטע',
                onTap: () => optionTapped = true,
              ),
            ],
          ),
        ],
        trailingEntries: [AppContextMenuEntry(label: 'פריט', onTap: () {})],
      );

      expect(
        find.byIcon(FluentIcons.chevron_down_12_regular),
        findsOneWidget,
        reason: 'פעולה עם submenuBuilder מציגה חץ למטה',
      );

      await tester.tap(find.byIcon(OtzariaIcons.links_24_regular));
      await tester.pumpAndSettle();
      expect(
        find.text('העתק קישור למקטע'),
        findsOneWidget,
        reason: 'לחיצה על הכפתור פותחת את תת-התפריט',
      );

      await tester.tap(find.text('העתק קישור למקטע'));
      await tester.pumpAndSettle();
      expect(
        optionTapped,
        isTrue,
        reason: 'בחירת אפשרות מפעילה את ה-onTap שלה',
      );
      expect(
        find.text('פריט'),
        findsNothing,
        reason: 'בחירת אפשרות סוגרת את כל תפריט ההקשר',
      );
    });
  });

  group('keepOpen בתת-תפריט', () {
    Future<List<String>> pumpMenu(WidgetTester tester) async {
      final log = <String>[];
      var checked = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: AppContextMenuRegion(
                menuBuilder: (_, _) => [
                  AppContextMenuEntry(
                    label: 'אפשרויות',
                    childrenBuilder: () => [
                      AppContextMenuEntry(
                        label: 'תיבה',
                        isSelected: checked,
                        keepOpen: true,
                        onTap: () {
                          checked = !checked;
                          log.add('toggle');
                        },
                      ),
                      AppContextMenuEntry(
                        label: 'פעולה',
                        onTap: () => log.add('action'),
                      ),
                    ],
                  ),
                ],
                child: const SizedBox(
                  width: 100,
                  height: 100,
                  child: ColoredBox(color: Colors.amber),
                ),
              ),
            ),
          ),
        ),
      );
      return log;
    }

    bool isChecked(WidgetTester tester) => tester.any(
      find.descendant(
        of: find.widgetWithText(MenuItemButton, 'תיבה'),
        matching: find.byIcon(FluentIcons.checkmark_circle_24_filled),
      ),
    );

    Future<void> verifyToggleKeepsMenuOpen(
      WidgetTester tester,
      List<String> log,
      Future<void> Function(Finder target) tap,
    ) async {
      await tap(find.text('אפשרויות'));
      expect(find.text('תיבה'), findsOneWidget);
      expect(isChecked(tester), isFalse);

      await tap(find.text('תיבה'));
      expect(log, ['toggle']);
      expect(find.text('תיבה'), findsOneWidget, reason: 'keepOpen לא סוגר');
      expect(find.text('אפשרויות'), findsOneWidget);
      expect(isChecked(tester), isTrue, reason: 'הסימון מתעדכן מיד');

      await tap(find.text('תיבה'));
      expect(isChecked(tester), isFalse);

      await tap(find.text('פעולה'));
      expect(log, ['toggle', 'toggle', 'action']);
      expect(find.text('אפשרויות'), findsNothing, reason: 'פריט רגיל סוגר');
    }

    testWidgets('בעכבר', (tester) async {
      final log = await pumpMenu(tester);
      final gesture = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryButton,
      );
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);
      final regionCenter = tester.getCenter(find.byType(AppContextMenuRegion));
      await gesture.moveTo(regionCenter);
      await gesture.down(regionCenter);
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      await verifyToggleKeepsMenuOpen(tester, log, (target) async {
        await tester.tap(target);
        await tester.pumpAndSettle();
      });
    });

    testWidgets('במגע (לחיצה ארוכה פותחת)', (tester) async {
      final log = await pumpMenu(tester);
      final center = tester.getCenter(find.byType(AppContextMenuRegion));
      final gesture = await tester.startGesture(
        center,
        kind: PointerDeviceKind.touch,
      );
      await tester.pump(const Duration(milliseconds: 600));
      await gesture.up();
      await tester.pumpAndSettle();

      await verifyToggleKeepsMenuOpen(tester, log, (target) async {
        await tester.tap(target, kind: PointerDeviceKind.touch);
        await tester.pumpAndSettle();
      });
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  // Escape (issue #2528): התפריט אינו מחזיק פוקוס, לכן Escape הגיע לווידג'ט
  // שמתחתיו (ניקוי הדגשה/בחירה, יציאה ממסך מלא) והתפריט נשאר פתוח.
  // ───────────────────────────────────────────────────────────────────────
  group('Escape', () {
    late List<String> underlyingKeys;
    late int shortcutCalls;
    late FocusNode underlyingFocus;

    Future<GlobalKey<AppContextMenuRegionState>> pumpRegion(
      WidgetTester tester, {
      required List<AppContextMenuEntry> entries,
    }) async {
      underlyingKeys = [];
      shortcutCalls = 0;
      underlyingFocus = FocusNode(debugLabel: 'UnderlyingContent');
      addTearDown(underlyingFocus.dispose);
      final key = GlobalKey<AppContextMenuRegionState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.escape): () =>
                    shortcutCalls++,
              },
              child: Focus(
                focusNode: underlyingFocus,
                autofocus: true,
                onKeyEvent: (_, event) {
                  if (event is KeyDownEvent) {
                    underlyingKeys.add(event.logicalKey.keyLabel);
                  }
                  return KeyEventResult.ignored;
                },
                child: AppContextMenuRegion(
                  key: key,
                  menuBuilder: (_, _) => entries,
                  child: const SizedBox(
                    width: 400,
                    height: 400,
                    child: ColoredBox(color: Colors.amber),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return key;
    }

    Future<void> openMenu(
      WidgetTester tester,
      GlobalKey<AppContextMenuRegionState> key,
    ) async {
      await key.currentState!.openMenuAt(const Offset(100, 100));
      await tester.pumpAndSettle();
    }

    Future<void> pressEscape(WidgetTester tester) async {
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    }

    void expectEscapeNotReachedUnderlying() {
      expect(underlyingKeys, isEmpty, reason: 'Escape נבלע ע"י התפריט');
      expect(shortcutCalls, 0, reason: 'קיצור Escape שמתחת לתפריט לא הופעל');
    }

    void expectEscapeReachedUnderlying() {
      expect(underlyingKeys, ['Escape']);
      expect(shortcutCalls, 1);
    }

    testWidgets('Escape סוגר את התפריט ונבלע, והפוקוס נשאר במקומו', (
      tester,
    ) async {
      final key = await pumpRegion(
        tester,
        entries: [AppContextMenuEntry(label: 'העתק', onTap: () {})],
      );
      await openMenu(tester, key);
      expect(find.text('העתק'), findsOneWidget);

      await pressEscape(tester);

      expect(find.text('העתק'), findsNothing);
      expectEscapeNotReachedUnderlying();
      expect(underlyingFocus.hasPrimaryFocus, isTrue);

      await pressEscape(tester);
      expectEscapeReachedUnderlying();
    });

    testWidgets('אחרי סגירה בבחירת פריט Escape מגיע שוב לתוכן', (tester) async {
      var tapped = 0;
      final key = await pumpRegion(
        tester,
        entries: [AppContextMenuEntry(label: 'העתק', onTap: () => tapped++)],
      );
      await openMenu(tester, key);
      await tester.tap(find.text('העתק'));
      await tester.pumpAndSettle();
      expect(tapped, 1);

      await pressEscape(tester);
      expectEscapeReachedUnderlying();
    });

    testWidgets('אחרי סגירה בהקשה מחוץ לתפריט Escape מגיע שוב לתוכן', (
      tester,
    ) async {
      final key = await pumpRegion(
        tester,
        entries: [AppContextMenuEntry(label: 'העתק', onTap: () {})],
      );
      await openMenu(tester, key);
      await tester.tapAt(const Offset(700, 500));
      await tester.pumpAndSettle();
      expect(find.text('העתק'), findsNothing);

      await pressEscape(tester);
      expectEscapeReachedUnderlying();
    });

    testWidgets('פתיחה חוזרת אינה רושמת את הטיפול ב-Escape פעמיים', (
      tester,
    ) async {
      final key = await pumpRegion(
        tester,
        entries: [AppContextMenuEntry(label: 'העתק', onTap: () {})],
      );
      await openMenu(tester, key);
      await openMenu(tester, key);
      expect(find.text('העתק'), findsOneWidget);

      await pressEscape(tester);
      expect(find.text('העתק'), findsNothing);
      expectEscapeNotReachedUnderlying();

      await pressEscape(tester);
      expectEscapeReachedUnderlying();
    });

    testWidgets('הסרת האזור כשהתפריט פתוח מסירה גם את הטיפול ב-Escape', (
      tester,
    ) async {
      final key = await pumpRegion(
        tester,
        entries: [AppContextMenuEntry(label: 'העתק', onTap: () {})],
      );
      await openMenu(tester, key);

      final received = <LogicalKeyboardKey>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Focus(
            autofocus: true,
            onKeyEvent: (_, event) {
              if (event is KeyDownEvent) received.add(event.logicalKey);
              return KeyEventResult.ignored;
            },
            child: const SizedBox.expand(),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('העתק'), findsNothing);

      await pressEscape(tester);
      expect(received, [LogicalKeyboardKey.escape]);
    });

    testWidgets('Escape ראשון סוגר רק תת-תפריט פתוח, השני את התפריט', (
      tester,
    ) async {
      final key = await pumpRegion(
        tester,
        entries: [
          AppContextMenuEntry(
            label: 'תת-תפריט',
            children: [AppContextMenuEntry(label: 'פנימי', onTap: () {})],
          ),
        ],
      );
      await openMenu(tester, key);
      await tester.tap(find.text('תת-תפריט'));
      await tester.pumpAndSettle();
      expect(find.text('פנימי'), findsOneWidget);

      await pressEscape(tester);
      expect(find.text('פנימי'), findsNothing);
      expect(find.text('תת-תפריט'), findsOneWidget);
      expectEscapeNotReachedUnderlying();

      await pressEscape(tester);
      expect(find.text('תת-תפריט'), findsNothing);
      expectEscapeNotReachedUnderlying();
    });

    testWidgets('Escape ראשון סוגר רק תת-תפריט של שורת האייקונים', (
      tester,
    ) async {
      final key = await pumpRegion(
        tester,
        entries: [
          AppContextMenuEntry.iconRow([
            AppContextMenuIconAction(
              icon: FluentIcons.share_24_regular,
              label: 'שתף',
              submenuBuilder: () => [
                AppContextMenuSubAction(label: 'אפשרות', onTap: () {}),
              ],
            ),
          ]),
          AppContextMenuEntry(label: 'העתק', onTap: () {}),
        ],
      );
      await openMenu(tester, key);
      await tester.tap(find.text('שתף'));
      await tester.pumpAndSettle();
      expect(find.text('אפשרות'), findsOneWidget);

      await pressEscape(tester);
      expect(find.text('אפשרות'), findsNothing);
      expect(find.text('העתק'), findsOneWidget);
      expectEscapeNotReachedUnderlying();

      await pressEscape(tester);
      expect(find.text('העתק'), findsNothing);
      expectEscapeNotReachedUnderlying();
    });

    testWidgets('Escape סוגר גם את חלונית התצוגה המקדימה שליד הפריט', (
      tester,
    ) async {
      final key = await pumpRegion(
        tester,
        entries: [
          AppContextMenuEntry(
            label: 'קישור א',
            onTap: () {},
            hoverPreviewBuilder: (_) => const Text('תצוגה מקדימה'),
          ),
        ],
      );
      await openMenu(tester, key);
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);
      await gesture.moveTo(tester.getCenter(find.text('קישור א')));
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      expect(find.text('תצוגה מקדימה'), findsOneWidget);

      await pressEscape(tester);
      expect(find.text('קישור א'), findsNothing);
      expect(find.text('תצוגה מקדימה'), findsNothing);
      expectEscapeNotReachedUnderlying();
    });
  });
}
