import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/resolving_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/utils/navigation/book_opening_policy.dart';

import '../../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });
  TextBookTab textTab() => TextBookTab(
    book: TextBook(title: 'בראשית'),
    index: 100,
    searchText: 'ויצא',
  );
  PdfBookTab pdfTab() => PdfBookTab(
    book: PdfBook(title: 'ספר', path: '/books/book.pdf'),
    pageNumber: 8,
    searchText: 'ויצא',
  );
  OpenedTab makeTab(String kind) => switch (kind) {
    'text' => textTab(),
    'pdf' => pdfTab(),
    'mapping' => ResolvingTab(
      fallbackTab: textTab(),
      resolve: () async => pdfTab(),
    ),
    _ => throw StateError(kind),
  };

  for (final kind in ['text', 'pdf', 'mapping']) {
    for (final enabled in [false, true]) {
      test(
        'פתיחת $kind עם העדפה $enabled משמרת יעד ומיקוד ברקע (#6182)',
        () async {
          await Settings.setValue(
            SettingsRepository.keyOpenBooksInNewTab,
            enabled,
          );
          final tab = makeTab(kind);
          addTearDown(tab.dispose);
          final request = OpenOrFocusTab(
            tab,
            targetTitle: 'ויצא',
            insertAdjacent: true,
            inBackground: true,
            navigateToPositionIfReused: true,
            matchBookOnly: true,
          );
          final result = bookOpeningEvent(request);
          if (enabled) {
            expect(result, isA<AddTab>());
            final add = result as AddTab;
            expect(add.tab, same(tab));
            expect(add.insertAdjacent, isTrue);
            expect(add.inBackground, isTrue);
          } else {
            expect(result, same(request));
          }
        },
      );
    }
  }

  test('פתיחה עצמאית אינה דורסת מקום היסטוריה מכרטיסייה סגורה', () async {
    await Settings.setValue(SettingsRepository.keyOpenBooksInNewTab, true);
    final tab = textTab()..historySlot = 'closed-tab-slot';
    addTearDown(tab.dispose);

    expect(bookOpeningEvent(OpenOrFocusTab(tab)), isA<AddTab>());
    expect(tab.historySlot, isNotNull);
    expect(tab.historySlot, isNot('closed-tab-slot'));
  });

  test('מיפוי משמר את מזהה הקריאה החדש בשמירה ובהחלפה', () async {
    await Settings.setValue(SettingsRepository.keyOpenBooksInNewTab, true);
    final tab = makeTab('mapping') as ResolvingTab;
    addTearDown(tab.dispose);

    expect(bookOpeningEvent(OpenOrFocusTab(tab)), isA<AddTab>());
    final slot = tab.fallbackTab.historySlot;
    expect(slot, isNotNull);
    expect(tab.toJson()['historySlot'], slot);
    final resolved = await tab.ensureResolved();
    addTearDown(resolved.dispose);
    expect(resolved.historySlot, slot);
  });

  test('שחזור מקום היסטוריה מפורש אינו מומר להוספת עותק (#6182)', () async {
    await Settings.setValue(SettingsRepository.keyOpenBooksInNewTab, true);
    final tab = textTab();
    addTearDown(tab.dispose);
    final request = OpenOrFocusTab(tab, matchHistorySlot: true);
    expect(bookOpeningEvent(request), same(request));
  });

  test('מיקוד כלי וטאב משולב שומר את המדיניות המקורית (#6182)', () async {
    await Settings.setValue(SettingsRepository.keyOpenBooksInNewTab, true);
    final tabs = <OpenedTab>[
      ToolTab(toolId: 'builtin.gematria', title: 'גימטריה'),
      CombinedTab(rightTab: textTab(), leftTab: pdfTab()),
    ];
    for (final tab in tabs) {
      addTearDown(tab.dispose);
      final request = OpenOrFocusTab(tab);
      expect(bookOpeningEvent(request), same(request));
    }
  });
}
