import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/view/search_result_source_tag.dart';
import 'package:otzaria/widgets/layout/meta_chip.dart';

void main() {
  Widget host(Widget child, {Brightness brightness = Brightness.light}) =>
      MaterialApp(
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
            seedColor: Colors.brown,
            brightness: brightness,
          ),
        ),
        home: Scaffold(body: Center(child: child)),
      );

  ColorScheme schemeOf(WidgetTester tester, Finder finder) =>
      Theme.of(tester.element(finder.first)).colorScheme;

  for (final brightness in Brightness.values) {
    group('גוון משלים (${brightness.name})', () {
      testWidgets(
        'MetaChip tertiary: tertiaryContainer על onTertiaryContainer',
        (
          tester,
        ) async {
          await tester.pumpWidget(
            host(
              const MetaChip(label: 'מקור', tone: MetaChipTone.tertiary),
              brightness: brightness,
            ),
          );
          final cs = schemeOf(tester, find.byType(MetaChip));
          final box = tester.widget<DecoratedBox>(
            find.descendant(
              of: find.byType(MetaChip),
              matching: find.byType(DecoratedBox),
            ),
          );
          expect((box.decoration as BoxDecoration).color, cs.tertiaryContainer);
          expect(
            tester.widget<Text>(find.text('מקור')).style?.color,
            cs.onTertiaryContainer,
          );
        },
      );

    });
  }

  testWidgets('תגית המקור בחיפוש היא MetaChip tertiary קטן', (tester) async {
    await tester.pumpWidget(host(const SearchResultSourceTag(label: 'אוצריא')));

    final chip = tester.widget<MetaChip>(find.byType(MetaChip));
    expect(chip.label, 'אוצריא');
    expect(chip.tone, MetaChipTone.tertiary);
    expect(chip.size, MetaChipSize.small);
  });

}
