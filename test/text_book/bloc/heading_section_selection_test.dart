import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/services/commentary_service.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/link_processing.dart';

import '../../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    CommentaryService.clearEraCache();
    CommentaryService.seedEraCache({
      for (final title in ['מראה מקום א', 'מראה מקום ב', 'מראה מקום ג'])
        title: CommentaryEra.other,
      for (var i = 0; i < 1000; i++) 'מראה מקום $i': CommentaryEra.other,
    });
  });
  tearDown(CommentaryService.clearEraCache);

  test('כותרת ללא קישור טוענת גם את המפרש האחרון מעבר לחלון ול־3000', () async {
    final repository = _Repository();
    final bloc = _bloc(repository);
    addTearDown(bloc.close);
    bloc.add(const SelectHeadingSection(0));
    await _waitFor(() => _loaded(bloc).links.isNotEmpty);

    final state = _loaded(bloc);
    expect(state.selectedIndex, 0);
    expect(state.selectedIndices, {for (var i = 0; i <= 4002; i++) i});
    expect(repository.calls.single.targets, isNull);
    expect(repository.calls.single.start, 0);
    expect(repository.calls.single.end, greaterThanOrEqualTo(4002));
    expect(state.visibleLinks.map((link) => link.index1), [2, 4003]);
    expect(
      state.visibleLinks.every(
        (link) => link.connectionType == LinkTypes.reference,
      ),
      isTrue,
    );
    final commentaries = await _selectedCommentaryLinks(state);
    expect(commentaries.map((link) => link.index1), [2, 4003]);
    expect(
      commentaries.every((link) => link.connectionType == LinkTypes.commentary),
      isTrue,
    );
    expect(state.linksByLine[1], isNull);
    final lastCommentary = state.linksByLine[4003]!.singleWhere(
      (link) => link.connectionType == LinkTypes.commentary,
    );
    expect(lastCommentary.index2, 19);
    expect(lastCommentary.path2, 'מפרש אחרון');
  });

  test('רענון אחרי שינוי מפרשים אינו מוחק קישורים מקצה הקטע', () async {
    final repository = _Repository();
    final bloc = _bloc(repository, pageShape: false);
    addTearDown(bloc.close);
    bloc.add(const SelectHeadingSection(0));
    await _waitFor(() => _loaded(bloc).links.isNotEmpty);

    bloc.add(const UpdateCommentators(['מפרש ראשון'], isUserAction: false));
    await _waitFor(() => _loaded(bloc).activeCommentators.isNotEmpty);
    bloc.add(const RefreshLinksForCurrentWindow(reason: 'heading-test'));
    await _waitFor(
      () => repository.calls.length >= 2 && !_loaded(bloc).linksLoading,
    );

    expect(repository.calls.every((call) => call.targets == null), isTrue);
    expect(
      _loaded(bloc).visibleLinks.map((link) => link.index1),
      containsAll([2, 4003]),
    );
    expect(_loaded(bloc).selectedIndices, hasLength(4003));
    final commentaries = await _selectedCommentaryLinks(_loaded(bloc));
    expect(commentaries.map((link) => link.index1), [2, 4003]);
    final activeOnly = await _selectedCommentaryLinks(
      _loaded(bloc),
      commentators: _loaded(bloc).activeCommentators,
    );
    expect(activeOnly.map((link) => link.index1), [2]);
  });

  for (final pageShape in [true, false]) {
    test(
      'חלון גלוי רחוק מהכותרת שומר את הבחירה עד מעבר לסוף הקטע (צורת הדף: $pageShape)',
      () async {
        final bloc = _bloc(_Repository(), pageShape: pageShape);
        addTearDown(bloc.close);
        bloc.add(const SelectHeadingSection(0));
        await _waitFor(() => _loaded(bloc).links.isNotEmpty);
        final sectionLinks = _loaded(bloc).visibleLinks;
        expect(_loaded(bloc).selectedHeadingSectionEnd, 4002);

        for (final visible in [
          const [20, 21, 22],
          const [4002, 4003, 4004],
        ]) {
          await _updateVisible(bloc, visible);
          expect(_loaded(bloc).selectedIndex, 0);
          expect(_loaded(bloc).selectedIndices, hasLength(4003));
          expect(_loaded(bloc).visibleLinks, same(sectionLinks));
        }

        await _updateVisible(bloc, const [4003, 4004]);
        expect(_loaded(bloc).selectedIndex, 0);
        await _updateVisible(bloc, const [4006, 4007]);
        expect(_loaded(bloc).selectedIndex, isNull);
        expect(_loaded(bloc).selectedIndices, isEmpty);
        expect(_loaded(bloc).selectedHeadingSectionEnd, isNull);
      },
    );
  }

  test('בחירת הקטע האחרון נשמרת כשרק השורה האחרונה בספר גלויה', () async {
    final bloc = _bloc(_Repository());
    addTearDown(bloc.close);
    bloc.add(const SelectHeadingSection(4003));
    await _waitFor(() => _loaded(bloc).selectedIndex == 4003);

    await _updateVisible(bloc, const [4008]);
    expect(_loaded(bloc).selectedHeadingSectionEnd, 4008);
    expect(_loaded(bloc).selectedIndex, 4003);
  });

  test('קישור שהגיע ברקע נשאר גלוי בגלילה בתוך הקטע הנבחר', () async {
    final bloc = _bloc(_Repository(), pageShape: false);
    addTearDown(bloc.close);
    bloc.add(const SelectHeadingSection(0));
    await _waitFor(() => _loaded(bloc).links.isNotEmpty);
    await _updateVisible(bloc, const [20, 21, 22]);

    final link = Link(
      heRef: 'קישור שהגיע ברקע',
      index1: 101,
      path2: 'מראה מקום ג',
      index2: 1,
      connectionType: LinkTypes.reference,
    );
    bloc.add(UpdateLinks([link]));
    await _waitFor(() => _loaded(bloc).visibleLinks.contains(link));
    await _updateVisible(bloc, const [30, 31, 32]);

    expect(_loaded(bloc).selectedIndex, 0);
    expect(_loaded(bloc).visibleLinks, contains(link));
  });

  test('בחירה רגילה אחרי הכותרת מחזירה בחירה של פסקה אחת', () async {
    final bloc = _bloc(_Repository());
    addTearDown(bloc.close);
    bloc.add(const SelectHeadingSection(0));
    await _waitFor(() => _loaded(bloc).links.isNotEmpty);

    bloc.add(const UpdateSelectedIndex(1));
    await _waitFor(() => _loaded(bloc).selectedIndices.length == 1);

    expect(_loaded(bloc).selectedIndices, {1});
    expect(_loaded(bloc).selectedHeadingSectionEnd, isNull);
    expect(_loaded(bloc).visibleLinks.map((link) => link.index1), [2]);
    await _updateVisible(bloc, const [20, 21, 22]);
    expect(_loaded(bloc).selectedIndex, isNull);
  });

  test('השלמת שאילתת כותרת מאוחרת אינה משחזרת בחירה שהוחלפה', () async {
    final repository = _Repository()..gate = Completer<void>();
    final bloc = _bloc(repository);
    addTearDown(bloc.close);
    bloc.add(const SelectHeadingSection(0));
    await _waitFor(() => repository.calls.isNotEmpty);

    bloc.add(const UpdateSelectedIndex(1));
    await _waitFor(() => _loaded(bloc).selectedIndices.length == 1);
    repository.gate!.complete();
    await _waitFor(() => _loaded(bloc).links.isNotEmpty);

    expect(_loaded(bloc).selectedIndices, {1});
    expect(_loaded(bloc).visibleLinks.map((link) => link.index1), [2]);
  });

  test('ביטול בחירה בזמן שאילתת הכותרת נשמר בהשלמתה', () async {
    final repository = _Repository()..gate = Completer<void>();
    final bloc = _bloc(repository);
    addTearDown(bloc.close);
    bloc.add(const SelectHeadingSection(0));
    await _waitFor(() => repository.calls.isNotEmpty);

    bloc.add(const UpdateSelectedIndex(null));
    await _waitFor(() => _loaded(bloc).selectedIndices.isEmpty);
    repository.gate!.complete();
    await _waitFor(() => _loaded(bloc).links.isNotEmpty);

    expect(_loaded(bloc).selectedIndex, isNull);
    expect(_loaded(bloc).selectedIndices, isEmpty);
    expect(_loaded(bloc).visibleLinks, isEmpty);
  });

  test('אירוע כותרת אינו מנחש טווח עבור פסקה רגילה', () async {
    final repository = _Repository();
    final bloc = _bloc(repository);
    addTearDown(bloc.close);
    bloc.add(const SelectHeadingSection(1));
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    expect(_loaded(bloc).selectedIndices, isEmpty);
    expect(repository.calls, isEmpty);
  });

  test('בחירת כותרת מבטלת בחירה ממתינה מקישור קודם', () async {
    final bloc = _bloc(_Repository(), pendingLink: 4004);
    addTearDown(bloc.close);
    expect(bloc.pendingLinkSelectionForTesting, 4004);

    bloc.add(const SelectHeadingSection(0));
    await _waitFor(() => _loaded(bloc).selectedIndex == 0);

    expect(bloc.pendingLinkSelectionForTesting, isNull);
  });

  test(
    'החלפת בחירה במהלך עיבוד טווח מלא מחשבת את הקישורים הגלויים מחדש',
    () async {
      final bloc = _bloc(_Repository());
      addTearDown(bloc.close);
      bloc.add(const SelectHeadingSection(0));
      await _waitFor(() => _loaded(bloc).links.isNotEmpty);
      final incoming = List.generate(
        1000,
        (i) => Link(
          heRef: 'קישור $i',
          index1: i.isEven ? 2 : 4003,
          path2: 'מראה מקום $i',
          index2: 1,
          connectionType: LinkTypes.reference,
        ),
      );
      final finished = bloc.stream.firstWhere(
        (state) =>
            state is TextBookLoaded &&
            state.links.any((link) => link.path2 == incoming.last.path2),
      );
      bloc.add(UpdateLinks(incoming));
      await Future<void>.delayed(Duration.zero);

      final changed = bloc.stream.firstWhere(
        (state) =>
            state is TextBookLoaded &&
            state.selectedIndices.length == 1 &&
            state.selectedIndex == 1,
      );
      bloc.add(const UpdateSelectedIndex(1));
      final during = await changed.timeout(const Duration(seconds: 10));
      expect(
        (during as TextBookLoaded).links.any(
          (link) => link.path2 == incoming.last.path2,
        ),
        isFalse,
        reason: 'הבחירה חייבת להשתנות בזמן עיבוד הטווח, לפני ה־emit האחרון',
      );
      final result =
          await finished.timeout(const Duration(seconds: 10)) as TextBookLoaded;
      expect(result.selectedIndices, {1});
      expect(result.visibleLinks, isNotEmpty);
      expect(result.visibleLinks.every((link) => link.index1 == 2), isTrue);
    },
  );
}

TextBookLoaded _loaded(TextBookBloc bloc) => bloc.state as TextBookLoaded;

Future<void> _updateVisible(TextBookBloc bloc, List<int> visible) async {
  bloc.add(UpdateVisibleIndecies(visible));
  await _waitFor(() => _loaded(bloc).visibleIndices.first == visible.first);
}

Future<List<Link>> _selectedCommentaryLinks(
  TextBookLoaded state, {
  List<String> commentators = const ['מפרש ראשון', 'מפרש אחרון'],
}) => getCommentaryLinksForLines(
  indexes: state.selectedIndices.toList(),
  links: state.links,
  linksByLine: state.linksByLine,
  commentatorsToShow: commentators,
);

TextBookBloc _bloc(
  _Repository repository, {
  int? pendingLink,
  bool pageShape = true,
}) {
  final book = TextBook(title: 'ספר בדיקת טווח');
  final content = List<String>.filled(4009, 'טקסט');
  content[0] = '<h2>פרק ראשון</h2>';
  content[4003] = '<h2>פרק שני</h2>';
  final bloc = TextBookBloc(
    repository: repository,
    initialState: TextBookInitial.named(book, 0, false, const []),
    linkSelectedLine: pendingLink,
  );
  bloc.emit(
    TextBookLoaded(
      book: book,
      showLeftPane: false,
      content: content,
      fontSize: 18,
      showSplitView: !pageShape,
      showPageShapeView: pageShape,
      activeCommentators: const [],
      commentatorGroups: const [],
      availableCommentators: const ['מפרש ראשון', 'מפרש אחרון'],
      commentatorsLoaded: true,
      links: const [],
      visibleLinks: const [],
      linksByLine: const {},
      tableOfContents: [
        TocEntry(text: 'פרק ראשון', index: 0, level: 2),
        TocEntry(text: 'פרק שני', index: 4003, level: 2),
      ],
      removeNikud: false,
      visibleIndices: const [0],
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
  final calls = <({int start, int end, List<String>? targets})>[];
  Completer<void>? gate;

  @override
  Future<BookContentRange?> getBookContentRange(
    TextBook book, {
    required int startLine,
    required int endLine,
    int? maxChars,
    bool budgetFromEnd = false,
  }) async => null;

  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async {
    calls.add((
      start: startIndex,
      end: endIndex,
      targets: targetBookTitles?.toList(),
    ));
    await gate?.future;
    return [
      for (final (line, title, reference) in [
        (2, 'מפרש ראשון', 'מראה מקום א'),
        (4003, 'מפרש אחרון', 'מראה מקום ב'),
        (4004, 'מפרש הפרק הבא', 'מראה מקום ג'),
      ])
        if (line >= startIndex + 1 &&
            line <= endIndex + 1 &&
            (targetBookTitles == null || targetBookTitles.contains(title))) ...[
          Link(
            heRef: title,
            index1: line,
            path2: title,
            index2: 19,
            connectionType: LinkTypes.commentary,
          ),
          Link(
            heRef: reference,
            index1: line,
            path2: reference,
            index2: 1,
            connectionType: LinkTypes.reference,
          ),
        ],
    ];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
