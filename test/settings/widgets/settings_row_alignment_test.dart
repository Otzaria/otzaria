/// שורת הגדרה נראית אותו דבר בשתי הפריסות: פקדים בצד הטקסט ופקדים מתחתיו.
library;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/settings/widgets/settings_card.dart';

const _icon = FluentIcons.settings_24_regular;
const _long =
    'הסבר ארוך מאוד שאינו נכנס בשתי שורות לצד הכפתור, ולכן השורה עוברת '
    'לפריסה שבה הכפתור יורד מתחת לטקסט ולא דוחס אותו לטור צר מדי לקריאה.';

SettingsActionTile _row(String title, String subtitle, {bool enabled = true}) =>
    SettingsActionTile.text(
      icon: _icon,
      title: title,
      subtitle: subtitle,
      enabled: enabled,
      actions: [SizedBox(key: Key(title), width: 100, height: 40)],
    );

Future<void> _pump(
  WidgetTester tester,
  List<Widget> rows, {
  TextDirection direction = TextDirection.rtl,
  bool inCard = true,
}) => tester.pumpWidget(
  MaterialApp(
    home: Directionality(
      textDirection: direction,
      child: Scaffold(
        body: Center(
          child: SizedBox(
            width: 640,
            child: inCard
                ? SettingsCard(children: rows)
                : Column(children: rows),
          ),
        ),
      ),
    ),
  ),
);

Color? _colorOf(WidgetTester tester, Finder finder) =>
    tester.renderObject<RenderParagraph>(finder).text.style?.color;

Finder _textIn(String text) =>
    find.descendant(of: find.text(text), matching: find.byType(RichText));

Finder _iconOf(String title) => find.descendant(
  of: find.ancestor(
    of: find.text(title),
    matching: find.byType(SettingsActionTile),
  ),
  matching: find.descendant(
    of: find.byIcon(_icon),
    matching: find.byType(RichText),
  ),
);

void main() {
  for (final direction in TextDirection.values) {
    for (final inCard in [true, false]) {
      testWidgets(
        'הפקדים נגמרים 16 מהקצה בשתי הפריסות (${direction.name}, כרטיס: $inCard)',
        (tester) async {
          await _pump(
            tester,
            [_row('קצרה', 'הסבר קצר'), _row('ארוכה', _long)],
            direction: direction,
            inCard: inCard,
          );
          final beside = tester.getRect(find.byKey(const Key('קצרה')));
          final below = tester.getRect(find.byKey(const Key('ארוכה')));
          expect(
            below.top,
            greaterThan(tester.getRect(find.text(_long)).bottom),
            reason: 'השורה השנייה אמורה להיות בפריסה האנכית',
          );

          final host = tester.getRect(
            find.byType(inCard ? SettingsCard : Column).first,
          );
          double inset(Rect control) => direction == TextDirection.rtl
              ? control.left - host.left
              : host.right - control.right;
          expect(inset(beside), inset(below));
          // למסגרת הכרטיס רוחב של פיקסל לכל היותר.
          expect(inset(beside), closeTo(16, 1));
        },
      );
    }
  }

  testWidgets('ההסבר והאייקון באותו גוון בשתי הפריסות', (tester) async {
    await _pump(tester, [_row('קצרה', 'הסבר קצר'), _row('ארוכה', _long)]);
    final quiet = Theme.of(tester.element(find.byType(Scaffold)))
        .colorScheme
        .onSurfaceVariant;
    expect(_colorOf(tester, _textIn('הסבר קצר')), quiet);
    expect(_colorOf(tester, _textIn(_long)), quiet);
    expect(_colorOf(tester, _iconOf('קצרה')), quiet);
    expect(_colorOf(tester, _iconOf('ארוכה')), quiet);
    expect(
      _colorOf(tester, _textIn('ארוכה')),
      _colorOf(tester, _textIn('קצרה')),
    );
  });

  testWidgets('שורה מושבתת אפורה כולה גם בפריסה האנכית', (tester) async {
    await _pump(tester, [_row('ארוכה', _long, enabled: false)]);
    final disabled = Theme.of(tester.element(find.byType(Scaffold)))
        .disabledColor;
    expect(_colorOf(tester, _textIn(_long)), disabled);
    expect(_colorOf(tester, _textIn('ארוכה')), disabled);
    expect(_colorOf(tester, _iconOf('ארוכה')), disabled);
  });

  testWidgets('צבע שנבחר במפורש לאייקון ולהסבר גובר', (tester) async {
    await _pump(tester, [
      SettingsActionTile.text(
        icon: _icon,
        iconColor: Colors.red,
        title: 'ארוכה',
        subtitle: _long,
        subtitleColor: Colors.green,
        actions: const [SizedBox(width: 100, height: 40)],
      ),
    ]);
    expect(_colorOf(tester, _iconOf('ארוכה')), Colors.red);
    expect(_colorOf(tester, _textIn(_long)), Colors.green);
  });

  testWidgets('גם ListTile שנבנה ביד בכרטיס נגמר באותו קו', (tester) async {
    await _pump(tester, [
      _row('קצרה', 'הסבר קצר'),
      const ListTile(
        title: Text('ידנית'),
        trailing: SizedBox(key: Key('ידנית'), width: 40, height: 40),
      ),
    ]);
    expect(
      tester.getRect(find.byKey(const Key('ידנית'))).left,
      tester.getRect(find.byKey(const Key('קצרה'))).left,
    );
  });

  testWidgets('columnBelowWidth מוריד את הפקד ומשאיר אותו בסוף השורה', (
    tester,
  ) async {
    SettingsActionTile tile(String title, {double? below, bool form = false}) =>
        SettingsActionTile.text(
          title: title,
          columnBelowWidth: below,
          stacked: form,
          actions: [SizedBox(key: Key(title), width: 100, height: 40)],
        );
    await _pump(tester, [
      tile('לצד'),
      tile('מתחת', below: 2000),
      tile('טופס', form: true),
    ]);
    final beside = tester.getRect(find.byKey(const Key('לצד')));
    final below = tester.getRect(find.byKey(const Key('מתחת')));
    final form = tester.getRect(find.byKey(const Key('טופס')));
    expect(below.top, greaterThan(tester.getRect(find.text('מתחת')).bottom));
    expect(below.left, beside.left);
    expect(form.right, tester.getRect(find.text('טופס')).right);
  });
}
