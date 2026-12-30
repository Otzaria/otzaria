import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/divine_names/models/divine_name_spans.dart';
import 'package:otzaria/divine_names/repository/divine_names_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/printing/view/printing_screen.dart';
import 'package:otzaria/printing/view/widgets/printing_widgets.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/text_book/repository/book_notes_repository.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';

import '../helpers/memory_settings_cache.dart';

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _FakeSettingsRepository extends Fake implements SettingsRepository {
  @override
  bool hasProtectedModePassword() => false;
}

const _psalms = [
  '<h1>תהלים</h1>',
  '<h2>פרק א</h2>',
  '(א) אַשְׁרֵי הָאִישׁ',
  '(ב) כִּי אִם בְּתוֹרַת הַשֵּׁם חֶפְצוֹ ',
  '(ג) וְהָיָה כְּעֵץ',
  '<h2>פרק ב</h2>',
  '(א) לָמָּה רָגְשׁוּ גוֹיִם',
  '(ב) יִתְיַצְּבוּ מַלְכֵי אֶרֶץ',
];

final _toc = [
  TocEntry(text: 'תהלים', index: 0, level: 1),
  TocEntry(text: 'פרק א', index: 1, level: 2),
  TocEntry(text: 'פרק ב', index: 5, level: 2),
];

/// הדפסת ספר שהקורא מציג כטקסט רציף (#8108): הפסוקים שבין שתי כותרות
/// מתחברים לפסקה אחת, כמו בקורא, רק כשמתג "טקסט רציף" פעיל.
void main() {
  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  var bookNotes = BookNotes.empty;

  setUpAll(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (_) async => '/tmp');
    DivineNamesRepository.instance.debugLoader = (
      title, {
      categoryId,
      required source,
    }) async => DivineNameSpans.empty;
    BookNotesRepository.instance.debugLoader = (
      title, {
      categoryId,
      required source,
    }) async => bookNotes;
  });

  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
    DivineNamesRepository.instance
      ..debugLoader = null
      ..clear();
    BookNotesRepository.instance
      ..debugLoader = null
      ..clear();
    PrintingScreen.debugOnPrintBlocks = null;
  });

  final printed = <String>[];
  setUp(() {
    bookNotes = BookNotes.empty;
    printed.clear();
    DivineNamesRepository.instance.clear();
    BookNotesRepository.instance.clear();
    PrintingScreen.debugOnPrintBlocks = (blocks) {
      printed
        ..clear()
        ..addAll(
          blocks.map((b) => '${b['kind']}:${b['text'] ?? b['title'] ?? ''}'),
        );
    };
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> pumpScreen(
    WidgetTester tester, {
    List<String> lines = _psalms,
    int startLine = 0,
    int? endLine,
    bool supportsContinuousText = true,
    bool initialContinuousText = true,
  }) async {
    tester.view.physicalSize = const Size(1600, 1200);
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
              data: Future.value(lines.join('\n')),
              bookId: 'תהלים',
              book: TextBook(title: 'תהלים'),
              startLine: startLine,
              endLine: endLine ?? lines.length,
              tableOfContents: _toc,
              supportsContinuousText: supportsContinuousText,
              initialContinuousText: initialContinuousText,
              displayProfile: const TextDisplayProfile(),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  Finder continuousSwitch() =>
      find.widgetWithText(PrintingSwitchRow, 'טקסט רציף');

  testWidgets('ברצף: פסוקי כל פרק מודפסים כפסקה אחת, הכותרות לבדן', (
    tester,
  ) async {
    await pumpScreen(tester);

    expect(tester.widget<PrintingSwitchRow>(continuousSwitch()).value, isTrue);
    expect(printed, [
      'text:תהלים',
      'text:פרק א',
      'text:(א) אַשְׁרֵי הָאִישׁ (ב) כִּי אִם בְּתוֹרַת הַשֵּׁם חֶפְצוֹ '
          '(ג) וְהָיָה כְּעֵץ',
      'text:פרק ב',
      'text:(א) לָמָּה רָגְשׁוּ גוֹיִם (ב) יִתְיַצְּבוּ מַלְכֵי אֶרֶץ',
    ]);
  });

  testWidgets('הקורא מחולק לפסוקים: המתג כבוי, והפעלתו מחברת את הפסוקים', (
    tester,
  ) async {
    await pumpScreen(tester, initialContinuousText: false);

    expect(tester.widget<PrintingSwitchRow>(continuousSwitch()).value, isFalse);
    expect(printed, hasLength(_psalms.length));
    expect(printed[3], 'text:(ב) כִּי אִם בְּתוֹרַת הַשֵּׁם חֶפְצוֹ ');

    tester.widget<PrintingSwitchRow>(continuousSwitch()).onChanged(true);
    await settle(tester);

    expect(printed, hasLength(5));
    expect(printed[4], startsWith('text:(א) לָמָּה רָגְשׁוּ גוֹיִם (ב)'));
  });

  testWidgets('ספר שאין לו תצוגה רציפה: אין מתג, וכל שורה לבדה', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      supportsContinuousText: false,
      initialContinuousText: true,
    );

    expect(continuousSwitch(), findsNothing);
    expect(printed, hasLength(_psalms.length));
  });

  testWidgets('טווח שמתחיל באמצע פרק מתחבר מהשורה הראשונה שבו', (
    tester,
  ) async {
    await pumpScreen(tester, startLine: 3, endLine: 7);

    expect(printed, [
      'text:(ב) כִּי אִם בְּתוֹרַת הַשֵּׁם חֶפְצוֹ (ג) וְהָיָה כְּעֵץ',
      'text:פרק ב',
      'text:(א) לָמָּה רָגְשׁוּ גוֹיִם',
    ]);
  });

  testWidgets('הערה שמודפסת אחרי פסוק שוברת את הפסקה, כמו כרטיס בקורא', (
    tester,
  ) async {
    bookNotes = (BookNotesBuilder()..add(3, 0, null, 'הערה על פסוק ב')).build();
    await pumpScreen(tester);

    expect(printed.sublist(2, 6), [
      'text:(א) אַשְׁרֵי הָאִישׁ (ב) כִּי אִם בְּתוֹרַת הַשֵּׁם חֶפְצוֹ',
      'noteTitle:הערות',
      'note:הערה על פסוק ב',
      'text:(ג) וְהָיָה כְּעֵץ',
    ]);
  });

  testWidgets('שורת הדרן עומדת לבדה, כמו בלוק בתוך הפסקה בקורא', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      lines: [
        ..._psalms.take(4),
        '<br><br><big><strong>הדרן עלך מאימתי</strong></big>',
        ..._psalms.skip(4),
      ],
      endLine: 6,
    );

    expect(printed.sublist(2), [
      'text:(א) אַשְׁרֵי הָאִישׁ (ב) כִּי אִם בְּתוֹרַת הַשֵּׁם חֶפְצוֹ',
      startsWith('text:'),
      'text:(ג) וְהָיָה כְּעֵץ',
    ]);
    expect(printed[3], contains('הדרן עלך מאימתי'));
    expect(printed[3], isNot(contains('חֶפְצוֹ')));
  });
}
