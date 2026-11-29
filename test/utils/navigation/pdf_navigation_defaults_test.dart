import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/bookmarks/utils/bookmark_from_tab.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/utils/in_book_search_routing.dart';
import 'package:otzaria/search/utils/search_result_opener.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_commentators_tab.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/utils/navigation/book_open_coordinator.dart';
import 'package:otzaria/utils/ui/reading_left_pane_policy.dart';

import '../../helpers/memory_settings_cache.dart';

class _Tabs extends Fake implements TabsBloc {
  @override
  TabsState get state => TabsState.initial();
  @override
  Stream<TabsState> get stream => const Stream.empty();
  @override
  void add(TabsEvent event) {}
}

class _History extends Fake implements HistoryBloc {
  @override
  HistoryState get state => HistoryInitial();
}

class _Navigation extends Fake implements NavigationBloc {}

bool _pane(OpenedTab tab) => switch (tab) {
  PdfBookTab() => tab.showLeftPane.value,
  TextBookTab() => tab.blocState.showLeftPane,
  _ => throw StateError('Expected a reading tab'),
};

Book _book(bool pdf) => pdf
    ? PdfBook(title: 'ספר PDF', path: '/books/test.pdf')
    : TextBook(title: 'ספר טקסט');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => Settings.init(cacheProvider: MemorySettingsCache()));

  Future<void> preferences({required bool text, required bool pdf}) async {
    await Settings.setValue(SettingsRepository.keyDefaultSidebarOpen, text);
    await Settings.setValue(SettingsRepository.keyDefaultPdfSidebarOpen, pdf);
  }

  BookOpenCoordinator coordinator(double width) => BookOpenCoordinator(
    tabsBloc: _Tabs(),
    historyBloc: _History(),
    navigationBloc: _Navigation(),
    layoutWidth: () => width,
  );

  for (final pdfOpen in [false, true]) {
    for (final width in [411.0, 1400.0]) {
      for (final hasSearch in [false, true]) {
        test(
          'פתיחה חדשה מבדילה סוג ספר: PDF=$pdfOpen, width=$width, search=$hasSearch',
          () async {
            await preferences(text: !pdfOpen, pdf: pdfOpen);
            for (final isPdf in [false, true]) {
              final tab = coordinator(width).buildTab(
                _book(isPdf),
                isPdf ? 9 : 8,
                hasSearch ? 'שאילתה' : '',
              );
              addTearDown(tab.dispose);
              expect(
                _pane(tab),
                width > 600 && (hasSearch || (isPdf ? pdfOpen : !pdfOpen)),
              );
              if (tab is PdfBookTab) expect(tab.pageNumber, 9);
              if (tab is TextBookTab) expect(tab.index, 8);
            }
          },
        );
      }
    }
  }

  test('PDF חדש מכבד כיבוי נפרד אף שטקסט נפתח עם ניווט', () async {
    await preferences(text: true, pdf: false);
    final tab = coordinator(1400).buildTab(_book(true), 9, '') as PdfBookTab;
    addTearDown(tab.dispose);
    expect(tab.showLeftPane.value, isFalse);
    tab.showLeftPane.value = true;
    await preferences(text: false, pdf: false);
    expect(
      tab.showLeftPane.value,
      isTrue,
      reason: 'העדפה לפתיחה אינה מבטלת פתיחה ידנית',
    );
    expect(tab.pageNumber, 9);
  });

  for (final open in [false, true]) {
    testWidgets('מצב כרטיסייה מפורש ושכפול גוברים על ההעדפה והרוחב — $open', (
      tester,
    ) async {
      tester.view
        ..physicalSize = const Size(411, 900)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await preferences(text: !open, pdf: !open);
      final tab = PdfBookTab.fromJson({
        'book': _book(true).toJson(),
        'pageNumber': 9,
        'showLeftPane': open,
        'searchText': 'שאילתה שמורה',
      });
      addTearDown(tab.dispose);
      final copied = tab.clone() as PdfBookTab;
      addTearDown(copied.dispose);
      expect(tab.showLeftPane.value, open);
      expect(copied.showLeftPane.value, open);
      expect(tab.pageNumber, 9);
      expect(copied.pageNumber, 9);
    });
  }

  testWidgets('PDF ישן ללא מצב חלונית יורש את העדפת PDF', (tester) async {
    tester.view
      ..physicalSize = const Size(1400, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await preferences(text: true, pdf: false);
    final tab = PdfBookTab.fromJson({
      'book': _book(true).toJson(),
      'pageNumber': 9,
    });
    addTearDown(tab.dispose);
    expect(tab.showLeftPane.value, isFalse);
  });

  for (final width in [411.0, 1400.0]) {
    for (final pdfOpen in [false, true]) {
      test(
        'סימניות ספר ומפרשי PDF מכבדות את ההעדפה: $width, $pdfOpen',
        () async {
          await preferences(text: !pdfOpen, pdf: pdfOpen);
          for (final isPdf in [false, true]) {
            final tab = tabFromBookmark(
              Bookmark(book: _book(isPdf), index: 9, ref: 'ספר'),
              screenWidth: width,
            );
            addTearDown(tab.dispose);
            expect(_pane(tab), width > 600 && (isPdf ? pdfOpen : !pdfOpen));
          }
          final commentary = tabFromBookmark(
            Bookmark(
              book: _book(true),
              index: 9,
              ref: 'מפרשי ספר',
              targetKind: BookmarkTargetKind.commentators,
            ),
            screenWidth: width,
          ) as PdfCommentatorsTab;
          addTearDown(commentary.dispose);
          expect(
            commentary.sourceTab.showLeftPane.value,
            width > 600 && pdfOpen,
          );
          expect(commentary.sourceTab.pageNumber, 9);
        },
      );
    }
  }

  for (final width in [411.0, 1400.0]) {
    for (final pdfOpen in [false, true]) {
      for (final search in ['', 'מילה']) {
        testWidgets(
          'פתיחת תוצאת PDF שומרת מדיניות חיפוש: $width, $pdfOpen, $search',
          (tester) async {
            tester.view
              ..physicalSize = Size(width, 900)
              ..devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            await preferences(text: !pdfOpen, pdf: pdfOpen);
            late BuildContext context;
            await tester.pumpWidget(
              BlocProvider<TabsBloc>.value(
                value: _Tabs(),
                child: Builder(
                  builder: (value) {
                    context = value;
                    return const SizedBox.shrink();
                  },
                ),
              ),
            );
            final tab = await openSearchResultInReader(
              context,
              resolvedBook: _book(true),
              title: 'ספר PDF',
              reference: 'עמוד ט',
              segment: 8,
              isPdf: true,
              filePath: '/books/test.pdf',
              searchText: search,
              searchOptions: const {},
              alternativeWords: const {},
              spacingValues: const {},
              inBook: const InBookSearchParameters(
                searchMode: SearchMode.exact,
                distance: 0,
              ),
            ) as PdfBookTab;
            addTearDown(tab.dispose);
            expect(
              tab.showLeftPane.value,
              pdfOpen || (width > 600 && search.isNotEmpty),
            );
            expect(tab.pageNumber, 9);
            expect(tab.searchOrigin, InBookSearchOrigin.globalResult);
          },
        );
      }
    }
  }

  test('המדיניות יורשת את ההעדפה הישנה רק כשאין ערך PDF מפורש', () async {
    await Settings.setValue(SettingsRepository.keyDefaultSidebarOpen, true);
    expect(defaultReadingLeftPaneOpen(isPdf: true), isTrue);
    await Settings.setValue(SettingsRepository.keyDefaultPdfSidebarOpen, false);
    expect(defaultReadingLeftPaneOpen(isPdf: true), isFalse);
    expect(defaultReadingLeftPaneOpen(), isTrue);
  });
}
