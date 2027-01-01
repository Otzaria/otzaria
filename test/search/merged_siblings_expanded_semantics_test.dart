import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/view/tantivy_search_results.dart';

/// המונה "נמצאו N תוצאות בטווח זה" בכרטיס תוצאה פותח ומקפל את שאר התוצאות.
/// קורא מסך צריך לשמוע שזה כפתור, ואם הוא פתוח או סגור.
void main() {
  testWidgets('merged results toggle reports collapsed / expanded', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: MergedSiblingsSection<String>(
              mergedCount: 3,
              siblings: const ['בראשית א, ב', 'בראשית א, ג'],
              label: (s) => s,
              groupingMode: ResultGroupingMode.sameSection,
              onOpenSibling: (_) {},
              onOpenSiblingInBackground: (_) {},
            ),
          ),
        ),
      ),
    );
    final toggle = find.bySemanticsLabel(RegExp('נמצאו 3 תוצאות'));
    expect(
      tester.getSemantics(toggle),
      isSemantics(
        isButton: true,
        hasExpandedState: true,
        isExpanded: false,
        hasTapAction: true,
      ),
    );
    expect(find.text('בראשית א, ב'), findsNothing);

    await tester.tap(find.text('נמצאו 3 תוצאות בטווח זה'));
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(toggle),
      isSemantics(
        isButton: true,
        hasExpandedState: true,
        isExpanded: true,
        hasTapAction: true,
      ),
    );
    expect(find.text('בראשית א, ב'), findsOneWidget);
    handle.dispose();
  });
}
