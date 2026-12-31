import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/utils/open_personal_notes_target.dart';
import 'package:otzaria/personal_notes/utils/personal_notes_book_key.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/models/commentary_scroll_request.dart';
import 'package:otzaria/text_book/view/selection/selection_sync_controller.dart';
import 'package:otzaria/text_book/view/tabbed_commentary_panel.dart';
import 'package:otzaria/theme/app_motion.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;

/// הספר והשורה שלשונית ההערות מציגה במקום הערות הספר הפתוח.
typedef CommentaryNotesTarget = ({
  String bookId,
  int? categoryId,
  int lineNumber,
});

/// המצב של חלונית המפרשים, הקישורים וההערות בקורא טקסט, בכל תצוגה שלו.
///
/// המסך יוצר אותו, מחבר אותו לכרטיסייה ב-[attach], ומציג אותו
/// ב-`ReaderCommentaryPane`.
class CommentaryPaneController extends ChangeNotifier {
  CommentaryPaneController({this.onReaderWidthChange, this.onClosed});

  /// נקרא לפני פתיחה וסגירה ואחרי גרירת הרוחב, כדי לעגן את מקום הקריאה.
  final VoidCallback? onReaderWidthChange;
  final VoidCallback? onClosed;

  /// האם פתיחה וסגירה נשמרות בכרטיסייה ומשוחזרות איתה.
  bool rememberOpenState = false;

  final selectionSync = SelectionSyncController();
  final openFilterRequest = ValueNotifier<int>(0);
  final closeFilterRequest = ValueNotifier<int>(0);

  /// יעד הגלילה ברשימת המפרשים, מלחיצה על עוגן או על מפרש בטקסט הראשי.
  final scrollTarget = ValueNotifier<CommentaryScrollRequest?>(null);

  TextBookTab? _tab;
  int _views = 0, _scrollRequestId = 0;
  int _tabIndex = kCommentaryTabIndex;
  bool _isOpen = false, _autoOpenSettled = false, _disposed = false;
  CommentaryNotesTarget? _notesTarget;
  Timer? _filterTimer;

  TextBookTab? get tab => _tab;
  bool get isOpen => _isOpen;
  int get tabIndex => _tabIndex;
  CommentaryNotesTarget? get notesTarget => _notesTarget;

  /// פתיחה או סגירה מונעות פתיחה אוטומטית מאוחרת באותה טעינה.
  bool get autoOpenSettled => _autoOpenSettled;

  bool isShowing(int tabIndex) => _isOpen && _tabIndex == tabIndex;

  /// מחבר את החלונית לכרטיסייה, ומשחזר ממנה חלונית שנשארה פתוחה.
  void attach(TextBookTab? tab) {
    if (identical(tab, _tab)) return;
    _detach();
    _tab = tab;
    _autoOpenSettled = false;
    if (tab == null) return;
    tab.commentaryPane = this;
    tab.toggleCommentatorsPaneNotifier.addListener(_onToggleRequest);
    tab.openNotesTabNotifier.addListener(_onNotesRequest);
    tab.commentaryPaneRequest.addListener(_onCommentaryRequest);
    if (rememberOpenState) {
      _isOpen = tab.commentaryPaneOpen == true;
      if (_isOpen) _tabIndex = kCommentaryTabIndex;
      notifyListeners();
    }
    // הבקשות יכולות להקדים את בניית המסך.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_disposed) return;
      _onNotesRequest();
      _onCommentaryRequest();
    });
  }

  void _detach() {
    final tab = _tab;
    if (tab == null) return;
    tab.toggleCommentatorsPaneNotifier.removeListener(_onToggleRequest);
    tab.openNotesTabNotifier.removeListener(_onNotesRequest);
    tab.commentaryPaneRequest.removeListener(_onCommentaryRequest);
    if (identical(tab.commentaryPane, this)) tab.commentaryPane = null;
    _tab = null;
  }

  void addView() => _views++;
  void removeView() => _views--;

  /// פותח את החלונית על [tabIndex], או על הלשונית האחרונה שהוצגה בה.
  /// פתיחת ההערות מציגה את הערות הספר הפתוח.
  void open([int? tabIndex]) {
    final index = (tabIndex ?? _tabIndex).clamp(0, kSidebarTabCount - 1);
    _show(index, tabIndex == kNotesTabIndex ? null : _notesTarget);
  }

  void _show(int tabIndex, CommentaryNotesTarget? notesTarget) {
    if (!_isOpen) onReaderWidthChange?.call();
    _isOpen = true;
    _autoOpenSettled = true;
    _tabIndex = tabIndex;
    _notesTarget = notesTarget;
    _remember();
    notifyListeners();
  }

  /// מסתיר את החלונית בלי לשמור זאת כבחירה של המשתמש.
  void hide() {
    _isOpen = false;
    notifyListeners();
  }

  void close() {
    if (_isOpen) onReaderWidthChange?.call();
    _isOpen = false;
    _autoOpenSettled = true;
    _remember();
    notifyListeners();
    onClosed?.call();
  }

  void toggle() => _isOpen ? close() : open();

  void selectTab(int index) {
    if (_tabIndex == index) return;
    _tabIndex = index;
    notifyListeners();
  }

  void _remember() {
    if (rememberOpenState) _tab?.commentaryPaneOpen = _isOpen;
  }

  /// פותח את המפרשים, ומקפל מסך בחירה שנשאר פרוש מפעם קודמת.
  void showCommentary() => _showCommentaryWithFilter(closeFilterRequest);

  /// פותח את המפרשים עם מסך בחירת המפרשים פרוש.
  void showCommentatorsFilter() => _showCommentaryWithFilter(openFilterRequest);

  void _showCommentaryWithFilter(ValueNotifier<int> request) {
    final alreadyShown = isShowing(kCommentaryTabIndex);
    open(kCommentaryTabIndex);
    _filterTimer?.cancel();
    if (alreadyShown) {
      request.value++;
      return;
    }
    // הרשימה מורכבת בזמן מעבר הלשוניות; בקשה שקודמת למאזין שלה נבלעת.
    _filterTimer = Timer(AppMotion.tabSwitch, () => request.value++);
  }

  void scrollToCommentary(String title, {String? linkKey, int? sourceLine}) {
    // מזהה עולה: גם לחיצה חוזרת על אותו עוגן היא בקשה חדשה.
    scrollTarget.value = CommentaryScrollRequest(
      title: title,
      linkKey: linkKey,
      sourceLine: sourceLine,
      requestId: ++_scrollRequestId,
    );
  }

  void showBookNotes() => open(kNotesTabIndex);

  /// פותח את לשונית ההערות על [target], למשל הערות של מפרש.
  void showNotesOf(PersonalNotesBloc notes, CommentaryNotesTarget target) {
    openPersonalNotesTarget(
      notes,
      bookId: target.bookId,
      categoryId: target.categoryId,
      lineNumber: target.lineNumber,
    );
    _show(kNotesTabIndex, target);
  }

  void showNotesOfLink(PersonalNotesBloc notes, Link link, int lineNumber) =>
      showNotesOf(notes, (
        bookId: personalNotesBookKeyFor(
          utils.getTitleFromPath(link.path2),
          link.targetSource,
        ),
        categoryId: link.targetCategoryId,
        lineNumber: lineNumber,
      ));

  /// לחיצה בטקסט הראשי מחזירה את לשונית ההערות אל הספר הפתוח.
  void focusBookNotes() {
    if (_notesTarget == null || !isShowing(kNotesTabIndex)) return;
    _notesTarget = null;
    notifyListeners();
  }

  void _onToggleRequest() {
    // בלי חלונית על המסך (טעינה, הודעת שגיאה) הקיצור אינו משנה מצב סמוי.
    if (_views > 0) toggle();
  }

  void _onNotesRequest() {
    final tab = _tab;
    if (tab == null || !tab.takeNotesTabRequest()) return;
    showBookNotes();
  }

  void _onCommentaryRequest() {
    final request = _tab?.commentaryPaneRequest;
    if (request == null || !request.value) return;
    request.value = false;
    showCommentary();
  }

  @override
  void dispose() {
    _disposed = true;
    _detach();
    _filterTimer?.cancel();
    selectionSync.dispose();
    openFilterRequest.dispose();
    closeFilterRequest.dispose();
    scrollTarget.dispose();
    super.dispose();
  }
}
