import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:positioned_sliver_list/positioned_sliver_list.dart'
    show SuperListView;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/view/search_scope_menu.dart';

import '../support/search_engine_test_init.dart';

class _MockLibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {}

Library _buildLibrary() {
  final torah = Category(
    title: 'תורה',
    description: '',
    shortDescription: '',
    order: 10,
    subCategories: [],
    books: [
      TextBook(title: 'בראשית', categoryPath: '/תנ״ך/תורה'),
      TextBook(title: 'שמות', categoryPath: '/תנ״ך/תורה'),
    ],
    parent: null,
  );
  final tanach = Category(
    title: 'תנ״ך',
    description: '',
    shortDescription: '',
    order: 10,
    subCategories: [torah],
    books: [],
    parent: null,
  );
  torah.parent = tanach;
  final library = Library(categories: [tanach]);
  tanach.parent = library;
  return library;
}

Future<void> main() async {
  final engineReady = await tryInitSearchEngine();
  Future<ValueChanged<Set<String>>> pumpMenu(
    WidgetTester tester,
    Set<String> selected,
  ) async {
    final libraryBloc = _MockLibraryBloc();
    whenListen(
      libraryBloc,
      const Stream<LibraryState>.empty(),
      initialState: LibraryState(library: _buildLibrary()),
    );
    addTearDown(() async {
      await tester.binding.setSurfaceSize(null);
      await libraryBloc.close();
    });

    // רכיב נשלט: הבחירה מוזנת חזרה דרך onChanged, כמו בדיאלוג האמיתי.
    var selection = selected;
    late ValueChanged<Set<String>> updateSelection;
    await tester.binding.setSurfaceSize(const Size(600, 700));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: BlocProvider<LibraryBloc>.value(
          value: libraryBloc,
          child: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                updateSelection = (next) => setState(() => selection = next);
                return SearchScopeMenuButton(
                  selected: selection,
                  onChanged: updateSelection,
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    return updateSelection;
  }

  /// ה-finder של התיבה שבאותה שורה של [label] בתפריט הפתוח.
  Finder checkboxFinder(String label) => find.descendant(
    of: find.ancestor(of: find.text(label), matching: find.byType(InkWell)),
    matching: find.byType(Checkbox),
  );

  /// התיבה שבאותה שורה של [label] בתפריט הפתוח.
  Checkbox checkboxOf(WidgetTester tester, String label) =>
      tester.widget<Checkbox>(checkboxFinder(label));

  /// כניסה למסך הפנימי של "כל הספרים" (רשימת התיקיות).
  Future<void> drillIntoAllBooks(WidgetTester tester) async {
    await tester.tap(
      find.descendant(
        of: find.byType(SuperListView),
        matching: find.text('כל הספרים'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  group('סימן ביניים בתפריט היקף החיפוש', () {
    testWidgets('בחירה חלקית מציגה סימן ביניים על "כל הספרים"', (tester) async {
      await pumpMenu(tester, {'/תנ״ך/תורה/בראשית'});
      expect(checkboxOf(tester, 'כל הספרים').value, isNull);
    });

    testWidgets('ללא צמצום — "כל הספרים" מסומן מלא', (tester) async {
      await pumpMenu(tester, {'/'});
      expect(checkboxOf(tester, 'כל הספרים').value, isTrue);
    });

    testWidgets('תיקיה עם ילד נבחר שומרת על תיבה במצב ביניים', (tester) async {
      await pumpMenu(tester, {'/תנ״ך/תורה/בראשית'});
      // כניסה ל"כל הספרים" ← רמת הקטגוריות; "תנ״ך" חלקית — התיבה חייבת
      // להישאר מוצגת (רגרסיה: check==null פורש כ"אין תיבה").
      await drillIntoAllBooks(tester);
      expect(checkboxOf(tester, 'תנ״ך').value, isNull);
    });

    testWidgets('עדכון בחירה חיצוני מרענן תיבה פתוחה במצב ביניים', (
      tester,
    ) async {
      final updateSelection = await pumpMenu(tester, {'/תנ״ך/תורה/בראשית'});
      await drillIntoAllBooks(tester);
      expect(checkboxOf(tester, 'תנ״ך').value, isNull);

      updateSelection({'/מדרשים/ספר'});
      await tester.pump();
      expect(checkboxOf(tester, 'תנ״ך').value, isFalse);

      updateSelection({'/תנ״ך/תורה/בראשית', '/base'});
      await tester.pump();
      expect(checkboxOf(tester, 'תנ״ך').value, isNull);

      await tester.tap(checkboxFinder('תנ״ך'));
      await tester.pump();
      expect(checkboxOf(tester, 'תנ״ך').value, isTrue);
    });

    testWidgets('לחיצה על התיבה של "כל הספרים" מבטלת את הסימון', (
      tester,
    ) async {
      // issue #923: הסימון נשאר מלא לנצח כי גם בחירה ריקה הוצגה כ-וי מלא,
      // בעוד התיקיות במסך הפנימי כבר הוצגו לא מסומנות.
      await pumpMenu(tester, {'/'});
      await tester.tap(checkboxFinder('כל הספרים'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(checkboxOf(tester, 'כל הספרים').value, isFalse);

      await drillIntoAllBooks(tester);
      expect(checkboxOf(tester, 'תנ״ך').value, isFalse);
    });

    testWidgets('בחירה ריקה מוצגת כ"כל הספרים" לא מסומן, ולחיצה מסמנת', (
      tester,
    ) async {
      await pumpMenu(tester, <String>{});
      expect(checkboxOf(tester, 'כל הספרים').value, isFalse);

      await tester.tap(checkboxFinder('כל הספרים'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(checkboxOf(tester, 'כל הספרים').value, isTrue);

      await drillIntoAllBooks(tester);
      expect(checkboxOf(tester, 'תנ״ך').value, isTrue);
    });

    testWidgets('שורת "נקה הכל" נשארת ללא תיבה', (tester) async {
      await pumpMenu(tester, {'/תנ״ך/תורה/בראשית'});
      expect(
        find.descendant(
          of: find.ancestor(
            of: find.text('נקה הכל'),
            matching: find.byType(InkWell),
          ),
          matching: find.byType(Checkbox),
        ),
        findsNothing,
      );
    });
  }, skip: engineReady ? false : searchEngineSkipReason);

  group('שורות התפריט נשארות במקומן בסימון (issue #7117)', () {
    testWidgets('סימון תקופה לא מזיז את השורה שמתחת לסמן', (tester) async {
      await pumpMenu(tester, {'/'});
      final before = tester.getTopLeft(checkboxFinder('חז"ל'));

      await tester.tap(checkboxFinder('חז"ל'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(checkboxOf(tester, 'חז"ל').value, isTrue);
      expect(tester.getTopLeft(checkboxFinder('חז"ל')), before);

      // הורדת הסימון מחזירה לברירת המחדל — וגם אז השורה לא זזה.
      await tester.tap(checkboxFinder('חז"ל'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.getTopLeft(checkboxFinder('חז"ל')), before);
    });

    testWidgets('"נקה הכל" מוצגת מושבתת כשאין מה לנקות', (tester) async {
      await pumpMenu(tester, {'/'});
      final row = tester.widget<InkWell>(
        find.ancestor(of: find.text('נקה הכל'), matching: find.byType(InkWell)),
      );
      expect(row.onTap, isNull);
    });
  }, skip: engineReady ? false : searchEngineSkipReason);
}
