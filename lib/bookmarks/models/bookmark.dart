import 'package:otzaria/models/books.dart';
import 'package:otzaria/bookmarks/models/semantic_search_history.dart';
import 'package:otzaria/bookmarks/utils/search_history_key.dart';
import 'package:otzaria/bookmarks/utils/reading_history_key.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/utils/file/hive_utils.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';
import 'package:otzaria/text_book/utils/reading_position.dart';
import 'package:path/path.dart' as p;

/// מחזירה מזהה יציב לספר לצורך השוואה בין סימניות/טאבים.
///
/// לספר PDF רשמי אין בהכרח מזהה מסד משלו. מזהים אותו לפי המזהה החיצוני
/// היציב שלו או לפי נתיב הקובץ. לספר אישי או מצורף מזהה המסד שורד העברה.
String bookIdentity(Book book) {
  final base = '${_baseBookIdentity(book)}${book.sourceIdentitySuffix}';
  // מהדורה חלופית (book_version) חולקת את אותו db id עם הנוסח הממוזג —
  // בלי הסיומת סימניות והיסטוריית מיקום היו מתערבבות בין המהדורות.
  final versionTitle = book is TextBook ? book.versionTitle : null;
  return versionTitle == null ? base : '$base|version:$versionTitle';
}

String _baseBookIdentity(Book book) {
  final externalId = book.externalLibraryId;
  if (book is PdfBook) {
    if (!book.source.isOfficial && book.id != null) return 'id:${book.id}|pdf';
    if (externalId != null && externalId.isNotEmpty) {
      return 'external:$externalId|pdf';
    }
    if (book.path.isNotEmpty) return 'file:${p.normalize(book.path)}|pdf';
  }
  if (book.id != null) {
    return book is PdfBook ? 'id:${book.id}|pdf' : 'id:${book.id}';
  }
  if (externalId != null && externalId.isNotEmpty) {
    return 'external:$externalId';
  }
  if (book is FileBook && book.path.isNotEmpty) {
    return 'file:${book.path}';
  }
  final filePath = book.filePath;
  if (filePath != null && filePath.isNotEmpty) {
    return 'filePath:$filePath';
  }
  if (book.categoryId != null) {
    return 'category:${book.categoryId}|title:${book.title}|type:${book.fileType ?? ''}';
  }
  return 'title:${book.title}';
}

enum BookmarkTargetKind {
  book,
  commentators,
}

/// Represents a bookmark in the application.
class Bookmark {
  final String ref;
  final Book book;
  final List<String> commentatorsToShow;

  /// [commentatorsToShow] נבחרה במפורש, גם כשהיא ריקה; ברשומה ישנה רשימה ריקה
  /// טוענת את ברירת המחדל של הספר.
  final bool hasExplicitCommentators;
  final int index;
  final bool isSearch;
  final SemanticSearchHistory? semanticSearch;
  final Map<String, Map<String, bool>>? searchOptions;
  final Map<int, List<String>>? alternativeWords;
  final Map<String, String>? spacingValues;
  final String? negativeSearchText;
  final Map<String, Map<String, bool>>? negativeSearchOptions;
  final Map<int, List<String>>? negativeAlternativeWords;
  final Map<String, String>? negativeSpacingValues;
  final String? workspaceName;

  /// [Workspace.id] — יציב גם אחרי שינוי שם; null ברשומות ישנות.
  final String? workspaceId;
  final List<String>? searchScopeFacets;

  /// הסינון בתוך התחום; נשמר רק כששונה ממנו, בלי לשכפל אלפי facets.
  /// null משחזר את כל התחום, ורשימה ריקה משחזרת בחירה ריקה.
  final List<String>? searchFilterFacets;
  final SearchMode? searchMode;

  /// המרווח (slop) בין מילות החיפוש. null בפריטים שנשמרו לפני הוספת השדה.
  final int? distance;

  /// טווח הקרבה בין מילות החיפוש (מרווח מילים / פסקה / כותרת).
  /// null בפריטים שנשמרו לפני הוספת השדה — מתפרש כמרווח מילים.
  final SearchScope? proximityScope;

  /// [SearchConfiguration.toMap] המלא של החיפוש — כולל הגדרות שאין להן שדה
  /// ייעודי (מיון, איחוד תוצאות, התאמת מילים, רגקס). null בפריטים ישנים,
  /// ואז השחזור נופל לשדות הבודדים.
  final Map<String, dynamic>? searchConfiguration;
  final BookmarkTargetKind targetKind;

  /// כותרת בכרטיסיית מפרשי PDF, מדויקת יותר ממספר העמוד.
  final String? pdfCommentatorsHeading;

  /// טקסט תיאור שהמשתמש רואה ויכול לערוך. בעת יצירה מאותחל למילים הראשונות
  /// של הקטע המסומן. null = להציג את מיקום ברירת המחדל (ref).
  final String? label;

  /// מועד יצירת הסימניה — משמש למיון "לפי תאריך הוספה".
  /// null בסימניות ישנות שנשמרו לפני הוספת השדה.
  final DateTime? createdAt;
  final ReadingAnchor? readingAnchor;

  /// הפניית סמן בשורה (סעיף בטור) מטאב שטרם הוצג; רק כשאין [readingAnchor].
  final String? markerReference;

  /// [OpenedTab.historySlot] של הטאב שממנו נלכדה רשומת ההיסטוריה.
  final String? historySlot;

  /// מחסניות החזרה/קדימה של הקורא; נשמרות ברשומת היסטוריה בלבד.
  final Map<String, dynamic>? navigationHistory;

  /// סימניה לספר כולו: נפתחת במקום הקריאה האחרון שבהיסטוריה ולא ב-[index]
  /// (issue #7985). false ברשומות ישנות.
  final bool followsLastPosition;

  /// הגדרות השאילתה לשחזור, כולל רשומות שנשמרו לפני שמירת המפה המלאה.
  SearchConfiguration get restoredSearchConfiguration {
    final config = searchConfiguration;
    if (config != null) {
      // רשומה שנלכדה בזמן עריכה עלולה לשאת טווח מעודכן רק בשדה הייעודי.
      return SearchConfiguration.fromMap(
        config,
      ).copyWith(proximityScope: proximityScope);
    }
    final mode = searchMode ?? SearchMode.advanced;
    return SearchConfiguration(
      searchMode: mode,
      distance: distance ?? (mode == SearchMode.fuzzy ? kMaxFuzzyDistance : 0),
      proximityScope: proximityScope ?? SearchScope.wordDistance,
    );
  }

  /// זהות מקום קריאה לפי ספר, סוג יעד, slot ושולחן; חיפוש לפי שאילתה וסינון.
  String get historyKey => isSearch
      ? semanticSearch?.historyKey ??
            searchHistoryKey(
              query: ref,
              scopeFacets: searchScopeFacets,
              filterFacets: searchFilterFacets,
            )
      : readingHistoryKey(
          bookKey: bookIdentity(book),
          targetKind: targetKind.name,
          historySlot: historySlot,
          workspaceId: workspaceId,
          workspaceName: workspaceName,
        );

  /// מזהה יציב של סימנייה בתוך רשימת הסימניות.
  ///
  /// ⚠️ אינדקס ברשימה **אינו** מזהה: חלון אחר יכול להוסיף סימנייה ולהזיז
  /// את כל מה שאחריה, ואז מחיקה לפי אינדקס מוחקת את הסימנייה הלא נכונה.
  /// ההרכב כאן הוא בדיוק מה ש-`addBookmark` מונע כפילות עליו — זיהוי הספר,
  /// המיקום וסוג היעד — ולכן שתי סימניות אינן יכולות לחלוק אותו.
  String get bookmarkIdentity {
    final hint = readingAnchor?.viewHint;
    final base =
        '${bookIdentity(book)}|${followsLastPosition ? 'last' : index}'
        '|${targetKind.name}${hint == null ? '' : '|view:$hint'}';
    final id = workspaceId;
    return id == null || id.isEmpty ? base : '$base@ws:$id';
  }

  // searchConfiguration נשמר בלי ה-facets: השחזור לוקח אותם מהשדות הייעודיים,
  // ועם אלפי ספרים אישיים שני עותקים נוספים משלשים כל רשומת חיפוש (#3380).
  Bookmark({
    required this.ref,
    required this.book,
    required this.index,
    this.commentatorsToShow = const [],
    this.hasExplicitCommentators = false,
    this.isSearch = false,
    this.semanticSearch,
    this.searchOptions,
    this.alternativeWords,
    this.spacingValues,
    this.negativeSearchText,
    this.negativeSearchOptions,
    this.negativeAlternativeWords,
    this.negativeSpacingValues,
    this.workspaceName,
    this.workspaceId,
    this.searchScopeFacets,
    this.searchFilterFacets,
    this.searchMode,
    this.distance,
    this.proximityScope,
    Map<String, dynamic>? searchConfiguration,
    this.targetKind = BookmarkTargetKind.book,
    this.pdfCommentatorsHeading,
    this.label,
    this.createdAt,
    this.readingAnchor,
    this.markerReference,
    this.historySlot,
    this.navigationHistory,
    this.followsLastPosition = false,
  }) : searchConfiguration = searchConfiguration == null
           ? null
           : (Map.of(searchConfiguration)
               ..remove('currentFacets')
               ..remove('searchScopeFacets'));

  /// מחזיר עותק עם שדות מעודכנים. [clearLabel] מאפס את [label] ל-null
  /// (חזרה להצגת המיקום) — נחוץ כי null כערך פירושו "ללא שינוי".
  Bookmark copyWith({
    String? label,
    bool clearLabel = false,
    String? historySlot,
    Map<String, dynamic>? navigationHistory,
    String? workspaceId,
    DateTime? createdAt,
  }) {
    return Bookmark(
      ref: ref,
      book: book,
      index: index,
      commentatorsToShow: commentatorsToShow,
      hasExplicitCommentators: hasExplicitCommentators,
      isSearch: isSearch,
      semanticSearch: semanticSearch,
      searchOptions: searchOptions,
      alternativeWords: alternativeWords,
      spacingValues: spacingValues,
      negativeSearchText: negativeSearchText,
      negativeSearchOptions: negativeSearchOptions,
      negativeAlternativeWords: negativeAlternativeWords,
      negativeSpacingValues: negativeSpacingValues,
      workspaceName: workspaceName,
      workspaceId: workspaceId ?? this.workspaceId,
      searchScopeFacets: searchScopeFacets,
      searchFilterFacets: searchFilterFacets,
      searchMode: searchMode,
      distance: distance,
      proximityScope: proximityScope,
      searchConfiguration: searchConfiguration,
      targetKind: targetKind,
      pdfCommentatorsHeading: pdfCommentatorsHeading,
      label: clearLabel ? null : (label ?? this.label),
      createdAt: createdAt ?? this.createdAt,
      readingAnchor: readingAnchor,
      markerReference: markerReference,
      historySlot: historySlot ?? this.historySlot,
      navigationHistory: navigationHistory ?? this.navigationHistory,
      followsLastPosition: followsLastPosition,
    );
  }

  factory Bookmark.fromJson(Map<String, dynamic> json) {
    final rawCommentators = json['commentatorsToShow'] as List<dynamic>?;
    return Bookmark(
      ref: json['ref'] as String,
      index: json['index'] as int,
      readingAnchor: ReadingAnchor.tryFromJson(json['readingAnchor']),
      markerReference: json['markerReference'] is String
          ? json['markerReference'] as String
          : null,
      book: Book.fromJson(castMap(json['book'])),
      commentatorsToShow: (rawCommentators ?? [])
          .map((e) => e.toString())
          .toList(),
      hasExplicitCommentators: json['hasExplicitCommentators'] == true,
      isSearch: json['isSearch'] ?? false,
      semanticSearch: json['semanticSearch'] is Map
          ? SemanticSearchHistory.fromJson(castMap(json['semanticSearch']))
          : null,
      searchOptions: json['searchOptions'] != null
          ? castMap(json['searchOptions']).map(
              (key, value) => MapEntry(
                key,
                (castMap(value)).map((k, v) => MapEntry(k, v as bool)),
              ),
            )
          : null,
      alternativeWords: json['alternativeWords'] != null
          ? castMap(json['alternativeWords']).map(
              (key, value) => MapEntry(
                int.parse(key),
                (value as List<dynamic>).map((e) => e.toString()).toList(),
              ),
            )
          : null,
      spacingValues: json['spacingValues'] != null
          ? castMap(
              json['spacingValues'],
            ).map((key, value) => MapEntry(key, value.toString()))
          : null,
      negativeSearchText: json['negativeSearchText'] as String?,
      negativeSearchOptions: json['negativeSearchOptions'] != null
          ? castMap(json['negativeSearchOptions']).map(
              (key, value) => MapEntry(
                key,
                (castMap(value)).map((k, v) => MapEntry(k, v as bool)),
              ),
            )
          : null,
      negativeAlternativeWords: json['negativeAlternativeWords'] != null
          ? castMap(json['negativeAlternativeWords']).map(
              (key, value) => MapEntry(
                int.parse(key),
                (value as List<dynamic>).map((e) => e.toString()).toList(),
              ),
            )
          : null,
      negativeSpacingValues: json['negativeSpacingValues'] != null
          ? castMap(
              json['negativeSpacingValues'],
            ).map((key, value) => MapEntry(key, value.toString()))
          : null,
      workspaceName: json['workspaceName'] as String?,
      workspaceId: json['workspaceId'] as String?,
      searchScopeFacets: json['searchScopeFacets'] != null
          ? List<String>.from(json['searchScopeFacets'] as List)
          : null,
      searchFilterFacets: json['searchFilterFacets'] != null
          ? List<String>.from(json['searchFilterFacets'] as List)
          : null,
      searchMode: json['searchMode'] != null
          ? _trySearchModeFromName(json['searchMode'] as String)
          : null,
      distance: json['distance'] as int?,
      searchConfiguration: json['searchConfiguration'] != null
          ? castMap(json['searchConfiguration'])
          : null,
      proximityScope: json['proximityScope'] != null
          ? _tryProximityScopeFromName(json['proximityScope'] as String)
          : null,
      targetKind: json['targetKind'] != null
          ? BookmarkTargetKind.values.firstWhere(
              (kind) => kind.name == json['targetKind'],
              orElse: () => BookmarkTargetKind.book,
            )
          : BookmarkTargetKind.book,
      pdfCommentatorsHeading: json['pdfCommentatorsHeading'] as String?,
      label: json['label'] as String?,
      createdAt: json['createdAt'] != null
          ? DateTime.tryParse(json['createdAt'] as String)
          : null,
      historySlot: json['historySlot'] as String?,
      navigationHistory: json['navigationHistory'] is Map
          ? castMap(json['navigationHistory'])
          : null,
      followsLastPosition: json['followsLastPosition'] == true,
    );
  }

  static SearchMode? _trySearchModeFromName(String rawMode) {
    for (final mode in SearchMode.values) {
      if (mode.name == rawMode) {
        return mode;
      }
    }

    return null;
  }

  static SearchScope? _tryProximityScopeFromName(String rawScope) {
    for (final scope in SearchScope.values) {
      if (scope.name == rawScope) {
        return scope;
      }
    }

    return null;
  }

  Map<String, dynamic> toJson() {
    return {
      'ref': ref,
      'book': book.toJson(),
      'index': index,
      if (readingAnchor != null) 'readingAnchor': readingAnchor!.toJson(),
      'markerReference': ?markerReference,
      'commentatorsToShow': commentatorsToShow,
      if (hasExplicitCommentators) 'hasExplicitCommentators': true,
      'isSearch': isSearch,
      if (semanticSearch != null) 'semanticSearch': semanticSearch!.toJson(),
      'searchOptions': searchOptions,
      'alternativeWords': alternativeWords?.map(
        (key, value) => MapEntry(key.toString(), value),
      ),
      'spacingValues': spacingValues,
      'negativeSearchText': negativeSearchText,
      'negativeSearchOptions': negativeSearchOptions,
      'negativeAlternativeWords': negativeAlternativeWords?.map(
        (key, value) => MapEntry(key.toString(), value),
      ),
      'negativeSpacingValues': negativeSpacingValues,
      'workspaceName': workspaceName,
      'workspaceId': ?workspaceId,
      'searchScopeFacets': searchScopeFacets,
      'searchFilterFacets': ?searchFilterFacets,
      'searchMode': searchMode?.name,
      'distance': distance,
      'searchConfiguration': searchConfiguration,
      'proximityScope': proximityScope?.name,
      'targetKind': targetKind.name,
      'pdfCommentatorsHeading': ?pdfCommentatorsHeading,
      'label': label,
      'createdAt': createdAt?.toIso8601String(),
      'historySlot': ?historySlot,
      'navigationHistory': ?navigationHistory,
      if (followsLastPosition) 'followsLastPosition': true,
    };
  }
}
