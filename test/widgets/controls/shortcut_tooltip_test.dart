// הבלון של פקד בלי שם גלוי: השם מודגש, ומתחתיו הקיצור קטן יותר.
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:otzaria/widgets/controls/bar_button.dart';
import 'package:otzaria/widgets/controls/shortcut_tooltip.dart';
import 'package:otzaria/widgets/navigation/responsive_action_bar.dart';

import '../../support/golden_fonts.dart';

Future<RenderParagraph> _hover(
  WidgetTester tester, {
  String shortcut = 'CTRL + SHIFT + F',
  Brightness brightness = Brightness.light,
  bool compact = false,
  double textScale = 1,
}) async {
  final cs = ColorScheme.fromSeed(
    seedColor: Colors.brown,
    brightness: brightness,
  );
  await tester.pumpWidget(
    MaterialApp(
      theme: brightness == Brightness.dark
          ? AppThemeData.dark(cs, compactMenuMode: compact)
          : AppThemeData.light(cs, compactMenuMode: compact),
      builder: (context, child) => MediaQuery.withClampedTextScaling(
        minScaleFactor: textScale,
        maxScaleFactor: textScale,
        child: Directionality(textDirection: TextDirection.rtl, child: child!),
      ),
      home: Center(
        child: ShortcutTooltip(
          label: 'חיפוש',
          shortcut: shortcut,
          child: const SizedBox.square(dimension: 40),
        ),
      ),
    ),
  );
  final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
  addTearDown(gesture.removePointer);
  await gesture.addPointer(location: Offset.zero);
  await gesture.moveTo(tester.getCenter(find.byType(ShortcutTooltip)));
  await tester.pump(const Duration(seconds: 2));
  await tester.pumpAndSettle();
  return tester.renderObject<RenderParagraph>(
    find.textContaining('חיפוש', findRichText: true),
  );
}

void main() {
  setUpAll(loadGoldenFonts);

  for (final brightness in Brightness.values) {
    for (final compact in [false, true]) {
      for (final textScale in [1.0, 1.3, 2.0]) {
        testWidgets(
          'השם מודגש, והקיצור קטן בשורה שמתחתיו '
          '(${brightness.name}, ${compact ? 'מצומצם' : 'רגיל'}, $textScale)',
          (
            tester,
          ) async {
            final text = await _hover(
              tester,
              brightness: brightness,
              compact: compact,
              textScale: textScale,
            );
            final plain = text.text.toPlainText();
            expect(plain, 'חיפוש\nCTRL + SHIFT + F');
            TextBox boxAt(int start, int end) => text
                .getBoxesForSelection(
                  TextSelection(baseOffset: start, extentOffset: end),
                )
                .first;
            final name = boxAt(0, 5);
            final shortcut = boxAt(6, plain.length);
            expect(shortcut.top, greaterThanOrEqualTo(name.bottom - 1));
            expect(
              shortcut.bottom - shortcut.top,
              lessThan(name.bottom - name.top),
            );
            // שתי שורות בלבד: הקיצור לא נשבר.
            expect(text.size.height, closeTo(shortcut.bottom, 2));

            final spans = (text.text as TextSpan).children!.single as TextSpan;
            final [title as TextSpan, keys as TextSpan] = spans.children!;
            expect(title.style!.fontWeight, FontWeight.w600);
            expect(keys.style!.fontWeight, isNull);
          },
        );
      }
    }
  }

  testWidgets('בלי קיצור: השם לבדו, בלי שורה ריקה', (tester) async {
    final text = await _hover(tester, shortcut: '');
    expect(text.text.toPlainText(), 'חיפוש');
  });

  for (final (name, build) in <(String, Widget Function(String?))>[
    (
      'AppIconButton',
      (shortcut) => AppIconButton(
        icon: const Icon(FluentIcons.print_24_regular),
        tooltip: 'הדפסה',
        shortcut: shortcut,
        onPressed: () {},
      ),
    ),
    (
      'BarButton.icon',
      (shortcut) => BarButton.icon(
        icon: FluentIcons.print_24_regular,
        tooltip: 'הדפסה',
        shortcut: shortcut,
        onPressed: () {},
      ),
    ),
    (
      'ActionButtonData.simple (IconButton)',
      (shortcut) => ActionButtonData.simple(
        icon: FluentIcons.print_24_regular,
        tooltip: 'הדפסה',
        shortcut: shortcut,
        onPressed: () {},
        compact: false,
        visual: ActionButtonVisual.iconButton,
      ).widget,
    ),
  ]) {
    testWidgets('$name: שתי שורות בבלון, ושם אחד עם הקיצור לקורא המסך', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      Future<void> pump(String? shortcut) => tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(body: Center(child: build(shortcut))),
          ),
        ),
      );

      await pump('CTRL + P');
      expect(find.byTooltip('הדפסה\nCTRL + P'), findsOneWidget);
      expect(
        tester.getSemantics(find.byTooltip('הדפסה\nCTRL + P')),
        isSemantics(
          isButton: true,
          hasTapAction: true,
          tooltip: 'הדפסה (CTRL + P)',
        ),
      );
      final size = tester.getSize(find.byType(IconButton));

      // בלי קיצור: בלון רגיל, ואותו גודל.
      await pump(null);
      expect(tester.widget<Tooltip>(find.byType(Tooltip)).message, 'הדפסה');
      expect(
        tester.getSemantics(find.byType(IconButton)),
        isSemantics(isButton: true, tooltip: 'הדפסה'),
      );
      expect(tester.getSize(find.byType(IconButton)), size);
      handle.dispose();
    });

    // "חזור (Esc)" בהגדרות שהופך ל"חזרה לקריאה", ו-X של כרטיסיה שנבחרה.
    testWidgets('$name: קיצור שבא והולך אינו מאבד את המיקוד', (tester) async {
      late FocusNode node;
      FocusNode current() =>
          Focus.of(tester.element(find.byIcon(FluentIcons.print_24_regular)));
      for (final shortcut in ['CTRL + P', '', 'CTRL + P']) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: Center(child: build(shortcut))),
          ),
        );
        if (find.byTooltip('הדפסה\nCTRL + P').evaluate().isEmpty) {
          expect(find.byTooltip('הדפסה'), findsOneWidget);
          expect(
            tester.getSemantics(find.byType(IconButton)),
            isSemantics(isButton: true, tooltip: 'הדפסה'),
          );
        }
        if (primaryFocus?.context?.widget is! Focus ||
            primaryFocus is FocusScopeNode) {
          node = current()..requestFocus();
          await tester.pump();
        }
        expect(current(), same(node));
        expect(primaryFocus, same(node));
      }
    });
  }

  test('בתפריט "עוד" השם והקיצור נשארים בשורה אחת', () {
    ActionButtonData action([String? shortcut]) => ActionButtonData.simple(
      icon: FluentIcons.print_24_regular,
      tooltip: 'הדפסה',
      shortcut: shortcut,
      onPressed: null,
      compact: false,
    );
    expect(action('CTRL + P').menuLabel, 'הדפסה (CTRL + P)');
    expect(action().menuLabel, 'הדפסה');
  });
}
