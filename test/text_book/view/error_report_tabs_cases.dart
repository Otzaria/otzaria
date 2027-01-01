part of 'error_report_dialog_test.dart';

void _reportTabTests() {
  group('RegularReportTab', () {
    testWidgets('allows submitting direct report without selected text', (
      tester,
    ) async {
      ErrorReportAction? submittedAction;
      ReportedErrorData? submittedData;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RegularReportTab(
              selectedText: '',
              fontSize: 18,
              directReportTargetLabel: 'אוצריא',
              correctionTemplate: _template,
              onActionSelected: (action, data) {
                submittedAction = action;
                submittedData = data;
              },
              onCancel: () {},
            ),
          ),
        ),
      );

      expect(
        tester
            .widget<ActionButton>(
              find.widgetWithText(ActionButton, 'שלח ישירות לאוצריא'),
            )
            .onPressed,
        isNull,
      );

      await tester.enterText(_proposalField, 'שורה מתוקנת');
      await tester.pumpAndSettle();

      expect(find.text('שלח ישירות לאוצריא'), findsOneWidget);

      await tester.tap(find.text('שלח ישירות לאוצריא'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('שלח דיווח'));
      await tester.pumpAndSettle();

      expect(submittedAction, equals(ErrorReportAction.sendDirect));
      expect(submittedData, isNotNull);
      expect(submittedData!.selectedText, isEmpty);
      expect(submittedData!.correction!.proposedText, 'שורה מתוקנת');
    });

    testWidgets('shows sefaria label for sefaria sourced books', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RegularReportTab(
              selectedText: '',
              fontSize: 18,
              directReportTargetLabel: 'ספריא',
              correctionTemplate: _template,
              onActionSelected: (_, _) {},
              onCancel: () {},
            ),
          ),
        ),
      );

      await tester.enterText(_proposalField, 'שורה מתוקנת');
      await tester.pumpAndSettle();

      expect(find.text('שלח ישירות לספריא'), findsOneWidget);

      await tester.tap(find.text('שלח ישירות לספריא'));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'לחיצה על שלח דיווח תשלח את השגיאה ישירות לספריא. יש לבדוק את תקינות הדיווח לפני השליחה.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('ספריא: הנחיות דיווח, ובלי דיווח חופשי', (tester) async {
      Widget tab({
        required bool isSefariaSource,
        String line = 'שורה לבדיקה',
      }) => MaterialApp(
        home: Scaffold(
          body: RegularReportTab(
            selectedText: 'לבדיקה',
            fontSize: 18,
            directReportTargetLabel: isSefariaSource ? 'ספריא' : 'אוצריא',
            isSefariaSource: isSefariaSource,
            correctionTemplate: buildCorrectionTemplate(line, 'לבדיקה'),
            onActionSelected: (_, _) {},
            onCancel: () {},
          ),
        ),
      );

      await tester.pumpWidget(tab(isSefariaSource: true));
      await tester.pumpAndSettle();
      expect(find.textContaining('הדיווח יישלח לספריא'), findsOneWidget);
      expect(find.text('דיווח חופשי'), findsNothing);

      await tester.pumpWidget(tab(isSefariaSource: false));
      await tester.pumpAndSettle();
      expect(find.textContaining('הדיווח יישלח לספריא'), findsNothing);
      expect(find.text('דיווח חופשי'), findsNothing);
    });

    testWidgets(
      'הודעות העורך אינן מפנות לדיווח חופשי, בשום ספר (issue #7003)',
      (tester) async {
        Widget tab({required bool isSefariaSource}) => MaterialApp(
          home: Scaffold(
            body: RegularReportTab(
              selectedText: 'לבדיקה',
              fontSize: 18,
              directReportTargetLabel: isSefariaSource ? 'ספריא' : 'אוצריא',
              isSefariaSource: isSefariaSource,
              correctionTemplate: _template,
              onActionSelected: (_, _) {},
              onCancel: () {},
            ),
          ),
        );

        // ההודעות מוצגות בשפת הממשק (בבדיקה — אנגלית); בודקים את שתיהן.
        final freeText = find.textContaining(
          RegExp('דיווח חופשי|free-text report', caseSensitive: false),
        );
        for (final isSefariaSource in [true, false]) {
          await tester.pumpWidget(tab(isSefariaSource: isSefariaSource));
          await tester.pumpAndSettle();
          expect(
            find.textContaining(
              RegExp('ההצעה זהה למקור|identical to the original'),
            ),
            findsOneWidget,
          );
          expect(freeText, findsNothing);
        }
      },
    );
  });

  group('RegularReportTab — Ctrl+Enter שולח (#1537)', () {
    const confirmTitle = 'אישור שליחת דיווח';

    Future<List<ErrorReportAction>> pumpTab(WidgetTester tester) async {
      final actions = <ErrorReportAction>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RegularReportTab(
              selectedText: 'טקסט לבדיקה',
              fontSize: 18,
              directReportTargetLabel: 'אוצריא',
              correctionTemplate: _template,
              onActionSelected: (action, _) => actions.add(action),
              onCancel: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return actions;
    }

    Future<void> pressWith(
      WidgetTester tester,
      LogicalKeyboardKey modifier,
    ) async {
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(modifier);
      await tester.pumpAndSettle();
    }

    testWidgets('Ctrl+Enter מפעיל את השליחה הישירה', (tester) async {
      ShortcutHelper.isMacForTesting = false;
      addTearDown(() => ShortcutHelper.isMacForTesting = null);
      final actions = await pumpTab(tester);

      await tester.enterText(_proposalField, 'שורה מתוקנת');
      await tester.pumpAndSettle();
      await pressWith(tester, LogicalKeyboardKey.controlLeft);

      expect(find.text(confirmTitle), findsOneWidget);
      await tester.tap(find.text('שלח דיווח'));
      await tester.pumpAndSettle();
      expect(actions, [ErrorReportAction.sendDirect]);
    });

    testWidgets('ב-Mac Cmd+Enter מפעיל את השליחה', (tester) async {
      ShortcutHelper.isMacForTesting = true;
      addTearDown(() => ShortcutHelper.isMacForTesting = null);
      await pumpTab(tester);

      await tester.enterText(_proposalField, 'שורה מתוקנת');
      await tester.pumpAndSettle();
      await pressWith(tester, LogicalKeyboardKey.metaLeft);

      expect(find.text(confirmTitle), findsOneWidget);
    });

    testWidgets('בלי הצעה ששונתה Ctrl+Enter לא עושה כלום', (tester) async {
      ShortcutHelper.isMacForTesting = false;
      addTearDown(() => ShortcutHelper.isMacForTesting = null);
      final actions = await pumpTab(tester);

      await pressWith(tester, LogicalKeyboardKey.controlLeft);

      expect(find.text(confirmTitle), findsNothing);
      expect(actions, isEmpty);
    });

    testWidgets('Enter רגיל בשדה הפירוט לא שולח', (tester) async {
      ShortcutHelper.isMacForTesting = false;
      addTearDown(() => ShortcutHelper.isMacForTesting = null);
      final actions = await pumpTab(tester);

      await tester.enterText(find.byType(TextField).first, 'פירוט הטעות');
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(find.text(confirmTitle), findsNothing);
      expect(actions, isEmpty);
    });
  });

  group('RegularReportTab — באנר תיקון עצמי לספרי דיקטה', () {
    const bannerText = 'לחץ כאן על מנת לתקן את הספר בעצמך';

    Future<bool> pumpTab(
      WidgetTester tester, {
      required bool isDictaSource,
    }) async {
      bool cancelled = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RegularReportTab(
              selectedText: 'קטע עם טעות',
              fontSize: 18,
              directReportTargetLabel: 'אוצריא',
              bookTitle: 'ספר בדיקה',
              isDictaSource: isDictaSource,
              onActionSelected: (_, _) {},
              onCancel: () => cancelled = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return cancelled;
    }

    testWidgets('shows the banner for dicta books in online mode', (
      tester,
    ) async {
      await pumpTab(tester, isDictaSource: true);

      expect(find.text(bannerText), findsOneWidget);
    });

    testWidgets('hides the banner for non-dicta books', (tester) async {
      await pumpTab(tester, isDictaSource: false);

      expect(find.text(bannerText), findsNothing);
    });

    testWidgets('hides the banner in offline mode', (tester) async {
      await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, true);
      addTearDown(
        () => Settings.setValue<bool>(SettingsRepository.keyOfflineMode, false),
      );

      await pumpTab(tester, isDictaSource: true);

      expect(find.text(bannerText), findsNothing);
    });

    testWidgets('closes the report form when the edit page opens', (
      tester,
    ) async {
      final previousLauncher = UrlLauncherPlatform.instance;
      UrlLauncherPlatform.instance = _SucceedingUrlLauncher();
      addTearDown(() => UrlLauncherPlatform.instance = previousLauncher);

      bool cancelled = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RegularReportTab(
              selectedText: 'קטע עם טעות',
              fontSize: 18,
              directReportTargetLabel: 'אוצריא',
              bookTitle: 'ספר בדיקה',
              isDictaSource: true,
              onActionSelected: (_, _) {},
              onCancel: () => cancelled = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text(bannerText));
      await tester.pumpAndSettle();

      // עמוד העריכה נפתח — הטופס נסגר דרך onCancel
      expect(cancelled, isTrue);
    });

    testWidgets('keeps the form open when the edit page fails to open', (
      tester,
    ) async {
      final previousLauncher = UrlLauncherPlatform.instance;
      UrlLauncherPlatform.instance = _FailingUrlLauncher();
      addTearDown(() => UrlLauncherPlatform.instance = previousLauncher);

      await pumpTab(tester, isDictaSource: true);
      await tester.tap(find.text(bannerText));
      await tester.pumpAndSettle();

      // הפתיחה נכשלה — הבאנר עדיין מוצג והטופס נשאר פתוח
      expect(find.text(bannerText), findsOneWidget);
    });
  });

  group('TabbedReportDialog — מסך צר', () {
    // רגרסיה: ב-405×800 (פלאפון בלנדסקייפ) הצירוף minWidth=400 + maxWidth=screen*0.6
    // יצר BoxConstraints לא-נורמליזיים (400<=w<=243) וזרק חריגה.
    testWidgets('לא קורס במסך צר (405 רוחב)', (tester) async {
      tester.view.physicalSize = const Size(405, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () {
                  showDialog<void>(
                    context: ctx,
                    builder: (_) => TabbedReportDialog(
                      selectedText: 'טקסט',
                      fontSize: 18,
                      bookTitle: 'ספר בדיקה',
                      currentLineNumber: 0,
                      directReportTargetLabel: 'אוצריא',
                    ),
                  );
                },
                child: const Text('פתח'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('פתח'));
      await tester.pumpAndSettle();

      expect(
        tester.takeException(),
        isNull,
        reason:
            'במסך צר (405px) הקונסטריינטים חייבים להישאר נורמליזיים: '
            'minWidth ≤ maxWidth.',
      );
      expect(find.text('דיווח על טעות בספר'), findsOneWidget);
    });

    testWidgets('במסך רחב נשארת ההתנהגות המקורית (~60% מהרוחב)', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () {
                  showDialog<void>(
                    context: ctx,
                    builder: (_) => TabbedReportDialog(
                      selectedText: 'טקסט',
                      fontSize: 18,
                      bookTitle: 'ספר בדיקה',
                      currentLineNumber: 0,
                      directReportTargetLabel: 'אוצריא',
                    ),
                  );
                },
                child: const Text('פתח'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('פתח'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('דיווח על טעות בספר'), findsOneWidget);
    });

    Future<double> dialogHeightOn(WidgetTester tester, Size size) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showDialog<void>(
                  context: ctx,
                  builder: (_) => TabbedReportDialog(
                    selectedText: 'טקסט',
                    fontSize: 18,
                    bookTitle: 'ספר בדיקה',
                    currentLineNumber: 0,
                    directReportTargetLabel: 'אוצריא',
                    correctionTemplate: buildCorrectionTemplate(
                      'שורה לבדיקה',
                      'לבדיקה',
                    ),
                  ),
                ),
                child: const Text('פתח'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('פתח'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      return tester
          .getSize(
            find
                .descendant(
                  of: find.byType(Dialog),
                  matching: find.byType(Material),
                )
                .first,
          )
          .height;
    }

    testWidgets('במסך נמוך הדיאלוג לא נחתך ל-70% מהגובה', (tester) async {
      final height = await dialogHeightOn(tester, const Size(1200, 700));
      expect(height, greaterThan(700 * 0.7));
      expect(height, lessThanOrEqualTo(700));
    });

    testWidgets('במסך גבוה הדיאלוג נשאר 70% מהגובה', (tester) async {
      final height = await dialogHeightOn(tester, const Size(1200, 1200));
      expect(height, closeTo(1200 * 0.7, 1));
    });
  });
}
