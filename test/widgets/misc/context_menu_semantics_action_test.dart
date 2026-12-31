import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';

/// תפריט ההקשר (העתקה, דיווח על טעות, פתיחה בכרטיסייה חדשה...) נפתח בלחיצה
/// ימנית או בלחיצה ארוכה במגע. קורא מסך לא יכול לעשות אף אחת מהן על שורה,
/// ולכן לאזור יש פעולת נגישות בשם "תפריט הקשר" שפותחת אותו.
const _menuAction = CustomSemanticsAction(label: 'תפריט הקשר');

Widget _app(Widget child) => MaterialApp(
  home: Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(body: Center(child: child)),
  ),
);

void main() {
  testWidgets('a screen reader action opens the context menu', (tester) async {
    final handle = tester.ensureSemantics();
    var built = 0;
    await tester.pumpWidget(
      _app(
        AppContextMenuRegion(
          menuBuilder: (_, _) {
            built++;
            return [AppContextMenuEntry(label: 'העתק', onTap: () {})];
          },
          child: const Text('ויאמר משה אל העם'),
        ),
      ),
    );
    final node = tester.getSemantics(find.text('ויאמר משה אל העם'));
    expect(node, isSemantics(customActions: [_menuAction]));
    expect(find.text('העתק'), findsNothing);

    tester.binding.pipelineOwner.semanticsOwner!.performAction(
      node.id,
      SemanticsAction.customAction,
      CustomSemanticsAction.getIdentifier(_menuAction),
    );
    await tester.pumpAndSettle();
    expect(built, 1);
    expect(find.text('העתק'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('accessibility prepares the same target as a secondary tap', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    Offset? prepared;
    Offset? builtAt;
    await tester.pumpWidget(
      _app(
        AppContextMenuRegion(
          onSecondaryTapDown: (details) => prepared = details.globalPosition,
          menuBuilder: (_, position) {
            builtAt = position;
            return [AppContextMenuEntry(label: 'העתק', onTap: () {})];
          },
          child: const SizedBox(width: 180, height: 64, child: Text('שורה')),
        ),
      ),
    );
    final node = tester.getSemantics(find.text('שורה'));
    tester.binding.pipelineOwner.semanticsOwner!.performAction(
      node.id,
      SemanticsAction.customAction,
      CustomSemanticsAction.getIdentifier(_menuAction),
    );
    await tester.pumpAndSettle();
    expect(builtAt, isNotNull);
    expect(prepared, builtAt);
    handle.dispose();
  });

  testWidgets('the line keeps a single semantics node', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      _app(
        AppContextMenuRegion(
          menuBuilder: (_, _) => const [],
          child: const Text('שורה'),
        ),
      ),
    );
    final node = tester.getSemantics(find.text('שורה'));
    expect(node.label, 'שורה');
    expect(
      node.mergeAllDescendantsIntoThisNode || node.childrenCount == 0,
      isTrue,
    );
    handle.dispose();
  });

  testWidgets('a line inside a region with its own menu opens its own menu', (
    tester,
  ) async {
    // כמו בקורא: אזור עוטף (AppSelectionArea) ובתוכו אזור לכל שורה.
    final handle = tester.ensureSemantics();
    final opened = <String>[];
    Widget region(String name, Widget child) => AppContextMenuRegion(
      menuBuilder: (_, _) {
        opened.add(name);
        return const [];
      },
      child: child,
    );
    await tester.pumpWidget(
      _app(
        region(
          'outer',
          ListView(
            children: [
              region('א', const Text('שורה א')),
              region('ב', const Text('שורה ב')),
            ],
          ),
        ),
      ),
    );
    for (final name in ['א', 'ב']) {
      tester.binding.pipelineOwner.semanticsOwner!.performAction(
        tester.getSemantics(find.text('שורה $name')).id,
        SemanticsAction.customAction,
        CustomSemanticsAction.getIdentifier(_menuAction),
      );
      await tester.pumpAndSettle();
      expect(opened.last, name);
    }
    handle.dispose();
  });
}
