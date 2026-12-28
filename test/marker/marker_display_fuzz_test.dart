import 'package:characters/characters.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/selection/selected_text_restore.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/marker/services/marker_paint.dart';
import 'package:otzaria/marker/services/marker_selection.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/plugins/models/plugin_highlight.dart';
import 'package:otzaria/plugins/services/plugin_highlight_renderer.dart';
import 'package:otzaria/plugins/services/text_source_map_service.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/text_renderer_service.dart';

const _lines = [
  'וַיְדַבֵּ֣ר יְהֹוָ֔ה אֶל־מֹשֶׁ֖ה לֵּאמֹֽר׃ דַּבֵּ֞ר אֶל־בְּנֵ֤י יִשְׂרָאֵל֙ וְאָמַרְתָּ֣ אֲלֵהֶ֔ם אֲנִ֖י יְהוָ֥ה אֱלֹהֵיכֶֽם׃',
  'יְהוָ֣ה ׀ יְהוָ֗ה אֵ֥ל רַח֖וּם וְחַנּ֑וּן אֶ֥רֶךְ אַפַּ֖יִם וְרַב־חֶ֥סֶד וֶאֱמֶֽת׃',
  '<b>אמר רבא</b> הלכה כך, <small>(ברכות ב.)</small> אמר רבא מותר. אמר  ליה אביי: אמר רבא אסור',
  'ברוך אתה יהוה אלהינו מלך העולם<br>ברוך אתה יהוה  המלך הקדוש, ברוך יהוה לעולם אמן ואמן',
  'בָּרוּךְ יְהֹוָה <b>אֱלֹהֵי</b> יִשְׂרָאֵל מֵהָעוֹלָם וְעַד הָעוֹלָם<sup>א</sup> אָמֵן וְאָמֵן, לַיהוָה הָאָרֶץ וּמְלוֹאָהּ',
  'תנו רבנן: "ד\' דברים" [צ"ל ג\' דברים] נאמרו - בד\' מינים; ואלו הן, א. ב. ג. ד. א. ב. ג. ד.',
];

String _letters(String text) => removeAttachedMarks(
  text,
).replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');

/// כל צירופי הניקוד, הטעמים והפיסוק, עם השם ככתבו ובכל סגנון החלפה.
Map<String, RenderSettings> _displays() {
  final result = <String, RenderSettings>{};
  for (final nikud in [false, true]) {
    for (final teamim in [false, true]) {
      for (final punctuation in [false, true]) {
        final name = 'nikud-$nikud teamim-$teamim punct-$punctuation';
        result[name] = RenderSettings(
          removeNikud: nikud,
          removeTeamim: teamim,
          removePunctuation: punctuation,
        );
        for (final style in HolyNameStyle.values) {
          result['$name ${style.name}'] = RenderSettings(
            removeNikud: nikud,
            removeTeamim: teamim,
            removePunctuation: punctuation,
            replaceHolyNames: true,
            holyNameStyle: style,
          );
        }
      }
    }
  }
  return result;
}

void main() {
  test('every selection of one to three words is marked, and painted on '
      'exactly the selected words, in every display', () {
    const maps = TextSourceMapService();
    final book = TextBook(title: 'ספר', id: 7);
    final epoch = DateTime.utc(2026);
    final failures = <String>[];
    var total = 0;
    for (final display in _displays().entries) {
      final settings = display.value;
      for (var li = 0; li < _lines.length; li++) {
        final raw = _lines[li];
        final shown = renderSelectionLine(rawText: raw, settings: settings);
        final processed = TextRendererService.processText(raw, settings);
        final map = maps.build(
          bookId: '',
          sectionIndex: 0,
          rawText: raw,
          settings: settings,
        );
        final words = RegExp(r'\S+').allMatches(shown).toList();
        for (var first = 0; first < words.length; first++) {
          for (
            var last = first;
            last < words.length && last < first + 3;
            last++
          ) {
            final start = words[first].start, end = words[last].end;
            final selected = shown.substring(start, end);
            if (_letters(selected).isEmpty) continue;
            total++;
            final where = 'line$li ${display.key} "$selected"';
            final draft = markerDraftFor(
              book: book,
              bookUid: 'id:7',
              protection: BookProtection.none,
              ref: null,
              lines: [raw],
              paragraphIndex: 0,
              selectedText: selected,
              anchor: (
                lineStart: 0,
                lineEnd: 0,
                startColumn: start,
                pointerColumn: null,
              ),
              settings: settings,
            );
            if (draft == null) {
              failures.add('refused $where');
              continue;
            }
            final segment = draft.segments.single;

            // המפה שתוספים ולחיצה על סימון משתמשים בה.
            final from = maps.sourceBoundaryToRendered(map, segment.start);
            final to = maps.sourceBoundaryToRendered(map, segment.end);
            final mapped = map.renderedText.characters
                .getRange(from, to < from ? from : to)
                .string;
            if (_letters(mapped) != _letters(selected)) {
              failures.add('map $where → "$mapped"');
              continue;
            }
            final before = map.renderedText.characters.take(from).string;
            if (_letters(before) != _letters(shown.substring(0, start))) {
              failures.add('map place $where at $from');
              continue;
            }

            // הציור עצמו, כפי שהקורא מצייר את השורה.
            final rendering = const PluginHighlightRenderer().renderWithRanges(
              bookId: '',
              sectionIndex: 0,
              rawText: raw,
              processedHtml: processed,
              holyNames: TextSourceMapService.holyNamesFor(raw, settings),
              highlights: [
                PluginHighlight(
                  highlightId: 'm',
                  ownerPluginId: kMarkerHighlightOwner,
                  bookId: '',
                  sectionIndex: 0,
                  range: segment.range,
                  style: const PluginHighlightStyle(
                    backgroundColor: '#ffff00',
                  ),
                  createdAt: epoch,
                  updatedAt: epoch,
                ),
              ],
            );
            final painted = rendering.ranges.isEmpty
                ? ''
                : rendering.text.characters
                      .getRange(
                        rendering.ranges.single.start,
                        rendering.ranges.single.end,
                      )
                      .string;
            if (_letters(painted) != _letters(selected)) {
              failures.add('paint $where → "$painted"');
            }
          }
        }
      }
    }
    expect(total, greaterThan(5000));
    expect(failures, isEmpty, reason: failures.take(20).join('\n'));
  });
}
