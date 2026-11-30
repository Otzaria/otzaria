// קישורי סעיף מעוגנים בשורה ארוכה (טור): הסעיף שבו הבחירה קודם, וכל קישורי
// הסעיפים קודמים להפניה הכללית לכל הסימן באותו ספר יעד.
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/utils/link_anchor_regions.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/services/commentary_service.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/selected_line_links_view.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';

import '../../test_helpers/stub_settings_bloc.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

const _sa = 'שולחן ערוך חושן משפט';
const _lineIndex = 3; // 0-based; index1 = 4

class _StaticLink extends Link {
  _StaticLink({
    required super.heRef,
    required super.index2,
    required super.connectionType,
    super.path2 = _sa,
    super.index2End,
    super.anchorSpans,
    super.anchorStart,
    super.anchorEnd,
  }) : super(index1: _lineIndex + 1);

  @override
  Future<String> get content => Future.value('תוכן $heRef');

  @override
  Future<String> get displayReference => Future.value(heRef);
}

/// כמו פלט הגנרטור: LINKER לסעיף, עוגן בצד המקור על תווית הסמן.
_StaticLink _seif(String heRef, int index2, int start, int end) => _StaticLink(
  heRef: heRef,
  index2: index2,
  connectionType: LinkTypes.linker,
  anchorStart: start,
  anchorEnd: end,
  anchorSpans: [LinkAnchorSpan(start: start, end: end)],
);

final _siman = _StaticLink(
  heRef: '$_sa ע, א',
  index2: 100,
  index2End: 105,
  connectionType: 'RELATED',
);
final _seif2 = _seif('$_sa ע, ב', 101, 40, 47);
final _seif3 = _seif('$_sa ע, ג', 102, 160, 167);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(
    () => CommentaryService.seedEraCache({_sa: CommentaryEra.acharonim}),
  );
  tearDown(CommentaryService.clearEraCache);

  group('linksAnchoredAt', () {
    final links = [_siman, _seif2, _seif3];

    Set<Link> at(int start, [int? end]) =>
        linksAnchoredAt(links, lineIndex: _lineIndex, start: start, end: end);

    test('בחירה בגוף סעיף מוצאת את סמן הסעיף שלפניה', () {
      expect(at(60, 80), {_seif2});
      expect(at(200, 230), {_seif3});
      expect(at(163), {_seif3});
    });

    test('בחירה שחוצה סמן מחזירה את שני הסעיפים', () {
      expect(at(150, 170), {_seif2, _seif3});
    });

    test('לפני הסמן הראשון, שורה אחרת או בלי בחירה — כלום', () {
      expect(at(0, 30), isEmpty);
      expect(
        linksAnchoredAt(links, lineIndex: _lineIndex + 1, start: 60),
        isEmpty,
      );
      expect(linksAnchoredAt(links, lineIndex: null, start: null), isEmpty);
    });

    test('סמן משולב ("סעיפים ד, ה") — שני היעדים חולקים אזור', () {
      final d = _seif('$_sa ע, ד', 103, 300, 301);
      final h = _seif('$_sa ע, ה', 104, 303, 304);
      expect(
        linksAnchoredAt(
          [_seif3, d, h],
          lineIndex: _lineIndex,
          start: 400,
        ),
        {d, h},
      );
    });

    test('עוגן של ספר יעד אחר אינו סוגר את אזור הסעיף', () {
      final other = _StaticLink(
        heRef: 'משנה ברורה',
        path2: 'משנה ברורה',
        index2: 5,
        connectionType: LinkTypes.linker,
        anchorStart: 80,
        anchorEnd: 90,
      );
      expect(
        linksAnchoredAt(
          [_seif2, _seif3, other],
          lineIndex: _lineIndex,
          start: 100,
        ),
        {_seif2, other},
      );
    });

    test('סמן-נקודה של מפרש אינו עוגן-טווח', () {
      final point = _StaticLink(
        heRef: 'בית יוסף',
        path2: 'בית יוסף',
        index2: 9,
        connectionType: LinkTypes.commentary,
        anchorStart: 50,
      );
      expect(
        linksAnchoredAt([point], lineIndex: _lineIndex, start: 60),
        isEmpty,
      );
    });
  });

  group('sortLinksByEraSync', () {
    test('בלי בחירה: כל סעיף בנפרד, ואחריהם הפניית הסימן', () {
      expect(CommentaryService.sortLinksByEraSync([_siman, _seif3, _seif2]), [
        _seif2,
        _seif3,
        _siman,
      ]);
    });

    test('בלי הפניה כללית שמכסה אותם — ציטוטים מעוגנים בסדר הקטעים', () {
      // כמו מדרש: OTHER בלי עוגן ו-LINKER מעוגן לכל פסוק נשארים צמודים.
      final other1 = _StaticLink(
        heRef: 'א',
        index2: 1,
        connectionType: 'OTHER',
      );
      final other2 = _StaticLink(
        heRef: 'ב',
        index2: 2,
        connectionType: 'OTHER',
      );
      final linker1 = _seif('א1', 1, 10, 20);
      final linker2 = _seif('ב1', 2, 30, 40);
      expect(
        CommentaryService.sortLinksByEraSync([
          linker2,
          linker1,
          other2,
          other1,
        ]),
        [linker1, other1, linker2, other2],
      );
    });

    test('ספר בלי עוגנים — סדר הקטעים לא השתנה', () {
      final a = _StaticLink(heRef: 'א', index2: 7, connectionType: 'RELATED');
      final b = _StaticLink(
        heRef: 'ב',
        index2: 3,
        index2End: 9,
        connectionType: LinkTypes.linker,
      );
      final point = _StaticLink(
        heRef: 'ג',
        index2: 1,
        connectionType: LinkTypes.commentary,
        anchorStart: 5,
      );
      expect(CommentaryService.sortLinksByEraSync([a, b, point]), [
        point,
        b,
        a,
      ]);
    });
  });

  group('חלונית הקישורים', () {
    List<String> shownRefs(WidgetTester tester) => [
      for (final tile in tester.widgetList<ExpansionTile>(
        find.byType(ExpansionTile),
      ))
        RegExp(r'ע, [א-ת]').firstMatch('${tile.key}')!.group(0)!,
    ];

    Future<void> pumpList(WidgetTester tester, Set<Link> preferred) async {
      final links = [_siman, _seif3, _seif2];
      await tester.pumpWidget(
        MaterialApp(
          home: BlocProvider<SettingsBloc>.value(
            value: StubSettingsBloc(),
            child: Scaffold(
              body: LinksListView(
                displayProfile: TextDisplayProfile.defaults,
                links: links,
                chipSourceLinks: links,
                openBookTitle: 'טור חושן משפט',
                selectedLinkTypes: const {},
                onSelectedLinkTypesChanged: (_) {},
                openBookCallback: (_) {},
                fontSize: 16,
                preferredLinks: preferred,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }

    testWidgets('בחירה בסעיף ג — קישור סעיף ג ראשון', (tester) async {
      await pumpList(tester, {_seif3});
      expect(shownRefs(tester), ['ע, ג', 'ע, ב', 'ע, א']);
    });

    testWidgets('בלי בחירה — הסעיפים ואחריהם הסימן', (tester) async {
      await pumpList(tester, const {});
      expect(shownRefs(tester), ['ע, ב', 'ע, ג', 'ע, א']);
    });

    testWidgets('SelectedLineLinksView מעביר את קישורי הבחירה מה-state', (
      tester,
    ) async {
      // העמודה נמדדת בטקסט המוצג, שבו רצף הרווחים בתחילת השורה מכווץ.
      final bloc = EmittingStubTextBookBloc(_state('מילה', 31));
      addTearDown(bloc.close);
      final settingsBloc = StubSettingsBloc(SettingsState.initial());
      addTearDown(settingsBloc.close);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MultiBlocProvider(
              providers: [
                BlocProvider<TextBookBloc>.value(value: bloc),
                BlocProvider<SettingsBloc>.value(value: settingsBloc),
              ],
              child: SelectedLineLinksView(
                openBookCallback: (_) {},
                fontSize: 18,
              ),
            ),
          ),
        ),
      );
      LinksListView list() =>
          tester.widget<LinksListView>(find.byType(LinksListView));
      expect(list().preferredLinks, {_seif2});

      bloc.emitState(_state('טקסט', 141));
      await tester.pump();
      expect(list().preferredLinks, {_seif3});

      bloc.emitState(_state(null, null));
      await tester.pump();
      expect(list().preferredLinks, isEmpty);
    });
  });
}

/// "מילה" בתו הגלוי 60 (אזור סעיף ב) ו"טקסט" ב-170 (סעיף ג).
final _line = 'א${' ' * 30}${'ב' * 29}מילה${'ב' * 106}טקסט${'ב' * 80}';

TextBookLoaded _state(String? selected, int? selectionStart) {
  final links = <Link>[_siman, _seif2, _seif3];
  return TextBookLoaded(
    book: TextBook(title: 'טור חושן משפט'),
    showLeftPane: false,
    content: ['א', 'ב', 'ג', _line],
    fontSize: 18,
    showSplitView: true,
    activeCommentators: const [],
    commentatorGroups: const [],
    availableCommentators: const [],
    links: links,
    visibleLinks: links,
    linksByLine: {_lineIndex + 1: links},
    tableOfContents: const [],
    visibleIndices: const [_lineIndex],
    searchText: '',
    selectedTextForNote: selected,
    selectedTextSectionIndex: selectionStart == null ? null : _lineIndex,
    selectedTextStart: selectionStart,
    selectedTextEnd: selectionStart == null ? null : selectionStart + 4,
  );
}
