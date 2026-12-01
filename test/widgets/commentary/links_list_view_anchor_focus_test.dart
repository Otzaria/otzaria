// קישורי סעיף מעוגנים בשורה ארוכה (טור): הסעיף שבו הבחירה קודם, וכל קישורי
// הסעיפים קודמים להפניה הכללית לכל הסימן באותו ספר יעד.
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/utils/link_anchor_regions.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/services/commentary_service.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/text_book/view/selected_line_links_view.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/utils/text/text_manipulation.dart'
    show stripHtmlIfNeeded;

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
    super.targetSource,
    int lineIndex = _lineIndex,
  }) : super(index1: lineIndex + 1);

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

  group('זיהוי סמני סעיפים', () {
    final raw =
        'פתיחה ${_marker('סעיף ב')} רישא ציטוט והמשך '
        '${_marker('סעיף ג')} אמצע ${_marker('סעיפים ד, ה')} סיום '
        '${_marker('סעיף ו')} בלי יעד';
    final visible = stripHtmlIfNeeded(raw);
    final links = [
      _seif(
        'ע, ב',
        101,
        visible.indexOf('סעיף ב'),
        visible.indexOf('סעיף ב') + 6,
      ),
      _seif(
        'ע, ג',
        102,
        visible.indexOf('סעיף ג'),
        visible.indexOf('סעיף ג') + 6,
      ),
      _seif('ע, ד', 103, visible.indexOf('ד, ה'), visible.indexOf('ד, ה') + 1),
      _seif(
        'ע, ה',
        104,
        visible.indexOf('ד, ה') + 3,
        visible.indexOf('ד, ה') + 4,
      ),
    ];
    final [second, third, fourth, fifth] = links;

    test('בחירה בגוף סעיף, בחירה שחוצה סמן, וטקסט לפני הסמן', () {
      expect(_at(links, raw, 'רישא'), {second});
      expect(_at(links, raw, 'המשך [סעיף ג] אמצע'), {second, third});
      expect(_at(links, raw, 'פתיחה'), isEmpty);
    });

    test('שני המספרים בסמן משותף חולקים אזור', () {
      expect(_at(links, raw, 'סיום'), {fourth, fifth});
    });

    test('ציטוט רגיל וסעיף ללא יעד שומרים על גבולות הסעיפים', () {
      final citationStart = visible.indexOf('ציטוט');
      final citation = _seif('סט, א', 99, citationStart, citationStart + 5);
      expect(_at([citation, ...links], raw, 'והמשך'), {second});
      expect(_at([citation, ...links], raw, 'בלי יעד'), isEmpty);
    });

    test('סמני v41 אינם מקדימים קישור שגוי מסימן אחר', () {
      const legacy = ' <b>[סעיף א]</b> המדליק בליל ראשון';
      final wrongLink = _seif('תרעב, א', 5394, 2, 8);
      expect(_at([wrongLink], legacy, 'המדליק'), isEmpty);
    });

    test('סמן-נקודה אינו מזוהה כקישור סעיף', () {
      final point = _StaticLink(
        heRef: 'בית יוסף',
        index2: 9,
        connectionType: LinkTypes.linker,
        anchorStart: second.anchorStart,
      );
      expect(_at([point], raw, 'רישא'), isEmpty);
    });

    test('הערה שחולצה מגוף השורה אינה מזיזה את קישור הסעיף', () {
      final raw = 'פתיחה ${_marker('סעיף ב')} גוף';
      final notes = BookNotesBuilder()
        ..add(_lineIndex, 0, null, 'הערה', charPos: 6);
      final link = _seif('ע, ב', 101, 11, 17);
      expect(_at([link], raw, 'גוף', notes: notes.build()), {link});
    });

    test('אופסטי UTF-16 ושבירת שורה מתאימים לכל מוסכמת ספירה', () {
      final raw =
          '${_marker('סעיף ב')} 😀 קודם<br><br>${_marker('סעיף ג')} אחר כך';
      final a = _seif('ע, ב', 101, 1, 7);
      final b = _seif(
        'ע, ג',
        102,
        '[סעיף ב] 😀 קודם'.length + 1,
        '[סעיף ב] 😀 קודם'.length + 7,
      );
      expect(_at([a, b], raw, 'קודם'), {a});
      expect(_at([a, b], raw, 'סעיף ג'), {b});
    });
  });

  group('סדר קישורים', () {
    test('בלי בחירה: כל סעיף בנפרד, ואחריהם הפניית הסימן', () {
      final sorted = CommentaryService.sortLinksByEraSync([
        _siman,
        _seif3,
        _seif2,
      ]);
      expect(withSectionLinksFirst(sorted, {_seif2, _seif3}), [
        _seif2,
        _seif3,
        _siman,
      ]);
    });

    test('הפניית סימן אינה נדחית בגלל ספר מצורף בעל שם זהה', () {
      final attachedRange = _StaticLink(
        heRef: _siman.heRef,
        index2: _siman.index2,
        index2End: _siman.index2End,
        connectionType: _siman.connectionType,
        targetSource: BookSource.attached('same-title'),
      );
      expect(withSectionLinksFirst([attachedRange, _seif3], {_seif3}), [
        attachedRange,
        _seif3,
      ]);
    });

    test('הפניית סימן אינה נדחית בגלל עוגן בשורת מקור מחוץ לטווח', () {
      final outside = _StaticLink(
        heRef: _seif3.heRef,
        index2: _seif3.index2,
        connectionType: _seif3.connectionType,
        lineIndex: _lineIndex + 1,
      );
      expect(withSectionLinksFirst([_siman, outside], {outside}), [
        _siman,
        outside,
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

    Future<void> pumpList(
      WidgetTester tester,
      Set<Link> preferred, {
      List<Link>? source,
    }) async {
      final links = source ?? [_siman, _seif3, _seif2];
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
                sectionLinks: {_seif2, _seif3},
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

    testWidgets('קישור כפול משורה אחרת אינו מוחק את קדימות הבחירה', (
      tester,
    ) async {
      final earlier = _StaticLink(
        heRef: _seif3.heRef,
        index2: _seif3.index2,
        connectionType: _seif3.connectionType,
        lineIndex: _lineIndex - 1,
      );
      await pumpList(
        tester,
        {_seif3},
        source: [_siman, earlier, _seif2, _seif3],
      );
      expect(shownRefs(tester), ['ע, ג', 'ע, ב', 'ע, א']);
    });

    testWidgets('טווח סימן משוכפל שומר על שורת המקור עם הסעיף', (
      tester,
    ) async {
      final earlierRange = _StaticLink(
        heRef: _siman.heRef,
        index2: _siman.index2,
        index2End: _siman.index2End,
        connectionType: _siman.connectionType,
        lineIndex: _lineIndex - 1,
      );
      await pumpList(
        tester,
        {},
        source: [earlierRange, _seif3, _siman, _seif2],
      );
      expect(shownRefs(tester), ['ע, ב', 'ע, ג', 'ע, א']);
    });

    testWidgets('בלי בחירה — הסעיפים ואחריהם הסימן', (tester) async {
      await pumpList(tester, const {});
      expect(shownRefs(tester), ['ע, ב', 'ע, ג', 'ע, א']);
    });

    testWidgets('SelectedLineLinksView מעביר את קישורי הבחירה מה-state', (
      tester,
    ) async {
      // העמודה נמדדת בטקסט המוצג, שבו רצף הרווחים בתחילת השורה מכווץ.
      final loaded = _state('מילה', 31);
      final bloc = EmittingStubTextBookBloc(
        loaded.copyWith(content: ['א', 'ב', 'ג', ''], contentVersion: 1),
      );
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
      expect(list().preferredLinks, isEmpty);
      bloc.emitState(loaded.copyWith(contentVersion: 2));
      await tester.pump();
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
final _line = 'א${' ' * 30}${'ב' * 29}מילה${'ב' * 106}טקסט${'ב' * 80}'
    .replaceRange(159, 167, _marker('סעיף ג'))
    .replaceRange(39, 47, _marker('סעיף ב'));

String _marker(String text) => '<b data-otzaria-tur-seif="true">[$text]</b>';

Set<Link> _at(List<Link> links, String raw, String text, {BookNotes? notes}) {
  final column = stripHtmlIfNeeded(raw).indexOf(text);
  final state = _state(text, column).copyWith(
    content: ['א', 'ב', 'ג', raw],
    bookNotes: notes,
  );
  return sectionLinkPriorities(
    links,
    state,
    selection: (line: _lineIndex, text: text, column: column),
  ).preferred;
}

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
