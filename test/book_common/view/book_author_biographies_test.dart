import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/view/book_author_biographies.dart';
import 'package:otzaria/tools/biographies/models/biographies_bundle.dart';
import 'package:otzaria/tools/biographies/models/biography.dart';
import 'package:otzaria/tools/biographies/models/catalog_author.dart';

void main() {
  testWidgets('shows Hebrew years and opens the selected author by ID', (
    tester,
  ) async {
    String? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BookAuthorBiographies(
            authors: const [
              CatalogAuthor(
                catalogName: 'מחבר א',
                biography: Biography(id: 'a', name: 'מחבר א'),
              ),
              CatalogAuthor(
                catalogName: 'רמב"ן',
                biography: Biography(
                  id: 'sh-383',
                  name: 'רבי משה בן נחמן',
                  born: LifeEvent(hebrew: 'ד׳תתקנ״ד', gregorian: '1194'),
                  died: LifeEvent(hebrew: 'ה׳ל׳', gregorian: '1270'),
                  works: [BiographyWork(title: 'תורת האדם')],
                ),
              ),
            ],
            openBiography: (id) => opened = id,
          ),
        ),
      ),
    );
    expect(find.text('ד׳תתקנ״ד – ה׳ל׳'), findsOneWidget);
    expect(find.textContaining('1194'), findsNothing);
    expect(find.text(BiographiesBundle.authorCredit), findsOneWidget);
    expect(find.text('תורת האדם'), findsNothing);

    await tester.tap(find.text('רבי משה בן נחמן'));
    await tester.pumpAndSettle();
    expect(find.text('תורת האדם'), findsOneWidget);
    await tester.tap(find.text('לביוגרפיה המלאה'));
    expect(opened, 'sh-383');
  });

  testWidgets(
    'display wording keeps the biography ID and falls back for missing years',
    (tester) async {
      String? opened;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BookAuthorBiographies(
              authors: const [
                CatalogAuthor(
                  catalogName: 'שם הקטלוג',
                  display: AuthorDisplayDetails(
                    fullName: 'שם מלא ב״ר אביו [כינוי]',
                    sourceKey: 'source-person',
                  ),
                  biography: Biography(
                    id: 'Q-existing',
                    name: 'שם הביוגרפיה',
                    born: LifeEvent(hebrew: 'ה׳תק״ס'),
                  ),
                ),
              ],
              openBiography: (id) => opened = id,
            ),
          ),
        ),
      );
      expect(find.text('שם מלא ב״ר אביו [כינוי]'), findsOneWidget);
      expect(find.text('[נולד: ה׳תק״ס]'), findsOneWidget);
      expect(find.text(AuthorDisplayDetails.sourceCredit), findsOneWidget);
      await tester.tap(find.text('שם מלא ב״ר אביו [כינוי]'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('לביוגרפיה המלאה'));
      expect(opened, 'Q-existing');
    },
  );
}
