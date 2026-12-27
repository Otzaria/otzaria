part of 'app_context_menu_test.dart';

void _selectionTests() {
  testWidgets(
    'בחירה פעילה: לחיצה ימנית חוסמת את ה-recognizer החיצוני (הבחירה נשמרת)',
    (tester) async {
      final outerFired = await rightClickAndReportOuterFired(
        tester,
        preserveSelection: true,
      );

      expect(
        outerFired,
        isFalse,
        reason:
            'כשיש בחירה, AppContextMenuRegion זוכה eager בכפתור הימני — '
            'SelectableRegion (האב) נדחה ולא משחרר את הבחירה',
      );
      expect(
        find.text('העתק'),
        findsOneWidget,
        reason: 'התפריט עדיין נפתח דרך ה-Listener שאינו תלוי בזירה',
      );
    },
  );

  testWidgets(
    'בלי בחירה: לחיצה ימנית אינה חוסמת את ה-recognizer החיצוני (התנהגות רגילה)',
    (tester) async {
      final outerFired = await rightClickAndReportOuterFired(
        tester,
        preserveSelection: false,
      );

      expect(
        outerFired,
        isTrue,
        reason: 'בלי בחירה ה-recognizer אינו מתערב — האב מקבל את הלחיצה כרגיל',
      );
      expect(
        find.text('העתק'),
        findsOneWidget,
        reason: 'התפריט נפתח גם כשאין בחירה',
      );
    },
  );

  // ───────────────────────────────────────────────────────────────────────
  // שמירת הבחירה בלחיצה ארוכה במגע (issue #841)
  //
  // ה-TapAndHorizontalDragGestureRecognizer של SelectableRegion יורה onTapDown
  // אחרי kPressTimeout (100ms) גם בלי לזכות בזירה, וב-Windows זה מריץ
  // clearSelection — הבחירה נמחקת לפני שהלחיצה הארוכה נורית. כשיש בחירה,
  // AppContextMenuRegion זוכה בזירה לפני ה-deadline ופותח את התפריט בעצמו.
  // האב מדומה ב-GestureDetector עם onTapDown, שנורה ב-deadline באותו מנגנון.
  // ───────────────────────────────────────────────────────────────────────

  testWidgets(
    'בחירה פעילה: לחיצה ארוכה במגע חוסמת את ה-recognizer החיצוני ופותחת תפריט',
    (tester) async {
      final outerFired = await touchHoldAndReportOuterTapDown(
        tester,
        preserveSelection: true,
      );

      expect(
        outerFired,
        isFalse,
        reason:
            'כשיש בחירה, הזכייה לפני kPressTimeout דוחה את האב מהזירה — '
            'ה-onTapDown שלו (שמשחרר את הבחירה ב-Windows) אינו נורה',
      );
      expect(
        find.text('העתק'),
        findsOneWidget,
        reason: 'התפריט נפתח בתום kLongPressTimeout כשהבחירה שמורה',
      );
    },
  );

  testWidgets(
    'בלי בחירה: לחיצה ארוכה במגע אינה חוסמת את ה-recognizer החיצוני',
    (tester) async {
      final outerFired = await touchHoldAndReportOuterTapDown(
        tester,
        preserveSelection: false,
      );

      expect(
        outerFired,
        isTrue,
        reason: 'בלי בחירה ה-recognizer אינו מצטרף לזירה — האב מתנהג כרגיל',
      );
      expect(
        find.text('העתק'),
        findsOneWidget,
        reason: 'התפריט נפתח דרך מסלול הלחיצה הארוכה הקיים',
      );
    },
  );

  testWidgets('בחירה פעילה: הקשה קצרה במגע אינה נחסמת ואינה פותחת תפריט', (
    tester,
  ) async {
    final outerFired = await touchHoldAndReportOuterTapDown(
      tester,
      preserveSelection: true,
      hold: const Duration(milliseconds: 40),
    );

    expect(
      outerFired,
      isTrue,
      reason:
          'הרמה לפני הזכייה דוחה את ה-recognizer — ההקשה מגיעה לאב '
          '(כיווץ הבחירה כרגיל)',
    );
    expect(find.text('העתק'), findsNothing);
  });

  testWidgets('בחירה פעילה: הרמה אחרי הזכייה פותחת תפריט ואינה נבלעת', (
    tester,
  ) async {
    final outerFired = await touchHoldAndReportOuterTapDown(
      tester,
      preserveSelection: true,
      hold: const Duration(milliseconds: 200),
    );

    expect(outerFired, isFalse);
    expect(find.text('העתק'), findsOneWidget);
  });

  testWidgets('בחירה פעילה: גרירה במגע אינה נחסמת ואינה פותחת תפריט', (
    tester,
  ) async {
    await touchHoldAndReportOuterTapDown(
      tester,
      preserveSelection: true,
      moveBy: const Offset(0, 40),
    );

    expect(
      find.text('העתק'),
      findsNothing,
      reason: 'תנועה מעבר ל-slop לפני הזכייה דוחה את ה-recognizer — גלילה חיה',
    );
  });

  testWidgets('בחירה פעילה: גרירה שמתחילה אחרי הזכייה ממשיכה לגלול', (
    tester,
  ) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppContextMenuRegion(
            shouldPreserveSelectionOnSecondaryTap: (_) => true,
            menuBuilder: (_, _) => [
              AppContextMenuEntry(label: 'העתק', onTap: () {}),
            ],
            child: ListView(
              controller: controller,
              children: const [SizedBox(height: 1200)],
            ),
          ),
        ),
      ),
    );

    final gesture = await tester.createGesture(kind: PointerDeviceKind.touch);
    addTearDown(gesture.removePointer);
    const start = Offset(200, 300);
    await gesture.down(start);
    await tester.pump(const Duration(milliseconds: 150));
    await gesture.moveBy(const Offset(0, -80));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(controller.offset, greaterThan(0));
    expect(find.text('העתק'), findsNothing);
  });
}
