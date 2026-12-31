import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/panels/measurement_settings_panel.dart';
import 'package:otzaria/settings/search/settings_search_index.g.dart';
import 'package:otzaria/tools/measurement_converter/measurement_converter_screen.dart';
import 'package:otzaria/tools/measurement_converter/measurement_data.dart';
import 'package:otzaria/tools/measurement_converter/measurement_link.dart';
import 'package:otzaria/tools/measurement_converter/measurement_settings.dart';
import 'package:otzaria/tools/tool_query.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';

import '../test_helpers/memory_cache_provider.dart';
import '../test_helpers/stub_settings_bloc.dart';

/// מתריע על כתיבות, כמו HiveCache באפליקציה.
class _NotifyingCache extends MemoryCacheProvider {
  final _changes = StreamController<String>.broadcast();

  @override
  Stream<String> get changes => _changes.stream;

  @override
  Future<void> setObject<T>(String key, T? value) async {
    await super.setObject<T>(key, value);
    _changes.add(key);
  }
}

const _cubitLink = MeasurementLink(
  category: 'אורך',
  value: '1',
  fromUnit: 'אמות',
  toUnit: 'ס"מ',
);

String _cubitResult(String opinion) {
  final value = modernLengthFactors[opinion]!['אמה']!;
  final number = value == value.roundToDouble() ? value.toInt() : value;
  return '$number ס"מ';
}

Future<ToolQueryInbox> _pump(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final bloc = StubSettingsBloc(SettingsState.initial());
  addTearDown(bloc.close);
  final inbox = ToolQueryInbox();
  addTearDown(inbox.dispose);
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('he', 'IL'),
      builder: (_, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: BlocProvider<SettingsBloc>.value(
        value: bloc,
        child: Scaffold(body: MeasurementConverterScreen(queryInbox: inbox)),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return inbox;
}

final _settingsButton = find.byIcon(FluentIcons.settings_24_regular);

/// בוחר [option] ברשימה מספר [index] שבחלונית ההגדרות.
Future<void> _choose(WidgetTester tester, int index, String option) async {
  final field = find
      .descendant(
        of: find.byType(MeasurementSettingsTab),
        matching: find.byType(AppDropdownField<String>),
      )
      .at(index);
  await tester.ensureVisible(field);
  await tester.tap(field);
  await tester.pumpAndSettle();
  await tester.tap(find.text(option).last);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => Settings.init(cacheProvider: _NotifyingCache()));

  test('בלי בחירה אישית נשארות ברירות המחדל המקוריות', () {
    expect(MeasurementSettings.defaultCategory, 'אורך');
    for (final category in MeasurementSettings.categories) {
      expect(
        MeasurementSettings.defaultOpinion(category),
        MeasurementSettings.opinions[category]!.first,
      );
    }
  });

  test('ערך שמור שאינו קיים בנתונים אינו נבחר', () async {
    await MeasurementSettings.setDefaultCategory('לא קיימת');
    await MeasurementSettings.setDefaultOpinion('זמן', 'חזון איש');
    expect(MeasurementSettings.defaultCategory, 'אורך');
    expect(
      MeasurementSettings.defaultOpinion('זמן'),
      modernTimeFactors.keys.first,
    );
  });

  test('שתי ההגדרות נמצאות בחיפוש שבמסך ההגדרות', () {
    expect(
      [for (final entry in kGeneratedSettingsSearchEntries) entry.id],
      containsAll([
        'tools.measurements.default_category',
        'tools.measurements.default_opinion',
      ]),
    );
  });

  testWidgets('הכלי נפתח בקטגוריה ובשיטה שנבחרו', (tester) async {
    await MeasurementSettings.setDefaultCategory('נפח');
    await MeasurementSettings.setDefaultOpinion('נפח', 'חזון איש');
    await _pump(tester);

    expect(find.text('המרת נפח'), findsOneWidget);
    expect(find.text('חזון איש'), findsOneWidget);

    // לכל קטגוריה ברירת מחדל משלה.
    await tester.tap(find.text('אורך'));
    await tester.pumpAndSettle();
    expect(find.text('חזון איש'), findsNothing);
    expect(find.text(modernLengthFactors.keys.first), findsOneWidget);
  });

  testWidgets('לחצן ההגדרות בצד שמאל פותח וסוגר את החלונית', (tester) async {
    await _pump(tester);
    expect(find.byType(MeasurementSettingsTab), findsNothing);
    expect(tester.getCenter(_settingsButton).dx, lessThan(100));

    await tester.tap(_settingsButton);
    await tester.pumpAndSettle();
    expect(find.byType(MeasurementSettingsTab), findsOneWidget);
    expect(
      tester.getCenter(find.byType(MeasurementSettingsTab)).dx,
      lessThan(600),
    );

    await tester.tap(_settingsButton);
    await tester.pumpAndSettle();
    expect(find.byType(MeasurementSettingsTab), findsNothing);
  });

  testWidgets('שינוי בחלונית נשמר, והשיטה חלה מיד על החישוב המוצג', (
    tester,
  ) async {
    final inbox = await _pump(tester);
    inbox.post(const ToolQuery.measurement(_cubitLink));
    await tester.pumpAndSettle();
    expect(
      find.text(_cubitResult(modernLengthFactors.keys.first)),
      findsOneWidget,
    );

    await tester.tap(_settingsButton);
    await tester.pumpAndSettle();
    await _choose(tester, 1, 'חתם סופר');
    expect(MeasurementSettings.defaultOpinion('אורך'), 'חתם סופר');
    expect(MeasurementSettings.defaultOpinion('שטח'), isNot('חתם סופר'));
    expect(find.text(_cubitResult('חתם סופר')), findsOneWidget);

    await _choose(tester, 0, 'משקל');
    expect(MeasurementSettings.defaultCategory, 'משקל');
    // קטגוריית הפתיחה אינה מחליפה את מה שמוצג כרגע.
    expect(find.text('המרת אורך'), findsOneWidget);
  });

  testWidgets('קישור בלי שיטה נפתח בשיטת ברירת המחדל האישית', (tester) async {
    await MeasurementSettings.setDefaultOpinion('אורך', 'חזון איש');
    final inbox = await _pump(tester);
    inbox.post(const ToolQuery.measurement(_cubitLink));
    await tester.pumpAndSettle();
    expect(find.text(_cubitResult('חזון איש')), findsOneWidget);
  });
}
