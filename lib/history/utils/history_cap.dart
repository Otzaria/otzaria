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

/// חיפוש וקריאה משותפת חולקים מכסה. מזהים ושמות היסטוריים נספרים בנפרד.
(String?, String?) historyCapGroup({
  required bool isSearch,
  required String? workspaceId,
  required String? workspaceName,
}) {
  if (isSearch) return (null, null);
  if (workspaceId?.isNotEmpty == true) return (workspaceId, null);
  return (null, workspaceName?.isNotEmpty == true ? workspaceName : null);
}
