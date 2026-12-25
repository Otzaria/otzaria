import 'dart:async';
import 'dart:io';
import 'dart:math' show max;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kosher_dart/kosher_dart.dart';
import 'package:otzaria/printing/pdf_export_cancellation.dart';
import 'package:otzaria/printing/print_layout_queue.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_date_helpers.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_print_helpers.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_print_marks.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_print_options.dart';
import 'package:otzaria/tools/calendar/helpers/zmanim_helpers.dart';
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
    Set<String> zmanim = const {},
  }) async {
    final document = await rx.PdfDocument.openData(
      await createCalendarPdf(
        state,
        format,
        count: count,
        view: view,
        includeEvents: includeEvents,
        printedZmanim: zmanim,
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
          final counts = <int, int>{};
          for (final number in RegExp(
            r'(?<!\d)\d{1,2}(?!\d)',
          ).allMatches(result.text)) {
            final day = int.parse(number[0]!);
            counts[day] = (counts[day] ?? 0) + 1;
          }
          expect(counts, {
            for (var day = 1; day <= 31; day++)
              day: day <= 28 ? 12 : (day <= 30 ? 11 : 7),
          });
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

    test('רק יום טוב שאסור במלאכה הוא חג', () {
      for (final (month, day, kind) in [
        (JewishDate.TISHREI, 21, PrintMarkKind.cholHamoed), // הושענא רבה
        (JewishDate.TISHREI, 22, PrintMarkKind.yomTov),
        (JewishDate.KISLEV, 25, PrintMarkKind.minor),
        (JewishDate.ADAR_II, 14, PrintMarkKind.minor),
        (JewishDate.IYAR, 18, PrintMarkKind.minor),
      ]) {
        final date = (JewishDate()..setJewishDate(5787, month, day))
            .getGregorianCalendar();
        expect(
          strongestMarkKind(printMarksForDate(date, inIsrael: true)),
          kind,
          reason: '$day/$month',
        );
      }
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
  // #7655: ב-A5 לרוחב עם 14 זמנים נבחרים הודפסו רק 81 מתוך 98 שעות.
  group('הדפסת שבוע: כל מה שנבחר נכנס לעמוד', () {
    // 13 הזמנים בעלי השמות הארוכים ביותר, וזמן של יום שישי בלבד.
    final ids = {
      ...([
            for (final def in kZmanimRegistry)
              if (def.isRelevant == null) def,
          ]..sort((a, b) => b.fullName.length.compareTo(a.fullName.length)))
          .take(13)
          .map((def) => def.id),
      'fridayRegularMeal',
    };
    final time = RegExp(r'\d{1,2}:\d{2}');

    CalendarState weekWithEvents(int count) {
      final state = stateFor(CalendarView.week);
      return state.copyWith(
        events: [
          for (var i = 0; i < count; i++) event('אירוע $i', date, color: i % 8),
        ],
      );
    }

    int expectedTimes(CalendarState state) {
      final start = addCalendarDays(date, -(date.weekday % 7));
      var total = 0;
      for (var i = 0; i < 7; i++) {
        total += calendarPrintedZmanimFor(
          state,
          addCalendarDays(start, i),
          ids,
        ).length;
      }
      return total;
    }

    test('נבחרו 14 זמנים, כמו התקרה של השבוע', () {
      expect(ids, hasLength(CalendarPrintView.week.maxZmanim));
    });

    for (final (name, format) in [
      ('A5 לרוחב', PdfPageFormat.a5.landscape),
      ('A5', PdfPageFormat.a5),
      ('A4 לרוחב', PdfPageFormat.a4.landscape),
      ('A4', PdfPageFormat.a4),
      ('Letter לרוחב', PdfPageFormat.letter.landscape),
    ]) {
      test('$name: כל השעות של השבוע מודפסות בעמוד אחד', () async {
        final state = weekWithEvents(4);
        final expected = expectedTimes(state);
        expect(expected, greaterThan(90));
        final result = await render(
          state,
          view: CalendarPrintView.week,
          format: format,
          zmanim: ids,
        );
        expect(result.pages, 1);
        expect(time.allMatches(result.text).length, expected);
        for (var i = 0; i < 4; i++) {
          expect(result.text, contains('אירוע $i'));
        }
      });
    }

    test('אירועים שאין להם מקום מסוכמים ב-"+N" ולא נעלמים', () async {
      const count = 60;
      final state = stateFor(CalendarView.week);
      final result = await render(
        state.copyWith(
          events: [
            // שתי ספרות, כדי ש-'אירוע 01' לא יימצא בתוך 'אירוע 010'.
            for (var i = 0; i < count; i++)
              event('אירוע ${'$i'.padLeft(2, '0')}', date),
          ],
        ),
        view: CalendarPrintView.week,
        format: PdfPageFormat.a5.landscape,
        zmanim: ids,
      );
      final shown = [
        for (var i = 0; i < count; i++)
          if (result.text.contains('אירוע ${'$i'.padLeft(2, '0')}')) i,
      ];
      expect(shown, isNotEmpty);
      expect(shown, List.generate(shown.length, (i) => i));
      expect(shown.length, lessThan(count));
      expect(result.text, contains('+${count - shown.length}'));
    });

    test('בלי בחירה: זריחה ושקיעה בכל יום', () async {
      final document = await rx.PdfDocument.openData(
        await createCalendarPdf(
          stateFor(CalendarView.week),
          PdfPageFormat.a5.landscape,
          view: CalendarPrintView.week,
        ),
        sourceName: 'calendar-week-default.pdf',
      );
      addTearDown(document.dispose);
      final text = (await document.pages.single.loadText())!.fullText;
      expect(text, contains('זריחה'));
      expect(text, contains('שקיעה'));
      expect(time.allMatches(text).length, 14);
    });
  });

  group('סדר שורות הזמנים בשבוע', () {
    test('שם שמופיע רק בחלק מהימים נכנס אחרי השם שקדם לו', () {
      expect(
        zmanRows([
          [('א', '1'), ('ג', '3')],
          [('א', '1'), ('ב', '2'), ('ג', '3')],
          [('ג', '3'), ('ד', '4')],
        ]),
        ['א', 'ב', 'ג', 'ד'],
      );
    });
  });
  // כותרת אירוע ארוכה הודפסה בשתי שורות בלי המילה האחרונה ובלי סימן חיתוך.
  group('כותרת אירוע ארוכה', () {
    const longTitle = 'ברית מילה אצל משפחת כהן';
    // pdfium מחלץ את "…" כשלוש נקודות.
    final ellipsis = RegExp(r'…|\.\.\.');
    // ארוכה מכדי להיכנס גם בהקטנה המרבית של עמוד השבוע.
    final veryLong = List.filled(1000, 'מילה').join(' ');

    CalendarState withEvents(List<String> titles) =>
        stateFor(CalendarView.week).copyWith(
          events: [for (final title in titles) event(title, date)],
        );

    for (final (name, format) in [
      ('A5 לרוחב', PdfPageFormat.a5.landscape),
      ('A4', PdfPageFormat.a4),
    ]) {
      test('$name: בשבוע הכותרת מודפסת במלואה כשיש מקום', () async {
        final result = await render(
          withEvents([longTitle, 'פגישה', 'שיעור']),
          view: CalendarPrintView.week,
          format: format,
          zmanim: const {'sunrise', 'sunset'},
        );
        expect(result.text, contains('כהן'));
        expect(result.text, isNot(contains(ellipsis)));
      });
    }

    test('בחודש ובשבוע כותרת שאין לה מקום מסתיימת ב-"…"', () async {
      for (final view in [CalendarPrintView.month, CalendarPrintView.week]) {
        final result = await render(
          withEvents([veryLong]),
          view: view,
          format: PdfPageFormat.a5.landscape,
        );
        expect(result.text, contains(ellipsis), reason: view.name);
      }
    });

    test('ביום כותרת ארוכה מודפסת במלואה, ונחתכת רק מעבר לחצי עמוד', () async {
      Future<String> printed(int words) async => (await render(
        withEvents([List.filled(words, 'מילה').join(' ')]),
        view: CalendarPrintView.day,
      )).text;
      final full = await printed(80);
      expect('מילה'.allMatches(full).length, 80);
      expect(full, isNot(contains(ellipsis)));
      expect(await printed(2000), contains(ellipsis));
    });
  });

  // השוואה מלאה בין מה שחושב למה שהודפס, מילה במילה.
  group('שום דבר לא נחתך ולא נשמט', () {
    final levana = {
      for (final def in kZmanimRegistry)
        if (def.showHebrewDate) def.id,
    };
    final longNames =
        ([
              for (final def in kZmanimRegistry)
                if (def.isRelevant == null && !def.showHebrewDate) def,
            ]..sort((a, b) => b.fullName.length.compareTo(a.fullName.length)))
            .map((def) => def.id)
            .toList();
    final allFormats = [
      ('A5', PdfPageFormat.a5),
      ('A5 לרוחב', PdfPageFormat.a5.landscape),
      ('A4', PdfPageFormat.a4),
      ('A4 לרוחב', PdfPageFormat.a4.landscape),
      ('Letter לרוחב', PdfPageFormat.letter.landscape),
    ];

    // תווי הכיוון אינם נראים, ו-pdfium מחלץ סוגריים ומקפים לא במקומם.
    List<String> words(String text) => text
        .replaceAll(RegExp('[\u200e\u202a-\u202e\u2066-\u2069\u00a0]'), ' ')
        .replaceAll(RegExp(r'(?<=[א-ת])(?=\d)'), ' ')
        .split(RegExp(r'[\s()–—•°-]+'))
        .where((word) => word.isNotEmpty)
        .toList();

    /// כל מילה ב-[expected] מודפסת לפחות כמספר הפעמים שהיא מופיעה שם.
    void expectAllPrinted(String printed, Iterable<String> expected) {
      final counts = <String, int>{};
      for (final word in words(printed)) {
        counts[word] = (counts[word] ?? 0) + 1;
      }
      final missing = <String>[];
      for (final word in expected.expand(words)) {
        final left = (counts[word] ?? 0) - 1;
        counts[word] = left;
        if (left < 0) missing.add(word);
      }
      expect(missing, isEmpty);
      expect(printed, isNot(contains(RegExp(r'…|\.\.\.'))));
    }

    CalendarState stateOn(
      DateTime day, {
      CalendarType type = CalendarType.combined,
      bool twelveHourClock = false,
      List<CustomEvent> events = const [],
    }) => stateFor(CalendarView.week, type: type).copyWith(
      currentGregorianDate: day,
      selectedGregorianDate: day,
      currentJewishDate: JewishDate.fromDateTime(day),
      selectedJewishDate: JewishDate.fromDateTime(day),
      twelveHourClock: twelveHourClock,
      events: events,
    );

    List<DateTime> weekOf(DateTime day) => [
      for (var i = 0; i < 7; i++) addCalendarDays(day, i - day.weekday % 7),
    ];

    Iterable<String> contentOf(
      CalendarState state,
      List<DateTime> days,
      Set<String> daily,
    ) => [
      for (final day in days) ...[
        for (final (_, time) in calendarPrintedZmanimFor(state, day, daily))
          time,
        for (final mark in printMarksForDate(day, inIsrael: state.inIsrael))
          mark.text,
        for (final event in state.events)
          if (event.occursOn(day)) event.title,
      ],
    ];

    final sukkot = DateTime(2026, 10, 2);
    final yearEnd = DateTime(2026, 12, 30);

    for (final (name, format) in allFormats) {
      // #7911: "ליל שלישי ד׳ לחודש 21:59" הודפס בלי השעה.
      test('$name: זמן קידוש לבנה בשבוע מודפס בכל יום עם השעה', () async {
        final state = stateOn(sukkot);
        final result = await render(
          state,
          view: CalendarPrintView.week,
          format: format,
          zmanim: const {'tchilasKidushLevana3'},
        );
        expectAllPrinted(
          result.text,
          contentOf(state, weekOf(sukkot), const {'tchilasKidushLevana3'}),
        );
        expect(RegExp(r'\d{2}:\d{2}').allMatches(result.text).length, 7);
      });

      for (final (label, day) in [('סוכות', sukkot), ('סוף שנה', yearEnd)]) {
        for (final twelve in [false, true]) {
          test('$name: שבוע $label מלא, 14 זמנים, 12h=$twelve', () async {
            final ids = {...longNames.take(10), ...levana};
            final state = stateOn(
              day,
              twelveHourClock: twelve,
              events: [event('ברית מילה אצל משפחת כהן', day)],
            );
            final result = await render(
              state,
              view: CalendarPrintView.week,
              format: format,
              zmanim: ids,
            );
            expect(ids, hasLength(CalendarPrintView.week.maxZmanim));
            expect(result.pages, 1);
            expectAllPrinted(
              result.text,
              contentOf(state, weekOf(day), ids),
            );
          });
        }
      }

      for (final type in [CalendarType.combined, CalendarType.gregorian]) {
        test('$name: חודש ${type.name} עם שלושה זמנים', () async {
          final ids = longNames.take(3).toSet();
          final day = DateTime(2026, 12, 12);
          final state = stateOn(day, type: type);
          final jewish = JewishDate.fromDateTime(day);
          final first = type == CalendarType.gregorian
              ? DateTime(2026, 12)
              : addCalendarDays(day, 1 - jewish.getJewishDayOfMonth());
          final result = await render(
            state,
            view: CalendarPrintView.month,
            format: format,
            zmanim: ids,
          );
          expect(result.pages, 1);
          expectAllPrinted(result.text, [
            ...contentOf(state, [
              for (
                var i = 0;
                i <
                    (type == CalendarType.gregorian
                        ? 31
                        : jewish.getDaysInJewishMonth());
                i++
              )
                addCalendarDays(first, i),
            ], ids),
            for (final def in kZmanimRegistry)
              if (ids.contains(def.id)) def.fullName,
          ]);
        });
      }
    }

    test(
      'בחודש קידוש לבנה מודפס פעם אחת, ובחודש לועזי לכל חודש עברי',
      () async {
        for (final (type, count) in [
          (CalendarType.combined, 1),
          (CalendarType.gregorian, 2),
        ]) {
          final result = await render(
            stateOn(DateTime(2026, 11, 20), type: type),
            view: CalendarPrintView.month,
            format: PdfPageFormat.a5,
            zmanim: const {'tchilasKidushLevana3'},
          );
          expect(result.text, contains('תחילת קידוש לבנה'));
          expect(
            RegExp(r'\d{2}:\d{2}').allMatches(result.text).length,
            count,
            reason: type.name,
          );
        }
      },
    );

    test('מקרא קידוש לבנה שומר את דעות החישוב והזמן המקומי', () async {
      final day = DateTime(2026, 11, 20);
      const ids = {
        'tchilasKidushLevana7',
        'sofKidushLevanaMoldos',
        'sofKidushLevana15',
      };
      final clock = RegExp(r'\d{1,2}:\d{2}');
      for (final city in ['ירושלים', 'ניו יורק']) {
        final state = stateOn(
          day,
          type: CalendarType.gregorian,
          twelveHourClock: true,
        ).copyWith(selectedCity: city, inIsrael: city == 'ירושלים');
        final result = await render(
          state,
          view: CalendarPrintView.month,
          format: PdfPageFormat.a5.landscape,
          zmanim: ids,
        );
        final expected = {
          for (var i = 1; i <= 30; i++)
            ...calendarPrintedZmanimFor(state, DateTime(2026, 11, i), ids),
        };
        final expectedTimes = [
          for (final (_, time) in expected) clock.firstMatch(time)!.group(0),
        ]..sort();
        final printedTimes = [
          for (final match in clock.allMatches(result.text)) match.group(0),
        ]..sort();
        expect(expected, hasLength(6), reason: city);
        expect(printedTimes, expectedTimes, reason: city);
      }
    });

    test('#7911: ראש השנה ותחילת קידוש לבנה, A5 לאורך', () async {
      final day = DateTime(2026, 9, 13);
      final result = await render(
        stateOn(day),
        view: CalendarPrintView.week,
        format: PdfPageFormat.a5,
        zmanim: const {'tchilasKidushLevana3'},
      );
      expect('21:59'.allMatches(result.text).length, 7);
      expect('ראש השנה'.allMatches(result.text).length, 1);
      expect(result.text, isNot(contains(RegExp(r'…|\.\.\.'))));
    });

    test('#7911: ניו יורק, מאי 2026, A5: 93 שעות', () async {
      final result = await render(
        stateOn(
          DateTime(2026, 5, 10),
          type: CalendarType.gregorian,
        ).copyWith(selectedCity: 'ניו יורק', inIsrael: false),
        view: CalendarPrintView.month,
        format: PdfPageFormat.a5,
        zmanim: longNames.take(3).toSet(),
      );
      expect(RegExp(r'\d{2}:\d{2}').allMatches(result.text).length, 93);
    });

    // #7430: ב-A5 לרוחב חסרו מספרי הימים.
    test('שנה עברית מעוברת ב-A5 לרוחב: כל יום בכל חודש', () async {
      final result = await render(
        stateOn(sukkot),
        view: CalendarPrintView.year,
        format: PdfPageFormat.a5.landscape,
      );
      final counts = <String, int>{};
      for (final word in result.text.split(RegExp(r'\s+'))) {
        counts[word] = (counts[word] ?? 0) + 1;
      }
      final lengths = [
        for (var month = 1; month <= 13; month++)
          (JewishDate()..setJewishDate(5787, month, 1)).getDaysInJewishMonth(),
      ];
      for (var day = 1; day <= 30; day++) {
        // האותיות א–ו הן גם כותרות ימי השבוע של כל חודש.
        expect(
          counts[formatHebrewDay(day)],
          lengths.where((days) => days >= day).length + (day <= 6 ? 13 : 0),
          reason: formatHebrewDay(day),
        );
      }
    });

    // הפריסה משותפת לכל הדף: יום עמוס לא מקצר את הימים האחרים.
    test('אירוע נוסף לא מקטין את מספר האירועים שמודפסים', () async {
      final first = DateTime(2026, 11, 2);
      for (final (view, format) in [
        (CalendarPrintView.month, PdfPageFormat.a5),
        (CalendarPrintView.month, PdfPageFormat.a4),
        (CalendarPrintView.week, PdfPageFormat.a5.landscape),
      ]) {
        var previous = 0;
        for (var busiest = 3; busiest <= 40; busiest++) {
          final result = await render(
            stateOn(
              first,
              events: [
                for (var day = 0; day < 5; day++)
                  for (var i = 0; i < (day == 0 ? busiest : 3); i++)
                    event('פגישה', addCalendarDays(first, day)),
              ],
            ),
            view: view,
            format: format,
            zmanim: longNames.take(3).toSet(),
          );
          final shown = 'פגישה'.allMatches(result.text).length;
          final hidden = RegExp(r'\+(\d+)|(\d+)\+')
              .allMatches(result.text)
              .fold(0, (sum, m) => sum + int.parse(m[1] ?? m[2]!));
          expect(shown + hidden, busiest + 12);
          // ה-"+N" הראשון תופס שורה של אירוע אחד.
          expect(shown, greaterThanOrEqualTo(previous - 1), reason: '$view');
          previous = max(previous, shown);
        }
      }
    });

    test('מילה רחבה מהתא נשברת ונשארת בעמודת היום שלה', () async {
      const address = 'https://example.org/a/very/long/address/of/the/meeting';
      for (final view in [CalendarPrintView.week, CalendarPrintView.month]) {
        final document = await rx.PdfDocument.openData(
          await createCalendarPdf(
            stateOn(sukkot, events: [event(address, sukkot)]),
            PdfPageFormat.a4,
            view: view,
            printedZmanim: const {},
          ),
          sourceName: 'calendar-long-word.pdf',
        );
        addTearDown(document.dispose);
        final text = (await document.pages.single.loadText())!;
        expect(
          text.fullText.replaceAll(RegExp(r'\s'), ''),
          contains(address),
        );
        // יום שישי הוא העמודה השישית מימין.
        final column = (PdfPageFormat.a4.width - 40) / 7;
        for (final (i, char) in text.fullText.split('').indexed) {
          if (!RegExp('[a-z]').hasMatch(char)) continue;
          expect(text.charRects[i].left, greaterThan(20 + column));
          expect(text.charRects[i].right, lessThan(20 + 2 * column));
        }
      }
    });

    test(
      'ביום: עמוד המשך חוזר על התאריך, וכותרת האירועים לא נשארת לבדה',
      () async {
        for (var count = 1; count <= 40; count++) {
          final document = await rx.PdfDocument.openData(
            await createCalendarPdf(
              stateOn(sukkot, events: [event('פגישה', sukkot)]),
              PdfPageFormat.a5.landscape,
              view: CalendarPrintView.day,
              printedZmanim: longNames.take(count).toSet(),
            ),
            sourceName: 'calendar-day.pdf',
          );
          addTearDown(document.dispose);
          for (final (i, page) in document.pages.indexed) {
            final text = (await page.loadText())!.fullText;
            expect(text, contains('2/10/2026'), reason: '$count, עמוד $i');
            expect(text.contains('אירועים'), text.contains('פגישה'));
          }
        }
      },
    );
  });
}
