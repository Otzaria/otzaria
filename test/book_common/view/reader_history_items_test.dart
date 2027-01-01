import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/view/reading_history_tooltip.dart';
import 'package:otzaria/widgets/controls/bar_button.dart';
import 'package:otzaria/widgets/controls/bar_split_button.dart';
import 'package:otzaria/widgets/navigation/app_top_bar.dart';

/// PR #8307: "חזרה" ו"קדימה" של ספר טקסט ושל PDF נבנים באותו קוד.
void main() {
  Future<List<AppTopBarItem>> build(
    WidgetTester tester, {
    required String keyPrefix,
    String? back,
    String? forward,
    AppTopBarPriority backPriority = AppTopBarPriority.critical,
  }) async {
    late List<AppTopBarItem> items;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            items = readerHistoryItems(
              context,
              back: ReaderBackButton(
                keyPrefix: keyPrefix,
                history: ChangeNotifier(),
                place: () => back,
                onBack: () {},
                previous: (_) => (labels: const [], go: (_) {}),
              ),
              forward: forward,
              onForward: () {},
              backPriority: backPriority,
            );
            return Row(children: [for (final item in items) item.widget]);
          },
        ),
      ),
    );
    return items;
  }

  for (final prefix in ['reader', 'pdf']) {
    testWidgets('$prefix: אותם כפתורים, מפתחות ותיאורים', (tester) async {
      var items = await build(tester, keyPrefix: prefix);
      expect(items, hasLength(1));
      final back = find.byKey(ValueKey('$prefix-back-location'));
      expect(tester.widget<BarSplitButton<int>>(back).onPressed, isNull);
      expect(items.single.menuAction!.onPressed, isNull);

      items = await build(
        tester,
        keyPrefix: prefix,
        back: 'ביצה ב.',
        forward: 'עמוד 8',
      );
      expect(
        tester.widget<BarSplitButton<int>>(back).tooltip,
        'חזרה אל ביצה ב.',
      );
      expect(items.first.menuAction!.onPressed, isNotNull);
      final forward = tester.widget<BarButton>(
        find.byKey(ValueKey('$prefix-forward-location')),
      );
      expect(forward.tooltip, 'מעבר קדימה אל עמוד 8');
      expect(items.last.menuAction!.label, 'מעבר קדימה אל עמוד 8');
      expect(items.last.priority, AppTopBarPriority.normal);
    });
  }

  testWidgets('"חזרה" עובר ל"עוד" רק כשהקורא מבקש (ספר טקסט)', (tester) async {
    final pdf = await build(tester, keyPrefix: 'pdf', back: '');
    expect(pdf.first.priority, AppTopBarPriority.critical);
    final text = await build(
      tester,
      keyPrefix: 'reader',
      back: '',
      backPriority: AppTopBarPriority.normal,
    );
    expect(text.first.priority, AppTopBarPriority.normal);
    expect(text.first.menuAction!.label, 'חזרה למיקום הקודם');
  });
}
