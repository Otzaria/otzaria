import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/view/library_rows.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/side_panels/side_panel_frame.dart';
import 'package:otzaria/search/view/search_panel_rows.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/widgets/layout/context_overlay_panel.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';

import '../../design_system/density/density_harness.dart';
import '../../helpers/memory_settings_cache.dart';
import '../../library/view/library_panel_harness.dart';

/// "מצומצם" בחלוניות האיתור והחיפוש, ובתחתית המשותפת. ברגיל המידות נשארות בדיוק
/// כמו לפני שהחלוניות הגיבו לצפיפות.
void main() {
  setUp(() => Settings.init(cacheProvider: MemorySettingsCache()));

  ThemeData theme({required bool compact, bool touch = false}) =>
      DensityHost.theme(compact: compact).copyWith(
        materialTapTargetSize: touch
            ? MaterialTapTargetSize.padded
            : MaterialTapTargetSize.shrinkWrap,
      );

  Future<LibraryPanelHarness> pumpLibrary(
    WidgetTester tester, {
    required bool compact,
    bool touch = false,
  }) => LibraryPanelHarness.live(
    tester,
    library: panelLibrary([
      panelCategory(
        'הלכה',
        books: (self) => [
          for (var i = 0; i < 40; i++)
            TextBook(title: 'ספר $i', order: i, category: self),
        ],
      ),
      panelCategory('תנ"ך'),
    ]),
    options: PanelOptions(
      theme: theme(compact: compact, touch: touch),
    ),
  );

  Rect panelRect(WidgetTester tester) =>
      tester.getRect(find.byType(SidePanelFrame));

  testWidgets('ספרייה: המגירות והשורות זהות ברגיל ובמצומצם', (tester) async {
    // מגובה השורה נגזרים הכותרות הדבוקות והתנועה של המגירות.
    for (final touch in [false, true]) {
      final measured = <(Size, Size, double)>[];
      for (final compact in [false, true]) {
        await tester.pumpWidget(const SizedBox.shrink());
        final harness = await pumpLibrary(
          tester,
          compact: compact,
          touch: touch,
        );
        await harness.tapRow(tester, 'הלכה');
        measured.add((
          tester.getSize(panelRow('הלכה')),
          tester.getSize(panelRow('ספר 1')),
          panelRect(tester).right -
              tester.getRect(find.byType(OtzariaSearchField)).right,
        ));
      }
      expect(measured[1], measured[0]);
      expect(
        measured[1].$2.height,
        greaterThanOrEqualTo(kLibraryInnerRowHeight),
      );
    }
  });

  group('רכיבי השורות של חלונית החיפוש', () {
    Future<Size> rowSize(
      WidgetTester tester, {
      required bool compact,
      bool touch = false,
      VoidCallback? onTap,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme(compact: compact, touch: touch),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: SizedBox(
                width: 330,
                child: SearchPanelRow(title: 'שורה', onTap: onTap),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return tester.getSize(find.byType(SearchPanelRow));
    }

    testWidgets('44 ברגיל ו-40 במצומצם; במגע שורה לחיצה נשארת 48', (
      tester,
    ) async {
      expect((await rowSize(tester, compact: false)).height, 44);
      expect((await rowSize(tester, compact: true)).height, 40);
      for (final compact in [false, true]) {
        final size = await rowSize(
          tester,
          compact: compact,
          touch: true,
          onTap: () {},
        );
        expect(size.height, 48);
      }
    });

    testWidgets('הרווח מעל מקטע: 16 ברגיל ו-8 במצומצם', (tester) async {
      final host = DensityHost(tester);
      await host.pump(
        const Align(
          alignment: Alignment.topCenter,
          child: SearchPanelSection(title: 'היקף', children: [Text('שורה')]),
        ),
      );
      double gap() =>
          tester.getTopLeft(find.text('היקף')).dy -
          tester.getTopLeft(find.byType(SearchPanelSection)).dy;
      expect(gap(), 16);
      await host.switchTo(compact: true);
      expect(gap(), 8);
    });
  });

  testWidgets('התחתית המשותפת של החלוניות: 16/8 ברגיל, 8/4 במצומצם', (
    tester,
  ) async {
    final host = DensityHost(tester);
    await host.pump(
      const SidePanelFrame(
        icon: Icons.abc,
        title: 'חלונית',
        footer: SizedBox(key: ValueKey('footer'), height: 20),
        child: SizedBox.expand(),
      ),
    );
    Offset inset() =>
        tester.getBottomRight(find.byType(SidePanelFrame)) -
        tester.getBottomRight(find.byKey(const ValueKey('footer')));
    expect(inset(), const Offset(16, 8));
    await host.switchTo(compact: true);
    expect(inset(), const Offset(8, 4));
  });

  testWidgets('החלונית נפתחת ברוחב המשותף גם בחלון רחב במצומצם', (
    tester,
  ) async {
    await pumpLibrary(tester, compact: true);
    expect(find.byType(ContextOverlayPanel), findsOneWidget);
    expect(panelRect(tester).width, closeTo(440, 8));
  });
}
