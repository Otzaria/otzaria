import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tools/measurement_converter/measurement_converter_screen.dart';

import '../test_helpers/memory_cache_provider.dart';

void main() {
  group('יחסי המידות האמריקאיות', () {
    double ratio(String category, String a, String b) =>
        americanUnitFactors[category]![a]! / americanUnitFactors[category]![b]!;

    test('אורך', () {
      expect(ratio('אורך', 'רגל', "אינץ'"), closeTo(12, 1e-9));
      expect(ratio('אורך', 'יארד', 'רגל'), closeTo(3, 1e-9));
      expect(ratio('אורך', 'מייל', 'רגל'), closeTo(5280, 1e-9));
    });

    test('שטח', () {
      expect(ratio('שטח', 'אקר', 'רגל רבועה'), closeTo(43560, 1e-6));
      expect(ratio('שטח', 'מייל רבוע', 'אקר'), closeTo(640, 1e-9));
    });

    test('נפח', () {
      expect(ratio('נפח', 'כוס', 'אונקיית נוזל'), closeTo(8, 1e-9));
      expect(ratio('נפח', 'פיינט', 'כוס'), closeTo(2, 1e-9));
      expect(ratio('נפח', 'קווארט', 'פיינט'), closeTo(2, 1e-9));
      expect(ratio('נפח', 'גלון', 'קווארט'), closeTo(4, 1e-9));
    });

    test('משקל', () {
      expect(ratio('משקל', 'פאונד', 'אונקיה'), closeTo(16, 1e-9));
    });
  });

  group('יחסי המידות הבריטיות', () {
    double ratio(String category, String a, String b) =>
        britishUnitFactors[category]![a]! / britishUnitFactors[category]![b]!;

    test('נפח', () {
      expect(ratio('נפח', 'גלון בריטי', 'קווארט בריטי'), closeTo(4, 1e-9));
      expect(ratio('נפח', 'גלון בריטי', 'פיינט בריטי'), closeTo(8, 1e-9));
      expect(
        ratio('נפח', 'גלון בריטי', 'אונקיית נוזל בריטית'),
        closeTo(160, 1e-9),
      );
    });

    test('משקל', () {
      final pound = americanUnitFactors['משקל']!['פאונד']!;
      expect(
        britishUnitFactors['משקל']!['סטון']! / pound,
        closeTo(14, 1e-9),
      );
      expect(
        britishUnitFactors['משקל']!['טון בריטי']! / pound,
        closeTo(2240, 1e-9),
      );
    });
  });

  group('מסך מדות ושיעורים', () {
    setUpAll(() async {
      await Settings.init(cacheProvider: MemoryCacheProvider());
    });

    testWidgets('שורת "אמריקאי" ממירה למידות מודרניות בלי שיטה', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final settingsBloc = SettingsBloc(repository: SettingsRepository())
        ..add(LoadSettings());
      addTearDown(settingsBloc.close);

      await tester.pumpWidget(
        MaterialApp(
          home: BlocProvider.value(
            value: settingsBloc,
            child: const Scaffold(body: MeasurementConverterScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('אמריקאי'), findsNWidgets(2));

      // הכרטיס הראשון הוא "המר מ:", השני "המר אל:".
      Finder chip(String unit, int card) =>
          find.widgetWithText(ChoiceChip, unit).at(card);

      await tester.tap(chip('רגל', 0));
      await tester.pumpAndSettle();
      await tester.tap(chip('ס"מ', 1));
      await tester.pumpAndSettle();
      expect(find.text('30.48 ס"מ'), findsOneWidget);
      expect(find.text('נא לבחור שיטה'), findsNothing);

      await tester.tap(chip("אינץ'", 1));
      await tester.pumpAndSettle();
      expect(find.text("12 אינץ'"), findsOneWidget);
    });

    testWidgets('תוצאות קטנות נשארות לא-אפסיות וניתנות לפענוח', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final settingsBloc = SettingsBloc(repository: SettingsRepository())
        ..add(LoadSettings());
      addTearDown(settingsBloc.close);

      await tester.pumpWidget(
        MaterialApp(
          home: BlocProvider.value(
            value: settingsBloc,
            child: const Scaffold(body: MeasurementConverterScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Finder chip(String unit, int card) =>
          find.widgetWithText(ChoiceChip, unit).at(card);
      Finder resultFor(String unit) => find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            widget.data != unit &&
            widget.data?.endsWith(' $unit') == true,
      );

      await tester.tap(find.text('שטח'));
      await tester.pumpAndSettle();
      await tester.tap(chip('רגל רבועה', 0));
      await tester.pumpAndSettle();
      await tester.tap(chip('מייל רבוע', 1));
      await tester.pumpAndSettle();
      final areaText = tester.widget<Text>(resultFor('מייל רבוע')).data!;
      final squareMiles = double.parse(areaText.split(' ').first);
      expect(squareMiles, closeTo(0.09290304 / 2589988.110336, 1e-13));

      await tester.tap(find.text('אורך'));
      await tester.pumpAndSettle();
      await tester.tap(chip("אינץ'", 0));
      await tester.pumpAndSettle();
      await tester.tap(chip('מייל', 1));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText), '4');
      await tester.pumpAndSettle();
      final mileText = tester.widget<Text>(resultFor('מייל')).data!;
      expect(
        double.parse(mileText.split(' ').first),
        closeTo(4 / 63360, 1e-10),
      );

      await tester.tap(chip('רגל', 0));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText), '1');
      await tester.pumpAndSettle();
      final footText = tester.widget<Text>(resultFor('מייל')).data!;
      expect(double.parse(footText.split(' ').first), closeTo(1 / 5280, 1e-9));

      await tester.tap(chip('יארד', 0));
      await tester.pumpAndSettle();
      final yardText = tester.widget<Text>(resultFor('מייל')).data!;
      expect(double.parse(yardText.split(' ').first), closeTo(1 / 1760, 1e-9));

      await tester.tap(chip('מ"מ', 0));
      await tester.pumpAndSettle();
      await tester.tap(chip('ק"מ', 1));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(EditableText),
        '0.0001',
      );
      await tester.pumpAndSettle();
      final kilometerText = tester.widget<Text>(resultFor('ק"מ')).data!;
      expect(
        double.parse(kilometerText.split(' ').first),
        closeTo(1e-10, 1e-15),
      );
    });
  });
}
