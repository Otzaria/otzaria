import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/utils/in_book_search_routing.dart';
import 'package:otzaria/search/utils/search_result_opener.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';

import '../test_helpers/memory_cache_provider.dart';

class _TabsBloc extends MockBloc<TabsEvent, TabsState> implements TabsBloc {}

void main() {
  setUpAll(() => registerFallbackValue(CloseAllTabs()));
  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });
  for (final isPdf in [false, true]) {
    for (final enabled in [false, true]) {
      for (final background in [false, true]) {
        testWidgets(
          'פתיחת תוצאה pdf=$isPdf חדש=$enabled רקע=$background (#6182)',
          (tester) async {
            await Settings.setValue('key-open-books-in-new-tab', enabled);
            final bloc = _TabsBloc();
            whenListen(
              bloc,
              const Stream<TabsState>.empty(),
              initialState: TabsState.initial(),
            );
            addTearDown(bloc.close);
            late BuildContext context;
            await tester.pumpWidget(
              BlocProvider<TabsBloc>.value(
                value: bloc,
                child: MaterialApp(
                  home: Builder(
                    builder: (value) {
                      context = value;
                      return const SizedBox.shrink();
                    },
                  ),
                ),
              ),
            );
            final book = isPdf
                ? PdfBook(title: 'בראשית', path: '/books/genesis.pdf')
                : TextBook(title: 'בראשית', categoryId: 1);
            final searchOptions = {
              'ויצא_0': {'prefix': true},
            };
            final alternativeWords = {
              0: ['ויצאו'],
            };
            final spacingValues = {'0-1': '1'};
            final tab = await openSearchResultInReader(
              context,
              resolvedBook: book,
              title: 'בראשית',
              reference: 'ויצא',
              segment: 29,
              isPdf: isPdf,
              filePath: '/books/genesis',
              searchText: 'ויצא',
              searchOptions: searchOptions,
              alternativeWords: alternativeWords,
              spacingValues: spacingValues,
              inBook: const InBookSearchParameters(
                searchMode: SearchMode.exact,
                distance: 0,
              ),
              inBackground: background,
            );
            addTearDown(tab!.dispose);
            final request = verify(() => bloc.add(captureAny()))
                .captured
                .single;
            if (enabled) {
              expect(request, isA<AddTab>());
              final add = request as AddTab;
              expect(add.tab, same(tab));
              expect(add.inBackground, background);
              expect(add.insertAdjacent, isTrue);
            } else {
              expect(request, isA<OpenOrFocusTab>());
              final reuse = request as OpenOrFocusTab;
              expect(reuse.tab, same(tab));
              expect(reuse.inBackground, background);
              expect(reuse.targetTitle, 'ויצא');
            }
            searchOptions['ויצא_0']!.clear();
            alternativeWords[0]!.clear();
            spacingValues.clear();
            if (tab is PdfBookTab) {
              expect(tab.searchOptions, {
                'ויצא_0': {'prefix': true},
              });
              expect(tab.alternativeWords, {
                0: ['ויצאו'],
              });
              expect(tab.spacingValues, {'0-1': '1'});
              expect(tab.book, same(book));
              expect(tab.pageNumber, 30);
              expect(tab.searchController.text, 'ויצא');
            } else {
              expect(tab, isA<TextBookTab>());
              final text = tab as TextBookTab;
              expect(text.book, same(book));
              expect(text.index, 29);
              expect(text.searchText, 'ויצא');
              expect(text.searchOptions, {
                'ויצא_0': {'prefix': true},
              });
              expect(text.alternativeWords, {
                0: ['ויצאו'],
              });
              expect(text.spacingValues, {'0-1': '1'});
            }
            await tester.pumpWidget(const SizedBox.shrink());
          },
        );
      }
    }
  }
}
