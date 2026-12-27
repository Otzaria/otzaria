part of 'app_context_menu_test.dart';

void _focusAndHoverTests() {
  testWidgets(
    'MenuItemButton בתפריט הקשר אינו גוזל פוקוס בריחוף - שומר את סימון הטקסט',
    (tester) async {
      await openContextMenu(
        tester,
        entries: [AppContextMenuEntry(label: 'העתק', onTap: () {})],
      );

      final button = tester.widget<MenuItemButton>(find.byType(MenuItemButton));
      expect(
        button.requestFocusOnHover,
        isFalse,
        reason:
            'הריחוף מעל פריט תפריט אסור שיגרור requestFocus, אחרת SelectableRegion '
            'יקבל focus loss וינקה את הסימון הוויזואלי',
      );
    },
  );

  testWidgets(
    'SubmenuButton בתפריט הקשר משתמש ב-FocusNode שלא יכול לגזול פוקוס',
    (tester) async {
      await openContextMenu(
        tester,
        entries: [
          AppContextMenuEntry(
            label: 'תת-תפריט',
            children: [AppContextMenuEntry(label: 'פנימי', onTap: () {})],
          ),
        ],
      );

      final submenu = tester.widget<SubmenuButton>(find.byType(SubmenuButton));
      expect(
        submenu.focusNode,
        isNotNull,
        reason:
            'SubmenuButton חייב לקבל focusNode חיצוני שנשלוט בו, אחרת יווצר focusNode '
            'פנימי שיגזול פוקוס בעת ריחוף ובעת פתיחת התת-תפריט',
      );
      expect(
        submenu.focusNode!.canRequestFocus,
        isFalse,
        reason:
            'ה-focusNode של SubmenuButton חייב להיות עם canRequestFocus:false כדי '
            'שקריאות requestFocus() הפנימיות לא יגזלו פוקוס מ-SelectableRegion',
      );
    },
  );

  testWidgets(
    'ריחוף מעל פריט תפריט הקשר אינו מעביר את primaryFocus מ-FocusNode חיצוני',
    (tester) async {
      final externalFocusNode = FocusNode(debugLabel: 'ExternalSelection');
      addTearDown(externalFocusNode.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                Focus(
                  focusNode: externalFocusNode,
                  child: const SizedBox(width: 50, height: 50),
                ),
                Center(
                  child: AppContextMenuRegion(
                    menuBuilder: (_, _) => [
                      AppContextMenuEntry(label: 'העתק', onTap: () {}),
                      AppContextMenuEntry(label: 'גזור', onTap: () {}),
                    ],
                    child: const SizedBox(
                      width: 100,
                      height: 100,
                      child: ColoredBox(color: Colors.amber),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      externalFocusNode.requestFocus();
      await tester.pump();
      expect(externalFocusNode.hasFocus, isTrue);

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

      // ריחוף מעל פריט בתפריט - לפני התיקון היה גורר requestFocus
      final itemCenter = tester.getCenter(find.text('העתק'));
      await gesture.moveTo(itemCenter);
      await tester.pumpAndSettle();

      expect(
        externalFocusNode.hasFocus,
        isTrue,
        reason:
            'ריחוף מעל פריט בתפריט הקשר אסור לגזול פוקוס מ-FocusNode חיצוני - '
            'אחרת SelectableRegion יקבל focus loss וינקה את הסימון',
      );
    },
  );

  testWidgets(
    'ריחוף מעל SubmenuButton אינו מעביר את primaryFocus מ-FocusNode חיצוני',
    (tester) async {
      final externalFocusNode = FocusNode(debugLabel: 'ExternalSelection');
      addTearDown(externalFocusNode.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                Focus(
                  focusNode: externalFocusNode,
                  child: const SizedBox(width: 50, height: 50),
                ),
                Center(
                  child: AppContextMenuRegion(
                    menuBuilder: (_, _) => [
                      AppContextMenuEntry(
                        label: 'תת-תפריט',
                        children: [
                          AppContextMenuEntry(label: 'פנימי', onTap: () {}),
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
              ],
            ),
          ),
        ),
      );

      externalFocusNode.requestFocus();
      await tester.pump();
      expect(externalFocusNode.hasFocus, isTrue);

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

      // ריחוף מעל SubmenuButton - בלי התיקון, פותח את התת-תפריט וגוזל פוקוס.
      final submenuCenter = tester.getCenter(find.text('תת-תפריט'));
      await gesture.moveTo(submenuCenter);
      await tester.pumpAndSettle();

      expect(
        externalFocusNode.hasFocus,
        isTrue,
        reason:
            'ריחוף מעל SubmenuButton אסור לגזול פוקוס מ-FocusNode חיצוני, '
            'גם כשהוא פותח את התת-תפריט',
      );
    },
  );

  testWidgets(
    'ריחוף מעל SubmenuButton פותח את התת-תפריט אחרי השהיה (בלי לחיצה)',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: AppContextMenuRegion(
                menuBuilder: (_, _) => [
                  AppContextMenuEntry(
                    label: 'תת-תפריט',
                    children: [
                      AppContextMenuEntry(label: 'פנימי', onTap: () {}),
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

      // פתיחת תפריט ההקשר עם לחיצה ימנית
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
        find.text('פנימי'),
        findsNothing,
        reason: 'התת-תפריט אמור להיות סגור לפני הריחוף',
      );

      // ריחוף מעל פריט התת-תפריט — אמור לפתוח אותו אחרי השהיית 300ms, בלי לחיצה.
      // (לפני התיקון: השבתת הפוקוס ביטלה את הפתיחה-בריחוף המובנית של SubmenuButton.)
      await gesture.moveTo(tester.getCenter(find.text('תת-תפריט')));
      await tester.pump(const Duration(milliseconds: 550));
      await tester.pumpAndSettle();

      expect(
        find.text('פנימי'),
        findsOneWidget,
        reason: 'ריחוף מעל פריט התת-תפריט חייב לפתוח אותו בלי צורך בלחיצה',
      );
    },
  );

  testWidgets('מעבר עכבר חולף (פחות מההשהיה) אינו פותח את התת-תפריט', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: AppContextMenuRegion(
              menuBuilder: (_, _) => [
                AppContextMenuEntry(
                  label: 'תת-תפריט',
                  children: [AppContextMenuEntry(label: 'פנימי', onTap: () {})],
                ),
                AppContextMenuEntry(label: 'פריט רגיל', onTap: () {}),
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

    // ריחוף קצר מעל התת-תפריט ויציאה ממנו לפני שההשהיה הסתיימה
    await gesture.moveTo(tester.getCenter(find.text('תת-תפריט')));
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.moveTo(tester.getCenter(find.text('פריט רגיל')));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();

    expect(
      find.text('פנימי'),
      findsNothing,
      reason: 'יציאה מהפריט לפני תום ההשהיה חייבת לבטל את הפתיחה-בריחוף',
    );
  });

  testWidgets('גרירה לבחירת טקסט מחוץ לתפריט סוגרת את התפריט', (tester) async {
    // בדיקה עצמאית — מנהלת את כל ה-gestures ידנית כדי לשלוט בסדר down/up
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

    // פתיחת התפריט עם לחיצה ימנית
    final rightGesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    );
    await rightGesture.addPointer(location: Offset.zero);
    addTearDown(rightGesture.removePointer);

    final regionCenter = tester.getCenter(find.byType(AppContextMenuRegion));
    await rightGesture.moveTo(regionCenter);
    await rightGesture.down(regionCenter);
    await tester.pump();
    await rightGesture.up();
    await tester.pumpAndSettle();

    expect(
      find.text('העתק'),
      findsOneWidget,
      reason: 'התפריט צריך להיות פתוח לפני הגרירה',
    );

    // מסיר את ה-gesture הימני לפני יצירת ה-gesture השמאלי —
    // mouse tracker דורש שה-pointer יוסר לפני הוספת pointer חדש מאותו device kind
    await rightGesture.removePointer();

    // מדמה תחילת גרירה לבחירת טקסט: רק pointer DOWN, ללא UP
    final leftGesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kPrimaryButton,
    );
    await leftGesture.addPointer(location: Offset.zero);
    addTearDown(leftGesture.removePointer);

    await leftGesture.down(const Offset(10, 10));
    await tester.pump();

    expect(
      find.text('העתק'),
      findsNothing,
      reason:
          'pointer DOWN מחוץ לתפריט (תחילת גרירה) חייב לסגור את התפריט — '
          'לפני התיקון רק onTap (down+up ללא תנועה) היה סוגר',
    );

    await leftGesture.moveBy(const Offset(50, 0));
    await tester.pumpAndSettle();

    expect(
      find.text('העתק'),
      findsNothing,
      reason: 'התפריט צריך להישאר סגור גם לאחר המשך הגרירה',
    );
  });

  testWidgets(
    'capturedText: פעולת תפריט משתמשת בערך שנלכד בזמן הבנייה, לא בזמן הלחיצה',
    (tester) async {
      // ——————————————————————————————————————————————————————————————————————
      // מדמה את תבנית savedTextAtBuild ב-_buildLine של SimpleTextViewer:
      //   final savedTextAtBuild = _savedSelectedText;  // נלכד בזמן BUILD
      //   menuBuilder: (ctx, pos) => _buildContextMenu(..., savedTextAtBuild)
      //
      // הסצנריו המבדוק: ה-menuBuilder נבנה כשיש טקסט נבחר. לאחר פתיחת התפריט,
      // onSelectionChanged(null) מנקה את _savedSelectedText (= liveValue=null).
      // הפעולה בתפריט חייבת להשתמש בערך שנלכד בזמן הבנייה ולא בערך המנוקה.
      // ——————————————————————————————————————————————————————————————————————
      String? capturedInAction;
      String? liveValue = 'טקסט נבחר';
      late StateSetter outerSetState;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                outerSetState = setState;
                final valueAtBuild =
                    liveValue; // כמו savedTextAtBuild ב-_buildLine
                return AppContextMenuRegion(
                  menuBuilder: (_, _) => [
                    AppContextMenuEntry(
                      label: 'העתק',
                      enabled: valueAtBuild != null,
                      onTap: () => capturedInAction = valueAtBuild,
                    ),
                  ],
                  child: const SizedBox(
                    width: 200,
                    height: 200,
                    child: ColoredBox(color: Colors.amber),
                  ),
                );
              },
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // פתיחת תפריט הקשר — בונה entries עם valueAtBuild = 'טקסט נבחר'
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

      // מדמה onSelectionChanged(null) שמנקה את _savedSelectedText אחרי פתיחת התפריט
      outerSetState(() => liveValue = null);
      await tester.pump();

      // לחיצה על הפריט בתפריט — חייב להשתמש בערך שנלכד בזמן הבנייה
      await tester.tap(find.text('העתק'));
      await tester.pumpAndSettle();

      expect(
        capturedInAction,
        'טקסט נבחר',
        reason:
            'הפעולה חייבת להשתמש ב-capturedText שנלכד בזמן הבנייה, '
            'גם אחרי ניקוי הערך ע"י onSelectionChanged(null)',
      );
    },
  );

  // ───────────────────────────────────────────────────────────────────────
  // shouldPreserveSelectionOnSecondaryTap — חסימת שחרור הבחירה בלחיצה ימנית
  //
  // ב-Windows, ה-recognizer של SelectableRegion (אב) יורה onSecondaryTapDown
  // אחרי kPressTimeout (100ms) ומשחרר את הבחירה. כשיש בחירה, AppContextMenuRegion
  // זוכה באופן eager בכפתור הימני ודוחה את האב לפני ה-deadline. אנו מדמים את
  // SelectableRegion עם GestureDetector אב, ובודקים שה-onSecondaryTapDown שלו
  // אינו נורה — גם בהחזקה ארוכה (>100ms).
  // ───────────────────────────────────────────────────────────────────────
}
