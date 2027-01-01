import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/book_protection/repository/book_protection_repository.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/divine_names/models/divine_name_spans.dart';
import 'package:otzaria/divine_names/repository/divine_names_repository.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/printing/view/printing_screen.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/text_book/repository/book_notes_repository.dart';

import '../helpers/memory_settings_cache.dart';
import '../helpers/printing_raster_idle.dart';

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _FakeSettingsRepository extends Fake implements SettingsRepository {
  @override
  bool hasProtectedModePassword() => false;
}

class _Repository extends Fake implements SeforimRepository {
  @override
  Future<BookProtectionTables> getBookProtectionTables() async => (
    levels: <int, int>{},
    banners: <int, String>{},
    booksByTitle: <String, List<({int id, int? categoryId})>>{},
  );
}

/// כמו DbReadWorker.batched: קריאות שנשלחות באותו סבב סינכרוני יוצאות יחד.
/// [rounds] הוא מספר הבקשות שה-worker היה מקבל.
class _BatchingProvider extends Fake implements LibraryProvider {
  int calls = 0;
  int rounds = 0;
  bool _roundOpen = false;

  @override
  Future<String> getLinkContent(Link link) async {
    calls++;
    if (!_roundOpen) {
      _roundOpen = true;
      rounds++;
      scheduleMicrotask(() => _roundOpen = false);
    }
    return 'פירוש ${link.index2}';
  }
}

const _commentator = 'רש"י על תהילים';

final _bookText = [
  '<h1>תהילים</h1>',
  '<h2>פרק א</h2>',
  for (var i = 1; i <= 20; i++) 'א$i',
  '<h2>פרק ב</h2>',
  for (var i = 1; i <= 20; i++) 'ב$i',
];

final _toc = [
  TocEntry(text: 'תהילים', index: 0, level: 1),
  TocEntry(text: 'פרק א', index: 1, level: 2),
  TocEntry(text: 'פרק ב', index: 22, level: 2),
];

/// קטע רש"י לכל פסוק (שורות 3-22 ו-24-43, ממוספרות מ-1).
final _links = [
  for (final line in [
    for (var l = 3; l <= 22; l++) l,
    for (var l = 24; l <= 43; l++) l,
  ])
    Link(
      heRef: 'רש"י על תהילים $line',
      index1: line,
      path2: _commentator,
      index2: line,
      connectionType: 'commentary',
    ),
];

void main() {
  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  final manager = LibraryProviderManager.instance;

  setUpAll(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (_) async => '/tmp');
  });

  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
  });

  testWidgets('הדפסת הספר עם מפרש: תוכן המפרש נקרא בבקשה אחת ל-worker, '
      'לא בבקשה לכל קטע', (tester) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Link.clearContentCache();
    final provider = _BatchingProvider();
    manager.seedMappingsForTesting(
      mapping: {
        BookCompositeKey.create(title: _commentator, categoryId: 1): provider,
      },
      providers: [provider],
    );
    addTearDown(() {
      manager.resetForTesting();
      Link.clearContentCache();
    });
    DivineNamesRepository.instance.clear();
    BookNotesRepository.instance.clear();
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
    addTearDown(() {
      DivineNamesRepository.instance
        ..debugLoader = null
        ..clear();
      BookNotesRepository.instance
        ..debugLoader = null
        ..clear();
    });
    BookProtectionRepository.instance.debugRepositoryFor = (_) async =>
        _Repository();
    addTearDown(BookProtectionRepository.instance.debugReset);

    final produced = <List<Map<String, String>>>[];
    PrintingScreen.debugOnPrintBlocks = produced.add;
    addTearDown(() => PrintingScreen.debugOnPrintBlocks = null);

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
              bookId: 'תהילים',
              startLine: 0,
              endLine: _bookText.length,
              tableOfContents: _toc,
              protection: BookProtection.none,
              activeCommentators: const [_commentator],
              initialIncludeCommentaries: true,
              links: _links,
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 200 && produced.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpWidget(const SizedBox());
    await drainPrintingRasterQueue(tester);

    expect(produced, hasLength(1));
    final commentary = [
      for (final block in produced.single)
        if (block['kind'] == 'commentary') block['text'],
    ];
    // כל הקטעים, בסדר הפסוקים, כמו קודם.
    expect(commentary, [for (final link in _links) 'פירוש ${link.index2}']);
    expect(provider.calls, _links.length);
    expect(provider.rounds, 1);
  });
}
