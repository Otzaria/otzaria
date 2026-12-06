import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/widgets/settings_card.dart';
import 'package:otzaria/widgets/controls/segmented_control.dart';

import 'contract_harness.dart';

void main() {
  testWidgets('settings subtitle emphasis bolds only the requested phrase', (
    tester,
  ) async {
    var selected = 'all';
    await pumpInApp(
      tester,
      Column(
        children: [
          SettingsCard(
            title: 'Card',
            subtitle: 'Before extra storage after',
            subtitleEmphasis: 'extra storage',
            children: const [],
          ),
          StatefulBuilder(
            builder: (context, setState) => SettingsSegmentedTile<String>(
              title: 'Index',
              options: [
                SegmentOption(
                  value: 'all',
                  label: 'All',
                  subtitle: 'Before more storage after',
                  subtitleEmphasis: 'more storage',
                ),
                SegmentOption(
                  value: 'libraryOnly',
                  label: 'Library only',
                  subtitle: 'Personal books are excluded',
                ),
                SegmentOption(
                  value: 'off',
                  label: 'Off',
                  subtitle: 'Indexing is off',
                ),
              ],
              currentValue: selected,
              onChanged: (value) => setState(() => selected = value),
            ),
          ),
        ],
      ),
    );

    for (final phrase in ['extra storage', 'more storage']) {
      final text = tester.widget<Text>(find.textContaining(phrase));
      final spans = (text.textSpan! as TextSpan).children!
          .whereType<TextSpan>();
      final emphasized = spans.firstWhere((span) => span.text == phrase);
      expect(emphasized.style?.fontWeight, FontWeight.bold);
      expect(
        spans.where((span) => span.style?.fontWeight == FontWeight.bold),
        hasLength(1),
      );
      final textSpan = text.textSpan!;
      expect(textSpan.toPlainText(), contains('Before'));
      expect(textSpan.toPlainText(), contains('after'));
    }

    await tester.tap(find.text('Library only'));
    await tester.pumpAndSettle();
    final libraryOnly = tester.widget<Text>(
      find.text('Personal books are excluded'),
    );
    expect(libraryOnly.data, 'Personal books are excluded');
    await tester.tap(find.text('Off'));
    await tester.pumpAndSettle();
    final off = tester.widget<Text>(find.text('Indexing is off'));
    expect(off.data, 'Indexing is off');
  });

  testWidgets('explicit tile subtitle takes precedence over option emphasis', (
    tester,
  ) async {
    await pumpInApp(
      tester,
      SettingsSegmentedTile<String>(
        title: 'Index',
        subtitle: 'Explicit plain subtitle',
        options: [
          SegmentOption(
            value: 'all',
            label: 'All',
            subtitle: 'Option subtitle with storage',
            subtitleEmphasis: 'storage',
          ),
        ],
        currentValue: 'all',
        onChanged: (_) {},
      ),
    );

    final text = tester.widget<Text>(find.text('Explicit plain subtitle'));
    expect(text.data, 'Explicit plain subtitle');
  });

  testWidgets('subtitle without emphasis keeps its plain text contract', (
    tester,
  ) async {
    await pumpInApp(
      tester,
      SettingsCard(
        title: 'Card',
        subtitle: 'Plain subtitle',
        children: const [],
      ),
    );

    final text = tester.widget<Text>(find.text('Plain subtitle'));
    expect(text.data, 'Plain subtitle');
  });
}
