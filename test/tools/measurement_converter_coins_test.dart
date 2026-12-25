import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tools/measurement_converter/measurement_converter_screen.dart';
import 'package:otzaria/tools/measurement_converter/measurement_data.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';

import '../test_helpers/memory_cache_provider.dart';

// issue #7377 והערות הסקירה ב-#7532: יחידות משקל כסף בדינרים.
// מעה, איסר ופרוטה לפי משקלם בכסף ברמב"ם (שקלים א:ג); גרה = מעה;
// כיכר ומנה של קודש כפולים (בכורות ה ע"א).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const inDinars = {
    'פרוטות': 1 / 192,
    'איסרים': 1 / 24,
    'פונדיונים': 1 / 12,
    'מעות': 1 / 6,
    'גרות': 1 / 6,
    'רבעות': 1 / 4,
    'טרפעיקים': 1 / 2,
    'איסתרות': 1 / 2,
    'דינרים': 1.0,
    'זוזים': 1.0,
    'שקלים (של חז"ל)': 2.0,
    'בקעים': 2.0,
    'סלעים': 4.0,
    'טרטימרים': 50.0,
    'מנים': 100.0,
    'מנים של קודש': 200.0,
    'ככרות': 6000.0,
    'קנטרים': 10000.0,
    'ככרות של קודש': 12000.0,
  };

  test('כל זוג יחידות משקל של חז"ל מומר לפי ערכו בדינרים', () {
    expect(weightConversionFactors.keys.toList(), inDinars.keys.toList());
    for (final from in inDinars.keys) {
      expect(
        weightConversionFactors[from]!.keys.toSet(),
        inDinars.keys.toSet(),
      );
      for (final to in inDinars.keys) {
        expect(
          weightConversionFactors[from]![to],
          closeTo(inDinars[from]! / inDinars[to]!, 1e-12),
          reason: '$from → $to',
        );
      }
    }
    expect(weightConversionFactors['איסרים']!['פרוטות'], closeTo(8, 1e-12));
    expect(weightConversionFactors['סלעים']!['גרות'], closeTo(24, 1e-12));
    expect(weightConversionFactors['רבעות']!['פרוטות'], closeTo(48, 1e-12));
    expect(
      weightConversionFactors['ככרות של קודש']!['סלעים'],
      closeTo(3000, 1e-9),
    );
  });

  test('לכל יחידת משקל יש הערה עם מקור', () {
    expect(weightUnitNotes.keys.toSet(), inDinars.keys.toSet());
    for (final note in weightUnitNotes.entries) {
      expect(note.value, contains('('), reason: note.key);
    }
  });

  // הסקירה ב-#7644: ממה היה מטבע האיסר נחלקו הראשונים, ואין לכתוב "נחושת" סתם.
  test('ההערה על האיסר מביאה את המחלוקת ממה היה המטבע', () {
    final note = weightUnitNotes['איסרים']!;
    expect(note, contains('נחלקו'));
    expect(note, contains('נחושת'));
    expect(note, contains('כסף (רש"י'));
    expect(note, contains('תלוי במקום'));
    expect(weightUnitNotes['פונדיונים'], contains('נחלקו'));
    expect(weightUnitNotes['מעות'], contains('כסף נקי'));
  });

  test('הגרמים של כל יחידה נגזרים מהדינר של כל שיטה', () {
    for (final opinion in modernWeightFactors.entries) {
      final dinar = opinion.value['דינרים']!;
      expect(opinion.value.keys.toSet(), inDinars.keys.toSet());
      for (final unit in inDinars.entries) {
        expect(
          opinion.value[unit.key],
          closeTo(dinar * unit.value, 1e-9),
          reason: '${opinion.key}: ${unit.key}',
        );
      }
    }
    // הערכים שהיו לפני כן בטבלה נשמרים (רש"י: כיכר 21.24 ק"ג, קנטר 35.4 ק"ג).
    expect(modernWeightFactors['רש"י']!['ככרות'], closeTo(21240, 1e-6));
    expect(modernWeightFactors['רש"י']!['קנטרים'], closeTo(35400, 1e-6));
    expect(modernWeightFactors['חזון איש ורא"ח נאה']!['סלעים'], 19.2);
  });

  group('במסך', () {
    setUpAll(() async {
      await Settings.init(cacheProvider: MemoryCacheProvider());
    });

    late SettingsBloc settingsBloc;

    setUp(() {
      settingsBloc = SettingsBloc(repository: SettingsRepository())
        ..add(LoadSettings());
    });

    tearDown(() async {
      await settingsBloc.close();
    });

    Future<void> openWeight(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(
        MaterialApp(
          home: BlocProvider.value(
            value: settingsBloc,
            child: const Scaffold(body: MeasurementConverterScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('משקל'));
      await tester.pumpAndSettle();
    }

    // הכרטיס הראשון הוא "המר מ:", השני "המר ל:".
    Future<void> pick(WidgetTester tester, String unit, int card) async {
      final chips = find.widgetWithText(ChoiceChip, unit);
      expect(chips, findsNWidgets(2), reason: unit);
      await tester.tap(chips.at(card));
      await tester.pumpAndSettle();
    }

    Future<void> type(WidgetTester tester, String value) async {
      await tester.enterText(
        find.descendant(
          of: find.byType(RtlTextField),
          matching: find.byType(EditableText),
        ),
        value,
      );
      await tester.pumpAndSettle();
    }

    testWidgets('ברירת המחדל במשקל היא היחידה הקטנה, כמו בשאר הקטגוריות', (
      tester,
    ) async {
      await openWeight(tester);
      final chips = find.widgetWithText(ChoiceChip, 'פרוטות');
      expect(chips, findsNWidgets(2));
      expect(tester.widget<ChoiceChip>(chips.at(0)).selected, isTrue);
      expect(tester.widget<ChoiceChip>(chips.at(1)).selected, isTrue);
    });

    testWidgets('לשקל של חז"ל יש הערה שהשקל של תורה הוא הסלע', (tester) async {
      await openWeight(tester);
      final chip = tester.widget<ChoiceChip>(
        find.widgetWithText(ChoiceChip, 'שקלים (של חז"ל)').first,
      );
      expect(chip.tooltip, contains('השקל של תורה הוא הסלע'));
    });

    testWidgets('כיכר של קודש = שתי ככרות של חול', (tester) async {
      await openWeight(tester);
      await pick(tester, 'ככרות של קודש', 0);
      await pick(tester, 'ככרות', 1);
      await type(tester, '1');
      expect(find.text('2 ככרות'), findsOneWidget);
    });

    testWidgets('דינר אחד = 192 פרוטות', (tester) async {
      await openWeight(tester);
      await pick(tester, 'דינרים', 0);
      await pick(tester, 'פרוטות', 1);
      await type(tester, '1');
      expect(find.text('192 פרוטות'), findsOneWidget);
    });

    testWidgets('24 איסרים בגרמים = דינר אחד לפי השיטה שנבחרה', (tester) async {
      await openWeight(tester);
      await pick(tester, 'איסרים', 0);
      await pick(tester, 'גרם', 1);
      await type(tester, '24');
      final dinar = modernWeightFactors.values.first['דינרים']!;
      expect(
        find.text(
          '${dinar.toStringAsFixed(4).replaceAll(RegExp(r'([.]*0+)(?!.*\d)'), '')} גרם',
        ),
        findsOneWidget,
      );
    });
  });
}
