import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/lists/compact_list_row.dart';
import 'package:otzaria/widgets/lists/compact_row_edit.dart';
import 'package:otzaria/widgets/lists/inline_confirm.dart';

import 'contract_harness.dart';

void main() {
  final desktop = TargetPlatformVariant.only(TargetPlatform.windows);
  final touch = TargetPlatformVariant.only(TargetPlatform.android);

  Widget row({
    VoidCallback? onTap,
    VoidCallback? onDelete,
    bool isSelected = false,
  }) => Align(
    alignment: Alignment.topCenter,
    child: SizedBox(
      width: 368,
      child: CompactListRow(
        title: Text('כותרת ארוכה ' * 12),
        subtitle: 'שורת משנה ' * 12,
        trailingText: '10:30',
        icon: const Icon(FluentIcons.book_24_regular),
        isSelected: isSelected,
        onTap: onTap ?? () {},
        actions: [
          CompactRowAction(
            icon: FluentIcons.delete_24_regular,
            tooltip: 'מחק',
            onPressed: onDelete,
          ),
        ],
      ),
    ),
  );

  testWidgets('שורה: צפופה, שורה אחת לכותרת ולמשנה, בפינות 8', (tester) async {
    await pumpInApp(tester, row());
    final height = tester.getSize(find.byType(CompactListRow)).height;
    expect(height, inInclusiveRange(CompactListRow.minHeight, 52));
    expect(tester.takeException(), isNull);
    expect(
      firstMaterialIn(tester, find.byType(CompactListRow)).borderRadius,
      AppTokens.borderRadiusAll,
    );
  }, variant: desktop);

  testWidgets('שורה עם תוכן נוסף: התוכן מתחת לכותרת, האייקון והפעולות בראש', (
    tester,
  ) async {
    await pumpInApp(
      tester,
      Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          width: 368,
          child: CompactListRow(
            title: const Text('כותרת'),
            subtitle: 'שורת משנה',
            icon: const Icon(FluentIcons.note_24_regular),
            body: const SizedBox(height: 80, child: Text('תוכן')),
            onTap: () {},
            actions: [
              CompactRowAction(
                icon: FluentIcons.delete_24_regular,
                tooltip: 'מחק',
                onPressed: () {},
              ),
            ],
          ),
        ),
      ),
    );
    final row = tester.getRect(find.byType(CompactListRow));
    expect(row.height, greaterThan(80));
    expect(
      tester.getTopLeft(find.text('תוכן')).dy,
      greaterThan(tester.getBottomLeft(find.text('שורת משנה')).dy - 1),
    );
    expect(
      tester.getTopLeft(find.byIcon(FluentIcons.note_24_regular)).dy,
      lessThan(row.top + 16),
    );
    expect(tester.getRect(find.byTooltip('מחק')).top, lessThan(row.top + 16));
    expect(tester.takeException(), isNull);
  }, variant: touch);

  testWidgets('עכבר: הפעולות בריחוף אינן משנות את התוכן הנוסף', (
    tester,
  ) async {
    await pumpInApp(
      tester,
      Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          width: 368,
          child: CompactListRow(
            title: const Text('כותרת'),
            icon: const Icon(FluentIcons.note_24_regular),
            body: Text('תוכן ארוך ' * 20),
            onTap: () {},
            actions: [
              for (final tooltip in ['א', 'ב', 'ג', 'ד'])
                CompactRowAction(
                  icon: FluentIcons.delete_24_regular,
                  tooltip: tooltip,
                  onPressed: () {},
                ),
            ],
          ),
        ),
      ),
    );
    final body = find.textContaining('תוכן ארוך');
    final before = tester.getRect(body);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.byType(CompactListRow)));
    await tester.pumpAndSettle();
    expect(find.byTooltip('ד'), findsOneWidget);
    expect(tester.getRect(body), before);
  }, variant: desktop);

  testWidgets('עכבר: השעה מתחלפת בפעולות בריחוף, והשורה לא זזה', (
    tester,
  ) async {
    await pumpInApp(tester, row(onDelete: () {}));
    expect(find.text('10:30'), findsOneWidget);
    expect(find.byTooltip('מחק'), findsNothing);
    final size = tester.getSize(find.byType(CompactListRow));

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.byType(CompactListRow)));
    await tester.pumpAndSettle();
    expect(find.text('10:30'), findsNothing);
    expect(find.byTooltip('מחק'), findsOneWidget);
    expect(tester.getSize(find.byType(CompactListRow)), size);
  }, variant: desktop);

  testWidgets('מקלדת: מיקוד בשורה חושף את הפעולות, ו-Tab מגיע אליהן', (
    tester,
  ) async {
    var deleted = 0;
    await pumpInApp(tester, row(onDelete: () => deleted++));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(find.byTooltip('מחק'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(deleted, 1);
  }, variant: desktop);

  testWidgets('מגע: הפעולות גלויות תמיד, לצד השעה', (tester) async {
    await pumpInApp(tester, row(onDelete: () {}));
    expect(find.text('10:30'), findsOneWidget);
    expect(find.byTooltip('מחק').hitTestable(), findsOneWidget);
  }, variant: touch);

  for (final brightness in Brightness.values) {
    testWidgets('שורה נבחרת בצבעי הבחירה: ${brightness.name}', (tester) async {
      await pumpInApp(tester, row(isSelected: true), brightness: brightness);
      final cs = appTheme(brightness).colorScheme;
      expect(
        firstMaterialIn(tester, find.byType(CompactListRow)).color,
        AppSurfaces.selectedRow(cs),
      );
    });
  }

  testWidgets('עריכה בשורה: הטקסט מסומן, Enter שומר ו-Escape מבטל', (
    tester,
  ) async {
    final edit = CompactRowEdit();
    addTearDown(edit.dispose);
    final log = <String>[];
    Future<void> pump() async {
      edit.start('x', 'ישן');
      await pumpInApp(
        tester,
        CompactRowEditor(
          edit: edit,
          label: 'שם',
          onSubmit: (text) => log.add('save $text'),
          onCancel: () => log.add('cancel'),
        ),
      );
      await tester.pumpAndSettle();
    }

    await pump();
    expect(
      edit.textController.selection,
      const TextSelection(baseOffset: 0, extentOffset: 3),
    );
    await tester.enterText(find.byType(EditableText), ' חדש ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    expect(log, ['save חדש']);

    edit.focusNode.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(log, ['save חדש', 'cancel']);
  }, variant: desktop);

  testWidgets('אישור בתוך החלונית: הפוקוס על ביטול, ו-Escape מבטל', (
    tester,
  ) async {
    final log = <String>[];
    await pumpInApp(
      tester,
      InlineConfirm(
        title: 'למחוק?',
        message: 'לא ניתן לשחזר.',
        onConfirm: () => log.add('confirm'),
        onCancel: () => log.add('cancel'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(log, ['cancel'], reason: 'Enter מיד עם הפתיחה לא מוחק');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(log, ['cancel', 'cancel']);
    await tester.tap(find.text('מחק'));
    expect(log.last, 'confirm');
  }, variant: desktop);
}
