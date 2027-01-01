import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tools/measurement_converter/measurement_converter_screen.dart';
import 'package:otzaria/tools/measurement_converter/measurement_history_panel.dart';
import 'package:otzaria/tools/measurement_converter/measurement_history_store.dart';
import 'package:otzaria/tools/measurement_converter/measurement_link.dart';

import '../test_helpers/memory_cache_provider.dart';
import '../test_helpers/stub_settings_bloc.dart';

MeasurementHistoryEntry _entry(
  String value, {
  String from = 'מטר',
  String to = 'ס"מ',
  String result = '1',
  String? opinion,
}) => MeasurementHistoryEntry(
  link: MeasurementLink(
    category: 'אורך',
    value: value,
    fromUnit: from,
    toUnit: to,
    opinion: opinion,
  ),
  result: result,
);

List<String> get _saved => [
  for (final entry in MeasurementHistoryStore.load()) entry.copyText,
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  group('שמירת ההיסטוריה', () {
    test('החדש ראשון, וחישוב זהה עולה לראש ואינו נכפל', () async {
      await MeasurementHistoryStore.add(_entry('1'));
      await MeasurementHistoryStore.add(_entry('2', opinion: 'חזון איש'));
      await MeasurementHistoryStore.add(_entry('1'));

      final entries = MeasurementHistoryStore.load();
      expect([for (final e in entries) e.link.value], ['1', '2']);
      expect(entries.last.link.opinion, 'חזון איש');
      expect(entries.first.copyText, '1 מטר = 1 ס"מ');
    });

    test('מחיקת חישוב אחד ומחיקת הכול', () async {
      await MeasurementHistoryStore.add(_entry('1'));
      await MeasurementHistoryStore.add(_entry('2'));
      await MeasurementHistoryStore.remove(_entry('1'));
      expect(
        [
          for (final e in MeasurementHistoryStore.load()) e.link.value,
        ],
        ['2'],
      );

      await MeasurementHistoryStore.clear();
      expect(MeasurementHistoryStore.load(), isEmpty);
    });

    test('הרשימה מוגבלת, והישנים יוצאים ממנה', () async {
      for (var i = 0; i <= MeasurementHistoryStore.maxEntries; i++) {
        await MeasurementHistoryStore.add(_entry('$i'));
      }
      final entries = MeasurementHistoryStore.load();
      expect(entries, hasLength(MeasurementHistoryStore.maxEntries));
      expect(entries.last.link.value, '1');
    });

    test('תוצאה פגומה אינה מבטלת תוצאה תקינה באותה היסטוריה', () async {
      await Settings.setValue<String>(
        MeasurementHistoryStore.key,
        jsonEncode([
          {..._entry('1').link.toParameters(), 'result': 'NaN'},
          {..._entry('2').link.toParameters(), 'result': '200'},
          {..._entry('3').link.toParameters(), 'result': 'טקסט פגום'},
        ]),
      );
      expect(_saved, ['2 מטר = 200 ס"מ']);
    });

    test('ערך פגום בהגדרות אינו מפיל את הטעינה', () async {
      await Settings.setValue<String>(MeasurementHistoryStore.key, '{not json');
      expect(MeasurementHistoryStore.load(), isEmpty);
      await Settings.setValue<String>(
        MeasurementHistoryStore.key,
        '[5, {"value": "1"}]',
      );
      expect(MeasurementHistoryStore.load(), isEmpty);
    });
  });

  group('חלונית ההיסטוריה', () {
    Future<void> open(WidgetTester tester, {double width = 1400}) async {
      tester.view.physicalSize = Size(width, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final settingsBloc = StubSettingsBloc(SettingsState.initial());
      addTearDown(settingsBloc.close);
      await tester.pumpWidget(
        MaterialApp(
          home: BlocProvider<SettingsBloc>.value(
            value: settingsBloc,
            child: const Directionality(
              textDirection: TextDirection.rtl,
              child: Scaffold(body: MeasurementConverterScreen()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    // הכרטיס הראשון הוא "המר מ:", השני "המר ל:".
    Future<void> pick(WidgetTester tester, String unit, int card) async {
      await tester.tap(find.widgetWithText(ChoiceChip, unit).at(card));
      await tester.pump();
    }

    Future<void> type(WidgetTester tester, String value) async {
      await tester.enterText(find.byType(EditableText), value);
      await tester.pump();
    }

    Future<void> waitForRecord(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
    }

    Finder inHistory(Finder finder) => find.descendant(
      of: find.byType(MeasurementHistoryPanel),
      matching: finder,
    );
    Finder inResult(Finder finder) => find.descendant(
      of: find.byKey(const ValueKey('measurement-result')),
      matching: finder,
    );

    testWidgets('נרשם רק החישוב הסופי, ולא שלבי ההקלדה והבחירה', (
      tester,
    ) async {
      await open(tester);
      await waitForRecord(tester);
      expect(find.text('אין עדיין היסטוריה'), findsOneWidget);

      await pick(tester, 'מטר', 0);
      await pick(tester, 'ס"מ', 1);
      await type(tester, '1');
      await type(tester, '12');
      await type(tester, '120');
      expect(_saved, isEmpty);
      await waitForRecord(tester);

      expect(_saved, ['120 מטר = 12000 ס"מ']);
      expect(inHistory(find.text('120 מטר =')), findsOneWidget);
      expect(inHistory(find.text('12000 ס"מ')), findsOneWidget);
    });

    testWidgets('המרה מיחידה לעצמה אינה נרשמת', (tester) async {
      await open(tester);
      await type(tester, '7');
      await waitForRecord(tester);
      expect(_saved, isEmpty);
    });

    testWidgets('מעבר קטגוריה וסגירת הכלי רושמים מיד חישוב שממתין', (
      tester,
    ) async {
      await open(tester);
      await pick(tester, 'מטר', 0);
      await pick(tester, 'ס"מ', 1);
      await tester.tap(find.text('נפח'));
      await tester.pump();
      expect(_saved, ['1 מטר = 100 ס"מ']);

      await pick(tester, 'ליטר', 0);
      await pick(tester, 'מ"ל', 1);
      await tester.pumpWidget(const SizedBox());
      expect(_saved, ['1 ליטר = 1000 מ"ל', '1 מטר = 100 ס"מ']);
    });

    testWidgets('לחיצה על חישוב מציגה אותו במסך, עם הקטגוריה והשיטה', (
      tester,
    ) async {
      await open(tester);
      await pick(tester, 'אמות', 0);
      await pick(tester, 'ס"מ', 1);
      await type(tester, '3');
      await waitForRecord(tester);
      final outcome = MeasurementHistoryStore.load().single.outcome;

      await tester.tap(find.text('נפח'));
      await tester.pumpAndSettle();
      expect(inResult(find.text(outcome)), findsNothing);

      await tester.tap(inHistory(find.text(outcome)));
      await waitForRecord(tester);
      expect(find.text('המרת אורך'), findsOneWidget);
      expect(inResult(find.text('3 אמות =')), findsOneWidget);
      expect(inResult(find.text(outcome)), findsOneWidget);
      expect(_saved, hasLength(1));
    });

    testWidgets('העתקת חישוב, העתקת הקישור שלו ומחיקתו', (tester) async {
      String? clipboard;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard = (call.arguments as Map)['text'] as String?;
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
      final first = _entry('1', result: '100');
      final second = _entry('2', result: '200');
      await MeasurementHistoryStore.add(first);
      await MeasurementHistoryStore.add(second);
      await open(tester);

      // השני נוסף אחרון, ולכן הראשון בסדר הוא [second].
      expect(inHistory(find.byTooltip('העתק')), findsNWidgets(2));
      await tester.tap(inHistory(find.byTooltip('העתק קישור לחישוב')).at(1));
      await tester.pump();
      expect(clipboard, first.link.toUri());
      await tester.pumpAndSettle(const Duration(seconds: 7));

      await tester.tap(inHistory(find.byTooltip('מחק מההיסטוריה')).first);
      await tester.pumpAndSettle();
      expect(_saved, [first.copyText]);
      expect(inHistory(find.text('2 מטר =')), findsNothing);
      expect(inHistory(find.text('1 מטר =')), findsOneWidget);
    });

    testWidgets('מחיקת כל ההיסטוריה רק אחרי אישור', (tester) async {
      await MeasurementHistoryStore.add(_entry('1', result: '100'));
      await open(tester);

      await tester.tap(find.byTooltip('נקה את כל ההיסטוריה'));
      await tester.pumpAndSettle();
      expect(_saved, hasLength(1));
      await tester.tap(find.text('מחק'));
      await tester.pumpAndSettle();
      expect(_saved, isEmpty);
      expect(find.text('אין עדיין היסטוריה'), findsOneWidget);
      expect(find.byTooltip('נקה את כל ההיסטוריה'), findsNothing);
    });

    testWidgets('מחיקת הכול מבטלת גם חישוב שעדיין ממתין לרישום', (
      tester,
    ) async {
      await MeasurementHistoryStore.add(_entry('1', result: '100'));
      await open(tester);
      await pick(tester, 'מטר', 0);
      await pick(tester, 'ס"מ', 1);
      await type(tester, '2');
      expect(_saved, ['1 מטר = 100 ס"מ']);

      await tester.tap(find.byTooltip('נקה את כל ההיסטוריה'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('מחק'));
      await tester.pumpAndSettle();
      await waitForRecord(tester);

      expect(_saved, isEmpty);
      expect(inResult(find.text('200 ס"מ')), findsOneWidget);

      await type(tester, '3');
      await waitForRecord(tester);
      expect(_saved, ['3 מטר = 300 ס"מ']);
    });

    testWidgets('מחיקה מחלון אחר מבטלת רישום גם בסגירת הכלי', (
      tester,
    ) async {
      await open(tester);
      await pick(tester, 'מטר', 0);
      await pick(tester, 'ס"מ', 1);

      await MeasurementHistoryStore.clear();
      await tester.pumpWidget(const SizedBox());

      expect(_saved, isEmpty);
    });

    testWidgets('היסטוריה מוצמדת נשארת פתוחה אחרי בחירת חישוב', (
      tester,
    ) async {
      await MeasurementHistoryStore.add(_entry('4', result: '400'));
      await open(tester, width: 1090);

      await tester.tap(find.byTooltip('הצג היסטוריה'));
      await tester.pumpAndSettle();
      await tester.tap(inHistory(find.text('4 מטר =')));
      await tester.pumpAndSettle();

      expect(find.byTooltip('הסתר היסטוריה'), findsOneWidget);
      expect(inResult(find.text('400 ס"מ')), findsOneWidget);
    });

    testWidgets('Tab מדלג על פקדי ההיסטוריה כשהחלונית סגורה', (
      tester,
    ) async {
      await MeasurementHistoryStore.add(_entry('4', result: '400'));
      await open(tester, width: 600);

      await tester.tap(find.byTooltip('הצג היסטוריה'));
      await tester.pumpAndSettle();
      final historyFocus = Focus.of(
        tester.element(find.byType(MeasurementHistoryPanel)),
      );
      await tester.tap(find.byTooltip('הסתר היסטוריה'));
      await tester.pumpAndSettle();

      Future<bool> tabReachesHistory() async {
        final stops =
            FocusManager.instance.rootScope.traversalDescendants.length;
        for (var stop = 0; stop <= stops; stop++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          if (historyFocus.hasFocus) return true;
        }
        return false;
      }

      expect(await tabReachesHistory(), isFalse);
      await tester.tap(find.byTooltip('הצג היסטוריה'));
      await tester.pumpAndSettle();
      expect(await tabReachesHistory(), isTrue);
    });

    testWidgets('בחלון צר ההיסטוריה סגורה, ונסגרת אחרי בחירת חישוב', (
      tester,
    ) async {
      await MeasurementHistoryStore.add(_entry('4', result: '400'));
      await open(tester, width: 600);
      expect(find.text('4 מטר =').hitTestable(), findsNothing);

      await tester.tap(find.byTooltip('הצג היסטוריה'));
      await tester.pumpAndSettle();
      await tester.tap(inHistory(find.text('4 מטר =')));
      await tester.pumpAndSettle();
      expect(find.byTooltip('הצג היסטוריה'), findsOneWidget);
      expect(inResult(find.text('400 ס"מ')), findsOneWidget);
    });
  });
}
