part of 'app_context_menu_test.dart';

void _hoverPreviewTests() {
  group('hoverPreviewBuilder', () {
    const previewText = 'תוכן תצוגה מקדימה';

    Future<TestGesture> pumpMenuWithPreviewEntry(
      WidgetTester tester, {
      bool insideSubmenu = false,
      WidgetBuilder? previewBuilder,
    }) async {
      final key = GlobalKey<AppContextMenuRegionState>();
      final previewEntry = AppContextMenuEntry(
        label: 'קישור א',
        onTap: () {},
        hoverPreviewBuilder: previewBuilder ?? (_) => const Text(previewText),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AppContextMenuRegion(
              key: key,
              menuBuilder: (_, _) => [
                if (insideSubmenu)
                  AppContextMenuEntry(
                    label: 'קישורים',
                    childrenBuilder: () => [previewEntry],
                  )
                else
                  previewEntry,
              ],
              child: const SizedBox(
                width: 400,
                height: 400,
                child: ColoredBox(color: Colors.amber),
              ),
            ),
          ),
        ),
      );

      await key.currentState!.openMenuAt(const Offset(100, 100));
      await tester.pumpAndSettle();

      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);
      return gesture;
    }

    testWidgets('ריחוף על פריט עם תצוגה מקדימה פותח חלונית צפה אחרי השהיה', (
      tester,
    ) async {
      final gesture = await pumpMenuWithPreviewEntry(tester);

      await gesture.moveTo(tester.getCenter(find.text('קישור א')));
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        find.text(previewText),
        findsNothing,
        reason: 'החלונית לא נפתחת לפני תום השהיית הפתיחה',
      );

      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(
        find.text(previewText),
        findsOneWidget,
        reason: 'אחרי תום ההשהיה החלונית הצפה מוצגת',
      );
    });

    testWidgets('ריחוף חולף (פחות מההשהיה) אינו פותח חלונית', (tester) async {
      final gesture = await pumpMenuWithPreviewEntry(tester);

      await gesture.moveTo(tester.getCenter(find.text('קישור א')));
      await tester.pump(const Duration(milliseconds: 150));
      await gesture.moveTo(const Offset(10, 590));
      await tester.pump(const Duration(milliseconds: 600));

      expect(
        find.text(previewText),
        findsNothing,
        reason: 'יציאה מהפריט לפני תום ההשהיה מבטלת את פתיחת החלונית',
      );
    });

    testWidgets('יציאה מהפריט סוגרת את החלונית אחרי השהיה קצרה', (
      tester,
    ) async {
      final gesture = await pumpMenuWithPreviewEntry(tester);

      await gesture.moveTo(tester.getCenter(find.text('קישור א')));
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      expect(find.text(previewText), findsOneWidget);

      await gesture.moveTo(const Offset(10, 590));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(
        find.text(previewText),
        findsNothing,
        reason: 'כשהסמן עוזב את הפריט (ולא נכנס לחלונית) — החלונית נעלמת',
      );
    });

    testWidgets('מעבר מהפריט אל החלונית משאיר אותה פתוחה, ויציאה ממנה סוגרת', (
      tester,
    ) async {
      final gesture = await pumpMenuWithPreviewEntry(tester);

      await gesture.moveTo(tester.getCenter(find.text('קישור א')));
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      expect(find.text(previewText), findsOneWidget);

      // מעבר אל תוך החלונית — ההשהיה הקצרה מאפשרת לחצות את הרווח
      await gesture.moveTo(tester.getCenter(find.text(previewText)));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(
        find.text(previewText),
        findsOneWidget,
        reason: 'ריחוף על החלונית עצמה משאיר אותה פתוחה',
      );

      // יציאה מהחלונית — נסגרת אחרי ההשהיה
      await gesture.moveTo(const Offset(10, 590));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(
        find.text(previewText),
        findsNothing,
        reason: 'יציאה מהחלונית הצפה סוגרת אותה',
      );
    });

    testWidgets('תצוגה מקדימה פועלת גם על פריט בתוך תת-תפריט (כמו "קישורים")', (
      tester,
    ) async {
      final gesture = await pumpMenuWithPreviewEntry(
        tester,
        insideSubmenu: true,
      );

      await tester.tap(find.text('קישורים'));
      await tester.pumpAndSettle();
      expect(find.text('קישור א'), findsOneWidget);

      await gesture.moveTo(tester.getCenter(find.text('קישור א')));
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();

      expect(
        find.text(previewText),
        findsOneWidget,
        reason: 'רפרוף על קישור בתת-תפריט פותח את חלונית התוכן',
      );
    });

    testWidgets(
      'חלונית שגדלה אחרי טעינת תוכן אסינכרוני אינה נחתכת בתחתית המסך',
      (tester) async {
        final key = GlobalKey<AppContextMenuRegionState>();
        const smallKey = ValueKey('loading-content');
        const grownKey = ValueKey('grown-content');
        // מדמה את טעינת תוכן הקישור: בהתחלה קטן (כמו ספינר), ואחרי
        // שהחלונית כבר מוקמה — גדל משמעותית.
        final grownNotifier = ValueNotifier(false);
        addTearDown(grownNotifier.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AppContextMenuRegion(
                key: key,
                menuBuilder: (_, _) => [
                  AppContextMenuEntry(
                    label: 'קישור א',
                    onTap: () {},
                    hoverPreviewBuilder: (_) => ValueListenableBuilder<bool>(
                      valueListenable: grownNotifier,
                      builder: (context, grown, _) => grown
                          ? const SizedBox(
                              key: grownKey,
                              width: 200,
                              height: 500,
                            )
                          : const SizedBox(
                              key: smallKey,
                              width: 200,
                              height: 40,
                            ),
                    ),
                  ),
                ],
                child: const SizedBox.expand(
                  child: ColoredBox(color: Colors.amber),
                ),
              ),
            ),
          ),
        );

        // פתיחת התפריט סמוך לתחתית המסך (ברירת מחדל בטסטים: 800x600)
        await key.currentState!.openMenuAt(const Offset(400, 560));
        await tester.pumpAndSettle();

        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await gesture.addPointer(location: Offset.zero);
        addTearDown(gesture.removePointer);

        await gesture.moveTo(tester.getCenter(find.text('קישור א')));
        await tester.pump(const Duration(milliseconds: 450));
        await tester.pumpAndSettle();
        expect(
          find.byKey(smallKey),
          findsOneWidget,
          reason: 'החלונית נפתחת עם תוכן הטעינה הקטן',
        );

        // התוכן "נטען" והחלונית גדלה — אחרי שכבר מוקמה לפי הגודל הקטן
        grownNotifier.value = true;
        await tester.pumpAndSettle();

        final grown = find.byKey(grownKey);
        expect(
          grown,
          findsOneWidget,
          reason: 'התוכן המלא אמור להופיע אחרי הטעינה',
        );

        final overlaySize =
            tester.view.physicalSize / tester.view.devicePixelRatio;
        final panelRect = tester.getRect(
          find.ancestor(of: grown, matching: find.byType(Material)).first,
        );
        expect(
          panelRect.bottom,
          lessThanOrEqualTo(overlaySize.height),
          reason:
              'החלונית חייבת להישאר בגבולות המסך גם אחרי שהתוכן גדל — '
              'גדילה אסינכרונית מחייבת הצמדה מחדש של המיקום',
        );
      },
    );

    testWidgets('לחיצה על הפריט סוגרת את התפריט ואת החלונית יחד', (
      tester,
    ) async {
      final gesture = await pumpMenuWithPreviewEntry(tester);

      await gesture.moveTo(tester.getCenter(find.text('קישור א')));
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      expect(find.text(previewText), findsOneWidget);

      await tester.tap(find.text('קישור א'));
      await tester.pumpAndSettle();

      expect(
        find.text('קישור א'),
        findsNothing,
        reason: 'התפריט נסגר לאחר בחירת הפריט',
      );
      expect(
        find.text(previewText),
        findsNothing,
        reason: 'החלונית הצפה מוסרת יחד עם סגירת התפריט',
      );
    });

    // ─────────────────────────────────────────────────────────────────────
    // קיבוע התצוגה המקדימה: לחיצה בתוכה הופכת אותה לחלונית עצמאית שנשארת
    // אחרי סגירת התפריט. חובה שאותו עץ widgets יישמר — בנייה מחדש בקיבוע
    // מאבדת את גרירת הסימון (המשתמש נדרש לגרור פעמיים) ומהבהבת את החלונית.
    // ─────────────────────────────────────────────────────────────────────
    group('קיבוע בלחיצה בתוך החלונית', () {
      Future<TestGesture> hoverUntilPreview(
        WidgetTester tester, {
        WidgetBuilder? previewBuilder,
        bool insideSubmenu = false,
      }) async {
        final gesture = await pumpMenuWithPreviewEntry(
          tester,
          previewBuilder: previewBuilder,
          insideSubmenu: insideSubmenu,
        );
        if (insideSubmenu) {
          await tester.tap(find.text('קישורים'));
          await tester.pumpAndSettle();
        }
        await gesture.moveTo(tester.getCenter(find.text('קישור א')));
        await tester.pump(const Duration(milliseconds: 450));
        await tester.pumpAndSettle();
        return gesture;
      }

      testWidgets('גרירה לסימון טקסט מסמנת מיד, והחלונית נשארת בלי התפריט', (
        tester,
      ) async {
        const selectableText = 'אבגד הוזח טיכל';
        await hoverUntilPreview(
          tester,
          previewBuilder: (_) => const Text(selectableText),
        );
        expect(find.text(selectableText), findsOneWidget);

        await dragAcross(tester, find.text(selectableText));

        expect(
          find.text('קישור א'),
          findsNothing,
          reason: 'הלחיצה בתוך החלונית סוגרת את תפריט ההקשר',
        );
        expect(
          find.text(selectableText),
          findsOneWidget,
          reason: 'החלונית מקובעת ושורדת את סגירת התפריט',
        );
        expect(
          await selectionExistsInPanel(tester, find.text(selectableText)),
          isTrue,
          reason:
              'הגרירה הראשונה חייבת לסמן טקסט — בנייה מחדש של החלונית בקיבוע '
              'הייתה קוטעת אותה ומחייבת גרירה שנייה',
        );
      });

      testWidgets('הקיבוע אינו בונה מחדש את החלונית ואינו מזיז אותה', (
        tester,
      ) async {
        CountingPreviewContent.builds = 0;
        await hoverUntilPreview(
          tester,
          previewBuilder: (_) => const CountingPreviewContent(),
        );
        expect(CountingPreviewContent.builds, 1);
        final panel = find
            .ancestor(
              of: find.byType(CountingPreviewContent),
              matching: find.byType(Material),
            )
            .first;
        final rectBefore = tester.getRect(panel);

        await tester.tapAt(
          tester.getCenter(find.byType(CountingPreviewContent)),
        );
        await tester.pumpAndSettle();

        expect(
          CountingPreviewContent.builds,
          1,
          reason: 'אותו עץ widgets נשמר — בנייה מחדש היא ההבהוב שדווח',
        );
        expect(
          tester.getRect(panel),
          rectBefore,
          reason: 'החלונית אינה זזה בקיבוע',
        );
      });

      testWidgets('חלונית מקובעת נשארת גם כשהסמן יוצא ממנה', (tester) async {
        final gesture = await hoverUntilPreview(tester);

        final previewCenter = tester.getCenter(find.text(previewText));
        await gesture.moveTo(previewCenter);
        await gesture.down(previewCenter);
        await gesture.up();
        await tester.pumpAndSettle();

        await gesture.moveTo(const Offset(10, 590));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();

        expect(
          find.text(previewText),
          findsOneWidget,
          reason: 'קיבוע מבטל את הסגירה ביציאת הסמן',
        );
      });

      testWidgets('הקשה מחוץ לחלונית המקובעת סוגרת אותה', (tester) async {
        await hoverUntilPreview(tester);

        await tester.tapAt(tester.getCenter(find.text(previewText)));
        await tester.pumpAndSettle();
        expect(find.text(previewText), findsOneWidget);

        await tester.tapAt(const Offset(700, 550));
        await tester.pumpAndSettle();
        expect(find.text(previewText), findsNothing);
      });

      testWidgets('קיבוע פועל גם על תצוגה מקדימה של פריט בתת-תפריט', (
        tester,
      ) async {
        await hoverUntilPreview(tester, insideSubmenu: true);
        expect(find.text(previewText), findsOneWidget);

        await tester.tapAt(tester.getCenter(find.text(previewText)));
        await tester.pumpAndSettle();

        expect(find.text('קישור א'), findsNothing);
        expect(
          find.text(previewText),
          findsOneWidget,
          reason: 'החלונית שורדת גם את סגירת התת-תפריט',
        );
      });
    });

    group('מגע — לחיצה ארוכה במקום רפרוף', () {
      Future<void> pumpTouchMenu(WidgetTester tester) async {
        final key = GlobalKey<AppContextMenuRegionState>();
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AppContextMenuRegion(
                key: key,
                menuBuilder: (_, _) => [
                  AppContextMenuEntry(
                    label: 'קישור א',
                    onTap: () {},
                    hoverPreviewBuilder: (_) => const Text(previewText),
                  ),
                ],
                child: const SizedBox(
                  width: 400,
                  height: 400,
                  child: ColoredBox(color: Colors.amber),
                ),
              ),
            ),
          ),
        );
        await key.currentState!.openMenuAt(const Offset(100, 100));
        await tester.pumpAndSettle();
      }

      testWidgets('לחיצה ארוכה על הפריט פותחת את החלונית הצפה', (tester) async {
        await pumpTouchMenu(tester);

        await tester.longPress(find.text('קישור א'));
        await tester.pumpAndSettle();

        expect(
          find.text(previewText),
          findsOneWidget,
          reason: 'לחיצה ארוכה מחליפה את הרפרוף ופותחת את התצוגה',
        );
      });

      testWidgets('הקשה מחוץ לחלונית סוגרת אותה ומשאירה את התפריט פתוח', (
        tester,
      ) async {
        await pumpTouchMenu(tester);

        await tester.longPress(find.text('קישור א'));
        await tester.pumpAndSettle();
        expect(find.text(previewText), findsOneWidget);

        await tester.tapAt(const Offset(10, 590));
        await tester.pumpAndSettle();

        expect(
          find.text(previewText),
          findsNothing,
          reason: 'הקשה על המחסום מחוץ לחלונית סוגרת את התצוגה',
        );
        expect(
          find.text('קישור א'),
          findsOneWidget,
          reason: 'התפריט עצמו נשאר פתוח להמשך בחירה',
        );
      });
    });
  });
}
