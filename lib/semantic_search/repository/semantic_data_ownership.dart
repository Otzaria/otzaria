import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/semantic_paths.dart';

/// קובץ סימון בתיקייה שהאפליקציה יצרה לחיפוש הסמנטי.
const String kSemanticOwnerMarker = '.otzaria-semantic';

/// יוצר את [dir] (אם חסרה) ומסמן אותה כשייכת לחיפוש הסמנטי.
Future<void> markSemanticDirectory(String dir) async {
  await Directory(dir).create(recursive: true);
  final marker = File(p.join(dir, kSemanticOwnerMarker));
  if (!await marker.exists()) await marker.writeAsString('');
}

const List<String> _ownershipSigns = [
  kSemanticOwnerMarker,
  'CURRENT',
  'PREVIOUS',
];

/// האם [dir] שייכת לחיפוש הסמנטי: נושאת את הסימון, או שהמנוע מזהה אותה
/// כסט וקטורים (`CURRENT`/`PREVIOUS`). תיקייה זרה באותו שם אינה נמחקת.
Future<bool> isSemanticOwnedDirectory(
  String dir, {
  bool allowVectorMarkers = true,
}) async {
  if (!await Directory(dir).exists()) return false;
  if (!allowVectorMarkers) {
    return await FileSystemEntity.type(
          p.join(dir, kSemanticOwnerMarker),
          followLinks: false,
        ) ==
        FileSystemEntityType.file;
  }
  for (final name in _ownershipSigns) {
    if (await File(p.join(dir, name)).exists()) return true;
  }
  return false;
}

/// רשומות הקטלוג שמעבירים לצד המסד כדי לפתוח את הסט במיקום החדש.
Future<Set<String>> semanticCatalogStorageEntries(
  String databaseDirectory,
) async {
  final entries = <String>{};
  await for (final entry in Directory(
    databaseDirectory,
  ).list(followLinks: false)) {
    final name = p.basename(entry.path);
    if (entry is File && name == kSemanticCatalogCacheFileName ||
        entry is Directory &&
            name.startsWith(kSemanticCatalogFolderPrefix) &&
            await isSemanticOwnedDirectory(
              entry.path,
              allowVectorMarkers: false,
            )) {
      entries.add(name);
    }
  }
  return entries;
}

/// מוחק את [dir] רק כשהיא שלנו. מחזיר האם נמחקה.
Future<bool> deleteSemanticOwnedDirectory(
  String dir, {
  bool allowVectorMarkers = true,
  bool Function()? isCancelled,
}) async {
  if (!await isSemanticOwnedDirectory(
    dir,
    allowVectorMarkers: allowVectorMarkers,
  )) {
    return false;
  }
  // followLinks של list מגן רק על הילדים, לא על קישור השורש.
  final isLink = await FileSystemEntity.isLink(dir);
  if (isCancelled?.call() ?? false) return false;
  if (isLink) {
    await Link(dir).delete();
    return true;
  }
  // סימני הבעלות נמחקים אחרונים: קובץ נעול לא ישאיר תיקייה שכבר לא מזוהה כשלנו.
  await for (final entry in Directory(dir).list(followLinks: false)) {
    if (_ownershipSigns.contains(p.basename(entry.path))) continue;
    await entry.delete(recursive: true);
  }
  await Directory(dir).delete(recursive: true);
  return true;
}
