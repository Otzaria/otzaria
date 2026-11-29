import 'package:path/path.dart' as p;

/// בוחר את השורש הארוך ביותר שמתאים לנתיב, כולל השורש הנוכחי.
///
/// [roots] מסודרים מהארוך לקצר וכוללים את [newRoot], כדי שמעבר לתיקייה
/// פנימית לא ישכתב שוב נתיב שכבר הועבר אליה.
String rewritePortablePath(
  String value,
  List<String> roots,
  String newRoot,
) {
  // מקור של מסד מצורף נשמר כ-"folder:<נתיב>".
  final start = value.startsWith('folder:') ? 'folder:'.length : 0;
  for (final root in roots) {
    final end = start + root.length;
    if (value.length < end ||
        !p.equals(value.substring(start, end), root) ||
        (value.length > end && value[end] != r'\' && value[end] != '/')) {
      continue;
    }
    if (p.equals(root, newRoot)) return value;
    return value.substring(0, start) + newRoot + value.substring(end);
  }
  return value;
}
