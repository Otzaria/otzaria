import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tools/biographies/data/biographies_codec.dart';
import 'package:otzaria/tools/biographies/widgets/biography_card.dart';

/// Issues #8425, #8426: the link text of a source is the name of the source
/// (as the bundle's credits name it), not the page title or the bare URL.
void main() {
  Uint8List bundle(List<Map<String, dynamic>> sources) => Uint8List.fromList(
    gzip.encode(
      utf8.encode(
        jsonEncode({
          'format': 'biographies-app',
          'version': 1,
          'eras': [
            {'key': 'acharonim', 'label': 'אחרונים'},
          ],
          'credits': {
            'wikipedia': {'name': 'ויקיפדיה העברית'},
            'wikidata': {'name': 'ויקינתונים'},
            'toldot_tannaim': {'name': 'תולדות תנאים ואמוראים'},
          },
          'entries': [
            {
              'id': 'Q1',
              'era': 'acharonim',
              'name': 'רבי שלמה זלמן ליפשיץ',
              'sources': sources,
            },
          ],
        }),
      ),
    ),
  );

  Future<void> pumpCard(WidgetTester tester, Uint8List bytes) async {
    final bio = BiographiesCodec.decode(bytes).entries.single;
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: ListView(
              children: [
                BiographyCard(biography: bio, initiallyExpanded: true),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('מקור מוצג בשם האתר, לא בשם האדם ולא בכתובת', (tester) async {
    await pumpCard(
      tester,
      bundle([
        {
          'credit': 'wikipedia',
          'title': 'שלמה זלמן ליפשיץ',
          'url': 'https://he.wikipedia.org/wiki/x',
        },
        {'credit': 'wikidata', 'url': 'https://www.wikidata.org/wiki/Q1'},
      ]),
    );

    expect(find.text('ויקיפדיה העברית'), findsOneWidget);
    expect(find.text('ויקינתונים'), findsOneWidget);
    expect(find.text('שלמה זלמן ליפשיץ'), findsNothing);
    expect(find.text('https://www.wikidata.org/wiki/Q1'), findsNothing);
  });

  testWidgets('כמה דפים מאותו מקור נבדלים בכותרת הדף', (tester) async {
    await pumpCard(
      tester,
      bundle([
        {'credit': 'toldot_tannaim', 'title': 'רב זוטרא', 'url': 'https://a'},
        {'credit': 'toldot_tannaim', 'title': 'רבי זוטרא', 'url': 'https://b'},
      ]),
    );

    expect(find.text('תולדות תנאים ואמוראים: רב זוטרא'), findsOneWidget);
    expect(find.text('תולדות תנאים ואמוראים: רבי זוטרא'), findsOneWidget);
  });

  testWidgets('מקור שאינו ברשימת המקורות נשאר בכותרת או בכתובת', (
    tester,
  ) async {
    await pumpCard(
      tester,
      bundle([
        {'credit': 'other', 'title': 'כותרת', 'url': 'https://c'},
        {'credit': 'other2', 'url': 'https://d'},
      ]),
    );

    expect(find.text('כותרת'), findsOneWidget);
    expect(find.text('https://d'), findsOneWidget);
  });
}
