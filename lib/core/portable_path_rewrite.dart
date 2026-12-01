import 'package:path/path.dart' as p;

/// משכתב נתיב מוחלט לפי שורש מוכר, החל בשורש הארוך ביותר.
/// [roots] כוללים גם את [newRoot] כדי שמעבר לתת-תיקייה יהיה אידמפוטנטי.
String rewritePortablePath(
  String value,
  List<String> roots,
  String newRoot, {
  p.Context? context,
}) {
  final paths = context ?? p.context;
  if (!paths.isAbsolute(value) || paths.isRootRelative(value)) return value;
  for (final root in roots) {
    final atRoot = paths.equals(root, value);
    if (!atRoot && !paths.isWithin(root, value)) continue;
    if (paths.equals(root, newRoot)) return value;
    return atRoot
        ? newRoot
        : paths.join(newRoot, paths.relative(value, from: root));
  }
  return value;
}
