import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_data_provider.dart';
import 'package:otzaria/tools/shamor_zachor/widgets/add_books_to_tracking_dialog.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

class _MockLibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {}

Category _category(String title, {Category? parent}) {
  final category = Category(
    title: title,
    description: '',
    shortDescription: '',
    order: 0,
    subCategories: [],
    books: [],
    parent: parent,
  );
  parent?.subCategories.add(category);
  return category;
}

Library _buildLibrary() {
  final bavli = _category(DatabaseConstants.talmudBavliFolderName);
  final seder = _category('סדר זרעים', parent: bavli);
  seder.books.add(TextBook(title: 'ברכות', id: 1, category: seder));
  seder.books.add(
    PdfBook(
      title: 'ברכות',
      id: 1,
      externalLibraryId: DatabaseConstants.talmudBavliPdfExternalLibraryId(
        'ברכות',
      ),
      category: seder,
      path: r'C:\books\תלמוד בבלי\ברכות.pdf',
    ),
  );

  final halacha = _category('הלכה');
  halacha.books.add(
    TextBook(title: 'ברכות חיצוני', id: 7, externalLibraryId: 'otzar'),
  );
  halacha.books.add(
    PdfBook(
      title: 'ברכות אישי',
      id: 3,
      source: BookSource.user,
      category: halacha,
      path: r'C:\books\ברכות אישי.pdf',
    ),
  );

  return Library(categories: [bavli, halacha]);
}

Future<void> _pumpDialog(WidgetTester tester, {Library? library}) async {
  final bloc = _MockLibraryBloc();
  whenListen(
    bloc,
    const Stream<LibraryState>.empty(),
    initialState: LibraryState(library: library ?? _buildLibrary()),
  );

  await tester.pumpWidget(
    MaterialApp(
      home: BlocProvider<LibraryBloc>.value(
        value: bloc,
        child: AddBooksToTrackingDialog(
          dataProvider: ShamorZachorDataProvider(),
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _pumpDialogAndSearch(WidgetTester tester) async {
  await _pumpDialog(tester);
  await tester.enterText(find.byType(TextField), 'ברכות');
  await tester.pumpAndSettle();
}

Future<void> _expandCategory(WidgetTester tester, String title) async {
  await tester.tap(find.text(title));
  await tester.pump();
}

Finder _bavliBookTile({required bool pdf}) => find.ancestor(
  of: find.byIcon(
    pdf ? OtzariaIcons.book_pdf_24_regular : OtzariaIcons.book_24_regular,
  ),
  matching: find.widgetWithText(CheckboxListTile, 'ברכות'),
);

void main() {
  testWidgets('מהדורת PDF קיימת של מסכת בבלי מוצגת לצד ספר הטקסט בחיפוש', (
    tester,
  ) async {
    await _pumpDialogAndSearch(tester);

    expect(find.widgetWithText(CheckboxListTile, 'ברכות'), findsNWidgets(2));
    final text = _bavliBookTile(pdf: false);
    final pdf = _bavliBookTile(pdf: true);
    expect(text, findsOneWidget);
    expect(pdf, findsOneWidget);
    expect(tester.widget<CheckboxListTile>(text).onChanged, isNotNull);
    expect(tester.widget<CheckboxListTile>(pdf).onChanged, isNull);
    expect(
      find.descendant(
        of: pdf,
        matching: find.text('ספר ללא מזהה — לא נתמך במעקב'),
      ),
      findsOneWidget,
    );
    expect(find.text('ספר חיצוני — לא נתמך במעקב'), findsOneWidget);

    await tester.tap(text);
    await tester.pump();
    expect(tester.widget<CheckboxListTile>(text).value, isTrue);
    expect(tester.widget<CheckboxListTile>(pdf).value, isFalse);
    expect(find.text('הוסף (1)'), findsOneWidget);
  });

  testWidgets('ספר מקטלוג חיצוני אמיתי מוצג עם הנימוק "ספר חיצוני"', (
    tester,
  ) async {
    await _pumpDialogAndSearch(tester);

    final external = find.widgetWithText(CheckboxListTile, 'ברכות חיצוני');
    expect(external, findsOneWidget);
    expect(tester.widget<CheckboxListTile>(external).onChanged, isNull);
    expect(
      find.descendant(
        of: external,
        matching: find.text('ספר חיצוני — לא נתמך במעקב'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('ספר PDF אישי ניתן לבחירה למעקב (issue #4345)', (tester) async {
    await _pumpDialogAndSearch(tester);

    final pdf = find.widgetWithText(CheckboxListTile, 'ברכות אישי');
    expect(pdf, findsOneWidget);
    expect(tester.widget<CheckboxListTile>(pdf).onChanged, isNotNull);
    expect(find.text('ספר אישי — לא נתמך במעקב'), findsNothing);
  });

  testWidgets('גם בעץ הקטגוריות מוצג PDF הבבלי הקיים לצד ספר הטקסט', (
    tester,
  ) async {
    await _pumpDialog(tester);

    await _expandCategory(tester, DatabaseConstants.talmudBavliFolderName);
    await _expandCategory(tester, 'סדר זרעים');

    expect(find.widgetWithText(CheckboxListTile, 'ברכות'), findsNWidgets(2));
    expect(_bavliBookTile(pdf: false), findsOneWidget);
    expect(_bavliBookTile(pdf: true), findsOneWidget);
    expect(
      tester
          .widget<CheckboxListTile>(
            _bavliBookTile(pdf: false),
          )
          .onChanged,
      isNotNull,
    );
    expect(
      tester.widget<CheckboxListTile>(_bavliBookTile(pdf: true)).onChanged,
      isNull,
    );
  });
  for (final leads in [true, false]) {
    testWidgets('ספר מוביל לפני תתי-התיקיות בעץ (#6232, leads=$leads)', (
      tester,
    ) async {
      final shelf = _category('חובות הלבבות');
      final commentaries = _category('מפרשים', parent: shelf);
      commentaries.books.add(
        TextBook(title: 'מרפא לנפש', id: 31, category: commentaries),
      );
      shelf.books.addAll([
        TextBook(title: 'ספר אחר', id: 11, category: shelf, order: 1),
        TextBook(
          title: 'הספר המוביל',
          id: 10,
          category: shelf,
          order: 2,
          leadsShelf: leads,
        ),
      ]);
      await _pumpDialog(tester, library: Library(categories: [shelf]));
      await _expandCategory(tester, 'חובות הלבבות');

      double top(String title) => tester.getTopLeft(find.text(title)).dy;
      final titles = leads
          ? ['הספר המוביל', 'מפרשים', 'ספר אחר']
          : ['מפרשים', 'ספר אחר', 'הספר המוביל'];
      final tops = [for (final t in titles) top(t)];
      expect([...tops]..sort(), tops, reason: 'מלמעלה למטה: $titles');
    });
  }

  testWidgets('שורות הקטגוריות והספרים מופרדות בקו דק לכל רוחב השורה', (
    tester,
  ) async {
    await _pumpDialog(tester);
    await _expandCategory(tester, DatabaseConstants.talmudBavliFolderName);
    await _expandCategory(tester, 'סדר זרעים');

    // The indent is inside the tile, so the divider is as wide as the card.
    final card = find.byType(ListView).first;
    for (final pdf in [false, true]) {
      final tile = _bavliBookTile(pdf: pdf);
      expect(tile, findsOneWidget);
      final shape = tester.widget<CheckboxListTile>(tile).shape as Border;
      expect(shape.bottom.style, BorderStyle.solid);
      expect(shape.bottom.width, greaterThan(0));
      expect(tester.getRect(tile).left, tester.getRect(card).left);
      expect(tester.getRect(tile).right, tester.getRect(card).right);
    }

    final categoryRow = find.ancestor(
      of: find.text('סדר זרעים'),
      matching: find.byWidgetPredicate(
        (w) =>
            w is Container && (w.decoration as BoxDecoration?)?.border != null,
      ),
    );
    expect(categoryRow, findsOneWidget);
  });

  testWidgets('קפיצה לסוף תוצאות חיפוש ארוכות בונה רק את שורות היעד '
      '(issue #4766)', (tester) async {
    final category = _category('תיקייה');
    category.books.addAll([
      for (var i = 0; i < 3000; i++)
        TextBook(title: 'ספר $i', id: i + 1, category: category),
    ]);
    await _pumpDialog(tester, library: Library(categories: [category]));
    await tester.enterText(find.byType(TextField), 'ספר');
    await tester.pumpAndSettle();

    var rowBuilds = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is CheckboxListTile) rowBuilds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);

    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).last)
        .position;
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();

    expect(rowBuilds, lessThan(200));
  });

  // DD-07: רשימה עם שורת חיפוש היא large בגובה 85% קבוע (UIL-001).
  testWidgets('הדיאלוג על AppDialogFrame בגודל large', (tester) async {
    await _pumpDialog(tester);
    final frame = tester.widget<AppDialogFrame>(find.byType(AppDialogFrame));
    expect(frame.size, AppDialogSize.large);
    expect(frame.height, isNotNull);
  });
}
