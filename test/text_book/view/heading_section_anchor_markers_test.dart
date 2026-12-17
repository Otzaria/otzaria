import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_settings_manager.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';

import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_personal_notes_bloc.dart';
import '../../test_helpers/stub_settings_bloc.dart';

const _bookTitle = 'שולחן ערוך, אורח חיים';
const _chosen = 'משנה ברורה';
const _other = 'מגן אברהם';
const _content = ['<h2>סימן א</h2>', 'יתגבר כארי לעמוד בבוקר'];

/// בחירת כותרת (#2892) וכרטיסיית המפרשים טוענות את קישורי כל המפרשים.
/// אותיות המפרשים בגוף הספר נשארות של המפרשים המוצגים בלבד (issue #6994).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  final triggers = <String, TextBookEvent>{
    'בחירת כותרת': const SelectHeadingSection(0),
    'כרטיסיית מפרשים': const LoadAllLinksForIndices([1]),
  };
  for (final MapEntry(key: name, value: trigger) in triggers.entries) {
    for (final pageShape in [false, true]) {
      testWidgets('$name אינה מוסיפה אותיות למפרש שלא נבחר '
          '(צורת הדף=$pageShape)', (tester) async {
        final state = await tester.runAsync(
          () => _stateAfterFullLoad(trigger, pageShape: pageShape),
        );
        expect(
          state!.links.map((link) => link.path2),
          containsAll([_chosen, _other]),
          reason: 'הקטע נטען במלואו, כמו בבחירת כותרת',
        );

        final viewBloc = _ViewBloc(state);
        final personalNotesBloc = StubPersonalNotesBloc(
          const PersonalNotesState.initial(),
        );
        final settingsBloc = StubSettingsBloc(SettingsState.initial());
        final tab = TextBookTab(book: state.book, index: 0);
        addTearDown(viewBloc.close);
        addTearDown(personalNotesBloc.close);
        addTearDown(settingsBloc.close);
        addTearDown(tab.dispose);
        addTearDown(LinkPreviewOverlay.dismiss);

        await tester.pumpWidget(
          MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: viewBloc),
              BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: pageShape
                    ? SimpleTextViewer(
                        content: _content,
                        fontSize: 18,
                        openBookCallback: (_) {},
                        isMainText: true,
                      )
                    : CombinedView(
                        data: _content,
                        openBookCallback: (_) {},
                        openLeftPaneTab: (_, {searchText}) {},
                        textSize: 18,
                        showCommentaryAsExpansionTiles: false,
                        tab: tab,
                      ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final line = tester
            .widgetList<SmartTextWidget>(find.byType(SmartTextWidget))
            .firstWhere((widget) => widget.text.contains('יתגבר'));
        expect(
          'otzaria://anchor?ref=1_'.allMatches(line.text).length,
          1,
          reason: 'רק אות של $_chosen; $_other לא נבחר',
        );
      });
    }
  }

  test('טעינה מלאה שומרת על מפרשי שולחן העבודה בצורת הדף', () async {
    const workspaceId = 'heading-markers-workspace';
    await PageShapeSettingsManager.saveConfiguration(_bookTitle, {
      'left': _other,
    });
    await PageShapeSettingsManager.saveConfiguration(_bookTitle, {
      'left': _chosen,
    }, saveToWorkspaceId: workspaceId);
    addTearDown(() async {
      await PageShapeSettingsManager.resetWorkspaceDisplaySettings(workspaceId);
      await PageShapeSettingsManager.saveConfiguration(_bookTitle, {});
    });

    final bloc = _createBloc(
      _Repository(),
      pageShape: true,
      activeCommentators: const [],
    );
    addTearDown(bloc.close);
    bloc.add(
      const RefreshLinksForCurrentWindow(
        reason: 'workspace configuration',
        workspaceId: workspaceId,
      ),
    );
    await _waitFor(() => (bloc.state as TextBookLoaded).links.isNotEmpty);
    bloc.add(const LoadAllLinksForIndices([1]));
    await _waitFor(() => (bloc.state as TextBookLoaded).links.length == 2);
    expect(
      (bloc.state as TextBookLoaded).bodyAnchorLinksAt(1).map((l) => l.path2),
      [_chosen],
    );
  });

  test('טעינה מלאה שומרת שינוי בחירה בזמן שהקישורים נטענים', () async {
    final fullLoadStarted = Completer<void>();
    final releaseFullLoad = Completer<void>();
    final bloc = _createBloc(
      _Repository(
        beforeFullLoad: () {
          fullLoadStarted.complete();
          return releaseFullLoad.future;
        },
      ),
      pageShape: false,
    );
    addTearDown(bloc.close);
    bloc.add(const RefreshLinksForCurrentWindow(reason: 'test'));
    await _waitFor(() => (bloc.state as TextBookLoaded).links.isNotEmpty);
    bloc.add(const LoadAllLinksForIndices([1]));
    await fullLoadStarted.future;
    bloc.add(const UpdateCommentators([_other], isRestore: true));
    await _waitFor(
      () => (bloc.state as TextBookLoaded).activeCommentators.contains(_other),
    );
    releaseFullLoad.complete();
    await _waitFor(() => (bloc.state as TextBookLoaded).links.length == 2);
    expect(
      (bloc.state as TextBookLoaded).bodyAnchorLinksAt(1).map((l) => l.path2),
      [_other],
    );
  });

  test('הוספת מפרש בזמן בחירת כותרת מציגה מיד גם את אותיותיו', () async {
    final bloc = await _blocAfterFullLoad(
      const SelectHeadingSection(0),
      pageShape: false,
    );
    addTearDown(bloc.close);
    expect((bloc.state as TextBookLoaded).bodyAnchorLinksAt(1), hasLength(1));

    bloc.add(const UpdateCommentators([_chosen, _other], isRestore: true));
    await _waitFor(
      () =>
          (bloc.state as TextBookLoaded).shownCommentators?.contains(_other) ??
          false,
    );
    expect((bloc.state as TextBookLoaded).bodyAnchorLinksAt(1), hasLength(2));
  });
}

/// מצב אמיתי של ה-bloc: טעינה רגילה למפרש הנבחר, ואז טעינת כל המפרשים.
Future<TextBookLoaded> _stateAfterFullLoad(
  TextBookEvent trigger, {
  required bool pageShape,
}) async {
  final bloc = await _blocAfterFullLoad(trigger, pageShape: pageShape);
  final state = bloc.state as TextBookLoaded;
  await bloc.close();
  return state;
}

Future<TextBookBloc> _blocAfterFullLoad(
  TextBookEvent trigger, {
  required bool pageShape,
}) async {
  final bloc = _createBloc(_Repository(), pageShape: pageShape);
  bloc.add(const RefreshLinksForCurrentWindow(reason: 'test'));
  await _waitFor(() => (bloc.state as TextBookLoaded).links.isNotEmpty);
  bloc.add(trigger);
  await _waitFor(
    () => (bloc.state as TextBookLoaded).links.any((l) => l.path2 == _other),
  );
  return bloc;
}

TextBookBloc _createBloc(
  _Repository repository, {
  required bool pageShape,
  List<String> activeCommentators = const [_chosen],
}) {
  final book = TextBook(title: _bookTitle);
  final bloc = TextBookBloc(
    repository: repository,
    initialState: TextBookInitial.named(book, 0, false, const []),
  );
  bloc.emit(
    TextBookLoaded(
      book: book,
      showLeftPane: false,
      content: _content,
      fontSize: 18,
      showSplitView: false,
      showPageShapeView: pageShape,
      activeCommentators: activeCommentators,
      hasExplicitCommentators: true,
      commentatorGroups: const [],
      availableCommentators: const [_chosen, _other],
      commentatorsLoaded: true,
      links: const [],
      visibleLinks: const [],
      linksByLine: const {},
      tableOfContents: [TocEntry(text: 'סימן א', index: 0, level: 2)],
      removeNikud: false,
      visibleIndices: const [0, 1],
      selectedIndex: null,
      searchText: '',
    ),
  );
  return bloc;
}

Future<void> _waitFor(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) fail('האירוע לא הסתיים');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

class _Repository implements TextBookRepository {
  final Future<void> Function()? beforeFullLoad;

  _Repository({this.beforeFullLoad});

  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async {
    if (targetBookTitles == null) await beforeFullLoad?.call();
    return [
      for (final (title, at) in [(_chosen, 0), (_other, 6)])
        if (targetBookTitles == null || targetBookTitles.contains(title))
          Link(
            heRef: '$title, א',
            index1: 2,
            path2: title,
            index2: 1,
            connectionType: LinkTypes.commentary,
            anchorStart: at,
            anchorLabel: 'א',
          ),
    ];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// מציג מצב קבוע; אירועי התצוגה נבלעים.
class _ViewBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _ViewBloc(super.initialState) {
    on<TextBookEvent>((event, emit) {});
  }

  @override
  final TextBookRepository repository = _Repository();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
