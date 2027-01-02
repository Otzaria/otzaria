// "אוטומטי" מחליף צפיפות כשגובה החלון חוצה את 480: השורות מתכווצות או גדלות,
// והפקד שהמיקוד במקלדת עליו יצא מהתצוגה של חלונית החיפוש.
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/navigation/side_panels/side_panels_controller.dart';
import 'package:otzaria/navigation/view/main_window_screen.dart';
import 'package:otzaria/search/view/search_dialog.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/theme/theme_exports.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../support/golden_fonts.dart';
import 'small_screens_fixture.dart';

void main() {
  setUpAll(loadGoldenFonts);

  testWidgets(
    'חלונית החיפוש: החלפת צפיפות משאירה את הפקד הממוקד בתצוגה',
    (tester) async {
      const tall = Size(1000, 500);
      const short = Size(1000, 470);
      await Settings.init(cacheProvider: MemorySettingsCache());
      tester.view
        ..physicalSize = tall
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      Future<void> settle() async {
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      final wrap = smallScreenProviders(
        tester,
        screen: SmallScreen.reader,
        size: tall,
      );
      await tester.pumpWidget(
        wrap(
          MaterialApp(
            localizationsDelegates: const [
              GlobalCupertinoLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
            ],
            supportedLocales: const [Locale('he', 'IL')],
            locale: const Locale('he', 'IL'),
            builder: (context, child) => Theme(
              data: AppThemeData.light(
                ColorScheme.fromSeed(seedColor: Colors.brown),
                compactMenuMode: AppDensity.isSmallWindow(
                  MediaQuery.sizeOf(context),
                ),
              ),
              child: child!,
            ),
            home: const MainWindowScreen(),
          ),
        ),
      );
      await settle();
      SidePanelsController.current.open(SidePanel.search);
      addTearDown(SidePanelsController.current.close);
      await settle();

      final chips = find.descendant(
        of: find.byType(SearchDialog),
        matching: find.byType(FilterChip),
      );
      expect(chips, findsWidgets);
      var moved = 0;
      for (var i = 0; i < chips.evaluate().length; i++) {
        final chip = chips.at(i);
        for (final (from, to) in [(tall, short), (short, tall)]) {
          tester.view.physicalSize = from;
          await settle();
          await tester.ensureVisible(chip);
          await settle();
          final node = Focus.of(
            tester.element(
              find.descendant(of: chip, matching: find.byType(Text)),
            ),
          )..requestFocus();
          final before = tester.getRect(chip);
          tester.view.physicalSize = to;
          await settle();
          expect(primaryFocus, same(node));
          final scrollable = Scrollable.of(tester.element(chip));
          final box = scrollable.context.findRenderObject()! as RenderBox;
          final view = (box.localToGlobal(Offset.zero) & box.size).inflate(0.5);
          final rect = tester.getRect(chip);
          expect(view.expandToInclude(rect), view, reason: '$i, $from -> $to');
          if (rect.top != before.top) moved++;
        }
      }
      expect(moved, isPositive);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
