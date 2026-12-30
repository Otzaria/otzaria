// A synthetic book with ground truth kept outside the text. Every
// grapheme and paragraph has an identity that the code under test never sees.
import 'dart:convert';
import 'dart:math';

import 'package:characters/characters.dart';
import 'package:flutter/painting.dart';
import 'package:otzaria/book_common/text_anchor/paragraph_evidence.dart'
    show commonInOrder;
import 'package:otzaria/book_common/text_anchor/range_anchor_locator.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/services/personal_notes_service.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/plugins/models/plugin_highlight.dart';
import 'package:otzaria/plugins/models/plugin_reader_selection.dart';
import 'package:otzaria/plugins/services/plugin_highlight_registry.dart';
import 'package:otzaria/plugins/services/reader_selection_service.dart';
import 'package:otzaria/text_book/utils/note_inline_render.dart';

int _nextId = 0;

class G {
  G(this.c) : id = _nextId++;
  G.same(this.id, this.c);
  final int id;
  final String c;
}

class Para {
  Para(this.g) : id = _nextId++;
  Para.same(this.id, this.g);
  factory Para.of(String text) => Para([for (final c in text.characters) G(c)]);
  final int id;
  final List<G> g;
  String get text => g.map((x) => x.c).join();

  /// the same text with new identities
  Para twin() => Para.of(text);
}

class Doc {
  Doc(this.paras);
  factory Doc.of(List<String> lines) =>
      Doc([for (final l in lines) Para.of(l)]);
  final List<Para> paras;
  Doc copy() => Doc([...paras]);
  List<String> get lines => [for (final p in paras) p.text];
  String get text => lines.join('\n');
  int indexOf(int paraId) => paras.indexWhere((p) => p.id == paraId);
}

/// What the user marked: identities only.
class Target {
  Target.words(Para para, int from, int to)
    : ids = [for (final x in para.g.sublist(from, to)) x.id],
      paraIds = [para.id];
  Target.lines(List<Para> paras)
    : ids = [
        for (final p in paras)
          for (final x in p.g) x.id,
      ],
      paraIds = [for (final p in paras) p.id],
      lines = true;
  final List<int> ids;
  final List<int> paraIds;
  bool lines = false;
}

class FakeNotesDb implements PersonalNotesDatabase {
  final rows = <String, PersonalNote>{};
  int writes = 0;

  @override
  Future<List<PersonalNote>> loadNotes(String bookId) async =>
      rows.values.where((n) => n.bookId == bookId).toList();
  @override
  Future<void> insertNote(PersonalNote n) async => rows[n.id] = n;
  @override
  Future<void> updateNoteContent(PersonalNote note, {NoteOwnership? owns}) =>
      updateNote(note);

  @override
  Future<void> updateNotePlace(PersonalNote note, {NoteOwnership? owns}) =>
      updateNote(note);

  @override
  Future<void> updateNote(PersonalNote n) async => rows[n.id] = n;
  @override
  Future<PersonalNote?> getNote(String id) async => rows[id];

  @override
  Future<Set<String>> updateNoteLocations(
    List<({PersonalNote was, PersonalNote now})> located,
  ) async {
    for (final (was: _, :now) in located) {
      rows[now.id] = now;
      writes++;
    }
    return const {};
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// What the user sees after an update.
class Seen {
  const Seen({
    required this.painted,
    this.clicks = const {},
    this.navigatesTo,
    this.located = false,
    this.estimated = false,
    this.status = '',
  });

  /// identities of the painted graphemes
  final Set<int> painted;

  /// the records that a click on a grapheme opens, by its identity: those of
  /// the mark under test and of a second mark next to it
  final Map<int, Set<String>> clicks;

  /// identity of the paragraph that opening the record from the list goes to
  final int? navigatesTo;
  final bool located;

  /// shown with an explanation that the place is not certain
  final bool estimated;
  final String status;
}

abstract class Consumer {
  String get name;

  /// the id of the record under test
  String get record;

  /// false when the consumer cannot represent [target]
  Future<bool> create(Doc doc, Target target);
  Future<Seen> see(Doc doc);

  /// the part of the saved record that an update must never change
  String get kept;

  /// false when the book changed before this version saw it: nothing can tell,
  /// so what is shown is only counted
  bool get provable => true;

  /// nothing kept in memory survives
  Future<void> restart() async {}
  void dispose() {}
}

PluginTextRangeAnchor sourceAnchor(String line, int from, int to) =>
    const ReaderSelectionService().buildRangeAnchor(
      text: line,
      startGrapheme: from,
      endGrapheme: to,
      layer: 'source',
      sourceTextHash: RangeAnchorText.hashOf(line),
    )!;

final _noteLink = RegExp(
  r'<a href="(otzaria://note\?[^"]*)"[^>]*>(.*?)</a>',
  dotAll: true,
);

class NoteConsumer extends Consumer {
  @override
  String get name => 'note';
  final db = FakeNotesDb();
  late PersonalNotesService service = PersonalNotesService(
    database: db,
    random: Random(1),
  );
  static const book = 'ספר בדיקה';

  @override
  Future<void> restart() async =>
      service = PersonalNotesService(database: db, random: Random(2));

  @override
  Future<bool> create(Doc doc, Target t) async {
    final first = doc.indexOf(t.paraIds.first);
    final last = doc.indexOf(t.paraIds.last);
    final para = doc.paras[first];
    final from = para.g.indexWhere((x) => x.id == t.ids.first);
    final before = para.g.take(from).map((x) => x.c).join();
    final text = para.g.skip(from).take(t.ids.length).map((x) => x.c).join();
    try {
      final note = await service.createNote(
        bookId: book,
        bookContent: doc.text,
        lineNumber: first + 1,
        endLineNumber: last > first ? last + 1 : null,
        content: 'תוכן',
        contentPlain: 'תוכן',
        contentFormat: PersonalNoteContentFormat.plain,
        tags: const ['תג'],
        selectedText: t.lines ? null : text,
        requireWordAnchor: !t.lines,
        sourceSelectedText: t.lines ? null : text,
        sourceSelectionOffset: t.lines ? null : before.length,
      );
      record = note.id;
    } on ArgumentError {
      return false;
    }
    await _addNeighbor(doc, t);
    return true;
  }

  PersonalNote get note => db.rows[record]!;

  @override
  late final String record;

  /// A second note in the marked paragraph, on its first word: a click on the
  /// mark has to open the right record and not only one record.
  Future<void> _addNeighbor(Doc doc, Target t) async {
    final line = doc.indexOf(t.paraIds.first);
    final word = doc.paras[line].text.split(' ').first;
    try {
      await service.createNote(
        bookId: book,
        bookContent: doc.text,
        lineNumber: line + 1,
        content: 'שכנה',
        contentPlain: 'שכנה',
        contentFormat: PersonalNoteContentFormat.plain,
        selectedText: word,
        requireWordAnchor: true,
        sourceSelectedText: word,
        sourceSelectionOffset: 0,
      );
    } on ArgumentError {
      // a word that has no letters
    }
  }

  static const _place = {
    'lineNumber',
    'endLineNumber',
    'lastKnownLineNumber',
    'status',
  };

  @override
  String get kept => jsonEncode({
    for (final MapEntry(:key, :value) in note.toJson().entries)
      if (!_place.contains(key)) key: value,
  });

  @override
  Future<Seen> see(Doc doc) async {
    final notes = await service.loadNotes(bookId: book, bookContent: doc.text);
    final note = notes.singleWhere((n) => n.id == record);
    final clicks = _links(doc, notes);
    return Seen(
      painted: _links(doc, [note]).keys.toSet(),
      clicks: {
        for (final MapEntry(:key, value: url) in clicks.entries)
          key: {for (final n in personalNotesForPreview(url, notes)) n.id},
      },
      navigatesTo: note.hasLocation && note.lineNumber! <= doc.paras.length
          ? doc.paras[note.lineNumber! - 1].id
          : null,
      located: note.hasLocation,
      estimated: note.isPlaceEstimated,
      status: note.withheld?.name ?? note.status.name,
    );
  }

  /// the link that is painted on each grapheme when [notes] are shown
  static Map<int, String> _links(Doc doc, List<PersonalNote> notes) {
    final links = <int, String>{};
    for (final (i, line) in doc.lines.indexed) {
      final html = buildAnnotatedLineHtml(
        rawLine: line,
        sourceLine: line,
        sourceLines: [line],
        notesForLine: [
          for (final note in notes)
            if (note.coversLine(i + 1)) note,
        ],
        lineIndex0: i,
        underlineColor: const Color(0xff000000),
      );
      var at = 0;
      // plain lines: everything outside the note links is the text itself
      html.splitMapJoin(
        _noteLink,
        onMatch: (m) {
          for (final _ in m[2]!.characters) {
            links[doc.paras[i].g[at++].id] = m[1]!.replaceAll('&amp;', '&');
          }
          return '';
        },
        onNonMatch: (text) {
          at += text.characters.length;
          return '';
        },
      );
    }
    return links;
  }
}

/// A note saved by a version that kept no evidence. [seen] is whether the book
/// was opened in this version before it changed.
class LegacyNoteConsumer extends NoteConsumer {
  LegacyNoteConsumer({required this.seen});
  final bool seen;
  bool _opened = false;

  @override
  String get name => seen ? 'old-note' : 'old-note-late';

  @override
  bool get provable => seen;

  @override
  Future<bool> create(Doc doc, Target t) async {
    if (!await super.create(doc, t)) return false;
    for (final note in [...db.rows.values]) {
      db.rows[note.id] = note.withoutEvidence();
    }
    return true;
  }

  /// what is learned on the way is not part of what the old version saved, and
  /// never replaces the line that it saved
  @override
  String get kept => jsonEncode({
    ...(jsonDecode(super.kept) as Map)..remove('anchorEvidence'),
    'savedLine':
        note.evidence?.origin ??
        (note.lineNumber ?? note.lastKnownLineNumber)! - 1,
  });

  @override
  Future<Seen> see(Doc doc) async {
    final saved = {...db.rows};
    final result = await super.see(doc);
    if (!_opened && !seen) db.rows.addAll(saved);
    _opened = true;
    return result;
  }
}

class PluginConsumer extends Consumer {
  @override
  String get name => 'plugin';
  static int _n = 0;
  final owner = 'qa.plugin.${_n++}';
  final registry = PluginHighlightRegistry.instance;
  static const book = 'ספר תוסף';
  int section = 0;
  late Map<String, dynamic> stored, _neighbor;

  List<PluginHighlight> _saved() =>
      registry.getHighlights(ownerPluginId: owner, includeStale: true);

  @override
  void dispose() => registry.removePlugin(owner);

  @override
  String get kept {
    final highlight = _saved().singleWhere((h) => h.highlightId == record);
    return jsonEncode(
      (highlight.savedRange ?? highlight.range).toJson()
        ..removeWhere((key, _) => key.endsWith('WordIndex')),
    );
  }

  @override
  Future<void> restart() async {
    // the plugin keeps its own record and registers it again
    registry.removePlugin(owner);
    _register();
  }

  @override
  String get record => 'h1';

  /// the mark, and a second one on the first word of the same section
  void _register() {
    for (final (id, range) in [(record, stored), ('h2', _neighbor)]) {
      registry.setHighlight(
        ownerPluginId: owner,
        payload: {
          'highlightId': id,
          'bookId': book,
          'sectionIndex': section,
          'range': range,
          'style': {'backgroundColor': '#ffff00'},
        },
      );
    }
  }

  @override
  Future<bool> create(Doc doc, Target t) async {
    if (t.paraIds.length > 1) return false;
    section = doc.indexOf(t.paraIds.single);
    final para = doc.paras[section];
    if (para.g.isEmpty) return false;
    final from = para.g.indexWhere((x) => x.id == t.ids.first);
    stored = sourceAnchor(para.text, from, from + t.ids.length).toJson();
    final word = para.g.takeWhile((x) => x.c != ' ').length;
    _neighbor = sourceAnchor(para.text, 0, word).toJson();
    _register();
    return true;
  }

  @override
  Future<Seen> see(Doc doc) async {
    if (section < doc.paras.length) {
      registry.reanchorSection(
        bookId: book,
        sectionIndex: section,
        sourceText: doc.paras[section].text,
      );
    }
    final mark = _saved().singleWhere((h) => h.highlightId == record);
    final here = section < doc.paras.length ? doc.paras[section] : null;
    final clicks = <int, Set<String>>{};
    if (here != null) {
      for (final h in registry.getAllHighlights(
        bookId: book,
        sectionIndex: section,
      )) {
        if (h.ownerPluginId != owner) continue;
        for (var i = h.range.start.grapheme; i < h.range.end.grapheme; i++) {
          if (i < here.g.length) {
            (clicks[here.g[i].id] ??= {}).add(h.highlightId);
          }
        }
      }
    }
    final active = mark.status == 'active';
    return Seen(
      painted: {
        if (active && here != null)
          for (final x in here.g.indexed)
            if (x.$1 >= mark.range.start.grapheme &&
                x.$1 < mark.range.end.grapheme)
              x.$2.id,
      },
      clicks: clicks,
      navigatesTo: active ? here?.id : null,
      located: active,
      status: mark.status,
    );
  }
}

/// How what is seen compares with what was marked: the painted text, then the
/// paragraph that the list opens, then the record that a click opens.
enum Verdict {
  exact,

  /// nothing painted, and the marked text itself is gone or was cut
  hiddenGone,

  /// nothing painted: the marked text is whole somewhere, and what is left
  /// around it does not single that place out
  hiddenDoubt,

  /// nothing painted although unchanged evidence points to one place
  missed,
  wrongTarget,
  tooWide,

  /// part of what is left of the marked text, or a group that lost a member
  tooNarrow,

  /// painted on a copy: more of the saved surroundings are around it than
  /// around the original, or the original is gone. No reader of the text alone
  /// can know, but the user still sees the mark on the copy
  indistinguishable,

  /// painted on a copy although the original is at least as well surrounded
  wrongCopy,

  /// the list points to a paragraph that is not the original
  wrongLine,

  /// painted and not clickable, or clickable and not painted
  wrongClick,

  /// the consumer has no way to represent this (a plugin mark lives in one
  /// section of the book)
  unsupported,
}

const int kContext = 24;

/// The text around the target, with the paragraph's edges visible.
String? _signature(Doc doc, Target t) {
  if (t.lines) {
    final at = [for (final id in t.paraIds) doc.indexOf(id)];
    if (at.any((i) => i < 0)) return null;
    for (var k = 1; k < at.length; k++) {
      if (at[k] != at[k - 1] + 1) return null;
    }
    // every marked grapheme is there and nothing was added
    final now = [
      for (final i in at)
        for (final x in doc.paras[i].g) x.id,
    ];
    if (now.length != t.ids.length) return null;
    for (var k = 0; k < now.length; k++) {
      if (now[k] != t.ids[k]) return null;
    }
    return '\n${[for (final i in at) doc.paras[i].text].join('\n')}\n';
  }
  for (final p in doc.paras) {
    final from = p.g.indexWhere((x) => x.id == t.ids.first);
    if (from < 0) continue;
    if (from + t.ids.length > p.g.length) return null;
    for (var k = 0; k < t.ids.length; k++) {
      if (p.g[from + k].id != t.ids[k]) return null;
    }
    final to = from + t.ids.length;
    final a = max(0, from - kContext), b = min(p.g.length, to + kContext);
    return '${a == 0 ? '\n' : ''}'
        '${p.g.sublist(a, b).map((x) => x.c).join()}'
        '${b == p.g.length ? '\n' : ''}';
  }
  return null;
}

int _count(String text, String part) {
  var n = 0;
  for (var at = text.indexOf(part); at >= 0; at = text.indexOf(part, at + 1)) {
    n++;
  }
  return n;
}

int? homeOf(Doc doc, Target t) {
  for (var i = 0; i < doc.paras.length; i++) {
    if (doc.paras[i].g.any((x) => x.id == t.ids.first)) return i;
  }
  return null;
}

/// Whether unchanged evidence singles out the original place: decided from the
/// identities, not from the code under test.
bool recoverable(Doc was, Doc now, Target t, {required bool plugin}) {
  final before = _signature(was, t), after = _signature(now, t);
  if (before == null || before != after) return false;
  final home = homeOf(was, t)!, here = homeOf(now, t)!;
  if (plugin) {
    return home == here && _count('\n${now.paras[here].text}\n', after!) == 1;
  }
  // the paragraph itself was edited and nothing around it is left: the sentence
  // alone can be a quotation, and the report asks to hold back (T16)
  final near = <String>{
    for (var i = max(0, home - 3); i < min(was.paras.length, home + 4); i++)
      if (i != home) was.paras[i].text,
  }..remove('');
  final around3 = [
    for (var i = max(0, here - 3); i < min(now.paras.length, here + 4); i++)
      if (i != here) now.paras[i].text,
  ];
  if (!t.lines &&
      now.paras[here].text != was.paras[home].text &&
      !around3.any(near.contains)) {
    return false;
  }
  final wasBook = '\n${was.text}\n', nowBook = '\n${now.text}\n';
  if (_count(wasBook, before) == 1 && _count(nowBook, after!) == 1) return true;
  // several alike: only the neighbours can tell, and only when the nearest
  // ones are still there and no other copy sits between the same ones
  final span = t.lines ? t.paraIds.length : 1;
  String around(Doc d, int first) => neighbours(d, first, span);
  final mine = around(was, home);
  if (around(now, here) != mine) return false;
  var alike = 0;
  for (var i = 0; i + span <= now.paras.length; i++) {
    final block =
        '\n${[
          for (var k = i; k < i + span; k++) now.paras[k].text,
        ].join('\n')}\n';
    if (block.contains(after!) && around(now, i) == mine) alike++;
  }
  return alike == 1 &&
      _count('\n${now.paras[here].text}\n', t.lines ? after! : after!) <= 1;
}

Verdict judge(
  Doc was,
  Doc now,
  Target t,
  Seen seen, {
  required String record,
  required bool plugin,
}) {
  final paint = judgePaint(was, now, t, seen, plugin: plugin);
  // a wrong place is reported as such, whatever opens from it
  if (isWrong(paint) || paint == Verdict.unsupported) return paint;
  final open = judgeOpen(was, now, t, seen, plugin: plugin);
  if (open != Verdict.exact) return open;
  return clicksRight(seen, record) ? paint : Verdict.wrongClick;
}

/// painted, or pointed to, somewhere that is not the marked text
bool isWrong(Verdict verdict) => switch (verdict) {
  Verdict.wrongTarget ||
  Verdict.wrongCopy ||
  Verdict.tooWide ||
  Verdict.tooNarrow ||
  Verdict.wrongLine ||
  Verdict.wrongClick => true,
  _ => false,
};

/// A click anywhere on the painted text opens [record], by its id, and a click
/// on any other text, that of another mark too, does not.
bool clicksRight(Seen seen, String record) =>
    seen.painted.every((id) => seen.clicks[id]?.contains(record) ?? false) &&
    seen.clicks.entries.every(
      (click) =>
          seen.painted.contains(click.key) || !click.value.contains(record),
    );

/// What the list opens: exact, or a paragraph that is not the original. When
/// nothing is painted and that paragraph has more of the saved surroundings and
/// text than what is left of the original, the text alone cannot tell.
Verdict judgeOpen(
  Doc was,
  Doc now,
  Target t,
  Seen seen, {
  required bool plugin,
}) => opensRight(was, now, t, seen)
    ? Verdict.exact
    : seen.painted.isEmpty &&
          !plugin &&
          looksOriginal(was, now, t, now.indexOf(seen.navigatesTo!))
    ? Verdict.indistinguishable
    : Verdict.wrongLine;

/// Opening the record from the list goes to the first painted paragraph, or to
/// what is left of the original one when nothing is painted.
bool opensRight(Doc was, Doc now, Target t, Seen seen) {
  final to = seen.navigatesTo;
  if (seen.painted.isNotEmpty) {
    final first = now.paras.indexWhere(
      (p) => p.g.any((x) => seen.painted.contains(x.id)),
    );
    return to == now.paras[first].id;
  }
  if (to == null || t.paraIds.contains(to)) return true;
  // a split leaves part of the paragraph under a new identity
  final original = {
    for (final id in t.paraIds)
      ...was.paras[was.indexOf(id)].g.map((x) => x.id),
  };
  return now.paras[now.indexOf(to)].g.any((x) => original.contains(x.id));
}

Verdict judgePaint(
  Doc was,
  Doc now,
  Target t,
  Seen seen, {
  required bool plugin,
}) {
  final verdict = _judgePaint(was, now, t, seen, plugin: plugin);
  if (!isWrong(verdict)) return verdict;
  if (_readsAs(was, now, t, seen.painted)) return Verdict.indistinguishable;
  return _copyOf(was, now, t, seen, plugin: plugin) ?? verdict;
}

/// What painting a copy of the marked paragraphs means; null when the painted
/// text is not such a copy.
Verdict? _copyOf(
  Doc was,
  Doc now,
  Target t,
  Seen seen, {
  required bool plugin,
}) {
  final home = homeOf(was, t)!, here = homeOf(now, t);
  final span = t.paraIds.length;
  // the places among the letters: marks and punctuation can change
  List<(int, int)> places(Doc doc, int from, bool Function(int id) of) => [
    for (var k = 0; k < span; k++)
      for (final (at, x)
          in doc.paras[from + k].g.where((x) => _letter.hasMatch(x.c)).indexed)
        if (of(x.id)) (k, at),
  ];
  final marked = places(was, home, t.ids.contains);
  final all = lettersOf([
    for (final p in now.paras) ...p.g,
  ], seen.painted.contains).length;
  for (var i = 0; i + span <= now.paras.length; i++) {
    final painted = places(now, i, seen.painted.contains);
    if (painted.isEmpty || painted.length != all) continue;
    bool copies(Doc doc, int from) =>
        from + span <= doc.paras.length &&
        [
          for (var k = 0; k < span; k++)
            lettersOf(now.paras[i + k].g) == lettersOf(doc.paras[from + k].g),
        ].every((same) => same);
    final asWas = copies(was, home);
    // marked words can be copied with a paragraph that was edited before that
    final words =
        !t.lines &&
        lettersOf(was.paras[home].g, t.ids.contains) ==
            lettersOf(now.paras[i].g, seen.painted.contains);
    if (!asWas && !words && !(here != null && copies(now, here))) return null;
    if (plugin) {
      // all that a plugin mark has is the text of its section, and the original
      // with this text there would be marked in the same place
      final (where, text) = asWas ? (home, was) : (here ?? -1, now);
      final own = where < 0 ? marked : places(text, where, t.ids.contains);
      return where >= 0 &&
              painted.map((p) => p.$2).join(',') ==
                  own.map((p) => p.$2).join(',')
          ? Verdict.indistinguishable
          : Verdict.wrongCopy;
    }
    return looksOriginal(was, now, t, i)
        ? Verdict.indistinguishable
        : Verdict.wrongCopy;
  }
  return null;
}

/// The text alone says that the marked paragraphs are the ones at [place]: no
/// text of the original is left; or both paragraphs that were next to it are
/// next to [place] and not next to the original; or more of what was around it
/// is around [place]; or more of its text is there.
bool looksOriginal(Doc was, Doc now, Target t, int place) {
  final original =
      homeOf(now, t) ??
      now.paras.indexWhere(
        (p) => t.paraIds.contains(p.id) && p.text.trim().isNotEmpty,
      );
  if (original < 0) return true;
  final home = homeOf(was, t)!, span = t.paraIds.length;
  bool between(int at) =>
      neighbours(now, at, span) == neighbours(was, home, span);
  if (between(place) != between(original)) return between(place);
  final here = surroundings(was, home, now, original, span);
  final there = surroundings(was, home, now, place, span);
  if (here != there) return there > here;
  int kept(int at) => at + span > now.paras.length
      ? 0
      : [
          for (var k = 0; k < span; k++)
            commonInOrder(
              lettersOf(was.paras[home + k].g).split(''),
              lettersOf(now.paras[at + k].g).split(''),
            ),
        ].reduce((a, b) => a + b);
  return kept(place) > kept(original);
}

final _letter = RegExp('[א-ת]');

/// The letters of [g], or only of the graphemes that [of] accepts.
String lettersOf(List<G> g, [bool Function(int id)? of]) => [
  for (final x in g)
    if (of == null || of(x.id)) _letter.stringMatch(x.c) ?? '',
].join();

/// How many of the three nearest paragraphs with text on each side of [home] in
/// [was] are still around [place] in [now], in their order.
int surroundings(Doc was, int home, Doc now, int place, int span) {
  List<String> near(Doc doc, int from, int step, int count) {
    final result = <String>[];
    for (var i = from; result.length < count; i += step) {
      if (i < 0 || i >= doc.paras.length) {
        result.add('\u0000');
        break;
      }
      final text = doc.paras[i].text;
      if (text.trim().isNotEmpty) result.add(text);
    }
    return result;
  }

  int side(int of, int at, int step) {
    final saved = near(was, of, step, 3), found = near(now, at, step, 5);
    var from = 0, kept = 0;
    for (final text in saved) {
      final i = found.indexOf(text, from);
      if (i < 0) continue;
      kept++;
      from = i + 1;
    }
    return kept;
  }

  return side(home - 1, place - 1, -1) + side(home + span, place + span, 1);
}

/// The marked paragraph as it was and as it is read equally well when the
/// painted letters are the marked ones: no longer common reading exists. So it
/// is when one of two words that stand together was added or deleted.
bool _readsAs(Doc was, Doc now, Target t, Set<int> painted) {
  if (t.lines) return false;
  final original = was.paras[was.indexOf(t.paraIds.single)].g;
  final here = now.paras.where((p) => p.g.any((x) => painted.contains(x.id)));
  // a copy of the paragraph is judged by what is around it
  if (here.length != 1 ||
      !here.single.g.any((x) => original.any((y) => y.id == x.id))) {
    return false;
  }
  List<(int, String)> letters(List<G> g) => [
    for (final x in g)
      if (_letter.stringMatch(x.c) case final c?) (x.id, c),
  ];
  final a = letters(original), b = letters(here.single.g);
  int first(List<(int, String)> text, Iterable<int> ids) =>
      text.indexWhere((x) => ids.contains(x.$1));
  int last(List<(int, String)> text, Iterable<int> ids) =>
      text.lastIndexWhere((x) => ids.contains(x.$1));
  final af = first(a, t.ids), al = last(a, t.ids);
  final bf = first(b, painted), bl = last(b, painted);
  String text(List<(int, String)> from, [int? start, int? end]) =>
      from.sublist(start ?? 0, end).map((x) => x.$2).join();
  if (af < 0 || bf < 0 || text(a, af, al + 1) != text(b, bf, bl + 1)) {
    return false;
  }
  int common(String x, String y) => commonInOrder(x.split(''), y.split(''));
  return common(text(a, 0, af), text(b, 0, bf)) +
          (al - af + 1) +
          common(text(a, al + 1), text(b, bl + 1)) ==
      common(text(a), text(b));
}

/// The nearest paragraphs with text on both sides.
String neighbours(Doc d, int first, int span) {
  String near(int from, int step) {
    for (var i = from; i >= 0 && i < d.paras.length; i += step) {
      if (d.paras[i].text.trim().isNotEmpty) return d.paras[i].text;
    }
    return '\u0000';
  }

  return '${near(first - 1, -1)}\n\n${near(first + span, 1)}';
}

Verdict _judgePaint(
  Doc was,
  Doc now,
  Target t,
  Seen seen, {
  required bool plugin,
}) {
  final marked = t.ids.toSet();
  if (seen.painted.isEmpty) {
    if (plugin && homeOf(was, t) != homeOf(now, t)) return Verdict.unsupported;
    if (recoverable(was, now, t, plugin: plugin)) return Verdict.missed;
    return _signature(now, t) == null
        ? Verdict.hiddenGone
        : Verdict.hiddenDoubt;
  }
  if (seen.painted.intersection(marked).isEmpty) return Verdict.wrongTarget;
  final foreign = seen.painted.difference(marked);
  // a line note follows the paragraph, with whatever was added inside it
  if (t.lines
      ? foreign.any(
          (id) => !now.paras.any(
            (p) => t.paraIds.contains(p.id) && p.g.any((x) => x.id == id),
          ),
        )
      : foreign.isNotEmpty) {
    return Verdict.tooWide;
  }
  final present = {
    for (final p in now.paras)
      for (final x in p.g)
        if (marked.contains(x.id)) x.id,
  };
  // a group is whole while each member is there, next to each other and in
  // order, or all of its text is
  if (t.lines && present.length < marked.length) {
    final at = [
      for (final id in t.paraIds)
        if (was.paras[was.indexOf(id)].g.isNotEmpty) now.indexOf(id),
    ];
    for (final (k, i) in at.indexed) {
      if (i < 0 || k > 0 && i <= at[k - 1]) return Verdict.tooNarrow;
    }
  }
  return seen.painted.containsAll(present) ? Verdict.exact : Verdict.tooNarrow;
}
