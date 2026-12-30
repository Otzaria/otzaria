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

// issue #7377: מעה, פונדיון, איסר ופרוטה חסרים בכלי "מידות ושיעורים".
// הברייתא בקידושין יב ע"א: דינר — שש מעה, מעה — שני פונדיונים,
// פונדיון — שני איסרים, איסר — שמונה פרוטות (פרוטה = 1/192 דינר).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const inDinars = {
    'פרוטות': 1 / 192,
    'איסרים': 1 / 24,
    'פונדיונים': 1 / 12,
    'מעות': 1 / 6,
    'דינרים': 1.0,
    'שקלים': 2.0,
    'סלעים': 4.0,
    'טרטימרים': 50.0,
    'מנים': 100.0,
    'ככרות': 6000.0,
    'קנטרים': 10000.0,
  };

  test('כל זוג יחידות משקל של חז"ל מומר לפי ערכו בדינרים', () {
    expect(weightConversionFactors.keys.toSet(), inDinars.keys.toSet());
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
    expect(weightConversionFactors['מעות']!['פונדיונים'], closeTo(2, 1e-12));
  });

  test('המטבעות הקטנים מומרים לגרם לפי הדינר של כל שיטה', () {
    for (final opinion in modernWeightFactors.entries) {
      final dinar = opinion.value['דינר']!;
      expect(
        opinion.value['מעה'],
        closeTo(dinar / 6, 1e-9),
        reason: opinion.key,
      );
      expect(
        opinion.value['פונדיון'],
        closeTo(dinar / 12, 1e-9),
        reason: opinion.key,
      );
      expect(
        opinion.value['איסר'],
        closeTo(dinar / 24, 1e-9),
        reason: opinion.key,
      );
      expect(
        opinion.value['פרוטה'],
        closeTo(dinar / 192, 1e-9),
        reason: opinion.key,
      );
    }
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

    testWidgets('ברירת המחדל במשקל נשארת דינרים (כמו לפני המטבעות)', (
      tester,
    ) async {
      await openWeight(tester);
      final chips = find.widgetWithText(ChoiceChip, 'דינרים');
      expect(chips, findsNWidgets(2));
      expect(tester.widget<ChoiceChip>(chips.at(0)).selected, isTrue);
      expect(tester.widget<ChoiceChip>(chips.at(1)).selected, isTrue);
    });

    testWidgets('דינר אחד = 192 פרוטות', (tester) async {
      await openWeight(tester);
      await pick(tester, 'דינרים', 0);
      await pick(tester, 'פרוטות', 1);
      await type(tester, '1');
      expect(find.text('192 פרוטות'), findsOneWidget);
    });

    testWidgets('24 איסרים בגרמים = דינר אחד לפי השיטה שנבחרה', (
      tester,
    ) async {
      await openWeight(tester);
      await pick(tester, 'איסרים', 0);
      await pick(tester, 'גרם', 1);
      await type(tester, '24');
      final dinar = modernWeightFactors.values.first['דינר']!;
      expect(
        find.text(
          '${dinar.toStringAsFixed(4).replaceAll(RegExp(r'([.]*0+)(?!.*\d)'), '')} גרם',
        ),
        findsOneWidget,
      );
    });
  });
}
