import 'package:flutter/foundation.dart';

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

  /// ערך פגום מחזיר null, כדי שהלשונית תחזור להגדרות המשותפות ולא תיפול.
  static PageShapeTabLayout? tryFromJson(Object? json) {
    if (json is! Map) return null;
    final commentators = json['commentators'];
    final visibility = json['visibility'];
    if (commentators is! Map || visibility is! Map) return null;
    return PageShapeTabLayout(
      commentators: {
        for (final column in columns)
          column: commentators[column] is String
              ? commentators[column] as String
              : null,
      },
      visibility: {
        for (final column in columns)
          column: visibility[column] is bool
              ? visibility[column] as bool
              : true,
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

  PageShapeTabLayout? get override => _override;

  /// הפריסה האחרונה שהוצגה במסך; אינה נשמרת לדיסק.
  PageShapeTabLayout? get shown => _shown;

  bool get isSet => _override != null;

  void setOverride(PageShapeTabLayout? layout) {
    if (_override == layout) return;
    _override = layout;
    notifyListeners();
  }

  void noteShown(PageShapeTabLayout? layout) => _shown = layout;

  /// לשונית משוכפלת מתחילה בעותק של מה שהוצג, כדי ששינוי בה לא יזיז את המקור.
  void detachFromShared() {
    if (_override == null && _shown != null) setOverride(_shown);
  }
}
