import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/text_book/repository/book_notes_repository.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/divine_names/models/divine_name_spans.dart';
import 'package:otzaria/divine_names/repository/divine_names_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/printing/view/printing_screen.dart';
import 'package:otzaria/printing/print_content_models.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';

import '../helpers/memory_settings_cache.dart';

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

/// כל כתיבה להגדרות הייתה נכשלת כאן: Fake זורק על כל מתודה שלא מומשה.
class _FakeSettingsRepository extends Fake implements SettingsRepository {
  @override
  bool hasProtectedModePassword() => false;
}

const _turLine =
    'ובבקר לכן <b data-otzaria-tur-seif="true">[סעיף א]</b> צריך האדם '
    '<b data-otzaria-tur-seif="true">[סעיפים ט, י]</b> להתגבר';

/// #4394, Bshlomecha על #7669 (20.12): גם בהדפסה ובייצוא ל-PDF תג הסעיף של
/// הטור מודפס כאות בלבד, כמו בקורא — בלי "סעיף"/"סעיפים" ובלי סוגריים.
void main() {
  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');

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
    }) async => BookNotes.empty;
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
    printed.clear();
    DivineNamesRepository.instance.clear();
    BookNotesRepository.instance.clear();
    PrintingScreen.debugOnPrintBlocks = (blocks) {
      printed
        ..clear()
        ..addAll(blocks.map((b) => b['text'] ?? ''));
    };
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      // התצוגה המקדימה מתוזמנת ב-Timer של 250ms.
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> pumpScreen(WidgetTester tester, PrintingScreen screen) async {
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
            home: screen,
          ),
        ),
      ),
    );
    await settle(tester);
  }

  const expected = 'ובבקר לכן א צריך האדם ט, י להתגבר';

  testWidgets('הדפסת הספר ו-PDF: תג הסעיף מודפס כאות בלבד', (tester) async {
    await pumpScreen(
      tester,
      PrintingScreen(
        data: Future.value(['טור', _turLine].join('\n')),
        bookId: 'טור',
        book: TextBook(title: 'טור'),
        startLine: 1,
        endLine: 2,
        displayProfile: const TextDisplayProfile(),
      ),
    );
    expect(printed, contains(expected), reason: '$printed');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('הדפסת טקסט נבחר: תג הסעיף מודפס כאות בלבד', (tester) async {
    await pumpScreen(
      tester,
      PrintingScreen(
        data: Future.value(''),
        bookId: 'טור',
        prebuiltBlocks: const [
          PrintBlock(kind: PrintBlockKind.text, text: _turLine),
        ],
        displayProfile: const TextDisplayProfile(),
      ),
    );
    expect(printed, contains(expected), reason: '$printed');
    await tester.pumpWidget(const SizedBox());
  });
}
