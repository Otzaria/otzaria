import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/lists/marked_list_row.dart';
import 'package:otzaria/widgets/lists/search_selection_list.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/widgets/navigation/panel_tab_header.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';

import '../../helpers/key_chords.dart';
import 'contract_harness.dart';

/// חוזה המקלדת של הרשימות והלשוניות המשותפות (DESIGN_SYSTEM §6.2).
void main() {
  const systems = TargetPlatformVariant({
    TargetPlatform.windows,
    TargetPlatform.macOS,
    TargetPlatform.linux,
    TargetPlatform.android,
    TargetPlatform.iOS,
  });

  Future<void> press(
    WidgetTester tester,
    LogicalKeyboardKey key, [
    int times = 1,
  ]) async {
    for (var i = 0; i < times; i++) {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }
  }

  group('SearchSelectionList', () {
    late List<int> activated;
    late ValueNotifier<List<int>> items;

    Future<void> open(WidgetTester tester, {bool Function(int)? enabled}) {
      activated = [];
      items = ValueNotifier([for (var i = 0; i < 200; i++) i]);
      final controller = TextEditingController();
      addTearDown(items.dispose);
      addTearDown(controller.dispose);
      return pumpInApp(
        tester,
        SizedBox(
          height: 400,
          child: Column(
            children: [
              Expanded(
                child: ValueListenableBuilder(
                  valueListenable: items,
                  builder: (context, items, _) => SearchSelectionList<int>(
                    items: items,
                    controller: controller,
                    hintText: 'חיפוש',
                    isEnabled: enabled,
                    onActivate: activated.add,
                    emptyBuilder: (_) => const Text('ריק'),
                    itemBuilder: (_, item) => ListTile(
                      title: Text('פריט $item'),
                      enabled: enabled?.call(item) ?? true,
                      onTap: () => activated.add(item),
                    ),
                  ),
                ),
              ),
              TextButton(onPressed: () {}, child: const Text('אחרי')),
            ],
          ),
        ),
      );
    }

    int? marked(WidgetTester tester) {
      final rows = tester
          .widgetList<MarkedListRow>(find.byType(MarkedListRow))
          .where((row) => row.isMarked);
      if (rows.isEmpty) return null;
      final title = tester.widget<Text>(
        find.descendant(
          of: find.byWidget(rows.single),
          matching: find.byType(Text),
        ),
      );
      return int.parse(title.data!.split(' ').last);
    }

    bool fieldFocused(WidgetTester tester) =>
        FocusManager.instance.primaryFocus!.context!
            .findAncestorWidgetOfExactType<OtzariaSearchField>() !=
        null;

    testWidgets('חיצים מסמנים, מדלגים על מושבת, וההקלדה נשארת בשדה', (
      tester,
    ) async {
      await open(tester, enabled: (item) => item != 1);
      await tester.pumpAndSettle();
      expect(marked(tester), isNull);
      await press(tester, LogicalKeyboardKey.arrowDown, 2);
      expect(marked(tester), 2);
      expect(fieldFocused(tester), isTrue);
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(marked(tester), 0);
      await press(tester, LogicalKeyboardKey.enter);
      expect(activated, [0]);
    }, variant: systems);

    testWidgets('החזקת חץ ודפדוף מגיעים לשורות שעוד לא נבנו', (tester) async {
      await open(tester);
      await tester.pumpAndSettle();
      expect(find.text('פריט 60'), findsNothing);
      await tester.sendKeyChord(
        LogicalKeyboardKey.arrowDown,
        const [],
        repeats: 60,
      );
      await tester.pumpAndSettle();
      expect(marked(tester), 60);
      await press(tester, LogicalKeyboardKey.pageDown, 3);
      final after = marked(tester)!;
      expect(after, greaterThan(62));
      await press(tester, LogicalKeyboardKey.enter);
      expect(activated, [after]);
    }, variant: systems);

    testWidgets('Enter בלי סימון: רק כשנשארה התאמה אחת, והחזקה פועלת פעם אחת', (
      tester,
    ) async {
      await open(tester);
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.enter);
      expect(activated, isEmpty);
      items.value = [7];
      await tester.pumpAndSettle();
      await tester.sendKeyChord(LogicalKeyboardKey.enter, const [], repeats: 3);
      await tester.pumpAndSettle();
      expect(activated, [7]);
    }, variant: systems);

    testWidgets('חץ עם מקש צירוף לא מזיז את הסימון', (tester) async {
      await open(tester);
      await tester.pumpAndSettle();
      for (final modifier in const [
        LogicalKeyboardKey.controlLeft,
        LogicalKeyboardKey.shiftLeft,
        LogicalKeyboardKey.altLeft,
        LogicalKeyboardKey.metaLeft,
      ]) {
        await tester.sendKeyChord(LogicalKeyboardKey.arrowDown, [modifier]);
        await tester.pumpAndSettle();
        expect(marked(tester), isNull, reason: modifier.debugName);
      }
    }, variant: systems);

    testWidgets('Tab: השורה המסומנת, ומשם ישר אל מה שאחרי הרשימה', (
      tester,
    ) async {
      await open(tester);
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.arrowDown, 3);
      await press(tester, LogicalKeyboardKey.tab);
      expect(fieldFocused(tester), isFalse);
      await press(tester, LogicalKeyboardKey.enter);
      expect(activated, [2]);
      await press(tester, LogicalKeyboardKey.tab);
      expect(
        FocusManager.instance.primaryFocus!.context!
            .findAncestorWidgetOfExactType<TextButton>(),
        isNotNull,
      );
    }, variant: systems);
  });

  group('MarkedListRow', () {
    testWidgets('Tab נוחת על המסומנת, ומקש התפריט פותח את התפריט שלה', (
      tester,
    ) async {
      const listKey = ValueKey('list');
      final chosen = <int>[];
      await pumpInApp(
        tester,
        Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: (_, event) =>
              MarkedListRow.openMenu(tester.element(find.byKey(listKey)), event)
              ? KeyEventResult.handled
              : KeyEventResult.ignored,
          child: Column(
            children: [
              const TextField(autofocus: true),
              MarkedListFocusGroup(
                key: listKey,
                child: Column(
                  children: [
                    for (var i = 0; i < 4; i++)
                      MarkedListRow(
                        isMarked: i == 2,
                        child: AppContextMenuRegion(
                          menuBuilder: (_, _) => [
                            AppContextMenuEntry(
                              label: 'פעולה $i',
                              onTap: () => chosen.add(i),
                            ),
                          ],
                          child: TextButton(
                            onPressed: () => chosen.add(10 + i),
                            child: Text('שורה $i'),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyChord(LogicalKeyboardKey.f10, const [
        LogicalKeyboardKey.shiftLeft,
      ]);
      await tester.pumpAndSettle();
      expect(find.text('פעולה 2'), findsOneWidget);
      await press(tester, LogicalKeyboardKey.escape);
      expect(find.text('פעולה 2'), findsNothing);

      await press(tester, LogicalKeyboardKey.tab);
      await press(tester, LogicalKeyboardKey.enter);
      expect(chosen, [12]);
      await press(tester, LogicalKeyboardKey.tab);
      await press(tester, LogicalKeyboardKey.enter);
      expect(chosen, [12, 13]);
    }, variant: systems);
  });

  testWidgets('PanelTabView: Tab לא מגיע ללשונית מוסתרת, והיא נשמרת', (
    tester,
  ) async {
    final tabs = TabController(length: 2, vsync: tester);
    addTearDown(tabs.dispose);
    await pumpInApp(
      tester,
      PanelTabView(
        controller: tabs,
        children: const [
          _KeptField(hint: 'א'),
          _KeptField(hint: 'ב'),
        ],
      ),
    );
    await tester.enterText(find.byType(TextField), 'טקסט');
    tabs.index = 1;
    await tester.pumpAndSettle();
    for (var i = 0; i < 4; i++) {
      await press(tester, LogicalKeyboardKey.tab);
      final field = FocusManager.instance.primaryFocus!.context!
          .findAncestorWidgetOfExactType<_KeptField>();
      expect(field?.hint, anyOf(isNull, 'ב'), reason: 'Tab $i');
    }
    tabs.index = 0;
    await tester.pumpAndSettle();
    expect(find.text('טקסט'), findsOneWidget);
  }, variant: systems);
}

class _KeptField extends StatefulWidget {
  const _KeptField({required this.hint});

  final String hint;

  @override
  State<_KeptField> createState() => _KeptFieldState();
}

class _KeptFieldState extends State<_KeptField>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return TextField(decoration: InputDecoration(hintText: widget.hint));
  }
}
