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
  });
}
