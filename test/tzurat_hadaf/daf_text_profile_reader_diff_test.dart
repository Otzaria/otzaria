import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:otzaria/book_common/utils/link_anchor_markers.dart'
    show wrapDivineNameSpans;
import 'package:otzaria/divine_names/models/divine_name_forms.dart';
import 'package:otzaria/divine_names/models/divine_name_spans.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_divine_names.dart';
import 'package:otzaria/tzurat_hadaf/utils/daf_page_text_profile.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as text;
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/text_renderer_service.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

typedef _Line = ({String stored, List<DivineNameSpan> spans});

// שורות אמיתיות מ-seforim.db: ברכות ב. עם רש"י ותוספות, ובראשית עם טעמים.
List<_Line> _lines(String file) => [
  for (final l
      in jsonDecode(
            File('test/tzurat_hadaf/fixtures/$file').readAsStringSync(),
          )['lines']
          as List)
    (
      stored: l['html'] as String,
      spans: [
        for (final s in l['spans'] as List)
          () {
            final start = (s as List)[0] as int;
            final d = decodeDivineNameSpan(start, s[1] as int);
            return (start: start, end: d.end, kind: d.kind);
          }(),
      ],
    ),
];

/// ריצות כמו במחולל: צומת טקסט לכל עיצוב, נחתך כל שלוש מילים.
List<DafRun> _runs(String stored) {
  final nodes = <(String, bool)>[];
  void walk(dom.Node n, bool bold) {
    if (n is dom.Text) {
      if (n.text.isNotEmpty) nodes.add((n.text, bold));
      return;
    }
    final b =
        bold ||
        (n is dom.Element &&
            const {'b', 'strong', 'big'}.contains(n.localName));
    for (final c in n.nodes) {
      walk(c, b);
    }
  }

  walk(html.parseFragment(stored), false);
  final visible = nodes.map((n) => n.$1).join();
  final words = wordRanges(visible);
  int firstWord(int at) {
    final w = words.indexWhere((r) => r.$2 > at);
    return w < 0 ? words.length : w;
  }

  final runs = <DafRun>[];
  var at = 0;
  for (final (t, bold) in nodes) {
    final starts = [for (final (a, _) in wordRanges(t)) a];
    final cuts = {0, for (var k = 3; k < starts.length; k += 3) starts[k]};
    final sorted = [...cuts, t.length];
    for (var c = 0; c + 1 < sorted.length; c++) {
      runs.add(
        DafRun(
          t.substring(sorted[c], sorted[c + 1]),
          [if (bold) 'b'],
          DafRunSource(0, firstWord(at + sorted[c])),
        ),
      );
    }
    at += t.length;
  }
  return runs;
}

DafPage _page(List<DafRun> runs) => DafPage(
  tract: 'x',
  page: 'y',
  width: 1000,
  height: 1500,
  boldEm: 1,
  leadEm: 1,
  sources: const ['s'],
  sourceDetails: const [DafTextSource(ref: 's')],
  elements: [
    DafElement(classes: const ['line', 'g'], runs: runs),
  ],
);

String _norm(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

/// פיסוק שהקורא הופך לרווח (punctuationSeparatesWords; `.`/`:` בסוגריים נשארים).
String _separated(String s) {
  final out = StringBuffer();
  var depth = 0;
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (c == 0x28) depth++;
    if (c == 0x29 && depth > 0) depth--;
    final separates =
        i > 0 &&
        i + 1 < s.length &&
        text.isRemovablePunctuationUnit(c) &&
        !(depth > 0 && (c == 0x2E || c == 0x3A)) &&
        text.punctuationSeparatesWords(
          s.codeUnitAt(i - 1),
          s.codeUnitAt(i + 1),
        );
    out.write(separates ? ' ' : s[i]);
  }
  return out.toString();
}

/// ההבדלים המכוונים, לשמירת מספר המילים: מקף, פסק עומד ופיסוק בין אותיות נשארים
/// (הקורא הופך אותם לרווח). מצמד בלתי נראה מוסר משני הצדדים, כמו בהעתקה.
String _withoutIntended(String fixed, TextDisplayProfile p) {
  var s = withoutDivineNameJoiners(fixed);
  if (p.removeTeamim) s = s.replaceAll('־', ' ');
  if (p.removePunctuation) s = _separated(s);
  return _norm(s)
      .split(' ')
      .where((w) => !(p.removeTeamim && (w == '׀' || w == '|')))
      .join(' ');
}

String _reader(_Line l, TextDisplayProfile p) {
  final shown = TextRendererService.processText(
    wrapDivineNameSpans(l.stored, l.spans),
    RenderSettings.fromProfile(p, formatParentheses: false),
  );
  return _norm(withoutDivineNameJoiners(html.parseFragment(shown).text ?? ''));
}

void main() {
  final profiles = [
    for (final nikud in MarkVisibility.values)
      for (final teamim in TeamimVisibility.values)
        for (final punctuation in MarkVisibility.values)
          for (final holyName in HolyNameDisplay.values)
            for (final divineNames in DivineNamesDisplay.values)
              TextDisplayProfile(
                nikud: nikud,
                teamim: teamim,
                punctuation: punctuation,
                holyName: holyName,
                divineNames: divineNames,
              ),
  ];

  for (final file in [
    'berakhot_source_lines.json',
    'tanakh_source_lines.json',
  ]) {
    test('עמוד קבוע מציג כמו הקורא הרגיל, לכל פרופיל ($file)', () {
      final mismatches = <String>[];
      for (final l in _lines(file)) {
        final runs = _runs(l.stored);
        final page = _page(runs);
        final names = {0: divineNameWords(l.stored, l.spans)};
        for (final p in profiles) {
          final shown = applyDafTextProfile(page, p, divineNames: names);
          final shownRuns = shown.elements.single.runs;
          for (var r = 0; r < runs.length; r++) {
            expect(
              wordRanges(shownRuns[r].text).length,
              wordRanges(runs[r].text).length,
              reason: '"${runs[r].text}" -> "${shownRuns[r].text}"',
            );
          }
          final fixed = _withoutIntended(
            shownRuns.map((r) => r.text).join(),
            p,
          );
          if (fixed != _reader(l, p) && mismatches.length < 5) {
            mismatches.add('$p\n  F: $fixed\n  R: ${_reader(l, p)}');
          }
        }
      }
      expect(mismatches, isEmpty);
    });
  }
}
