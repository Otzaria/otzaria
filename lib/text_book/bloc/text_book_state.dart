import 'package:equatable/equatable.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/text_book/models/content_line_changes.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/utils/text/text_highlight_range.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/utils/text/text_manipulation.dart'
    show getTitleFromPath, hasNikud;
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/divine_names/models/divine_name_spans.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/theme/app_fonts.dart';

// עטיפות פרטיות ל-Equatable: השוואה לפי תוכן מפה ללא מיון ובניית
// מחרוזות חתימה בכל פליטת state. כשהמפה זהה (המסלול הרגיל), O(1).
class _SearchOptionsProp {
  const _SearchOptionsProp(this.values);
  final Map<String, Map<String, bool>> values;

  @override
  bool operator ==(Object other) {
    if (other is! _SearchOptionsProp) return false;
    final first = values;
    final second = other.values;
    if (identical(first, second)) return true;
    if (first.length != second.length) return false;
    for (final entry in first.entries) {
      final a = entry.value;
      final b = second[entry.key];
      if (b == null || a.length != b.length) return false;
      if (identical(a, b)) continue;
      for (final option in a.entries) {
        if (b[option.key] != option.value) return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAllUnordered(
    values.entries.map(
      (entry) => Object.hash(
        entry.key,
        Object.hashAllUnordered(
          entry.value.entries.map(
            (option) => Object.hash(option.key, option.value),
          ),
        ),
      ),
    ),
  );
}

class _AlternativeWordsProp {
  const _AlternativeWordsProp(this.values);
  final Map<int, List<String>> values;

  @override
  bool operator ==(Object other) {
    if (other is! _AlternativeWordsProp) return false;
    final first = values;
    final second = other.values;
    if (identical(first, second)) return true;
    if (first.length != second.length) return false;
    for (final entry in first.entries) {
      final a = entry.value;
      final b = second[entry.key];
      if (b == null || a.length != b.length) return false;
      if (identical(a, b)) continue;
      for (var i = 0; i < a.length; i++) {
        if (a[i] != b[i]) return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAllUnordered(
    values.entries.map(
      (entry) => Object.hash(entry.key, Object.hashAll(entry.value)),
    ),
  );
}

class _SpacingValuesProp {
  const _SpacingValuesProp(this.values);
  final Map<String, String> values;

  @override
  bool operator ==(Object other) {
    if (other is! _SpacingValuesProp) return false;
    final first = values;
    final second = other.values;
    if (identical(first, second)) return true;
    if (first.length != second.length) return false;
    for (final entry in first.entries) {
      if (second[entry.key] != entry.value) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAllUnordered(
    values.entries.map((entry) => Object.hash(entry.key, entry.value)),
  );
}

/// סט ב-props בהשוואה לפי תוכן ב-O(n): equatable משווה סטים ב-O(n²), וסט
/// שורות תוצאות החיפוש עשוי להכיל אלפי שורות.
// TODO: להסיר אחרי מיזוג ושחרור felangel/equatable#223 (setEquals ב-O(n)).
class _SetProp {
  const _SetProp(this.values);

  final Set<Object?>? values;

  @override
  bool operator ==(Object other) {
    if (other is! _SetProp) return false;
    final a = values;
    final b = other.values;
    if (identical(a, b)) return true;
    if (a == null || b == null) return false;
    return a.length == b.length && b.containsAll(a);
  }

  @override
  int get hashCode =>
      values == null ? null.hashCode : Object.hashAllUnordered(values!);

  @override
  String toString() => '$values';
}

abstract class TextBookState extends Equatable {
  final TextBook book;
  final int index;
  final bool showLeftPane;
  final List<String> commentators;
  const TextBookState(
    this.book,
    this.index,
    this.showLeftPane,
    this.commentators,
  );

  @override
  List<Object?> get props => [];
}

class TextBookInitial extends TextBookState {
  final String searchText;
  final Map<String, Map<String, bool>> searchOptions;
  final Map<int, List<String>> alternativeWords;
  final Map<String, String> spacingValues;
  final SearchMode searchMode;
  final int searchDistance;
  final SearchMatchPolicy matchPolicy;
  final InBookSearchOrigin searchOrigin;
  final InBookSearchTemplate? searchTemplate;
  final Set<int>? initialSearchResultLines;
  final bool splitedView;
  final bool showPageShapeView;
  final bool showFixedPageView;

  /// [showLeftPane] משוחזר ממצב שמור של הטאב ולא מברירת המחדל של פתיחה חדשה.
  final bool restoredLeftPane;

  /// בפתיחה חדשה בלבד: בדיקת ברירת המחדל אחרי זיהוי הנתונים המותקנים.
  final bool resolveFixedPageDefault;
  final bool resolveReaderViewKind;
  final bool resolveCommentaryPosition;

  /// בחירה שהועברה לטאב במפורש, כולל בחירה ריקה.
  final bool hasExplicitCommentators;

  /// טקסט להדגשה בלבד — לא מפעיל חלונית חיפוש.
  final String highlightText;
  final TextHighlightRange? highlightRange;

  /// שורה להדגשת רקע קבועה — משמש ל-?mark deep link.
  final int? permanentHighlightLine;

  /// אינדקס הסעיף שבו מותר לבצע הדגשה ממוקדת (deep link). null = אין הדגשה כזו.
  final int? pinpointHighlightIndex;

  /// הטקסט להדגשה ממוקדת בסעיף [pinpointHighlightIndex]. null = אין.
  final String? pinpointHighlightText;

  const TextBookInitial(
    super.book,
    super.index,
    super.showLeftPane,
    super.commentators, [
    this.searchText = '',
    this.searchOptions = const {},
    this.alternativeWords = const {},
    this.spacingValues = const {},
    this.searchMode = SearchMode.exact,
    this.searchDistance = 0,
    this.matchPolicy = SearchMatchPolicy.standard,
    this.initialSearchResultLines,
    this.splitedView = true,
    this.showPageShapeView = false,
    this.highlightText = '',
    this.permanentHighlightLine,
    this.pinpointHighlightIndex,
    this.pinpointHighlightText,
    this.searchOrigin = InBookSearchOrigin.inBook,
    this.searchTemplate,
    this.hasExplicitCommentators = false,
    this.highlightRange,
    this.showFixedPageView = false,
    this.resolveFixedPageDefault = false,
    this.restoredLeftPane = false,
  ]) : resolveReaderViewKind = false,
       resolveCommentaryPosition = false;

  // קונסטרקטור עם פרמטרים בשם
  const TextBookInitial.named(
    super.book,
    super.index,
    super.showLeftPane,
    super.commentators, {
    this.searchText = '',
    this.searchOptions = const {},
    this.alternativeWords = const {},
    this.spacingValues = const {},
    this.searchMode = SearchMode.exact,
    this.searchDistance = 0,
    this.matchPolicy = SearchMatchPolicy.standard,
    this.searchOrigin = InBookSearchOrigin.inBook,
    this.searchTemplate,
    this.initialSearchResultLines,
    this.hasExplicitCommentators = false,
    bool? splitedView,
    this.showPageShapeView = false,
    this.showFixedPageView = false,
    this.resolveFixedPageDefault = false,
    this.restoredLeftPane = false,
    this.resolveReaderViewKind = false,
    this.resolveCommentaryPosition = false,
    this.highlightText = '',
    this.highlightRange,
    this.permanentHighlightLine,
    this.pinpointHighlightIndex,
    this.pinpointHighlightText,
  }) : splitedView = splitedView ?? false;

  @override
  List<Object?> get props => [
    book.title,
    searchText,
    highlightText,
    highlightRange,
    permanentHighlightLine,
    _SearchOptionsProp(searchOptions),
    _AlternativeWordsProp(alternativeWords),
    _SpacingValuesProp(spacingValues),
    searchMode,
    searchDistance,
    matchPolicy,
    searchOrigin,
    searchTemplate,
    _SetProp(initialSearchResultLines),
    splitedView,
    showPageShapeView,
    showFixedPageView,
    resolveFixedPageDefault,
    resolveReaderViewKind,
    resolveCommentaryPosition,
    restoredLeftPane,
    hasExplicitCommentators,
    pinpointHighlightIndex,
    pinpointHighlightText,
  ];
}

class TextBookLoading extends TextBookState {
  const TextBookLoading(
    super.book,
    super.index,
    super.showLeftPane,
    super.commentators,
  );

  @override
  List<Object?> get props => [book.title];
}

class TextBookError extends TextBookState {
  final String message;

  const TextBookError(
    this.message,
    super.book,
    super.index,
    super.showLeftPane,
    super.commentators,
  );

  @override
  List<Object?> get props => [message, book.title];
}

/// קישור עוגן שסמנו מוזרק לגוף הספר, כש-[shown] הם המפרשים שהקורא מציג
/// (null = לא ידוע): אותיות של מפרש שאינו מוצג אינן שייכות לגוף (#6994).
bool isBodyAnchorLink(Link link, Set<String>? shown) =>
    link.anchorStart != null &&
    (shown == null ||
        !LinkTypes.isDependentTextLink(link.connectionType) ||
        shown.contains(getTitleFromPath(link.path2)));

class TextBookLoaded extends TextBookState {
  final List<String> content;
  final int contentVersion;
  final ContentLineChanges? contentChanges;
  final double fontSize;

  /// גודל גופן המפרשים ומרווח השורות שנשמרו לספר זה (#2306); null = הכללי.
  final double? commentatorsFontSize;
  final double? lineHeight;
  final bool showSplitView;
  final bool showPageShapeView;
  final bool showFixedPageView;
  final List<String> activeCommentators;

  /// האם המשתמש קבע את רשימת המפרשים או שהיא שוחזרה מבחירה שמורה.
  final bool hasExplicitCommentators;
  final List<CommentatorGroup> commentatorGroups;
  final List<String> availableCommentators;

  /// כותרות שנשארות ברשימת הבחירה אף שאין להן קישור פתיר.
  final Set<String> unresolvedCommentators;

  Iterable<String> get availableCommentatorsForAutoOpen =>
      unresolvedCommentators.isEmpty
      ? availableCommentators
      : availableCommentators.where(
          (title) => !unresolvedCommentators.contains(title),
        );

  /// טעינת רשימת המפרשים הסתיימה, גם אם נכשלה.
  /// היעדר מפרשים מוכח רק כשהטעינה הצליחה.
  final bool commentatorsLoaded;

  /// האם טעינה שהסתיימה הצליחה להביא את רשימת המפרשים.
  final bool commentatorsLoadSucceeded;

  /// מפרשים "נדירים" שמוסתרים מרשימת הבחירה הכללית (ספרים גדולים בלבד).
  /// מוצגים ברשימה רק כשהשורה הנוכחית כוללת קישור מהם.
  final Set<String> rareCommentators;
  final List<Link> links;
  final List<Link> visibleLinks;

  /// סוגי הקישורים שנבחרו להצגה בפאנל הקישורים (ב-UPPERCASE).
  /// ריק = הכל מוצג. הסינון עצמו נעשה בשכבת ה-UI.
  final Set<String> selectedLinkTypes;
  final List<TocEntry> tableOfContents;
  final bool isTanach;

  /// הגבלת המו"ל והבאנר של הספר, מהמסד שלו.
  final BookProtection protection;

  /// שכבות תצוגת הטקסט, מהספציפי לכללי: עקיפות זמניות של הכרטיסייה, קובץ
  /// ההגדרות של הספר, והמדיניות הגלובלית כפי שנטענה. ראה [displayProfile].
  final TextDisplayLayer displayOverrides;
  final TextDisplayLayer bookDisplayLayer;
  final TextDisplayPolicy displayPolicy;
  final bool supportsContinuousReadingMode;
  final bool continuousReadingMode;

  /// אילו שורות של [content] נטענו; null = כולן. שורה לא טעונה מוחזקת
  /// ב-[content] כמחרוזת ריקה.
  final List<bool>? loadedLineFlags;

  /// בלי מידע על השורה, משמר את סריקת התוכן הרגילה.
  bool isContentLineLoaded(int lineIndex) {
    final flags = loadedLineFlags;
    if (flags == null || lineIndex < 0 || lineIndex >= flags.length) {
      return true;
    }
    return flags[lineIndex];
  }

  final List<int> visibleIndices;

  /// העוגן הראשי של הבחירה — מניע גלילה, highlight, ניווט TOC ודיווח טעות.
  final int? selectedIndex;

  /// יעד החיפוש האחרון. בקשת אתחול יכולה להגיע גם משחזור כרטיסייה.
  final ({int line, int requestId, bool isInitial})? searchResultNavigation;

  /// מזהה הבחירה הפעילה מקישור, להצגת המפרשים שמתחת לפסקה.
  final int linkSelectionRequestId;

  /// כל הקטעים שנבחרו להצגת מפרשים (Ctrl+לחיצה). [selectedIndex] תמיד נכלל בו
  /// כשאינו null. ריק = אין בחירה.
  final Set<int> selectedIndices;

  /// סוף הטווח שנבחר בלחיצה על כותרת.
  final int? selectedHeadingSectionEnd;

  bool shouldClearSelectionOnTap(int line) =>
      selectedIndices.contains(line) &&
      (selectedHeadingSectionEnd == null || selectedIndex == line);

  final String searchText;
  final Object? searchTextSource;
  final Map<String, Map<String, bool>> searchOptions;
  final Map<int, List<String>> alternativeWords;
  final Map<String, String> spacingValues;
  final SearchMode searchMode;
  final int searchDistance;
  final SearchMatchPolicy matchPolicy;
  final InBookSearchOrigin searchOrigin;
  final InBookSearchTemplate? searchTemplate;

  /// האם ההתאמה הפעילה בספר דורשת מילים שלמות. `false` מדגיש גם בתוך מילה
  /// ("שמים" בתוך "השמים") — חלונית החיפוש שולחת אותו רק במסלול הפשוט, כך
  /// שהדגשת תוצאות המנוע נשארת כשהייתה.
  final bool searchWholeWord;

  /// שורות הספר שחיפוש המנוע החזיר בפועל (0-based), או null כשלא רץ חיפוש
  /// מנוע. ההדגשה במדיניות התאמה שאינה ברירת המחדל מוגבלת לשורות האלה, כדי
  /// שהאפליקציה לא תשחזר בעצמה את החלטת המנוע (טווח פסקה/כותרת, סף מילים).
  final Set<int>? searchResultLines;
  final String? currentTitle;
  final String? selectedTextForNote;
  final int? selectedTextSectionIndex;
  final int? selectedTextStart;
  final int? selectedTextEnd;
  final int? highlightedLine;
  final bool linksLoading;

  /// פתיחת ספר שיש ציוני מפרשים בשורות הנראות: אזור הטקסט מוסתר עד שהקישורים
  /// של בחירת המפרשים הסופית מוחלים, כדי שיוצג פעם אחת, כבר עם הציונים
  /// (issue #6610).
  final bool awaitingInitialLinks;

  /// אינדקס הסעיף שבו מבוצעת הדגשה ממוקדת (deep link). null = אין.
  final int? pinpointHighlightIndex;

  /// הטקסט להדגשה ממוקדת באותו סעיף. null = אין.
  final String? pinpointHighlightText;

  final bool hasLinksFile;

  // Caches
  final Map<int, List<Link>> linksByLine;

  /// המפרשים שהקורא מציג (יעדי הטעינה הרגילה של הקישורים); null = לא ידוע.
  /// טעינת קטע מלא (בחירת כותרת, כרטיסיית מפרשים) מביאה ל-[linksByLine] גם
  /// קישורי מפרשים אחרים, ואותיותיהם אינן שייכות לגוף הספר (issue #6994).
  final Set<String>? shownCommentators;

  /// קישורי העוגן שסמניהם מוזרקים לגוף השורה [lineIndex] (0-based).
  List<Link> bodyAnchorLinksAt(int lineIndex) => [
    for (final link in linksByLine[lineIndex + 1] ?? const <Link>[])
      if (isBodyAnchorLink(link, shownCommentators)) link,
  ];

  /// זהות הקורא, קבועה לאורך כל ה-states שלו — מפתח לזיכרון הפריסה.
  final Object readerIdentity;

  /// מופעי שמות הקודש שסומנו במסד, נטענים ברקע; ריק במסד ישן.
  final DivineNameSpans divineNames;

  /// הערות השוליים מהמסד (`line_note`); ריק לספר שגוף ההערות נשאר בשורה.
  final BookNotes bookNotes;

  /// שורות שלא מוצגות במהדורה חלקית (#7861): קטעים שאין בהם שום שורה של
  /// המהדורה. המספור לא משתנה; ריק בלי מהדורה.
  final Set<int> editionHiddenLines;

  /// טקסט להדגשה בלבד — לא מפעיל חלונית חיפוש.
  final String highlightText;
  final TextHighlightRange? highlightRange;

  /// שורה להדגשת רקע קבועה (ללא timer ניקוי) — משמש ל-?mark deep link.
  /// מדגיש את רקע השורה בצבע secondaryContainer.
  final int? permanentHighlightLine;

  TextBookLoaded({
    required TextBook book,
    required bool showLeftPane,
    required this.content,
    this.contentVersion = 0,
    this.contentChanges,
    required this.fontSize,
    this.commentatorsFontSize,
    this.lineHeight,
    required this.showSplitView,
    this.showPageShapeView = false,
    this.showFixedPageView = false,
    required this.activeCommentators,
    this.hasExplicitCommentators = false,
    required this.commentatorGroups,
    required this.availableCommentators,
    this.unresolvedCommentators = const {},
    this.commentatorsLoaded = false,
    this.commentatorsLoadSucceeded = false,
    this.rareCommentators = const {},
    required this.links,
    this.visibleLinks = const [],
    this.selectedLinkTypes = const {},
    required this.linksByLine,
    this.shownCommentators,
    DivineNameSpans? divineNames,
    BookNotes? bookNotes,
    this.editionHiddenLines = const {},
    required this.tableOfContents,
    bool? removeNikud,
    bool removePunctuation = false,
    this.isTanach = false,
    this.protection = BookProtection.none,
    bool nikudExemptByTanach = false,
    bool punctuationExemptByTanach = false,
    bool? commentaryRemoveNikudOverride,
    bool? commentaryRemovePunctuationOverride,
    TextDisplayLayer? displayOverrides,
    TextDisplayLayer? bookDisplayLayer,
    TextDisplayPolicy? displayPolicy,
    this.supportsContinuousReadingMode = false,
    this.continuousReadingMode = false,
    this.loadedLineFlags,
    required this.visibleIndices,
    this.selectedIndex,
    this.searchResultNavigation,
    this.linkSelectionRequestId = 0,
    this.selectedIndices = const {},
    this.selectedHeadingSectionEnd,
    required this.searchText,
    this.searchTextSource,
    this.searchOptions = const {},
    this.alternativeWords = const {},
    this.spacingValues = const {},
    this.searchMode = SearchMode.exact,
    this.searchDistance = 0,
    this.matchPolicy = SearchMatchPolicy.standard,
    this.searchOrigin = InBookSearchOrigin.inBook,
    this.searchTemplate,
    this.searchWholeWord = true,
    this.searchResultLines,
    Object? readerIdentity,
    this.currentTitle,
    this.selectedTextForNote,
    this.selectedTextSectionIndex,
    this.selectedTextStart,
    this.selectedTextEnd,
    this.highlightedLine,
    this.linksLoading = false,
    this.awaitingInitialLinks = false,
    this.pinpointHighlightIndex,
    this.pinpointHighlightText,
    this.hasLinksFile = false,
    this.highlightText = '',
    this.highlightRange,
    this.permanentHighlightLine,
  }) : readerIdentity = readerIdentity ?? Object(),
       divineNames = divineNames ?? DivineNameSpans.empty,
       bookNotes = bookNotes ?? BookNotes.empty,
       displayOverrides =
           displayOverrides ??
           legacyDisplayOverrides(
             view: showPageShapeView ? TextView.pageShape : TextView.regular,
             commentaryRemoveNikud: commentaryRemoveNikudOverride,
             commentaryRemovePunctuation: commentaryRemovePunctuationOverride,
           ),
       bookDisplayLayer = bookDisplayLayer ?? TextDisplayLayer.empty,
       displayPolicy =
           displayPolicy ??
           legacyDisplayPolicy(
             removeNikud: removeNikud ?? false,
             removePunctuation: removePunctuation,
             nikudExemptByTanach: nikudExemptByTanach,
             punctuationExemptByTanach: punctuationExemptByTanach,
           ),
       super(book, selectedIndex ?? 0, showLeftPane, activeCommentators);

  factory TextBookLoaded.initial({
    required TextBook book,
    required int index,
    required bool showLeftPane,
    required bool splitView,
    List<String>? commentators,
  }) {
    return TextBookLoaded(
      book: book,
      content: const [],
      contentVersion: 0,
      fontSize: AppFonts.defaultReadingSize,
      showLeftPane: showLeftPane,
      showSplitView: splitView,
      showPageShapeView: false,
      activeCommentators: commentators ?? const [],
      commentatorGroups: const [],
      availableCommentators: const [],
      links: const [],
      visibleLinks: const [],
      linksByLine: const {},
      tableOfContents: const [],
      removeNikud: false,
      supportsContinuousReadingMode: false,
      continuousReadingMode: false,
      searchText: '',
      visibleIndices: [index],
      selectedTextForNote: null,
      selectedTextSectionIndex: null,
      selectedTextStart: null,
      selectedTextEnd: null,
      highlightedLine: null,
      linksLoading: false,
      hasLinksFile: false,
    );
  }

  /// רק שורה שהמנוע החזיר משתתפת בהדגשה במדיניות שאינה סטנדרטית.
  bool lineParticipatesInSearchHighlight(int lineIndex) =>
      searchResultLines?.contains(lineIndex) ?? false;

  /// השורה הסמוכה כשגם היא וגם [lineIndex] שורות תוצאה — ביטוי שנמשך משורה
  /// לשורה מודגש בשתיהן. [next]: השורה הבאה, אחרת הקודמת.
  String? searchResultNeighbour(int lineIndex, {required bool next}) {
    final neighbour = next ? lineIndex + 1 : lineIndex - 1;
    if (neighbour < 0 ||
        neighbour >= content.length ||
        !lineParticipatesInSearchHighlight(lineIndex) ||
        !lineParticipatesInSearchHighlight(neighbour)) {
      return null;
    }
    return content[neighbour];
  }

  /// תצוגה המנהלת עמודים וטורים במקום רשימת קטעים רציפה.
  bool get isPagedView => showPageShapeView || showFixedPageView;

  /// חריץ מדיניות הטקסט; הפריסה הקבועה אינה משנה את מדיניות הטורים.
  TextView get activeView =>
      showPageShapeView ? TextView.pageShape : TextView.regular;

  /// כל השכבות מהספציפי לכללי, בסדר שהרזולבר מצפה לו.
  List<TextDisplayLayer> _layersWith(TextDisplayPolicy policy) => [
    displayOverrides,
    bookDisplayLayer,
    ...policy.layersFor(isTanach: isTanach),
  ];

  /// הפרופיל הפתור ליעד, לתצוגה ([view] ברירת מחדל: הפעילה) ולערוץ.
  /// [policy] מחליף את [displayPolicy], שמתעדכן רק בטעינה מחדש של הכרטיסייה.
  TextDisplayProfile displayProfile({
    required TextTarget target,
    TextView? view,
    TextChannel channel = TextChannel.display,
    TextDisplayPolicy? policy,
  }) => TextDisplayResolver.resolve(
    slot: TextDisplaySlot(
      target: target,
      view: view ?? activeView,
      channel: channel,
    ),
    layers: _layersWith(policy ?? displayPolicy),
  );

  TextDisplayProfile get bodyDisplayProfile =>
      displayProfile(target: TextTarget.body);

  /// חל על המפרשים, הקישורים והתצוגות המקדימות.
  TextDisplayProfile get commentaryDisplayProfile =>
      displayProfile(target: TextTarget.commentary);

  static final Expando<_NikudScan> _nikudScans = Expando<_NikudScan>();

  /// האם בשורות שנטענו יש ניקוד או טעמים. הסריקה נשמרת לכל גרסת תוכן,
  /// והניקוד נשמר ב-[content] גם כשהוא מוסתר בתצוגה.
  bool get contentHasNikud {
    final cached = _cachedNikudScan;
    final found = cached?.found;
    if (found != null) return found;

    final result = cached == null
        ? _rangeHasNikud(0, content.length - 1)
        : cached.ranges.any((range) => _rangeHasNikud(range.first, range.last));
    _nikudScans[content] = _NikudScan(contentVersion, loadedLineFlags, result);
    return result;
  }

  _NikudScan? get _cachedNikudScan {
    final cached = _nikudScans[content];
    if (cached != null &&
        cached.version == contentVersion &&
        identical(cached.loadedLineFlags, loadedLineFlags)) {
      return cached;
    }
    return null;
  }

  /// מעביר לסריקה הבאה רק את הטווחים שהשתנו כשאין ניקוד בתוכן הקודם.
  void reuseNegativeNikudScan(TextBookLoaded previous) {
    final changes = contentChanges;
    if (changes == null ||
        changes.fromVersion != previous.contentVersion ||
        contentVersion != changes.fromVersion + 1 ||
        previous._cachedNikudScan?.found != false) {
      return;
    }
    _nikudScans[content] = _NikudScan(
      contentVersion,
      loadedLineFlags,
      null,
      ranges: changes.ranges,
    );
  }

  bool _rangeHasNikud(int first, int last) {
    for (var i = first; i <= last && i < content.length; i++) {
      if (isContentLineLoaded(i) && hasNikud(content[i])) return true;
    }
    return false;
  }

  bool get removeNikud => bodyDisplayProfile.removeNikud;
  bool get removePunctuation => bodyDisplayProfile.removePunctuation;
  bool get commentaryRemoveNikud => commentaryDisplayProfile.removeNikud;
  bool get commentaryRemovePunctuation =>
      commentaryDisplayProfile.removePunctuation;

  TextDisplaySlot get _bodySlot => TextDisplaySlot(
    target: TextTarget.body,
    view: activeView,
    channel: TextChannel.display,
  );
  TextDisplaySlot get _commentarySlot => TextDisplaySlot(
    target: TextTarget.commentary,
    view: activeView,
    channel: TextChannel.display,
  );

  /// עקיפה זמנית של המפרשים בכרטיסייה, אם קיימת.
  bool? get commentaryRemoveNikudOverride =>
      removeFlagOf(displayOverrides.patchFor(_commentarySlot).nikud);
  bool? get commentaryRemovePunctuationOverride =>
      removeFlagOf(displayOverrides.patchFor(_commentarySlot).punctuation);

  /// האם הספר קיבל ניקוד רק בזכות היותו תנ"ך: המדיניות מנקדת את גופו אך לא
  /// את מפרשיו.
  bool get nikudExemptByTanach =>
      !displayPolicy.resolve(_bodySlot, isTanach: isTanach).removeNikud &&
      displayPolicy.resolve(_commentarySlot, isTanach: isTanach).removeNikud;

  bool get punctuationExemptByTanach =>
      !displayPolicy.resolve(_bodySlot, isTanach: isTanach).removePunctuation &&
      displayPolicy
          .resolve(_commentarySlot, isTanach: isTanach)
          .removePunctuation;

  TextBookLoaded copyWith({
    TextBook? book,
    List<String>? content,
    int? contentVersion,
    ContentLineChanges? contentChanges,
    double? fontSize,
    double? commentatorsFontSize,
    bool clearCommentatorsFontSize = false,
    double? lineHeight,
    bool clearLineHeight = false,
    bool? showLeftPane,
    bool? showSplitView,
    bool? showPageShapeView,
    bool? showFixedPageView,
    List<String>? activeCommentators,
    bool? hasExplicitCommentators,
    List<CommentatorGroup>? commentatorGroups,
    List<String>? availableCommentators,
    Set<String>? unresolvedCommentators,
    bool? commentatorsLoaded,
    bool? commentatorsLoadSucceeded,
    Set<String>? rareCommentators,
    List<Link>? links,
    List<Link>? visibleLinks,
    Set<String>? selectedLinkTypes,
    Map<int, List<Link>>? linksByLine,
    Set<String>? shownCommentators,
    DivineNameSpans? divineNames,
    BookNotes? bookNotes,
    Set<int>? editionHiddenLines,
    List<TocEntry>? tableOfContents,
    bool? removeNikud,
    bool? removePunctuation,
    bool? isTanach,
    BookProtection? protection,
    bool? nikudExemptByTanach,
    bool? punctuationExemptByTanach,
    bool? commentaryRemoveNikudOverride,
    bool? commentaryRemovePunctuationOverride,
    bool clearCommentaryRemoveNikudOverride = false,
    bool clearCommentaryRemovePunctuationOverride = false,
    TextDisplayLayer? displayOverrides,
    TextDisplayLayer? bookDisplayLayer,
    TextDisplayPolicy? displayPolicy,
    bool? supportsContinuousReadingMode,
    bool? continuousReadingMode,
    List<bool>? loadedLineFlags,
    int? selectedIndex,
    ({int line, int requestId, bool isInitial})? searchResultNavigation,
    bool clearSearchResultNavigation = false,
    int? linkSelectionRequestId,
    bool clearSelectedIndex = false,
    Set<int>? selectedIndices,
    bool clearSelectedIndices = false,
    int? selectedHeadingSectionEnd,
    bool clearSelectedHeadingSection = false,
    List<int>? visibleIndices,
    String? searchText,
    Object? searchTextSource,
    Map<String, Map<String, bool>>? searchOptions,
    Map<int, List<String>>? alternativeWords,
    Map<String, String>? spacingValues,
    SearchMode? searchMode,
    int? searchDistance,
    SearchMatchPolicy? matchPolicy,
    InBookSearchOrigin? searchOrigin,
    Object? searchTemplate = preserveInBookSearchTemplate,
    bool? searchWholeWord,
    Set<int>? searchResultLines,
    String? currentTitle,
    String? selectedTextForNote,
    int? selectedTextSectionIndex,
    int? selectedTextStart,
    int? selectedTextEnd,
    bool clearSelectedText = false,
    int? highlightedLine,
    bool clearHighlight = false,
    bool? linksLoading,
    bool? awaitingInitialLinks,
    int? pinpointHighlightIndex,
    String? pinpointHighlightText,
    bool clearPinpointHighlight = false,
    bool clearSearchResultLines = false,
    bool? hasLinksFile,
    // לאיפוס highlightText ו-permanentHighlightLine יש להעביר ערכים מפורשים
    String? highlightText,
    TextHighlightRange? highlightRange,
    bool clearHighlightRange = false,
    bool clearHighlightText = false,
    int? permanentHighlightLine,
    bool clearPermanentHighlight = false,
  }) {
    final nextFixedPage =
        showFixedPageView ??
        (showPageShapeView == true ? false : this.showFixedPageView);
    final nextPageShape =
        !nextFixedPage && (showPageShapeView ?? this.showPageShapeView);
    final nextView = nextPageShape ? TextView.pageShape : TextView.regular;
    final bodySlot = TextDisplaySlot(
      target: TextTarget.body,
      view: nextView,
      channel: TextChannel.display,
    );
    final commentarySlot = TextDisplaySlot(
      target: TextTarget.commentary,
      view: nextView,
      channel: TextChannel.display,
    );
    var overrides = displayOverrides ?? this.displayOverrides;
    if (removeNikud != null) {
      overrides = overrides.merged(
        bodySlot,
        TextDisplayPatch(nikud: visibilityOf(removeNikud)),
      );
    }
    if (removePunctuation != null) {
      overrides = overrides.merged(
        bodySlot,
        TextDisplayPatch(punctuation: visibilityOf(removePunctuation)),
      );
    }
    if (clearCommentaryRemoveNikudOverride) {
      overrides = overrides.withSlot(
        commentarySlot,
        overrides.patchFor(commentarySlot).copyWith(clearNikud: true),
      );
    } else if (commentaryRemoveNikudOverride != null) {
      overrides = overrides.merged(
        commentarySlot,
        TextDisplayPatch(nikud: visibilityOf(commentaryRemoveNikudOverride)),
      );
    }
    if (clearCommentaryRemovePunctuationOverride) {
      overrides = overrides.withSlot(
        commentarySlot,
        overrides.patchFor(commentarySlot).copyWith(clearPunctuation: true),
      );
    } else if (commentaryRemovePunctuationOverride != null) {
      overrides = overrides.merged(
        commentarySlot,
        TextDisplayPatch(
          punctuation: visibilityOf(commentaryRemovePunctuationOverride),
        ),
      );
    }
    var policy = displayPolicy ?? this.displayPolicy;
    if (nikudExemptByTanach != null || punctuationExemptByTanach != null) {
      final body = policy.resolve(
        bodySlot,
        isTanach: isTanach ?? this.isTanach,
      );
      policy = legacyDisplayPolicy(
        removeNikud: body.removeNikud,
        removePunctuation: body.removePunctuation,
        nikudExemptByTanach: nikudExemptByTanach ?? this.nikudExemptByTanach,
        punctuationExemptByTanach:
            punctuationExemptByTanach ?? this.punctuationExemptByTanach,
      );
    }
    return TextBookLoaded(
      book: book ?? this.book,
      content: content ?? this.content,
      contentVersion: contentVersion ?? this.contentVersion,
      contentChanges:
          contentChanges ??
          (content == null &&
                  contentVersion == null &&
                  loadedLineFlags == null &&
                  book == null
              ? this.contentChanges
              : null),
      fontSize: fontSize ?? this.fontSize,
      commentatorsFontSize: clearCommentatorsFontSize
          ? null
          : commentatorsFontSize ?? this.commentatorsFontSize,
      lineHeight: clearLineHeight ? null : lineHeight ?? this.lineHeight,
      showLeftPane: showLeftPane ?? this.showLeftPane,
      showSplitView: showSplitView ?? this.showSplitView,
      showPageShapeView: nextPageShape,
      showFixedPageView: nextFixedPage,
      activeCommentators: activeCommentators ?? this.activeCommentators,
      hasExplicitCommentators:
          hasExplicitCommentators ?? this.hasExplicitCommentators,
      commentatorGroups: commentatorGroups ?? this.commentatorGroups,
      availableCommentators:
          availableCommentators ?? this.availableCommentators,
      unresolvedCommentators:
          unresolvedCommentators ?? this.unresolvedCommentators,
      commentatorsLoaded: commentatorsLoaded ?? this.commentatorsLoaded,
      commentatorsLoadSucceeded:
          commentatorsLoadSucceeded ?? this.commentatorsLoadSucceeded,
      rareCommentators: rareCommentators ?? this.rareCommentators,
      links: links ?? this.links,
      visibleLinks: visibleLinks ?? this.visibleLinks,
      selectedLinkTypes: selectedLinkTypes ?? this.selectedLinkTypes,
      linksByLine: linksByLine ?? this.linksByLine,
      shownCommentators: shownCommentators ?? this.shownCommentators,
      divineNames: divineNames ?? this.divineNames,
      bookNotes: bookNotes ?? this.bookNotes,
      editionHiddenLines: editionHiddenLines ?? this.editionHiddenLines,
      tableOfContents: tableOfContents ?? this.tableOfContents,
      isTanach: isTanach ?? this.isTanach,
      protection: protection ?? this.protection,
      displayOverrides: overrides,
      bookDisplayLayer: bookDisplayLayer ?? this.bookDisplayLayer,
      displayPolicy: policy,
      supportsContinuousReadingMode:
          supportsContinuousReadingMode ?? this.supportsContinuousReadingMode,
      continuousReadingMode:
          continuousReadingMode ?? this.continuousReadingMode,
      loadedLineFlags: loadedLineFlags ?? this.loadedLineFlags,
      visibleIndices: visibleIndices ?? this.visibleIndices,
      selectedIndex: clearSelectedIndex
          ? null
          : (selectedIndex ?? this.selectedIndex),
      searchResultNavigation: clearSearchResultNavigation
          ? null
          : searchResultNavigation ?? this.searchResultNavigation,
      linkSelectionRequestId:
          linkSelectionRequestId ?? this.linkSelectionRequestId,
      selectedIndices: clearSelectedIndices
          ? const {}
          : (selectedIndices ?? this.selectedIndices),
      selectedHeadingSectionEnd:
          clearSelectedIndex ||
              clearSelectedIndices ||
              clearSelectedHeadingSection
          ? null
          : selectedHeadingSectionEnd ?? this.selectedHeadingSectionEnd,
      searchText: searchText ?? this.searchText,
      searchTextSource: searchText == null
          ? this.searchTextSource
          : searchTextSource,
      searchOptions: searchOptions ?? this.searchOptions,
      alternativeWords: alternativeWords ?? this.alternativeWords,
      spacingValues: spacingValues ?? this.spacingValues,
      searchMode: searchMode ?? this.searchMode,
      searchDistance: searchDistance ?? this.searchDistance,
      matchPolicy: matchPolicy ?? this.matchPolicy,
      searchOrigin: searchOrigin ?? this.searchOrigin,
      searchTemplate: identical(searchTemplate, preserveInBookSearchTemplate)
          ? this.searchTemplate
          : searchTemplate as InBookSearchTemplate?,
      searchWholeWord: searchWholeWord ?? this.searchWholeWord,
      searchResultLines: clearSearchResultLines
          ? null
          : (searchResultLines ?? this.searchResultLines),
      readerIdentity: readerIdentity,
      currentTitle: currentTitle ?? this.currentTitle,
      selectedTextForNote: clearSelectedText
          ? null
          : (selectedTextForNote ?? this.selectedTextForNote),
      selectedTextSectionIndex: clearSelectedText
          ? null
          : (selectedTextSectionIndex ?? this.selectedTextSectionIndex),
      selectedTextStart: clearSelectedText
          ? null
          : (selectedTextStart ?? this.selectedTextStart),
      selectedTextEnd: clearSelectedText
          ? null
          : (selectedTextEnd ?? this.selectedTextEnd),
      highlightedLine: clearHighlight
          ? null
          : (highlightedLine ?? this.highlightedLine),
      linksLoading: linksLoading ?? this.linksLoading,
      awaitingInitialLinks: awaitingInitialLinks ?? this.awaitingInitialLinks,
      pinpointHighlightIndex: clearPinpointHighlight
          ? null
          : (pinpointHighlightIndex ?? this.pinpointHighlightIndex),
      pinpointHighlightText: clearPinpointHighlight
          ? null
          : (pinpointHighlightText ?? this.pinpointHighlightText),
      hasLinksFile: hasLinksFile ?? this.hasLinksFile,
      highlightText: clearHighlightText
          ? ''
          : (highlightText ?? this.highlightText),
      highlightRange:
          clearHighlightRange || clearHighlightText || clearPermanentHighlight
          ? null
          : (highlightRange ?? this.highlightRange),
      permanentHighlightLine: clearPermanentHighlight
          ? null
          : (permanentHighlightLine ?? this.permanentHighlightLine),
    );
  }

  /// האם השורה [index] מודגשת כרקע קבוע (ללא highlightText פעיל).
  bool isPermanentHighlight(int index) =>
      permanentHighlightLine == index && highlightText.isEmpty;

  /// האם השורה [index] נמצאת בטווח הטקסט המודגש מהקישור.
  bool isHighlightYellowBackground(int index) =>
      highlightText.isNotEmpty &&
      (highlightRange?.containsLine(index) ?? permanentHighlightLine == index);

  @override
  List<Object?> get props => [
    book.title,
    book.id,
    // שדות שההעשרה ברקע (UpdateResolvedBookId) מעדכנת — בלעדיהם ה-emit
    // של העדכון נבלע כשווה-ערך והדיאלוגים לא רואים את הקטגוריות.
    book.heCategories,
    book.author,
    book.heEra,
    contentVersion,
    content.length,
    fontSize,
    commentatorsFontSize,
    lineHeight,
    showLeftPane,
    showSplitView,
    showPageShapeView,
    showFixedPageView,
    // השוואה לפי תוכן (לא רק אורך) — אחרת החלפת מפרש אחד באחר באותו אורך
    // נבלעת ע"י השוואת ה-state והבחירה לא מתעדכנת.
    activeCommentators,
    hasExplicitCommentators,
    commentatorGroups,
    divineNames,
    bookNotes,
    _SetProp(editionHiddenLines),
    availableCommentators.length,
    _SetProp(unresolvedCommentators),
    commentatorsLoaded,
    commentatorsLoadSucceeded,
    _SetProp(rareCommentators),
    links.length,
    visibleLinks.length,
    _SetProp(shownCommentators),
    // השוואה לפי תוכן — החלפת סוג אחד באחר שומרת על אותו גודל ותיבלע
    // בהשוואת ה-state, והסינון לא יתעדכן.
    _SetProp(selectedLinkTypes),
    tableOfContents.length,
    isTanach,
    protection,
    displayOverrides,
    bookDisplayLayer,
    displayPolicy,
    supportsContinuousReadingMode,
    continuousReadingMode,
    visibleIndices,
    selectedIndex,
    searchResultNavigation,
    linkSelectionRequestId,
    _SetProp(selectedIndices),
    selectedHeadingSectionEnd,
    searchText,
    searchTextSource,
    _SearchOptionsProp(searchOptions),
    _AlternativeWordsProp(alternativeWords),
    _SpacingValuesProp(spacingValues),
    searchMode,
    searchDistance,
    matchPolicy,
    searchOrigin,
    searchTemplate,
    searchWholeWord,
    _SetProp(searchResultLines),
    currentTitle,
    selectedTextForNote,
    selectedTextSectionIndex,
    selectedTextStart,
    selectedTextEnd,
    highlightedLine,
    linksLoading,
    awaitingInitialLinks,
    pinpointHighlightIndex,
    pinpointHighlightText,
    hasLinksFile,
    highlightText,
    highlightRange,
    permanentHighlightLine,
  ];
}

class _NikudScan {
  final int version;
  final List<bool>? loadedLineFlags;
  final bool? found;
  final List<ContentLineRange> ranges;

  const _NikudScan(
    this.version,
    this.loadedLineFlags,
    this.found, {
    this.ranges = const [],
  });
}
