// הסרגל התחתון של החלון הראשי: ליעד בלי תווית גלויה (צפיפות מצומצמת, או
// תווית רק לנבחר) הטולטיפ היה הקיצור בלבד, ושם היעד לא היה ניתן לגילוי.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/navigation/view/main_navigation_bar.dart';
import 'package:otzaria/navigation/view/main_window_screen.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/l10n/settings_language.dart';
import 'package:otzaria/settings/l10n/settings_text_scope.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/theme/theme_exports.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../support/golden_fonts.dart';
import 'small_screens_fixture.dart';

Future<void> _loadFonts() async {
  await loadGoldenFonts();
  // הפלטפורמה בבדיקה היא Android, וערכת הנושא מבקשת Roboto: אותו גופן ממשק.
  final roboto = FontLoader('Roboto')
    ..addFont(rootBundle.load('fonts/Rubik-VariableFont_wght.ttf'));
  await roboto.load();
}

String _shortcut(String key) => ShortcutHelper.formatShortcutForDisplay(
  ShortcutValidator.getShortcutValue(key)!,
);

String get _settingsShortcut => _shortcut('key-shortcut-open-settings');
String get _findShortcut => _shortcut('key-shortcut-open-find-ref');

Future<void> _pumpBar(
  WidgetTester tester, {
  required bool compact,
  SettingsLanguage language = SettingsLanguage.hebrew,
  double textScale = 1,
}) async {
  const size = Size(320, 568);
  await Settings.init(cacheProvider: MemorySettingsCache());
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final wrap = smallScreenProviders(
    tester,
    screen: SmallScreen.home,
    size: size,
    compactMenuMode: compact,
  );
  final cs = AppThemeData.createColorScheme(
    AppSeedColors.defaultLight,
    Brightness.light,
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
        theme: AppThemeData.light(cs, compactMenuMode: compact),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: SettingsTextScope(language: language, child: child!),
        ),
        home: const MainWindowScreen(),
      ),
    ),
  );
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  // בטקסט גדול פס התאריך שבראש מסך הבית גולש בכמה פיקסלים, בלי קשר לסרגל.
  final error = tester.takeException();
  if (textScale == 1) expect(error, isNull);
}

Finder _inBar(Finder finder) =>
    find.descendant(of: find.byType(MainNavigationBar), matching: finder);

Finder _destination(String label) =>
    _inBar(find.widgetWithText(NavigationDestination, label));

/// פותח את ההגדרות מהסרגל: היעד [label] נבחר.
Future<void> _selectSettings(WidgetTester tester, String label) async {
  await tester.tap(_destination(label));
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  tester.takeException();
}

/// הטולטיפים (הלא ריקים) שמוצגים ביעד [label]: בתוכו, או סביב כולו.
List<String> _tooltipsOf(WidgetTester tester, String label) {
  final destination = _destination(label);
  final tooltips = [
    find.descendant(of: destination, matching: find.byType(Tooltip)),
    _inBar(find.ancestor(of: destination, matching: find.byType(Tooltip))),
  ].expand((finder) => tester.widgetList<Tooltip>(finder));
  return [
    for (final tooltip in tooltips)
      if (tooltip.message ?? tooltip.richMessage!.toPlainText() case final text
          when text.isNotEmpty)
        text,
  ];
}

/// כמה פעמים [text] נקרא ביעד [label]: כל היעד הוא צומת סמנטיקה אחד.
int _announcements(WidgetTester tester, String label, String text) {
  final data = tester.getSemantics(_destination(label)).getSemanticsData();
  return [
    data.label,
    data.tooltip,
    data.hint,
    data.value,
  ].fold(0, (count, value) => count + text.allMatches(value).length);
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('מצומצם, בלי תוויות: שם וקיצור, גם ליעד הנבחר', (tester) async {
    await _pumpBar(tester, compact: true);
    expect(_tooltipsOf(tester, 'איתור'), ['איתור ($_findShortcut)']);
    // יעד בלי קיצור: השם לבדו.
    expect(_tooltipsOf(tester, 'הרחבות'), ['הרחבות']);
    // היעד הנבחר: גם לו אין תווית.
    await _selectSettings(tester, 'הגדרות');
    expect(_tooltipsOf(tester, 'הגדרות'), ['הגדרות ($_settingsShortcut)']);
  });

  testWidgets('מצומצם: לחיצה ארוכה מציגה את שם היעד', (tester) async {
    await _pumpBar(tester, compact: true);
    await tester.longPress(
      _inBar(find.widgetWithText(NavigationDestination, 'הרחבות')),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.text('הרחבות'),
      findsNWidgets(2),
      reason: 'התווית המוסתרת והבלון',
    );
    await tester.pump(const Duration(seconds: 5));
  });

  for (final compact in [true, false]) {
    testWidgets(
      'קורא מסך שומע כל שם פעם אחת, ואת הקיצור '
      '(${compact ? 'מצומצם' : 'רגיל'})',
      (tester) async {
        final handle = tester.ensureSemantics();
        await _pumpBar(tester, compact: compact);
        for (final name in ['איתור', 'כלים', 'הרחבות', 'הגדרות']) {
          expect(_announcements(tester, name, name), 1, reason: name);
        }
        expect(_announcements(tester, 'איתור', _findShortcut), 1);
        handle.dispose();
      },
    );
  }

  testWidgets('תווית רק לנבחר: ליעד בלי תווית יש שם בטולטיפ', (tester) async {
    await _pumpBar(
      tester,
      compact: false,
      language: SettingsLanguage.english,
      textScale: 1.3,
    );
    expect(
      tester
          .widget<MainNavigationBar>(find.byType(MainNavigationBar))
          .labelBehavior,
      NavigationDestinationLabelBehavior.onlyShowSelected,
    );
    expect(_tooltipsOf(tester, 'Settings'), ['Settings ($_settingsShortcut)']);
    await _selectSettings(tester, 'Settings');
    expect(_tooltipsOf(tester, 'Settings'), isEmpty);
  });

  // הבלון שסביב היעד יורד כשהתווית שלו נגלית. היעד עצמו היה נבנה אז מחדש,
  // והמיקוד במקלדת הלך לאיבוד.
  testWidgets('תווית רק לנבחר: בחירה במקלדת משאירה את המיקוד על היעד', (
    tester,
  ) async {
    await _pumpBar(
      tester,
      compact: false,
      language: SettingsLanguage.english,
      textScale: 1.3,
    );
    FocusNode nodeOf(String label) => Focus.of(
      tester.element(
        find.descendant(of: _destination(label), matching: find.text(label)),
      ),
    );
    final node = nodeOf('Settings')..requestFocus();
    await tester.pump();
    expect(primaryFocus, same(node));
    // בחירה, ואז חזרה ממנה.
    for (final tooltips in [
      isEmpty,
      ['Settings ($_settingsShortcut)'],
    ]) {
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await _settle(tester);
      expect(_tooltipsOf(tester, 'Settings'), tooltips);
      expect(nodeOf('Settings'), same(node));
      expect(primaryFocus, same(node));
    }
    // גם כשהחלון מתרחב וכל התוויות נכנסות.
    tester.view.physicalSize = const Size(590, 900);
    await _settle(tester);
    expect(
      tester
          .widget<MainNavigationBar>(find.byType(MainNavigationBar))
          .labelBehavior,
      NavigationDestinationLabelBehavior.alwaysShow,
    );
    expect(primaryFocus, same(node));
  });

  testWidgets('רגיל, תווית לכל יעד: הטולטיפ הוא הקיצור בלבד, כמו קודם', (
    tester,
  ) async {
    await _pumpBar(tester, compact: false);
    expect(_tooltipsOf(tester, 'איתור'), [_findShortcut]);
    expect(_tooltipsOf(tester, 'הרחבות'), isEmpty);
  });
}
