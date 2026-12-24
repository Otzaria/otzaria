import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/divine_names/models/divine_name_spans.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/text_book/view/reader_line/reader_line_render.dart';
import 'package:otzaria/widgets/misc/app_context_menu.dart';
import 'package:otzaria/widgets/smart_text/smart_text.dart';

import '../../../test_helpers/context_menu_description.dart';
import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/stub_personal_notes_bloc.dart';
import '../../../test_helpers/stub_settings_bloc.dart';
import '../../../test_helpers/stub_text_book_bloc.dart';

/// אחרי שהספר כבר מוצג מגיעים עוד מצבים מאוחרים (מפרשים, קישורים, שמות
/// הקודש). שורה נבנית מחדש רק כשמשהו שהיא מציגה השתנה (btn-reader2, #1692).
final List<String> _lines = [
  for (var i = 0; i < 100; i++) i == 2 ? 'יהוה בשורה 2' : 'שורה $i בספר הבדיקה',
];

const _rashi = 'רש"י על בראשית';

Link _anchor(int line) => Link(
  heRef: '',
  index1: line + 1,
  path2: '$_rashi.txt',
  index2: 1,
  connectionType: 'commentary',
  anchorStart: 0,
  anchorEnd: 4,
);

DivineNameSpans _divineNameOn(int line) =>
    (DivineNameSpansBuilder()..add(line, 0, 4, DivineNameKind.hvyh)).build();

/// המצב שהקורא מציג ראשון, לפני שהמפרשים והקישורים נטענו.
TextBookLoaded _opened() => TextBookLoaded(
  book: TextBook(title: 'ספר מאוחר'),
  showLeftPane: false,
  content: _lines,
  fontSize: 18,
  showSplitView: true,
  activeCommentators: const [],
  commentatorGroups: const [],
  availableCommentators: const [],
  links: const [],
  linksByLine: const {},
  tableOfContents: const [],
  visibleIndices: const [0],
  searchText: '',
  linksLoading: true,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  Future<EmittingStubTextBookBloc> mount(
    WidgetTester tester,
    TextBookLoaded initial, {
    bool expansionTiles = false,
  }) async {
    final bloc = _Bloc(initial);
    final notes = StubPersonalNotesBloc(const PersonalNotesState.initial());
    final settings = StubSettingsBloc(SettingsState.initial());
    final tab = TextBookTab(book: initial.book, index: 0);
    addTearDown(bloc.close);
    addTearDown(notes.close);
    addTearDown(settings.close);
    addTearDown(tab.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: bloc),
            BlocProvider<PersonalNotesBloc>.value(value: notes),
            BlocProvider<SettingsBloc>.value(value: settings),
          ],
          child: Scaffold(
            body: CombinedView(
              data: initial.content,
              openBookCallback: (_) {},
              openLeftPaneTab: (_, {searchText}) {},
              textSize: 18,
              showCommentaryAsExpansionTiles: expansionTiles,
              onOpenCommentatorsPane: () {},
              onOpenCommentatorsPaneWithFilter: () {},
              onOpenLinksPane: () {},
              tab: tab,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return bloc;
  }

  /// מספר השורות שנבנו מחדש, לפי מספר השורה, בזמן ה-emit של [state].
  Future<List<int>> rebuiltBy(
    WidgetTester tester,
    EmittingStubTextBookBloc bloc,
    TextBookLoaded state,
  ) async {
    final lines = <int>[];
    final previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is! SmartTextWidget) return;
      final block = element.findAncestorWidgetOfExactType<ReaderLineBlock>();
      lines.add(block?.lineIndex ?? -1);
    };
    try {
      bloc.emitState(state);
      await tester.pump();
      await tester.pump();
    } finally {
      debugOnRebuildDirtyWidget = previous;
    }
    return lines;
  }

  String html(WidgetTester tester, int line) => tester
      .widget<SmartTextWidget>(
        find.descendant(
          of: find.byWidgetPredicate(
            (w) => w is ReaderLineBlock && w.lineIndex == line,
          ),
          matching: find.byType(SmartTextWidget),
        ),
      )
      .text;

  List<String> menu(WidgetTester tester) {
    final region = find.byType(AppContextMenuRegion).first;
    return describeContextMenu(
      tester
          .widget<AppContextMenuRegion>(region)
          .menuBuilder(tester.element(region), tester.getCenter(region)),
    );
  }

  testWidgets('פתיחת ספר: המצבים המאוחרים בונים רק שורות שהשתנו', (
    tester,
  ) async {
    var state = _opened();
    final bloc = await mount(tester, state);
    // כל השורות שבעץ, גם אלה שבשולי הגלילה.
    final all = (await rebuiltBy(
      tester,
      bloc,
      state.copyWith(highlightedLine: 50),
    )).length;
    expect(all, greaterThan(10));
    state = _opened();
    await rebuiltBy(tester, bloc, state);

    final perPass = <String, List<int>>{};
    Future<void> pass(String name, TextBookLoaded next) async {
      state = next;
      perPass[name] = await rebuiltBy(tester, bloc, next);
    }

    // סדר ה-emits של הבלוק בפתיחת ספר אמיתי (נמדד ב-btn-reader).
    await pass('divineNames', state.copyWith(divineNames: _divineNameOn(2)));
    for (var i = 1; i <= 3; i++) {
      await pass(
        'contentVersion $i',
        state.copyWith(contentVersion: state.contentVersion + 1),
      );
    }
    await pass('shownCommentators 1', state.copyWith(shownCommentators: {}));
    await pass(
      'shownCommentators 2',
      state.copyWith(shownCommentators: {_rashi}),
    );
    await pass(
      'book',
      state.copyWith(book: state.book.copyWith(heCategories: 'תנ"ך')),
    );
    final link = _anchor(4);
    await pass(
      'links',
      state.copyWith(
        links: [link],
        linksByLine: {
          5: [link],
        },
        linksLoading: false,
      ),
    );
    await pass(
      'commentators loaded',
      state.copyWith(
        commentatorGroups: const [
          CommentatorGroup(title: 'ראשונים', commentators: [_rashi]),
        ],
        availableCommentators: const [_rashi],
        commentatorsLoaded: true,
        commentatorsLoadSucceeded: true,
        rareCommentators: const {},
      ),
    );
    await pass(
      'activeCommentators',
      state.copyWith(activeCommentators: const [_rashi]),
    );
    await pass('linksLoading', state.copyWith(linksLoading: true));

    final total = perPass.values.fold(0, (sum, lines) => sum + lines.length);
    // ignore: avoid_print
    print(
      'all=$all total=$total '
      '${perPass.map((k, v) => MapEntry(k, v.length))}',
    );

    // שם הקודש בשורה 2 בלבד.
    expect(perPass['divineNames'], [2]);
    // הקישורים נטענו לפני כן ריקים: אף שורה אינה מציגה עוגן.
    expect(perPass['shownCommentators 1'], isEmpty);
    expect(perPass['shownCommentators 2'], isEmpty);
    // נקראים רק בפתיחת תפריט, וגם אין שורה נבחרת.
    expect(perPass['commentators loaded'], isEmpty);
    expect(perPass['activeCommentators'], isEmpty);
    expect(perPass['linksLoading'], isEmpty);
    // תוכן, ספר וקישורים: כל השורות, כמו קודם.
    expect(perPass['links'], hasLength(all));
    expect(total, lessThanOrEqualTo(5 * all + 1));
    expect(html(tester, 2), isNot(_lines[2]));

    // אותן שורות כמו בקורא שנפתח ישר במצב הסופי.
    Map<int, String> shown() => {
      for (final element in find.byType(SmartTextWidget).evaluate())
        element.findAncestorWidgetOfExactType<ReaderLineBlock>()!.lineIndex:
            (element.widget as SmartTextWidget).text,
    };
    final afterPasses = shown();
    await tester.pumpWidget(const SizedBox.shrink());
    await mount(tester, state);
    expect(shown(), afterPasses);
  });

  testWidgets('שינוי המפרשים המוצגים בונה רק את השורה עם העוגן', (
    tester,
  ) async {
    final link = _anchor(4);
    final initial = _opened().copyWith(
      links: [link],
      linksByLine: {
        5: [link],
      },
      shownCommentators: const {},
    );
    final bloc = await mount(tester, initial);
    final before = html(tester, 4);

    final shown = await rebuiltBy(
      tester,
      bloc,
      initial.copyWith(shownCommentators: {_rashi}),
    );
    expect(shown, [4]);
    expect(html(tester, 4), isNot(before));

    final hidden = await rebuiltBy(tester, bloc, initial);
    expect(hidden, [4]);
    expect(html(tester, 4), before);
  });

  testWidgets('שם קודש שנוסף מוצג בשורה שלו בלבד', (tester) async {
    final initial = _opened();
    final bloc = await mount(tester, initial);
    final before = html(tester, 2);

    final rebuilt = await rebuiltBy(
      tester,
      bloc,
      initial.copyWith(divineNames: _divineNameOn(2)),
    );
    expect(rebuilt, [2]);
    expect(html(tester, 2), isNot(before));
    expect(html(tester, 2), contains('בשורה 2'));
  });

  testWidgets('תפריט שנפתח אחרי טעינת המפרשים רואה אותם', (tester) async {
    final initial = _opened();
    final bloc = await mount(tester, initial);
    expect(menu(tester), contains('מפרשים על פסקה זו (disabled)'));

    final loaded = await rebuiltBy(
      tester,
      bloc,
      initial.copyWith(
        commentatorGroups: const [
          CommentatorGroup(title: 'ראשונים', commentators: [_rashi]),
        ],
        availableCommentators: const [_rashi],
        commentatorsLoaded: true,
        commentatorsLoadSucceeded: true,
      ),
    );
    expect(loaded, isEmpty);
    expect(menu(tester), contains('מפרשים על פסקה זו'));
    expect(menu(tester), isNot(contains('מפרשים על פסקה זו (disabled)')));
  });

  testWidgets('בחירת מפרש בונה מחדש את השורה הנבחרת בלבד, עם הכרטיס', (
    tester,
  ) async {
    final link = Link(
      heRef: '',
      index1: 4,
      path2: '$_rashi.txt',
      index2: 1,
      connectionType: 'commentary',
    );
    final initial = _opened().copyWith(
      links: [link],
      linksByLine: {
        4: [link],
      },
      availableCommentators: const [_rashi],
      selectedIndex: 3,
      selectedIndices: {3},
    );
    final bloc = await mount(tester, initial, expansionTiles: true);
    final card = find.byWidgetPredicate(
      (w) => w.runtimeType.toString() == '_CommentaryCard',
    );
    expect(card, findsNothing);

    final rebuilt = await rebuiltBy(
      tester,
      bloc,
      initial.copyWith(activeCommentators: const [_rashi]),
    );
    expect(rebuilt, [3]);
    expect(card, findsOneWidget);
  });

  // btn-reader3: בגלילה הכותרת הנוכחית (פרק/דף) מתעדכנת בכל מעבר כותרת.
  // אף שורה אינה מציגה אותה; מי שקורא אותה (תפריט, תוספים) קורא מה-bloc.
  testWidgets('גלילה: עדכון הכותרת הנוכחית אינו בונה מחדש שורות', (
    tester,
  ) async {
    final initial = _opened().copyWith(currentTitle: 'פרק א');
    final bloc = await mount(tester, initial);
    final before = [for (var line = 0; line < 3; line++) html(tester, line)];

    final rebuilt = await rebuiltBy(
      tester,
      bloc,
      initial.copyWith(currentTitle: 'פרק ב', visibleIndices: const [1]),
    );
    expect(rebuilt, isEmpty);
    expect([for (var line = 0; line < 3; line++) html(tester, line)], before);

    // שינוי שהשורה כן מציגה עדיין מגיע אליה.
    final marked = await rebuiltBy(
      tester,
      bloc,
      initial.copyWith(currentTitle: 'פרק ג', divineNames: _divineNameOn(2)),
    );
    expect(marked, [2]);
  });
}

class _Bloc extends EmittingStubTextBookBloc {
  _Bloc(super.initialState);

  @override
  TextBookRepository get repository => _NoLinksRepository();
}

class _NoLinksRepository implements TextBookRepository {
  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
