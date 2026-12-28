import 'package:characters/characters.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/plugin_highlight.dart';
import 'package:otzaria/plugins/services/plugin_highlight_renderer.dart';
import 'package:otzaria/plugins/services/reader_selection_service.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/text_renderer_service.dart';

const _verse =
    'וַיְדַבֵּ֣ר יְהֹוָ֔ה אֶל־מֹשֶׁ֖ה לֵּאמֹֽר׃ דַּבֵּ֞ר אֶל־בְּנֵ֤י '
    'יִשְׂרָאֵל֙ וְאָמַרְתָּ֣ אֲלֵהֶ֔ם, אֲנִ֖י יְהוָ֥ה אֱלֹהֵיכֶֽם׃ (א) וַיֹּ֥אמֶר';

const _displays = {
  'הכול מוצג': RenderSettings(),
  'בלי ניקוד': RenderSettings(removeNikud: true),
  'בלי טעמים': RenderSettings(removeTeamim: true),
  'בלי ניקוד וטעמים': RenderSettings(removeNikud: true, removeTeamim: true),
  'בלי פיסוק': RenderSettings(removePunctuation: true),
  'שם הוי"ה בכינוי': RenderSettings(replaceHolyNames: true),
  'הכול מוסתר': RenderSettings(
    removeNikud: true,
    removeTeamim: true,
    removePunctuation: true,
    replaceHolyNames: true,
  ),
};

/// האותיות בלבד, להשוואה בין תצוגות.
String _letters(String text) => text.replaceAll(RegExp(r'[֑-ׇ\s:.,()"־]'), '');

void main() {
  test('a mark stays on the same words in every display of the text', () {
    final failures = <String>[];
    for (final from in _displays.entries) {
      final shown = TextRendererService.stripHtml(
        TextRendererService.processText(_verse, from.value),
      );
      var column = 0;
      for (final word in shown.split(' ')) {
        final start = column;
        column += word.length + 1;
        if (_letters(word).isEmpty) continue;
        final range = const ReaderSelectionService()
            .buildFromRenderedSelection(
              bookId: 'b',
              bookTitle: 'b',
              sectionIndex: 0,
              rawText: _verse,
              settings: from.value,
              selectedText: word,
              startHint: start,
            )
            ?.sourceRange;
        if (range == null) {
          failures.add('${from.key}: "$word" was not anchored');
          continue;
        }
        final highlight = PluginHighlight(
          highlightId: 'h',
          ownerPluginId: 'o',
          bookId: 'b',
          sectionIndex: 0,
          range: range,
          style: const PluginHighlightStyle(backgroundColor: '#ffff00'),
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        );
        for (final to in _displays.entries) {
          final html = TextRendererService.processText(_verse, to.value);
          final ranges = const PluginHighlightRenderer().resolveRenderedRanges(
            bookId: 'b',
            sectionIndex: 0,
            rawText: _verse,
            processedHtml: html,
            highlights: [highlight],
          );
          final text = TextRendererService.stripHtml(html).characters;
          final painted = ranges.isEmpty
              ? ''
              : text
                    .skip(ranges.single.start)
                    .take(
                      ranges.single.end - ranges.single.start,
                    )
                    .string;
          // שם הוי"ה מוצג בכינוי באחת התצוגות, ולכן משווים את המקור.
          final holy = range.exactText.contains('יְה');
          final ok = holy
              ? painted.isNotEmpty && !painted.contains(' ')
              : _letters(painted) == _letters(word);
          if (!ok) {
            failures.add('${from.key} → ${to.key}: "$word" → "$painted"');
          }
        }
      }
    }
    expect(failures, isEmpty);
  });
}
