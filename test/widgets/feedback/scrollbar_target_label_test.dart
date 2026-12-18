import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/feedback/scrollbar_target_label.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('תווית היעד של סרגל הגלילה בעיצוב בועות המידע ב-$brightness', (
      tester,
    ) async {
      final cs = AppThemeData.createColorScheme(Colors.deepPurple, brightness);
      final theme = brightness == Brightness.light
          ? AppThemeData.light(cs, compactMenuMode: false)
          : AppThemeData.dark(cs, compactMenuMode: false);
      final controller = ScrollbarTargetLabelController();
      addTearDown(controller.dispose);
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Builder(
            builder: (c) {
              context = c;
              return const SizedBox.expand();
            },
          ),
        ),
      );

      controller.show(
        context,
        anchor: const Offset(780, 300),
        text: 'דף ב.',
        side: ScrollbarLabelSide.left,
      );
      await tester.pump();

      final container = tester.widget<Container>(
        find.ancestor(of: find.text('דף ב.'), matching: find.byType(Container)),
      );
      expect(container.decoration, theme.tooltipTheme.decoration);
      final text = tester.widget<Text>(find.text('דף ב.'));
      expect(text.style?.color, theme.tooltipTheme.textStyle?.color);
    });
  }
}
