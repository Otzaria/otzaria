import 'package:flutter/material.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/messages/report_messages.dart';
import 'package:otzaria/text_book/view/error_report_dialog.dart';
import 'package:otzaria/text_book/view/text_correction_editor.dart';
import 'package:otzaria/theme/app_fonts.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';

import '../../test_helpers/memory_cache_provider.dart';

const _line = '(א) <big>בְּ</big>רֵאשִׁ֖ית בָּרָ֣א אֱלֹהִ֑ים';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    // שמירה בתור דורשת כתובת לחזרה; כאן היא כבר שמורה.
    await Settings.setValue<String>(
      SettingsRepository.keyErrorReportSenderEmail,
      'reader@example.com',
    );
  });

  group('מיפוי הבחירה לשורה הגולמית', () {
    test('מופע יחיד ומדויק ממופה ל-offsets ב-UTF-16', () {
      final template = buildCorrectionTemplate(_line, 'אֱלֹהִ֑ים');
      expect(template.hasSelection, isTrue);
      expect(template.originalSelection, 'אֱלֹהִ֑ים');
      expect(
        _line.substring(template.selectionStart!, template.selectionEnd!),
        'אֱלֹהִ֑ים',
      );
    });

    test('טקסט מוצג בלי ניקוד אינו נמצא בגולמי — השורה כולה, בלי ניחוש', () {
      final template = buildCorrectionTemplate(_line, 'אלהים');
      expect(template.hasSelection, isFalse);
      expect(template.target, _line);
    });

    test('מופע חוזר בשורה — השורה כולה', () {
      final template = buildCorrectionTemplate('את ואת את', 'את');
      expect(template.hasSelection, isFalse);
    });

    test('מופע יחיד בגולמי אך כפול בתצוגה בלי ניקוד — השורה כולה', () {
      // בתצוגה בלי ניקוד שני המופעים נראים "אלהים"; אולי סומן הראשון.
      final template = buildCorrectionTemplate('אֱלֹהִים ברא אלהים', 'אלהים');
      expect(template.hasSelection, isFalse);
    });

    test('מופע יחיד בגולמי שנמצא בתוך תגית HTML — השורה כולה', () {
      final template = buildCorrectionTemplate(
        '<span title="אלהים">אֱלֹהִים</span>',
        'אלהים',
      );
      expect(template.hasSelection, isFalse);
    });

    test('בחירה שחוצה תגית HTML — השורה כולה', () {
      expect(
        buildCorrectionTemplate(_line, 'בְּרֵאשִׁ֖ית').hasSelection,
        isFalse,
      );
    });

    test('בחירה עם רווחים בקצוות נמצאת לפי הגרסה המקוצצת', () {
      final template = buildCorrectionTemplate(_line, ' בָּרָ֣א ');
      expect(template.originalSelection, anyOf(' בָּרָ֣א ', 'בָּרָ֣א'));
    });

    test('שורה מה-DB שאינה זהה לשורה המוצגת נפסלת', () {
      const snapshot = ReportSourceSnapshot(
        bookId: 1,
        lineIndex: 1,
        heRef: null,
        originalLine: 'גולמי',
      );
      expect(
        ErrorReportHelper.isSourceConsistentWithContent(snapshot, [
          'א',
          'גולמי',
        ]),
        isTrue,
      );
      expect(
        ErrorReportHelper.isSourceConsistentWithContent(snapshot, [
          'א',
          'מעובד',
        ]),
        isFalse,
      );
      expect(
        ErrorReportHelper.isSourceConsistentWithContent(snapshot, ['א']),
        isFalse,
      );
    });

    for (final original in [
      '<span title="a > מילה">&#1502;ילה</span>',
      '<!-- a > מילה -->&#1502;ילה',
      "<span title='a > מילה'>&#1502;ילה</span>",
    ]) {
      test('מופע בתוך סימון אינו נבחר לתיקון: $original', () {
        final correction = buildCorrectionTemplate(original, 'מילה');
        expect(correction.hasSelection, isFalse);
        expect(correction.originalLine, original);
      });
    }

    for (final (original, selected) in const [
      ('&amp;amp;', '&amp;'),
      ('&#1488; &#35;1488;', '#1488;'),
      ('&#x05D0; &#35;x05D0;', '#x05D0;'),
      ('<b>&amp;amp;</b>', '&amp;'),
    ]) {
      test('לעולם לא נבחר חלק מישות מקודדת: $original', () {
        final correction = buildCorrectionTemplate(original, selected);
        expect(correction.hasSelection, isFalse);
        expect(correction.originalLine, original);
        expect(correction.target, original);
        final proposal = correction.withProposedText('תקין');
        final restored = TextCorrection.fromJson(proposal.toJson())!;
        expect(restored.originalLine, original);
        expect(restored.target, original);
        expect(restored.hasSelection, isFalse);
        expect(restored.proposedText, 'תקין');
      });
    }
  });

  group('computeTextDiff', () {
    test('long insertions and deletions preserve every token', () {
      final text = List.filled(1000, 'בְּרֵאשִׁית  ').join();
      expect(computeTextDiff('', text), [
        TextDiffSegment(TextDiffOp.added, text),
      ]);
      expect(computeTextDiff(text, ''), [
        TextDiffSegment(TextDiffOp.removed, text),
      ]);
    });

    test('flushes equal, removed and added runs at their boundaries', () {
      expect(computeTextDiff('א ב ג', 'א ד ג'), [
        const TextDiffSegment(TextDiffOp.equal, 'א '),
        const TextDiffSegment(TextDiffOp.removed, 'ב'),
        const TextDiffSegment(TextDiffOp.added, 'ד'),
        const TextDiffSegment(TextDiffOp.equal, ' ג'),
      ]);
      expect(computeTextDiff('', ''), isEmpty);
    });
    test('שינוי ניקוד במילה אחת מסומן כמילה שלמה', () {
      expect(computeTextDiff('בָּרָא אֱלֹהִים את', 'בָּרָא אֱלֹקִים את'), [
        const TextDiffSegment(TextDiffOp.equal, 'בָּרָא '),
        const TextDiffSegment(TextDiffOp.removed, 'אֱלֹהִים'),
        const TextDiffSegment(TextDiffOp.added, 'אֱלֹקִים'),
        const TextDiffSegment(TextDiffOp.equal, ' את'),
      ]);
    });

    test('מחיקה מלאה', () {
      expect(computeTextDiff('מילה', ''), [
        const TextDiffSegment(TextDiffOp.removed, 'מילה'),
      ]);
    });

    test('הוספת רווח נגרר מוצגת', () {
      expect(computeTextDiff('טקסט', 'טקסט '), [
        const TextDiffSegment(TextDiffOp.equal, 'טקסט'),
        const TextDiffSegment(TextDiffOp.added, ' '),
      ]);
    });

    test('שחזור שני הצדדים מהסגמנטים', () {
      const before = 'א ב ג ד ה';
      const after = 'א ג ד ו ה ז';
      final segments = computeTextDiff(before, after);
      String join(TextDiffOp skip) =>
          segments.where((s) => s.op != skip).map((s) => s.text).join();
      expect(join(TextDiffOp.added), before);
      expect(join(TextDiffOp.removed), after);
    });
  });

  group('evaluateCorrectionDraft', () {
    final original = TextCorrection.selection(
      originalLine: 'א ב ג',
      start: 2,
      end: 3,
    );

    test('[T3] מחיקה = ""', () {
      expect(
        evaluateCorrectionDraft(
          original: original,
          mode: ProposalMode.delete,
          editedText: 'x',
        ).correction.proposedText,
        '',
      );
    });

    test('הצעה זהה למקור חסומה', () {
      final draft = evaluateCorrectionDraft(
        original: original,
        mode: ProposalMode.replace,
        editedText: 'ב',
      );
      expect(draft.isValid, isFalse);
      expect(draft.error, ReportMessages.proposalIdentical);
    });

    test('הצעה מעל התקרה חסומה ואינה נחתכת', () {
      final long = 'א' * (TextCorrection.maxTextLength + 1);
      final draft = evaluateCorrectionDraft(
        original: original,
        mode: ProposalMode.replace,
        editedText: long,
      );
      expect(draft.isValid, isFalse);
      expect(draft.correction.proposedText, long);
    });

    test('surrogate בודד בהצעה או במקור חוסם, בלי לשנות את הטקסט', () {
      final draft = evaluateCorrectionDraft(
        original: original,
        mode: ProposalMode.replace,
        editedText: 'ב\uD83D',
      );
      expect(draft.error, ReportMessages.invalidCharacters);
      expect(draft.correction.proposedText, 'ב\uD83D');

      final brokenLine = evaluateCorrectionDraft(
        original: TextCorrection.wholeLine(originalLine: 'א\uDE00'),
        mode: ProposalMode.replace,
        editedText: 'אב',
      );
      expect(brokenLine.error, ReportMessages.invalidCharacters);
    });

    test('ההודעות אינן מפנות לדיווח חופשי (issue #7003)', () {
      TextCorrectionDraft draft(String text) => evaluateCorrectionDraft(
        original: original,
        mode: ProposalMode.replace,
        editedText: text,
      );
      expect(draft(original.target).error, ReportMessages.proposalIdentical);
      expect(draft('ב\uD83D').error, ReportMessages.invalidCharacters);
      for (final message in [
        ReportMessages.proposalIdentical,
        ReportMessages.invalidCharacters,
      ]) {
        expect(message, isNot(contains('דיווח חופשי')));
      }
    });
  });

  group('RegularReportTab — מסלול הצעת תיקון', () {
    Future<List<(ErrorReportAction, ReportedErrorData)>> pumpTab(
      WidgetTester tester, {
      TextCorrection? template,
      String selectedText = 'אֱלֹהִ֑ים',
      SettingsLanguage language = SettingsLanguage.hebrew,
      Future<String?> Function(ReportedErrorData)? validate,
    }) async {
      final submissions = <(ErrorReportAction, ReportedErrorData)>[];
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => SettingsTextScope(
            language: language,
            child: child!,
          ),
          home: Scaffold(
            body: RegularReportTab(
              selectedText: selectedText,
              fontSize: 18,
              directReportTargetLabel: 'אוצריא',
              correctionTemplate:
                  template ?? buildCorrectionTemplate(_line, 'אֱלֹהִ֑ים'),
              validateBeforeSubmit: validate,
              onActionSelected: (action, data) =>
                  submissions.add((action, data)),
              onCancel: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return submissions;
    }

    Finder proposalField() => find.descendant(
      of: find.byKey(const ValueKey('correction-proposal-field')),
      matching: find.byType(TextField),
    );

    Future<ReportedErrorData> saveForLater(
      WidgetTester tester,
      List<(ErrorReportAction, ReportedErrorData)> submissions,
    ) async {
      await tester.tap(find.text('שמור לשליחה מאוחרת'));
      await tester.pumpAndSettle();
      expect(submissions.last.$1, ErrorReportAction.saveForLater);
      return submissions.last.$2;
    }

    testWidgets('[T2] שדה העריכה טעון מראש, והמקור מוצג בנפרד', (tester) async {
      await pumpTab(tester);

      expect(find.text('דיווח חופשי'), findsNothing);
      expect(
        tester.widget<TextField>(proposalField()).controller!.text,
        'אֱלֹהִ֑ים',
      );
      await tester.tap(find.text('קוד מקור'));
      await tester.pumpAndSettle();
      final original = tester.widget<Text>(
        find.descendant(
          of: find.byKey(const ValueKey('correction-original')),
          matching: find.byType(Text),
        ),
      );
      expect(original.textSpan!.toPlainText(), _line);
    });

    testWidgets('[T2] עריכה אינה משנה את המקור, ומציגה diff', (tester) async {
      final submissions = await pumpTab(tester);

      await tester.enterText(proposalField(), 'אֱלֹקִ֑ים');
      await tester.pumpAndSettle();
      await tester.tap(find.text('קוד מקור'));
      await tester.pumpAndSettle();

      final original = tester.widget<Text>(
        find.descendant(
          of: find.byKey(const ValueKey('correction-original')),
          matching: find.byType(Text),
        ),
      );
      expect(original.textSpan!.toPlainText(), _line);
      expect(find.byKey(const ValueKey('correction-diff')), findsOneWidget);

      final data = await saveForLater(tester, submissions);
      expect(data.correction!.originalLine, _line);
      expect(data.correction!.originalSelection, 'אֱלֹהִ֑ים');
      expect(data.correction!.proposedText, 'אֱלֹקִ֑ים');
    });

    testWidgets('הצעה זהה למקור חוסמת שליחה עם הודעה', (tester) async {
      await pumpTab(tester);

      expect(find.text(ReportMessages.proposalIdentical), findsOneWidget);
      expect(
        tester
            .widget<ActionButton>(
              find.widgetWithText(ActionButton, 'שמור לשליחה מאוחרת'),
            )
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<ActionButton>(
              find.widgetWithText(ActionButton, 'שלח ישירות לאוצריא'),
            )
            .onPressed,
        isNull,
      );
    });

    testWidgets('[T3] "מחיקת הקטע" שולח ""; אין אפשרות "ללא הצעה"', (
      tester,
    ) async {
      final submissions = await pumpTab(tester);

      await tester.tap(find.text('מחיקת הקטע'));
      await tester.pumpAndSettle();
      expect(proposalField(), findsNothing);
      expect(
        (await saveForLater(tester, submissions)).correction!.proposedText,
        '',
      );

      // הצעת תיקון בלי הצעה היא דיווח חופשי — אין לה מצב נפרד.
      expect(find.text('ללא הצעה'), findsNothing);
    });

    testWidgets('חריגה מהתקרה מציגה הודעה וחוסמת, בלי לחתוך', (tester) async {
      await pumpTab(tester);
      final long = 'א' * (TextCorrection.maxTextLength + 1);

      await tester.enterText(proposalField(), long);
      await tester.pumpAndSettle();

      expect(
        find.text(ReportMessages.proposalTooLong(TextCorrection.maxTextLength)),
        findsOneWidget,
      );
      expect(
        tester
            .widget<ActionButton>(
              find.widgetWithText(ActionButton, 'שמור לשליחה מאוחרת'),
            )
            .onPressed,
        isNull,
      );
      expect(tester.widget<TextField>(proposalField()).controller!.text, long);
    });

    testWidgets('English validation blocks unchanged and oversized proposals', (
      tester,
    ) async {
      final submissions = await pumpTab(
        tester,
        language: SettingsLanguage.english,
      );
      void expectDeliveryBlocked() {
        for (final label in [
          'Save for later sending',
          'Send directly to Otzaria',
        ]) {
          expect(
            tester
                .widget<ActionButton>(find.widgetWithText(ActionButton, label))
                .onPressed,
            isNull,
          );
        }
        expect(submissions, isEmpty);
      }

      expect(
        find.text(
          'The proposal is identical to the original. Change the text or '
          'select Delete passage.',
        ),
        findsOneWidget,
      );
      expectDeliveryBlocked();

      final long = 'א' * (TextCorrection.maxTextLength + 1);
      await tester.enterText(proposalField(), long);
      await tester.pumpAndSettle();

      expect(
        find.text(
          'The proposal is too long (over 20000 characters). Shorten it; '
          'it will not be truncated.',
        ),
        findsOneWidget,
      );
      expectDeliveryBlocked();
      expect(tester.widget<TextField>(proposalField()).controller!.text, long);
    });

    testWidgets('בחירה שלא אותרה — עריכת השורה כולה עם הסבר', (tester) async {
      final submissions = await pumpTab(
        tester,
        template: buildCorrectionTemplate(_line, 'אלהים'),
        selectedText: 'אלהים',
      );

      expect(
        find.text(ReportMessages.correctionWholeLineNotice),
        findsOneWidget,
      );
      expect(tester.widget<TextField>(proposalField()).controller!.text, _line);

      await tester.enterText(proposalField(), '$_line.');
      await tester.pumpAndSettle();
      final data = await saveForLater(tester, submissions);
      expect(data.correction!.originalSelection, isNull);
      expect(data.correction!.proposedText, '$_line.');
    });

    testWidgets('דיווח גדול מדי: הדיאלוג לא נסגר וההצעה נשארת בשדה', (
      tester,
    ) async {
      final submissions = await pumpTab(
        tester,
        validate: (_) async => ReportMessages.bodyTooLarge(256),
      );
      await tester.enterText(proposalField(), 'אֱלֹקִ֑ים');
      await tester.pumpAndSettle();

      await tester.tap(find.text('שמור לשליחה מאוחרת'));
      await tester.pumpAndSettle();

      expect(submissions, isEmpty);
      expect(
        tester.widget<TextField>(proposalField()).controller!.text,
        'אֱלֹקִ֑ים',
      );
    });
  });

  group('TextCorrectionEditor — עריכת דיווח שמור (#1767)', () {
    Future<List<TextCorrectionDraft>> pumpRestored(
      WidgetTester tester,
      String? proposedText,
    ) async {
      final drafts = <TextCorrectionDraft>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: TextCorrectionEditor(
                original: buildCorrectionTemplate(
                  _line,
                  'אֱלֹהִ֑ים',
                ).withProposedText(proposedText),
                restoreProposal: true,
                fontSize: 18,
                onChanged: drafts.add,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return drafts;
    }

    Finder proposalField() => find.descendant(
      of: find.byKey(const ValueKey('correction-proposal-field')),
      matching: find.byType(TextField),
    );

    testWidgets('נטען מההצעה השמורה ומציג את ה-diff', (tester) async {
      final drafts = await pumpRestored(tester, 'אֱלֹקִ֑ים');

      expect(
        tester.widget<TextField>(proposalField()).controller!.text,
        'אֱלֹקִ֑ים',
      );
      expect(find.byKey(const ValueKey('correction-diff')), findsOneWidget);
      expect(drafts.last.correction.proposedText, 'אֱלֹקִ֑ים');
    });

    testWidgets('גופן ההצעה נקבע לפי הטעמים בשדה העריכה', (tester) async {
      final previous = Settings.getValue<String>(
        SettingsRepository.keyFontFamily,
      );
      await Settings.setValue<String>(
        SettingsRepository.keyFontFamily,
        'Rubik',
      );
      addTearDown(
        () => Settings.setValue<String>(
          SettingsRepository.keyFontFamily,
          previous ?? AppFonts.defaultFont,
        ),
      );
      await pumpRestored(tester, 'אלהים');
      expect(
        tester.widget<TextField>(proposalField()).style?.fontFamily,
        'Rubik',
      );

      await tester.enterText(proposalField(), 'אֱלֹקִ֑ים');
      await tester.pump();
      expect(
        tester.widget<TextField>(proposalField()).style?.fontFamily,
        AppFonts.defaultFont,
      );
    });

    testWidgets('מחיקה שמורה נפתחת במצב מחיקה', (tester) async {
      final drafts = await pumpRestored(tester, '');

      expect(proposalField(), findsNothing);
      expect(drafts.last.correction.proposedText, '');
    });

    testWidgets('"ללא הצעה" שמור מגרסה קודמת נפתח בעריכת טקסט', (tester) async {
      final drafts = await pumpRestored(tester, null);

      expect(proposalField(), findsOneWidget);
      expect(drafts.last.hasProposal, isTrue);
      expect(drafts.last.isValid, isFalse, reason: 'זהה למקור עד שמשנים');
    });
  });

  group('תצוגה כמו בספר (#1980)', () {
    test('סימון היעד עוטף רק טקסט, והתגיות נשארות מאוזנות', () {
      const html = 'א <sup>ב ג</sup> ד';
      expect(
        markTargetInHtml(html, html.indexOf('ב'), html.indexOf('ג') + 1),
        'א <sup><correction-target>ב ג</correction-target></sup> ד',
      );
      expect(
        markTargetInHtml('<b title="a>b">x</b> y', 0, 22),
        '<b title="a>b"><correction-target>x</correction-target></b>'
        '<correction-target> y</correction-target>',
      );
    });

    test('הבדל בטקסט בתוך תגית מסומן בלי לגעת בתגית', () {
      expect(
        correctionDiffHtml(
          before: 'ב',
          after: 'ג',
          contextBefore: 'א <sup>',
          contextAfter: '</sup>',
        ),
        'א <sup><correction-removed>ב</correction-removed>'
        '<correction-added>ג</correction-added></sup>',
      );
    });

    test('שינוי שנוגע בתגית או בישות אינו מרונדר', () {
      expect(correctionDiffHtml(before: '<b>א</b>', after: '<i>א</i>'), isNull);
      expect(
        correctionDiffHtml(
          before: '<span class="a">א</span>',
          after: '<span class="b">א</span>',
        ),
        isNull,
      );
      expect(correctionDiffHtml(before: 'א &amp; ב', after: 'א & ב'), isNull);
    });

    test('שינוי רווחים בלבד אינו מרונדר — הרינדור מכווץ אותו', () {
      expect(correctionDiffHtml(before: 'א ב', after: 'א  ב'), isNull);
      expect(correctionDiffHtml(before: 'א ב', after: 'א\nב'), isNull);
    });

    test('בחירה שחותכת ישות מסמנת את השורה כולה', () {
      expect(
        markTargetInHtml('x &amp;amp; y', 0, 4),
        '<correction-target>x &amp;amp; y</correction-target>',
      );
    });

    Future<List<TextCorrectionDraft>> pumpEditor(
      WidgetTester tester,
      String line,
      String selected,
    ) async {
      final drafts = <TextCorrectionDraft>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: TextCorrectionEditor(
                original: buildCorrectionTemplate(line, selected),
                fontSize: 18,
                onChanged: drafts.add,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return drafts;
    }

    Finder inOriginal(Type type) => find.descendant(
      of: find.byKey(const ValueKey('correction-original')),
      matching: find.byType(type),
    );

    testWidgets('שורה עם תגיות מוצגת כמו בספר, ואפשר לעבור לקוד מקור', (
      tester,
    ) async {
      final drafts = await pumpEditor(tester, _line, 'אֱלֹהִ֑ים');
      final field = find.descendant(
        of: find.byKey(const ValueKey('correction-proposal-field')),
        matching: find.byType(TextField),
      );
      await tester.enterText(field, 'אֱלֹקִ֑ים');
      await tester.pumpAndSettle();
      final sent = drafts.last.correction;

      expect(inOriginal(CorrectionHtml), findsOneWidget);
      expect(
        find.byKey(const ValueKey('correction-source-explanation')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('correction-diff')),
          matching: find.byType(CorrectionHtml),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('<big>', findRichText: true), findsNothing);

      await tester.tap(find.text('קוד מקור'));
      await tester.pumpAndSettle();

      expect(inOriginal(CorrectionHtml), findsNothing);
      expect(find.textContaining('<big>', findRichText: true), findsOneWidget);
      expect(
        tester.widget<TextField>(field).controller!.text,
        'אֱלֹקִ֑ים',
        reason: 'שדה העריכה תמיד גולמי',
      );
      expect(drafts.last.correction, sent, reason: 'התצוגה לא משנה את הדיווח');
    });

    testWidgets('שורה בלי תגיות — בלי מתג', (tester) async {
      await pumpEditor(tester, 'בראשית ברא אלהים', 'ברא');

      expect(
        find.byKey(const ValueKey('correction-view-toggle')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('correction-source-explanation')),
        findsNothing,
      );
      expect(inOriginal(CorrectionHtml), findsNothing);
    });

    testWidgets('שינוי בתגית מוצג כקוד מקור עם הסבר', (tester) async {
      await pumpEditor(tester, _line, '');
      final field = find.descendant(
        of: find.byKey(const ValueKey('correction-proposal-field')),
        matching: find.byType(TextField),
      );
      await tester.enterText(field, _line.replaceAll('big', 'small'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('correction-diff-source-notice')),
        findsOneWidget,
      );
      expect(inOriginal(CorrectionHtml), findsOneWidget);
    });
  });
}
