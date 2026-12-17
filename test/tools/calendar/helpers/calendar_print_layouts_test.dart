import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kosher_dart/kosher_dart.dart';
import 'package:otzaria/printing/pdf_export_cancellation.dart';
import 'package:otzaria/printing/print_layout_queue.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_print_helpers.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_print_marks.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_print_options.dart';
import 'package:pdf/pdf.dart';
import 'package:pdfrx/pdfrx.dart' as rx;
import 'package:timezone/data/latest_all.dart' as tz;

import '../../../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  final originalModulePath = rx.Pdfrx.pdfiumModulePath;
  late Directory directory;

  setUpAll(() async {
    tz.initializeTimeZones();
    await Settings.init(cacheProvider: MemoryCacheProvider());
    directory = Directory.systemTemp.createTempSync('calendar-layouts-pdf-');
    final moduleName = Platform.isWindows
        ? 'pdfium.dll'
        : Platform.isMacOS
        ? 'libpdfium_dart.dylib'
        : 'libpdfium.so';
    rx.Pdfrx.pdfiumModulePath = File(
      'build/native_assets/${Platform.operatingSystem}/$moduleName',
    ).absolute.path;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => directory.path);
    await rx.pdfrxFlutterInitialize();
  });

  tearDownAll(() async {
    rx.Pdfrx.pdfiumModulePath = originalModulePath;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await directory.delete(recursive: true);
  });

  final date = DateTime(2026, 9, 16);

  CustomEvent event(String title, DateTime day, {int? color}) {
    final jd = JewishDate.fromDateTime(day);
    return CustomEvent(
      id: title,
      title: title,
      description: '',
      createdAt: day,
      baseGregorianDate: day,
      baseJewishYear: jd.getJewishYear(),
      baseJewishMonth: jd.getJewishMonth(),
      baseJewishDay: jd.getJewishDayOfMonth(),
      recurrenceType: RecurrenceType.none,
      colorIndex: color,
    );
  }

  CalendarState stateFor(
    CalendarView view, {
    CalendarType type = CalendarType.combined,
  }) {
    final jd = JewishDate.fromDateTime(date);
    return CalendarState.initial().copyWith(
      calendarView: view,
      calendarType: type,
      currentGregorianDate: date,
      selectedGregorianDate: date,
      currentJewishDate: jd,
      selectedJewishDate: jd,
      events: [event('פגישת צוות', date, color: 6)],
    );
  }

  Future<({int pages, String text})> render(
    CalendarState state, {
    CalendarPrintView? view,
    bool includeEvents = true,
    int count = 1,
    PdfPageFormat format = PdfPageFormat.a4,
  }) async {
    final document = await rx.PdfDocument.openData(
      await createCalendarPdf(
        state,
        format,
        count: count,
        view: view,
        includeEvents: includeEvents,
        printedZmanim: const {},
      ),
      sourceName: 'calendar-layouts.pdf',
    );
    addTearDown(document.dispose);
    final buffer = StringBuffer();
    for (final page in document.pages) {
      buffer.writeln((await page.loadText())!.fullText);
    }
    return (pages: document.pages.length, text: buffer.toString());
  }

  group('בחירת תצוגה להדפסה', () {
    test('הדפסת יום מתוך לוח שבועי: עמוד אחד לכל יום', () async {
      final result = await render(
        stateFor(CalendarView.week),
        view: CalendarPrintView.day,
        count: 3,
      );
      expect(result.pages, 3);
      expect(result.text, contains('רביעי'));
    });

    test('הדפסת חודש מתוך לוח יומי: כל ימות החודש בעמוד אחד', () async {
      final result = await render(
        stateFor(CalendarView.day),
        view: CalendarPrintView.month,
      );
      expect(result.pages, 1);
      expect(result.text, contains('תשרי'));
      expect(result.text, contains('ראש השנה'));
    });

    test('בלי תצוגה מפורשת מודפסת התצוגה של הלוח', () async {
      final result = await render(stateFor(CalendarView.day), count: 2);
      expect(result.pages, 2);
    });
  });

  group('עוגן תקופת ההדפסה', () {
    final selected = DateTime(2030, 2, 15);

    test('הדפסת חודש מתוך לוח יומי משתמשת בחודש של היום המוצג', () async {
      final state = stateFor(CalendarView.day, type: CalendarType.gregorian)
          .copyWith(
            selectedGregorianDate: selected,
            selectedJewishDate: JewishDate.fromDateTime(selected),
          );
      final result = await render(state, view: CalendarPrintView.month);

      expect(result.text, contains('פברואר 2030'));
      expect(result.text, isNot(contains('ספטמבר 2026')));
    });

    test('הדפסת שנה מתוך לוח שבועי חוצה את גבול השנה', () async {
      final state = stateFor(CalendarView.week, type: CalendarType.gregorian)
          .copyWith(
            selectedGregorianDate: selected,
            selectedJewishDate: JewishDate.fromDateTime(selected),
          );
      final result = await render(state, view: CalendarPrintView.year);

      expect(result.text, contains('2030'));
      expect(result.text, isNot(contains('2026')));
    });

    test('שנה עברית מתוך לוח יומי כוללת את שני האדרים בשנה מעוברת', () async {
      final selected = JewishDate()..setJewishDate(5790, 13, 12);
      final state = stateFor(CalendarView.day).copyWith(
        selectedGregorianDate: selected.getGregorianCalendar(),
        selectedJewishDate: selected,
      );
      final result = await render(state, view: CalendarPrintView.year);

      expect(result.text, contains('2029–2030'));
      expect(result.text, contains('אדר א׳'));
      expect(result.text, contains('אדר ב׳'));
    });
  });

  test('סגירת מסך ההדפסה מבטלת יצירה שממתינה בתור', () async {
    final unblock = Completer<void>();
    final blockingJob = PrintLayoutQueue.run(
      () => unblock.future,
      isCancelled: () => false,
    );

    final cancellation = PdfExportCancellationToken();
    final result = createCalendarPdf(
      stateFor(CalendarView.month),
      PdfPageFormat.a4,
      view: CalendarPrintView.year,
      cancellation: cancellation,
    );
    final cancelled = expectLater(
      result,
      throwsA(isA<PdfExportCancelledException>()),
    );
    cancellation.dispose();
    unblock.complete();

    await blockingJob;
    await cancelled;
    expect(PrintLayoutQueue.idle, isNull);
  });

  group('הדפסת שנה', () {
    test('שנה עברית: עמוד לכל שנה, כל החודשים, בלי זמני יום', () async {
      final result = await render(
        stateFor(CalendarView.month),
        view: CalendarPrintView.year,
        count: 2,
      );
      expect(result.pages, 2);
      for (final month in ['תשרי', 'חשון', 'כסלו', 'ניסן', 'אלול']) {
        expect(result.text, contains(month));
      }
      expect(RegExp(r'\d{1,2}:\d{2}').hasMatch(result.text), isFalse);
    });

    test('שנה לועזית: שנים עשר חודשים לועזיים', () async {
      final result = await render(
        stateFor(CalendarView.month, type: CalendarType.gregorian),
        view: CalendarPrintView.year,
      );
      expect(result.pages, 1);
      expect(result.text, contains('ינואר'));
      expect(result.text, contains('דצמבר'));
      expect(result.text, contains('2026'));
    });

    for (final entry in {
      'A4 לאורך': PdfPageFormat.a4,
      'A4 לרוחב': PdfPageFormat.a4.landscape,
      'A5 לאורך': PdfPageFormat.a5,
      'A5 לרוחב': PdfPageFormat.a5.landscape,
    }.entries) {
      test(
        'שנה לועזית ב-${entry.key}: מודפס מספר לכל אחד מימות השנה',
        () async {
          final result = await render(
            stateFor(CalendarView.month, type: CalendarType.gregorian),
            view: CalendarPrintView.year,
            format: entry.value,
          );
          final numbers = RegExp(
            r'(?<!\d)\d{1,2}(?!\d)',
          ).allMatches(result.text).length;
          // 365 ימים; ייתכנו עוד מספרים שאינם ימים.
          expect(numbers, greaterThanOrEqualTo(365));
        },
      );
    }

    test('בעמוד לרוחב השנה נכנסת בעמוד אחד', () async {
      final result = await render(
        stateFor(CalendarView.month),
        view: CalendarPrintView.year,
        format: PdfPageFormat.a4.landscape,
      );
      expect(result.pages, 1);
    });
  });

  group('הדפסת אירועים', () {
    for (final view in CalendarPrintView.values) {
      test('${view.name}: אירוע אישי מודפס כשהמתג דלוק ולא כשכבוי', () async {
        final state = stateFor(CalendarView.month);
        final on = await render(state, view: view);
        final off = await render(state, view: view, includeEvents: false);
        if (view != CalendarPrintView.year) {
          expect(on.text, contains('פגישת צוות'));
        }
        expect(off.text, isNot(contains('פגישת צוות')));
      });
    }

    test('חגים ופרשיות מודפסים גם בלי אירועים אישיים', () async {
      final result = await render(
        stateFor(CalendarView.month),
        includeEvents: false,
      );
      expect(result.text, contains('ראש השנה'));
      expect(result.text, contains('האזינו'));
    });
  });

  group('סימוני החגים', () {
    test('ראש השנה הוא חג, צום גדליה הוא תענית', () {
      final roshHashana = printMarksForDate(
        DateTime(2026, 9, 12),
        inIsrael: true,
      );
      expect(roshHashana.map((m) => m.kind), contains(PrintMarkKind.yomTov));
      final gedaliah = printMarksForDate(DateTime(2026, 9, 14), inIsrael: true);
      expect(strongestMarkKind(gedaliah), PrintMarkKind.fast);
    });

    test('יום טוב שני נבדל מחול המועד לפי העיר', () {
      final date = (JewishDate()..setJewishDate(5787, JewishDate.NISSAN, 16))
          .getGregorianCalendar();

      expect(
        strongestMarkKind(printMarksForDate(date, inIsrael: true)),
        PrintMarkKind.cholHamoed,
      );
      expect(
        strongestMarkKind(printMarksForDate(date, inIsrael: false)),
        PrintMarkKind.yomTov,
      );
    });

    test('בשבת יש פרשה שאינה צובעת את היום', () {
      final marks = printMarksForDate(DateTime(2026, 9, 19), inIsrael: true);
      expect(marks.map((m) => m.kind), contains(PrintMarkKind.parsha));
      expect(strongestMarkKind(marks), isNull);
    });

    test('יום חול רגיל בלי סימונים', () {
      expect(printMarksForDate(DateTime(2026, 9, 16), inIsrael: true), isEmpty);
    });
  });

  group('תקרות וברירות מחדל לפי תצוגת הדפסה', () {
    test('בשנה אין זמנים', () {
      expect(CalendarPrintView.year.maxZmanim, 0);
      expect(CalendarPrintView.year.defaultZmanim({'sunrise'}), isEmpty);
    });

    test('תצוגות אחרות מתיישרות עם תצוגת הלוח', () {
      expect(CalendarPrintView.month.maxZmanim, 3);
      expect(CalendarPrintView.week.maxZmanim, 14);
      expect(CalendarPrintView.day.maxZmanim, isNull);
      expect(CalendarPrintView.day.defaultZmanim({'chatzos'}), {'chatzos'});
    });
  });
}
