part of 'library_setup_dialog.dart';

/// תוצאת סריקת תיקיית מקור. [source] null — התוכנה אינה מורשית לקרוא אותה.
@visibleForTesting
class LibraryFolderScan {
  final LibrarySourceScan? source;
  const LibraryFolderScan(this.source);

  bool get readable => source != null;
  Set<LibraryComponent> get found => source?.components ?? const {};
}

/// בדיקת קריאה בפועל של קובץ שנמצא. ב-Android Scoped Storage `exists()` מחזיר
/// true גם לקובץ שאין לאפליקציה הרשאה לפתוח (issue #1219).
@visibleForTesting
Future<void> Function(File file)? debugLibraryFolderReadProbe;

Future<void> _probeRead(File file) async {
  final handle = await file.open();
  await handle.close();
}

/// סורק תיקיית מקור: חבילת מסייע ההורדה, או קובצי הספרייה עצמם (ראה
/// [scanLibrarySource]).
@visibleForTesting
Future<LibraryFolderScan> scanLibraryFolder(PackageFolder folder) async {
  final LibrarySourceScan source;
  try {
    source = await scanLibrarySource(folder);
  } on FileSystemException {
    return const LibraryFolderScan(null);
  }
  final probe = _firstLocalFile(source);
  if (probe != null) {
    try {
      await (debugLibraryFolderReadProbe ?? _probeRead)(File(probe));
    } on PathAccessException {
      return const LibraryFolderScan(null);
    }
  }
  return LibraryFolderScan(source);
}

/// קובץ ראשון לבדיקת קריאה — רק בתיקייה רגילה; SAF כבר העניק גישה.
String? _firstLocalFile(LibrarySourceScan source) {
  final packages = source.packages.packages;
  if (packages != null) {
    return source.folder.localPath(packages.library.parts.first.entry);
  }
  for (final asset in source.raw.assets.values) {
    final path = asset.parts.isEmpty
        ? null
        : asset.folder.localPath(asset.parts.first.entry);
    if (path != null) return path;
  }
  return null;
}
