import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/view/search_pattern_help_dialog.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';

void main() {
  for (final theme in ['light', 'dark', 'white']) {
    for (final width in [360.0, 1200.0]) {
      testWidgets('עזרת חיפוש: $theme, רוחב $width, RTL וטקסט ×1.3', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(Size(width, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final brightness = theme == 'dark' ? Brightness.dark : Brightness.light;
        final seed = theme == 'white' ? Colors.white : const Color(0xffb85c38);
        final scheme = AppThemeData.createColorScheme(seed, brightness);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppThemeData.light(
              scheme,
              compactMenuMode: false,
              variant: theme == 'white'
                  ? AppThemeVariant.white
                  : AppThemeVariant.standard,
            ),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.3)),
              child: SettingsTextScope(
                language: SettingsLanguage.hebrew,
                child: Directionality(
                  textDirection: TextDirection.rtl,
                  child: child!,
                ),
              ),
            ),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ActionButton.neutral(
                    text: 'פתח',
                    onPressed: () => showSearchPatternHelpDialog(context),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('פתח'));
        await tester.pumpAndSettle();
        expect(find.byType(SearchPatternHelpDialog), findsOneWidget);
        expect(find.text('חיפוש עם תווים מיוחדים'), findsOneWidget);
        for (final example in searchPatternExamples) {
          final query = find.text(example.query);
          expect(query, findsOneWidget);
          await tester.ensureVisible(query);
          await tester.pump();
          expect(query.hitTestable(), findsOneWidget);
        }
        await tester.ensureVisible(find.textContaining('מחוץ ללוכסנים'));
        await tester.pump();
        expect(tester.takeException(), isNull);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(SearchPatternHelpDialog), findsNothing);
      });
    }
  }

  testWidgets('אנגלית נשמרת ב־route ו־Enter על סגור סוגר', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsTextScope(
          language: SettingsLanguage.english,
          child: Builder(
            builder: (context) => Scaffold(
              body: ActionButton.neutral(
                text: 'open',
                onPressed: () => showSearchPatternHelpDialog(context),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Searching with special characters'), findsOneWidget);
    final dialog = tester.element(find.byType(SearchPatternHelpDialog));
    expect(Directionality.of(dialog), TextDirection.ltr);
    final close = find.text('Close');
    Focus.of(tester.element(close)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(SearchPatternHelpDialog), findsNothing);
  });
}
