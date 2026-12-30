import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tools/biographies/data/biographies_codec.dart';
import 'package:otzaria/tools/biographies/widgets/biography_card.dart';

/// Issues #8425, #8426: the link text of a source is the name of the source
/// (as the bundle's credits name it), not the page title or the bare URL.
/// PR #8433: the sources sit under a fold, closed by default (offline first).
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

  final showSources = find.text('הצג מקורות');

  Future<void> pumpCards(WidgetTester tester, Uint8List bytes, int n) async {
    final bio = BiographiesCodec.decode(bytes).entries.single;
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: ListView(
              children: [
                for (var i = 0; i < n; i++)
                  BiographyCard(biography: bio, initiallyExpanded: true),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> pumpCard(WidgetTester tester, Uint8List bytes) async {
    await pumpCards(tester, bytes, 1);
    await tester.tap(showSources);
    await tester.pumpAndSettle();
  }

  final wiki = bundle([
    {
      'credit': 'wikipedia',
      'title': 'שלמה זלמן ליפשיץ',
      'url': 'https://he.wikipedia.org/wiki/x',
    },
  ]);

  testWidgets('המקורות סגורים כברירת מחדל ונפתחים בלחיצה', (tester) async {
    await pumpCards(tester, wiki, 1);
    expect(find.text('ויקיפדיה העברית'), findsNothing);
    expect(
      tester.getSemantics(showSources),
      containsSemantics(
        label: 'הצג מקורות',
        isButton: true,
        hasExpandedState: true,
        isExpanded: false,
      ),
    );

    await tester.tap(showSources);
    await tester.pumpAndSettle();
    expect(find.text('ויקיפדיה העברית'), findsOneWidget);
    expect(
      tester.getSemantics(find.text('הסתר מקורות')),
      containsSemantics(
        isButton: true,
        hasExpandedState: true,
        isExpanded: true,
      ),
    );

    await tester.tap(find.text('הסתר מקורות'));
    await tester.pumpAndSettle();
    expect(find.text('ויקיפדיה העברית'), findsNothing);
  });

  testWidgets('Tab מגיע לכפתור המקורות, Enter ורווח פותחים וסוגרים', (
    tester,
  ) async {
    await pumpCards(tester, wiki, 1);
    final button = find.ancestor(
      of: showSources,
      matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
    );
    bool focused() {
      final context = FocusManager.instance.primaryFocus?.context;
      return context != null &&
          find
              .descendant(of: button, matching: find.byWidget(context.widget))
              .evaluate()
              .isNotEmpty;
    }

    for (var i = 0; i < 10 && !focused(); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(focused(), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('ויקיפדיה העברית'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(find.text('ויקיפדיה העברית'), findsNothing);
  });

  testWidgets('כרטיס אחר נפתח עם מקורות סגורים', (tester) async {
    await pumpCards(tester, wiki, 2);
    await tester.tap(showSources.first);
    await tester.pumpAndSettle();
    expect(find.text('ויקיפדיה העברית'), findsOneWidget);
    expect(showSources, findsOneWidget);
  });

  // גופנים אמיתיים: בלעדיהם גופן הבדיקה נותן לסמל ולטקסט אותו קו בסיס, והבדיקה
  // לא מוכיחה דבר. Rubik (כלול באפליקציה) עומד במקום גופן הממשק.
  Future<void> loadRealFonts() async {
    final manifest =
        jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
    for (final entry in manifest.cast<Map<String, dynamic>>()) {
      final family = entry['family'] as String;
      final isIcons =
          family.contains('FluentSystemIcons') ||
          family.contains('OtzariaIcons');
      if (!isIcons && family != 'Rubik') continue;
      for (final name in isIcons ? [family] : ['Roboto', 'Segoe UI']) {
        final loader = FontLoader(name);
        for (final font in (entry['fonts'] as List).cast<Map>()) {
          loader.addFont(rootBundle.load(font['asset'] as String));
        }
        await loader.load();
      }
    }
  }

  group('כפתור המקורות על קו הבסיס של התווית "מקורות"', () {
    setUpAll(loadRealFonts);

    for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
      for (final scale in [1.0, 1.3, 2.0, 3.0]) {
        for (final dpr in [1.0, 1.25, 1.5]) {
          testWidgets('${platform.name} גודל $scale DPR $dpr', (tester) async {
            tester.view.physicalSize = Size(800 * dpr, 1600 * dpr);
            tester.view.devicePixelRatio = dpr;
            addTearDown(tester.view.reset);
            final bio = BiographiesCodec.decode(wiki).entries.single;
            for (final density in [
              VisualDensity.standard,
              VisualDensity.compact,
            ]) {
              debugDefaultTargetPlatformOverride = platform;
              await tester.pumpWidget(
                MaterialApp(
                  theme: ThemeData(visualDensity: density),
                  home: Directionality(
                    textDirection: TextDirection.rtl,
                    child: MediaQuery(
                      data: MediaQueryData(
                        textScaler: TextScaler.linear(scale),
                      ),
                      child: Scaffold(
                        body: ListView(
                          children: [
                            BiographyCard(
                              key: ValueKey(density),
                              biography: bio,
                              initiallyExpanded: true,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
              await tester.pumpAndSettle();
              debugDefaultTargetPlatformOverride = null;
              double baseline(String text) {
                final box = tester.renderObject<RenderBox>(find.text(text));
                return box.localToGlobal(Offset.zero).dy +
                    box.getDryBaseline(
                      box.constraints,
                      TextBaseline.alphabetic,
                    )!;
              }

              for (final open in [false, true]) {
                final button = open ? 'הסתר מקורות' : 'הצג מקורות';
                expect(
                  baseline(button),
                  moreOrLessEquals(baseline('מקורות'), epsilon: 0.5),
                  reason: '$density open=$open',
                );
                if (!open) {
                  await tester.tap(find.text(button));
                  await tester.pumpAndSettle();
                }
              }
            }
          });
        }
      }
    }
  });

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
