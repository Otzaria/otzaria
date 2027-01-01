// שמירת הגדרה שאף ספר לא מציג אינה בונה מחדש את שורות הטקסט של צורת הדף;
// הגופן, שהשורות מציגות, עדיין בונה אותן.
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/repository/book_protection_repository.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';

import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/no_links_text_book_repository.dart';
import '../../../test_helpers/reader_settings_rebuilds.dart';
import '../../../test_helpers/stub_personal_notes_bloc.dart';

class _TextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _TextBookBloc(super.initialState) {
    on<TextBookEvent>((event, emit) {});
  }

  @override
  final TextBookRepository repository = NoLinksTextBookRepository();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  setUp(() {
    BookProtectionRepository.instance.debugRepositoryFor = (_) async => null;
  });

  tearDown(BookProtectionRepository.instance.debugReset);

  testWidgets('שמירת הגדרה שאף ספר לא מציג אינה בונה מחדש את שורות צורת הדף', (
    tester,
  ) async {
    final lines = [for (var i = 0; i < 20; i++) 'שורה $i של טקסט'];
    final bloc = _TextBookBloc(_loadedState(lines));
    final notes = StubPersonalNotesBloc(const PersonalNotesState.initial());
    final settings = EmittingSettingsBloc();
    addTearDown(bloc.close);
    addTearDown(notes.close);
    addTearDown(settings.close);
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: bloc),
            BlocProvider<PersonalNotesBloc>.value(value: notes),
            BlocProvider<SettingsBloc>.value(value: settings),
          ],
          child: Scaffold(
            body: SimpleTextViewer(
              content: lines,
              fontSize: 18,
              openBookCallback: (_) {},
              isMainText: true,
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    expect(find.textContaining('שורה 0', findRichText: true), findsWidgets);

    final rebuilds = countRebuildsUnder('SimpleTextViewer');
    await saveSettingsNoReaderShows(tester, settings);
    expect(rebuilds(), 0);

    final grown = await saveSetting(
      tester,
      settings,
      rebuilds,
      (s) => s.copyWith(fontFamily: 'QaFont'),
    );
    expect(grown, greaterThan(0));
  });
}

TextBookLoaded _loadedState(List<String> content) => TextBookLoaded(
  book: TextBook(title: 'ספר בדיקה'),
  showLeftPane: false,
  content: content,
  fontSize: 18,
  showSplitView: false,
  showPageShapeView: true,
  activeCommentators: const [],
  commentatorGroups: const [],
  availableCommentators: const [],
  links: const [],
  visibleLinks: const [],
  linksByLine: const {},
  tableOfContents: const [],
  removeNikud: false,
  visibleIndices: const [0],
  selectedIndex: 0,
  searchText: '',
);
