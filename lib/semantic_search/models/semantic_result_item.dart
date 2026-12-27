import 'package:equatable/equatable.dart';
import 'package:otzaria/search/models/search_engine_types.dart'
    show ResultsOrder;
import 'package:otzaria/search/utils/result_text_status.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_types.dart'
    show MergedSibling, SemanticResultSource, SemanticSearchResult, TextStatus;

/// תוצאה אחת במסך החיפוש הסמנטי — משותפת למנוע ולתצוגה המקדימה בפיתוח.
class SemanticResultItem extends Equatable {
  final String title;
  final String reference;

  /// HTML מודגש כמו בשאר החיפושים; התאמה לפי עניין בלבד מגיעה בלי סימון.
  final String snippetHtml;
  final bool isHighlighted;
  final TextStatus textStatus;
  final BigInt id;
  final int segment;
  final bool isPdf;

  /// מפתח האינדקס היציב (`id:`/`uid:`/`ext:` או נתיב PDF).
  final String filePath;
  final int mergedCount;
  final List<MergedSibling> merged;
  final double? lexicalScore;
  final double? semanticScore;
  final double fusedScore;
  final SemanticResultSource source;

  /// חלון השורה הארוכה שההתאמה לפי עניין נמצאה בו; 0 הוא תחילת השורה.
  final int matchedWindow;

  const SemanticResultItem({
    required this.title,
    required this.reference,
    required this.snippetHtml,
    required this.isHighlighted,
    required this.id,
    required this.segment,
    required this.isPdf,
    required this.filePath,
    required this.source,
    required this.fusedScore,
    this.mergedCount = 1,
    this.merged = const [],
    this.lexicalScore,
    this.semanticScore,
    this.matchedWindow = 0,
    this.textStatus = TextStatus.ok,
  });

  /// תוצאה מהמנוע הסמנטי.
  factory SemanticResultItem.fromEngine(SemanticSearchResult result) =>
      SemanticResultItem(
        title: result.title,
        reference: result.reference,
        snippetHtml: switch (result.textStatus) {
          TextStatus.unavailable => unavailableResultText,
          TextStatus.stale when result.snippetHtml.isEmpty =>
            unavailableResultText,
          _ => result.snippetHtml,
        },
        isHighlighted: result.isHighlighted,
        textStatus: result.textStatus,
        id: result.id,
        segment: result.segment.toInt(),
        isPdf: result.isPdf,
        filePath: result.filePath,
        mergedCount: result.mergedCount,
        merged: result.merged,
        lexicalScore: result.lexicalScore,
        semanticScore: result.semanticScore,
        fusedScore: result.fusedScore,
        source: result.source,
        matchedWindow: result.matchedWindow,
      );

  /// תוצאה מילולית בתצוגה המקדימה; הציון מדומה במכוון (לפי המיקום).
  factory SemanticResultItem.debugFromLexical({
    required String title,
    required String reference,
    required String text,
    required TextStatus textStatus,
    required BigInt id,
    required int segment,
    required bool isPdf,
    required String filePath,
    required int mergedCount,
    required List<MergedSibling> merged,
    required int rank,
  }) {
    final fakeScore = 1 / rank;
    return SemanticResultItem(
      title: title,
      reference: reference,
      snippetHtml: text,
      isHighlighted: true,
      textStatus: textStatus,
      id: id,
      segment: segment,
      isPdf: isPdf,
      filePath: filePath,
      mergedCount: mergedCount,
      merged: merged,
      lexicalScore: fakeScore,
      fusedScore: fakeScore,
      source: SemanticResultSource.lexical,
    );
  }

  /// האם נמצאה רק לפי עניין, בלי מילה תואמת בשורה.
  bool get isSemanticOnly => source == SemanticResultSource.semantic;

  /// האם לבקש מהמנוע לסמן בה את הקטע הקרוב לשאילתה.
  bool get wantsPassageHighlight =>
      isSemanticOnly &&
      textStatus == TextStatus.ok &&
      snippetHtml.isNotEmpty &&
      snippetHtml != unavailableResultText;

  /// תוצאה מאוחדת שבכרטיס: מיקום ה-sibling, עם המקור והציונים של הכרטיס.
  SemanticResultItem forSibling(MergedSibling sibling) => SemanticResultItem(
    title: sibling.title,
    reference: sibling.reference,
    snippetHtml: snippetHtml,
    isHighlighted: isHighlighted,
    textStatus: textStatus,
    id: sibling.id,
    segment: sibling.segment.toInt(),
    isPdf: sibling.isPdf,
    filePath: sibling.filePath,
    source: source,
    fusedScore: fusedScore,
    lexicalScore: lexicalScore,
    semanticScore: semanticScore,
    matchedWindow: matchedWindow,
  );

  @override
  List<Object?> get props => [id, filePath, segment, isPdf, source, textStatus];
}

/// עמוד תוצאות אחד מהמקור, עם נתוני התשובה לטלמטריה.
class SemanticResultsPage {
  final List<SemanticResultItem> items;

  /// האם יש עמוד נוסף; לא נגזר מהספירות, שמתארות חלון מועמדים.
  final bool hasMore;

  /// המנוע איבד את סשן הדפדוף; העמוד הוא התחלה חדשה ולא המשך לרשימה.
  final bool sessionRestarted;
  final String executedMode;
  final bool semanticAvailable;
  final String? fallbackReason;
  final String? fallbackKind;
  final int latencyMs;
  final int totalCount;

  /// Null when the engine skipped the independent lexical count.
  final int? lexicalTotalCount;
  final int? groupCount;
  final bool countsAreExact;
  final bool truncated;
  final bool candidateWindowTruncated;

  const SemanticResultsPage({
    required this.items,
    required this.hasMore,
    this.sessionRestarted = false,
    required this.executedMode,
    required this.semanticAvailable,
    required this.latencyMs,
    required this.totalCount,
    required this.lexicalTotalCount,
    required this.countsAreExact,
    required this.truncated,
    required this.candidateWindowTruncated,
    this.fallbackReason,
    this.fallbackKind,
    this.groupCount,
  });
}

/// מה המשתמש ביקש: השאילתה, ההיקף והאפשרויות של המצב.
class SemanticQueryOptions extends Equatable {
  final String query;

  /// facets של הספרים והקטגוריות שנבחרו; `['/']` = כל הספרייה.
  final List<String> facets;

  /// חיפוש בתוך ספר פתוח. אינו נשמר: הכרטיסייה קובעת אותו לפי הספר הנעול.
  final bool insideBook;

  /// היברידי (גם התאמה מילולית) או לפי עניין בלבד.
  final bool includeLexical;
  final bool groupIdenticalText;
  final ResultsOrder order;

  const SemanticQueryOptions({
    required this.query,
    this.facets = const ['/'],
    this.insideBook = false,
    this.includeLexical = true,
    this.groupIdenticalText = true,
    this.order = ResultsOrder.relevance,
  });

  bool get allLibrary => facets.isEmpty || facets.contains('/');

  SemanticQueryOptions copyWith({
    String? query,
    List<String>? facets,
    bool? insideBook,
    bool? includeLexical,
    bool? groupIdenticalText,
    ResultsOrder? order,
  }) => SemanticQueryOptions(
    query: query ?? this.query,
    facets: facets ?? this.facets,
    insideBook: insideBook ?? this.insideBook,
    includeLexical: includeLexical ?? this.includeLexical,
    groupIdenticalText: groupIdenticalText ?? this.groupIdenticalText,
    order: order ?? this.order,
  );

  Map<String, dynamic> toJson() => {
    'query': query,
    'facets': facets,
    'includeLexical': includeLexical,
    'groupIdenticalText': groupIdenticalText,
    if (order != ResultsOrder.relevance) 'order': order.name,
  };

  factory SemanticQueryOptions.fromJson(Map<String, dynamic> json) =>
      SemanticQueryOptions(
        query: json['query'] is String ? json['query'] as String : '',
        facets: json['facets'] is List
            ? [for (final facet in json['facets'] as List) '$facet']
            : const ['/'],
        includeLexical: json['includeLexical'] != false,
        groupIdenticalText: json['groupIdenticalText'] != false,
        order: ResultsOrder.values.firstWhere(
          (order) => order.name == json['order'],
          orElse: () => ResultsOrder.relevance,
        ),
      );

  @override
  List<Object?> get props => [
    query,
    facets,
    insideBook,
    includeLexical,
    groupIdenticalText,
    order,
  ];
}
