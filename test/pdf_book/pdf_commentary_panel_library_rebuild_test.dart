import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/pdf_book/view/pdf_commentary_panel.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_event.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as text_utils;

import '../helpers/memory_settings_cache.dart';
import '../test_helpers/stub_settings_bloc.dart';

class _FakePersonalNotesBloc
    extends Bloc<PersonalNotesEvent, PersonalNotesState>
    implements PersonalNotesBloc {
  _FakePersonalNotesBloc()
    : super(
        const PersonalNotesState(
          isLoading: false,
          bookId: '',
          locatedNotes: [],
          missingNotes: [],
          errorMessage: null,
          filteredLocatedNotes: [],
          filteredMissingNotes: [],
        ),
      ) {
    on<PersonalNotesEvent>((_, _) {});
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeLibraryBloc extends Bloc<LibraryEvent, LibraryState>
    implements LibraryBloc {
  _FakeLibraryBloc(super.initialState);

  void push(LibraryState next) => emit(next);

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  setUpAll(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    await text_utils.splitByEra(const []);
  });

  testWidgets('typing in the library filter does not rebuild the PDF '
      'commentary panel; a new catalog still does', (tester) async {
    final library = Library(categories: []);
    final libraryBloc = _FakeLibraryBloc(LibraryState(library: library));
    final tab = PdfBookTab(
      book: PdfBook(title: 'מכות', path: '/books/מכות.pdf'),
      pageNumber: 1,
    );
    addTearDown(() async {
      debugOnRebuildDirtyWidget = null;
      tab.dispose();
      await libraryBloc.close();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: StubSettingsBloc()),
            BlocProvider<PersonalNotesBloc>.value(
              value: _FakePersonalNotesBloc(),
            ),
            BlocProvider<LibraryBloc>.value(value: libraryBloc),
          ],
          child: Scaffold(
            body: PdfCommentaryPanel(
              tab: tab,
              linksCount: 0,
              linksLoading: false,
              openBookCallback: (_) {},
              fontSize: 16,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    var panelBuilds = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is PdfCommentaryPanel) panelBuilds++;
    };

    // כל אות בשדה החיפוש של הספרייה, ואז החיפוש עצמו ותוצאותיו.
    for (final query in ['מש', 'משנ', 'משנה']) {
      libraryBloc.push(libraryBloc.state.copyWith(searchQuery: query));
      await tester.pump();
    }
    libraryBloc.push(libraryBloc.state.copyWith(isSearching: true));
    await tester.pump();
    libraryBloc.push(
      libraryBloc.state.copyWith(searchResults: const [], isSearching: false),
    );
    await tester.pump();
    expect(panelBuilds, 0);

    libraryBloc.push(
      libraryBloc.state.copyWith(library: Library(categories: [])),
    );
    await tester.pump();
    expect(panelBuilds, 1);
  });
}
