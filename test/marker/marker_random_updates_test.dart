// The marker under the same random updates as the notes and the plugins, see
// random_updates_run.dart for a longer run.
import 'dart:convert';

import 'package:flutter/material.dart' show Brightness;
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/models/marker_palette.dart';
import 'package:otzaria/marker/services/marker_paint.dart';
import 'package:otzaria/marker/services/marker_relocate.dart';

import '../book_common/text_anchor/random_updates_model.dart';
import '../book_common/text_anchor/random_updates_run.dart';
import 'marker_test_helpers.dart';

void main() => testRandomUpdates([
  MarkerConsumer.new,
  ImportedMarkerConsumer.new,
]);

class MarkerConsumer extends Consumer {
  @override
  String get name => 'marker';
  List<MarkerSegment> segments = [], _neighbor = [];

  @override
  String get record => 'm1';

  @override
  String get kept => jsonEncode([for (final s in segments) saved(s)]);

  Map<String, Object?> saved(MarkerSegment s) => {
    'section': s.originalSection,
    'range': s.originalRange.toJson(),
    'evidence': s.evidence?.encode(),
  };

  @override
  Future<void> restart() async => segments = [
    for (final s in segments) MarkerSegment.fromJson(s.toJson()),
  ];

  @override
  Future<bool> create(Doc doc, Target t) async {
    segments = [];
    for (final id in t.paraIds) {
      final i = doc.indexOf(id);
      final g = doc.paras[i].g;
      final chosen = [
        for (var k = 0; k < g.length; k++)
          if (t.ids.contains(g[k].id)) k,
      ];
      if (chosen.isEmpty) continue;
      segments.add(
        MarkerSegment(
          sectionIndex: i,
          range: sourceAnchor(doc.paras[i].text, chosen.first, chosen.last + 1),
        ),
      );
    }
    if (segments.isEmpty) return false;
    // the mark, and a second one on the first word of the same paragraph
    final first = segments.first.sectionIndex;
    final word = doc.paras[first].g.takeWhile((x) => x.c != ' ').length;
    _neighbor = [
      MarkerSegment(
        sectionIndex: first,
        range: sourceAnchor(doc.paras[first].text, 0, word),
      ),
    ];
    // what the app does right after a mark: check it against the whole book
    _relocate(doc);
    return true;
  }

  void _relocate(Doc doc) {
    final paragraphs = MarkerParagraphs(doc.lines);
    segments = relocateMarkerSegments(segments, paragraphs) ?? segments;
    _neighbor = relocateMarkerSegments(_neighbor, paragraphs) ?? _neighbor;
  }

  /// the mark that a click on each grapheme opens
  Map<int, Set<String>> _clicks(Doc doc) {
    final marks = [
      highlightFor('m0', _neighbor, createdAt: DateTime.utc(2026)),
      highlightFor(record, segments, createdAt: DateTime.utc(2026, 2)),
    ];
    return {
      for (final (i, para) in doc.paras.indexed)
        for (final piece in markerSectionPaint(
          highlights: marks,
          sectionIndex: i,
          palette: MarkerPalette.defaults(),
          brightness: Brightness.light,
        ))
          for (
            var at = piece.range.start.grapheme;
            at < piece.range.end.grapheme;
            at++
          )
            para.g[at].id: {piece.highlightId},
    };
  }

  @override
  Future<Seen> see(Doc doc) async {
    _relocate(doc);
    final active = segments.every((s) => s.status == MarkerAnchorStatus.active);
    final painted = <int>{};
    if (active) {
      for (final s in segments) {
        final g = doc.paras[s.sectionIndex].g;
        for (var i = s.start; i < s.end; i++) {
          painted.add(g[i].id);
        }
      }
    }
    return Seen(
      painted: painted,
      clicks: _clicks(doc),
      navigatesTo: active ? doc.paras[segments.first.sectionIndex].id : null,
      located: active,
      status: segments.map((s) => s.status.name).toSet().join('+'),
    );
  }
}

/// A mark imported without evidence into a book that is as it was marked.
class ImportedMarkerConsumer extends MarkerConsumer {
  @override
  String get name => 'imported-marker';

  @override
  Future<bool> create(Doc doc, Target t) async {
    if (!await super.create(doc, t)) return false;
    segments = [
      for (final s in segments)
        MarkerSegment.fromJson(s.toJson()..remove('evidence')),
    ];
    return true;
  }

  /// what is learned on the way is not part of what was imported
  @override
  Map<String, Object?> saved(MarkerSegment s) =>
      super.saved(s)..remove('evidence');
}
