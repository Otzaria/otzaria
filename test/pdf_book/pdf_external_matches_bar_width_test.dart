// סרגל ההתאמות החיצוני של ה-PDF בקורא צר (חלון צר, חלוניות פתוחות או תצוגה
// מפוצלת): שדה החיפוש היה ברוחב קבוע של 220 והשורה גלשה מתחת לכ-465.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/pdf_book/view/pdf_external_matches_bar.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/models/external_book_matches.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/navigation/search_result_navigator.dart';

import '../helpers/memory_settings_cache.dart';
import '../support/golden_fonts.dart';

const _platforms = TargetPlatformVariant({
  TargetPlatform.windows,
  TargetPlatform.android,
});
const _barKey = ValueKey('bar');
const _query = 'ויאמר אליו';

/// Rubik בשם הגופן של כל אחת מהפלטפורמות, כדי שהרוחבים יהיו של טקסט אמיתי.
Future<void> _loadFonts() async {
  await loadGoldenFonts();
  final roboto = FontLoader('Roboto')
    ..addFont(rootBundle.load('fonts/Rubik-VariableFont_wght.ttf'));
  await roboto.load();
}

Future<PdfBookTab> _pump(
  WidgetTester tester, {
  required double width,
  double textScale = 1,
  bool withProvider = true,
  PdfBookTab? existing,
}) async {
  tester.view
    ..physicalSize = const Size(1280, 720)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final tab =
      existing ??
      (PdfBookTab(
          book: PdfBook(title: 'ספר', path: '/tmp/a.pdf'),
          pageNumber: 128,
        )
        ..externalMatches.value = ExternalBookMatches(
          query: _query,
          pages: [for (var i = 1; i <= 245; i++) i * 2],
        ));
  if (existing == null) addTearDown(tab.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppThemeData.light(
        ColorScheme.fromSeed(seedColor: Colors.brown),
        compactMenuMode: false,
      ),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: Align(
            alignment: Alignment.topRight,
            child: SizedBox(
              width: width,
              child: Column(
                children: [
                  PdfExternalMatchesBar(
                    key: _barKey,
                    tab: tab,
                    onNavigateToPage: (_) async {},
                    onProviderSearch: withProvider ? (_) async => null : null,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return tab;
}

/// כל הפקדים בתוך הסרגל, וכל אחד מהם מקבל לחיצה.
void _expectAllReachable(WidgetTester tester, {bool withProvider = true}) {
  final bar = tester.getRect(find.byKey(_barKey));
  for (final finder in [
    if (withProvider) find.byType(EditableText),
    if (withProvider) find.byTooltip('חפש'),
    find.byTooltip('המופע הקודם'),
    find.byTooltip('המופע הבא'),
    find.byTooltip('רשימת עמודי ההתאמה'),
    find.byTooltip('סגור את סרגל ההתאמות'),
  ]) {
    expect(finder.hitTestable(), findsOneWidget);
    final rect = tester.getRect(finder);
    expect(rect.left, greaterThanOrEqualTo(bar.left - 0.01));
    expect(rect.right, lessThanOrEqualTo(bar.right + 0.01));
  }
}

void main() {
  setUpAll(_loadFonts);
  setUp(() => Settings.init(cacheProvider: MemorySettingsCache()));

  for (final width in [320.0, 360.0, 420.0, 465.0]) {
    for (final textScale in [1.0, 1.3, 2.0]) {
      for (final withProvider in [true, false]) {
        testWidgets(
          'קורא ברוחב $width, טקסט ×$textScale, '
          '${withProvider ? 'שדה חיפוש' : 'שאילתה בלבד'}: בלי גלישה',
          (tester) async {
            await _pump(
              tester,
              width: width,
              textScale: textScale,
              withProvider: withProvider,
            );
            expect(tester.takeException(), isNull);
            _expectAllReachable(tester, withProvider: withProvider);
          },
          variant: _platforms,
        );
      }
    }
  }

  testWidgets('יש מקום: שורה אחת והשדה 220, כמו קודם', (tester) async {
    for (final width in [560.0, 800.0, 1200.0]) {
      await _pump(tester, width: width);
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(TextField)).width, 220);
      final bar = tester.getRect(find.byKey(_barKey));
      final field = tester.getRect(find.byType(TextField));
      final close = tester.getRect(
        find.ancestor(
          // שטח הלחיצה כולו, ולא רק הכפתור הנראה.
          of: find.byTooltip('סגור את סרגל ההתאמות'),
          matching: find.byType(IconButton),
        ),
      );
      expect(field.right, bar.right - 8 - AppTokens.iconSM - 8);
      expect(close.left, bar.left + 8);
      expect(field.center.dy, close.center.dy);
      expect(
        tester.getRect(find.byType(SearchResultNavigator)).left,
        close.right,
      );
    }
  }, variant: _platforms);

  testWidgets('השדה מצטמצם בשורה אחת, ורק אחר כך הניווט יורד שורה', (
    tester,
  ) async {
    await _pump(tester, width: 480);
    final field = tester.getRect(find.byType(TextField));
    final close = tester.getRect(find.byTooltip('סגור את סרגל ההתאמות'));
    expect(field.width, inExclusiveRange(150, 220));
    expect(field.center.dy, close.center.dy);

    await _pump(tester, width: 360);
    expect(tester.getSize(find.byType(TextField)).width, greaterThan(300));
    expect(
      tester.getRect(find.byTooltip('סגור את סרגל ההתאמות')).top,
      greaterThanOrEqualTo(tester.getRect(find.byType(TextField)).bottom),
    );
  }, variant: _platforms);

  testWidgets('מעבר הסף לשורה שנייה וחזרה: הפוקוס והטקסט שהוקלד נשמרים', (
    tester,
  ) async {
    final tab = await _pump(tester, width: 800);
    await tester.tap(find.byType(TextField));
    await tester.enterText(find.byType(TextField), 'טקסט שהוקלד');
    final state = tester.state(find.byType(EditableText));
    for (final width in [360.0, 800.0]) {
      await _pump(tester, width: width, existing: tab);
      expect(tester.state(find.byType(EditableText)), same(state));
      expect(find.text('טקסט שהוקלד'), findsOneWidget);
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText))
            .focusNode
            .hasFocus,
        isTrue,
      );
    }
  });
}
