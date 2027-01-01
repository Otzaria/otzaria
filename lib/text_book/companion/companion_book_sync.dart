import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/companion/companion_books.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;

/// Finds the companion line written on the same base line as [primaryLine],
/// or `null` when there is none.
typedef CompanionLineResolver = Future<int?> Function(int primaryLine);

/// Scrolls the companion pane to follow the primary pane, through the base
/// text line both books are written on.
class CompanionBookSync {
  CompanionBookSync({
    required this.primary,
    required this.companion,
    CompanionLineResolver? resolveCompanionLine,
    this.debounce = const Duration(milliseconds: 300),
    bool alignNow = true,
  }) {
    _resolve = resolveCompanionLine ?? _resolveCompanionLine;
    primary.lines.position.addListener(_onPrimaryPosition);
    // When the panes only change roles, the companion is already in place.
    if (!alignNow) _lastPrimaryLine = _primaryLine;
    if (resolveCompanionLine != null) {
      if (alignNow) _onPrimaryPosition();
      return;
    }
    final byHeadings = syncsByHeadings(primary.book);
    Object? syncData(TextBookState state) => state is TextBookLoaded
        ? (byHeadings ? state.tableOfContents : state.linksByLine)
        : null;

    var lastData = syncData(primary.blocState);
    _stateSubscription = primary.bloc.stream.listen((state) {
      final data = syncData(state);
      if (identical(lastData, data)) return;
      lastData = data;
      if (data != null) _retryCurrentLine();
    });
    if (byHeadings || fallsBackToSiman(primary.book)) {
      var lastCompanionToc = syncData(companion.blocState);
      _companionSubscription = companion.bloc.stream.listen((state) {
        final toc = syncData(state);
        if (identical(lastCompanionToc, toc)) return;
        lastCompanionToc = toc;
        if (toc != null) _retryCurrentLine();
      });
    }
    if (alignNow) _onPrimaryPosition();
  }

  final TextBookTab primary;
  final TextBookTab companion;
  final Duration debounce;
  late final CompanionLineResolver _resolve;

  Timer? _timer;
  StreamSubscription<TextBookState>? _stateSubscription;
  StreamSubscription<TextBookState>? _companionSubscription;
  int? _lastPrimaryLine;
  int? _lastCompanionLine;
  int _generation = 0;
  bool _disposed = false;

  /// Base line to companion line; `null` marks a base line with no companion.
  final Map<(String, int), int?> _companionByBase = {};

  int get _primaryLine =>
      primary.lines.position.value?.topLine ?? primary.index;

  void _onPrimaryPosition() {
    final line = _primaryLine;
    if (line == _lastPrimaryLine) return;
    _lastPrimaryLine = line;
    _schedule(line);
  }

  void _schedule(int line) {
    _timer?.cancel();
    final generation = ++_generation;
    _timer = Timer(debounce, () => _syncTo(line, generation));
  }

  void _retryCurrentLine() {
    // אחרי החלפת מוביל ממתינים לתנועה הראשונה גם אם קישורים הגיעו בינתיים.
    if (_generation != 0) _schedule(_lastPrimaryLine!);
  }

  Future<void> _syncTo(int primaryLine, int generation) async {
    int? target;
    try {
      target = await _resolve(primaryLine);
    } catch (e) {
      debugPrint('Companion sync failed for line $primaryLine: $e');
      return;
    }
    // A newer position arrived while this one resolved.
    if (_disposed || generation != _generation) return;
    if (target == null || target == _lastCompanionLine) return;
    _lastCompanionLine = target;
    await companion.lines.scrollToLine(target, rememberPosition: false);
  }

  /// How far back to look for a line with a base link, past headings.
  static const int _maxLookBack = 8;
  static const _periMegadimBaseTitle = 'שולחן ערוך, אורח חיים';

  Future<int?> _resolveCompanionLine(int primaryLine) async {
    final state = primary.blocState;
    if (state is! TextBookLoaded) return null;
    final companionTitle = partnerTitleOf(state.book);
    if (companionTitle == null) return null;

    if (syncsByHeadings(state.book)) {
      final companionState = companion.blocState;
      if (companionState is! TextBookLoaded) return null;
      return sameSimanLine(
        state.tableOfContents,
        primaryLine,
        companionState.tableOfContents,
        houseAndGate: usesHouseAndGateHeadings(state.book),
      );
    }

    final fallsBack = fallsBackToSiman(state.book);
    final baseLinks = baseLinksNear(
      state.linksByLine,
      primaryLine,
      includeAlternates: triesAlternateBaseLinks(state.book),
      officialBaseTitle: fallsBack ? _periMegadimBaseTitle : null,
      headingLines: _headingsOf(state.tableOfContents).lines,
      subHeadingParents: _headingsOf(state.tableOfContents).parents,
    );
    for (final baseLink in baseLinks) {
      final line = await _companionLineForBase(
        baseLink,
        state.book,
        companionTitle,
      );
      if (line != null) return line;
    }
    return fallsBack ? _sameSiman(state, primaryLine) : null;
  }

  /// כותרת הסימן בספר הנלווה, או `null` כשהוא כבר בתוך אותו סימן.
  int? _sameSiman(TextBookLoaded state, int primaryLine) {
    final companionState = companion.blocState;
    if (companionState is! TextBookLoaded) return null;
    final toc = companionState.tableOfContents;
    final siman = sameSimanLine(
      state.tableOfContents,
      primaryLine,
      toc,
      simanOnly: true,
    );
    final current = companion.lines.position.value?.topLine ?? companion.index;
    if (siman == sameSimanLine(toc, current, toc, simanOnly: true)) return null;
    return siman;
  }

  Future<int?> _companionLineForBase(
    Link baseLink,
    TextBook primaryBook,
    String companionTitle,
  ) async {
    final baseKey = (baseLink.targetIdentityKey, baseLink.index2);
    if (_companionByBase.containsKey(baseKey)) return _companionByBase[baseKey];

    final siblings = await primary.bloc.repository.getSiblingCommentaries(
      sourceBookTitle: utils.getTitleFromPath(baseLink.path2),
      sourceCategoryId: baseLink.targetCategoryId,
      sourceBookSource: baseLink.targetSource,
      sourceLineIndex: baseLink.index2 - 1,
      currentBookTitle: primaryBook.title,
      currentCategoryId: primaryBook.categoryId,
      currentBookSource: primaryBook.source,
      requireExactLine: true,
    );
    final target = companion.book;
    int? line;
    for (final link in siblings) {
      if (utils.getTitleFromPath(link.path2) == companionTitle &&
          link.targetSource == target.source &&
          (target.id == null || link.targetBookId == target.id) &&
          (target.categoryId == null ||
              link.targetCategoryId == target.categoryId)) {
        line = link.index2 - 1;
        break;
      }
    }
    _companionByBase[baseKey] = line;
    return line;
  }

  static final _headingSets =
      Expando<({Set<int> lines, Map<int, int> parents})>();

  static ({Set<int> lines, Map<int, int> parents}) _headingsOf(
    List<TocEntry> toc,
  ) => _headingSets[toc] ??= (
    lines: {for (final entry in flattenToc(toc)) entry.index},
    parents: {
      for (final entry in flattenToc(toc))
        if (entry.parent case final parent? when parent.parent != null)
          entry.index: parent.index,
    },
  );

  /// קישורי הבסיס בדרגה הגבוהה ביותר בשורה הקרובה ביותר.
  /// [linksByLine] ממופה לפי מספרי שורות מבוססי 1.
  /// החיפוש אחורה נעצר בכותרת ([headingLines]) ואינו נכנס לסימן הקודם:
  /// משם ממשיכים לסעיפי הקטע שאחריה לפי הסדר, עד הכותרת הבאה (issue #7827).
  /// בכותרת משנה ([subHeadingParents]: שורת הכותרת ← שורת ההורה, למשל סעיף
  /// בתוך סימן) ממשיכים אחר כך אחורה, אך לא מעבר לכותרת ההורה.
  @visibleForTesting
  static Iterable<Link> baseLinksNear(
    Map<int, List<Link>> linksByLine,
    int line, {
    required bool includeAlternates,
    String? officialBaseTitle,
    Set<int> headingLines = const {},
    Map<int, int> subHeadingParents = const {},
  }) sync* {
    List<Link> linksAt(int index) => _bestBaseLinks(
      linksByLine[index + 1],
      includeAlternates,
      officialBaseTitle,
    );
    var floor = line - _maxLookBack;
    var forwardDone = false;
    for (var i = line; i >= 0 && i >= floor; i--) {
      final links = linksAt(i);
      if (links.isNotEmpty) {
        yield* links;
        return;
      }
      if (!headingLines.contains(i)) continue;
      if (!forwardDone) {
        forwardDone = true;
        final last = linksByLine.keys.fold(0, max);
        for (var j = line + 1; j < last && !headingLines.contains(j); j++) {
          yield* linksAt(j);
        }
      }
      final parent = subHeadingParents[i];
      if (parent == null) return;
      floor = max(floor, parent);
    }
  }

  static List<Link> _bestBaseLinks(
    List<Link>? links,
    bool includeAlternates,
    String? officialBaseTitle,
  ) {
    if (links == null) return const [];
    bool isBase(Link link) =>
        LinkTypes.isVirtualSource(link.connectionType) &&
        (officialBaseTitle == null ||
            (link.targetSource.isOfficial &&
                utils.getTitleFromPath(link.path2) == officialBaseTitle));
    Link? best;
    for (final link in links) {
      if (!isBase(link)) continue;
      // The declared base relation wins over a citation stored in reverse.
      if (best == null || link.baseProvenance > best.baseProvenance) {
        best = link;
      }
    }
    if (best == null) return const [];
    return [
      best,
      if (includeAlternates)
        for (final link in links)
          if (!identical(link, best) &&
              link.baseProvenance == best.baseProvenance &&
              isBase(link))
            link,
    ];
  }

  /// The companion line with the same heading path as [line], or `null`.
  /// If the inner heading is missing, falls back to the outer heading.
  /// [simanOnly]: כותרת הסימן בלבד, גם כשיש באותו סימן סעיף באותו שם.
  @visibleForTesting
  static int? sameSimanLine(
    List<TocEntry> primaryToc,
    int line,
    List<TocEntry> companionToc, {
    bool houseAndGate = false,
    bool simanOnly = false,
  }) {
    final indexes = houseAndGate ? _houseAndGateIndexes : _simanIndexes;
    _SimanIndex index(List<TocEntry> toc) =>
        indexes[toc] ??= _SimanIndex(toc, houseAndGate: houseAndGate);
    final path = index(primaryToc).locationAt(line);
    if (path == null) return null;
    final lines = index(companionToc).linesByLocation;
    return (simanOnly ? null : lines[path]) ?? lines[(path.$1, null)];
  }

  static final _simanIndexes = Expando<_SimanIndex>();
  static final _houseAndGateIndexes = Expando<_SimanIndex>();

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _stateSubscription?.cancel();
    _companionSubscription?.cancel();
    primary.lines.position.removeListener(_onPrimaryPosition);
  }
}

class _SimanIndex {
  _SimanIndex(List<TocEntry> toc, {required this.houseAndGate})
    : _outerPrefix = houseAndGate ? 'הבית ' : 'סימן ',
      _innerPrefix = houseAndGate ? 'השער ' : 'סעיף ',
      _headings = flattenToc(toc)
        ..sort((a, b) {
          final order = a.index.compareTo(b.index);
          return order == 0 ? a.level.compareTo(b.level) : order;
        });

  final bool houseAndGate;
  final String _outerPrefix;
  final String _innerPrefix;
  final List<TocEntry> _headings;
  late final linesByLocation = _indexLines();

  Map<(String, String?), int> _indexLines() {
    final lines = <(String, String?), int>{};
    for (final entry in _headings) {
      final label = entry.text.trim();
      if (!label.startsWith(_outerPrefix) && !label.startsWith(_innerPrefix)) {
        continue;
      }
      final location = _locationOf(entry);
      if (location != null) lines.putIfAbsent(location, () => entry.index);
    }
    return lines;
  }

  (String, String?)? locationAt(int line) {
    var low = 0;
    var high = _headings.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (_headings[mid].index <= line) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low == 0 ? null : _locationOf(_headings[low - 1]);
  }

  /// "הבית השביעי: בית הנשים" בארוך הוא "הבית השביעי" בקצר.
  String _outerLabel(String label) {
    if (!houseAndGate) return label;
    final colon = label.indexOf(':');
    return colon < 0 ? label : label.substring(0, colon).trimRight();
  }

  (String, String?)? _locationOf(TocEntry heading) {
    String? inner;
    for (TocEntry? entry = heading; entry != null; entry = entry.parent) {
      final label = entry.text.trim();
      if (label.startsWith(_outerPrefix)) return (_outerLabel(label), inner);
      if (label.startsWith(_innerPrefix)) inner ??= label;
    }
    return null;
  }
}

/// Keeps a [CompanionBookSync] running while [tab] is a primary and companion
/// pair. Always in the tree, so splitting a tab does not change its shape.
class CompanionBookSyncScope extends StatefulWidget {
  const CompanionBookSyncScope({
    super.key,
    required this.tab,
    required this.child,
  });

  final OpenedTab tab;
  final Widget child;

  @override
  State<CompanionBookSyncScope> createState() => _CompanionBookSyncScopeState();
}

class _CompanionBookSyncScopeState extends State<CompanionBookSyncScope> {
  CompanionBookSync? _sync;

  void _update(OpenedTab? active) {
    final pair = companionPairOf(widget.tab, active: active);
    final sync = _sync;
    if (sync != null &&
        pair != null &&
        identical(sync.primary, pair.primary) &&
        identical(sync.companion, pair.companion)) {
      return;
    }
    sync?.dispose();
    _sync = pair == null
        ? null
        : CompanionBookSync(
            primary: pair.primary,
            companion: pair.companion,
            alignNow:
                !(identical(sync?.primary, pair.companion) &&
                    identical(sync?.companion, pair.primary)),
          );
  }

  @override
  void dispose() {
    _sync?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final active = companionPairOf(widget.tab) == null
        ? null
        : context.select<TabsBloc, OpenedTab?>(
            (bloc) => identical(bloc.state.currentTab, widget.tab)
                ? bloc.state.activePane
                : null,
          );
    _update(active ?? _sync?.primary);
    return widget.child;
  }
}
