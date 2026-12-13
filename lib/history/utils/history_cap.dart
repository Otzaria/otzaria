/// חותך כל קבוצה ל-[max] הפריטים הראשונים שלה ושומר את הסדר המקורי.
/// היסטוריית שולחן אחד לא מוחקת את זו של שולחן אחר.
List<T> capPerGroup<T>(List<T> items, int max, Object Function(T) groupOf) {
  final counts = <Object, int>{};
  return [
    for (final item in items)
      if ((counts.update(groupOf(item), (n) => n + 1, ifAbsent: () => 1)) <=
          max)
        item,
  ];
}

/// קבוצת התקרה של רשומה: חיפוש וקריאה משותפת חולקים קבוצה ('' ), וקריאה של
/// שולחן נספרת בקבוצת השולחן. בלי שולחנות ההתנהגות זהה לתקרה אחת כוללת.
String historyCapGroup({
  required bool isSearch,
  required String? workspaceId,
}) => isSearch ? '' : (workspaceId ?? '');
