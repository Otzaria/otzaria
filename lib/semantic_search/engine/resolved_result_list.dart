import 'dart:math' as math;

import 'package:collection/collection.dart' show mergeSort;
import 'package:otzaria/semantic_search/engine/vector_line_resolver.dart';
import 'package:otzaria_search/semantic_search.dart';

/// שורה במסד שתוצאה מצביעה עליה.
typedef ShownLine = ({int book, int line, int id});

/// תוצאה שכל שורה בה קיימת במסד ומחזיקה את הטקסט שנמצא.
class ShownHit {
  const ShownHit({
    required this.at,
    required this.source,
    required this.score,
    required this.window,
    this.lexicalScore,
    this.semanticScore,
    this.count = 1,
    this.merged = const [],
  });

  final ShownLine at;
  final HybridSource source;
  final double score;
  final double? lexicalScore, semanticScore;
  final int window;

  /// כמה שורות התוצאה מייצגת, כולל עצמה.
  final int count;
  final List<ShownLine> merged;
}

/// עמוד מהרשימה, עם נתוני העמוד האחרון שהמנוע החזיר ([engine]).
typedef ShownPage = ({
  List<ShownHit> hits,
  HybridSearchResult engine,
  int total,
  int? groupCount,
  bool hasMore,
});

/// הרשימה המדורגת של חיפוש אחד, אחרי שכל שורה אומתה מול המסד.
///
/// המנוע מונה שורות לפי גרסת הסט. שורה שהטקסט שלה זז מוצגת במקומה החדש, ושורה
/// שהטקסט שלה נעלם מדולגת והעמוד מושלם מהמשך הרשימה.
class ResolvedResultList {
  ResolvedResultList({
    required this.resolve,
    required this.grouping,
    this.ranks,
    this.foundational = const {},
    List<({int place, ShownLine line})> personal = const [],
    List<ShownHit> shown = const [],
  }) : _shown = [...shown],
       _kept = {
         for (final hit in shown)
           for (final at in [hit.at, ...hit.merged]) (at.book, at.line),
       },
       _personal = [
         for (final (:place, :line) in personal)
           ShownHit(
             at: line,
             source: HybridSource.lexical,
             score: 1 / (_rankOffset + place + 1),
             window: 0,
           ),
       ];

  final Future<List<ResolvedPlace>> Function(List<HitPlace> places) resolve;
  final HybridGrouping grouping;

  /// המקום של כל ספר, כשהרשימה לפי סדר הספרים; `null` כשהיא לפי הציון.
  final Map<int, int>? ranks;

  /// ספרי היסוד, שמקבלים קדימות קלה בדירוג; ריק כשהסדר אינו לפי רלוונטיות.
  final Set<int> foundational;

  /// שורות מספרים אישיים, שהמנוע אינו כולל ברשימה המשולבת. מקומן ברשימה לפי
  /// אותה נוסחה של המנוע, ובסדר ספרים לפי [ranks].
  final List<ShownHit> _personal;
  int _placed = 0;
  double _lowest = double.infinity;

  /// בראש — מה שהוצג לפני שהדירוג השתנה; הוא נשאר במקומו.
  final List<ShownHit> _shown;

  /// השורות שהוצגו לפני שהדירוג השתנה, ואלה מהן שהמנוע החזיר שוב.
  final Set<(int, int)> _kept;
  final _again = <(int, int)>{};

  /// תוצאות שנקראו ועוד לא שובצו, לפי הציון.
  var _waiting = <ShownHit>[];
  late final _lines = {..._kept};
  int _read = 0;

  /// הפער בין מה שהמנוע מנה למה שמוצג.
  int _hiddenGroups = 0, _hiddenLines = 0;
  HybridSearchResult? _last;
  Future<void> _turn = Future.value();

  /// התוצאות שהוצגו לפני המקום [offset].
  List<ShownHit> shownBefore(int offset) => _shown.take(offset).toList();

  /// העמוד שמתחיל ב-[offset], במניין התוצאות המוצגות. [fetch] קורא מהמנוע,
  /// במניין שלו. קריאות מקבילות מחכות זו לזו.
  Future<ShownPage> page(
    int offset,
    int k,
    Future<HybridSearchResult> Function(int offset, int k) fetch,
  ) {
    final page = _turn.then((_) => _page(offset, k, fetch));
    _turn = page.then((_) {}, onError: (_) {});
    return page;
  }

  Future<ShownPage> _page(
    int offset,
    int k,
    Future<HybridSearchResult> Function(int offset, int k) fetch,
  ) async {
    final end = offset + k;
    // ספר יסוד מהמשך הרשימה יכול לעלות לעמוד הזה, ולכן קוראים גם אותו.
    final ahead = foundational.isEmpty ? end : 2 * end + 5;
    int missing() => ahead - _shown.length - _waiting.length;
    while (_last == null ||
        _shown.length < end && missing() > 0 && _last!.hasMore) {
      // אחרי עמוד שנשמטו ממנו תוצאות משלימים במנות, ולא תוצאה בכל פעם.
      final page = await fetch(
        _read,
        _last == null
            ? math.max(1, missing() + _shown.length)
            : math.max(_refill, missing()),
      );
      final found = await _verified(page.hits);
      _read += page.hits.length;
      _last = page;
      if (page.hits.isNotEmpty) _lowest = page.hits.last.score;
      _addInOrder(found, all: !page.hasMore || page.hits.isEmpty);
      if (page.hits.isEmpty) break;
    }
    if (_shown.length < end) {
      if (ranks == null) mergeSort(_waiting, compare: _byScore);
      final next = math.min(end - _shown.length, _waiting.length);
      _shown.addAll(_waiting.take(next));
      _waiting = _waiting.sublist(next);
    }
    final last = _last!;
    final groups = last.groupCount;
    return (
      hits: offset >= _shown.length
          ? const <ShownHit>[]
          : _shown.sublist(offset, end < _shown.length ? end : null),
      engine: last,
      total: last.total - _hiddenLines + _personal.length,
      groupCount: groups == null
          ? null
          : groups - _hiddenGroups + _personal.length,
      hasMore:
          end < _shown.length + _waiting.length ||
          last.hasMore && last.hits.isNotEmpty,
    );
  }

  /// מצרף את [found], ואת השורות האישיות שמקומן לפני מה שעוד לא נקרא מהמנוע.
  void _addInOrder(List<ShownHit> found, {required bool all}) {
    final ranks = this.ranks;
    if (ranks == null) {
      _waiting.addAll(found);
      _addPersonal((hit) => all || hit.score > _lowest);
      return;
    }
    int? rank(ShownHit hit) => ranks[hit.at.book];
    for (final hit in found) {
      if (rank(hit) case final place?) {
        _addPersonal((mine) => (rank(mine) ?? place) < place);
      }
      _waiting.add(hit);
    }
    if (all) _addPersonal((_) => true);
  }

  void _addPersonal(bool Function(ShownHit hit) isNext) {
    while (_placed < _personal.length && isNext(_personal[_placed])) {
      final hit = _personal[_placed++];
      if (_lines.add((hit.at.book, hit.at.line))) _waiting.add(hit);
    }
  }

  static const _refill = 10;

  /// הקבוע של נוסחת הדירוג של המנוע: `1 / (60 + מקום)`.
  static const _rankOffset = 60;
  static const _foundationalBonus = 0.002;

  /// הטוב קודם; בציון שווה ספר היסוד קודם, ואחריו הסדר של המנוע.
  int _byScore(ShownHit a, ShownHit b) {
    final byScore = b.score.compareTo(a.score);
    if (byScore != 0) return byScore;
    int rank(ShownHit hit) => foundational.contains(hit.at.book) ? 0 : 1;
    return rank(a) - rank(b);
  }

  Future<List<ShownHit>> _verified(List<HybridHit> hits) async {
    // שורה שנמצאה במילים בלבד ובלי שורות מאוחדות כבר מצביעה על המסד.
    bool isAsked(HybridHit hit) =>
        hit.source != HybridSource.lexical || hit.merged.isNotEmpty;
    final places = <HitPlace>[
      for (final hit in hits)
        if (isAsked(hit)) ...[
          (
            book: hit.bookId,
            line: hit.lineIndex,
            window: hit.source == HybridSource.lexical ? null : hit.window ?? 0,
          ),
          for (final m in hit.merged)
            (book: m.bookId, line: m.lineIndex, window: m.window),
        ],
    ];
    final resolved = places.isEmpty
        ? const <ResolvedPlace>[]
        : await resolve(places);
    final out = <ShownHit>[];
    var at = 0;
    for (final hit in hits) {
      final next = isAsked(hit) ? at + 1 + hit.merged.length : at;
      final before = _again.length;
      final groups = _grouped(
        _members(
          hit,
          next == at
              ? const [(here: null, match: null)]
              : resolved.sublist(at, next),
        ),
      );
      at = next;
      final again = _again.length - before;
      _hiddenGroups += (again > 0 ? 0 : 1) - groups.length;
      var named = 0;
      for (final group in groups) {
        named += group.length;
      }
      final lost = 1 + hit.merged.length - named;
      _hiddenLines += lost - again;
      for (final (i, group) in groups.indexed) {
        final lead = group.first;
        out.add(
          ShownHit(
            at: lead.at,
            source: lead.source,
            score: foundational.contains(lead.at.book)
                ? hit.score + _foundationalBonus
                : hit.score,
            window: lead.window,
            lexicalScore: lead.lexicalScore,
            semanticScore: lead.semanticScore,
            // הרשימה של השורות המאוחדות עשויה להיות קצרה מהמניין
            count: i > 0
                ? group.length
                : hit.mergedCount - (1 + hit.merged.length - group.length),
            merged: [for (final m in group.skip(1)) m.at],
          ),
        );
      }
    }
    return out;
  }

  /// השורות של [hit] שקיימות במסד ועוד לא הוצגו, הראשית בראש.
  List<_Member> _members(HybridHit hit, List<ResolvedPlace> places) {
    final out = <_Member>[];
    void add(
      int book,
      LiveLine? live, {
      int? id,
      int? line,
      required HybridSource source,
      double? lexicalScore,
      double? semanticScore,
    }) {
      final lineId = id ?? live?.id, index = line ?? live?.line;
      if (lineId == null || index == null) return;
      if (!_lines.add((book, index))) {
        if (_kept.contains((book, index))) _again.add((book, index));
        return;
      }
      out.add(
        _Member(
          (book: book, line: index, id: lineId),
          source: source,
          window: source == HybridSource.lexical ? 0 : live?.window ?? 0,
          key: live?.key,
          lexicalScore: lexicalScore,
          semanticScore: semanticScore,
        ),
      );
    }

    final (:here, :match) = places.first;
    final inPlace = match != null && match.line == hit.lineIndex;
    if (hit.source != HybridSource.semantic) {
      add(
        hit.bookId,
        inPlace ? match : here,
        id: hit.lineId,
        line: hit.lineIndex,
        source: inPlace ? hit.source : HybridSource.lexical,
        lexicalScore: hit.lexicalScore,
        semanticScore: inPlace ? hit.semanticScore : null,
      );
    }
    if (hit.source != HybridSource.lexical && match != null) {
      add(
        hit.bookId,
        match,
        source: HybridSource.semantic,
        semanticScore: hit.semanticScore,
      );
    }
    for (final (i, sibling) in hit.merged.indexed) {
      final (:here, :match) = places[i + 1];
      final semantic = sibling.window != null;
      // שורה שנמצאה גם במילים נשארת במקומה כשהטקסט שלה הוא של הקבוצה
      final sameText =
          here?.key != null && out.isNotEmpty && here!.key == out.first.key;
      add(
        sibling.bookId,
        semantic && !sameText ? match : here,
        source: semantic ? HybridSource.semantic : HybridSource.lexical,
        semanticScore: sibling.semanticScore,
      );
    }
    return out;
  }

  /// בקיבוץ טקסט זהה המנוע משווה את הטקסטים של גרסת הסט; כאן נשארות יחד רק
  /// שורות שהטקסט שלהן במסד זהה.
  List<List<_Member>> _grouped(List<_Member> members) {
    if (members.isEmpty) return const [];
    switch (grouping) {
      case HybridGrouping.none:
        return [
          for (final member in members) [member],
        ];
      case HybridGrouping.sameSection:
        return [members];
      case HybridGrouping.identicalText:
    }
    final groups = <Object, List<_Member>>{};
    for (final member in members) {
      (groups[member.key ?? member] ??= []).add(member);
    }
    return groups.values.toList();
  }
}

class _Member {
  const _Member(
    this.at, {
    required this.source,
    required this.window,
    required this.key,
    this.lexicalScore,
    this.semanticScore,
  });

  final ShownLine at;
  final HybridSource source;
  final int window;
  final int? key;
  final double? lexicalScore, semanticScore;
}
