import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/selection/commentary_copy_guard.dart';
import 'package:otzaria/book_common/selection/commentary_passage.dart';
import 'package:otzaria/book_common/selection/selection_source_ranges.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/plugins/services/reader_selection_service.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';

const _settings = RenderSettings(formatParentheses: false);

class _Provider extends Fake implements LibraryProvider {
  _Provider(this.lines);

  final Map<int, String> lines;

  @override
  Future<String> getLinkContent(Link link) async => lines[link.index2 - 1]!;
}

/// קטע מפרש שמורכב מהשורות [known], כמו שהרשימה טוענת אותו.
Future<CommentaryPassage> _passage(Map<int, String> known) async {
  Link.clearContentCache();
  LibraryProviderManager.instance.seedMappingsForTesting(
    mapping: <BookCompositeKey, LibraryProvider>{},
    providers: <LibraryProvider>[_Provider(known)],
  );
  final link = Link(
    heRef: 'רש"י',
    index1: 1,
    path2: 'רש"י',
    index2: known.keys.first + 1,
    index2End: known.length == 1 ? null : known.keys.last + 1,
    connectionType: LinkTypes.commentary,
  );
  await link.content;
  await pumpEventQueue();
  return CommentaryPassage.ofLink(
    link,
    target: (bookTitle: 'רש"י', bookUid: 'id:1', bookVersion: null),
    settings: _settings,
  )!;
}

/// בחירה מ-[from] עד סוף [to] בטקסט המוצג [shown], במופע האחרון שלהם.
CommentarySourceSelection _select(String shown, String from, [String? to]) => (
  text: shown,
  start: shown.lastIndexOf(from),
  end: shown.lastIndexOf(to ?? from) + (to ?? from).length,
);

void main() {
  tearDown(() {
    LibraryProviderManager.instance.resetForTesting();
    Link.clearContentCache();
  });

  test('ביטוי שחוזר בקטע: מקום הבחירה קובע את המופע', () async {
    const known = {4: 'אמר רבא הלכה כך אמר רבא מותר', 5: 'שורה אחרת'};
    final passage = await _passage(known);
    final tracked = _select(known.values.join('\n'), 'אמר רבא');

    final ranges = passage.rangesOf('אמר רבא', tracked)!;
    expect(ranges.single.section, 4);
    expect(
      ranges.single.range.start.grapheme,
      'אמר רבא הלכה כך '.length,
    );
    expect(
      passage.rangesOf('אמר רבא', null),
      isNull,
      reason: 'בלי מקום אין ניחוש',
    );
  });

  test('בחירה על פני שתי שורות נותנת טווח בכל אחת', () async {
    const known = {2: 'ראשונה סוף', 3: 'תחילת השנייה'};
    final passage = await _passage(known);
    final ranges = passage.rangesOf(
      'סוף\nתחילת',
      _select(known.values.join('\n'), 'סוף', 'תחילת'),
    )!;
    expect(
      [for (final (:section, :range) in ranges) (section, range.exactText)],
      [(2, 'סוף'), (3, 'תחילת')],
    );
  });

  test('טקסט מוצג שאינו השורות אינו רמז למקום', () async {
    final passage = await _passage(const {0: 'אלף בית', 1: 'גימל'});
    final anchor = passage.anchorOf(_select('אלף בית\nדלת', 'אלף'));
    expect((anchor.lineStart, anchor.lineEnd), (0, 1));
    expect(anchor.startColumn, isNull);
  });

  test('ידועות רק שורות הקטע', () {
    final lines = knownBookLines(const {4: 'רביעית', 6: 'שישית'});
    expect(lines, ['', '', '', '', 'רביעית', '', 'שישית']);
    expect(knownBookLines(const {}), isEmpty);
  });

  test('טווח נבדק מול האותיות שהוא מראה', () {
    const line = 'אלף בית אלף גימל';
    bool shows(int start, int end) => sourceRangeShows(
      'ספר',
      0,
      line,
      _settings,
      const ReaderSelectionService().buildRangeAnchor(
        text: line,
        startGrapheme: start,
        endGrapheme: end,
        layer: 'source',
      )!,
      'בית',
    );
    expect(shows(4, 7), isTrue);
    expect(shows(0, 3), isFalse);
  });
}
