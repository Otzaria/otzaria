import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/bookmarks/models/semantic_search_history.dart';
import 'package:otzaria/tabs/models/semantic_search_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/workspaces/workspace_scope.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/tabs/models/tab.dart';

abstract class HistoryEvent {}

class LoadHistory extends HistoryEvent {}

class SetCurrentWorkspaceName extends HistoryEvent {
  final String? workspaceName;
  final String? workspaceId;
  SetCurrentWorkspaceName(this.workspaceName, {this.workspaceId});
}

class AddHistory extends HistoryEvent {
  final OpenedTab tab;
  final SemanticSearchHistory? semanticSearch;

  /// scope מפורש לחיפוש, במקום קריאה מ-state של ה-SearchBloc.
  /// נדרש כי SetFacetsWithoutSearch מעבד את ה-state אסינכרונית, אחרי
  /// שהיסטוריית החיפוש כבר נלכדה — ואז ה-scope היה נאבד.
  final List<String>? scopeFacets;
  final List<String>? filterFacets;

  /// טווח קרבה מפורש, מאותה סיבה: UpdateProximityScopeWithoutSearch מעבד
  /// את ה-state אסינכרונית, ובלי override ההיסטוריה עלולה לצלם טווח ישן.
  final SearchScope? proximityScope;

  AddHistory(
    OpenedTab tab, {
    this.scopeFacets,
    this.filterFacets,
    this.proximityScope,
  }) : tab = tab,
       semanticSearch = tab is SemanticSearchTab
           ? SemanticSearchHistory(
               options: tab.options,
               lockedBookFacet: tab.lockedBookFacet,
             )
           : null;
}

/// הוספת כמה כרטיסיות להיסטוריה בשמירה אחת (סגירה קבוצתית). אירועי
/// AddHistory נפרדים מעובדים במקביל ועלולים לדרוס זה את שמירתו של זה.
class AddHistoryForTabs extends HistoryEvent {
  final List<OpenedTab> tabs;

  AddHistoryForTabs(this.tabs);
}

class CaptureStateForHistory extends HistoryEvent {
  final OpenedTab tab;
  CaptureStateForHistory(this.tab);
}

class FlushHistory extends HistoryEvent {}

class BulkAddHistory extends HistoryEvent {
  final List<Bookmark> snapshots;
  BulkAddHistory(this.snapshots);
}

class RemoveHistory extends HistoryEvent {
  final int index;

  /// הרשומה שנבחרה לפני שרענון אסינכרוני עשוי לשנות את האינדקס שלה.
  final Bookmark? bookmark;

  RemoveHistory(this.index, {this.bookmark});
}

class ClearHistory extends HistoryEvent {
  /// היקף המחיקה ברגע פתיחת האישור, כולל שיוך של רשומות ישנות לפי שם.
  final WorkspaceScope scope;

  ClearHistory({this.scope = WorkspaceScope.all});
}
