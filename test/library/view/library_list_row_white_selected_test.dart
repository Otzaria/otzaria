import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/view/library_rows.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/theme/theme_exports.dart';

import '../../test_helpers/memory_cache_provider.dart';
import 'library_panel_harness.dart';

/// השורה המסומנת בחלונית הספרייה. בערכת "לבן" ההבדל בצבע לבדו דק מדי, ולכן
/// נוסף קו למעלה ולמטה; בצדדים השורה נוגעת בגבול הכרטיס.
void main() {
  setUp(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  Material rowMaterial(WidgetTester tester, String title) => tester.widget(
    find
        .descendant(
          of: find.byWidgetPredicate(
            (w) => w is LibraryRow && w.title == title,
          ),
          matching: find.byType(Material),
        )
        .first,
  );

  for (final (name, seed, brightness) in [
    ('לבן בהיר', AppSeedColors.white, Brightness.light),
    ('רגיל בהיר', AppSeedColors.defaultLight, Brightness.light),
    ('רגיל כהה', AppSeedColors.defaultDark, Brightness.dark),
  ]) {
    testWidgets('$name: שורה מסומנת בתוצאות', (tester) async {
      final theme = panelTheme(seed: seed, brightness: brightness);
      final library = panelLibrary([]);
      await LibraryPanelHarness.pump(
        tester,
        state: LibraryState(
          library: library,
          searchQuery: 'ספר',
          searchResults: [
            TextBook(title: 'משנה תורה'),
            TextBook(title: 'שולחן ערוך'),
          ],
        ),
        options: PanelOptions(theme: theme, query: 'ספר'),
      );

      final marked = rowMaterial(tester, 'משנה תורה');
      expect(marked.color, theme.colorScheme.secondaryContainer);
      if (seed == AppSeedColors.white) {
        final line = theme.extension<AppSurfaceColors>()!.selectedBorder!;
        expect((line.r * 255).round(), 0x9F);
        expect(marked.color, AppThemeData.whiteSelectedFill);
        final border = marked.shape! as Border;
        for (final side in [border.top, border.bottom]) {
          expect(side.color, line);
          expect(side.width, AppTokens.borderThin);
        }
        expect(border.left, BorderSide.none);
        expect(border.right, BorderSide.none);
      } else {
        expect(marked.shape, isNull);
      }
      expect(rowMaterial(tester, 'שולחן ערוך').color, Colors.transparent);
      expect(rowMaterial(tester, 'שולחן ערוך').shape, isNull);
    });
  }

  testWidgets('רקע הסמל: תיקייה בצבע הערכה, ספר באפור', (tester) async {
    final theme = panelTheme(
      seed: AppSeedColors.defaultLight,
      brightness: Brightness.light,
    );
    await LibraryPanelHarness.pump(
      tester,
      state: LibraryState(
        library: panelLibrary([
          panelCategory('הלכה', books: (_) => [TextBook(title: 'טור')]),
        ]),
        searchQuery: 'ספר',
        searchResults: [
          TextBook(title: 'משנה תורה'),
          TextBook(title: 'שולחן ערוך'),
        ],
      ),
      options: PanelOptions(theme: theme, query: 'ספר'),
    );
    Color? badge(bool isCategory) {
      final container = tester.widget<Container>(
        find
            .descendant(
              of: find.byWidgetPredicate(
                (w) =>
                    w is LibraryRow &&
                    w.isCategory == isCategory &&
                    !w.isMarked,
              ),
              matching: find.byType(Container),
            )
            .first,
      );
      return (container.decoration! as BoxDecoration).color;
    }

    expect(badge(false), theme.colorScheme.surfaceContainerHighest);
    await LibraryPanelHarness.pump(
      tester,
      state: LibraryState(
        library: panelLibrary([
          panelCategory('הלכה', books: (_) => [TextBook(title: 'טור')]),
        ]),
      ),
      options: PanelOptions(theme: theme),
    );
    expect(badge(true), theme.colorScheme.secondaryContainer);
  });
}
