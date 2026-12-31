import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/caption_button_colors.dart';
import 'package:otzaria/theme/windows_contrast_theme.dart';

/// rev8583 5: בערכת ניגודיות של Windows פקדים מושבתים בצבע הטקסט המושבת של
/// המערכת (COLOR_GRAYTEXT), וכפתור הכיתוב של מסך מלא בצבעי המערכת.
const _themes = {
  'Night sky': WindowsSystemColors.nightSky,
  'Desert': WindowsSystemColors(
    window: Color(0xFFFFFAEF),
    windowText: Color(0xFF3D3D3D),
    hotlight: Color(0xFF1C5E75),
    grayText: Color(0xFF676767),
    highlight: Color(0xFF903909),
    highlightText: Color(0xFFFFF5E3),
    buttonFace: Color(0xFFFFFAEF),
    buttonText: Color(0xFF202020),
  ),
};

Color? _textColor(WidgetTester tester, Finder text) =>
    tester.renderObject<RenderParagraph>(text).text.style?.color;

void main() {
  for (final MapEntry(key: name, value: colors) in _themes.entries) {
    testWidgets('$name: פקדים מושבתים בצבע GRAYTEXT', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: WindowsContrastTheme.build(colors, compactMenuMode: false),
          home: Scaffold(
            body: ListView(
              children: [
                const TextButton(onPressed: null, child: Text('text')),
                const FilledButton(onPressed: null, child: Text('filled')),
                const ElevatedButton(onPressed: null, child: Text('elevated')),
                const OutlinedButton(onPressed: null, child: Text('outlined')),
                const IconButton(onPressed: null, icon: Icon(Icons.add)),
                const MenuItemButton(child: Text('menu')),
              ],
            ),
          ),
        ),
      );
      for (final label in [
        'text',
        'filled',
        'elevated',
        'outlined',
        'menu',
      ]) {
        expect(
          _textColor(tester, find.text(label)),
          colors.grayText,
          reason: label,
        );
      }
      final icon = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.byIcon(Icons.add),
          matching: find.byType(RichText),
        ),
      );
      expect(icon.text.style?.color, colors.grayText, reason: 'icon');
    });

    test('$name: כפתור הכיתוב במסך מלא בצבעי המערכת', () {
      final cs = WindowsContrastTheme.build(
        colors,
        compactMenuMode: false,
      ).colorScheme;
      final normal = CaptionButtonColors.of(
        brightness: cs.brightness,
        hovering: false,
        pressed: false,
        scheme: cs,
      );
      expect(normal.icon, colors.windowText);
      for (final pressed in [false, true]) {
        final hover = CaptionButtonColors.of(
          brightness: cs.brightness,
          hovering: true,
          pressed: pressed,
          scheme: cs,
        );
        expect(hover.background, colors.highlight);
        expect(hover.icon, colors.highlightText);
      }
    });
  }

  test('בלי ערכת ניגודיות כפתור הכיתוב לא השתנה', () {
    for (final brightness in Brightness.values) {
      final cs = ColorScheme.fromSeed(
        seedColor: const Color(0xFF6750A4),
        brightness: brightness,
      );
      for (final (hovering, pressed) in [
        (false, false),
        (true, false),
        (true, true),
      ]) {
        final withScheme = CaptionButtonColors.of(
          brightness: brightness,
          hovering: hovering,
          pressed: pressed,
          scheme: cs,
        );
        final without = CaptionButtonColors.of(
          brightness: brightness,
          hovering: hovering,
          pressed: pressed,
        );
        expect(withScheme.background, without.background);
        expect(withScheme.icon, without.icon);
      }
    }
  });
}
