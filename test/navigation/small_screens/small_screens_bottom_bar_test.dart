// review-r3, q-bottom-bar: בחלון הראשי האמיתי בטלפון לאורך, הסרגל התחתון עם
// תווית לכל יעד כשהתוויות נכנסות, ורק ליעד הנבחר כשהתווית הארוכה לא נכנסת
// ברוחב של יעד. הגופנים אמיתיים (Rubik כגופן הממשק), כי ההחלטה נמדדת.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/navigation/view/main_window_screen.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/l10n/settings_language.dart';
import 'package:otzaria/settings/l10n/settings_text_scope.dart';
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

Future<NavigationBar> _pumpBar(
  WidgetTester tester, {
  required SettingsLanguage language,
  double textScale = 1,
  Size size = const Size(320, 568),
  Set<String> pinnedTools = const {},
}) async {
  await Settings.init(cacheProvider: MemorySettingsCache());
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final wrap = smallScreenProviders(
    tester,
    screen: SmallScreen.home,
    size: size,
    compactMenuMode: false,
    pinnedTools: pinnedTools,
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
        theme: AppThemeData.light(cs, compactMenuMode: false),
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
  final error = tester.takeException();
  // בטקסט גדול (1.3) פס התאריך שבראש מסך הבית גולש בכמה פיקסלים, גם לפני
  // השינוי. זה לא הסרגל התחתון, וכאן בודקים רק את התוויות.
  if (textScale == 1) expect(error, isNull);
  return tester.widget<NavigationBar>(find.byType(NavigationBar));
}

/// הפסקה של כל תווית בסרגל (בלי האייקונים, שגם הם RichText של גליף).
List<RenderParagraph> _labelParagraphs(WidgetTester tester) => [
  for (final element
      in find
          .descendant(
            of: find.byType(NavigationBar),
            matching: find.byType(RichText),
          )
          .evaluate())
    if (RegExp(
      '[A-Za-z\u05D0-\u05EA]',
    ).hasMatch((element.widget as RichText).text.toPlainText()))
      element.renderObject! as RenderParagraph,
];

/// issue #8387: בחלון צר עם כלים מוצמדים התווית הנבחרת לא נכנסת ברוחב של
/// יעד. היא נשברה לשתי שורות (גם באמצע מילה), והאייקון שלה עלה מעל השאר.
/// עכשיו כל תווית בשורה אחת, ותווית ארוכה נקטעת בשלוש נקודות.
Future<void> _expectOneLineLabels(WidgetTester tester) async {
  final paragraphs = _labelParagraphs(tester);
  expect(paragraphs, isNotEmpty);
  final heights = {for (final p in paragraphs) p.size.height};
  expect(heights, hasLength(1), reason: 'כל התוויות בגובה של שורה אחת');
  final library = paragraphs.firstWhere(
    (p) =>
        p.text.toPlainText() == 'ספרייה' || p.text.toPlainText() == 'Library',
  );
  expect(library.didExceedMaxLines, isTrue, reason: 'נקטעת בשלוש נקודות');
}

void main() {
  setUpAll(_loadFonts);

  const pinnedTools = {
    'builtin.calendar',
    'builtin.measurements',
    'builtin.notes',
    'builtin.aramaic_dictionary',
    'builtin.biographies',
  };

  testWidgets('#8387: 432 בעברית עם 5 כלים מוצמדים: התווית בשורה אחת', (
    tester,
  ) async {
    final bar = await _pumpBar(
      tester,
      language: SettingsLanguage.hebrew,
      size: const Size(432, 700),
      pinnedTools: pinnedTools,
    );
    expect(
      bar.labelBehavior,
      NavigationDestinationLabelBehavior.onlyShowSelected,
    );
    await _expectOneLineLabels(tester);
  });

  testWidgets('#8387: 432 באנגלית בטקסט גדול עם כלי מוצמד: שורה אחת', (
    tester,
  ) async {
    final bar = await _pumpBar(
      tester,
      language: SettingsLanguage.english,
      textScale: 1.3,
      size: const Size(432, 700),
      pinnedTools: {'builtin.aramaic_dictionary'},
    );
    expect(
      bar.labelBehavior,
      NavigationDestinationLabelBehavior.onlyShowSelected,
    );
    await _expectOneLineLabels(tester);
  });

  testWidgets('320×568 בעברית: התוויות נכנסות, תווית לכל יעד', (tester) async {
    final bar = await _pumpBar(tester, language: SettingsLanguage.hebrew);
    expect(bar.labelBehavior, NavigationDestinationLabelBehavior.alwaysShow);
  });

  testWidgets(
    '320×568 באנגלית בטקסט גדול: "Settings" לא נכנס, תווית רק לנבחר',
    (tester) async {
      final bar = await _pumpBar(
        tester,
        language: SettingsLanguage.english,
        textScale: 1.3,
      );
      expect(
        bar.labelBehavior,
        NavigationDestinationLabelBehavior.onlyShowSelected,
      );
    },
  );
}
