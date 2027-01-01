part of 'error_report_dialog_test.dart';

void _submitAndCloseTests() {
  test('surrogate בודד בשדות החופשיים מוחלף ב-U+FFFD, וה-digest מחושב', () {
    final report = ErrorReportHelper.buildDirectReport(
      senderEmail: 'user@example.com',
      reportData: ReportedErrorData(
        selectedText: 'א\uD83D',
        errorDetails: 'פירוט \uDE00',
        correction: _reportFix,
      ),
      bookTitle: 'ספר',
      currentRef: 'א',
      bookDetails: const {},
      lineNumber: 1,
      contextText: 'הקשר\uD83D',
      libraryVersion: '27',
      source: _reportSource,
    );

    expect(report.selectedText, 'א�');
    expect(report.errorDetails, 'פירוט �');
    expect(report.contextText, 'הקשר�');
    expect(report.contentDigest, hasLength(64));
  });

  test('אין דיווח חופשי (#7003): הצעת תיקון בלי הצעה (null) נדחית', () {
    const line = 'א ב ג';
    ReportedErrorData data(TextCorrection? correction) => ReportedErrorData(
      selectedText: 'ב',
      errorDetails: 'יש כאן טעות',
      correction: correction,
    );
    DirectErrorReport build(ReportedErrorData reportData) =>
        ErrorReportHelper.buildDirectReport(
          senderEmail: 'user@example.com',
          reportData: reportData,
          bookTitle: 'ספר',
          currentRef: 'א',
          bookDetails: const {},
          lineNumber: 1,
          contextText: line,
          libraryVersion: '27',
          source: ReportSourceSnapshot(
            bookId: 1,
            lineIndex: 0,
            heRef: null,
            originalLine: line,
          ),
        );

    expect(
      () => build(
        data(TextCorrection.wholeLine(originalLine: line, proposedText: null)),
      ),
      throwsArgumentError,
    );
    expect(() => build(data(null)), throwsArgumentError);
  });

  test('created_at של דיווח חדש נשלח ב-UTC עם Z', () {
    final report = ErrorReportHelper.buildDirectReport(
      senderEmail: 'user@example.com',
      reportData: ReportedErrorData(
        selectedText: 'א',
        errorDetails: 'ב',
        correction: _reportFix,
      ),
      bookTitle: 'ספר',
      currentRef: 'א',
      bookDetails: const {},
      lineNumber: 1,
      contextText: '',
      libraryVersion: '27',
      source: _reportSource,
    );

    final createdAt = report.toApiPayload()['created_at'] as String;
    expect(createdAt, endsWith('Z'));
    expect(DateTime.parse(createdAt).isUtc, isTrue);
  });
  group('שדות תצוגה ארוכים — מקוצרים לתקרות האתר, שדות מדויקים לא', () {
    ReportSourceSnapshot source(String line) => ReportSourceSnapshot(
      bookId: 1,
      lineIndex: 0,
      heRef: null,
      originalLine: line,
    );

    test('selected/context/title/ref/subject מקוצרים; correction שלם', () {
      final line = 'א' * 15000;
      final report = ErrorReportHelper.buildDirectReport(
        senderEmail: 'user@example.com',
        reportData: ReportedErrorData(
          selectedText: line,
          errorDetails: 'פירוט',
          correction: TextCorrection.wholeLine(
            originalLine: line,
            proposedText: 'ב' * 15000,
          ),
        ),
        bookTitle: 'ס' * 400,
        currentRef: 'ר' * 400,
        bookDetails: const {},
        lineNumber: 1,
        contextText: 'ה' * 25000,
        libraryVersion: '27',
        source: source(line),
      );

      final payload = report.toApiPayload();
      expect((payload['selected_text'] as String).length, 10000);
      expect(payload['selected_text'], endsWith('…'));
      expect((payload['context_text'] as String).length, 20000);
      expect((payload['book_title'] as String).length, 300);
      expect((payload['current_ref'] as String).length, 300);
      expect((payload['subject'] as String).length, lessThanOrEqualTo(500));
      expect(payload['error_details'], startsWith('פירוט'));
      final correction = payload['correction'] as Map<String, dynamic>;
      expect(correction['original_line'], line);
      expect(correction['proposed_text'], 'ב' * 15000);
      expect(payload['content_digest'], report.contentDigest);
    });

    test('קיצור לא חוצה זוג surrogate', () {
      final report = ErrorReportHelper.buildDirectReport(
        senderEmail: 'user@example.com',
        reportData: ReportedErrorData(
          selectedText: '${'א' * 9998}😀😀',
          errorDetails: '',
          correction: _reportFix,
        ),
        bookTitle: 'ספר',
        currentRef: 'א',
        bookDetails: const {},
        lineNumber: 1,
        contextText: '',
        libraryVersion: '27',
        source: _reportSource,
      );

      expect(report.selectedText, '${'א' * 9998}…');
      expect(hasLoneSurrogate(report.selectedText), isFalse);
    });

    test('ערך בתוך התקרה נשאר כלשונו', () {
      final text = 'א' * 10000;
      final report = ErrorReportHelper.buildDirectReport(
        senderEmail: 'user@example.com',
        reportData: ReportedErrorData(
          selectedText: text,
          errorDetails: '',
          correction: _reportFix,
        ),
        bookTitle: 'ספר',
        currentRef: 'א',
        bookDetails: const {},
        lineNumber: 1,
        contextText: '',
        libraryVersion: '27',
        source: _reportSource,
      );
      expect(report.selectedText, text);
    });
  });

  // בספר שהדיווח עליו לא מגיע לתיבת אוצריא (ספריא) אין עורך תיקון, והטופס קצר;
  // בגובה המלא רוב הדיאלוג נשאר ריק (issue #1599).
  group('גובה דיאלוג הדיווח', () {
    Future<double> dialogHeight(
      WidgetTester tester, {
      TextCorrection? correctionTemplate,
    }) async {
      tester.view.physicalSize = const Size(1920, 1020);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showDialog<void>(
                  context: ctx,
                  builder: (_) => TabbedReportDialog(
                    selectedText: List.filled(60, 'מילה ארוכה').join(' '),
                    fontSize: 18,
                    bookTitle: 'ספר בדיקה',
                    currentLineNumber: 0,
                    directReportTargetLabel: 'ספריא',
                    correctionTemplate: correctionTemplate,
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
      return tester.getSize(find.byType(RegularReportTab)).height;
    }

    testWidgets('אין לשונית דיווח דרך קו אוצריא (issue #3615)', (tester) async {
      await dialogHeight(tester);

      expect(find.byType(TabBar), findsNothing);
      expect(find.textContaining('קו אוצריא'), findsNothing);
      expect(find.byType(RegularReportTab), findsOneWidget);
    });

    testWidgets('טופס עם עורך תיקון נשאר בגובה הנוח', (tester) async {
      final height = await dialogHeight(
        tester,
        correctionTemplate: buildCorrectionTemplate('שורה לבדיקה', 'לבדיקה'),
      );

      expect(height, greaterThan(560));
    });
  });

  group('TabbedReportDialog — סגירה (DD-08)', () {
    Future<void> open(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showDialog<void>(
                  context: ctx,
                  builder: (_) => const TabbedReportDialog(
                    selectedText: 'קטע',
                    fontSize: 18,
                    bookTitle: 'ספר בדיקה',
                    currentLineNumber: 1,
                    directReportTargetLabel: 'אוצריא',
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
    }

    final details = find.byKey(const ValueKey('report-details-field'));

    testWidgets('Escape סוגר טופס ריק', (tester) async {
      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(TabbedReportDialog), findsNothing);
    });

    testWidgets('עם טקסט Escape שואל ו"המשך לערוך" שומר את הטקסט', (
      tester,
    ) async {
      await open(tester);
      await tester.enterText(details, 'פירוט הטעות');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('לסגור בלי לשמור?'), findsOneWidget);
      await tester.tap(find.text('המשך לערוך'));
      await tester.pumpAndSettle();
      expect(find.byType(TabbedReportDialog), findsOneWidget);
      expect(find.text('פירוט הטעות'), findsOneWidget);
    });

    testWidgets('עם טקסט X וכפתור היציאה שואלים לפני הסגירה', (tester) async {
      await open(tester);
      await tester.enterText(details, 'פירוט הטעות');
      await tester.pump();
      await tester.tap(find.byTooltip('סגור'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('המשך לערוך'));
      await tester.pumpAndSettle();
      final close = find.byKey(const ValueKey('book-report-save-draft'));
      await tester.ensureVisible(close);
      await tester.tap(close);
      await tester.pumpAndSettle();
      expect(find.text('לסגור בלי לשמור?'), findsOneWidget);
      await tester.tap(find.text('סגור בלי לשמור'));
      await tester.pumpAndSettle();
      expect(find.byType(TabbedReportDialog), findsNothing);
    });

    testWidgets('מעבר לתיקון עצמי בדיקטה סוגר בלי לשאול, גם עם טקסט', (
      tester,
    ) async {
      final previousLauncher = UrlLauncherPlatform.instance;
      UrlLauncherPlatform.instance = _SucceedingUrlLauncher();
      addTearDown(() => UrlLauncherPlatform.instance = previousLauncher);
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showDialog<void>(
                  context: ctx,
                  builder: (_) => const TabbedReportDialog(
                    selectedText: 'קטע',
                    fontSize: 18,
                    bookTitle: 'ספר בדיקה',
                    currentLineNumber: 1,
                    directReportTargetLabel: 'אוצריא',
                    isDictaSource: true,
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
      await tester.enterText(details, 'פירוט הטעות');
      await tester.pump();

      await tester.tap(find.text('לחץ כאן על מנת לתקן את הספר בעצמך'));
      await tester.pumpAndSettle();

      expect(find.text('לסגור בלי לשמור?'), findsNothing);
      expect(find.byType(TabbedReportDialog), findsNothing);
    });
  });
}
