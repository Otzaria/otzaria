import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/theme/windows_contrast_theme.dart';

/// rev8583 4: [OnSelectedRow] לא משנה את העץ כשהשורה נבחרת או יוצאת
/// מבחירה: הפוקוס, ה-State של מה שבתוכה ומזהה צומת הנגישות נשמרים.
void main() {
  final themes = {
    'ערכת ניגודיות': WindowsContrastTheme.build(
      WindowsSystemColors.nightSky,
      compactMenuMode: false,
    ),
    'ערכה רגילה': AppThemeData.light(
      AppThemeData.createColorScheme(
        const Color(0xFF6750A4),
        Brightness.light,
      ),
      compactMenuMode: false,
    ),
  };
  for (final MapEntry(key: name, value: theme) in themes.entries) {
    testWidgets('$name: בחירה ויציאה מבחירה שומרות פוקוס, State ונגישות', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final selected = ValueNotifier(false);
      addTearDown(selected.dispose);
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: ValueListenableBuilder<bool>(
              valueListenable: selected,
              builder: (context, value, _) => OnSelectedRow(
                selected: value,
                child: Semantics(
                  label: 'שורה',
                  container: true,
                  child: TextField(controller: controller),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.showKeyboard(find.byType(TextField));
      await tester.enterText(find.byType(TextField), 'א');
      final state = tester.state(find.byType(EditableText));
      final id = tester.getSemantics(find.bySemanticsLabel('שורה')).id;

      for (final value in [true, false, true]) {
        selected.value = value;
        await tester.pump();
        expect(tester.state(find.byType(EditableText)), same(state));
        expect(
          tester
              .state<EditableTextState>(find.byType(EditableText))
              .widget
              .focusNode
              .hasFocus,
          isTrue,
          reason: 'selected=$value',
        );
        expect(
          tester.getSemantics(find.bySemanticsLabel('שורה')).id,
          id,
          reason: 'selected=$value',
        );
      }
      expect(controller.text, 'א');
      handle.dispose();
    });
  }

  testWidgets('ערכת ניגודיות: שורה שאינה נבחרת שומרת את IconTheme של ההורה', (
    tester,
  ) async {
    // למשל AppCard בגוון primary/error, שקובע את צבע הסמל מעל OnSelectedRow.
    const ambient = IconThemeData(color: Color(0xFFAA0011), size: 13);
    for (final selected in [false, true]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: themes['ערכת ניגודיות'],
          home: IconTheme.merge(
            data: ambient,
            child: OnSelectedRow(
              selected: selected,
              child: const Icon(Icons.star),
            ),
          ),
        ),
      );
      final icon = IconTheme.of(tester.element(find.byType(Icon)));
      if (selected) {
        // בשורה נבחרת הסמל בצבע טקסט הבחירה, כמו קודם.
        expect(icon.color, isNot(ambient.color));
      } else {
        expect(icon.color, ambient.color);
        expect(icon.size, ambient.size);
      }
    }
  });
}
