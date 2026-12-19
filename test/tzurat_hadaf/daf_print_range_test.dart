import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_print_range.dart';
import 'package:otzaria/tzurat_hadaf/view/talmud_daf_strategy.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';
import 'package:otzaria/widgets/misc/app_dropdown_field.dart';

import 'integrated_page_test_support.dart';

void main() {
  const pages = [
    DafPageRef('ברכות', '2a'),
    DafPageRef('ברכות', '2b'),
    DafPageRef('שבת', '2a'),
    DafPageRef('שבת', '2b'),
    DafPageRef('שבת', '3a'),
  ];

  test(
    'integrated volumes with the same font do not join other editions',
    () async {
      final fixture = IntegratedPageFixture();
      fixture.page(volume: 'כרך שני');
      fixture.edition('another-edition');
      final source = await TalmudDafRepository.open(fixture.path);
      try {
        final tract = jsonEncode(['rambam', 'הלכות תשובה']);
        final second = jsonEncode(['rambam', 'כרך שני']);
        expect(await dafPrintEditionPages(source, tract), [
          ...source.pages(tract),
          ...source.pages(second),
        ]);
        expect(await dafPrintEditionPages(source, second), [
          ...source.pages(tract),
          ...source.pages(second),
        ]);
        final other = jsonEncode(['another-edition', 'הלכות תשובה']);
        expect(await dafPrintEditionPages(source, other), source.pages(other));
      } finally {
        await source.close();
        fixture.close();
      }
    },
  );

  Future<(int, int)?> pick(
    WidgetTester tester,
    Future<void> Function() choose,
  ) async {
    (int, int)? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async => result = await showDafPrintRange(
                  context,
                  pages,
                  1,
                  labelForPage: (i) => 'עמוד $i',
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await choose();
    await tester.tap(find.text('המשך'));
    await tester.pumpAndSettle();
    return result;
  }

  Future<void> chooseTract(
    WidgetTester tester,
    int endpoint,
    String tract,
  ) async {
    await tester.tap(find.byType(AppDropdownField<String>).at(endpoint));
    await tester.pumpAndSettle();
    await tester.tap(find.text(tract).last);
    await tester.pumpAndSettle();
  }

  testWidgets('a range can end in the next tractate of the edition', (
    tester,
  ) async {
    final result = await pick(tester, () async {
      expect(find.byType(AppDropdownField<String>), findsNWidgets(2));
      await chooseTract(tester, 1, 'שבת');
    });
    expect(result, (1, 4));
  });

  testWidgets('choosing the start tractate starts at its first page', (
    tester,
  ) async {
    final result = await pick(tester, () async {
      await chooseTract(tester, 1, 'שבת');
      await chooseTract(tester, 0, 'שבת');
    });
    expect(result, (2, 4));
  });

  testWidgets('a group title heads the tractate choice only', (tester) async {
    for (final (shown, title) in [
      (pages, true),
      (pages.sublist(0, 2), false),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showDafPrintRange(
                  context,
                  shown,
                  0,
                  groupTitle: 'תלמוד בבלי',
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('תלמוד בבלי'), title ? findsOneWidget : findsNothing);
    }
  });

  testWidgets('one tractate shows no tractate choice', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () =>
                  showDafPrintRange(context, pages.sublist(0, 2), 0),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byType(AppDropdownField<String>), findsNothing);
    expect(find.byType(AppDropdownField<int>), findsNWidgets(2));
  });
}
