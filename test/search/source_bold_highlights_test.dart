import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/models/search_match_policy.dart';
import 'package:otzaria/search/models/source_bold_text.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as text;
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/text_renderer_service.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

import '../support/search_engine_test_init.dart';

List<List<int>> _hits(String html, RenderSettings settings) {
  final result = <List<int>>[];
  TextRendererService.visitSearchHighlights(html, settings, (offsets, _) {
    result.add(offsets.toList());
  });
  return result;
}

List<String> _hitText(String html, RenderSettings settings) =>
    _hits(html, settings).map((hit) => hit.map((i) => html[i]).join()).toList();

Future<void> main() async {
  final ready = await tryInitSearchEngine();
  const bold = SearchMatchPolicy(boldOnly: true);

  group('source provenance before reader decoration', () {
    for (final label in [
      '<span class="note-marker">מילה</span>',
      '<a class="link-anchor link-anchor-1"><b>מילה</b></a>',
      '<b class="section-marker">[מילה]</b> ',
      '<h3 class="section-heading">מילה</h3>',
    ]) {
      test('an identical inserted label is excluded: $label', () {
        const source = '<b>מילה</b>';
        const line = SourceBoldLine(source, [HighlightRange(start: 3, end: 7)]);
        final html = '$label<a href="otzaria://note?line=0">$source</a>';
        final start = html.lastIndexOf('מילה');
        expect(line.projectToHtml(html), [
          HighlightRange(start: start, end: start + 4),
        ]);
      });
    }

    test('numeric labels cannot steal the source occurrence', () {
      const line = SourceBoldLine('<b>12</b>', [
        HighlightRange(start: 3, end: 5),
      ]);
      const html = '<span class="link-anchor">12</span><b>12</b>';
      final start = html.lastIndexOf('12');
      expect(line.projectToHtml(html), [
        HighlightRange(start: start, end: start + 2),
      ]);
    });

    test(
      'printed note markers remain source text; unknown changes do not map',
      () {
        const line = SourceBoldLine('<b>(1)</b>', [
          HighlightRange(start: 3, end: 6),
        ]);
        const html = '<b><a class="numbered-note-marker">(1)</a></b>';
        final start = html.indexOf('(1)');
        expect(line.projectToHtml(html), [
          HighlightRange(start: start, end: start + 3),
        ]);
        expect(line.projectToHtml('<b>(1)</b> added'), isEmpty);
      },
    );
  });

  group('native source scope in the reader', () {
    test(
      'formatting spans lines and normal overrides preserve word positions',
      () async {
        final lines = [
          '<b>אור',
          'עולם</b> אור עולם',
          '<b>דין <span style="font-weight: normal">תורה</span></b>',
          '<h2>שמים</h2>',
        ];
        final document = await SourceBoldDocument.parse(lines);
        final first = RenderSettings(
          searchText: 'אור עולם',
          matchPolicy: bold,
          sourceBoldLine: document.line(0, lines[0]),
          nextLineText: lines[1],
          nextSourceBoldLine: document.line(1, lines[1]),
        );
        final second = RenderSettings(
          searchText: 'אור עולם',
          matchPolicy: bold,
          sourceBoldLine: document.line(1, lines[1]),
          previousLineText: lines[0],
          previousSourceBoldLine: document.line(0, lines[0]),
        );
        expect(_hitText(lines[0], first), ['אור']);
        expect(_hitText(lines[1], second), ['עולם']);
        expect(
          _hitText(
            lines[2],
            RenderSettings(
              searchText: 'דין תורה',
              matchPolicy: bold,
              sourceBoldLine: document.line(2, lines[2]),
            ),
          ),
          isEmpty,
        );
        expect(
          _hitText(
            lines[3],
            RenderSettings(
              searchText: 'שמים',
              matchPolicy: bold,
              sourceBoldLine: document.line(3, lines[3]),
            ),
          ),
          ['שמים'],
        );
      },
    );

    test('note, nikud, teamim and punctuation removal keep the original bold hit', () async {
      const raw =
          'דִּין <b>דִּ֑ין-תּוֹרָה</b><i class="footnote"><b>דין תורה</b></i>';
      final document = await SourceBoldDocument.parse([raw]);
      final settings = RenderSettings(
        searchText: 'דין תורה',
        matchPolicy: bold,
        sourceBoldLine: document.line(0, raw),
        removeNikud: true,
        removeTeamim: true,
        removePunctuation: true,
      );
      expect(_hitText(raw, settings), ['דין', 'תורה']);
      final offsets = _hits(raw, settings).expand((hit) => hit);
      expect(
        offsets.every((i) => i >= raw.indexOf('<b>') && i < raw.indexOf('<i')),
        isTrue,
      );
    });

    test('UTF-16 entities, repeated words and injected labels use original offsets', () async {
      const raw = '😀 דין <b>דין&nbsp;תורה</b>';
      final document = await SourceBoldDocument.parse([raw]);
      const html = '<span class="note-marker">דין</span>$raw';
      final settings = RenderSettings(
        searchText: 'דין',
        matchPolicy: bold,
        sourceBoldLine: document.line(0, raw),
      );
      expect(_hitText(html, settings), ['דין']);
      expect(_hits(html, settings).single.first, html.lastIndexOf('דין'));
    });

    test(
      'injected reader labels do not interrupt a phrase in source text',
      () async {
        const raw = '<b>דין תורה</b>';
        final document = await SourceBoldDocument.parse([raw]);
        final settings = RenderSettings(
          searchText: 'דין תורה',
          matchPolicy: bold,
          sourceBoldLine: document.line(0, raw),
        );
        for (final label in [
          '<span class="note-marker">דין</span>',
          '<b class="section-marker">[1]</b>',
          '<h3 class="section-heading">כותרת</h3>',
        ]) {
          final html = raw.replaceFirst(' ', '$label ');
          expect(_hitText(html, settings), ['דין', 'תורה'], reason: label);
          expect(_hits(html, settings).first.first, html.indexOf('דין'));
        }
        const withPlainSourceWord = '<b>דין</b> רגיל <b>תורה</b>';
        final withGap = await SourceBoldDocument.parse([withPlainSourceWord]);
        expect(
          _hitText(
            withPlainSourceWord,
            settings.copyWith(
              sourceBoldLine: withGap.line(0, withPlainSourceWord),
            ),
          ),
          isEmpty,
        );
      },
    );

    test(
      'reader font weight never creates source bold matches, including regex',
      () async {
        const raw = 'דין <b>דין</b>';
        final document = await SourceBoldDocument.parse([raw]);
        for (final query in ['דין', '/דין/']) {
          final settings = RenderSettings(
            searchText: query,
            matchPolicy: bold,
            fontWeight: FontWeight.w900,
            sourceBoldLine: document.line(0, raw),
          );
          expect(_hits(raw, settings).single.first, raw.lastIndexOf('דין'));
          expect(
            _hitText(
              'דין',
              settings.copyWith(
                sourceBoldLine: const SourceBoldLine('דין', []),
              ),
            ),
            isEmpty,
          );
        }
      },
    );

    test(
      'a source revision invalidates both metadata and the rendered cache',
      () async {
        const html = '<b>דין</b>';
        final document = await SourceBoldDocument.parse([html]);
        final settings = RenderSettings(
          searchText: 'דין',
          matchPolicy: bold,
          sourceBoldLine: document.line(0, html),
        );
        final highlighted = TextRendererService.processText(html, settings);
        final pending = settings.copyWith(
          sourceBoldLine: const SourceBoldLine(html, []),
        );
        expect(TextRendererService.processText(html, pending), html);
        expect(TextRendererService.processText(html, settings), highlighted);
        expect(highlighted, isNot(html));
        expect(document.line(0, 'דין').ranges, isEmpty);
        expect(document.line(4, html).ranges, isEmpty);
      },
    );

    test(
      'ordinary indexed expansion cache cannot contaminate a bold request',
      () async {
        const query = 'scope-cache-5799';
        await text.primeHighlightPattern(
          searchQuery: query,
          searchOptions: const {},
          alternativeWords: const {},
          spacingValues: const {},
          searchDistance: 0,
          isFuzzy: false,
          fetch: () async => const HighlightPattern(
            combinedPattern: 'דין',
            wordPatterns: ['דין'],
            wordBoundaryEligible: [true],
          ),
        );
        expect(text.computeHighlightRanges('<b>דין</b>', query), isNotEmpty);
        expect(
          text.computeHighlightRanges('<b>דין</b>', query, matchPolicy: bold),
          isEmpty,
        );
      },
    );
  }, skip: !ready);
}
