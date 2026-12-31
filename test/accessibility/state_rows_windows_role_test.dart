// שורות מתג / רדיו / תיבת סימון חייבות להגיע לקורא המסך ב-Windows עם המצב
// שלהן. המנוע של Windows (accessibility_bridge.cc, SetRoleFromFlutterUpdate)
// בוחר תפקיד לפי סדר קבוע: isButton קודם לכול, ומצב מסומן/מופעל מתווסף רק
// לתפקידי switch / checkbox / radio. צומת ממוזג שיש בו גם isButton וגם מצב
// מוקרא כ"לחצן" בלי מופעל/כבוי.
import 'dart:ui' show CheckedState, Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/view/widgets/plugin_group_member_tile.dart';
import 'package:otzaria/settings/widgets/settings_card.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/text_display/view/text_display_profile_editor.dart';
import 'package:otzaria/tools/calendar/dialogs/calendar_print_zmanim_picker.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_print_options.dart';

/// התפקיד שהמנוע של Windows ייתן לצומת, באותו סדר כמו במנוע.
String windowsRole(SemanticsData d) {
  if (d.flagsCollection.isButton) return 'button';
  if (d.flagsCollection.isTextField) return 'textField';
  if (d.flagsCollection.isHeader) return 'header';
  if (d.flagsCollection.isImage) return 'image';
  if (d.flagsCollection.isLink) return 'link';
  final checked = d.flagsCollection.isChecked != CheckedState.none;
  if (d.flagsCollection.isInMutuallyExclusiveGroup && checked) return 'radio';
  if (checked) return 'checkbox';
  if (d.flagsCollection.isToggled != Tristate.none) return 'switch';
  return 'other';
}

Future<void> _pump(WidgetTester tester, Widget child, {double width = 900}) {
  tester.view.physicalSize = Size(width, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  return tester.pumpWidget(
    MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(body: Center(child: child)),
      ),
    ),
  );
}

SemanticsData _data(WidgetTester tester, String text) =>
    tester.getSemantics(find.text(text).first).getSemanticsData();

void main() {
  for (final width in [900.0, 250.0, 200.0]) {
    testWidgets('SettingsSwitchTile ברוחב $width: switch עם מצב ושם', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      for (final on in [true, false]) {
        await _pump(
          tester,
          SizedBox(
            width: width,
            child: SettingsSwitchTile(
              title: 'הצג הערות',
              subtitle: 'תיאור',
              value: on,
              onChanged: (_) {},
            ),
          ),
          width: width,
        );
        final d = _data(tester, 'הצג הערות');
        expect(windowsRole(d), 'switch', reason: 'מופעל=$on');
        expect(d.label, contains('הצג הערות'));
        expect(
          d.flagsCollection.isToggled,
          on ? Tristate.isTrue : Tristate.isFalse,
        );
        expect(d.hasAction(SemanticsAction.tap), isTrue);
      }
      handle.dispose();
    });
  }

  testWidgets('שורת מתג עם פעולה נוספת שומרת על צמתים נפרדים', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await _pump(
      tester,
      SettingsSwitchTile(
        title: 'סדר אישי באיתור',
        value: true,
        onChanged: (_) {},
        extraActions: [
          IconButton(
            tooltip: 'איפוס הסדר האישי',
            icon: const Icon(Icons.refresh),
            onPressed: () {},
          ),
        ],
      ),
    );

    final row = _data(tester, 'סדר אישי באיתור');
    expect(windowsRole(row), 'button');
    expect(row.hasAction(SemanticsAction.tap), isTrue);
    final toggle = tester.getSemantics(find.byType(Switch)).getSemanticsData();
    expect(windowsRole(toggle), 'switch');
    expect(toggle.hasAction(SemanticsAction.tap), isTrue);
    final reset = tester
        .getSemantics(find.byTooltip('איפוס הסדר האישי'))
        .getSemanticsData();
    expect(windowsRole(reset), 'button');
    expect(reset.hasAction(SemanticsAction.tap), isTrue);
    handle.dispose();
  });

  testWidgets('SettingsActionTile.radioOption: radio עם מצב ושם', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await _pump(
      tester,
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SettingsActionTile.radioOption(
            title: 'אפשרות א',
            selected: true,
            onTap: () {},
          ),
          SettingsActionTile.radioOption(
            title: 'אפשרות ב',
            selected: false,
            onTap: () {},
          ),
        ],
      ),
    );
    for (final (text, selected) in [('אפשרות א', true), ('אפשרות ב', false)]) {
      final d = _data(tester, text);
      expect(windowsRole(d), 'radio', reason: text);
      expect(
        d.flagsCollection.isChecked,
        selected ? CheckedState.isTrue : CheckedState.isFalse,
      );
      expect(d.hasAction(SemanticsAction.tap), isTrue);
    }
    handle.dispose();
  });

  testWidgets('PluginGroupMemberTile: checkbox עם מצב ושם', (tester) async {
    final handle = tester.ensureSemantics();
    for (final selected in [true, false]) {
      await _pump(
        tester,
        SizedBox(
          width: 120,
          height: 120,
          child: PluginGroupMemberTile(
            title: 'לוח שנה',
            icon: Icons.abc,
            selected: selected,
            onToggle: () {},
          ),
        ),
      );
      final d = tester
          .getSemantics(find.byType(PluginGroupMemberTile))
          .getSemanticsData();
      expect(windowsRole(d), 'checkbox', reason: 'נבחר=$selected');
      expect(d.label, 'לוח שנה');
      expect(d.hasAction(SemanticsAction.tap), isTrue);
    }
    handle.dispose();
  });

  testWidgets('followNikudChip: switch עם מצב', (tester) async {
    final handle = tester.ensureSemantics();
    for (final linked in [true, false]) {
      await _pump(
        tester,
        Builder(
          builder: (context) => TextDisplayProfileEditor.followNikudChip(
            context,
            profile: TextDisplayProfile(
              teamim: linked
                  ? TeamimVisibility.followNikud
                  : TeamimVisibility.show,
            ),
            onChanged: (_) {},
            textStyle: const TextStyle(),
          ),
        ),
      );
      final node = find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.toggled != null,
      );
      final d = tester.getSemantics(node.first).getSemanticsData();
      expect(windowsRole(d), 'switch', reason: 'מקושר=$linked');
      expect(d.label, isNotEmpty);
      expect(d.hasAction(SemanticsAction.tap), isTrue);
    }
    handle.dispose();
  });

  testWidgets('בורר זמני ההדפסה: כל שורת זמן היא checkbox עם שם', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await _pump(
      tester,
      SizedBox(
        width: 500,
        child: CalendarPrintZmanimPicker(
          view: CalendarPrintView.day,
          selection: const {},
          onChanged: (_) {},
        ),
      ),
    );
    final boxes = find.byType(Checkbox);
    expect(boxes, findsWidgets);
    final d = tester.getSemantics(boxes.first).getSemanticsData();
    expect(windowsRole(d), 'checkbox');
    expect(d.label, isNotEmpty, reason: 'שם הזמן על צומת תיבת הסימון');
    expect(d.hasAction(SemanticsAction.tap), isTrue);
    handle.dispose();
  });
}
