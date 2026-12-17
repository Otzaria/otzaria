import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/tools/biographies/models/biography.dart';
import 'package:otzaria/tools/biographies/widgets/biography_card.dart';

Future<void> _pumpEvent(WidgetTester tester, LifeEvent event) async {
  final profile = AppPaths.debugProfileDataRootPath;
  expect(profile, isNotNull);
  expect(profile, startsWith(Directory.systemTemp.path));
  expect(profile, contains('otzaria_test_data_'));
  tester.view.physicalSize = const Size(360, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: ListView(
            children: [
              BiographyCard(
                biography: Biography(
                  id: 'dates',
                  name: 'רבי ישראל',
                  born: event,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

String _birthText(WidgetTester tester) => tester
    .widgetList<Text>(find.byType(Text))
    .map((text) => text.data ?? text.textSpan?.toPlainText() ?? '')
    .singleWhere((text) => text.startsWith('נולד  '))
    .substring('נולד  '.length);

void main() {
  group('issue #6433: derived biography dates in the actual card', () {
    testWidgets('שנה לועזית מציגה טווח עברי גם בהעתקה', (tester) async {
      const event = LifeEvent(gregorian: '2024', place: 'ירושלים');
      const derived = 'עברית מחושבת, לפי שנה בלבד: ה׳ תשפ״ד–ה׳ תשפ״ה';
      String? copied;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      try {
        await _pumpEvent(tester, event);
        expect(_birthText(tester), '2024 ($derived), ירושלים');
        await tester.tap(find.byTooltip('העתק'));
        await tester.pump();
        expect(copied, contains('נולד: 2024 ($derived), ירושלים'));
        expect(event.hebrew, isNull);
        expect(event.gregorian, '2024');
        expect(event.display, '(2024), ירושלים');
      } finally {
        UiSnack.hide();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      }
    });

    testWidgets('תאריך ISO מלא מקבל תאריך עברי מחושב', (tester) async {
      const event = LifeEvent(gregorian: '2024-10-03');
      await _pumpEvent(tester, event);
      expect(
        _birthText(tester),
        '2024-10-03 (עברית מחושבת: א׳ תשרי ה׳ תשפ״ה)',
      );
    });

    testWidgets('כל שלוש חלופות שנת המקור נשמרות באותו סדר', (tester) async {
      const source = '165 (או: 160) (או: 177)';
      await _pumpEvent(tester, const LifeEvent(gregorian: source));
      expect(
        _birthText(tester),
        '$source (עברית מחושבת, לפי שנה בלבד: '
        'ג׳ תתקכ״ה–ג׳ תתקכ״ו או ג׳ תתק״כ–ג׳ תתקכ״א או '
        'ג׳ תתקל״ז–ג׳ תתקל״ח)',
      );
    });

    testWidgets('המרת שנה בקירוב נשארת משוערת', (tester) async {
      await _pumpEvent(tester, const LifeEvent(gregorian: '365 לערך'));
      expect(
        _birthText(tester),
        '365 לערך (עברית מחושבת, לפי שנה בלבד: בערך ד׳ קכ״ה–ד׳ קכ״ו)',
      );
    });

    testWidgets('טווח מפורש נשאר טווח של שנים', (tester) async {
      await _pumpEvent(tester, const LifeEvent(gregorian: 'בין 1380 ל-1390'));
      expect(
        _birthText(tester),
        'בין 1380 ל-1390 (עברית מחושבת, לפי שנה בלבד: ה׳ ק״מ–ה׳ קנ״א)',
      );
    });

    for (final (name, event) in [
      (
        'שני לוחות קיימים נשמרים כמקור',
        const LifeEvent(
          hebrew: 'ה׳ תשפ״ד',
          gregorian: '2024',
          place: 'ירושלים',
        ),
      ),
      ('שנה עברית לבדה נשארת ללא תוספת', const LifeEvent(hebrew: 'ד׳ תתצ״ח')),
      ('גבול פתוח נשמר ללא דיוק מומצא', const LifeEvent(gregorian: 'אחרי 982')),
    ]) {
      testWidgets(name, (tester) async {
        await _pumpEvent(tester, event);
        expect(_birthText(tester), event.display);
      });
    }
  });
}
