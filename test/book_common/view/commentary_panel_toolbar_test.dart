import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/view/commentary_panel_toolbar.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';

void main() {
  for (final mode in ['light', 'dark', 'white']) {
    for (final width in [360.0, 1000.0]) {
      for (final scale in [1.0, 1.3]) {
        testWidgets('סרגל מפרשים $mode width=$width scale=$scale (#6183)', (
          tester,
        ) async {
          tester.view.physicalSize = Size(width, 600);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final colors = ColorScheme.fromSeed(
            seedColor: mode == 'white' ? Colors.white : Colors.blue,
            brightness: mode == 'dark' ? Brightness.dark : Brightness.light,
          );
          final theme = mode == 'dark'
              ? AppThemeData.dark(colors, compactMenuMode: false)
              : AppThemeData.light(
                  colors,
                  compactMenuMode: false,
                  variant: mode == 'white'
                      ? AppThemeVariant.white
                      : AppThemeVariant.standard,
                );
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              builder: (context, child) => Directionality(
                textDirection: TextDirection.rtl,
                child: MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: TextScaler.linear(scale),
                  ),
                  child: child!,
                ),
              ),
              home: Scaffold(
                body: Align(
                  alignment: AlignmentDirectional.topStart,
                  child: SizedBox(
                    width: width == 360 ? 280 : 500,
                    child: CommentaryPanelToolbar(
                      onOpenFilter: () {},
                      allExpanded: true,
                      onToggleAllExpanded: () {},
                      onOpenInNewTab: () {},
                      onOpenSearch: () {},
                    ),
                  ),
                ),
              ),
            ),
          );
          expect(find.byType(IconButton), findsNWidgets(4));
          final bounds = tester.getRect(find.byType(CommentaryPanelToolbar));
          final buttons = [
            for (var i = 0; i < 4; i++)
              tester.getRect(find.byType(IconButton).at(i)),
          ]..sort((a, b) => a.left.compareTo(b.left));
          for (final button in buttons) {
            expect(button.left, greaterThanOrEqualTo(bounds.left));
            expect(button.right, lessThanOrEqualTo(bounds.right));
          }
          for (var i = 1; i < buttons.length; i++) {
            expect(buttons[i].left, greaterThanOrEqualTo(buttons[i - 1].right));
          }
          expect(tester.takeException(), isNull);
        });
      }
    }
  }

  testWidgets('אין בסרגל חץ למפרש הבא (#7157)', (tester) async {
    for (final language in SettingsLanguage.values) {
      await tester.pumpWidget(
        MaterialApp(
          home: SettingsTextScope(
            language: language,
            child: Scaffold(
              body: CommentaryPanelToolbar(
                onOpenFilter: () {},
                allExpanded: true,
                onToggleAllExpanded: () {},
                onOpenInNewTab: () {},
                onOpenSearch: () {},
              ),
            ),
          ),
        ),
      );
      expect(find.byIcon(FluentIcons.arrow_down_24_regular), findsNothing);
      expect(find.byTooltip('המפרש הבא'), findsNothing);
      expect(find.byTooltip('Next commentator'), findsNothing);
      expect(find.byType(IconButton), findsNWidgets(4));
    }
  });
}
