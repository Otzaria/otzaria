import 'package:flutter/foundation.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_commentary_selection.dart';

/// מפרשי צורת הדף ונראות הטורים של לשונית אחת.
@immutable
class PageShapeTabLayout {
  static const List<String> columns = [
    'left',
    'right',
    'bottom',
    'bottomRight',
  ];

  final Map<String, String?> commentators;
  final Map<String, bool> visibility;

  PageShapeTabLayout({
    required Map<String, String?> commentators,
    required Map<String, bool> visibility,
  }) : commentators = Map.unmodifiable({
         for (final column in columns) column: commentators[column],
       }),
       visibility = Map.unmodifiable({
         for (final column in columns) column: visibility[column] ?? true,
       });

  Map<String, Object> toJson() => {
    'commentators': Map.of(commentators),
    'visibility': Map.of(visibility),
  };

  /// פריסה פגומה חוזרת להגדרות המשותפות, וטורים תקינים נשמרים כשאפשר.
  static PageShapeTabLayout? tryFromJson(Object? json) {
    if (json is! Map) return null;
    final commentators = json['commentators'];
    final visibility = json['visibility'];
    if (commentators is! Map || visibility is! Map) return null;
    final restored = <String, String?>{};
    for (final column in columns) {
      final selection = commentators[column];
      if (selection is String &&
          isValidPageShapeCommentatorSelection(selection)) {
        restored[column] = selection;
      } else if (selection == null && commentators.containsKey(column)) {
        restored[column] = null;
      }
    }
    if (restored.isEmpty) return null;
    return PageShapeTabLayout(
      commentators: restored,
      visibility: {
        for (final column in columns)
          if (visibility[column] is bool) column: visibility[column] as bool,
      },
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PageShapeTabLayout &&
      mapEquals(other.commentators, commentators) &&
      mapEquals(other.visibility, visibility);

  @override
  int get hashCode => Object.hash(
    Object.hashAll(columns.map((c) => commentators[c])),
    Object.hashAll(columns.map((c) => visibility[c])),
  );
}

/// בחירת צורת הדף של לשונית; null יורש את ההגדרות המשותפות.
///
/// הערכים מועתקים דרך צילום הלשונית, והמופע עצמו אינו משותף לשכפול.
class TabPageShapeLayout extends ChangeNotifier {
  PageShapeTabLayout? _override;
  PageShapeTabLayout? _shown;
  int _revision = 0;

  PageShapeTabLayout? get localLayout => _override;

  /// הפריסה האחרונה שהוצגה במסך; אינה נשמרת לדיסק.
  PageShapeTabLayout? get shown => _shown;

  bool get isSet => _override != null;

  void setOverride(PageShapeTabLayout? layout) {
    _revision++;
    if (_override == layout) return;
    _override = layout;
    notifyListeners();
  }

  void noteShown(PageShapeTabLayout? layout) => _shown = layout;

  /// מחזיר להגדרות המשותפות אחרי שנשמרו, אם הלשונית טרם שינתה בחירה שוב.
  Future<void> inheritAfter(Future<void> saved) async {
    final revision = ++_revision;
    await saved;
    if (revision == _revision) setOverride(null);
  }

  /// לשונית משוכפלת מתחילה בעותק של מה שהוצג, כדי ששינוי בה לא יזיז את המקור.
  void detachFromShared() {
    if (_override == null && _shown != null) setOverride(_shown);
  }

  @override
  void dispose() {
    _revision++;
    super.dispose();
  }
}
