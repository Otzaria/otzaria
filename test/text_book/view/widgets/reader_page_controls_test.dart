import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/device_chrome.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/text_book/view/widgets/reader_page_controls.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:positioned_sliver_list/positioned_list.dart';

void main() {
  setUp(() => DeviceChrome.debugMobileOverride = true);
  tearDown(() {
    DeviceChrome.debugMobileOverride = null;
  });

  Widget reader(ItemScrollController controller, {double fontSize = 22}) =>
      ScrollablePositionedList.builder(
        itemScrollController: controller,
        itemCount: 1,
        itemBuilder: (_, _) => Text(
          'מילה ' * 1200,
          style: TextStyle(fontSize: fontSize),
        ),
      );

  Future<void> pumpControls(
    WidgetTester tester,
    ItemScrollController controller, {
    VoidCallback? onNavigationStart,
    SettingsLanguage language = SettingsLanguage.hebrew,
    ThemeData? theme,
    double fontSize = 22,
  }) async {
    await tester.pumpWidget(
      SettingsTextScope(
        language: language,
        child: MaterialApp(
          theme: theme,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.3),
            ),
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: child!,
            ),
          ),
          home: Scaffold(
            body: ReaderPageControls(
              scrollController: controller,
              onNavigationStart: onNavigationStart,
              child: reader(controller, fontSize: fontSize),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('דפדוף מיידי בתוך פסקה ארוכה, עם חפיפה וללא חריגה מהקצוות', (
    tester,
  ) async {
    final controller = ItemScrollController();
    var navigations = 0;
    await pumpControls(
      tester,
      controller,
      onNavigationStart: () => navigations++,
    );
    final position = controller.scrollController!.position;
    final initial = position.pixels;
    final page = position.viewportDimension * 0.8;

    await tester.tap(find.byTooltip('המסך הבא'));
    expect(position.pixels, closeTo(initial + page, 0.01));
    expect(navigations, 1);
    await tester.pump(const Duration(milliseconds: 16));
    expect(position.pixels, closeTo(initial + page, 0.01));
    await tester.tap(find.byTooltip('המסך הקודם'));
    expect(position.pixels, closeTo(initial, 0.01));
    expect(navigations, 2);

    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('המסך הבא'));
    expect(position.pixels, position.maxScrollExtent);
    expect(navigations, 2);
    position.jumpTo(position.minScrollExtent);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('המסך הקודם'));
    expect(position.pixels, position.minScrollExtent);
    expect(navigations, 2);
  });

  testWidgets('גודל המסך והגופן העדכניים קובעים את הדפדוף הבא', (
    tester,
  ) async {
    final controller = ItemScrollController();
    await pumpControls(tester, controller);
    tester.view.physicalSize = const Size(360, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpControls(tester, controller, fontSize: 36);
    final position = controller.scrollController!.position;
    final initial = position.pixels;
    await tester.tap(find.byTooltip('המסך הבא'));
    expect(
      position.pixels - initial,
      closeTo(position.viewportDimension * 0.8, 0.01),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('אין לחצנים במחשב, ובמגע הם מוסתרים בזמן מקלדת פתוחה', (
    tester,
  ) async {
    final controller = ItemScrollController();
    DeviceChrome.debugMobileOverride = false;
    await pumpControls(tester, controller);
    expect(find.byType(AppIconButton), findsNothing);

    DeviceChrome.debugMobileOverride = true;
    await pumpControls(tester, controller);
    final list = tester.element(find.byType(ScrollablePositionedList));
    expect(find.byType(AppIconButton), findsNWidgets(2));
    tester.view.viewInsets = const FakeViewPadding(bottom: 200);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(find.byType(AppIconButton), findsNothing);
    expect(tester.element(find.byType(ScrollablePositionedList)), same(list));
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(find.byType(AppIconButton), findsNWidgets(2));
    expect(tester.element(find.byType(ScrollablePositionedList)), same(list));
    expect(tester.takeException(), isNull);
  });

  for (final (name, seed, brightness) in [
    ('בהיר', AppSeedColors.defaultLight, Brightness.light),
    ('כהה', AppSeedColors.defaultDark, Brightness.dark),
    ('לבן', AppSeedColors.white, Brightness.light),
  ]) {
    testWidgets('$name: רוחב 360, טקסט מוגדל, מגע נגיש ותרגום', (tester) async {
      tester.view.physicalSize = const Size(360, 320);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final semantics = tester.ensureSemantics();
      try {
        final scheme = AppThemeData.createColorScheme(seed, brightness);
        final theme = brightness == Brightness.light
            ? AppThemeData.light(
                scheme,
                compactMenuMode: true,
                variant: AppThemeVariant.ofSeed(seed),
              )
            : AppThemeData.dark(scheme, compactMenuMode: true);
        final controller = ItemScrollController();
        await pumpControls(
          tester,
          controller,
          theme: theme,
          language: SettingsLanguage.english,
        );
        expect(find.byTooltip('Previous screen'), findsOneWidget);
        expect(find.byTooltip('Next screen'), findsOneWidget);
        for (final button in tester.elementList(find.byType(AppIconButton))) {
          final size = tester.getSize(
            find.byElementPredicate((e) => e == button),
          );
          expect(size.width, greaterThanOrEqualTo(48));
          expect(size.height, greaterThanOrEqualTo(48));
        }
        expect(tester.takeException(), isNull);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      } finally {
        semantics.dispose();
      }
    });
  }

  testWidgets(
    'לחיצה על קישור ובחירת טקסט במגע נשארות בתוך התוכן',
    (
      tester,
    ) async {
      final controller = ItemScrollController();
      var opened = 0;
      String? selected;
      final link = TapGestureRecognizer()..onTap = () => opened++;
      addTearDown(link.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReaderPageControls(
              scrollController: controller,
              child: SelectionArea(
                contextMenuBuilder: (_, _) => const SizedBox.shrink(),
                onSelectionChanged: (value) => selected = value?.plainText,
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(text: 'קישור ', recognizer: link),
                      const TextSpan(text: 'מילה לבחירה'),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      Rect word(String text) {
        final paragraph = tester.allRenderObjects
            .whereType<RenderParagraph>()
            .firstWhere(
              (p) => p.text.toPlainText().contains(text),
            );
        final start = paragraph.text.toPlainText().indexOf(text);
        return paragraph
            .getBoxesForSelection(
              TextSelection(
                baseOffset: start,
                extentOffset: start + text.length,
              ),
            )
            .first
            .toRect()
            .shift(paragraph.localToGlobal(Offset.zero));
      }

      await tester.tapAt(word('קישור').center);
      expect(opened, 1);
      await tester.longPressAt(word('לבחירה').center);
      await tester.pumpAndSettle();
      expect(selected, contains('לבחירה'));
      expect(find.byType(AppIconButton), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
}
