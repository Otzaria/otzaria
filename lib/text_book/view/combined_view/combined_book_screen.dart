import 'package:otzaria/text_book/utils/link_target_report.dart';
import 'package:otzaria/widgets/navigation/search_result_navigator.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/text_book/view/initial_links_cover.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/text_book/utils/book_note_report.dart';
import 'package:otzaria/text_book/view/widgets/selection_gutter_painter.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/text_book/utils/reader_paragraph_copy.dart';
import 'package:otzaria/text_book/utils/reader_menu_entries.dart';
import 'package:otzaria/text_book/utils/text_mark_selection.dart';
import 'package:otzaria/text_book/utils/reader_plugin_menu_entries.dart';
import 'package:otzaria/book_common/utils/commentators_menu.dart';
import 'package:otzaria/book_common/utils/reader_context_menu.dart';
import 'package:otzaria/text_display/view/copy_as_menu.dart';

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show ValueListenable, ValueNotifier, listEquals, setEquals;
import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kPrimaryMouseButton;
import 'package:flutter/material.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';
import 'package:otzaria/text_book/view/reading_viewport/reading_scrollbar_label.dart';
import 'package:otzaria/text_book/view/split_book_next_part_button.dart';

import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/widgets/lists/scroll_position_reanchor.dart';
import 'package:otzaria/widgets/text/rtl_selection_shortcuts.dart';
import 'package:otzaria/widgets/text/selection_copy_shortcuts.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/widgets/misc/smooth_wheel_scroll.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/models/commentary_scroll_request.dart';
import 'package:otzaria/text_book/view/commentary_list_base.dart';
import 'package:otzaria/text_book/view/sibling_commentaries_menu.dart';
import 'package:otzaria/utils/ui/context_menu_utils.dart';
import 'package:otzaria/widgets/misc/progressive_scrolling.dart';
import 'package:otzaria/widgets/misc/keep_selection_focus_node.dart';
import 'package:otzaria/widgets/misc/navigation_key_tracker.dart';
import 'package:positioned_sliver_list/positioned_list.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/utils/navigation/talmud_bavli_open_format.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/personal_notes/personal_notes_system.dart';
import 'package:otzaria/personal_notes/utils/note_collection_utils.dart';
import 'package:otzaria/personal_notes/widgets/personal_notes_sidebar.dart';
import 'package:otzaria/personal_notes/utils/personal_note_source_selection.dart';
import 'package:otzaria/bookmarks/utils/section_bookmark.dart';
import 'package:otzaria/core/messages/text_book_messages.dart';
import 'package:otzaria/core/share/shared_selection.dart';
import 'package:otzaria/core/windowing/device_chrome.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/utils/literal_search_pattern.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart'
    show SkeletonLinesObserver, SkeletonLinesTracker;
import 'package:otzaria/widgets/feedback/scrollable_positioned_list_scrollbar.dart';
import 'package:otzaria/widgets/layout/reading_area_width.dart';
import 'package:otzaria/widgets/selection/item_selection_container.dart';
import 'package:otzaria/widgets/selection/pen_selection_gestures.dart';
import 'package:otzaria/widgets/smart_text/smart_text.dart';
import 'package:otzaria/text_book/view/selection/text_selection_manager.dart';
import 'package:otzaria/text_book/view/selection/selection_sync_controller.dart';
import 'package:otzaria/text_book/utils/reader_build_policy.dart';
import 'package:otzaria/text_book/view/selection/enhanced_gesture_detector.dart';
import 'package:otzaria/text_book/view/selection/selection_persistence.dart';
import 'package:otzaria/book_common/selection/selection_hit_test.dart';
import 'package:otzaria/text_book/view/selection/selected_text_copy.dart';
import 'package:otzaria/text_book/services/reader_selection_copy_service.dart';
import 'package:otzaria/text_book/view/selection/selected_text_drag.dart';
import 'package:otzaria/book_common/selection/selected_text_restore.dart';
import 'package:otzaria/book_common/selection/commentary_selection.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/book_protection/utils/copy_guard.dart';
import 'package:otzaria/text_book/view/error_report_dialog.dart';
import 'package:otzaria/text_book/view/widgets/book_source_banner.dart';
import 'package:otzaria/tools/dictionary/repository/dictionary_lookup_repository.dart';
import 'package:otzaria/tools/dictionary/widgets/laaz_commentary_subblock.dart';
import 'package:otzaria/plugins/services/plugin_runtime_dispatcher.dart';
import 'package:otzaria/plugins/services/plugin_correction_session_service.dart';
import 'package:otzaria/plugins/view/plugin_correction_paragraph.dart';
import 'package:otzaria/plugins/services/plugin_highlight_reveal_service.dart';
import 'package:otzaria/plugins/models/plugin_book_identity.dart';
import 'package:otzaria/text_book/utils/commentators_context_menu.dart';
import 'package:otzaria/text_book/utils/toc_section_range.dart';
import 'package:otzaria/text_book/utils/inline_notes_utils.dart'
    as inline_notes;
import 'package:otzaria/book_common/utils/link_anchor_markers.dart';
import 'package:otzaria/book_common/utils/link_anchor_regions.dart';
import 'package:otzaria/text_book/utils/link_preview_utils.dart';
import 'package:otzaria/text_book/utils/numbered_note_markers.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';
import 'package:otzaria/text_book/utils/note_inline_render.dart';
import 'package:otzaria/text_book/utils/reading_segments.dart';
import 'package:otzaria/text_book/utils/reading_segment_navigation.dart';
import 'package:otzaria/text_book/utils/section_search_utils.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/text_book/utils/inline_section_marks_loader.dart';
import 'package:otzaria/text_book/utils/inline_section_markers.dart';
import 'package:otzaria/text_book/utils/daf_heading_range.dart';
import 'package:otzaria/text_book/utils/section_source_links.dart';
import 'package:otzaria/text_book/view/reader_line/reader_line_item.dart';
import 'package:otzaria/text_book/view/reader_line/reader_line_render.dart';
import 'package:otzaria/text_book/view/reader_line/reader_line_spec.dart';
import 'package:otzaria/text_book/view/widgets/unloaded_paragraph_placeholder.dart';
import 'package:otzaria/text_book/view/widgets/reading_extent_estimation.dart';
import 'package:otzaria/text_book/utils/per_book_display_settings.dart';
import 'package:otzaria/theme/theme_exports.dart';

class CombinedView extends StatefulWidget {
  const CombinedView({
    super.key,
    required this.data,
    required this.openBookCallback,
    required this.openLeftPaneTab,
    required this.textSize,
    required this.showCommentaryAsExpansionTiles,
    required this.tab,
    this.onSelectedTextChanged,
    this.isPreviewMode = false,
    this.onOpenPersonalNotes,
    this.onOpenCommentaryPersonalNote,
    this.onOpenCommentatorsPane,
    this.onOpenCommentatorsPaneWithFilter,
    this.onCommentaryPaneScrollRequested,
    this.commentatorJumpRequests,
    this.onOpenLinksPane,
    this.isCommentatorsTabActive,
    this.isLinksTabActive,
    this.isPersonalNotesTabActive,
    this.selectionSyncController,
  });

  final List<String> data;
  final Function(OpenedTab) openBookCallback;
  final void Function(int, {String? searchText}) openLeftPaneTab;
  final double textSize;
  final bool showCommentaryAsExpansionTiles;
  final TextBookTab tab;
  final void Function(String? text, int? lineIndex, int? column)?
  onSelectedTextChanged;
  final bool isPreviewMode;
  final VoidCallback? onOpenPersonalNotes;
  final void Function(Link link, int lineNumber)? onOpenCommentaryPersonalNote;
  final VoidCallback? onOpenCommentatorsPane;
  final VoidCallback? onOpenCommentatorsPaneWithFilter;

  /// לחיצה על עוגן-אות במצב "מפרשים בצד": ההורה מזרים את שם המפרש ואת
  /// [commentaryLinkKey] של הקטע אל פאנל המפרשים, שאינו בעץ הזה.
  final void Function(String title, String? linkKey, int? sourceLine)?
  onCommentaryPaneScrollRequested;

  /// "עבור למפרש" מרשימת הבחירה במצב "מפרשים מתחת" (#8126): הכרטיס של
  /// הפסקה הנבחרת נגלל אל המפרש, כמו בבחירתו מתפריט הלחצן הימני.
  final ValueListenable<CommentaryScrollRequest?>? commentatorJumpRequests;
  final VoidCallback? onOpenLinksPane;
  final bool Function()? isCommentatorsTabActive;
  final bool Function()? isLinksTabActive;
  final bool Function()? isPersonalNotesTabActive;
  final SelectionSyncController? selectionSyncController;

  @override
  State<CombinedView> createState() => _CombinedViewState();
}

@visibleForTesting
bool shouldOpenPreviewLinkInBook(Link link) =>
    LinkTypes.normalize(link.connectionType) == LinkTypes.linker;

@visibleForTesting
List<String> activatePreviewCommentator({
  required List<String> activeCommentators,
  required Link link,
}) {
  final title = utils.getTitleFromPath(link.path2);
  if (title.isEmpty || activeCommentators.contains(title)) {
    return activeCommentators;
  }
  return [...activeCommentators, title];
}

@visibleForTesting
List<Link> buildCombinedViewContextMenuLinksForParagraph({
  required Map<int, List<Link>> linksByLine,
  required int paragraphIndex,
  int? endIndex,
  List<Link>? queriedLinks,
  TextBookLoaded? sectionState,
  LinkAnchorSelection? selection,
}) => paragraphReferenceLinks(
  linksByLine: linksByLine,
  paragraphIndex: paragraphIndex,
  endIndex: endIndex,
  queriedLinks: queriedLinks,
  sectionState: sectionState,
  selection: selection,
);

/// מחזירה האם לשורה [index] יש מפרשים להצגה במצב "מפרשים מתחת".
///
/// מתחשבת גם במפרש ההערות הוירטואלי ([kNotesCommentatorTitle]): אם הוא
/// פעיל ויש הערות inline בשורה, יש מה להציג — גם כשאין קישורי מפרשים
/// אמיתיים. אחרת בודקת קישורי COMMENTARY/TARGUM למפרשים הפעילים.
@visibleForTesting
bool hasCommentariesForLine({
  required List<String> activeCommentators,
  required List<String> content,
  required Map<int, List<Link>> linksByLine,
  required int index,
  BookNotes? bookNotes,
}) {
  if (activeCommentators.contains(kNotesCommentatorTitle) &&
      inline_notes.notesForLines(content, [
        index,
      ], dbNotes: bookNotes).isNotEmpty) {
    return true;
  }

  final lineLinks = linksByLine[index + 1];
  if (lineLinks == null || lineLinks.isEmpty) return false;

  final activeCommentatorsSet = activeCommentators.toSet();
  String? lastPath;
  String? lastTitle;

  return lineLinks.any((link) {
    if (!LinkTypes.isDependentTextLink(link.connectionType)) return false;
    if (link.path2 != lastPath) {
      lastPath = link.path2;
      lastTitle = utils.getTitleFromPath(link.path2);
    }
    return lastTitle != null && activeCommentatorsSet.contains(lastTitle!);
  });
}

/// מטמון מוגבל לרינדור שורות חלון הבחירה לאורך גרירה אחת.
/// אינו מחזיק את רשימת שורות המקור.
@visibleForTesting
class SelectionLineCache {
  static const _maxLines = 2000;
  // עד 256 KiB של תוכן UTF-16, בנוסף לתקורת המפה והמחרוזות.
  static const _maxCharacters = 128 * 1024;
  int _characters = 0;
  final Map<int, SelectionLine> _lines = {};
  WeakReference<List<String>>? _data;
  RenderSettings? _settings;
  Object? _markerKey;

  /// [injectMarkers] מזריק ציונים; [markerKey] מזהה את נתוניהם והפרופיל,
  /// ונשאר זהה בעדכוני גרירה שאינם משנים אותם.
  SelectionLine Function(int index) lines(
    List<String> data,
    RenderSettings settings, {
    String Function(String rawLine, int index)? injectMarkers,
    List<String> Function(int index)? blockHeadings,
    Object? markerKey,
  }) {
    if (!identical(_data?.target, data) ||
        _settings != settings ||
        _markerKey != markerKey) {
      clear();
      _data = WeakReference(data);
      _settings = settings;
      _markerKey = markerKey;
    }
    SelectionLine render(int i) => renderSelectionLineWithMarkers(
      rawText: injectMarkers?.call(data[i], i) ?? data[i],
      settings: settings,
      blockHeadings: blockHeadings?.call(i) ?? const [],
    );
    return (i) {
      final cached = _lines[i];
      if (cached != null) return cached;
      final line = render(i);
      if (_lines.length < _maxLines &&
          _characters + line.text.length <= _maxCharacters) {
        _lines[i] = line;
        _characters += line.text.length;
      }
      return line;
    };
  }

  void clear() {
    _lines.clear();
    _characters = 0;
    _data = null;
    _settings = null;
    _markerKey = null;
  }
}

@visibleForTesting
({
  String text,
  Link? link,
  SourceSelection? source,
  Future<CommentaryCopyGuard?> Function()? copyGuard,
})?
commentarySelectionForCopy({
  required SelectionSyncController? controller,
  required Object mainTextOwner,
}) {
  final text = controller?.activeSelectionText;
  if (controller == null ||
      identical(controller.activeOwner, mainTextOwner) ||
      text == null ||
      text.trim().isEmpty) {
    return null;
  }
  return (
    text: text,
    link: controller.activeSelectionLink,
    source: controller.activeSourceSelection,
    copyGuard: controller.activeCopyGuard,
  );
}

/// מעבד טקסט גולמי לפי פרופיל ערוץ ההעתקה, כך שפעולת "העתק את כל הפסקה"
/// תשקף את מה שמוצג בפועל על המסך.
@visibleForTesting
String applyDisplayTextPreferences({
  required String text,
  required TextDisplayProfile profile,
}) => applyTextDisplayProfile(text, profile);

@visibleForTesting
bool shouldHandleCommentaryScrollTarget({
  required int cardIndex,
  required int targetLineIndex,
}) => cardIndex == targetLineIndex;

/// יעד הגלילה בכרטיס המפרשים שמתחת לשורה: השורה שממנה נלחץ העוגן, המפרש,
/// ומפתח הקטע המדויק שהעוגן מקשר אליו ([commentaryLinkKey]).
typedef _CommentaryScrollTarget = ({
  int lineIndex,
  String title,
  String? linkKey,
});

final _detailsTag = RegExp(r'<details\b', caseSensitive: false);

/// שוליים משני צדי הפריטים: בימניים מצויר סמן הבחירה והם מרחיקים את הטקסט
/// מאזור הלחיצה של המסילה; השמאליים שומרים על מרכוז עמודת הטקסט.
const _selectionGutter = EdgeInsets.symmetric(horizontal: kTextColumnMinMargin);

class _ChildBuilder extends StatelessWidget {
  const _ChildBuilder({required this.builder, required this.child});

  final Widget Function(BuildContext context, Widget child) builder;
  final Widget child;

  @override
  Widget build(BuildContext context) => builder(context, child);
}

// מעבר אנימציה בונה שתי רשימות; scope מבדיל בין עותקי אותו פריט.
class _ParagraphStateKey extends GlobalKey {
  const _ParagraphStateKey(this.scope, this.index) : super.constructor();
  final Object scope;
  final int index;

  @override
  bool operator ==(Object other) =>
      other is _ParagraphStateKey &&
      identical(scope, other.scope) &&
      index == other.index;

  @override
  int get hashCode => Object.hash(identityHashCode(scope), index);
}

class _CombinedViewState extends State<CombinedView> {
  late final NavigationKeyTracker _navigationKeys;

  /// מאגר הפוקוס של החלון; נשמר כאן כי ב-dispose אסור לחפש ב-context.
  late final FocusRepository _focus;

  final _personalNotesLineIndex = PersonalNotesLineIndex();
  PageStorageBucket _commentaryStorage = PageStorageBucket();
  bool _localCorrectionActive = false;
  bool _anchorHandledCurrentTap = false;
  ParagraphCommentatorsCache _paragraphCommentatorsCache =
      ParagraphCommentatorsCache();

  final ValueNotifier<_CommentaryScrollTarget?> _anchorScrollTargetNotifier =
      ValueNotifier<_CommentaryScrollTarget?>(null);

  // שמירת הטקסט הנבחר האחרון
  final ValueNotifier<String?> _savedSelectedText = ValueNotifier<String?>(
    null,
  );
  // שמירת האינדקס של השורה שממנה הטקסט הודגש
  final ValueNotifier<int?> _savedSelectedIndex = ValueNotifier<int?>(null);
  // הבחירה בלי ציוני המפרשים שהוזרקו לתצוגה, כפי שהיא בשורת המקור.
  SourceSelection? _sourceSelection;
  // טווח אינדקסי השורות שבתוך הבחירה הנוכחית (כולל הקצוות). משמש כדי שלחיצה
  // ימנית ברווח שבין שורות נבחרות תזוהה כלחיצה "על הבחירה" ולא תבטל אותה.
  int? _selectionLineStart;
  int? _selectionLineEnd;
  // עמודת ההתחלה של הבחירה בשורה הראשונה (רמז לזיהוי מופע נכון בטקסט חוזר).
  int? _selectionStartColumn;
  int? _selectionPointerColumn;
  int? _selectionPointerLineIndex;
  // שמירת reference ל-BLoC לשימוש ב-listeners
  late TextBookBloc _textBookBloc;
  StreamSubscription<TextBookState>? _textBookSubscription;

  // תת-התפריט "מפרשים נוספים על הדף" (רק בספרי מפרש).
  late final SiblingCommentariesController _siblingController;

  bool _hasScrolledToInitialPosition = false;
  bool? _continuousReadingMode;

  // הקצאת וריאנט טיפוגרפי קבוע לכל מפרש עם עוגני-מילה. ממוזכר לפי זהות
  // רשימת הקישורים של ה-state (מתחלפת רק כשהקישורים נטענים מחדש).
  List<Link>? _anchorStyleSourceLinks;
  Map<String, int> _anchorStyleCache = const {};

  bool _disposed = false;
  final Map<int, ({GlobalKey key, SkeletonLinesTracker skeletons})>
  _commentaryCards = {};
  int? _commentaryRevealLine;

  /// מיקום הפסקה במסך (פיקסלים) וגובה התצוגה כשנפתחו עליה המפרשים: הכרטיס
  /// נכנס מתחתיה בגלילה הקטנה ביותר מהמקום הזה (issue #6989).
  ({double sourceTop, double height})? _commentaryRevealPlace;
  int? _commentaryRevealSelectionLine;
  int _lastLinkSelectionRequestId = 0;
  int _commentaryRevealGeneration = 0;
  int? _scheduledCommentaryGeneration;
  bool _scheduledCommentaryResize = false;
  bool _commentaryRevealSelectionObserved = false;
  bool _commentaryRevealAtEnd = false;
  HeaderAnchorHandle? _commentaryCardAnchor;

  /// השהיית ריחוף לפני פתיחת חלונית העוגן (מונעת הבהובים במעבר-סמן חולף).
  Timer? _anchorHoverTimer;

  /// מזהה הריחוף הממתין. טעינה אסינכרונית שהתחילה בודקת אותו לאחר ה-await —
  /// ביטול ה-Timer לבדו אינו עוצר טעינה שכבר יצאה לדרך.
  int _anchorHoverGeneration = 0;

  /// ביטול ריחוף ממתין: גם ה-Timer וגם טעינה אסינכרונית שכבר התחילה.
  void _cancelPendingAnchorHover() {
    _anchorHoverTimer?.cancel();
    _anchorHoverGeneration++;
    _dafHeadingPreview.cancel();
  }

  /// כותרת דף נפתרת לכל העמוד באופן אסינכרוני; רק התשובה האחרונה מוצגת/נפתחת.
  final _dafHeadingPreview = LatestDafHeadingSource();
  final _dafHeadingOpen = LatestDafHeadingSource();

  /// סמן-האות שחלונית התצוגה שלו פתוחה כעת (שורה + אינדקס בשורה) — מודגש בטקסט
  /// כדי לקשר ויזואלית בין הסמן לחלונית.
  int? _activeAnchorLine;
  int? _activeAnchorIndex;

  /// מסמן/מנקה את הסמן הפעיל. נקרא גם מ-onDismissed של החלונית — ולכן חייב
  /// לשרוד קריאה אחרי dispose (ה-dismiss שב-dispose מפעיל את ה-callback).
  void _setActiveAnchor(int? line, int? index) {
    if (_disposed || !mounted) return;
    if (_activeAnchorLine == line && _activeAnchorIndex == index) return;
    final lines = {_activeAnchorLine, line}.nonNulls;
    setState(() {
      _activeAnchorLine = line;
      _activeAnchorIndex = index;
    });
    // רק פריטי הסמן הישן והחדש משתנים: השאר נשמרים (ראו build).
    if (_readerItemsInputs?.state case final state?) {
      final layout = readingLayoutOf(state);
      for (final line in lines) {
        _readerItems.remove(layout.itemForLine(line));
      }
      _preserveReaderItems ??= true;
    }
  }

  // שינוי אחר באותו פריים גובר על שינוי העוגן, בכל סדר.
  bool? _preserveReaderItems;

  void _setReaderState(VoidCallback update) {
    _preserveReaderItems = false;
    setState(update);
  }

  Map<String, int> _anchorStyles(TextBookLoaded state) {
    if (!identical(_anchorStyleSourceLinks, state.links)) {
      _anchorStyleSourceLinks = state.links;
      _anchorStyleCache = anchorStyleIndexByCommentator(state.links);
    }
    return _anchorStyleCache;
  }

  /// סמני עוגן-מילה, למשל (א), בנקודה המדויקת בשורה. מוזרקים על שורת המקור
  /// כפי שנשמרה — לפני הזרקות שמוסיפות תוכן גלוי (הערות אישיות וכד'), כי
  /// anchorStart נמדד בתווים גלויים של התוכן השמור. [note] — גוף ההערה
  /// ה-[note] של השורה במקום השורה עצמה.
  String _injectAnchorMarkersForLine(
    String rawLine,
    int lineIndex0,
    TextBookLoaded state, {
    int? note,
  }) {
    if (!state.bodyDisplayProfile.showAnchorMarkers) return rawLine;
    // מהדורה חלופית: העוגנים ממופים לנוסח הראשי — במיקומים שגויים כאן.
    if (state.book.versionTitle != null) return rawLine;
    // linksByLine ולא state.links: סינון על כל קישורי הספר (עשרות אלפים)
    // פר-שורה פר-build מקרטע את הגלילה.
    final anchorLinks = state.bodyAnchorLinksAt(lineIndex0);
    if (anchorLinks.isEmpty) return rawLine;
    return injectLinkAnchorMarkers(
      rawLine: rawLine,
      sourceRawLine: note == null ? widget.data[lineIndex0] : null,
      anchorLinks: anchorLinks,
      styleIndexByCommentator: _anchorStyles(state),
      lineIndex: lineIndex0,
      activeIndex: lineIndex0 == _activeAnchorLine ? _activeAnchorIndex : null,
      notes: state.bookNotes.notesAt(lineIndex0),
      note: note,
      baseTitle: state.book.title,
    );
  }

  String _decorateReaderLine(
    String rawLine,
    int lineIndex0,
    TextBookLoaded state,
    SettingsState settingsState,
  ) {
    final inlineLinks = state.book.versionTitle == null
        ? (state.linksByLine[lineIndex0 + 1] ?? const <Link>[])
              .where((link) => link.start != null && link.end != null)
              .toList()
        : const <Link>[];
    final links = numberedNoteLinks(
      state.linksByLine[lineIndex0 + 1] ?? const <Link>[],
    );
    final decorated = inline_notes.decorateNoteMarkers(
      injectDivineNameMarkers(
        injectInlineLinks(rawLine, inlineLinks),
        state.divineNames,
        lineIndex0,
      ),
      sourceLine: rawLine,
      lineIndex: lineIndex0,
      dbNotes: state.bookNotes,
      numberedLinks: links.isNotEmpty,
      chavrutaBerakhot: hasChavrutaPlainNoteMarkers(state.book),
    );
    return _injectAnchorMarkersForLine(decorated, lineIndex0, state);
  }

  /// פענוח `otzaria://anchor?ref=<line>_<i>` לקישור-העוגן, יחד עם השורה
  /// והאינדקס (להדגשת הסמן הפעיל).
  ({Link link, int line, int index})? _anchorLinkFromUrl(String url) {
    final ref = Uri.tryParse(url)?.queryParameters['ref'];
    final parts = ref?.split('_');
    if (parts == null || parts.length != 2) return null;
    final line = int.tryParse(parts[0]);
    final i = int.tryParse(parts[1]);
    if (line == null || i == null) return null;
    final state = _textBookBloc.state;
    if (state is! TextBookLoaded) return null;
    final anchorLinks = state.bodyAnchorLinksAt(line);
    if (i < 0 || i >= anchorLinks.length) return null;
    return (link: anchorLinks[i], line: line, index: i);
  }

  /// פתיחת יעד התצוגה המקדימה: חלונית מתאימה, או ספר עבור Linker.
  Future<void> _openPreviewDestination(Link link, {int? sourceLine}) async {
    _dafHeadingOpen.cancel();
    LinkPreviewOverlay.dismiss(window: AppWindowKeys.of(context));
    if (!shouldOpenPreviewLinkInBook(link)) {
      if (sourceLine != null) {
        final state = _textBookBloc.state;
        if (state is! TextBookLoaded ||
            state.selectedIndex != sourceLine ||
            state.selectedIndices.length != 1) {
          _addTextBookEventIfOpen(UpdateSelectedIndex(sourceLine));
        }
      }
      if (LinkTypes.isDependentTextLink(link.connectionType)) {
        final state = _textBookBloc.state;
        if (state is TextBookLoaded) {
          final commentators = activatePreviewCommentator(
            activeCommentators: state.activeCommentators,
            link: link,
          );
          if (!identical(commentators, state.activeCommentators)) {
            _addTextBookEventIfOpen(
              UpdateCommentators(commentators, displayOrderOnly: true),
            );
          }
          if (widget.showCommentaryAsExpansionTiles) {
            final title = utils.getTitleFromPath(link.path2);
            if (title.isNotEmpty) {
              if (sourceLine != null) {
                final target = (
                  lineIndex: sourceLine,
                  title: title,
                  linkKey: commentaryLinkKey(link),
                );
                _anchorScrollTargetNotifier.value = null;
                _anchorScrollTargetNotifier.value = target;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted && _anchorScrollTargetNotifier.value == target) {
                    _anchorScrollTargetNotifier.value = null;
                  }
                });
              }
            }
            return;
          }
          // מפרשים בצד: הפאנל הוא ווידג'ט אחר בעץ, ולכן הבקשה עוברת דרך ההורה.
          _requestPaneCommentaryScroll(link, sourceLine);
        }
        if (widget.showCommentaryAsExpansionTiles) {
          return;
        }
        final openPane = widget.onOpenCommentatorsPane;
        if (openPane != null) {
          openPane();
          return;
        }
      } else {
        final openPane = widget.onOpenLinksPane;
        if (openPane != null) {
          openPane();
          return;
        }
      }
    }
    await openLinkTarget(link, _openTab);
  }

  /// מבקש מפאנל המפרשים שבצד לגלול לקטע שהעוגן מקשר אליו. שקט כשההורה לא
  /// חיבר קולבק (למשל תצוגה מקדימה של ספר), שם הפאנל אינו קיים כלל.
  void _requestPaneCommentaryScroll(Link link, int? sourceLine) {
    final request = widget.onCommentaryPaneScrollRequested;
    final title = utils.getTitleFromPath(link.path2);
    if (request == null) return;
    if (title.isEmpty) return;
    request(title, commentaryLinkKey(link), sourceLine);
  }

  void _openTab(OpenedTab tab) {
    if (!_disposed) widget.openBookCallback(tab);
  }

  Future<void> _openLinkTarget(Link link) {
    _dafHeadingOpen.cancel();
    LinkPreviewOverlay.dismiss(window: AppWindowKeys.of(context));
    return openLinkTarget(link, _openTab);
  }

  /// [activeAnchor] — כשהחלונית נפתחה מסמן-אות, הסמן מודגש כל עוד היא פתוחה.
  void _showLinkPreview(
    Link link,
    Offset globalPosition, {
    required bool hoverMode,
    ({int line, int index})? activeAnchor,
    Link? reportLink,
  }) {
    final state = _textBookBloc.state;
    final loaded = state is TextBookLoaded ? state : null;
    LinkPreviewOverlay.show(
      context,
      link: link,
      globalPosition: globalPosition,
      hoverMode: hoverMode,
      removeNikud: loaded?.commentaryRemoveNikud,
      removePunctuation: loaded?.commentaryRemovePunctuation,
      maxFontSize: widget.textSize,
      onOpen: () => _openLinkTarget(link),
      onReportTarget: loaded == null
          ? null
          : ContextMenuUtils.linkTargetReportAction(
              context: context,
              linkContext: linkTargetReportContextForText(
                loaded,
                reportLink ?? link,
              ),
              fontSize: widget.textSize,
            ),
      onDismissed: activeAnchor == null
          ? null
          : () => _setActiveAnchor(null, null),
    );
    if (activeAnchor != null) {
      _setActiveAnchor(activeAnchor.line, activeAnchor.index);
    }
  }

  /// לחיצה על עוגן מנתבת אותו כמו לחיצה על כותרת חלונית התצוגה.
  bool _handleAnchorTap(String url) {
    final source = _sectionSourceFromUrl(url);
    final anchor = _anchorLinkFromUrl(url);
    if (source == null && anchor == null) return false;
    _anchorHandledCurrentTap = true;
    // מאפסים אחרי 400ms — יותר מה-300ms של EnhancedGestureDetector,
    // כדי שה-onSingleTap המתוזמן לא יבטל את הבחירה שנפתחה.
    Future.delayed(const Duration(milliseconds: 400), () {
      if (mounted) _anchorHandledCurrentTap = false;
    });
    _cancelPendingAnchorHover();
    if (source != null) {
      final heading = sectionHeadingFromUrl(url, widget.data);
      _dafHeadingOpen.resolve(source, heading, (link) {
        if (_isCurrentSectionSource(url, heading)) _openLinkTarget(link);
      });
    } else {
      _openPreviewDestination(anchor!.link, sourceLine: anchor.line);
    }
    return true;
  }

  bool _isCurrentSectionSource(String url, String? heading) =>
      !_disposed &&
      mounted &&
      TickerMode.getValuesNotifier(context).value.enabled &&
      _sectionSourceFromUrl(url) != null &&
      sectionHeadingFromUrl(url, widget.data) == heading;

  Link? _sectionSourceFromUrl(String url) {
    final state = _textBookBloc.state;
    if (state is! TextBookLoaded || state.book.versionTitle != null) {
      return null;
    }
    return sectionSourceLinkFromUrl(
      url,
      (line) => declaredSectionSourceForLine(state.linksByLine[line + 1]),
      sourceBookKey: BookIdentity.keyOf(state.book),
    );
  }

  /// עוגן מציג תצוגה מקדימה רק אחרי השהיה קצרה.
  void _handleAnchorHover(String url, Offset globalPosition) {
    if (url.startsWith('otzaria://note-marker')) {
      _handleNumberedNoteMarkerHover(url, globalPosition);
      return;
    }
    LinkPreviewOverlay.cancelScheduledHide(AppWindowKeys.of(context));
    _cancelPendingAnchorHover();

    // סימון העוגן מחליף את MouseRegion ויוצר exit/enter מלאכותיים.
    // הסגירה כבר בוטלה לעיל; אין לתזמן פתיחה מחדש לאותו עוגן.
    final anchor = _anchorLinkFromUrl(url);
    if (anchor != null &&
        anchor.line == _activeAnchorLine &&
        anchor.index == _activeAnchorIndex) {
      return;
    }

    final previewLink =
        _sectionSourceFromUrl(url) ??
        anchor?.link ??
        inlineLinkFromPreviewUrl(url);
    if (previewLink != null) prefetchLinkPreview(previewLink);
    _anchorHoverTimer = Timer(AppTokens.hoverPreviewDelay, () {
      if (!_disposed && mounted) {
        _showUrlPreview(url, globalPosition, hoverMode: true);
      }
    });
  }

  /// הקשת מגע על קישור שבמחשב נפתח בריחוף — אותה חלונית, מקובעת מיד.
  void _handleTouchPreview(String url, Offset globalPosition) {
    if (url.startsWith('otzaria://note-marker')) {
      _handleNumberedNoteMarkerHover(url, globalPosition, hoverMode: false);
      return;
    }
    _cancelPendingAnchorHover();
    _showUrlPreview(url, globalPosition, hoverMode: false);
  }

  void _showUrlPreview(
    String url,
    Offset globalPosition, {
    required bool hoverMode,
  }) {
    final state = _textBookBloc.state;
    if (state is! TextBookLoaded) return;

    if (url.startsWith('otzaria://book-note')) {
      final note = inline_notes.inlineNoteFromPreviewUrl(
        state.content,
        url,
        dbNotes: state.bookNotes,
        decorateBody: (line, note, body) =>
            _injectAnchorMarkersForLine(body, line, state, note: note),
      );
      if (note == null) return;
      final reportFontSize = widget.textSize;
      late final reportTarget = bookNotePreviewReportTarget(
        state.content,
        url,
        bookNotes: state.bookNotes,
      );
      LinkPreviewOverlay.showContent(
        context,
        globalPosition: globalPosition,
        hoverMode: hoverMode,
        deferredSelectionAction: ContextMenuUtils.bookNotePreviewReportAction(
          book: state.book,
          target: () => reportTarget,
          fontSize: reportFontSize,
        ),
        contentScrolls: true,
        contentBuilder: (_) => InlineBookNotePreviewContent(
          content: note,
          removeNikud: state.removeNikud,
          removePunctuation: state.removePunctuation,
          maxFontSize: widget.textSize,
          onAnchorTap: _handleAnchorTap,
        ),
      );
      return;
    }

    if (url.startsWith('otzaria://note')) {
      final notes = personalNotesForPreview(
        url,
        context.read<PersonalNotesBloc>().state.locatedNotes,
      );
      if (notes.isEmpty) return;
      showPersonalNotesPreview(
        context,
        notes: notes,
        globalPosition: globalPosition,
        hoverMode: hoverMode,
        onLinkTap: (url) => openNoteLink(
          context,
          url,
          notes.first.bookId,
          (line, {note}) => widget.tab.lines.scrollToLine(line - 1),
        ),
      );
      return;
    }

    final source = _sectionSourceFromUrl(url);
    if (source != null) {
      final heading = sectionHeadingFromUrl(url, widget.data);
      _dafHeadingPreview.resolve(source, heading, (link) {
        if (_isCurrentSectionSource(url, heading)) {
          _showLinkPreview(
            link,
            globalPosition,
            hoverMode: hoverMode,
            reportLink: source,
          );
        }
      });
      return;
    }
    final anchor = _anchorLinkFromUrl(url);
    final link = anchor?.link ?? inlineLinkFromPreviewUrl(url);
    if (link == null) return;
    _showLinkPreview(
      link,
      globalPosition,
      hoverMode: hoverMode,
      activeAnchor: anchor == null
          ? null
          : (line: anchor.line, index: anchor.index),
    );
  }

  /// ריחוף על סמן-מספר: ההתאמה בין הסמן להערה נעשית לפי תוכן ההערה, ולכן היא
  /// אסינכרונית. אם אין הערה תואמת — לא נפתחת חלונית.
  void _handleNumberedNoteMarkerHover(
    String url,
    Offset globalPosition, {
    bool hoverMode = true,
  }) {
    LinkPreviewOverlay.cancelScheduledHide(AppWindowKeys.of(context));
    _cancelPendingAnchorHover();
    final line = noteMarkerLineFromUrl(url);
    final state = _textBookBloc.state;
    if (line == null || state is! TextBookLoaded) return;
    final links = state.linksByLine[line + 1] ?? const <Link>[];
    final generation = _anchorHoverGeneration;
    final delay = Duration(milliseconds: hoverMode ? 280 : 0);
    _anchorHoverTimer = Timer(delay, () async {
      final link = await numberedNoteLinkFromUrl(url, links);
      if (_disposed || !mounted || link == null) return;
      if (generation != _anchorHoverGeneration) return;
      _showLinkPreview(link, globalPosition, hoverMode: hoverMode);
    });
  }

  /// הסמן עזב את העוגן — ביטול הצגה ממתינה וסגירה מתוזמנת של חלונית פתוחה
  /// (מתבטלת אם הסמן נכנס לחלונית עצמה או חוזר לעוגן).
  void _handleAnchorHoverExit(String url) {
    _cancelPendingAnchorHover();
    LinkPreviewOverlay.scheduleHide(_previewWindow);
  }

  late final ReadingViewportBinding _viewportBinding = ReadingViewportBinding(
    segments: () {
      final state = _textBookBloc.state;
      return state is TextBookLoaded ? readingSegmentsOf(state) : null;
    },
    viewportExtent: () => _viewportHeight > 0
        ? _viewportHeight
        : (_disposed ? 0 : MediaQuery.sizeOf(context).height),
  );

  /// סמני חלוקה לפי lineIndex — אותיות פסקה במדרש רבה, סעיפים בנושאי-כלים.
  Map<int, String> _sectionMarkersByLine = const {};

  /// כותרות נושא (מבנה `Topic`) לפי lineIndex, שאינן כתובות בגוף הספר.
  Map<int, List<InlineSectionHeading>> _sectionHeadingsByLine = const {};

  // מנהל בחירת טקסט משופר
  late final TextSelectionManager _selectionManager;

  final GlobalKey<SelectionAreaState> _selectionAreaKey = GlobalKey();
  final Object _selectionOwner = Object();
  ReaderSelectionCopyRegistration? _copyRegistration;
  int _copySelectionRevision = 0;
  int _copyMatchingLineCount = 0;
  int? _copyPointerId;
  ReaderSelectionCopyDrag? _copyDrag;

  void _registerSelectionCopy() {
    _copyRegistration?.dispose();
    _copyRegistration = widget.isPreviewMode
        ? null
        : ReaderSelectionCopyRegistry.instance.register(
            widget.tab,
            surface: ReaderSelectionCopySurface.regular,
            capture: _captureSelectionCopy,
          );
  }

  ReaderSelectionCopySnapshot? _captureSelectionCopy() {
    final state = _textBookBloc.state;
    final text = _savedSelectedText.value;
    if (!mounted ||
        _disposed ||
        _hasLocalCorrections ||
        state is! TextBookLoaded ||
        state.showPageShapeView ||
        text == null ||
        text.trim().isEmpty) {
      return null;
    }
    final revision = _copySelectionRevision;
    final tab = widget.tab;
    final settings = context.read<SettingsBloc>().state;
    return ReaderSelectionCopySnapshot(
      state: state,
      settings: settings,
      plainText: text,
      lineStart: _selectionLineStart,
      lineEnd: _selectionLineEnd,
      source: _sourceSelection,
      fontFamily: settings.fontFamily,
      fontSize: state.fontSize,
      maxMatchingLineCount: readerCopyMatchingLineCount(
        maxMatchingLineCount: _copyMatchingLineCount,
        revision: revision,
        line: _selectionLineStart,
        endLine: _selectionLineEnd,
        startColumn: _selectionStartColumn,
        length: text.length,
        drag: _copyDrag,
      ),
      isCurrent: () =>
          mounted &&
          !_disposed &&
          !_hasLocalCorrections &&
          revision == _copySelectionRevision &&
          identical(tab, widget.tab) &&
          identical(state, _textBookBloc.state) &&
          _savedSelectedText.value == text,
    );
  }

  void _endSelectionPointer({required bool takeFocus}) {
    if (!_isSelectionPointerDown) return;
    _isSelectionPointerDown = false;
    _selectionLineCache.clear();
    if (_pendingSelectionClear) _clearSelectionState(notify: true);
    if (takeFocus && !_hasLocalCorrections) _focusNode.requestFocus();
    _flushDeferredSelectionAreaRefresh();
  }

  void _flushDeferredSelectionAreaRefresh() {
    if (!_needsSelectionAreaRefreshOnPointerUp) return;
    _needsSelectionAreaRefreshOnPointerUp = false;
    if (!mounted || _selectionManager.isInSelectionMode) return;
    _setReaderState(() {});
  }

  void _clearSelectionBeforeJump() {
    if (_savedSelectedText.value == null) return;
    _selectionAreaKey.currentState?.selectableRegion.clearSelection();
  }

  void _clearSelectionState({bool notify = false}) {
    _copySelectionRevision++;
    final hadSelection = _savedSelectedText.value != null;
    _pendingSelectionClear = false;
    widget.selectionSyncController?.clear(_selectionOwner);
    _selectionManager.exitSelectionMode();
    _savedSelectedText.value = null;
    _selectionLineStart = null;
    _selectionLineEnd = null;
    _selectionStartColumn = null;
    if (notify && hadSelection) {
      widget.onSelectedTextChanged?.call(null, null, null);
    }
  }

  void _onSelectionModeChanged() {
    if (_selectionManager.isInSelectionMode || !mounted) return;
    if (_isSelectionPointerDown) {
      _needsSelectionAreaRefreshOnPointerUp = true;
      return;
    }
    _setReaderState(() {});
  }

  /// פתיחת חלון הצד של המפרשים רק אם מוסיפים מפרשים ומפרשים מוגדרים בצד הטקסט (לא מתחת)
  void _openCommentatorsPane({required bool isAdding}) {
    if (isAdding &&
        !widget.showCommentaryAsExpansionTiles &&
        widget.onOpenCommentatorsPane != null) {
      widget.onOpenCommentatorsPane!();
    }
  }

  late final FocusNode _focusNode;
  final _selectionAreaFocusNode = KeepSelectionOnWindowBlurFocusNode();

  bool _didRequestInitialFocus = false;

  /// הקורא הוסתר בהמתנה לציוני המפרשים ([InitialLinksCover]), שחוסמת בו פוקוס.
  bool _wasAwaitingInitialLinks = false;

  bool _isSelectionPointerDown = false;
  bool _pointerDownInCommentaryCard = false;
  bool _needsSelectionAreaRefreshOnPointerUp = false;
  bool _pendingSelectionClear = false;

  // שמירת גובה הבלוק בפועל לחישובים דינאמיים
  double _viewportHeight = 0;

  final DictionaryLookupRepository _dictionaryLookupRepository =
      DictionaryLookupRepository.instance;

  late final AppWindowKeys _previewWindow;

  @override
  void initState() {
    super.initState();
    widget.commentatorJumpRequests?.addListener(_onCommentatorJumpRequest);
    _previewWindow = AppWindowKeys.of(context);
    _focus = FocusRepository.of(context);
    _localCorrectionActive = _hasLocalCorrections;
    PluginCorrectionSessionService.instance.addListener(
      _onLocalCorrectionChanged,
    );
    _focusNode = FocusNode();
    _navigationKeys = NavigationKeyTracker(
      hasNavigationFocus: () =>
          _focusNode.hasFocus && !ShortcutHelper.isEditingText,
    );
    _textBookBloc = context.read<TextBookBloc>();
    _registerSelectionCopy();

    _siblingController = SiblingCommentariesController(
      loadSiblings: (sourceLink) {
        final state = _textBookBloc.state;
        if (state is! TextBookLoaded) return Future.value(const <Link>[]);
        return _textBookBloc.repository.getSiblingCommentaries(
          sourceBookTitle: utils.getTitleFromPath(sourceLink.path2),
          sourceCategoryId: sourceLink.targetCategoryId,
          sourceBookSource: sourceLink.targetSource,
          sourceLineIndex: sourceLink.index2 - 1,
          currentBookTitle: state.book.title,
          currentCategoryId: state.book.categoryId,
          currentBookSource: state.book.source,
        );
      },
    );

    _loadSectionMarkers();

    // אתחול מנהל הבחירה
    _selectionManager = TextSelectionManager();

    _selectionManager.addListener(_onSelectionModeChanged);
    widget.selectionSyncController?.addListener(_handleExternalSelectionChange);
    PluginHighlightRevealService.instance.addListener(
      _handlePluginHighlightReveal,
    );
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _handlePluginHighlightReveal(),
    );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<PersonalNotesBloc>().add(
        LoadPersonalNotes(
          personalNotesBookKey(widget.tab.book),
          categoryId: widget.tab.book.categoryId,
        ),
      );
    });

    _attachTabBindings(widget);
    _subscribeToTextBook();

    // מוודא שהפוקוס מגיע לאזור הקריאה מיד אחרי פתיחת ספר
    // כדי שגלילה בחיצים תעבוד בלי לחיצה בעכבר, אך בלי לגנוב פוקוס משדות טקסט.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // תצוגה מקדימה לא לוקחת פוקוס מרשימת התוצאות, שבה החיצים עוברים בין תוצאות.
      if (!mounted || _didRequestInitialFocus || widget.isPreviewMode) return;
      _didRequestInitialFocus = true;

      final primaryFocus = FocusManager.instance.primaryFocus;
      final focusContext = primaryFocus?.context;
      final isTextInputFocused =
          focusContext?.widget is EditableText ||
          focusContext?.findAncestorWidgetOfExactType<EditableText>() != null;

      if (!isTextInputFocused && !_focusNode.hasFocus) {
        _focusNode.requestFocus();
      }
    });
  }

  void _attachTabBindings(CombinedView view) {
    final lines = view.tab.lines;
    lines.position.addListener(_onScroll);
    lines.navigationEpoch.addListener(_cancelCommentaryReveal);
    lines.addBeforeJumpListener(_clearSelectionBeforeJump);
    lines.attach(_viewportBinding);
    view.tab.dynamicCopyRequestNotifier.addListener(_onDynamicCopyRequest);
    if (!view.isPreviewMode) {
      _focus.registerTabContentFocusRequester(view.tab, () {
        if (_focusNode.canRequestFocus) _focusNode.requestFocus();
      });
    }
  }

  void _detachTabBindings(CombinedView view) {
    final lines = view.tab.lines;
    _cancelCommentaryRevealFor(lines);
    lines.position.removeListener(_onScroll);
    lines.navigationEpoch.removeListener(_cancelCommentaryReveal);
    lines.removeBeforeJumpListener(_clearSelectionBeforeJump);
    lines.detach(_viewportBinding);
    view.tab.dynamicCopyRequestNotifier.removeListener(_onDynamicCopyRequest);
    if (!view.isPreviewMode) {
      _focus.unregisterTabContentFocusRequester(view.tab);
    }
  }

  void _subscribeToTextBook() {
    unawaited(_textBookSubscription?.cancel());
    _textBookSubscription = _textBookBloc.stream.listen(_onTextBookState);
    _onTextBookState(_textBookBloc.state);
  }

  void _onTextBookState(TextBookState state) {
    if (state is! TextBookLoaded) return;
    // הרשימה נבנית מחדש, ו-Flutter מחיל את הבחירה שוב לפי מיקום על המסך
    // ולא לפי הטקסט.
    if (_continuousReadingMode != state.continuousReadingMode) {
      _continuousReadingMode = state.continuousReadingMode;
      _clearSelectionBeforeJump();
    }
    _scrollToInitialPosition(state);
    final selectedLine = state.selectedIndex;
    final linkRequest = state.linkSelectionRequestId;
    final current = _textBookBloc.state;
    if (!widget.isPreviewMode &&
        widget.showCommentaryAsExpansionTiles &&
        selectedLine != null &&
        linkRequest != 0 &&
        linkRequest != _lastLinkSelectionRequestId &&
        current is TextBookLoaded &&
        current.linkSelectionRequestId == linkRequest &&
        current.selectedIndex == selectedLine &&
        _hasCommentaries(current, selectedLine)) {
      _lastLinkSelectionRequestId = linkRequest;
      _revealCommentaryCardBelow(selectedLine);
    }
    final line = _commentaryRevealLine;
    if (line == null) return;
    if (state.selectedIndex == _commentaryRevealSelectionLine &&
        state.selectedIndices.contains(line)) {
      final selectionWasObserved = _commentaryRevealSelectionObserved;
      _commentaryRevealSelectionObserved = true;
      final target = _anchorScrollTargetNotifier.value;
      if (target != null &&
          target.linkKey == null &&
          target.lineIndex == line) {
        if (hasCommentariesForLine(
          activeCommentators: [target.title],
          content: state.content,
          linksByLine: state.linksByLine,
          index: line,
          bookNotes: state.bookNotes,
        )) {
          _scheduleCommentaryPosition(line);
        }
      } else if (!selectionWasObserved) {
        _scheduleCommentaryPosition(line);
      }
    } else if (_commentaryRevealSelectionObserved) {
      _cancelCommentaryReveal();
    }
  }

  void _resetBookState() {
    _cancelCommentaryReveal();
    _lastLinkSelectionRequestId = 0;
    _cancelPendingAnchorHover();
    _dafHeadingOpen.cancel();
    LinkPreviewOverlay.dismiss(window: AppWindowKeys.of(context));
    _activeAnchorLine = null;
    _activeAnchorIndex = null;
    _anchorHandledCurrentTap = false;
    _localCorrectionActive = _hasLocalCorrections;
    _hasScrolledToInitialPosition = false;
    _commentaryCards.clear();
    _commentaryStorage = PageStorageBucket();
    _anchorStyleSourceLinks = null;
    _anchorStyleCache = const {};
    _sectionMarkersByLine = const {};
    _sectionHeadingsByLine = const {};
    _siblingController.clear();
    _paragraphCommentatorsCache.dispose();
    _paragraphCommentatorsCache = ParagraphCommentatorsCache();
    _selectionLineCache.clear();
    _isSelectionPointerDown = false;
    _needsSelectionAreaRefreshOnPointerUp = false;
    _selectionPointerColumn = null;
    _selectionPointerLineIndex = null;
    _sourceSelection = null;
    _savedSelectedIndex.value = null;
    _currentSelectedIndex.value = null;
    _anchorScrollTargetNotifier.value = null;
    _clearSelectionState();
    _selectionAreaKey.currentState?.selectableRegion.clearSelection();
  }

  void _updateTextBookBloc() {
    final bloc = context.read<TextBookBloc>();
    if (identical(bloc, _textBookBloc)) return;
    _textBookBloc = bloc;
    _resetBookState();
    _subscribeToTextBook();
    _loadSectionMarkers();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _preserveReaderItems = false;
    _updateTextBookBloc();
  }

  /// פתיחה מחיפוש או מקישור עם הדגשה: יעד המילה המודגשת, סביב מרכז התצוגה —
  /// בעקביות עם סרגל תוצאות החיפוש. יעד שכבר ממתין (ניווט, החלפת תצוגה) קודם.
  void _scrollToInitialPosition(TextBookLoaded state) {
    if (_hasScrolledToInitialPosition) return;
    _hasScrolledToInitialPosition = true;
    final lines = widget.tab.lines;
    if (lines.hasPendingTarget) return;
    final initialIndex = widget.tab.index;
    final query = state.searchText.isNotEmpty
        ? state.searchText
        : state.isHighlightYellowBackground(initialIndex)
        ? state.highlightText
        : '';
    final isFromSearch =
        query.isNotEmpty && initialIndex < state.content.length;
    if (!isFromSearch) return;
    final intraLineFraction = matchFractionInLine(
      state.content[initialIndex],
      query,
      wholeWord: state.searchWholeWord,
      searchOptions: state.searchOptions,
      alternativeWords: state.alternativeWords,
      spacingValues: state.spacingValues,
      isFuzzy: state.searchMode == SearchMode.fuzzy,
      searchDistance: state.searchDistance,
      matchPolicy: state.matchPolicy,
    );
    unawaited(
      lines.scrollToLine(
        initialIndex,
        duration: const Duration(milliseconds: 300),
        intraLineFraction: intraLineFraction,
        alignment: kSearchResultAnchorAlignment,
      ),
    );
  }

  void _handlePluginHighlightReveal() {
    final highlight = PluginHighlightRevealService.instance.highlightIn(
      widget.tab.book,
    );
    if (!mounted || highlight == null) return;
    final tab = widget.tab;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(tab, widget.tab)) return;
      unawaited(
        widget.tab.lines.scrollToLine(
          highlight.sectionIndex,
          alignment: .35,
          duration: const Duration(milliseconds: 450),
          curve: Curves.easeInOut,
        ),
      );
    });
  }

  @override
  void didUpdateWidget(covariant CombinedView oldWidget) {
    _preserveReaderItems = false;
    super.didUpdateWidget(oldWidget);
    if (oldWidget.commentatorJumpRequests != widget.commentatorJumpRequests) {
      oldWidget.commentatorJumpRequests?.removeListener(
        _onCommentatorJumpRequest,
      );
      widget.commentatorJumpRequests?.addListener(_onCommentatorJumpRequest);
    }
    if (oldWidget.selectionSyncController != widget.selectionSyncController) {
      oldWidget.selectionSyncController?.removeListener(
        _handleExternalSelectionChange,
      );
      oldWidget.selectionSyncController?.clear(_selectionOwner);
      widget.selectionSyncController?.addListener(
        _handleExternalSelectionChange,
      );
    }
    if (personalNotesBookKey(oldWidget.tab.book) !=
            personalNotesBookKey(widget.tab.book) ||
        oldWidget.tab.book.categoryId != widget.tab.book.categoryId) {
      context.read<PersonalNotesBloc>().add(
        LoadPersonalNotes(
          personalNotesBookKey(widget.tab.book),
          categoryId: widget.tab.book.categoryId,
        ),
      );
    }
    final tabChanged =
        !identical(oldWidget.tab, widget.tab) ||
        oldWidget.isPreviewMode != widget.isPreviewMode;
    if (tabChanged) {
      _copySelectionRevision++;
      _registerSelectionCopy();
      _navigationKeys.clear();
      _detachTabBindings(oldWidget);
    }
    if (tabChanged ||
        !sameSourceIdentity(oldWidget.tab.book, widget.tab.book)) {
      _resetBookState();
      _loadSectionMarkers();
    }
    _updateTextBookBloc();
    if (tabChanged) _attachTabBindings(widget);
    _onTextBookState(_textBookBloc.state);
  }

  String? _loadedLineAt(int lineIndex) {
    final state = _textBookBloc.state;
    if (state is! TextBookLoaded) return null;
    final content = state.content;
    return lineIndex >= 0 && lineIndex < content.length
        ? content[lineIndex]
        : null;
  }

  int _sectionMarkersGeneration = 0;

  Future<void> _loadSectionMarkers({bool retryAfterBusy = true}) async {
    final generation = ++_sectionMarkersGeneration;
    final tab = widget.tab;
    final book = tab.book;
    bool isCurrent() =>
        mounted &&
        generation == _sectionMarkersGeneration &&
        identical(tab, widget.tab);
    final InlineSectionMarks? loaded;
    try {
      loaded = await loadInlineSectionMarks(book, _loadedLineAt);
    } on DbReadWorkerBusy {
      if (!isCurrent()) return;
      if (retryAfterBusy) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        if (isCurrent()) {
          unawaited(_loadSectionMarkers(retryAfterBusy: false));
        }
      } else {
        UiSnack.showError(
          TextBookMessages.sectionMarkersBusy,
          window: _previewWindow,
          duration: const Duration(seconds: 10),
          onTap: () {
            if (isCurrent()) unawaited(_loadSectionMarkers());
          },
        );
      }
      return;
    }
    if (loaded == null || !isCurrent()) return;
    final marks = loaded;
    if (marks.markers.isEmpty &&
        marks.headings.isEmpty &&
        _sectionMarkersByLine.isEmpty &&
        _sectionHeadingsByLine.isEmpty) {
      return;
    }
    _setReaderState(() {
      _sectionMarkersByLine = marks.markers;
      _sectionHeadingsByLine = marks.headings;
    });
  }

  @override
  void dispose() {
    widget.commentatorJumpRequests?.removeListener(_onCommentatorJumpRequest);
    _copyRegistration?.dispose();
    PluginCorrectionSessionService.instance.removeListener(
      _onLocalCorrectionChanged,
    );
    unawaited(_textBookSubscription?.cancel());
    PluginHighlightRevealService.instance.removeListener(
      _handlePluginHighlightReveal,
    );
    _disposed = true;
    _detachTabBindings(widget);
    _cancelPendingAnchorHover();
    LinkPreviewOverlay.dismiss(window: _previewWindow);
    _savedSelectedText.dispose();
    _savedSelectedIndex.dispose();
    _currentSelectedIndex.dispose();
    _anchorScrollTargetNotifier.dispose();
    _navigationKeys.clear();
    _focusNode.dispose();
    _selectionAreaFocusNode.dispose();
    widget.selectionSyncController?.removeListener(
      _handleExternalSelectionChange,
    );
    _selectionManager.removeListener(_onSelectionModeChanged);
    _selectionManager.dispose();
    _siblingController.dispose();
    _paragraphCommentatorsCache.dispose();
    super.dispose();
  }

  void _handleExternalSelectionChange() {
    final controller = widget.selectionSyncController;
    if (controller == null || !mounted) {
      return;
    }

    final shouldClear = shouldClearSelectionOnExternalChange(
      activeOwner: controller.activeOwner,
      selfOwner: _selectionOwner,
      hasOwnSelection:
          _savedSelectedText.value != null ||
          _selectionManager.isInSelectionMode,
    );
    if (!shouldClear) {
      return;
    }

    // ניקוי ישיר ולא החלפת מפתח: כרטיס המפרשים מקונן בעץ הזה, והחלפת מפתח
    // הייתה הורסת אותו יחד עם הבחירה שזה עתה סומנה בו (issue #674).
    _selectionAreaKey.currentState?.selectableRegion.clearSelection();

    _selectionManager.exitSelectionMode();
    _setReaderState(() {
      _savedSelectedText.value = null;
      _savedSelectedIndex.value = null;
      _currentSelectedIndex.value = null;
      _selectionLineStart = null;
      _selectionLineEnd = null;
      _selectionStartColumn = null;
    });
    widget.onSelectedTextChanged?.call(null, null, null);
  }

  /// משמר בחירה בלחיצה על הטקסט המסומן; גאומטריה לא מוכרעת נשמרת בסלחנות.
  bool _shouldPreserveSelectionAt(
    Offset globalPosition,
    int lineIndex,
    BuildContext lineContext, {
    ReaderLineHit? hit,
    (int, int)? blockRange,
  }) {
    final start = _selectionLineStart;
    final end = _selectionLineEnd;
    if (start == null || end == null) return false;
    final lo = start <= end ? start : end;
    final hi = start <= end ? end : start;
    if (lineIndex < lo || lineIndex > hi) return false; // שורה מחוץ לבחירה

    final selectedText = _savedSelectedText.value;
    if (selectedText == null || selectedText.isEmpty) {
      return false; // אין בחירה פעילה — אין מה לשמר
    }
    final root = hit?.root ?? lineContext.findRenderObject();
    if (root == null) {
      return true; // יש בחירה אך אי אפשר לבדוק גאומטרית — סלחני
    }

    final segments = selectedText.split('\n');
    final offsetInRange = lineIndex - lo;
    final body = SourceSelection.paragraphForLine(
      _sourceSelection,
      selectedText,
      offsetInRange,
      blockRange: blockRange,
    );
    final segment =
        body?.text ??
        ((offsetInRange >= 0 && offsetInRange < segments.length)
            ? segments[offsetInRange]
            : selectedText);
    if (blockRange != null && (body == null || body.text.isEmpty)) return false;
    final edge = blockRange != null || lo == hi
        ? SelectionSegmentEdge.substring
        : lineIndex == lo
        ? SelectionSegmentEdge.suffix
        : lineIndex == hi
        ? SelectionSegmentEdge.prefix
        : SelectionSegmentEdge.full;

    final onSelection = clickIsOnRenderedSelection(
      root: root,
      globalPosition: globalPosition,
      selectedSegment: segment,
      edge: edge,
      segmentStartHint: body?.column ?? _selectionStartColumn,
      lineRange: hit?.lineRange,
    );
    return onSelection ?? true; // לא הוכרע — סלחני
  }

  void _addTextBookEventIfOpen(TextBookEvent event) {
    if (_textBookBloc.isClosed) {
      return;
    }
    _textBookBloc.add(event);
  }

  // פונקציה שתשלח אירוע איפוס ל-selectedIndex אם יש גלילה משמעותית
  void _onScroll() {
    // אנחנו רוצים את הלוגיקה הזו רק בתצוגה המפוצלת (SimpleBookView לשעבר)
    // שבה המפרשים מוצגים בפאנל צד (כלומר: לא ExpansionTiles)
    if (widget.showCommentaryAsExpansionTiles) return;

    final state = _textBookBloc.state;
    if (state is! TextBookLoaded) return;

    final currentSelectedIndex = state.selectedIndex;

    if (currentSelectedIndex != null) {
      // אם הבחירה כבר לא נראית (האינדקסים הנראים שונו עקב גלילה).
      // visibleIndices מתעדכן באיחור (debounce), ולכן קטע שהניווט הרגע נחת
      // עליו נבדק גם מול המיקום הנמדד עצמו. קטע שנבחר בלחיצה על כותרת
      // נשאר בחור כל עוד שורה כלשהי שלו נראית, לא רק שורת הכותרת.
      final position = widget.tab.lines.position.value;
      final lastSelected =
          state.selectedHeadingSectionEnd ?? currentSelectedIndex;
      bool isVisible(int line) =>
          line >= currentSelectedIndex && line <= lastSelected;
      if (!state.visibleIndices.any(isVisible) &&
          !(position?.visibleLines.any(isVisible) ?? false)) {
        _addTextBookEventIfOpen(const UpdateSelectedIndex(null));
      }
    }
  }

  // מעקב אחר האינדקס הנוכחי שנבחר (לשימוש בהעתקה עם כותרות)
  final ValueNotifier<int?> _currentSelectedIndex = ValueNotifier<int?>(null);

  void _prefetchDictionaryLookups(String? selectedText) {
    final trimmed = selectedText?.trim() ?? '';
    if (trimmed.isEmpty) {
      return;
    }

    unawaited(
      _dictionaryLookupRepository.ensureAramaicLoaded().catchError((_) {
        return;
      }),
    );

    if (_dictionaryLookupRepository.isLikelyAcronym(trimmed)) {
      unawaited(
        _dictionaryLookupRepository.ensureAcronymsLoaded().catchError((_) {
          return;
        }),
      );
    }
  }

  // בניית תפריט קונטקסט לאינדקס ספציפי של פסקה
  List<AppContextMenuEntry> _buildContextMenuForIndex(
    TextBookLoaded itemState,
    int paragraphIndex,
    BuildContext menuContext,
    String? selectedText,
    Offset tapPosition, {
    TextRange? lineRange,
    RenderObject? reportRoot,
  }) {
    // הפריט נשמר גם כששדות שרק התפריט קורא השתנו: קוראים את המצב העדכני.
    final state = switch (_textBookBloc.state) {
      final TextBookLoaded current => current,
      _ => itemState,
    };
    // מצב תצוגה מקדימה — תפריט מינימלי
    if (widget.isPreviewMode || _hasLocalCorrections) {
      return [
        AppContextMenuEntry(
          label: 'העתק',
          icon: FluentIcons.copy_24_regular,
          enabled: selectedText != null && selectedText.trim().isNotEmpty,
          onTap: () => _copyFormattedText(selectedText),
        ),
        _copyAsEntry(state, selectedText),
      ];
    }

    // גם לקישורים: linksByLine מכסה רק את חלון הטעינה סביב האזור הנראה.
    final section = headingSectionRange(
      tableOfContents: state.tableOfContents,
      content: state.content,
      index: paragraphIndex,
    );
    _prefetchParagraphCommentators(
      state,
      paragraphIndex,
      endIndex: section?.end,
    );
    Link? displayedSourceLink;
    final sourceEntries = _siblingController.buildSourceEntries(
      linksByLine: state.linksByLine,
      lineIndex: paragraphIndex + 1,
      lastLineIndex: section == null ? null : section.end + 1,
      queriedLinks: _paragraphCommentatorsCache.referenceLinks(
        state.book,
        paragraphIndex,
        endIndex: section?.end,
      ),
      pendingLinks: _paragraphCommentatorsCache.pendingReferenceLinks(
        state.book,
        paragraphIndex,
        endIndex: section?.end,
      ),
      displayProfile: state.commentaryDisplayProfile,
      maxFontSize: widget.textSize,
      onNavigate: (link) => openLinkTarget(link, _openTab),
      onOpenAll: (link, commentators) => openLinkTarget(
        link,
        _openTab,
        commentators: [state.book.title, ...commentators],
      ),
      onSourceResolved: (link) => displayedSourceLink = link,
    );

    final isCommentatorsTabActive =
        widget.isCommentatorsTabActive?.call() ?? false;
    final shouldShowOpenPaneEntry = shouldShowOpenCommentatorsPaneEntry(
      hasSelectedCommentators: state.activeCommentators.isNotEmpty,
      showCommentaryAsExpansionTiles: widget.showCommentaryAsExpansionTiles,
      isCommentatorsTabActive: isCommentatorsTabActive,
    );
    final shouldShowSelectEntry = shouldShowSelectCommentatorsEntry(
      hasOpenCommentatorsPaneWithFilterCallback:
          widget.onOpenCommentatorsPaneWithFilter != null,
      isCommentatorsTabActive: isCommentatorsTabActive,
    );

    final bloc = _textBookBloc;
    final selection = CommentatorsMenuSelection(
      () => switch (bloc.state) {
        TextBookLoaded(:final activeCommentators) => activeCommentators,
        _ => const <String>[],
      },
      onSelectionAdjusted:
          _paragraphCommentatorsCache.notifyCommentatorSelectionAdjusted,
    );
    List<AppContextMenuEntry> buildCommentatorChildren() {
      final isLoading = _paragraphCommentatorsCache.isLoading(
        state.book,
        paragraphIndex,
        endIndex: section?.end,
      );
      final paragraph = paragraphCommentators(
        availableCommentators: state.availableCommentators,
        content: state.content,
        bookNotes: state.bookNotes,
        paragraphIndex: paragraphIndex,
        endIndex: section?.end,
        linksByLine: state.linksByLine,
        queriedCommentators: isLoading
            ? const <String>[]
            : _paragraphCommentatorsCache.value(
                state.book,
                paragraphIndex,
                endIndex: section?.end,
              ),
      );
      return buildCommentatorsContextMenuChildren(
        sortOrder: context.read<SettingsBloc>().state.bookSortOrder,
        getActiveCommentators: () => selection.current,
        availableCommentators: paragraph.commentators,
        commentatorGroups: state.commentatorGroups,
        previewLinksByCommentator: isLoading
            ? const {}
            : paragraphCommentatorLinks(
                linksByLine: state.linksByLine,
                paragraphIndex: paragraphIndex,
                endIndex: section?.end,
                queriedLinks: _paragraphCommentatorsCache.commentaryLinks(
                  state.book,
                  paragraphIndex,
                  endIndex: section?.end,
                ),
              ),
        onOpenLink: (link) => openLinkTarget(link, _openTab),
        previewNotes: paragraph.notes,
        notesProtection: state.protection,
        displayProfile: state.commentaryDisplayProfile,
        maxFontSize: widget.textSize,
        linksLoading: state.linksLoading || isLoading,
        showAllLabel: section == null
            ? 'הצג את כל המפרשים על פסקה זו'
            : 'הצג את כל המפרשים על קטע זה',
        onOpenPane: shouldShowOpenPaneEntry
            ? () {
                _selectParagraphForContextMenu(paragraphIndex);
                _openCommentatorsPane(isAdding: true);
              }
            : null,
        onSelectMultiple: shouldShowSelectEntry
            ? () {
                _selectParagraphForContextMenu(paragraphIndex);
                widget.onOpenCommentatorsPaneWithFilter!();
              }
            : null,
        onCommentatorsChanged: (commentators, {required isAdding}) {
          if (!mounted || bloc.isClosed) return;
          selection.record(commentators);
          _cancelCommentaryReveal();
          _selectParagraphForContextMenu(paragraphIndex);
          bloc.add(UpdateCommentators(commentators));
          _openCommentatorsPane(isAdding: isAdding);
        },
        onCommentatorPicked: (title) {
          if (!mounted || bloc.isClosed) return;
          if (widget.showCommentaryAsExpansionTiles) {
            _revealCommentatorBelow(state, paragraphIndex, title);
          } else {
            widget.onCommentaryPaneScrollRequested?.call(
              title,
              null,
              paragraphIndex,
            );
          }
        },
      );
    }

    final source = SourceSelection.resolve(
      _sourceSelection,
      selectedText,
      _selectionStartColumn,
    );
    final linkSelection =
        _selectionLineStart == paragraphIndex &&
            _selectionLineEnd == paragraphIndex
        ? linkAnchorSelection(paragraphIndex, source.text, source.column)
        : null;

    List<Link> currentParagraphLinks() =>
        buildCombinedViewContextMenuLinksForParagraph(
          linksByLine: state.linksByLine,
          paragraphIndex: paragraphIndex,
          endIndex: section?.end,
          sectionState: state,
          selection: linkSelection,
          queriedLinks: _paragraphCommentatorsCache.referenceLinks(
            state.book,
            paragraphIndex,
            endIndex: section?.end,
          ),
        );
    final loadingAtOpen = _paragraphCommentatorsCache.isLoading(
      state.book,
      paragraphIndex,
      endIndex: section?.end,
    );
    final readyLinks = loadingAtOpen ? null : currentParagraphLinks();
    final canOpenLinksPane = shouldShowOpenLinksPaneEntry(
      hasLinks: true,
      isLinksTabActive: widget.isLinksTabActive?.call() ?? false,
    );
    final openLinksPaneDirectly = shouldOpenLinksPaneDirectly(
      links: readyLinks ?? const [],
      displayedSourceLink: displayedSourceLink,
      isLoading: loadingAtOpen,
      canOpenLinksPane: canOpenLinksPane,
    );
    final hasParagraphLinks =
        hasParagraphLinksMenuItems(
          links: readyLinks ?? const [],
          displayedSourceLink: displayedSourceLink,
          isLoading: loadingAtOpen,
        ) ||
        openLinksPaneDirectly;
    void openLinksPane() {
      if (section != null) _selectParagraphForContextMenu(paragraphIndex);
      widget.onOpenLinksPane?.call();
    }

    List<AppContextMenuEntry> buildLinkChildren() {
      final showOpenLinksPaneEntry = canOpenLinksPane;
      return buildParagraphLinksMenuChildren(
        links: readyLinks ?? currentParagraphLinks(),
        displayedSourceLink: displayedSourceLink,
        isLoading: _paragraphCommentatorsCache.isLoading(
          state.book,
          paragraphIndex,
          endIndex: section?.end,
        ),
        removeNikud: state.commentaryRemoveNikud,
        removePunctuation: state.commentaryRemovePunctuation,
        maxFontSize: widget.textSize,
        openPaneEntry: showOpenLinksPaneEntry
            ? buildOpenLinksPaneEntry(onTap: openLinksPane)
            : null,
        onOpenLink: (link) => openLinkTarget(link, _openTab),
      );
    }

    final sourceText = source.text;
    final reportSelection = reportRoot == null || selectedText == null
        ? null
        : liveRenderedLineSelection(
            root: reportRoot,
            globalPosition: tapPosition,
            selectedText: selectedText,
            lineRange: lineRange,
          );
    final menuSelection = ReaderMenuSelection(
      sourceText,
      sourceLines: widget.data,
      lineStart: _selectionLineStart,
      lineEnd: _selectionLineEnd,
    );

    // נקבע עכשיו, כמו בהעתקה: עד הלחיצה הבחירה כבר עשויה להתאפס. שורות מקור
    // באותה פסקה ממוזגת מופרדות ברווח, ולכן הספירה לפי הטקסט לבדו חסרה.
    final shareSegmentCount = selectionSegmentCount(
      start: _selectionLineStart,
      end: _selectionLineEnd,
      text: selectedText ?? '',
    );

    return buildReaderContextMenu(
      // שורת אייקונים עליונה בסגנון Windows 11 — הרשימה המלאה נשארת מתחת.
      actionsRow: buildTextBookActionsRow(
        context: context,
        selection: menuSelection,
        book: state.book,
        paragraphIndex: paragraphIndex,
        selectedText: selectedText,
        sourceSelectedText: sourceText,
        markSelection: buildReaderTextMarkSelection(
          state: state,
          lines: widget.data,
          paragraphIndex: paragraphIndex,
          selectedText: sourceText,
          lineStart: _selectionLineStart,
          lineEnd: _selectionLineEnd,
          startColumn: source.column,
          settings: _selectionRenderSettings(
            state,
            menuContext.read<SettingsBloc>().state,
          ),
        ),
        protection: state.protection,
        onCopy: () => _copyFormattedText(selectedText),
        onAddNote: () => _showNoteEditor(
          selectedText,
          _currentSelectedIndex.value ?? paragraphIndex,
        ),
        onShare: DeviceChrome.isMobile
            ? () => shareSelectedText(
                selectedText ?? '',
                protection: state.protection,
                segmentCount: shareSegmentCount,
              )
            : null,
      ),
      copyAsEntry: _copyAsEntry(state, selectedText),
      searchLabel: readerSearchInBookLabel(menuSelection),
      searchIcon: FluentIcons.search_24_regular,
      onSearchInBook: menuSelection.hasText
          ? () => widget.openLeftPaneTab(1, searchText: menuSelection.cleaned)
          : () => widget.openLeftPaneTab(1),
      commentatorsLabel: section == null
          ? kParagraphCommentatorsMenuLabel
          : kSectionCommentatorsMenuLabel,
      commentatorsEnabled: state.availableCommentators.isNotEmpty,
      commentatorChildrenBuilder: buildCommentatorChildren,
      commentatorsRefreshStream: _paragraphCommentatorsCache.changes,
      linksEntry: AppContextMenuEntry(
        label: kReaderLinksMenuLabel,
        icon: kReaderLinksMenuIcon,
        enabled: hasParagraphLinks,
        childrenBuilder: buildLinkChildren,
        childrenRefreshStream: _paragraphCommentatorsCache.changes,
        onEmptySubmenuTap: canOpenLinksPane ? openLinksPane : null,
        emptySubmenuActionEnabled: () => shouldOpenLinksPaneDirectly(
          links: currentParagraphLinks(),
          displayedSourceLink: displayedSourceLink,
          isLoading: _paragraphCommentatorsCache.isLoading(
            state.book,
            paragraphIndex,
            endIndex: section?.end,
          ),
          canOpenLinksPane: canOpenLinksPane,
        ),
      ),
      sourceEntries: sourceEntries,
      dictionaryEntries: buildReaderDictionaryEntries(
        context: context,
        selectedText: sourceText,
        tapPosition: tapPosition,
        repository: _dictionaryLookupRepository,
      ),
      bookmarkLabel: 'הוסף סימניה לקטע זה',
      onAddBookmark: () =>
          addTextSectionBookmark(context, state, paragraphIndex),
      onReportError: state.book.isOfficialLibraryBook
          ? () => _openErrorReportDialog(
              sourceText ?? '',
              lineIndex: paragraphIndex,
              renderedSelection: reportSelection == null
                  ? null
                  : (
                      selection: reportSelection,
                      settings: _selectionRenderSettings(
                        state,
                        context.read<SettingsBloc>().state,
                      ),
                    ),
            )
          : null,
      copyParagraph: (
        enabled: paragraphIndex >= 0 && paragraphIndex < widget.data.length,
        onTap: () => _copyParagraphByIndex(paragraphIndex),
      ),
      pluginEntries: buildReaderPluginMenuEntries(
        root: context.findRenderObject(),
        state: state,
        tabId: readerBookTabId(widget.tab, state),
        lines: widget.data,
        paragraphIndex: paragraphIndex,
        hasSelection: menuSelection.hasOriginalText,
        selectedText: sourceText,
        anchor: (
          lineStart: _selectionLineStart,
          lineEnd: _selectionLineEnd,
          startColumn: source.column,
          pointerColumn: SourceSelection.resolvePointerColumn(
            _sourceSelection,
            selectedText,
            _selectionPointerColumn,
            lineStart: _selectionLineStart,
            pointerLineIndex: _selectionPointerLineIndex,
          ),
        ),
        settings: () => _selectionRenderSettings(
          state,
          menuContext.read<SettingsBloc>().state,
        ),
        tapPosition: tapPosition,
        menuContext: menuContext,
        lineRange: lineRange,
      ),
    );
  }

  void _prefetchParagraphCommentators(
    TextBookLoaded state,
    int paragraphIndex, {
    int? endIndex,
  }) {
    unawaited(
      _paragraphCommentatorsCache
          .prefetch(
            repository: context.read<TextBookBloc>().repository,
            book: state.book,
            paragraphIndex: paragraphIndex,
            endIndex: endIndex,
          )
          .onError((error, stackTrace) {
            debugPrint('שגיאה בטעינת מפרשי הפסקה: $error\n$stackTrace');
          }),
    );
  }

  void _selectParagraphForContextMenu(int paragraphIndex) {
    if (!mounted) return;
    _currentSelectedIndex.value = paragraphIndex;
    final state = _textBookBloc.state;
    if (state is! TextBookLoaded) return;
    final section = headingSectionRange(
      tableOfContents: state.tableOfContents,
      content: state.content,
      index: paragraphIndex,
    );
    if (section != null) {
      _addTextBookEventIfOpen(SelectHeadingSection(paragraphIndex));
    } else if (state.selectedIndex != paragraphIndex) {
      _addTextBookEventIfOpen(UpdateSelectedIndex(paragraphIndex));
    }
  }

  /// פתיחת דיאלוג דיווח על טעות בספר
  void _openErrorReportDialog(
    String selectedText, {
    required int lineIndex,
    required ({RenderedLineSelection selection, RenderSettings settings})?
    renderedSelection,
  }) {
    final state = context.read<TextBookBloc>().state;
    if (state is! TextBookLoaded) return;

    ErrorReportHelper.showErrorReportDialog(
      context: context,
      selectedText: selectedText,
      state: state,
      fontSize: widget.textSize,
      bookTitle: widget.tab.book.title,
      savedSelectedIndex: lineIndex,
      renderedSelection: renderedSelection,
    );
  }

  /// העתקת פסקה לפי אינדקס (משתמש ב־widget.data[index] ומייצר גם HTML)
  Future<void> _copyParagraphByIndex(
    int index, {
    TextDisplayProfile? profile,
    bool plainTextOnly = false,
  }) async {
    if (index < 0 || index >= widget.data.length) return;

    final text = widget.data[index];
    if (text.trim().isEmpty) return;

    final settingsState = context.read<SettingsBloc>().state;
    final textBookState = context.read<TextBookBloc>().state;
    final loaded = textBookState is TextBookLoaded ? textBookState : null;
    final copyProfile =
        profile ??
        loaded?.displayProfile(
          target: TextTarget.body,
          channel: TextChannel.copy,
        );
    final source =
        copyProfile?.showAnchorMarkers == false &&
            loaded != null &&
            hasChavrutaPlainNoteMarkers(loaded.book)
        ? markChavrutaPlainNoteMarkers(
            text,
            sourceLine: text,
            notes: loaded.bookNotes.notesAt(index),
          )
        : loaded == null
        ? text
        : withLinkAnchorMarkersForCopy(
            text: text,
            index: index,
            state: loaded,
            copyProfile: copyProfile,
            styleIndexByCommentator: _anchorStyles(loaded),
          );

    await copyParagraphToClipboard(
      processedText: copyProfile == null
          ? source
          : applyTextDisplayProfile(source, copyProfile),
      index: index,
      copyWithHeaders: settingsState.copyWithHeaders,
      copyHeaderFormat: settingsState.copyHeaderFormat,
      headerBook: loaded?.book,
      bookContent: loaded?.content,
      isLineLoaded: loaded?.isContentLineLoaded,
      tableOfContents: loaded?.tableOfContents,
      fontFamily: settingsState.fontFamily,
      fontSize: widget.textSize,
      plainTextOnly: plainTextOnly,
    );
  }

  /// העתקת טקסט מעוצב (HTML) ללוח
  /// "העתק כ..." — וריאציות ההעתקה מפרופיל ערוץ ההעתקה של הגוף.
  AppContextMenuEntry _copyAsEntry(
    TextBookLoaded state,
    String? selectedText,
  ) => buildCopyAsMenuEntry(
    base: state.displayProfile(
      target: TextTarget.body,
      channel: TextChannel.copy,
    ),
    selectedText: selectedText,
    onCopy: (profile) => _copyFormattedText(selectedText, false, profile),
  );

  /// בקשת העתקה מקיצור דינמי (ראה DynamicShortcutDispatcher).
  void _onDynamicCopyRequest() {
    final request = widget.tab.dynamicCopyRequestNotifier.value;
    if (request == null || !mounted) return;
    widget.tab.dynamicCopyRequestNotifier.value = null;
    switch (request.kind) {
      case DynamicShortcutKind.copySelectionWith:
        _copyFormattedText(null, false, request.profile, request.plainTextOnly);
      case DynamicShortcutKind.copyParagraphWith:
        final state = _textBookBloc.state;
        final index =
            _currentSelectedIndex.value ??
            (state is TextBookLoaded ? state.selectedIndex : null);
        if (index != null) {
          _copyParagraphByIndex(
            index,
            profile: request.profile,
            plainTextOnly: request.plainTextOnly,
          );
        }
      case DynamicShortcutKind.setTextDisplay:
        break;
    }
  }

  Future<void> _copyFormattedText([
    String? capturedText,
    bool removeNikud = false,
    TextDisplayProfile? profile,
    bool plainTextOnly = false,
  ]) async {
    final plainText = capturedText ?? _savedSelectedText.value;

    debugPrint('_copyFormattedText called with: "$plainText"');
    debugPrint('_currentSelectedIndex: ${_currentSelectedIndex.value}');

    if (plainText == null || plainText.trim().isEmpty) {
      final controller = widget.selectionSyncController;
      final commentarySelection = commentarySelectionForCopy(
        controller: controller,
        mainTextOwner: _selectionOwner,
      );
      if (commentarySelection != null) {
        final guard = await commentarySelection.copyGuard?.call();
        if (!mounted) return;
        final settingsState = context.read<SettingsBloc>().state;
        final book = _textBookBloc.state;
        await ContextMenuUtils.copyFormattedText(
          context: context,
          savedSelectedText: commentarySelection.text,
          fontSize: settingsState.commentatorsFontSizeForBook(
            book is TextBookLoaded ? book.commentatorsFontSize : null,
          ),
          link: commentarySelection.link,
          source: commentarySelection.source,
          removeNikud: removeNikud,
          copyProfile: profile,
          plainTextOnly: plainTextOnly,
          protection: guard?.protection,
          segmentCount: guard?.segmentCount,
        );
        return;
      }
      UiSnack.show(TextBookMessages.selectTextToCopy);
      return;
    }

    try {
      final settingsState = context.read<SettingsBloc>().state;
      final textBookState = context.read<TextBookBloc>().state;
      if (textBookState is! TextBookLoaded) return;

      final selectedIndex = _currentSelectedIndex.value;
      final lineStart = _selectionLineStart;
      final lineEnd = _selectionLineEnd;
      await copySelectedTextForBook(
        plainText: plainText,
        selectedIndex: selectedIndex,
        selectionLineStart: lineStart,
        selectionLineEnd: lineEnd,
        sourceContent: widget.data,
        textBookState: textBookState,
        segmentCount: selectionSegmentCount(
          start: lineStart,
          end: lineEnd,
          text: plainText,
        ),
        settingsState: settingsState,
        fontFamily: settingsState.fontFamily,
        fontSize: widget.textSize,
        removeNikud: removeNikud,
        copyProfile: profile,
        copyTarget: TextTarget.body,
        source: _sourceSelection,
        plainTextOnly: plainTextOnly,
      );
    } catch (e) {
      if (mounted) {
        UiSnack.showError(TextBookMessages.formattedCopyError(e));
      }
    }
  }

  /// Builds the same protected, formatted text as Ctrl+C without touching the clipboard.
  SelectedTextDragPreparation? _captureSelectedTextDrag(String capturedText) {
    final state = _textBookBloc.state;
    if (state is! TextBookLoaded || capturedText.trim().isEmpty) return null;
    final sourceWidget = widget;
    final settingsState = context.read<SettingsBloc>().state;
    final selectedIndex = _currentSelectedIndex.value;
    final lineStart = _selectionLineStart;
    final lineEnd = _selectionLineEnd;
    final source = _sourceSelection;
    final segmentCount = selectionSegmentCount(
      start: lineStart,
      end: lineEnd,
      text: capturedText,
    );
    return () async {
      if (!ensureCopyAllowed(state.protection, segmentCount)) return null;
      final content = await buildSelectedTextCopy(
        plainText: capturedText,
        selectedIndex: selectedIndex,
        selectionLineStart: lineStart,
        selectionLineEnd: lineEnd,
        sourceContent: sourceWidget.data,
        textBookState: state,
        settingsState: settingsState,
        copyTarget: TextTarget.body,
        source: source,
      );
      if (content == null) return null;
      return (
        plainText: content.plainText,
        htmlText: content.htmlText,
        fontFamily: settingsState.fontFamily,
        fontSize: sourceWidget.textSize,
      );
    };
  }

  /// הצגת עורך ההערות
  Future<void> _showNoteEditor([
    String? capturedText,
    int? clickedIndex,
  ]) async {
    final state = _textBookBloc.state;
    if (state is! TextBookLoaded) return;

    final source = SourceSelection.resolve(
      _sourceSelection,
      capturedText ?? _savedSelectedText.value,
      _selectionStartColumn,
    );
    final selectedText = source.text;
    final hasSelection = selectedText?.trim().isNotEmpty == true;

    // בחירה פעילה מקבלת קדימות; בלעדיה משתמשים בשורת הלחיצה,
    // כי האינדקס השמור עשוי להישאר מבחירה קודמת.
    final currentIndex =
        (hasSelection ? _savedSelectedIndex.value : null) ??
        clickedIndex ??
        _savedSelectedIndex.value ??
        state.selectedIndex ??
        widget.tab.index;

    // קבלת הטקסט המזהה של השורה - אם יש טקסט נבחר, משתמשים בו (אחרי הסרת ניקוד), אחרת בטקסט המזהה (כמו שיוצג ככותרת)
    final referenceText = selectedText?.trim().isNotEmpty == true
        ? removeHebrewDiacritics(selectedText!.trim())
        : extractDisplayTextFromLines(
            state.content,
            currentIndex + 1,
            excludeBookTitle: widget.tab.book.title,
          );
    final sourceSelection = hasSelection
        ? mapPersonalNoteSourceSelection(
            bookId: personalNotesBookKey(widget.tab.book),
            lineIndex: currentIndex,
            rawLine: state.content[currentIndex],
            settings: _selectionRenderSettings(
              state,
              context.read<SettingsBloc>().state,
            ),
            selectedText: selectedText!.trim(),
            startHint: source.column,
          )
        : null;

    await createPersonalNote(
      context,
      isNotesPanelOpen: widget.isPersonalNotesTabActive?.call() ?? false,
      bookId: personalNotesBookKey(widget.tab.book),
      categoryId: widget.tab.book.categoryId,
      lineNumber: currentIndex + 1,
      referenceText: referenceText,
      selectedText: selectedText?.trim(),
      selectionColumn: source.column,
      sourceSelectedText: sourceSelection?.text,
      sourceSelectionOffset: sourceSelection?.offset,
      punctuationHidden: state.removePunctuation,
      openNotesPanel: widget.onOpenPersonalNotes,
    );
  }

  /// טיפול בלחיצה על סימון הערה אישית inline: מדגיש את השורה ופותח את החלונית.
  void _onInlineNoteTap(int lineIndex) {
    final state = _textBookBloc.state;
    _addTextBookEventIfOpen(UpdateSelectedIndex(lineIndex));
    _addTextBookEventIfOpen(HighlightLine(lineIndex));
    openPersonalNotesTarget(
      context.read<PersonalNotesBloc>(),
      bookId: personalNotesBookKey(widget.tab.book),
      categoryId: widget.tab.book.categoryId,
      lineNumber: lineIndex + 1,
      visibleLineIndices: state is TextBookLoaded
          ? state.visibleIndices
          : const [],
    );
    if (widget.onOpenPersonalNotes != null) {
      widget.onOpenPersonalNotes!.call();
    } else {
      _addTextBookEventIfOpen(const ToggleLeftPane(true));
    }
  }

  RenderSettings _selectionRenderSettings(
    TextBookLoaded state,
    SettingsState settingsState,
  ) {
    return RenderSettings.fromProfile(
      state.bodyDisplayProfile,
      searchText: state.searchText,
      searchOptions: state.searchOptions,
      alternativeWords: state.alternativeWords,
      spacingValues: state.spacingValues,
      isFuzzySearch: state.searchMode == SearchMode.fuzzy,
      searchMode: state.searchMode,
      searchDistance: state.searchDistance,
      matchPolicy: state.matchPolicy,
      partialWordHighlight: literalPartialWordMatch(
        state.searchText,
        wholeWord: state.searchWholeWord,
      ),
      fontSize: widget.textSize,
      fontFamily: settingsState.fontFamily,
      fontWeight: settingsState.fontBold ? FontWeight.bold : null,
      lineHeight: settingsState.lineHeightForBook(state.lineHeight),
    );
  }

  ({
    SelectionWindow window,
    SelectionLine Function(int) lineAt,
    SelectionParagraphs? paragraphs,
  })
  _buildSelectionWindow(
    TextBookLoaded state,
    SettingsState settingsState,
    int selectionLength,
  ) {
    final renderSettings = _selectionRenderSettings(state, settingsState);
    final lineAt = _selectionLineCache.lines(
      widget.data,
      renderSettings,
      markerKey: (
        state.linksByLine,
        state.bookNotes,
        state.divineNames,
        hasChavrutaPlainNoteMarkers(state.book),
        state.bodyDisplayProfile.showAnchorMarkers,
        state.book.versionTitle,
        _sectionMarkersByLine,
        _sectionHeadingsByLine,
        state.continuousReadingMode,
      ),
      blockHeadings: (index) => _selectionBlockHeadings(index, state),
      injectMarkers: (rawLine, index) => prependSectionMarker(
        _decorateReaderLine(rawLine, index, state, settingsState),
        _sectionMarkersByLine[index],
      ),
    );
    final window = buildSelectionWindow(
      visibleIndices: state.visibleIndices,
      totalLines: widget.data.length,
      selectionLength: selectionLength,
      renderLine: (index) => lineAt(index).text,
    );
    final paragraphs = readerSelectionParagraphs(
      layout: readingLayoutOf(state),
      lines: widget.data,
      baseIndex: window.baseIndex,
      sectionHeadings: _sectionHeadingsByLine,
      splitsAfter: (line) =>
          widget.showCommentaryAsExpansionTiles &&
          state.selectedIndices.contains(line) &&
          _hasCommentaries(state, line),
    );
    return (window: window, lineAt: lineAt, paragraphs: paragraphs);
  }

  List<String> _selectionBlockHeadings(int index, TextBookLoaded state) =>
      readerSelectionBlockHeadings(
        layout: readingLayoutOf(state),
        lines: widget.data,
        line: index,
        sectionHeadings: _sectionHeadingsByLine,
      );

  int _selectionBlockPrefixLength(int index, TextBookLoaded state) =>
      renderSelectionBlockPrefix(
        _selectionBlockHeadings(index, state),
        _selectionRenderSettings(state, context.read<SettingsBloc>().state),
      ).length;

  final _selectionLineCache = SelectionLineCache();

  @visibleForTesting
  int get debugSelectionCachedLineCount => _selectionLineCache._lines.length;

  /// מקשי אזור הקריאה לפי הגדרות הקיצורים: כברירת מחדל ←/→ לקטע הבא/הקודם
  /// ו-Ctrl+←/→ לדף/פרק, כמו החיצים בסרגל (← קדימה, כמו ב-PDF).
  KeyEventResult _handleSideArrowNavigation(FocusNode _, KeyEvent event) {
    _navigationKeys.release(event);
    if (event is KeyUpEvent || ShortcutHelper.isEditingText) {
      return KeyEventResult.ignored;
    }
    final tab = widget.tab;
    final notifier = switch (ShortcutValidator.readerShortcutFor(
      event,
      hasSelection: _savedSelectedText.value != null,
    )) {
      ShortcutValidator.nextSegmentReaderKey => tab.navNextSegmentNotifier,
      ShortcutValidator.prevSegmentReaderKey => tab.navPreviousSegmentNotifier,
      ShortcutValidator.nextTocReaderKey => tab.navNextTocNotifier,
      ShortcutValidator.prevTocReaderKey => tab.navPreviousTocNotifier,
      _ => null,
    };
    if (notifier == null) return KeyEventResult.ignored;
    // החזקת המקש היא נקודת חזרה אחת, כמו החזקת חץ ב-ProgressiveScroll.
    if (_navigationKeys.isRepeat(event)) {
      tab.lines.withoutHistory(() => notifier.value++);
    } else {
      final epoch = tab.lines.navigationEpoch.value;
      notifier.value++;
      // לחיצה שרק בחרה קטע לא התחילה ניווט. הצעד הבא ישמור נקודת חזרה.
      if ((notifier == tab.navNextSegmentNotifier ||
              notifier == tab.navPreviousSegmentNotifier) &&
          epoch == tab.lines.navigationEpoch.value) {
        _navigationKeys.forget(event.logicalKey);
      }
    }
    return KeyEventResult.handled;
  }

  Widget buildKeyboardListener(TextBookBloc bloc) {
    return BlocBuilder<TextBookBloc, TextBookState>(
      bloc: bloc,
      buildWhen: shouldRebuildReader,
      builder: (context, state) {
        if (state is! TextBookLoaded) {
          return const Center(child: CircularProgressIndicator());
        }
        return LayoutBuilder(
          builder: (context, constraints) {
            final revealLine = _commentaryRevealLine;
            if (constraints.maxHeight < _viewportHeight &&
                revealLine != null &&
                _commentaryCardAnchor?.isActive == true) {
              _scheduleCommentaryPosition(revealLine);
            }
            _viewportHeight = constraints.maxHeight;

            // בחירה מהמצביע (עכבר, אצבע) וגם מסיום גרירת עט (PenSelectionGestures).
            void onSelectionChanged(SelectedContent? selection) {
              final plain = selection?.plainText;
              // עדכון מעקב כיוון הגרירה (ל-RtlSelectionShortcuts).
              trackRtlSelection(plain);
              // שינוי בחירה זמני בזמן priming — לא לעבד.
              if (rtlSelectionPriming) return;
              _copySelectionRevision++;
              if (!shouldPersistSelectedText(plain)) {
                if (_isSelectionPointerDown) {
                  _pendingSelectionClear = true;
                  return;
                }
                _clearSelectionState(notify: true);
                return;
              }
              _pendingSelectionClear = false;
              if (_hasLocalCorrections) {
                _savedSelectedText.value = plain;
                _sourceSelection = null;
                widget.onSelectedTextChanged?.call(null, null, null);
                return;
              }
              widget.selectionSyncController?.activate(_selectionOwner);
              // כניסה למצב בחירה כשיש טקסט נבחר
              if (!_selectionManager.isInSelectionMode) {
                // שימוש באינדקס העליון הנראה במקום 0
                _selectionManager.setAnchor(widget.tab.index);
              }

              // חשוב: כדי ש-Ctrl+C יעבוד מיד אחרי סימון טקסט עם העכבר
              // נוודא שהפוקוס נמצא על אזור הקריאה.
              if (!_isSelectionPointerDown) _focusNode.requestFocus();

              // מחשב את מספר השורה המדויק של הטקסט המודגש
              // משתמש באותה לוגיקה כמו בדיווח שגיאות
              final TextBookLoaded? loadedState =
                  _textBookBloc.state is TextBookLoaded
                  ? _textBookBloc.state as TextBookLoaded
                  : null;
              int? foundIndex;
              var fixedPlain = plain;
              SourceSelection? sourceSelection;

              if (loadedState != null) {
                final settingsState = context.read<SettingsBloc>().state;
                final (:window, :lineAt, :paragraphs) = _buildSelectionWindow(
                  loadedState,
                  settingsState,
                  plain!.length,
                );
                final baseIndex = window.baseIndex;
                final visibleLines = window.lines;
                final previousIndex = sessionSelectionIndex(
                  savedSelectedText: _savedSelectedText.value,
                  savedSelectedIndex: _savedSelectedIndex.value,
                );
                final restored = restoreSelectedTextLineBreaksDetailed(
                  selectedText: plain,
                  visibleLines: visibleLines,
                  preferredLine: previousIndex == null
                      ? null
                      : previousIndex - baseIndex,
                  paragraphs: paragraphs,
                );
                _copyMatchingLineCount = restored.maxMatchingLineCount;
                fixedPlain = restored.text;

                final location = resolveSelectionLocation(
                  restored: restored,
                  baseIndex: baseIndex,
                  fallbackIndex: loadedState.selectedIndex,
                );
                final sourceIndices = List<int>.generate(
                  visibleLines.length,
                  (offset) => baseIndex + offset,
                );
                final pointerLocation = locateSingleLineSelectionAtPointer(
                  renderedLines: visibleLines,
                  sourceIndices: sourceIndices,
                  selectedText: fixedPlain,
                  pointerLineIndex: _selectionPointerLineIndex,
                  pointerColumn: _selectionPointerColumn,
                );
                foundIndex =
                    pointerLocation?.lineIndex ?? location.selectedIndex;
                // טווח השורות שהבחירה משתרעת עליהן — לזיהוי סלחני של לחיצה
                // ימנית על הבחירה, ועמודת ההתחלה — רמז לזיהוי המופע הנכון
                // כשאותו טקסט חוזר באותה שורה.
                _selectionLineStart =
                    pointerLocation?.lineIndex ?? location.lineStart;
                _selectionLineEnd =
                    pointerLocation?.lineIndex ?? location.lineEnd;
                _selectionStartColumn =
                    pointerLocation?.column ?? location.startColumn;
                final startLine = _selectionLineStart;
                final startColumn = _selectionStartColumn;
                if (startLine != null && startColumn != null) {
                  sourceSelection = SourceSelection.strip(
                    shownText: fixedPlain,
                    lines: [
                      for (
                        var i = startLine;
                        i <= (_selectionLineEnd ?? startLine);
                        i++
                      )
                        lineAt(i),
                    ],
                    startColumn: startColumn,
                  );
                }
                if (!_isSelectionPointerDown) {
                  _selectionLineCache.clear();
                }
              }

              final source = SourceSelection.resolve(
                sourceSelection,
                fixedPlain,
                _selectionStartColumn,
              );
              if (mounted) {
                _savedSelectedText.value = fixedPlain;
                _sourceSelection = sourceSelection;
                _savedSelectedIndex.value = foundIndex;
                _currentSelectedIndex.value = foundIndex;
                widget.onSelectedTextChanged?.call(
                  source.text,
                  foundIndex,
                  source.column,
                );

                // שליחת event לפלאגינים עם ה-index המדויק
                final selectionText = limitTextToCopySegments(
                  loadedState?.protection ?? BookProtection.none,
                  source.text?.trim() ?? '',
                );
                if (selectionText.isNotEmpty && loadedState != null) {
                  unawaited(
                    PluginRuntimeDispatcher.instance.dispatchEvent(
                      'reader.selection_changed',
                      withSelectionEventDivineNames(
                        {
                          'text': selectionText,
                          'currentRef': loadedState.currentTitle ?? '',
                          'currentBook': loadedState.book.title,
                          'currentBookId': loadedState.book.title,
                          'currentIndex': foundIndex ?? 0,
                          'id': ?loadedState.book.id,
                          'type': PluginBookIdentity.typeOf(loadedState.book),
                          'source': PluginBookIdentity.sourceOf(
                            loadedState.book,
                          ),
                        },
                        state: loadedState,
                        lines: widget.data,
                        paragraphIndex: foundIndex ?? 0,
                        anchor: (
                          lineStart: _selectionLineStart,
                          lineEnd: _selectionLineEnd,
                          startColumn: source.column,
                          pointerColumn: null,
                        ),
                        settings: _selectionRenderSettings(
                          loadedState,
                          context.read<SettingsBloc>().state,
                        ),
                      ),
                    ),
                  );
                }
              }
              _prefetchDictionaryLookups(source.text);
            }

            // יירוט Ctrl+C ממוקם *מעל* ה-SelectionArea — שם מנגנון ה-override
            // של CopySelectionTextIntent מאתר אותו. מתחתיו הוא בלתי-נראה, ואז
            // רצה העתקת ברירת המחדל של Flutter: בלחיצה בודדת הבחירה מתכווצת
            // ל-plainText ריק, והיא נכתבת ללוח כפריט ריק (issue #674).
            return SelectionCopyShortcuts(
              onCopy: _copyFormattedText,
              child: RtlSelectionShortcuts(
                child: Listener(
                  onPointerDown: (event) {
                    if (event.buttons == kPrimaryMouseButton &&
                        !_pointerDownInCommentaryCard) {
                      _isSelectionPointerDown = true;
                    }
                    _pointerDownInCommentaryCard = false;
                  },
                  onPointerUp: (_) => _endSelectionPointer(takeFocus: true),
                  onPointerCancel: (_) =>
                      _endSelectionPointer(takeFocus: false),
                  child: SelectedTextDragRegion(
                    selectedText: () => _savedSelectedText.value,
                    captureContent: _captureSelectedTextDrag,
                    child: DragPreservingSelectionArea(
                      key: _selectionAreaKey,
                      focusNode: _selectionAreaFocusNode,
                      // SelectionArea אחד לכל הרשימה - מאפשר בחירה רציפה בין פסקאות
                      contextMenuBuilder: (context, selectableRegionState) {
                        return const SizedBox.shrink();
                      },
                      onSelectionChanged: onSelectionChanged,
                      child: PenSelectionGestures(
                        onSelectionChanged: onSelectionChanged,
                        child: Shortcuts(
                          // Ctrl+C / Cmd+C מטופלים ב-SelectionCopyShortcuts שמעל.
                          shortcuts: <ShortcutActivator, Intent>{
                            // Windows "classic" copy
                            LogicalKeySet(
                              LogicalKeyboardKey.control,
                              LogicalKeyboardKey.insert,
                            ): const _CopySelectedTextIntent(),
                            // Esc לניקוי בחירה
                            LogicalKeySet(LogicalKeyboardKey.escape):
                                const ClearSelectionIntent(),
                          },
                          child: Actions(
                            actions: <Type, Action<Intent>>{
                              _CopySelectedTextIntent:
                                  CallbackAction<_CopySelectedTextIntent>(
                                    onInvoke: (_) {
                                      _copyFormattedText();
                                      return null;
                                    },
                                  ),
                              ClearSelectionIntent: _ClearSelectionAction(this),
                            },
                            child: widget.isPreviewMode
                                ? _buildPreviewList(state)
                                : ScrollablePositionedListScrollbar(
                                    scrollController:
                                        widget.tab.lines.itemController,
                                    itemCount: readingLayoutOf(state).itemCount,
                                    onNavigationStart:
                                        widget.tab.lines.beginUserNavigation,
                                    labelForIndex: state.tableOfContents.isEmpty
                                        ? null
                                        : (index) => readingScrollbarLabel(
                                            state,
                                            index,
                                          ),
                                    child: ProgressiveScroll(
                                      focusNode: _focusNode,
                                      onKeyEvent: widget.isPreviewMode
                                          ? null
                                          : _handleSideArrowNavigation,
                                      scrollController:
                                          widget.tab.lines.itemController,
                                      onNavigationStart:
                                          widget.tab.lines.beginUserNavigation,
                                      child:
                                          BlocBuilder<
                                            PersonalNotesBloc,
                                            PersonalNotesState
                                          >(
                                            // שאר שדות ה-bloc (חיפוש, טיוטה) משתנים
                                            // בכל הקשה, והבנייה קוראת רק את אלה.
                                            buildWhen: (previous, current) =>
                                                previous.bookId !=
                                                    current.bookId ||
                                                previous.locatedNotes !=
                                                    current.locatedNotes,
                                            builder: (context, notesState) {
                                              final notes =
                                                  notesState.bookId ==
                                                      personalNotesBookKey(
                                                        state.book,
                                                      )
                                                  ? notesState.locatedNotes
                                                  : const <PersonalNote>[];
                                              final noteMap =
                                                  _personalNotesLineIndex
                                                      .forSnapshot(notes);
                                              return SmoothWheelScroll(
                                                child: ScrollPositionReanchor(
                                                  layoutKey: context.select(
                                                    (SettingsBloc bloc) => bloc
                                                        .state
                                                        .lineHeightForBook(
                                                          state.lineHeight,
                                                        ),
                                                  ),
                                                  preferredIndex:
                                                      _selectedItemIndex(state),
                                                  isNavigationActive: () =>
                                                      widget
                                                          .tab
                                                          .lines
                                                          .isNavigating,
                                                  boxForIndex: widget
                                                      .tab
                                                      .lines
                                                      .itemBoxes
                                                      .boxForItem,
                                                  scrollController: widget
                                                      .tab
                                                      .lines
                                                      .itemController,
                                                  positionsListener: widget
                                                      .tab
                                                      .lines
                                                      .positionsListener,
                                                  child: buildOuterList(
                                                    state,
                                                    noteMap,
                                                  ),
                                                ),
                                              );
                                            },
                                          ),
                                    ),
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildPreviewList(TextBookLoaded state) {
    final layout = readingLayoutOf(state);
    final selectedLinesByItem = _selectedLinesByItem(state, layout);
    final itemCount = layout.itemCount;
    // כמו ב-buildOuterList: פתיחה במיקום הטאב (תצוגה מקדימה של תוצאת
    // חיפוש נפתחת בקטע שנמצא, לא בראש הספר).
    final anchor = widget.tab.openingReadingAnchor(state);
    final initialIndex = layout.itemForLine(anchor.line);
    final clampedInitial = itemCount == 0
        ? 0
        : initialIndex.clamp(0, itemCount - 1);

    return ScrollablePositionedListScrollbar(
      scrollController: widget.tab.lines.itemController,
      itemCount: itemCount,
      onNavigationStart: widget.tab.lines.beginUserNavigation,
      child: ProgressiveScroll(
        focusNode: _focusNode,
        scrollController: widget.tab.lines.itemController,
        onNavigationStart: widget.tab.lines.beginUserNavigation,
        child: SmoothWheelScroll(
          child: _trackReadingScroll(
            _withReadingExtentEstimation(
              state,
              crossAxisPadding: _selectionGutter.horizontal,
              builder: (estimateExtent, estimationKey, _) =>
                  ScrollablePositionedList.builder(
                    key: ValueKey((widget.tab, _textBookBloc)),
                    initialScrollIndex: clampedInitial,
                    initialAlignment: anchor.alignment,
                    initialTargetRectResolver: _initialReadingTargetResolver(
                      state,
                      anchor,
                    ),
                    cacheExtentScreens: TickerMode.valuesOf(context).enabled
                        ? kReaderCacheExtentScreens
                        : 0,
                    estimateExtent: estimateExtent,
                    estimationKey: estimationKey,
                    padding: _selectionGutter,
                    itemScrollController: widget.tab.lines.itemController,
                    itemPositionsListener: widget.tab.lines.positionsListener,
                    scrollOffsetController: widget.tab.lines.offsetController,
                    itemCount: itemCount,
                    itemBuilder: (context, index) => wrapReaderItem(
                      item: index,
                      layout: layout,
                      boxes: widget.tab.lines.itemBoxes,
                      child: RepaintBoundary(
                        child: buildExpansiomTile(
                          index,
                          state,
                          const <int, List<PersonalNote>>{},
                          selectedLines: selectedLinesByItem[index] ?? const [],
                          joins: _readerSelectionJoins(
                            state,
                            layout,
                            index,
                            selectedLinesByItem,
                          ),
                        ),
                      ),
                    ),
                  ),
            ),
          ),
        ),
      ),
    );
  }

  TargetRectResolver? _initialReadingTargetResolver(
    TextBookLoaded state,
    ReadingAnchor anchor,
  ) {
    if (widget.tab.lines.captureAnchor() == null &&
        anchor.line == 0 &&
        anchor.intraLineFraction == 0 &&
        anchor.alignment == 0) {
      return null;
    }
    return readingAnchorTargetRectResolver(
      segments: () {
        final latest = _textBookBloc.state;
        return readingSegmentsOf(latest is TextBookLoaded ? latest : state);
      },
      lineIndex: anchor.line,
      intraLineFraction: anchor.intraLineFraction,
      measure: widget.tab.lines.itemBoxes.lineExtent,
    );
  }

  /// [builder] מקבל גם את רוחב עמודת הטקסט לפי רוחב הפריט (null בתצוגה מקדימה).
  Widget _withReadingExtentEstimation(
    TextBookLoaded state, {
    double crossAxisPadding = 0,
    required Widget Function(
      ItemExtentEstimator,
      Object,
      double Function(double)? columnWidth,
    )
    builder,
  }) => Builder(
    builder: (context) {
      final metrics = context.select(
        (SettingsBloc bloc) => (
          fontFamily: bloc.state.fontFamily,
          fontBold: bloc.state.fontBold,
          lineHeight: bloc.state.lineHeightForBook(state.lineHeight),
          textMaxWidth: bloc.state.textMaxWidth,
        ),
      );
      final setting = metrics.textMaxWidth;
      // בלי הגבלה (0) כל הפריט ברוחב מלא, כולל כרטיס המפרשים — אז העמודה היא הרוחב.
      double columnWidth(double width) {
        final column = resolveTextColumnMaxWidth(
          setting: setting,
          availableWidth: width,
        );
        return column > 0 ? column : width;
      }

      final columnWidthOrNull = widget.isPreviewMode ? null : columnWidth;
      return ReadingExtentEstimation(
        segments: readingSegmentsOf(state),
        controller: widget.tab.lines.itemController,
        fontSize: widget.textSize,
        fontFamily: AppFonts.renderFontFamily(metrics.fontFamily),
        fontWeight: metrics.fontBold ? FontWeight.bold : null,
        fontVariations: AppFonts.boldFontVariations(
          metrics.fontFamily,
          metrics.fontBold ? FontWeight.bold : FontWeight.normal,
        ),
        lineHeight: metrics.lineHeight,
        styleKey: setting,
        textWidth: columnWidthOrNull,
        crossAxisPadding: crossAxisPadding,
        builder: (estimator, estimationKey) =>
            builder(estimator, estimationKey, columnWidthOrNull),
      );
    },
  );

  int? _selectedItemIndex(TextBookLoaded state) {
    final line = state.selectedIndex;
    final layout = readingLayoutOf(state);
    if (line == null || layout.isEmpty) return line;
    return layout.itemForLine(line);
  }

  // פריטים נשמרים לשימוש חוזר כשהבחירה בתוכם והחיבור לשכניהם לא השתנו.
  final Map<
    int,
    ({List<int> selected, ({bool top, bool bottom}) joins, Widget item})
  >
  _readerItems = {};
  ({TextBookLoaded state, Object notes, double viewport})? _readerItemsInputs;

  Map<int, List<int>> _selectedLinesByItem(
    TextBookLoaded state,
    ReadingLayout layout,
  ) {
    final result = <int, List<int>>{};
    for (final line in state.selectedIndices) {
      if (line < 0 || line >= layout.lineCount) continue;
      (result[layout.itemForLine(line)] ??= []).add(line);
    }
    return result;
  }

  ({bool top, bool bottom}) _readerSelectionJoins(
    TextBookLoaded state,
    ReadingLayout layout,
    int item,
    Map<int, List<int>> selectedLinesByItem,
  ) {
    if (!selectedLinesByItem.containsKey(item)) {
      return (top: false, bottom: false);
    }
    final firstLine = layout.firstLineOf(item);
    final lastLine = layout.lastLineOf(item);
    final joins = selectionBarJoins(
      state.selectedIndices.contains,
      firstLine: firstLine,
      lastLine: lastLine,
    );
    if (!widget.showCommentaryAsExpansionTiles) return joins;

    // הכרטיס מוצג אחרי השורה הראשונה שנבחרה בפריט. אם היא גם האחרונה,
    // הכרטיס מפריד בין שני פסי הסימון.
    bool endsWithCard(int item, int line) =>
        selectedLinesByItem[item]?.first == line &&
        _hasCommentaries(state, line);
    return (
      top: joins.top && !endsWithCard(item - 1, firstLine - 1),
      bottom: joins.bottom && !endsWithCard(item, lastLine),
    );
  }

  /// [previous] עם שדות [current] שהפריטים אינם קוראים בבנייתם: שדות של
  /// תפריט ההקשר, שקורא את המצב העדכני בפתיחתו, הכותרת הנוכחית, שמתעדכנת
  /// בגלילה ונקראת רק מה-bloc, ושדות שמשנים שורות בודדות ([buildOuterList]
  /// בונה מחדש רק את הפריטים שלהן).
  static TextBookLoaded _withLineScopedFields(
    TextBookLoaded previous,
    TextBookLoaded current,
  ) => previous.copyWith(
    linksLoading: current.linksLoading,
    commentatorGroups: current.commentatorGroups,
    availableCommentators: current.availableCommentators,
    unresolvedCommentators: current.unresolvedCommentators,
    commentatorsLoaded: current.commentatorsLoaded,
    commentatorsLoadSucceeded: current.commentatorsLoadSucceeded,
    rareCommentators: current.rareCommentators,
    currentTitle: current.currentTitle,
    activeCommentators: current.activeCommentators,
    divineNames: current.divineNames,
    shownCommentators: current.shownCommentators,
    // משנה רק את הרוחב; השורות מתאימות את עצמן בפריסה.
    showLeftPane: current.showLeftPane,
  );

  Widget buildOuterList(
    TextBookLoaded state,
    Map<int, List<PersonalNote>> noteMap,
  ) {
    // פריט לכל שורה במצב רגיל ולכל פסקה במצב רציף; tab.index הוא שורת מקור.
    final layout = readingLayoutOf(state);
    final previous = _readerItemsInputs;
    // מדיניות הבנייה משווה חלק מאוספי המצב לפי גודל, והפריט קורא את תוכנם.
    if (previous == null ||
        !identical(previous.notes, noteMap) ||
        previous.viewport != _viewportHeight ||
        !identical(previous.state.links, state.links) ||
        !identical(previous.state.linksByLine, state.linksByLine) ||
        !identical(previous.state.tableOfContents, state.tableOfContents) ||
        !identical(previous.state.loadedLineFlags, state.loadedLineFlags) ||
        shouldRebuildIgnoringSelection(
          _withLineScopedFields(previous.state, state),
          state,
        )) {
      _readerItems.clear();
    } else {
      final before = previous.state;
      final marksChanged =
          !identical(before.divineNames, state.divineNames) ||
          !setEquals(before.shownCommentators, state.shownCommentators);
      final cardChanged = !listEquals(
        before.activeCommentators,
        state.activeCommentators,
      );
      bool lineChanged(int line) =>
          !listEquals(
            before.divineNames.spansAt(line),
            state.divineNames.spansAt(line),
          ) ||
          !listEquals(
            before.bodyAnchorLinksAt(line),
            state.bodyAnchorLinksAt(line),
          );
      // כרטיס המפרשים מוצג רק בפריט נבחר; שמות קודש ועוגנים — בשורה שלהם.
      _readerItems.removeWhere(
        (item, cached) =>
            cardChanged && cached.selected.isNotEmpty ||
            marksChanged &&
                Iterable.generate(
                  layout.lineCountOf(item),
                  (i) => layout.firstLineOf(item) + i,
                ).any(lineChanged),
      );
    }
    _readerItemsInputs = (
      state: state,
      notes: noteMap,
      viewport: _viewportHeight,
    );
    final selectedLinesByItem = _selectedLinesByItem(state, layout);
    _commentaryCards.removeWhere(
      (line, _) => !state.selectedIndices.contains(line),
    );
    final anchor = widget.tab.openingReadingAnchor(state);
    final initialIndex = layout.itemForLine(anchor.line);
    final itemCount = layout.itemCount;
    final clampedInitial = itemCount == 0
        ? 0
        : initialIndex.clamp(0, itemCount - 1);

    // מרווח ברוחב המסילה בקצה הנגדי ממרכז את הטקסט; הוא בתוך הרשימה ולא
    // סביבה, כדי שטעם שבולט אחרי המילה האחרונה בשורה לא ייחתך בגבול שלה.
    final padding =
        const EdgeInsetsDirectional.only(
          end: ScrollablePositionedListScrollbar.trackWidth,
        ).resolve(Directionality.of(context)) +
        _selectionGutter;
    // המצב ב-key מאלץ יצירת רשימה חדשה בהחלפת מצב רציף, כך שהפריים הראשון
    // כבר מצויר ב-initialScrollIndex הנכון — בלי הבזק של מיקום שגוי.
    final list = _withReadingExtentEstimation(
      state,
      crossAxisPadding: padding.horizontal,
      builder: (estimateExtent, estimationKey, columnWidth) =>
          ScrollablePositionedList.builder(
            key: ValueKey((
              widget.tab,
              _textBookBloc,
              state.continuousReadingMode,
            )),
            initialScrollIndex: clampedInitial,
            initialAlignment: anchor.alignment,
            initialTargetRectResolver: _initialReadingTargetResolver(
              state,
              anchor,
            ),
            cacheExtentScreens: TickerMode.valuesOf(context).enabled
                ? kReaderCacheExtentScreens
                : 0,
            estimateExtent: estimateExtent,
            estimationKey: estimationKey,
            // הגבהים תלויים ברוחב העמודה בלבד; הבאנר שבפריט 0 פרוס ברוחב המלא.
            crossAxisLayoutKey: columnWidth == null
                ? null
                : state.protection.hasBanner
                ? (width) => (width, columnWidth(width))
                : columnWidth,
            padding: padding,
            itemPositionsListener: widget.tab.lines.positionsListener,
            itemScrollController: widget.tab.lines.itemController,
            scrollOffsetController: widget.tab.lines.offsetController,
            itemCount: itemCount,
            itemBuilder: (context, index) {
              final selected = selectedLinesByItem[index] ?? const <int>[];
              final joins = _readerSelectionJoins(
                state,
                layout,
                index,
                selectedLinesByItem,
              );
              final cached = _readerItems[index];
              if (cached != null &&
                  listEquals(cached.selected, selected) &&
                  cached.joins == joins) {
                return cached.item;
              }
              // מבודד את שכבת הצביעה של כל פריט - rebuild של פריט בודד (בחירה/
              // הדגשה) או emit של warming לא יצבע מחדש את כל ה-viewport.
              final tile = RepaintBoundary(
                child: buildExpansiomTile(
                  index,
                  state,
                  noteMap,
                  selectedLines: selected,
                  joins: joins,
                ),
              );
              final bannerText = state.protection.bannerText;
              final item = ItemSelectionContainer(
                child: index == 0 && state.protection.hasBanner
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          BookSourceBanner(
                            text: bannerText!,
                            fontSize: widget.textSize,
                          ),
                          tile,
                        ],
                      )
                    : tile,
              );
              late final ReaderItemBox wrapped;
              wrapped = ReaderItemBox(
                item: index,
                boxes: widget.tab.lines.itemBoxes,
                onUnmount: () {
                  if (identical(_readerItems[index]?.item, wrapped) &&
                      wrapped.boxes.boxForItem(index) == null) {
                    _readerItems.remove(index);
                  }
                },
                child: item,
              );
              _readerItems[index] = (
                selected: selected,
                joins: joins,
                item: wrapped,
              );
              return wrapped;
            },
          ),
    );
    return PageStorage(
      key: ObjectKey(_commentaryStorage),
      bucket: _commentaryStorage,
      child: _trackReadingScroll(list),
    );
  }

  Widget _trackReadingScroll(Widget child) => Listener(
    onPointerDown: (event) => EnhancedGestureDetector.cancelPendingTap(
      _commentaryStorage,
      exceptPointer: event.pointer,
    ),
    onPointerSignal: (_) =>
        EnhancedGestureDetector.cancelPendingTap(_commentaryStorage),
    child: NotificationListener<ScrollStartNotification>(
      onNotification: (notification) {
        if (notification.depth == 0) _cancelCommentaryReveal();
        return false;
      },
      child: SplitBookNextPartButton(
        tab: widget.tab,
        content: widget.data,
        enabled: !widget.isPreviewMode,
        child: widget.tab.lines.trackUserScroll(child),
      ),
    ),
  );

  Widget buildExpansiomTile(
    int index,
    TextBookLoaded state,
    Map<int, List<PersonalNote>> noteMap, {
    required List<int> selectedLines,
    required ({bool top, bool bottom}) joins,
  }) {
    // [index] הוא מספר הפריט; פריט של מצב רציף עשוי לעטוף כמה שורות מקור.
    final segments = readingSegmentsOf(state);
    final segment = index < segments.length ? segments[index] : null;
    final primaryLineIndex = segment?.startLineIndex ?? index;
    final isMultiLine =
        state.continuousReadingMode &&
        segment != null &&
        !segment.isHeader &&
        segment.sourceLineIndices.length > 1;
    if (isMultiLine && !segment.isLoaded) {
      return UnloadedParagraphPlaceholder(
        lineCount: segment.sourceLineIndices.length,
        fontSize: widget.textSize,
        lineHeight: state.lineHeight,
      );
    }
    final itemLines = segment?.sourceLineIndices ?? [primaryLineIndex];
    final isSelected = selectedLines.isNotEmpty;
    // גם השורה של לחיצה בפריט שלא פגעה בשורה — הכרטיס שבתוכו שייך לה.
    final selectedLineIndex = selectedLines.firstOrNull ?? primaryLineIndex;
    final marks = readerLineMarks(state, primaryLineIndex);
    final notesForLine =
        noteMap[primaryLineIndex + 1] ?? const <PersonalNote>[];

    ReaderLineHit? hitAt(BuildContext itemContext, Offset globalPosition) =>
        readerItemHit(itemContext, globalPosition, isMultiLine: isMultiLine);

    bool inItem(int line) =>
        segment?.containsLine(line) ?? line == primaryLineIndex;

    int? lineAtPointer() => readerItemPointerLine(
      pointerLine: _selectionPointerLineIndex,
      inItem: inItem,
      isMultiLine: isMultiLine,
      primaryLine: primaryLineIndex,
    );

    final theme = Theme.of(context);
    final touchLongPressBehavior = theme.platform == TargetPlatform.windows
        ? TouchLongPressBehavior.selectText
        : TouchLongPressBehavior.openMenu;
    // ברקע ובסמן של פריט רב-שורתי מטפלות השורות עצמן.
    final backgroundColor = isMultiLine
        ? null
        : readerLineBackgroundColor(marks.background, theme);
    final sectionHeadings = isMultiLine
        ? null
        : _sectionHeadingsByLine[primaryLineIndex];

    Widget paragraph(Key key) => Column(
      key: key,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // הכותרת אינה חלק מהשורה: מחוץ לרקע הבחירה ולמחוות שלה.
        if (sectionHeadings != null)
          Builder(
            builder: (headingContext) => AppContextMenuRegion(
              touchLongPressBehavior: touchLongPressBehavior,
              shouldPreserveSelectionOnSecondaryTap: (position) {
                final range = renderedParagraphRangeAtPosition(
                  root: headingContext.findRenderObject()!,
                  globalPosition: position,
                );
                return range != null &&
                    _shouldPreserveSelectionAt(
                      position,
                      primaryLineIndex,
                      headingContext,
                      blockRange: range,
                    );
              },
              menuBuilder: (menuContext, position) => _buildContextMenuForIndex(
                state,
                primaryLineIndex,
                menuContext,
                _savedSelectedText.value,
                position,
              ),
              child: Listener(
                onPointerDown: (event) {
                  if (event.buttons != kPrimaryMouseButton) return;
                  _selectionPointerLineIndex = primaryLineIndex;
                  _selectionPointerColumn = renderedTextOffsetAtPosition(
                    root: headingContext.findRenderObject()!,
                    globalPosition: event.position,
                  );
                  final range = renderedParagraphRangeAtPosition(
                    root: headingContext.findRenderObject()!,
                    globalPosition: event.position,
                  );
                  if (_selectionPointerColumn != null && range != null) {
                    _selectionPointerColumn =
                        _selectionPointerColumn! + range.$1;
                  }
                },
                child: _buildSectionHeadings(state, sectionHeadings),
              ),
            ),
          ),

        // הטקסט של הספר - ללא SelectionArea נפרד, כי יש SelectionArea כללי
        Builder(
          // בלי אנימציה: טיקר לכל שורה הופך פירוק המוני של שורות לריבועי.
          builder: (itemContext) => DecoratedBox(
            // decoration קבוע שומר על עומק הטקסט ועל מצב <details> בבחירה.
            decoration: BoxDecoration(color: backgroundColor),
            child: Listener(
              onPointerDown: (event) {
                if (event.buttons != kPrimaryMouseButton) return;
                _copyDrag = null;
                _copyPointerId =
                    event.kind == PointerDeviceKind.mouse &&
                        !HardwareKeyboard.instance.isShiftPressed
                    ? event.pointer
                    : null;
                _cancelCommentaryReveal();
                final hit = hitAt(itemContext, event.position);
                final root = context.findRenderObject();
                _selectionPointerLineIndex = isMultiLine
                    ? hit?.lineIndex
                    : primaryLineIndex;
                _selectionPointerColumn = hit != null || isMultiLine
                    ? hit?.column
                    : root == null
                    ? null
                    : renderedTextOffsetAtPosition(
                        root: root,
                        globalPosition: event.position,
                      );
                if (_selectionPointerColumn != null) {
                  _selectionPointerColumn =
                      _selectionPointerColumn! +
                      _selectionBlockPrefixLength(primaryLineIndex, state);
                }
              },
              onPointerUp: (event) {
                if (_copyPointerId != event.pointer) return;
                _copyPointerId = null;
                if (state.protection.allowsCopyOf(_copyMatchingLineCount)) {
                  return;
                }
                final root = itemContext.findRenderObject();
                final hit = root == null
                    ? null
                    : readerLineAt(root, event.position);
                if (hit == null ||
                    hit.lineIndex != _selectionPointerLineIndex) {
                  return;
                }
                _copyDrag = (
                  revision: _copySelectionRevision,
                  line: hit.lineIndex,
                  fromColumn: _selectionPointerColumn,
                  toColumn: hit.column == null
                      ? null
                      : hit.column! +
                            _selectionBlockPrefixLength(
                              primaryLineIndex,
                              state,
                            ),
                );
              },
              child: EnhancedGestureDetector(
                coordinationGroup: _commentaryStorage,
                behavior: HitTestBehavior.translucent,
                onDragSelectionStart: () {
                  // בתצוגה מקדימה בחירת טקסט נשארת ב-SelectionArea,
                  // אבל אין בחירת שורה או פס סימון שאפשר לפעול עליו.
                  if (widget.isPreviewMode || _hasLocalCorrections) return;
                  // כניסה למצב בחירה בגלל drag
                  final line = lineAtPointer();
                  if (line != null && !_selectionManager.isInSelectionMode) {
                    _selectionManager.setAnchor(line);
                  }
                },
                onSingleTap: () {
                  if (_hasLocalCorrections) return;
                  if (_anchorHandledCurrentTap) {
                    _anchorHandledCurrentTap = false;
                    return;
                  }
                  if (widget.isPreviewMode) {
                    // אין בחירת שורה בתצוגה מקדימה — רק פוקוס לגלילה בחיצים.
                    _focusNode.requestFocus();
                    return;
                  }
                  final line = lineAtPointer();
                  if (line == null) return;
                  _focusNode.requestFocus();
                  // מאפס את הטקסט השמור כשלוחצים על הפסקה
                  if (mounted) {
                    _savedSelectedText.value = null;
                    _savedSelectedIndex.value = null;
                    _currentSelectedIndex.value = null;
                    _selectionLineStart = null;
                    _selectionLineEnd = null;
                    _selectionStartColumn = null;
                    widget.onSelectedTextChanged?.call(null, null, null);
                  }
                  final selection = _textBookBloc.state;
                  if (selection is TextBookLoaded &&
                      selection.shouldClearSelectionOnTap(line)) {
                    _addTextBookEventIfOpen(const UpdateSelectedIndex(null));
                    return;
                  }
                  _selectParagraphForContextMenu(line);
                  if (widget.showCommentaryAsExpansionTiles &&
                      selection is TextBookLoaded &&
                      _hasCommentaries(selection, line)) {
                    _revealCommentaryCardBelow(line);
                  }
                },
                onDoubleTap: () {
                  if (widget.isPreviewMode || _hasLocalCorrections) return;
                  // SelectionArea בוחר את המילה; כאן רק מצב הבחירה של השורה.
                  final line = lineAtPointer();
                  if (line == null) return;
                  _focusNode.requestFocus();
                  _selectionManager.enterDoubleClickMode(line);
                },
                onShiftClick: () {
                  if (widget.isPreviewMode || _hasLocalCorrections) return;
                  // Shift+Click → בחירת טווח; SelectionArea בוחר את הטקסט.
                  final line = lineAtPointer();
                  if (line == null) return;
                  _focusNode.requestFocus();
                  if (!_selectionManager.hasAnchor()) {
                    _selectionManager.setAnchor(line);
                  }
                },
                onCtrlClick: () {
                  if (widget.isPreviewMode || _hasLocalCorrections) return;
                  // Ctrl+Click → הוספה/הסרה של השורה מבחירה מרובה
                  final line = lineAtPointer();
                  if (line == null) return;
                  _focusNode.requestFocus();
                  _addTextBookEventIfOpen(
                    UpdateSelectedIndex(line, additive: true),
                  );
                },
                onSecondaryTapDown: (details) {
                  // שומר את השורה שנלחצה לשימוש בתפריט ההקשר
                  if (!mounted) return;
                  final hit = hitAt(itemContext, details.globalPosition);
                  _currentSelectedIndex.value =
                      hit?.lineIndex ?? selectedLineIndex;
                  final root = hit?.root ?? context.findRenderObject();
                  final selectedText = _savedSelectedText.value;
                  final occurrenceStart = root == null || selectedText == null
                      ? null
                      : renderedSelectionStartAtPosition(
                          root: root,
                          globalPosition: details.globalPosition,
                          selectedSegment: selectedText,
                          lineRange: hit?.lineRange,
                        );
                  if (occurrenceStart != null) {
                    _selectionStartColumn =
                        occurrenceStart +
                        _selectionBlockPrefixLength(primaryLineIndex, state);
                  }
                },
                // הטקסט הנבחר נקרא בפתיחת התפריט; האזנה אליו בנתה מחדש את
                // שכבת התפריט של כל שורה גלויה בכל שינוי בבחירה.
                child: _ChildBuilder(
                  child: BlocBuilder<SettingsBloc, SettingsState>(
                    buildWhen: _shouldRebuildLineForSettings,
                    builder: (context, settingsState) {
                      final lineContext = _readerLineContext(
                        state,
                        settingsState,
                        noteMap,
                      );
                      final content = isMultiLine
                          ? _buildMultiLineItem(
                              itemContext,
                              itemLines,
                              state,
                              lineContext,
                              settingsState,
                              noteMap,
                              commentaryAfter:
                                  widget.showCommentaryAsExpansionTiles &&
                                      isSelected &&
                                      _hasCommentaries(
                                        state,
                                        selectedLineIndex,
                                      )
                                  ? selectedLineIndex
                                  : null,
                            )
                          : ReaderLineBlock(
                              lineIndex: primaryLineIndex,
                              child: _lineTextWidget(
                                buildReaderLineSpec(
                                  primaryLineIndex,
                                  lineContext,
                                ),
                                state,
                                notesForLine,
                                belowSectionHeadings: sectionHeadings != null,
                              ),
                            );
                      // שומרים מקום לטקסט שטרם נטען בלי להסתיר תוכן נלווה.
                      final text = segment?.isLoaded == false
                          ? ConstrainedBox(
                              constraints: BoxConstraints(
                                minHeight:
                                    widget.textSize *
                                    settingsState.lineHeightForBook(
                                      state.lineHeight,
                                    ),
                              ),
                              child: content,
                            )
                          : content;
                      // הסמן עוטף את עמודת הטקסט, כדי שיהיה צמוד אליה גם
                      // כשהיא ממורכזת וצרה מהפריט.
                      final column = _withSelectionGutter(
                        isMultiLine: isMultiLine,
                        isSelected: isSelected,
                        selectedLines: selectedLines,
                        joins: joins,
                        color: theme.colorScheme.primary,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: 2.0,
                          ),
                          child: text,
                        ),
                      );
                      // שינוי רוחב (חלונית הצד, גודל החלון) עוטף מחדש את אותה
                      // עמודה בלי לבנות את השורה מחדש.
                      return LayoutBuilder(
                        builder: (context, constraints) {
                          // בתצוגה מקדימה הרוחב הזמין הוא של החלונית, לא של
                          // אזור קריאה — הגבלת רוחב הטקסט הייתה מצרה אותו שוב.
                          final textMaxWidth = widget.isPreviewMode
                              ? 0.0
                              : resolveTextColumnMaxWidth(
                                  setting: settingsState.textMaxWidth,
                                  availableWidth: constraints.maxWidth,
                                );
                          return textMaxWidth > 0
                              ? Center(
                                  child: ConstrainedBox(
                                    constraints: BoxConstraints(
                                      maxWidth: textMaxWidth,
                                    ),
                                    child: column,
                                  ),
                                )
                              : column;
                        },
                      );
                    },
                  ),
                  builder: (context, child) {
                    return AppContextMenuRegion(
                      touchLongPressBehavior: touchLongPressBehavior,
                      // לחיצה ימנית על הטקסט המסומן (כולל הרווח שבין שורות-תצוגה של
                      // שורת-מקור שנשברה) לא תשחרר את הבחירה; לחיצה על חלק לא-מסומן
                      // מבטלת כרגיל.
                      shouldPreserveSelectionOnSecondaryTap: (globalPosition) {
                        final hit = hitAt(itemContext, globalPosition);
                        return _shouldPreserveSelectionAt(
                          globalPosition,
                          hit?.lineIndex ?? selectedLineIndex,
                          context,
                          hit: hit,
                        );
                      },
                      menuBuilder: (menuCtx, tapPos) {
                        final hit = hitAt(itemContext, tapPos);
                        return [
                          ...ContextMenuUtils.buildInlineLinkContextMenuEntries(
                            menuCtx,
                            tapPos,
                          ),
                          ..._buildContextMenuForIndex(
                            state,
                            hit?.lineIndex ?? selectedLineIndex,
                            menuCtx,
                            _savedSelectedText.value,
                            tapPos,
                            lineRange: hit?.lineRange,
                            reportRoot:
                                hit?.root ?? itemContext.findRenderObject(),
                          ),
                        ];
                      },
                      child: child,
                    );
                  },
                ),
              ),
            ),
          ),
        ),
        // ספר רש"י כספר ראשי: לעזי השורות מתחתיהן, כמו בחלונית המפרשים.
        if (isRashiTitle(state.book.title))
          for (final lineIndex in itemLines)
            SelectionContainer.disabled(
              child: _inTextColumn(
                LaazCommentarySubBlock.forLine(
                  rashiBookTitle: state.book.title,
                  rashiLineIndex: lineIndex + 1,
                  baseFontSize: widget.textSize,
                ),
              ),
            ),
        // בפריט רב-שורתי הכרטיס מוצג בתוכו, מתחת לשורה שנלחצה (issue #875).
        if (!isMultiLine &&
            widget.showCommentaryAsExpansionTiles &&
            isSelected &&
            _hasCommentaries(state, selectedLineIndex))
          _inTextColumn(_buildCommentaryCard(state, selectedLineIndex)),
      ],
    );

    // החלפת עוגן מחליפה slivers; רק תוכן אינטראקטיבי צריך לעבור ביניהם.
    if (_detailsTag.hasMatch(widget.data[primaryLineIndex])) {
      return Builder(
        builder: (itemContext) => paragraph(
          _ParagraphStateKey(Scrollable.of(itemContext), primaryLineIndex),
        ),
      );
    }
    return paragraph(PageStorageKey('segment-$primaryLineIndex'));
  }

  /// סמן הבחירה שבשוליים: לפריט של שורה אחת — לכל גובהו; לפריט רב-שורתי —
  /// רק לאורך השורות הנבחרות.
  Widget _withSelectionGutter({
    required bool isMultiLine,
    required bool isSelected,
    required List<int> selectedLines,
    required ({bool top, bool bottom}) joins,
    required Color color,
    required Widget child,
  }) {
    if (isMultiLine) {
      return ReaderLineGutter(
        color: color,
        selectedLines: selectedLines.toSet(),
        gutter: kSelectionGutterWidth,
        joinTop: joins.top,
        joinBottom: joins.bottom,
        child: child,
      );
    }
    return CustomPaint(
      painter: isSelected
          ? SelectionGutterPainter(
              color,
              gutter: kSelectionGutterWidth,
              joinTop: joins.top,
              joinBottom: joins.bottom,
            )
          : null,
      child: child,
    );
  }

  void _cancelCommentaryReveal() =>
      _cancelCommentaryRevealFor(widget.tab.lines);

  void _cancelCommentaryRevealFor(LineScrollController lines) {
    final target = _anchorScrollTargetNotifier.value;
    if (target != null && target.linkKey == null) {
      _anchorScrollTargetNotifier.value = null;
    }
    if (_commentaryRevealLine == null) return;
    _commentaryRevealGeneration++;
    _commentaryRevealLine = null;
    _commentaryRevealPlace = null;
    _commentaryRevealSelectionLine = null;
    _commentaryRevealSelectionObserved = false;
    _commentaryCardAnchor?.cancel();
    _commentaryCardAnchor = null;
    final controller = lines.itemController.listController;
    controller?.cancelPositioning();
    controller?.stickTarget = null;
  }

  void _revealCommentaryCardBelow(
    int line, {
    String? commentator,
    int? selectionLine,
  }) {
    if (!mounted || _disposed) return;
    final scroll = widget.tab.lines.itemController.scrollController;
    final atEnd =
        scroll != null &&
        scroll.hasClients &&
        scroll.position.extentAfter <= 0.5;
    widget.tab.lines.beginUserNavigation();
    _commentaryRevealLine = line;
    _commentaryRevealSelectionLine = selectionLine ?? line;
    _commentaryRevealAtEnd = atEnd;
    if (atEnd) {
      widget.tab.lines.itemController.listController?.stickTarget =
          const StickTarget.bottom();
    }
    if (commentator != null) {
      _anchorScrollTargetNotifier.value = (
        lineIndex: line,
        title: commentator,
        linkKey: null,
      );
    }
    _onTextBookState(_textBookBloc.state);
  }

  /// פותח את כרטיס המפרשים שמתחת ל-[paragraphIndex] וגולל בו אל [title].
  void _revealCommentatorBelow(
    TextBookLoaded state,
    int paragraphIndex,
    String title,
  ) {
    final section = headingSectionRange(
      tableOfContents: state.tableOfContents,
      content: state.content,
      index: paragraphIndex,
    );
    final sourceLine = section == null
        ? paragraphIndex
        : firstCommentatorSourceIndex(
            title: title,
            content: state.content,
            paragraphIndex: paragraphIndex,
            endIndex: section.end,
            linksByLine: state.linksByLine,
            bookNotes: state.bookNotes,
            queriedSourceIndex: _paragraphCommentatorsCache.firstSourceIndex(
              state.book,
              paragraphIndex,
              title,
              endIndex: section.end,
            ),
          );
    if (sourceLine == null) return;
    _revealCommentaryCardBelow(
      sourceLine,
      commentator: title,
      selectionLine: paragraphIndex,
    );
  }

  void _onCommentatorJumpRequest() {
    final request = widget.commentatorJumpRequests?.value;
    final state = _textBookBloc.state;
    if (!mounted || request == null || state is! TextBookLoaded) return;
    final paragraphIndex =
        state.selectedIndex ??
        (state.selectedIndices.isEmpty
            ? null
            : state.selectedIndices.reduce(math.min));
    if (paragraphIndex == null) return;
    _revealCommentatorBelow(state, paragraphIndex, request.title);
  }

  void _onCommentaryScrollTargetHandled(_CommentaryScrollTarget target) {
    if (target.linkKey != null || _anchorScrollTargetNotifier.value != target) {
      return;
    }
    _anchorScrollTargetNotifier.value = null;
    final state = _textBookBloc.state;
    if (state is TextBookLoaded &&
        state.selectedIndices.contains(target.lineIndex) &&
        hasCommentariesForLine(
          activeCommentators: [target.title],
          content: state.content,
          linksByLine: state.linksByLine,
          index: target.lineIndex,
          bookNotes: state.bookNotes,
        )) {
      _revealCommentaryCardBelow(
        target.lineIndex,
        selectionLine: _commentaryRevealSelectionLine,
      );
    } else {
      _cancelCommentaryReveal();
    }
  }

  void _scheduleCommentaryPosition(int line, {bool cardResized = false}) {
    final generation = _commentaryRevealGeneration;
    if (_scheduledCommentaryGeneration == generation) {
      _scheduledCommentaryResize |= cardResized;
      return;
    }
    _scheduledCommentaryGeneration = generation;
    _scheduledCommentaryResize = cardResized;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scheduledCommentaryGeneration != generation) return;
      final resized = _scheduledCommentaryResize;
      _scheduledCommentaryGeneration = null;
      unawaited(
        _positionCommentaryCard(line, generation, cardResized: resized),
      );
    });
  }

  void _onCommentaryCardGeometryChanged(int line) {
    if (_commentaryRevealLine == line &&
        _commentaryRevealPlace?.height == _viewportHeight &&
        _commentaryCardAnchor?.isActive != false) {
      _scheduleCommentaryPosition(line, cardResized: true);
    }
  }

  Future<void> _positionCommentaryCard(
    int line,
    int generation, {
    bool cardResized = false,
  }) async {
    if (!mounted || generation != _commentaryRevealGeneration) return;
    final lines = widget.tab.lines;
    final scroll = lines.itemController.scrollController;
    final registration = _commentaryCards[line];
    final card = registration?.key.currentContext?.findRenderObject();
    final target = _anchorScrollTargetNotifier.value;
    if (target != null && target.linkKey == null && target.lineIndex == line) {
      // בכותרת היעד יכול להיות פסקה שטרם נבנתה. מגיעים אליה בלי לשנות
      // את בחירת היחידה; הכרטיס מוסר אחר כך את בקשת המפרש והיישור הסופי.
      if (card == null && scroll != null && scroll.hasClients) {
        final state = _textBookBloc.state;
        if (state is! TextBookLoaded) return;
        await lines.itemController.withoutNotifying(
          () => lines.itemController.jumpToAsync(
            index: readingLayoutOf(state).itemForLine(line),
            alignment: 0.15,
          ),
        );
      }
      return;
    }
    if (scroll == null ||
        !scroll.hasClients ||
        card is! RenderBox ||
        !card.hasSize) {
      return;
    }
    final viewport = RenderAbstractViewport.of(card);
    final viewportBox = viewport as RenderBox;
    final top = card.localToGlobal(Offset.zero, ancestor: viewportBox).dy;
    final height = scroll.position.viewportDimension;
    final bottom = top + card.size.height;
    // עוגן קיים נשמר כל עוד יש לכרטיס מקום גם אחרי צמצום התצוגה.
    if (!cardResized &&
        _commentaryCardAnchor?.isActive == true &&
        (top <= height * 0.25 || (top >= 0 && bottom <= height + 0.5))) {
      return;
    }
    final tail = scroll.position.extentAfter + height - top - card.size.height;
    if (_commentaryRevealAtEnd &&
        tail <= height * 0.25 &&
        top >= 0 &&
        card.size.height + tail <= height + 0.5) {
      return;
    }
    final state = _textBookBloc.state;
    if (state is! TextBookLoaded) return;
    final index = readingLayoutOf(state).itemForLine(line);
    // הפסקה נשארת במקומה (issue #6989): גוללים רק כמה שהכרטיס צריך כדי
    // להיכנס למסך, ולא מעבר לתחילת הפסקה. הגלילה נמדדת מהמקום שבו נפתחו
    // המפרשים, כך שכרטיס שהתכווץ אחרי הטעינה מחזיר את הפסקה למקומה.
    final leading = lines.positionsListener.itemPositions.value
        .where((position) => position.index == index)
        .firstOrNull
        ?.itemLeadingEdge;
    final place =
        _commentaryRevealPlace ??
        (sourceTop: leading == null ? -1.0 : leading * height, height: height);
    // גובה השלד זמני: גלילה בשבילו מקפיצה את הפסקה וחוזרת. ממתינים לשינוי
    // הגובה בסוף הטעינה, אלא אם תחילת הכרטיס מחוץ למסך או בסוף הספר.
    if (!_commentaryRevealAtEnd &&
        place.height == height &&
        place.sourceTop >= 0 &&
        top >= 0 &&
        top < height &&
        registration?.skeletons.hasSkeletons == true) {
      _commentaryRevealPlace = place;
      _commentaryCardAnchor ??= lines.itemController.listController
          ?.preserveHeader(card);
      return;
    }
    lines.itemController.listController?.stickTarget = null;
    if (scroll.position.isScrollingNotifier.value) scroll.jumpTo(scroll.offset);
    // הגלילה שכבר נוספה מאז שנפתחו המפרשים, לפי מקום הפסקה עכשיו.
    final moved = place.sourceTop < 0 || leading == null
        ? 0.0
        : place.sourceTop - leading * height;
    final overflow = math.max(0.0, bottom + moved - height);
    // כרטיס שאין לו מקום גם כשהפסקה בראש המסך עולה עד רבע המסך, כמו קודם:
    // שם יש מקום לכל גובהו (עד 75% מהמסך) גם אחרי שהמפרשים נטענו.
    final wanted = place.sourceTop >= 0 && overflow <= place.sourceTop
        ? overflow
        : math.max(overflow, top + moved - height * 0.25);
    final shift = wanted - moved;
    // שינוי גובה התצוגה נשאר במנגנון העוגן הקיים.
    if (place.height == height &&
        top - shift >= 0 &&
        bottom - shift <= height + 0.5) {
      _commentaryRevealPlace = place;
      if (shift.abs() > 0.5) {
        _commentaryCardAnchor?.cancel();
        _commentaryCardAnchor = null;
        await lines.itemController.withoutNotifying(
          () => lines.itemController.jumpToAsync(
            index: index,
            alignment: (top - shift) / height,
            targetRectResolver: (_, item) {
              final target = _commentaryCards[line]?.key.currentContext
                  ?.findRenderObject();
              if (target is! RenderBox || !target.hasSize) return null;
              return target.localToGlobal(Offset.zero, ancestor: item) &
                  target.size;
            },
          ),
        );
        if (!mounted ||
            generation != _commentaryRevealGeneration ||
            !card.attached) {
          return;
        }
      }
      if (_commentaryCardAnchor?.isActive != true) {
        _commentaryCardAnchor = lines.itemController.listController
            ?.preserveHeader(card);
      }
      return;
    }
    await lines.itemController.withoutNotifying(
      () => lines.itemController.jumpToAsync(
        index: index,
        alignment: 0.15,
        targetRectResolver: (_, item) {
          final target = _commentaryCards[line]?.key.currentContext
              ?.findRenderObject();
          if (target is! RenderBox || !target.hasSize) return null;
          final offset = target.localToGlobal(Offset.zero, ancestor: item);
          // הכרטיס (עד 75% מהמסך) יורד עד רבע המסך כדי שתחילת המקור לא תיחתך.
          final viewportHeight = scroll.position.viewportDimension;
          final shift = (offset.dy - viewportHeight * 0.15).clamp(
            0.0,
            viewportHeight * 0.1,
          );
          return offset.translate(0, -shift) & target.size;
        },
      ),
    );
    if (!mounted ||
        generation != _commentaryRevealGeneration ||
        !card.attached) {
      return;
    }
    _commentaryCardAnchor = lines.itemController.listController?.preserveHeader(
      card,
    );
  }

  /// מציב את [child] ברוחב עמודת הטקסט, כמו שורות הספר.
  Widget _inTextColumn(Widget child) => LayoutBuilder(
    builder: (context, constraints) => BlocBuilder<SettingsBloc, SettingsState>(
      builder: (context, settingsState) {
        final width = widget.isPreviewMode
            ? 0.0
            : resolveTextColumnMaxWidth(
                setting: settingsState.textMaxWidth,
                availableWidth: constraints.maxWidth,
              );
        return width > 0
            ? Center(
                child: SizedBox(width: width, child: child),
              )
            : child;
      },
    ),
  );

  static bool _shouldRebuildLineForSettings(
    SettingsState previous,
    SettingsState current,
  ) {
    if (previous.sidebarWidth == current.sidebarWidth &&
        previous.commentaryPaneWidth == current.commentaryPaneWidth) {
      return true;
    }
    // רוחב החלוניות מגיע לשורות דרך אילוצי הפריסה.
    return previous.copyWith(
          sidebarWidth: current.sidebarWidth,
          commentaryPaneWidth: current.commentaryPaneWidth,
        ) !=
        current;
  }

  /// כותרות נושא/פרשה שמוזרקות מעל השורה, ברוחב עמודת הטקסט.
  Widget _buildSectionHeadings(
    TextBookLoaded state,
    List<InlineSectionHeading> headings,
  ) {
    return BlocBuilder<SettingsBloc, SettingsState>(
      buildWhen: _shouldRebuildLineForSettings,
      builder: (context, settingsState) {
        final text = _sectionHeadingsText(state, settingsState, headings);
        return LayoutBuilder(
          builder: (context, constraints) {
            final textMaxWidth = widget.isPreviewMode
                ? 0.0
                : resolveTextColumnMaxWidth(
                    setting: settingsState.textMaxWidth,
                    availableWidth: constraints.maxWidth,
                  );
            return textMaxWidth > 0
                ? Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: textMaxWidth),
                      child: text,
                    ),
                  )
                : text;
          },
        );
      },
    );
  }

  Widget _sectionHeadingsText(
    TextBookLoaded state,
    SettingsState settingsState,
    List<InlineSectionHeading> headings,
  ) => SmartTextWidget(
    text: sectionHeadingsHtml(headings),
    settings: RenderSettings.fromProfile(
      state.bodyDisplayProfile,
      fontSize: widget.textSize,
      fontFamily: settingsState.fontFamily,
      fontWeight: settingsState.fontBold ? FontWeight.bold : null,
      lineHeight: settingsState.lineHeightForBook(state.lineHeight),
    ),
  );

  /// כרטיס המפרשים שמוצג מתחת לשורה נבחרת במצב "מפרשים מתחת לטקסט".
  /// SelectionArea משלו; disabled מנתק אותו מאזור הבחירה של הטקסט הראשי —
  /// קינון SelectionArea שובר את ההעתקה (issue #530).
  Widget _buildCommentaryCard(TextBookLoaded state, int lineIndex) {
    // LayoutBuilder mounts these children after sibling items have been built.
    // Keep their registrations until buildOuterList prunes the deselected lines.
    final registration = _commentaryCards.putIfAbsent(
      lineIndex,
      () => (
        key: GlobalKey(),
        skeletons: SkeletonLinesTracker(
          onEmpty: () => _onCommentaryCardGeometryChanged(lineIndex),
        ),
      ),
    );
    return KeyedSubtree(
      key: registration.key,
      child: PageStorage(
        bucket: _commentaryStorage,
        child: KeyedSubtree(
          key: PageStorageKey((
            BookIdentity.keyOf(state.book),
            state.book.versionTitle,
            lineIndex,
          )),
          // כרטיס שגדל אחרי שנפתח (המפרשים נטענו) נכנס למסך מתחת לפסקה, כל
          // עוד המשתמש לא גלל בעצמו.
          child: NotificationListener<SizeChangedLayoutNotification>(
            onNotification: (_) {
              _onCommentaryCardGeometryChanged(lineIndex);
              return true;
            },
            child: SizeChangedLayoutNotifier(
              // לכרטיס אזור בחירה משלו; מיקוד הקורא בשחרור העכבר היה מנקה אותו.
              child: Listener(
                onPointerDown: (_) => _pointerDownInCommentaryCard = true,
                child: SelectionContainer.disabled(
                  child: SkeletonLinesObserver(
                    tracker: registration.skeletons,
                    child: _CommentaryCard(
                      key: ValueKey('commentary_card_$lineIndex'),
                      index: lineIndex,
                      textSize: widget.textSize,
                      openBookCallback: widget.openBookCallback,
                      viewportHeight: _viewportHeight,
                      selectionSyncController: widget.selectionSyncController,
                      searchText: state.searchText,
                      scrollTargetListenable: _anchorScrollTargetNotifier,
                      onScrollTargetHandled: _onCommentaryScrollTargetHandled,
                      onOpenPersonalNote: widget.onOpenCommentaryPersonalNote,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  ReaderLineContext _readerLineContext(
    TextBookLoaded state,
    SettingsState settingsState,
    Map<int, List<PersonalNote>> noteMap,
  ) => ReaderLineContext(
    state: state,
    lines: widget.data,
    profile: state.bodyDisplayProfile,
    fontSize: widget.textSize,
    fontFamily: settingsState.fontFamily,
    fontWeight: settingsState.fontBold ? FontWeight.bold : null,
    lineHeight: settingsState.lineHeightForBook(state.lineHeight),
    sectionHeadings: _sectionHeadingsByLine,
    lineHtml: (line) => _lineHtml(
      line,
      state,
      settingsState,
      noteMap[line + 1] ?? const <PersonalNote>[],
    ),
  );

  /// השורה עם כל ההזרקות, לפני עיבוד התצוגה.
  String _lineHtml(
    int lineIndex,
    TextBookLoaded state,
    SettingsState settingsState,
    List<PersonalNote> notesForLine,
  ) {
    final rawText = widget.data[lineIndex];
    var data = _decorateReaderLine(rawText, lineIndex, state, settingsState);
    // סמן חלוקה (אות/סעיף) — תוכן גלוי, אחרי סמני העוגן.
    data = decorateSectionSource(
      html: data,
      lines: widget.data,
      lineIndex: lineIndex,
      marker: _sectionMarkersByLine[lineIndex],
      sourceBookKey: BookIdentity.keyOf(state.book),
      isLineLoaded: state.isContentLineLoaded,
      sourceAt: (line) => state.book.versionTitle == null
          ? declaredSectionSourceForLine(state.linksByLine[line + 1])
          : null,
    );
    // סימוני הערות אישיות — אחרונים.
    return buildAnnotatedLineHtml(
      rawLine: data,
      sourceLine: rawText,
      sourceLines: [rawText],
      notesForLine: notesForLine,
      lineIndex0: lineIndex,
      underlineColor: Theme.of(context).colorScheme.primary,
      replaceHolyNames: state.bodyDisplayProfile.replaceHolyNames,
    );
  }

  Widget _lineTextWidget(
    ReaderLineSpec spec,
    TextBookLoaded state,
    List<PersonalNote> notesForLine, {
    bool belowSectionHeadings = false,
  }) {
    final lineIndex = spec.lineIndex;
    final text = SmartTextWidget(
      text: spec.html,
      highlightBookId: state.book.title,
      highlightBookUid: PluginBookIdentity.uidOf(state.book),
      highlightBookDbId: state.book.id,
      highlightBookType: PluginBookIdentity.typeOf(state.book),
      highlightBookSource: PluginBookIdentity.sourceOf(state.book),
      highlightSectionIndex: lineIndex,
      highlightSourceText: spec.sourceText,
      widgetKey: ValueKey('html_${widget.tab.book.title}_$lineIndex'),
      settings: spec.settings,
      belowSectionHeadings: belowSectionHeadings,
      onOpenBook: widget.openBookCallback,
      onNoteTap: notesForLine.isEmpty ? null : (line) => _onInlineNoteTap(line),
      onAnchorTap: _handleAnchorTap,
      onAnchorHover: _handleAnchorHover,
      onAnchorHoverExit: _handleAnchorHoverExit,
      onTouchPreview: _handleTouchPreview,
    );
    if (widget.isPreviewMode) return text;
    return PluginCorrectionParagraph(
      tabId: _correctionTabId,
      sectionIndex: lineIndex,
      sourceText: spec.sourceText,
      settings: spec.settings,
      original: text,
      belowSectionHeadings: belowSectionHeadings,
      sessionActive: _hasLocalCorrections,
    );
  }

  /// פריט של כמה שורות: רצפים ממוזגים לפסקה, שורות-בלוק בנפרד, וכרטיס
  /// המפרשים מתחת לשורה [commentaryAfter].
  Widget _buildMultiLineItem(
    BuildContext context,
    List<int> itemLines,
    TextBookLoaded state,
    ReaderLineContext lineContext,
    SettingsState settingsState,
    Map<int, List<PersonalNote>> noteMap, {
    int? commentaryAfter,
  }) => buildReaderMultiLineItem(
    context,
    itemLines: itemLines,
    lineContext: lineContext,
    blockText: (spec) => _lineTextWidget(
      spec,
      state,
      noteMap[spec.lineIndex + 1] ?? const <PersonalNote>[],
    ),
    blockHeadings: (headings) =>
        _sectionHeadingsText(state, settingsState, headings),
    onTapUrl: (url) => handleReaderParagraphUrl(
      context,
      url,
      onTouchPreview: _handleTouchPreview,
      onAnchorTap: _handleAnchorTap,
      onNoteTap: _onInlineNoteTap,
      openBook: (tab) => widget.openBookCallback(tab),
    ),
    onAnchorHover: _handleAnchorHover,
    onAnchorExit: _handleAnchorHoverExit,
    splitAfter: commentaryAfter,
    belowSplit: (line) => _buildCommentaryCard(state, line),
    // שדה עריכה הוא לפסקת מקור אחת; פסקה ממוזגת אינה ניתנת לעריכה.
    linesAsBlocks: _hasLocalCorrections,
  );

  /// בדיקה אם יש מפרשים לאינדקס מסוים
  bool _hasCommentaries(TextBookLoaded state, int index) {
    return hasCommentariesForLine(
      activeCommentators: state.activeCommentators,
      content: state.content,
      linksByLine: state.linksByLine,
      index: index,
      bookNotes: state.bookNotes,
    );
  }

  @override
  Widget build(BuildContext context) {
    // הפריטים קוראים שדות של ה-State ושל ההקשר; כאן הם אולי השתנו.
    if (_preserveReaderItems != true) _readerItems.clear();
    _preserveReaderItems = null;
    // קישורים פנימיים מנווטים דרך ה-scope — גם בתצוגה המקדימה, שאינה בתוך הקורא.
    final bloc = context.select<TextBookBloc, TextBookBloc>((bloc) => bloc);
    final awaitingInitialLinks = context.select<TextBookBloc, bool>(
      (bloc) => switch (bloc.state) {
        TextBookLoaded(:final awaitingInitialLinks) => awaitingInitialLinks,
        _ => false,
      },
    );
    if (awaitingInitialLinks) {
      _wasAwaitingInitialLinks = true;
    } else if (_wasAwaitingInitialLinks) {
      _wasAwaitingInitialLinks = false;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _focusReaderAfterInitialLinks(),
      );
    }
    return InitialLinksCover(
      awaiting: awaitingInitialLinks,
      child: LineScrollScope(
        controller: widget.tab.lines,
        child: buildKeyboardListener(bloc),
      ),
    );
  }

  /// הכיסוי חוסם פוקוס: לאחר החשיפה ממקדים את הקורא רק אם הפוקוס עדיין
  /// חונה על מסך הספר העוטף, והמשתמש לא עבר לשדה, לטאב או לחלון אחר.
  void _focusReaderAfterInitialLinks() {
    if (!mounted ||
        !AppWindowKeys.isActiveWindow(context) ||
        widget.isPreviewMode ||
        _focusNode.hasFocus ||
        !_focusNode.canRequestFocus) {
      return;
    }
    final primary = FocusManager.instance.primaryFocus;
    if (primary == null ||
        primary is FocusScopeNode ||
        !_focusNode.ancestors.contains(primary)) {
      return;
    }
    _focusNode.requestFocus();
  }

  String get _correctionTabId =>
      PluginCorrectionSessionService.knownTabIdFor(widget.tab) ?? '';

  bool get _hasLocalCorrections =>
      !widget.isPreviewMode &&
      PluginCorrectionSessionService.instance.hasSessionForTab(
        _correctionTabId,
      );

  /// הבחירה חסומה כל עוד הסשן פעיל, ולכן מנקים אותה רק בפתיחה ובסיום.
  void _onLocalCorrectionChanged() {
    if (!mounted || _disposed) return;
    final active = _hasLocalCorrections;
    if (active == _localCorrectionActive) return;
    _localCorrectionActive = active;
    _setReaderState(() {});
    if (!active && _focusNode.hasFocus) _focusNode.requestFocus();
    _sourceSelection = null;
    _savedSelectedIndex.value = null;
    _currentSelectedIndex.value = null;
    _clearSelectionState();
    _selectionAreaKey.currentState?.selectableRegion.clearSelection();
    widget.onSelectedTextChanged?.call(null, null, null);
  }
}

class _CommentaryCard extends StatefulWidget {
  final int index;
  final double textSize;
  final Function(OpenedTab) openBookCallback;
  final double viewportHeight;
  final SelectionSyncController? selectionSyncController;
  final String searchText;
  final ValueListenable<_CommentaryScrollTarget?> scrollTargetListenable;
  final ValueChanged<_CommentaryScrollTarget> onScrollTargetHandled;
  final void Function(Link link, int lineNumber)? onOpenPersonalNote;

  const _CommentaryCard({
    super.key,
    required this.index,
    required this.textSize,
    required this.openBookCallback,
    required this.viewportHeight,
    this.selectionSyncController,
    this.searchText = '',
    required this.scrollTargetListenable,
    required this.onScrollTargetHandled,
    this.onOpenPersonalNote,
  });

  @override
  State<_CommentaryCard> createState() => _CommentaryCardState();
}

class _CommentaryCardState extends State<_CommentaryCard> {
  final GlobalKey<CommentaryListBaseState> _commentaryKey = GlobalKey();
  late final ValueNotifier<String> _highlightNotifier;
  final ValueNotifier<int> _totalNotifier = ValueNotifier<int>(0);
  final ValueNotifier<int> _currentIndexNotifier = ValueNotifier<int>(0);

  void _onScrollTargetChanged() {
    final target = widget.scrollTargetListenable.value;
    if (target == null ||
        !shouldHandleCommentaryScrollTarget(
          cardIndex: widget.index,
          targetLineIndex: target.lineIndex,
        )) {
      return;
    }
    final commentary = _commentaryKey.currentState;
    if (commentary == null) return;
    commentary.scrollToCommentator(
      target.title,
      linkKey: target.linkKey,
      sourceLine: target.lineIndex,
    );
    widget.onScrollTargetHandled(target);
  }

  @override
  void initState() {
    super.initState();
    _highlightNotifier = ValueNotifier<String>(widget.searchText);
    widget.scrollTargetListenable.addListener(_onScrollTargetChanged);
    // בדיקה מיידית: אולי הנוטיפייר כבר הוגדר לפני שה-card נוצר
    final initialTarget = widget.scrollTargetListenable.value;
    if (initialTarget != null &&
        shouldHandleCommentaryScrollTarget(
          cardIndex: widget.index,
          targetLineIndex: initialTarget.lineIndex,
        )) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _onScrollTargetChanged();
      });
    }
  }

  @override
  void didUpdateWidget(_CommentaryCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scrollTargetListenable != widget.scrollTargetListenable) {
      oldWidget.scrollTargetListenable.removeListener(_onScrollTargetChanged);
      widget.scrollTargetListenable.addListener(_onScrollTargetChanged);
    }
    if (oldWidget.searchText != widget.searchText) {
      _highlightNotifier.value = widget.searchText;
    }
  }

  @override
  void dispose() {
    widget.scrollTargetListenable.removeListener(_onScrollTargetChanged);
    _highlightNotifier.dispose();
    _totalNotifier.dispose();
    _currentIndexNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // התקציב כולל גם את סרגל החיפוש והמרווחים, כדי שכותרת הכרטיס תישאר גלויה.
    final maxHeight = widget.viewportHeight > 0
        ? widget.viewportHeight * 0.75
        : MediaQuery.of(context).size.height * 0.75;

    // הרוחב נקבע ע"י המקום: עמודת הטקסט (_inTextColumn או פריט רב-שורתי).
    return BlocBuilder<SettingsBloc, SettingsState>(
      builder: (context, settingsState) {
        final commentaryContainer = Container(
          margin: const EdgeInsets.only(bottom: 8.0),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            borderRadius: AppTokens.borderRadiusAll,
            border: Border.all(
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
          child: ClipRRect(
            borderRadius: AppTokens.borderRadiusAll,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: maxHeight,
                minHeight: maxHeight < 50 ? maxHeight : 50,
              ),
              child: CommentaryListBase(
                key: _commentaryKey,
                indexes: [widget.index],
                fontSize: commentatorsFontSizeOf(context, settingsState),
                openBookCallback: widget.openBookCallback,
                showSearch: false,
                selectionSyncController: widget.selectionSyncController,
                shrinkWrap: true,
                handOffEdgeDragsToParent: true,
                highlightQueryListenable: _highlightNotifier,
                externalTotalResultsNotifier: _totalNotifier,
                externalCurrentIndexNotifier: _currentIndexNotifier,
                onOpenPersonalNote: widget.onOpenPersonalNote,
                personalNotesLoader: loadStoredPersonalNotes,
              ),
            ),
          ),
        );

        final content = ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.searchText.isNotEmpty)
                _CommentarySearchNavBar(
                  totalNotifier: _totalNotifier,
                  currentIndexNotifier: _currentIndexNotifier,
                  onPrev: () =>
                      _commentaryKey.currentState?.navigateSearchPrev(),
                  onNext: () =>
                      _commentaryKey.currentState?.navigateSearchNext(),
                ),
              Flexible(child: commentaryContainer),
            ],
          ),
        );

        return content;
      },
    );
  }
}

/// סרגל ניווט מינימלי לתוצאות חיפוש במפרשים (תצוגה משולבת).
/// מופיע בין שורת הטקסט הראשי לכרטיס המפרשים כשיש תוצאות חיפוש.
class _CommentarySearchNavBar extends StatelessWidget {
  final ValueNotifier<int> totalNotifier;
  final ValueNotifier<int> currentIndexNotifier;
  final VoidCallback onPrev;
  final VoidCallback onNext;

  const _CommentarySearchNavBar({
    required this.totalNotifier,
    required this.currentIndexNotifier,
    required this.onPrev,
    required this.onNext,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: totalNotifier,
      builder: (context, total, _) {
        if (total == 0) return const SizedBox.shrink();
        return ValueListenableBuilder<int>(
          valueListenable: currentIndexNotifier,
          builder: (context, current, _) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: SearchResultNavigator(
                label: 'במפרשים',
                current: current + 1,
                total: total,
                previousTooltip: 'תוצאה קודמת במפרשים',
                nextTooltip: 'תוצאה הבאה במפרשים',
                onPrevious: current > 0 ? onPrev : null,
                onNext: current < total - 1 ? onNext : null,
              ),
            );
          },
        );
      },
    );
  }
}

class _CopySelectedTextIntent extends Intent {
  const _CopySelectedTextIntent();
}

/// פעיל רק כשקיימת בחירה — אחרת ESC מחלחל הלאה (למשל יציאה ממסך מלא
/// ב-KeyboardShortcuts הגלובלי) במקום להיבלע כאן.
class _ClearSelectionAction extends Action<ClearSelectionIntent> {
  _ClearSelectionAction(this._view);

  final _CombinedViewState _view;

  @override
  bool get isActionEnabled =>
      _view._selectionManager.isInSelectionMode ||
      _view._savedSelectedText.value != null;

  @override
  Object? invoke(ClearSelectionIntent intent) {
    _view._selectionManager.exitSelectionMode();
    _view._savedSelectedText.value = null;
    _view._savedSelectedIndex.value = null;
    _view._currentSelectedIndex.value = null;
    _view._selectionLineStart = null;
    _view._selectionLineEnd = null;
    _view._selectionStartColumn = null;
    _view.widget.onSelectedTextChanged?.call(null, null, null);
    return null;
  }
}
