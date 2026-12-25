import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/widgets/personal_notes_export_dialog.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

PersonalNote _note(String id, String bookId, {String? displayTitle}) =>
    PersonalNote(
      id: id,
      bookId: bookId,
      lineNumber: 69,
      lastKnownLineNumber: null,
      status: PersonalNoteStatus.located,
      displayTitle: displayTitle,
      content: 'בהמשך הגמרא',
      contentPlain: 'בהמשך הגמרא',
      contentFormat: PersonalNoteContentFormat.plain,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );

Future<void> _open(
  WidgetTester tester,
  List<PersonalNote> notes, {
  ValueChanged<NotesExportSelection?>? onExport,
  String mode = 'בחירה ידנית',
  Size size = const Size(1200, 900),
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('he', 'IL'),
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('he', 'IL')],
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            final result = await showDialog<NotesExportSelection>(
              context: context,
              builder: (_) => PersonalNotesExportDialog(allNotes: notes),
            );
            onExport?.call(result);
          },
          child: const Text('פתח ייצוא'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('פתח ייצוא'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(mode));
  await tester.pumpAndSettle();
}

ActionButton _exportButton(WidgetTester tester) =>
    tester.widget<ActionButton>(find.widgetWithText(ActionButton, 'ייצא'));

/// הרשימה בגובה קבוע; שורה מתחת לקו הגלילה נגללת לתצוגה לפני הלחיצה.
Future<void> _tapRow(WidgetTester tester, String title) async {
  final row = find.widgetWithText(CheckboxListTile, title);
  await tester.ensureVisible(row);
  await tester.pumpAndSettle();
  await tester.tap(row);
  await tester.pumpAndSettle();
}

CheckboxListTile _row(WidgetTester tester, String title) =>
    tester.widget<CheckboxListTile>(
      find.widgetWithText(CheckboxListTile, title),
    );

void main() {
  testWidgets(
    'manual export distinguishes the same page in different books',
    (tester) async {
      NotesExportSelection? selection;
      await _open(
        tester,
        [
          _note('berakhot', 'ברכות|user', displayTitle: 'דף סט:'),
          _note('shabbat', 'שבת|db:fixture', displayTitle: 'דף סט:'),
        ],
        onExport: (result) => selection = result,
      );

      expect(find.text('ברכות — דף סט:'), findsOneWidget);
      expect(find.text('שבת — דף סט:'), findsOneWidget);
      expect(find.textContaining('|user'), findsNothing);
      expect(find.textContaining('|db:'), findsNothing);
      await tester.tap(find.text('שבת — דף סט:'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'ברכות');
      await tester.pumpAndSettle();
      expect(find.text('ברכות — דף סט:'), findsOneWidget);
      expect(find.text('שבת — דף סט:'), findsNothing);
      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();
      final selected = tester.widget<CheckboxListTile>(
        find.widgetWithText(CheckboxListTile, 'שבת — דף סט:'),
      );
      expect(selected.value, isTrue);

      await tester.tap(find.text('ייצא'));
      await tester.pumpAndSettle();
      expect(selection!.notes.map((note) => note.id), ['shabbat']);
    },
  );

  testWidgets('manual export shows a readable book without a location title', (
    tester,
  ) async {
    await _open(tester, [
      _note('empty', 'ברכות|user', displayTitle: '   '),
      _note('same-title', 'שבת|db:fixture', displayTitle: 'שבת'),
    ]);

    expect(find.text('ברכות'), findsOneWidget);
    expect(find.text('שבת'), findsOneWidget);
    expect(find.textContaining('|user'), findsNothing);
    expect(find.textContaining('|db:'), findsNothing);
    expect(find.text('שבת — שבת'), findsNothing);
  });

  testWidgets('כותרת הדיאלוג נושאת את אייקון ייצוא ההערות', (tester) async {
    await _open(tester, [_note('1', 'ברכות')]);

    expect(find.byIcon(OtzariaIcons.note_export_24_regular), findsOneWidget);
  });

  group('ייצוא לפי ספר (#8158)', () {
    final notes = [
      _note('b1', 'ברכות|user'),
      _note('b2', 'ברכות|user'),
      _note('s1', 'שבת|db:fixture'),
      _note('e1', 'עירובין'),
    ];

    testWidgets('בוחרים כמה ספרים ומייצאים רק את הערותיהם', (tester) async {
      NotesExportSelection? selection;
      await _open(
        tester,
        notes,
        mode: 'לפי ספר',
        onExport: (result) => selection = result,
      );

      // כותרת קריאה, מספר ההערות ומיון לפי הכותרת.
      final titles = tester
          .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
          .map((tile) => ((tile.title as Text?)?.data))
          .toList();
      expect(titles, ['ברכות', 'עירובין', 'שבת']);
      expect(find.text('2 הערות'), findsOneWidget);
      expect(find.textContaining('|user'), findsNothing);

      await _tapRow(tester, 'ברכות');
      await _tapRow(tester, 'שבת');
      await tester.pumpAndSettle();
      await tester.tap(find.text('ייצא'));
      await tester.pumpAndSettle();

      expect(selection!.notes.map((note) => note.id), ['b1', 'b2', 's1']);
      expect(selection!.description, isNot(contains('|')));
    });

    testWidgets('חיפוש לפי שם הספר שומר את הבחירה', (tester) async {
      NotesExportSelection? selection;
      await _open(
        tester,
        notes,
        mode: 'לפי ספר',
        onExport: (result) => selection = result,
      );

      await _tapRow(tester, 'עירובין');
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'שב');
      await tester.pumpAndSettle();
      expect(find.widgetWithText(CheckboxListTile, 'שבת'), findsOneWidget);
      expect(find.widgetWithText(CheckboxListTile, 'עירובין'), findsNothing);
      await _tapRow(tester, 'שבת');
      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();
      expect(_row(tester, 'עירובין').value, isTrue);

      await tester.tap(find.text('ייצא'));
      await tester.pumpAndSettle();
      expect(selection!.notes.map((note) => note.id), ['s1', 'e1']);
    });

    testWidgets('"בחר את המוצגים" בוחר רק את התוצאות המסוננות', (
      tester,
    ) async {
      NotesExportSelection? selection;
      await _open(
        tester,
        notes,
        mode: 'לפי ספר',
        onExport: (result) => selection = result,
      );

      await tester.enterText(find.byType(TextField), 'ברכות');
      await tester.pumpAndSettle();
      await tester.tap(find.text('בחר את המוצגים'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ייצא'));
      await tester.pumpAndSettle();
      expect(selection!.notes.map((note) => note.id), ['b1', 'b2']);
    });

    testWidgets('"נקה הכל" מנקה גם ספרים שהחיפוש מסתיר', (tester) async {
      await _open(
        tester,
        [_note('1', 'ברכות'), _note('2', 'שבת')],
        mode: 'לפי ספר',
      );
      await _tapRow(tester, 'ברכות');
      await tester.enterText(find.byType(TextField), 'שבת');
      await tester.pumpAndSettle();
      await tester.tap(find.text('נקה הכל'));
      await tester.pumpAndSettle();
      expect(find.text('0 נבחרו'), findsOneWidget);
      expect(_exportButton(tester).onPressed, isNull);
    });

    testWidgets('הרבה ספרים — התיאור מונה אותם ולא מפרט', (tester) async {
      NotesExportSelection? result;
      await _open(
        tester,
        [for (var i = 1; i <= 6; i++) _note('$i', 'ספר $i')],
        mode: 'לפי ספר',
        onExport: (selection) => result = selection,
      );
      await tester.tap(find.text('בחר הכל'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ייצא'));
      await tester.pumpAndSettle();
      expect(result!.notes, hasLength(6));
      expect(result!.description, 'הערות ל-6 ספרים');
    });

    testWidgets('בלי ספר מסומן אין ייצוא של כל ההערות', (tester) async {
      await _open(tester, notes, mode: 'לפי ספר');
      expect(_exportButton(tester).onPressed, isNull);

      await _tapRow(tester, 'ברכות');
      await tester.pumpAndSettle();
      expect(_exportButton(tester).onPressed, isNotNull);
    });

    testWidgets('טווח זמן ריק אינו מייצא את כל ההערות', (tester) async {
      await _open(tester, notes, mode: 'טווח זמן');
      expect(_exportButton(tester).onPressed, isNull);
    });

    testWidgets('טווח ללא הערות משאיר את הדיאלוג פתוח', (tester) async {
      NotesExportSelection? selection;
      await _open(
        tester,
        notes,
        mode: 'טווח זמן',
        onExport: (result) => selection = result,
      );

      Future<void> pickDay(DateTime date) async {
        await tester.tap(
          find.descendant(
            of: find.byType(PersonalNotesExportDialog),
            matching: find.byType(ListTile),
          ),
        );
        await tester.pumpAndSettle();
        final localizations = MaterialLocalizations.of(
          tester.element(find.byType(DateRangePickerDialog)),
        );
        await tester.tap(
          find.byTooltip(localizations.inputDateModeButtonLabel),
        );
        await tester.pumpAndSettle();
        final fields = find.byType(TextField);
        for (final field in [fields.at(0), fields.at(1)]) {
          await tester.enterText(field, localizations.formatCompactDate(date));
        }
        await tester.tap(find.text(localizations.okButtonLabel));
        await tester.pumpAndSettle();
      }

      await pickDay(DateTime(2025, 12, 31));
      expect(_exportButton(tester).onPressed, isNull);
      expect(find.byType(PersonalNotesExportDialog), findsOneWidget);

      await pickDay(DateTime(2026));
      expect(_exportButton(tester).onPressed, isNotNull);
      await tester.tap(find.text('ייצא'));
      await tester.pumpAndSettle();
      expect(selection!.notes, notes);
    });

    testWidgets('אין ייצוא כשכל רשימת ההערות ריקה', (tester) async {
      await _open(tester, [], mode: 'הכל');
      expect(_exportButton(tester).onPressed, isNull);
    });

    testWidgets('חלון צר, ערכה כהה והגדלת טקסט — בלי גלישה', (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          locale: const Locale('he', 'IL'),
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          supportedLocales: const [Locale('he', 'IL')],
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<NotesExportSelection>(
                context: context,
                builder: (_) => PersonalNotesExportDialog(allNotes: notes),
              ),
              child: const Text('פתח ייצוא'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('פתח ייצוא'));
      await tester.pumpAndSettle();
      for (final mode in ['לפי ספר', 'בחירה ידנית']) {
        await tester.tap(find.text(mode));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    });
  });

  testWidgets('בחירה ידנית מוצאת הערה לפי שם הספר הקריא', (tester) async {
    await _open(tester, [
      _note('user', 'ברכות|user'),
      _note('other', 'שבת'),
    ]);

    await tester.enterText(find.byType(TextField), 'ברכות');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(CheckboxListTile, 'ברכות'), findsOneWidget);
    expect(find.widgetWithText(CheckboxListTile, 'שבת'), findsNothing);
    // המפתח הפנימי אינו מילת חיפוש.
    await tester.enterText(find.byType(TextField), 'user');
    await tester.pumpAndSettle();
    expect(find.byType(CheckboxListTile), findsNothing);
  });

  testWidgets('בחירה ידנית: "בחר את המוצגים" ו"נקה הכל"', (tester) async {
    NotesExportSelection? selection;
    await _open(
      tester,
      [_note('a', 'ברכות'), _note('b', 'ברכות'), _note('c', 'שבת')],
      onExport: (result) => selection = result,
    );
    expect(_exportButton(tester).onPressed, isNull);

    await tester.enterText(find.byType(TextField), 'ברכות');
    await tester.pumpAndSettle();
    await tester.tap(find.text('בחר את המוצגים'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();
    await tester.tap(find.text('בחר הכל'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('נקה הכל'));
    await tester.pumpAndSettle();
    expect(_exportButton(tester).onPressed, isNull);
    await _tapRow(tester, 'שבת');
    await tester.tap(find.text('ייצא'));
    await tester.pumpAndSettle();
    expect(selection!.notes.map((note) => note.id), ['c']);
  });

  testWidgets('מעבר בין "לפי ספר" ל"בחירה ידנית" שומר בחירה נפרדת לכל מצב', (
    tester,
  ) async {
    NotesExportSelection? selection;
    await _open(
      tester,
      [
        _note('1', 'ברכות', displayTitle: 'ברכות דף ב'),
        _note('2', 'שבת', displayTitle: 'שבת דף ה'),
      ],
      mode: 'לפי ספר',
      onExport: (result) => selection = result,
    );
    await _tapRow(tester, 'ברכות');
    await tester.enterText(find.byType(TextField), 'שב');
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('בחירה ידנית'));
    await tester.tap(find.text('בחירה ידנית'));
    await tester.pumpAndSettle();
    // החיפוש מתאפס במעבר, והבחירה של "לפי ספר" אינה נספרת כאן.
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '',
    );
    expect(find.text('0 נבחרו'), findsOneWidget);
    expect(_exportButton(tester).onPressed, isNull);
    // חיפוש לפי המיקום בלבד (displayTitle) עדיין מוצא את ההערה.
    await tester.enterText(find.byType(TextField), 'דף ה');
    await tester.pumpAndSettle();
    expect(find.byType(CheckboxListTile), findsOneWidget);
    expect(
      find.widgetWithText(CheckboxListTile, 'שבת — שבת דף ה'),
      findsOneWidget,
    );

    await tester.ensureVisible(find.text('לפי ספר'));
    await tester.tap(find.text('לפי ספר'));
    await tester.pumpAndSettle();
    expect(find.text('1 נבחרו'), findsOneWidget);
    expect(_row(tester, 'ברכות').value, isTrue);
    await tester.tap(find.text('ייצא'));
    await tester.pumpAndSettle();
    expect(selection!.notes.map((note) => note.id), ['1']);
    expect(selection!.description, 'הערות לספר ברכות');
  });
}
