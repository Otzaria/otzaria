import 'dart:async';
import 'dart:convert';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/printing/view/printing_screen.dart';
import 'package:otzaria/printing/view/widgets/printing_widgets.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/theme/app_fonts.dart';
import 'package:otzaria/widgets/misc/app_dropdown_field.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../helpers/memory_settings_cache.dart';

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _FakeSettingsRepository extends Fake implements SettingsRepository {
  @override
  bool hasProtectedModePassword() => false;
}

final _bookText = ['<h1>ספר</h1>', for (var i = 1; i < 30; i++) 'שורה $i'];

final _toc = [TocEntry(text: 'ספר', index: 0, level: 1)];

/// מסך ההדפסה זוכר את הבחירות שמתארות איך המשתמש מדפיס — גופן, גודל, מפרשים,
/// שוליים, גודל דף וכיוון — מההדפסה הקודמת, כמו את יעד ההדפסה (issue #8476).
void main() {
  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (_) async => '/tmp');
  });

  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
  });

  setUp(() async {
    // התקנה נקייה בכל בדיקה; היעד: PDF, שבו מוצגים כל שדות הגופן.
    await Settings.init(cacheProvider: MemorySettingsCache());
    await Settings.setValue<int>('key-print-destination', 0);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
  }

  Future<void> openScreen(
    WidgetTester tester, {
    int startLine = 3,
    bool initialIncludeCommentaries = false,
  }) async {
    tester.view.physicalSize = const Size(1600, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final settingsBloc = _MockSettingsBloc();
    whenListen(
      settingsBloc,
      const Stream<SettingsState>.empty(),
      initialState: SettingsState.initial(),
    );
    await tester.pumpWidget(
      RepositoryProvider<SettingsRepository>.value(
        value: _FakeSettingsRepository(),
        child: BlocProvider<SettingsBloc>.value(
          value: settingsBloc,
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(0.5)),
              child: child!,
            ),
            home: PrintingScreen(
              data: Future.value(_bookText.join('\n')),
              bookId: 'ספר',
              startLine: startLine,
              tableOfContents: _toc,
              initialIncludeCommentaries: initialIncludeCommentaries,
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> closeScreen(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  }

  PrintingSliderRow slider(WidgetTester tester, String label) => tester
      .widget<PrintingSliderRow>(find.widgetWithText(PrintingSliderRow, label));

  PrintingSwitchRow switchRow(WidgetTester tester, String label) => tester
      .widget<PrintingSwitchRow>(find.widgetWithText(PrintingSwitchRow, label));

  AppDropdownField<T> dropdown<T>(WidgetTester tester, String label) =>
      tester.widget<AppDropdownField<T>>(
        find.descendant(
          of: find.widgetWithText(PrintingDropdownRow, label),
          matching: find.byType(AppDropdownField<T>),
        ),
      );

  ({
    double fontSize,
    String font,
    double margin,
    PdfPageFormat? format,
    pw.PageOrientation orientation,
    int? pagesPerSheet,
    bool commentaries,
    bool notes,
  })
  shown(WidgetTester tester) => (
    fontSize: slider(tester, 'גודל גופן').value,
    font: dropdown<String>(tester, 'גופן').value!,
    margin: slider(tester, 'שוליים').value,
    format: dropdown<PdfPageFormat>(tester, 'גודל עמוד').value,
    orientation: tester
        .widget<PrintingOrientationDropdownRow>(
          find.byType(PrintingOrientationDropdownRow),
        )
        .value,
    pagesPerSheet: dropdown<int>(tester, 'עמודים בגליון').value,
    commentaries: switchRow(tester, 'כלול מפרשים').value,
    notes: switchRow(tester, 'כלול הערות אישיות').value,
  );

  final defaults = (
    fontSize: 15.0,
    font: AppFonts.fontPaths.keys.first,
    margin: 20.0,
    format: PdfPageFormat.a4,
    orientation: pw.PageOrientation.portrait,
    pagesPerSheet: 1,
    commentaries: false,
    notes: false,
  );

  testWidgets('הפעלה ראשונה — ברירות המחדל של היום', (tester) async {
    await openScreen(tester);
    expect(shown(tester), defaults);
    await closeScreen(tester);
  });

  testWidgets('בוחרים, סוגרים ופותחים — אותן בחירות', (tester) async {
    await openScreen(tester);
    final otherFont = AppFonts.fontPaths.keys.elementAt(2);
    slider(tester, 'גודל גופן').onChangeEnd!(22);
    await tester.pump();
    dropdown<String>(tester, 'גופן').onSelected!(otherFont);
    await tester.pump();
    slider(tester, 'שוליים').onChangeEnd!(35);
    await tester.pump();
    dropdown<PdfPageFormat>(tester, 'גודל עמוד').onSelected!(PdfPageFormat.a5);
    await tester.pump();
    tester
        .widget<PrintingOrientationDropdownRow>(
          find.byType(PrintingOrientationDropdownRow),
        )
        .onChanged(pw.PageOrientation.landscape);
    await tester.pump();
    dropdown<int>(tester, 'עמודים בגליון').onSelected!(2);
    await tester.pump();
    switchRow(tester, 'כלול מפרשים').onChanged(true);
    await tester.pump();
    switchRow(tester, 'כלול הערות אישיות').onChanged(true);
    await settle(tester);
    await closeScreen(tester);

    // ספר אחר, מקום אחר: הבחירות של איך מדפיסים חוזרות.
    await openScreen(tester, startLine: 10);
    expect(shown(tester), (
      fontSize: 22.0,
      font: otherFont,
      margin: 35.0,
      format: PdfPageFormat.a5,
      orientation: pw.PageOrientation.landscape,
      pagesPerSheet: 2,
      commentaries: true,
      notes: true,
    ));
    await closeScreen(tester);
  });

  testWidgets('ערך שמור שאינו תקף עוד — ברירת המחדל של היום', (tester) async {
    await Settings.setValue<String>(
      'key-print-choices',
      jsonEncode({
        'font': 'גופן שהוסר מהמחשב',
        'fontSize': 400.0,
        'margin': -3.0,
        'pageFormat': 'B7',
        'orientation': 'diagonal',
        'pagesPerSheet': 3,
        'includeCommentaries': 'yes',
      }),
    );
    await openScreen(tester);
    expect(shown(tester), defaults);
    await closeScreen(tester);

    await Settings.setValue<String>('key-print-choices', '{not json');
    await openScreen(tester);
    expect(shown(tester), defaults);
    await closeScreen(tester);
  });

  testWidgets(
    'הדפסה מצורת הדף פותחת עם מפרשים, ואינה הופכת זאת לברירת מחדל להדפסה רגילה',
    (tester) async {
      await openScreen(tester, initialIncludeCommentaries: true);
      expect(switchRow(tester, 'כלול מפרשים').value, isTrue);
      slider(tester, 'גודל גופן').onChangeEnd!(18);
      await settle(tester);
      await closeScreen(tester);

      await openScreen(tester);
      expect(switchRow(tester, 'כלול מפרשים').value, isFalse);
      expect(slider(tester, 'גודל גופן').value, 18.0);
      await closeScreen(tester);
    },
  );

  testWidgets('מספר שמור שאינו סופי אינו חוסם שמירה של שדה אחר', (
    tester,
  ) async {
    await Settings.setValue<String>(
      'key-print-choices',
      '{"fontSize":1e999,"margin":-1e999,"pagesPerSheet":2}',
    );
    await openScreen(tester);
    expect(slider(tester, 'גודל גופן').value, defaults.fontSize);
    expect(slider(tester, 'שוליים').value, defaults.margin);
    final font = AppFonts.fontPaths.keys.elementAt(1);
    dropdown<String>(tester, 'גופן').onSelected!(font);
    await closeScreen(tester);

    await openScreen(tester);
    expect(dropdown<String>(tester, 'גופן').value, font);
    expect(dropdown<int>(tester, 'עמודים בגליון').value, 2);
    await closeScreen(tester);
  });

  testWidgets('גופן מחשב שמור חוזר עם השלמת הסריקה', (tester) async {
    const font = 'גופן מהמחשב';
    final warmUp = Completer<void>();
    AppFonts.debugResetSystemFontsCache();
    AppFonts.debugWarmUpFuture = warmUp.future;
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() {
      AppFonts.debugResetSystemFontsCache();
      debugDefaultTargetPlatformOverride = null;
    });
    await Settings.setValue<String>(
      'key-print-choices',
      jsonEncode({'font': font}),
    );
    await openScreen(tester);
    AppFonts.debugSystemFontsHebrewCache = const [
      FontInfo(value: font, label: font),
    ];
    warmUp.complete();
    await settle(tester);
    expect(dropdown<String>(tester, 'גופן').value, font);
    await closeScreen(tester);
  });

  // QA: חלונות של אוצריא חולקים isolate אחד ואת אותן Settings. מסך הדפסה
  // שפתוח בחלון אחד לא מוחק בחירה שנשמרה בינתיים בחלון אחר.
  testWidgets('בחירה שנשמרה בחלון אחר בזמן שהמסך פתוח אינה נמחקת', (
    tester,
  ) async {
    final otherFont = AppFonts.fontPaths.keys.elementAt(1);
    await openScreen(tester);
    // חלון אחר בוחר גופן בזמן שהמסך הזה פתוח.
    await Settings.setValue<String>(
      'key-print-choices',
      jsonEncode({'font': otherFont}),
    );
    slider(tester, 'גודל גופן').onChangeEnd!(22);
    await settle(tester);
    await closeScreen(tester);

    await openScreen(tester);
    expect(slider(tester, 'גודל גופן').value, 22.0);
    expect(dropdown<String>(tester, 'גופן').value, otherFont);
    await closeScreen(tester);
  });
}
