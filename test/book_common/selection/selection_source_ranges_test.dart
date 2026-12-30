import 'package:characters/characters.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/selection/selection_source_ranges.dart';
import 'package:otzaria/plugins/services/reader_selection_service.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';

const _withoutNikud = RenderSettings(
  removeNikud: true,
  replaceHolyNames: false,
);

void main() {
  const settings = RenderSettings();

  test('סימן פיסוק אחד אינו מתקבל במקום אחר, גם כשבשניהם אין אותיות', () {
    const raw = 'אמר: רבא, הלכה';
    final colon = const ReaderSelectionService().buildRangeAnchor(
      text: raw,
      startGrapheme: 3,
      endGrapheme: 4,
      layer: 'source',
    )!;
    bool shows(String piece) =>
        sourceRangeShows('ספר', 0, raw, settings, colon, piece);
    expect(shows(':'), isTrue);
    expect(shows(','), isFalse);
  });

  test('הטווח הוא מה שנבחר: גבולות מילה וסימנים, לא רק האותיות', () {
    bool shows(String raw, String piece, {RenderSettings view = settings}) {
      final all = const ReaderSelectionService().buildRangeAnchor(
        text: raw,
        startGrapheme: 0,
        endGrapheme: raw.characters.length,
        layer: 'source',
      )!;
      return sourceRangeShows('ספר', 0, raw, view, all, piece);
    }

    expect(shows('אב גד', 'אבגד'), isFalse);
    expect(shows('אבגד', 'אב גד'), isFalse);
    expect(shows('(מטרה)', 'מטרה'), isFalse);
    expect(shows('מטרה,', 'מטרה'), isFalse);
    // מה שאינו הבדל בתצוגה.
    expect(shows('אב גד', 'אב  גד '), isTrue);
    expect(shows('אב\u00a0גד', 'אב\u200f גד'), isTrue);
    // בתצוגה בלי ניקוד נבחר הטקסט בלי ניקוד, והטווח מכסה את המקור המנוקד.
    expect(
      shows('בָּרָא אֱלֹהִים', 'ברא אלהים', view: _withoutNikud),
      isTrue,
    );
  });

  test('ביטוי שחוזר: רמז למקום קובע את המופע, ובלעדיו אין טווח', () {
    const raw = 'אמר: רבא: הלכה';
    List<int>? at(int? column) => selectionSourceRanges(
      bookId: 'ספר',
      lines: const [raw],
      paragraphIndex: 0,
      selectedText: ':',
      anchor: (
        lineStart: null,
        lineEnd: null,
        startColumn: column,
        pointerColumn: null,
      ),
      settings: settings,
    )?.map((r) => r.range.start.grapheme).toList();
    expect(at(raw.lastIndexOf(':')), [raw.lastIndexOf(':')]);
    expect(at(raw.indexOf(':')), [raw.indexOf(':')]);
    expect(at(null), isNull);
  });
}
