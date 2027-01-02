import 'package:equatable/equatable.dart';
import 'package:otzaria/divine_names/models/divine_name_spans.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/utils/text/text_highlight_range.dart';

sealed class TextBookEvent extends Equatable {
  const TextBookEvent();

  @override
  List<Object?> get props => [];
}

class LoadContent extends TextBookEvent {
  /// מיקום הכרטיסייה בעת יצירת הקורא, אם קורא תוסף כבר שינה אותו.
  /// משפיע על טעינה ראשונה בלבד; טעינה חוזרת שומרת את המיקום הטעון.
  final int? startIndex;
  final double fontSize;
  final bool showSplitView;
  final bool removeNikud;
  final bool preserveState; // Whether to preserve current state during reload
  final bool loadCommentators; // Whether to load commentators
  final bool
  forceCloseLeftPane; // Force close left pane (for side-by-side mode)
  // When true and state is already loaded, keep current removeNikud (user's
  // per-book toggle) instead of applying the new value from settings.
  // Use this for font-only reloads where nikud settings did NOT change.
  final bool preserveRemoveNikud;
  // כמו preserveRemoveNikud עבור הסתרת פיסוק, שאין לה הגדרה גלובלית.
  // ברירת המחדל false — `_resetPerBookSettings` סומך עליה כדי לאפס את המצב.
  final bool preserveRemovePunctuation;
  // When true and state is already loaded, keep current continuousReadingMode.
  // ברירת המחדל false — `_resetPerBookSettings` סומך עליה כדי לאפס את המצב.
  // הצרכן היחיד שצריך true הוא ה-listener על שינוי גופן/ניקוד שלא אמור
  // לכבות מצב רצף שהמשתמש בחר.
  final bool preserveContinuousReadingMode;
  final bool preserveCommentatorsFontSize;

  const LoadContent({
    this.startIndex,
    required this.fontSize,
    required this.showSplitView,
    required this.removeNikud,
    this.preserveState = false, // Default to false for backward compatibility
    this.loadCommentators = true, // Default to true for backward compatibility
    this.forceCloseLeftPane = false, // Default to false
    this.preserveRemoveNikud =
        false, // Default to false for backward compatibility
    this.preserveRemovePunctuation = false,
    this.preserveContinuousReadingMode = false,
    this.preserveCommentatorsFontSize = false,
  });

  @override
  List<Object?> get props => [
    startIndex,
    fontSize,
    showSplitView,
    removeNikud,
    preserveState,
    loadCommentators,
    forceCloseLeftPane,
    preserveRemoveNikud,
    preserveRemovePunctuation,
    preserveContinuousReadingMode,
    preserveCommentatorsFontSize,
  ];
}

/// החלפת מצב קריאה רציף. **רינדור בלבד** — לא משנה content, search, links,
/// selectedIndex, או visibleIndices (שנותרים ברמת שורות מקור).
/// החלת טלאי תצוגה על [target] בתצוגה הפעילה — עקיפה זמנית של הכרטיסייה,
/// ואופציונלית שמירה לקובץ הספר (כש"שמירת התאמות לכל ספר" מופעלת).
class ApplyDisplayPatch extends TextBookEvent {
  final TextTarget target;
  final TextDisplayPatch patch;
  final bool persistToBook;

  const ApplyDisplayPatch({
    required this.target,
    required this.patch,
    this.persistToBook = false,
  });

  @override
  List<Object?> get props => [target, patch, persistToBook];
}

/// ציוני המפרשים השמורים לספר, כשהקריאה שלהם הסתיימה אחרי הטעינה (#7663).
/// [generation] — תוקף הקריאה מול טעינה חוזרת או איפוס.
class ApplySavedAnchorMarkers extends TextBookEvent {
  final TextBook book;
  final TextDisplayLayer layer;
  final int generation;

  const ApplySavedAnchorMarkers(this.book, this.layer, this.generation);

  @override
  List<Object?> get props => [book, layer, generation];
}

/// מנקה את כל העקיפות הזמניות של הכרטיסייה (גוף ומפרשים, כל התצוגות),
/// וכשההתאמות פר-ספר פעילות — גם את טלאי התצוגה של הספר.
class ClearDisplayOverrides extends TextBookEvent {
  const ClearDisplayOverrides();
}

class ToggleContinuousReadingMode extends TextBookEvent {
  final bool enabled;

  const ToggleContinuousReadingMode(this.enabled);

  @override
  List<Object?> get props => [enabled];
}

class UpdateFontSize extends TextBookEvent {
  final double fontSize;

  const UpdateFontSize(this.fontSize);

  @override
  List<Object?> get props => [fontSize];
}

/// גודל גופן המפרשים / מרווח השורות של הספר הזה בלבד (#2306).
class UpdateBookReadingMetrics extends TextBookEvent {
  final double? commentatorsFontSize;
  final double? lineHeight;

  /// הערכים שניתנו שווים להגדרה הכללית: הספר חוזר לרשת אותה, כמו בקובץ שלו.
  final bool inherit;

  const UpdateBookReadingMetrics({
    this.commentatorsFontSize,
    this.lineHeight,
    this.inherit = false,
  });

  @override
  List<Object?> get props => [commentatorsFontSize, lineHeight, inherit];
}

class ToggleLeftPane extends TextBookEvent {
  final bool show;

  const ToggleLeftPane(this.show);

  @override
  List<Object?> get props => [show];
}

class ToggleSplitView extends TextBookEvent {
  final bool show;

  /// false: שינוי שאינו בחירת תצוגה (הגדרת הספר, פתיחת הערות) ואינו נשמר.
  final bool remember;

  const ToggleSplitView(this.show, {this.remember = true});

  @override
  List<Object?> get props => [show, remember];
}

class TogglePageShapeView extends TextBookEvent {
  final bool show;

  /// false: מעבר שאינו בחירת המשתמש (למשל מתוסף) ואינו נשמר.
  final bool remember;

  const TogglePageShapeView(this.show, {this.remember = true});

  @override
  List<Object?> get props => [show, remember];
}

class ToggleFixedPageView extends TextBookEvent {
  final bool show;

  /// false: מעבר בלי לשמור העדפה, למשל כשנתוני צורת הדף חסרים זמנית.
  final bool remember;

  const ToggleFixedPageView(this.show, {this.remember = true});

  @override
  List<Object?> get props => [show, remember];
}

/// חזרה זמנית לקורא הטקסט בעקבות כשל אימות של צורת הדף.
class FallbackFromFixedPageView extends ToggleFixedPageView {
  const FallbackFromFixedPageView(this.navigationEpoch) : super(false);

  final int navigationEpoch;

  @override
  List<Object?> get props => [navigationEpoch];
}

class UpdateCommentators extends TextBookEvent {
  final List<String> commentators;

  /// אמת = פעולת משתמש (בחירה ידנית). שקר = בחירה אוטומטית של ברירת מחדל,
  /// שמוחלת רק כל עוד המשתמש לא נגע בבחירה ואין מפרשים פעילים.
  final bool isUserAction;

  /// שחזור בחירה שמורה פר-ספר. מוחל כל עוד המשתמש לא בחר ידנית בסשן הנוכחי,
  /// וגובר על בחירה אוטומטית (כגון 'הערות') כי זו בחירה אמיתית קודמת.
  final bool isRestore;

  /// שינוי סדר תצוגה בלבד, ללא שמירה וטעינה מחודשת של קישורים.
  final bool displayOrderOnly;

  /// בחירה מפעולת פתיחה, שחלה על הטאב בלבד.
  final bool isOpeningSelection;

  const UpdateCommentators(
    this.commentators, {
    this.isUserAction = true,
    this.isRestore = false,
    this.displayOrderOnly = false,
  }) : isOpeningSelection = false;

  const UpdateCommentators.forOpening(this.commentators)
    : isUserAction = false,
      isRestore = false,
      displayOrderOnly = false,
      isOpeningSelection = true;

  @override
  List<Object?> get props => [
    commentators,
    isUserAction,
    isRestore,
    displayOrderOnly,
    isOpeningSelection,
  ];
}

/// עדכון סוגי הקישורים המוצגים בפאנל הקישורים. קבוצה ריקה = הצג הכל.
class UpdateLinkTypeFilter extends TextBookEvent {
  final Set<String> linkTypes;

  const UpdateLinkTypeFilter(this.linkTypes);

  @override
  List<Object?> get props => [linkTypes];
}

class UpdateVisibleIndecies extends TextBookEvent {
  final List<int> visibleIndecies;

  final String? currentTitle;

  const UpdateVisibleIndecies(this.visibleIndecies, {this.currentTitle});

  @override
  List<Object?> get props => [visibleIndecies, currentTitle];
}

abstract class TextBookSelectionEvent extends TextBookEvent {
  const TextBookSelectionEvent();
}

class UpdateSelectedIndex extends TextBookSelectionEvent {
  final int? index;

  /// Ctrl+לחיצה: מוסיף/מסיר את [index] מהבחירה הקיימת במקום להחליפה.
  final bool additive;

  const UpdateSelectedIndex(this.index, {this.additive = false});

  @override
  List<Object?> get props => [index, additive];
}

/// בוחר את כל טווח הכותרת לצורך מפרשים וקישורים, בלי לשנות את עוגני המקור.
class SelectHeadingSection extends UpdateSelectedIndex {
  const SelectHeadingSection(int super.index);
}

/// בחירה מפורשת בתוצאת חיפוש; גם בחירה חוזרת באותה שורה היא ניווט חדש.
class SelectSearchResult extends UpdateSelectedIndex {
  const SelectSearchResult(super.index) : assert(index != null);
}

class HighlightLine extends TextBookEvent {
  final int lineIndex;

  const HighlightLine(this.lineIndex);

  @override
  List<Object?> get props => [lineIndex];
}

/// מדגיש לרגע את [line] כשהיא גלויה בפועל בטאב הפעיל; זמן ההדגשה נספר משם.
class HighlightLineWhenVisible extends TextBookEvent {
  final int line;
  final int? navigationEpoch;

  const HighlightLineWhenVisible(this.line, {this.navigationEpoch});

  @override
  List<Object?> get props => [line, navigationEpoch];
}

class ClearHighlightedLine extends TextBookEvent {
  final int? lineIndex;

  const ClearHighlightedLine([this.lineIndex]);

  @override
  List<Object?> get props => [lineIndex];
}

/// מחיל highlight מ-deep link על לשונית קיימת (כשהספר כבר פתוח).
class ApplyMarkHighlight extends TextBookEvent {
  final String highlightText;
  final TextHighlightRange? highlightRange;
  final int? permanentHighlightLine;

  const ApplyMarkHighlight({
    this.highlightText = '',
    this.highlightRange,
    this.permanentHighlightLine,
  });

  @override
  List<Object?> get props => [
    highlightText,
    highlightRange,
    permanentHighlightLine,
  ];
}

/// בוחר את [line] כשהקורא מציג אותה. ערך null מבטל בקשה ממתינה.
class SelectLineWhenVisible extends TextBookSelectionEvent {
  final int? line;

  const SelectLineWhenVisible(this.line);

  @override
  List<Object?> get props => [line];
}

class UpdateSearchText extends TextBookEvent {
  final String text;

  /// זהות חלונית החיפוש. חיפוש חיצוני מקבל זהות חדשה לכל אירוע.
  final Object? textSource;
  final Map<String, Map<String, bool>>? searchOptions;
  final Map<int, List<String>>? alternativeWords;
  final Map<String, String>? spacingValues;
  final SearchMode? searchMode;
  final int? searchDistance;
  final SearchMatchPolicy? matchPolicy;
  final InBookSearchOrigin? searchOrigin;
  final Object? searchTemplate;

  /// האם החיפוש הפשוט דורש מילים שלמות. ראו [TextBookLoaded.searchWholeWord].
  final bool? searchWholeWord;

  const UpdateSearchText(
    this.text, {
    this.textSource,
    this.searchOptions,
    this.alternativeWords,
    this.spacingValues,
    this.searchMode,
    this.searchDistance,
    this.matchPolicy,
    this.searchOrigin,
    this.searchTemplate = preserveInBookSearchTemplate,
    this.searchWholeWord,
  });

  @override
  List<Object?> get props => [
    text,
    textSource,
    searchOptions,
    alternativeWords,
    spacingValues,
    searchMode,
    searchDistance,
    matchPolicy,
    searchOrigin,
    searchTemplate,
    searchWholeWord,
  ];
}

/// שורות הספר שחיפוש המנוע החזיר — ראו [TextBookLoaded.searchResultLines].
class UpdateSearchResultLines extends TextBookEvent {
  final Set<int> lines;

  const UpdateSearchResultLines(this.lines);

  @override
  List<Object?> get props => [lines];
}

class ApplyFullBookContent extends TextBookEvent {
  final String bookTitle;
  final List<String> content;

  const ApplyFullBookContent({
    required this.bookTitle,
    required this.content,
  });

  @override
  List<Object?> get props => [bookTitle, content];
}

class ApplyBookContentRange extends TextBookEvent {
  final String bookTitle;
  final int startLine;
  final int totalLines;
  final List<String> lines;

  const ApplyBookContentRange({
    required this.bookTitle,
    required this.startLine,
    required this.totalLines,
    required this.lines,
  });

  @override
  List<Object?> get props => [bookTitle, startLine, totalLines, lines];
}

/// טווח שורות בודד עבור [ApplyBookContentRanges].
typedef BookContentRangeChunk = ({
  int startLine,
  int totalLines,
  List<String> lines,
});

/// החלת כמה טווחי תוכן ב-emission יחיד — חימום הרקע צובר chunks ושולח
/// באצווה כדי לא לגרור rebuild של ה-viewport על כל chunk.
class ApplyBookContentRanges extends TextBookEvent {
  final String bookTitle;
  final List<BookContentRangeChunk> ranges;

  const ApplyBookContentRanges({
    required this.bookTitle,
    required this.ranges,
  });

  @override
  List<Object?> get props => [bookTitle, ranges];
}

/// דיווח נראות הטאב (מוצג/ברקע). טאב רקע משחרר את תוכן הספר לחלון סביב
/// המיקום הנוכחי ומשהה את חימום הרקע; טאב שנחשף שוב חוזר ונטען.
class SetTabVisibility extends TextBookEvent {
  final bool visible;

  /// האם מותר לחמם את מטמון התוכן ברקע.
  ///
  /// מושבת כשהטאב מפוצל לכמה חלוניות: החימום טוען את הספר כולו, וכמה
  /// חלוניות שמחממות במקביל מכפילות את צריכת הזיכרון בכל אחת מהן.
  final bool allowBackgroundWarming;

  const SetTabVisibility(this.visible, {this.allowBackgroundWarming = true});

  @override
  List<Object?> get props => [visible, allowBackgroundWarming];
}

class UpdateSelectedTextForNote extends TextBookEvent {
  final String? text;
  final int? sectionIndex;
  final int? start;
  final int? end;

  const UpdateSelectedTextForNote({
    required this.text,
    required this.sectionIndex,
    required this.start,
    required this.end,
  });

  @override
  List<Object?> get props => [text, sectionIndex, start, end];
}

/// Event to update links after they're loaded in background
class UpdateLinks extends TextBookEvent {
  final List<dynamic> links;
  final bool replaceExisting;
  final String? targetBookTitlesSignature;

  /// שורות (0-based, כולל) שהקישורים הקיימים בהן נשמרים; null = כולם.
  final ({int start, int end})? retainLines;

  const UpdateLinks(
    this.links, {
    this.replaceExisting = false,
    this.targetBookTitlesSignature,
    this.retainLines,
  });

  @override
  List<Object?> get props => [
    links,
    replaceExisting,
    targetBookTitlesSignature,
    retainLines,
  ];
}

/// ההמתנה לציוני המפרשים בפתיחה הסתיימה בלי קישורים להחיל (כשל, חלון שכבר
/// נטען, או גבול ההמתנה): הטקסט מוצג כמו שהוא (issue #6610).
class InitialLinksSettled extends TextBookEvent {
  const InitialLinksSettled({this.targetBookTitlesSignature});

  /// חתימת הבחירה שתוצאתה כבר ידועה. null כשחלף זמן ההמתנה.
  final String? targetBookTitlesSignature;

  @override
  List<Object?> get props => [targetBookTitlesSignature];
}

/// המפרשים שהקורא מציג — יעדי הטעינה הרגילה של הקישורים (issue #6994).
class UpdateShownCommentators extends TextBookEvent {
  final Set<String> titles;

  const UpdateShownCommentators(this.titles);

  @override
  List<Object?> get props => [titles];
}

class SetLinksLoading extends TextBookEvent {
  final bool isLoading;

  const SetLinksLoading(this.isLoading);

  @override
  List<Object?> get props => [isLoading];
}

/// Event to update available commentators after background loading
class UpdateAvailableCommentators extends TextBookEvent {
  final List<String> availableCommentators;
  final List<dynamic> commentatorGroups;
  final Set<String> rareCommentators;
  final List<String>? restoredSelection;
  final Set<String> unresolvedCommentators;
  final bool loadSucceeded;

  const UpdateAvailableCommentators(
    this.availableCommentators,
    this.commentatorGroups, {
    this.rareCommentators = const {},
    this.restoredSelection,
    this.unresolvedCommentators = const {},
    this.loadSucceeded = true,
  });

  @override
  List<Object?> get props => [
    availableCommentators,
    commentatorGroups,
    rareCommentators,
    restoredSelection,
    unresolvedCommentators,
    loadSucceeded,
  ];
}

class RefreshCommentatorVisibility extends TextBookEvent {
  const RefreshCommentatorVisibility();
}

/// קובע את שולחן העבודה שלפיו נטענות ונשמרות הגדרות הספר.
class SetBookWorkspace extends TextBookEvent {
  final String? workspaceId;

  const SetBookWorkspace(this.workspaceId);

  @override
  List<Object?> get props => [workspaceId];
}

class RefreshLinksForCurrentWindow extends TextBookEvent {
  final String reason;
  final String? workspaceId;

  /// מפרשי הטורים בפועל, כאשר המסך מציג חלופות לבחירה השמורה.
  final ({TextBook book, List<String> titles})? pageShapeTargets;

  /// false: חלון שכבר טעון לאותם מפרשים אינו נשלף שוב.
  final bool force;

  const RefreshLinksForCurrentWindow({
    this.reason = 'manual',
    this.workspaceId,
    this.pageShapeTargets,
    this.force = true,
  });

  @override
  List<Object?> get props => [reason, workspaceId, pageShapeTargets, force];
}

/// טוען את כל הקישורים (ללא סינון מפרשים) עבור טווח שורות נתון.
/// משמש לכרטסיית מפרשים עצמאית.
class LoadAllLinksForIndices extends TextBookEvent {
  final List<int> indices;

  const LoadAllLinksForIndices(this.indices);

  @override
  List<Object?> get props => [indices];
}

/// מופעי שמות הקודש של הספר [bookTitle] (במהדורה [versionTitle]) נטענו ברקע.
class UpdateDivineNames extends TextBookEvent {
  final String bookTitle;
  final String? versionTitle;
  final DivineNameSpans spans;

  const UpdateDivineNames({
    required this.bookTitle,
    required this.versionTitle,
    required this.spans,
  });

  @override
  List<Object?> get props => [bookTitle, versionTitle, spans];
}

/// מעדכן את ה-ID וה-heCategories של הספר הנוכחי לאחר העשרה אסינכרונית.
/// נשלח מ-_enrichHeCategoriesInBackground כאשר נמצאו ערכים חדשים.
class UpdateResolvedBookId extends TextBookEvent {
  final String bookTitle;
  final int? resolvedId;
  final String? heCategories;
  final String? author;
  final String? heEra;

  const UpdateResolvedBookId({
    required this.bookTitle,
    this.resolvedId,
    this.heCategories,
    this.author,
    this.heEra,
  });

  @override
  List<Object?> get props => [
    bookTitle,
    resolvedId,
    heCategories,
    author,
    heEra,
  ];
}
