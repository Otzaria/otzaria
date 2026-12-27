part of 'app_context_menu_test.dart';

void _openAndRefreshTests() {
  testWidgets('onSecondaryTapDown נקרא בלחיצה ימנית עבור שמירת ההקשר', (
    tester,
  ) async {
    var savedContext = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: AppContextMenuRegion(
              onSecondaryTapDown: (_) => savedContext = true,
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

    expect(
      savedContext,
      isTrue,
      reason: 'onSecondaryTapDown חייב להיקרא כדי לשמור את הקשר השורה לתפריט',
    );
  });

  group('onHoverEnter — טעינה מקדימה של תוכן התפריט', () {
    Future<int> hoverEnterCount(
      WidgetTester tester, {
      required bool withCallback,
      bool moveAwayAndBack = false,
    }) async {
      var calls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: AppContextMenuRegion(
                onHoverEnter: withCallback ? () => calls++ : null,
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

      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);

      final center = tester.getCenter(find.byType(AppContextMenuRegion));
      await gesture.moveTo(center);
      await tester.pumpAndSettle();
      if (moveAwayAndBack) {
        await gesture.moveTo(Offset.zero);
        await tester.pumpAndSettle();
        await gesture.moveTo(center);
        await tester.pumpAndSettle();
      }
      return calls;
    }

    testWidgets('ריחוף על האזור מפעיל את ה-callback', (tester) async {
      expect(await hoverEnterCount(tester, withCallback: true), 1);
    });

    testWidgets('יציאה וחזרה מפעילות שוב (ה-prefetch עצמו אידמפוטנטי)', (
      tester,
    ) async {
      expect(
        await hoverEnterCount(
          tester,
          withCallback: true,
          moveAwayAndBack: true,
        ),
        2,
      );
    });

    testWidgets('בלי onHoverEnter לא נוסף MouseRegion עוטף', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: AppContextMenuRegion(
                menuBuilder: (_, _) => [
                  AppContextMenuEntry(label: 'העתק', onTap: () {}),
                ],
                child: const SizedBox(width: 100, height: 100),
              ),
            ),
          ),
        ),
      );

      expect(
        find.descendant(
          of: find.byType(AppContextMenuRegion),
          matching: find.byType(MouseRegion),
        ),
        findsNothing,
      );
    });

    testWidgets('הריחוף אינו פותח את התפריט מעצמו', (tester) async {
      await hoverEnterCount(tester, withCallback: true);
      expect(find.text('העתק'), findsNothing);
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  // openMenuAt — פתיחה פרוגרמטית (משמש ל-long press ב-PDF)
  // ───────────────────────────────────────────────────────────────────────

  testWidgets(
    'AppContextMenuRegionState נגישה דרך GlobalKey ומאפשרת openMenuAt',
    (tester) async {
      final key = GlobalKey<AppContextMenuRegionState>();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AppContextMenuRegion(
              key: key,
              menuBuilder: (_, _) => [
                AppContextMenuEntry(label: 'העתק', onTap: () {}),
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

      expect(
        key.currentState,
        isNotNull,
        reason: 'AppContextMenuRegionState חייב להיות נגיש דרך GlobalKey',
      );

      await key.currentState!.openMenuAt(const Offset(100, 100));
      await tester.pumpAndSettle();

      expect(
        find.text('העתק'),
        findsOneWidget,
        reason: 'openMenuAt חייב לפתוח את התפריט עם הפריטים שנבנו',
      );
    },
  );

  testWidgets('openMenuAt: לחיצה על פריט מפעילה את onTap ומכסה את התפריט', (
    tester,
  ) async {
    final key = GlobalKey<AppContextMenuRegionState>();
    var tapped = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppContextMenuRegion(
            key: key,
            menuBuilder: (_, _) => [
              AppContextMenuEntry(label: 'פעולה א', onTap: () => tapped = true),
              AppContextMenuEntry(label: 'פעולה ב', onTap: () {}),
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

    expect(find.text('פעולה א'), findsOneWidget);
    expect(find.text('פעולה ב'), findsOneWidget);

    await tester.tap(find.text('פעולה א'));
    await tester.pumpAndSettle();

    expect(
      tapped,
      isTrue,
      reason: 'לחיצה על פריט אחרי openMenuAt חייבת להפעיל את ה-onTap שלו',
    );
    expect(
      find.text('פעולה א'),
      findsNothing,
      reason: 'התפריט חייב להיסגר לאחר בחירת פריט',
    );
  });

  testWidgets(
    'childrenRefreshStream: פעימה מסירה שורה מתת-התפריט בלי לסגור אותו',
    (tester) async {
      // משחזר את רשימת "כרטיסיות פתוחות": לחיצה על X מסירה כרטיסייה ממקור
      // הנתונים, פעימת הסטרים בונה מחדש את תת-התפריט והשורה נעלמת — התפריט נשאר.
      final controller = StreamController<Object?>.broadcast();
      addTearDown(controller.close);
      final tabs = ['ראב"ד', 'עירובין'];
      final key = GlobalKey<AppContextMenuRegionState>();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AppContextMenuRegion(
              key: key,
              menuBuilder: (_, _) => [
                AppContextMenuEntry(
                  label: 'כרטיסיות פתוחות',
                  childrenRefreshStream: controller.stream,
                  childrenBuilder: () => tabs
                      .map(
                        (t) => AppContextMenuEntry(
                          label: t,
                          onTap: () {},
                          trailing: IconButton(
                            icon: const Icon(Icons.close),
                            onPressed: () {
                              tabs.remove(t);
                              controller.add(null);
                            },
                          ),
                        ),
                      )
                      .toList(),
                ),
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

      await tester.tap(find.text('כרטיסיות פתוחות'));
      await tester.pumpAndSettle();
      expect(find.text('ראב"ד'), findsOneWidget);
      expect(find.text('עירובין'), findsOneWidget);

      // לחיצה על ה-X של "ראב"ד" — מסירה אותו ופולטת בסטרים
      await tester.tap(find.byIcon(Icons.close).first);
      await tester.pumpAndSettle();

      expect(
        find.text('ראב"ד'),
        findsNothing,
        reason: 'שורת הכרטיסייה שנסגרה חייבת להיעלם מתת-התפריט',
      );
      expect(
        find.text('עירובין'),
        findsOneWidget,
        reason: 'שאר הכרטיסיות נשארות',
      );
      expect(
        find.text('כרטיסיות פתוחות'),
        findsOneWidget,
        reason: 'התפריט נשאר פתוח — רק השורה הוסרה',
      );
    },
  );

  testWidgets(
    'childrenRefreshStream: תת-תפריט עם ילדים מושבתים משבית את פריט האב',
    (tester) async {
      final controller = StreamController<Object?>.broadcast();
      addTearDown(controller.close);
      var loaded = false;
      final key = GlobalKey<AppContextMenuRegionState>();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AppContextMenuRegion(
              key: key,
              menuBuilder: (_, _) => [
                AppContextMenuEntry(
                  label: 'מפרשים',
                  childrenRefreshStream: controller.stream,
                  childrenBuilder: () => [
                    AppContextMenuEntry(
                      label: loaded ? 'אין מפרשים' : 'טוען…',
                      enabled: false,
                    ),
                  ],
                ),
              ],
              child: const SizedBox(width: 200, height: 200),
            ),
          ),
        ),
      );

      await key.currentState!.openMenuAt(const Offset(100, 100));
      await tester.pumpAndSettle();
      loaded = true;
      controller.add(null);
      await tester.pumpAndSettle();

      expect(find.byType(SubmenuButton), findsNothing);
      expect(find.text('מפרשים'), findsOneWidget);
    },
  );

  testWidgets('openMenuAt: קריאה כפולה אינה פותחת שני תפריטים', (tester) async {
    final key = GlobalKey<AppContextMenuRegionState>();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppContextMenuRegion(
            key: key,
            menuBuilder: (_, _) => [
              AppContextMenuEntry(label: 'פריט', onTap: () {}),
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
    expect(find.text('פריט'), findsOneWidget);

    // פתיחה שנייה — אמור להחליף את הקיים ולא ליצור כפול
    await key.currentState!.openMenuAt(const Offset(100, 100));
    await tester.pumpAndSettle();

    expect(
      find.text('פריט'),
      findsOneWidget,
      reason: 'קריאה כפולה ל-openMenuAt לא אמורה לפתוח שני תפריטים',
    );
  });

  testWidgets(
    'תפריט ארוך שאין לו מקום מתחת ללחיצה עולה כלפי מעלה ואינו נחתך בתחתית',
    (tester) async {
      final key = GlobalKey<AppContextMenuRegionState>();
      // 12 פריטים (~448px) — גבוה מהמרחב שמתחת ללחיצה אך נכנס בגובה המסך (600).
      final entries = [
        for (var i = 0; i < 12; i++)
          AppContextMenuEntry(label: 'פריט $i', onTap: () {}),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AppContextMenuRegion(
              key: key,
              menuBuilder: (_, _) => entries,
              child: const SizedBox.expand(
                child: ColoredBox(color: Colors.amber),
              ),
            ),
          ),
        ),
      );

      // לחיצה בחצי העליון (y=200): אין מקום מספיק מתחת והמרחב מעל קטן מהמרחב מתחת,
      // כך שהתפריט נפתח כלפי מטה — לפני התיקון נחתך/נגלל ופריטיו האחרונים נסתרו.
      await key.currentState!.openMenuAt(const Offset(400, 200));
      await tester.pumpAndSettle();

      final overlaySize =
          tester.view.physicalSize / tester.view.devicePixelRatio;
      final lastItem = find.text('פריט 11');
      expect(lastItem, findsOneWidget);
      expect(
        tester.getRect(lastItem).bottom,
        lessThanOrEqualTo(overlaySize.height),
        reason:
            'הפריט האחרון חייב להישאר בגבולות המסך — '
            'כשאין מקום מתחת ללחיצה התפריט עולה מעלה ולא נחתך',
      );
    },
  );

  // ───────────────────────────────────────────────────────────────────────
  // hoverPreviewBuilder — חלונית תצוגה מקדימה צפה ברפרוף על פריט
  //
  // משמש את תת-תפריט "קישורים": רפרוף על קישור פותח חלונית צפה עם תוכן
  // הקישור, שנעלמת כשהסמן עוזב גם את הפריט וגם את החלונית עצמה.
  // ───────────────────────────────────────────────────────────────────────
}
