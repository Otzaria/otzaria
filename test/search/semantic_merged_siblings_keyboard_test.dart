import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/semantic_search/models/semantic_result_item.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_types.dart';
import 'package:otzaria/semantic_search/view/widgets/semantic_result_card.dart';

void main() {
  testWidgets('keyboard toggle inside semantic result card', (tester) async {
    var opened = 0;
    final item = SemanticResultItem(
      title: 'ספר',
      reference: 'א',
      snippetHtml: '',
      isHighlighted: false,
      id: BigInt.one,
      segment: 0,
      isPdf: false,
      filePath: 'id:1',
      source: SemanticResultSource.semantic,
      fusedScore: 1,
      mergedCount: 2,
      merged: [
        MergedSibling(
          title: 'ספר ב',
          reference: 'ב',
          id: BigInt.two,
          segment: BigInt.zero,
          isPdf: false,
          filePath: 'id:2',
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SemanticResultCard(
            item: item,
            rank: 1,
            titleText: 'א',
            snippetSpans: const [],
            vote: null,
            isPreviewed: false,
            groupIdenticalText: true,
            showSource: false,
            onTap: () {},
            onKeyEvent: (node, event) {
              if (event is! KeyDownEvent ||
                  event.logicalKey != LogicalKeyboardKey.enter ||
                  !node.children.any((child) => child.hasPrimaryFocus)) {
                return KeyEventResult.ignored;
              }
              opened++;
              return KeyEventResult.handled;
            },
            onOpenInBackground: () {},
            onVote: (_) {},
            onCopy: () async => true,
            onOpenSibling: (_) {},
            onOpenSiblingInBackground: (_) {},
          ),
        ),
      ),
    );
    final label = find.text('מופיע ב-2 מקומות');
    Focus.of(tester.element(label)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(opened, 0);
    expect(find.text('ספר ב — ב'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
    await tester.pumpAndSettle();
    expect(find.text('ספר ב — ב'), findsNothing);
    expect(opened, 0);

    Focus.of(tester.element(find.text('ספר'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(opened, 1);
  });
}
