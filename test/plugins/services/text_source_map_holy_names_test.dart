import 'package:characters/characters.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/plugin_highlight.dart';
import 'package:otzaria/plugins/models/text_source_map.dart';
import 'package:otzaria/plugins/services/plugin_highlight_renderer.dart';
import 'package:otzaria/plugins/services/reader_selection_service.dart';
import 'package:otzaria/plugins/services/text_source_map_service.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/text_renderer_service.dart';

/// "ה' ה' אל רחום": שני שמות רצופים, פסק ביניהם, שנעלם בהסרת הטעמים.
const _verse = 'יְהוָ֣ה ׀ יְהוָ֗ה אֵ֥ל רַח֖וּם וְחַנּ֑וּן';

String _letters(String text) => removeAttachedMarks(
  text,
).replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');

/// כל צירופי הניקוד, הטעמים והפיסוק, בכל סגנון של החלפת השם.
Map<String, RenderSettings> _holyNameDisplays() => {
  for (final nikud in [false, true])
    for (final teamim in [false, true])
      for (final punctuation in [false, true])
        for (final style in HolyNameStyle.values)
          'nikud-$nikud teamim-$teamim punct-$punctuation ${style.name}':
              RenderSettings(
                removeNikud: nikud,
                removeTeamim: teamim,
                removePunctuation: punctuation,
                replaceHolyNames: true,
                holyNameStyle: style,
              ),
};

void main() {
  const service = TextSourceMapService();

  test('a selection around a replaced holy name maps back to the same words '
      'it was created from', () {
    final failures = <String>[];
    for (final display in _holyNameDisplays().entries) {
      final map = service.build(
        bookId: 'b',
        sectionIndex: 0,
        rawText: _verse,
        settings: display.value,
      );
      final shown = map.renderedText;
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
          final range = const ReaderSelectionService()
              .buildFromRenderedSelection(
                bookId: 'b',
                bookTitle: 'b',
                sectionIndex: 0,
                rawText: _verse,
                settings: display.value,
                selectedText: selected,
                startHint: start,
              )
              ?.sourceRange;
          if (range == null) {
            failures.add('${display.key}: "$selected" refused');
            continue;
          }
          final from = service.sourceBoundaryToRendered(
            map,
            range.start.grapheme,
          );
          final to = service.sourceBoundaryToRendered(map, range.end.grapheme);
          final painted = shown.characters
              .getRange(from, to < from ? from : to)
              .string;
          if (_letters(painted) != _letters(selected)) {
            failures.add('${display.key}: "$selected" painted "$painted"');
          }
        }
      }
    }
    expect(failures, isEmpty);
  });

  test('each replaced name is one segment from the name in the source', () {
    final map = service.build(
      bookId: 'b',
      sectionIndex: 0,
      rawText: _verse,
      settings: const RenderSettings(
        removeNikud: true,
        removeTeamim: true,
        replaceHolyNames: true,
        holyNameStyle: HolyNameStyle.hehApostrophe,
      ),
    );
    expect(map.renderedText, "ה' ה' אל רחום וחנון");
    final names = [
      for (final segment in map.mappings)
        if (map.renderedText.characters
                .getRange(
                  segment.renderedStart.grapheme,
                  segment.renderedEnd.grapheme,
                )
                .string ==
            "ה'")
          map.sourceText.characters
              .getRange(
                segment.sourceStart.grapheme,
                segment.sourceEnd.grapheme,
              )
              .string,
    ];
    expect(names, ['יְהוָ֣ה', 'יְהוָ֗ה']);
    // הפסק שהוסתר נשאר מחוץ לשמות.
    expect(
      map.mappings.where(
        (segment) => segment.kind == PluginTextSourceMapKind.hidden,
      ),
      hasLength(1),
    );
  });

  test('painting with the display projection colours the selected name', () {
    const settings = RenderSettings(
      removeNikud: true,
      removeTeamim: true,
      replaceHolyNames: true,
      holyNameStyle: HolyNameStyle.hehApostrophe,
    );
    final processed = TextRendererService.processText(_verse, settings);
    final shown = TextRendererService.stripHtml(processed);
    final selection = const ReaderSelectionService().buildFromRenderedSelection(
      bookId: 'b',
      bookTitle: 'b',
      sectionIndex: 0,
      rawText: _verse,
      settings: settings,
      selectedText: "ה' אל",
      startHint: shown.indexOf("ה' אל"),
    );
    final range = selection!.sourceRange;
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
    final rendering = const PluginHighlightRenderer().renderWithRanges(
      bookId: 'b',
      sectionIndex: 0,
      rawText: _verse,
      processedHtml: processed,
      highlights: [highlight],
      holyNames: TextSourceMapService.holyNamesFor(_verse, settings),
    );
    final painted = rendering.text.characters
        .getRange(rendering.ranges.single.start, rendering.ranges.single.end)
        .string;
    expect(painted, "ה' אל");
  });

  test('a projection that does not produce the display falls back to the '
      'usual mapping', () {
    const settings = RenderSettings(replaceHolyNames: true);
    final processed = TextRendererService.processText(_verse, settings);
    final usual = service.buildFromProcessedHtml(
      bookId: 'b',
      sectionIndex: 0,
      rawText: _verse,
      processedHtml: processed,
    );
    final mismatched = service.buildFromProcessedHtml(
      bookId: 'b',
      sectionIndex: 0,
      rawText: _verse,
      processedHtml: processed,
      holyNames: (html: 'טקסט אחר', style: HolyNameStyle.kufKuf),
    );
    expect(
      mismatched.mappings.map((segment) => segment.toJson()).toList(),
      usual.mappings.map((segment) => segment.toJson()).toList(),
    );
  });

  test('the map cache keeps maps with and without a projection apart', () {
    TextSourceMapService.clearCacheForTesting();
    addTearDown(TextSourceMapService.clearCacheForTesting);
    const settings = RenderSettings(
      removeTeamim: true,
      replaceHolyNames: true,
      holyNameStyle: HolyNameStyle.hehApostrophe,
    );
    final processed = TextRendererService.processText(_verse, settings);
    PluginTextSourceMap cached(HolyNameProjection? holyNames) =>
        service.cachedFromProcessedHtml(
          bookId: 'b',
          sectionIndex: 0,
          rawText: _verse,
          processedHtml: processed,
          holyNames: holyNames,
        );
    final projected = cached(
      TextSourceMapService.holyNamesFor(_verse, settings),
    );
    final usual = cached(null);
    expect(TextSourceMapService.cachedMapCount, 2);
    expect(identical(projected, usual), isFalse);
    expect(
      identical(
        cached(TextSourceMapService.holyNamesFor(_verse, settings)),
        projected,
      ),
      isTrue,
    );
  });

  test('without holy-name replacement there is no projection', () {
    expect(
      TextSourceMapService.holyNamesFor(_verse, const RenderSettings()),
      isNull,
    );
  });
}
