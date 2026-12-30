import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/tools/measurement_converter/measurement_converter_screen.dart';

import '../test_helpers/memory_cache_provider.dart';
import '../test_helpers/stub_settings_bloc.dart';

void main() {
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  final isolates = RegExp('[\u2066-\u2069]');

  Future<List<String>> pumpScreen(
    WidgetTester tester,
    ValueNotifier<SettingsLanguage> language,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await tester.pumpWidget(
      BlocProvider<SettingsBloc>(
        create: (_) => StubSettingsBloc(SettingsState.initial()),
        child: MaterialApp(
          builder: (context, child) => ValueListenableBuilder(
            valueListenable: language,
            builder: (context, value, _) =>
                SettingsTextScope(language: value, child: child!),
          ),
          home: const Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(body: MeasurementConverterScreen()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return copied;
  }

  // הכרטיס הראשון הוא "המר מ:", השני "המר ל:".
  Finder chip(String unit, int card) =>
      find.widgetWithText(ChoiceChip, unit).at(card);

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('באנגלית: התוויות מתורגמות ויחידות חז"ל נשארות בעברית', (
    tester,
  ) async {
    await pumpScreen(tester, ValueNotifier(SettingsLanguage.english));

    expect(find.text('Length Conversion'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, 'Inch'), findsNWidgets(2));
    expect(find.text('Metric'), findsNWidgets(2));
    expect(find.text('Imperial / US'), findsNWidgets(2));
    expect(find.text('חז"ל'), findsNWidgets(2));
    expect(find.widgetWithText(ChoiceChip, 'אצבעות'), findsNWidgets(2));

    await tap(tester, find.text('Volume'));
    expect(find.text('US'), findsNWidgets(2));
    expect(find.text('British (Imperial)'), findsNWidgets(2));

    await tap(tester, find.text('Time'));
    expect(find.text('Modern'), findsNWidgets(2));
  });

  testWidgets('באנגלית: שורת התשובה מבודדת וההעתקה נקייה', (tester) async {
    final copied = await pumpScreen(
      tester,
      ValueNotifier(SettingsLanguage.english),
    );

    await tap(tester, chip('Foot', 0));
    await tap(tester, chip('Inch', 1));

    expect(find.text('\u20681 Foot\u2069 ='), findsOneWidget);
    expect(find.text('\u206812 Inch\u2069'), findsOneWidget);

    await tap(tester, find.byTooltip('Copy'));
    expect(copied.single, '1 Foot = 12 Inch');
    // משוב ההעתקה מחזיק טיימר.
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('החלפת שפה: אותו קישור, ובעברית בלי תווי בידוד', (tester) async {
    final language = ValueNotifier(SettingsLanguage.english);
    final copied = await pumpScreen(tester, language);

    await tap(tester, chip('Foot', 0));
    await tap(tester, chip('Inch', 1));
    await tap(tester, find.byTooltip('Copy Link to Calculation'));

    language.value = SettingsLanguage.hebrew;
    await tester.pumpAndSettle();

    expect(find.text('1 רגל ='), findsOneWidget);
    expect(find.text("12 אינץ'"), findsOneWidget);
    expect(find.text('המרת אורך'), findsOneWidget);
    await tap(tester, find.byTooltip('העתק קישור לחישוב'));
    await tap(tester, find.byTooltip('העתק'));

    expect(copied, hasLength(3));
    expect(copied[1], copied[0]);
    expect(copied[2], "1 רגל = 12 אינץ'");
    expect(copied.where(isolates.hasMatch), isEmpty);
    await tester.pump(const Duration(seconds: 5));
  });
}
