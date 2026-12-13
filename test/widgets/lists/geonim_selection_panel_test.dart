import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/widgets/lists/commentators_selection_panel.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';
import 'package:otzaria/widgets/navigation/nav_panel_search.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';

const _groups = [
  CommentatorGroup(title: 'חז"ל', commentators: ['ברכות']),
  CommentatorGroup(
    title: 'גאונים',
    commentators: ['האמונות והדעות', 'אגרת רב שרירא גאון'],
  ),
  CommentatorGroup(title: 'ראשונים', commentators: ['רמב"ם']),
];

Finder _row(String label) => find.widgetWithText(NavTreeTile, label);

Future<ValueNotifier<List<String>>> _mount(
  WidgetTester tester, {
  double width = 360,
  TextDirection direction = TextDirection.rtl,
  Set<String> selectedTypes = const {},
  List<CommentatorGroup> groups = _groups,
}) async {
  final selected = ValueNotifier<List<String>>(['רמב"ם']);
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(selected.dispose);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
  await tester.pumpWidget(
    MaterialApp(
      home: Directionality(
        textDirection: direction,
        child: Scaffold(
          body: ValueListenableBuilder<List<String>>(
            valueListenable: selected,
            builder: (context, value, _) => CommentatorsSelectionPanel(
              groups: groups,
              selectedCommentators: value,
              onSelectionChanged: (next) => selected.value = next,
              bookTitle: 'ספר מקור',
              typeChipKeys: const ['TARGUM', 'COMMENTARY'],
              selectedTypeChips: selectedTypes,
              commentatorsByType: const {
                'TARGUM': {'האמונות והדעות'},
                'COMMENTARY': {
                  'ברכות',
                  'אגרת רב שרירא גאון',
                  'רמב"ם',
                },
              },
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return selected;
}

void main() {
  for (final width in [360.0, 1600.0]) {
    for (final direction in TextDirection.values) {
      testWidgets('קבוצת הגאונים נבחרת ונשמרת: $width/$direction', (
        tester,
      ) async {
        final selected = await _mount(
          tester,
          width: width,
          direction: direction,
        );
        expect(find.widgetWithText(Chip, 'גאונים'), findsOneWidget);
        expect(_row('האמונות והדעות'), findsOneWidget);
        expect(_row('אגרת רב שרירא גאון'), findsOneWidget);
        final allGeonim = _row('הצג את כל הגאונים');
        await tester.ensureVisible(allGeonim);
        await tester.pumpAndSettle();
        await tester.tap(allGeonim);
        await tester.pumpAndSettle();
        expect(selected.value, [
          'האמונות והדעות',
          'אגרת רב שרירא גאון',
          'רמב"ם',
        ]);
        await tester.tap(allGeonim);
        await tester.pumpAndSettle();
        expect(selected.value, ['רמב"ם']);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('סינון סוג אינו בוחר גאונים שהוסתרו', (tester) async {
    final selected = await _mount(
      tester,
      selectedTypes: const {'TARGUM'},
    );
    expect(_row('האמונות והדעות'), findsOneWidget);
    expect(_row('אגרת רב שרירא גאון'), findsNothing);
    final allGeonim = _row('הצג את כל הגאונים');
    await tester.ensureVisible(allGeonim);
    await tester.pumpAndSettle();
    await tester.tap(allGeonim);
    await tester.pumpAndSettle();
    expect(selected.value, ['האמונות והדעות', 'רמב"ם']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('צ׳יפ גאונים משמר את שיוך קבוצת המפרשים וההערות', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final selected = await _mount(
      tester,
      groups: const [
        CommentatorGroup(
          title: 'גאונים',
          commentators: [
            'האמונות והדעות',
            'הערות על האמונות והדעות',
          ],
        ),
        CommentatorGroup(title: 'ראשונים', commentators: ['רמב"ם']),
      ],
    );
    await tester.tap(find.widgetWithText(Chip, 'גאונים'));
    await tester.pumpAndSettle();
    expect(_row('האמונות והדעות'), findsOneWidget);
    expect(_row('הערות על האמונות והדעות'), findsOneWidget);
    expect(_row('רמב"ם'), findsNothing);
    expect(selected.value, ['רמב"ם']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('חיפוש מצמצם את קבוצת הגאונים בלי למחוק בחירה אחרת', (
    tester,
  ) async {
    final selected = await _mount(tester);
    await tester.tap(find.byType(NavPanelSearchToggle));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(OtzariaSearchField), 'האמונות');
    await tester.pumpAndSettle();
    expect(_row('האמונות והדעות'), findsOneWidget);
    expect(_row('אגרת רב שרירא גאון'), findsNothing);
    expect(_row('רמב"ם'), findsNothing);
    await tester.tap(_row('הצג את כל הגאונים'));
    await tester.pumpAndSettle();
    expect(selected.value, ['האמונות והדעות', 'רמב"ם']);
    await tester.enterText(find.byType(OtzariaSearchField), '');
    await tester.pumpAndSettle();
    expect(_row('אגרת רב שרירא גאון'), findsOneWidget);
    expect(selected.value, ['האמונות והדעות', 'רמב"ם']);
    expect(tester.takeException(), isNull);
  });
}
