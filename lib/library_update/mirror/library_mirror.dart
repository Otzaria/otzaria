import 'dart:convert';
import 'dart:io';

import 'package:otzaria/core/messages/library_messages.dart';
import 'package:path/path.dart' as p;

/// נזרק כשתיקיית המראה חסרה, פגומה או כתובה בגרסה שאינה נתמכת.
class LibraryMirrorException implements Exception {
  const LibraryMirrorException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// קובץ בכונן שמחליף נכס שמתפרסם ב-GitHub.
class LibraryMirrorFile {
  const LibraryMirrorFile({
    required this.path,
    required this.size,
    this.sha256,
  });

  /// נתיב מוחלט, שנגזר מהנתיב היחסי שבאינדקס ומתיקיית המראה הנוכחית.
  final String path;
  final int size;
  final String? sha256;
}

/// מאגר GitHub שהמראה מחזיק את רשימת ה-releases שלו.
class LibraryMirrorRepository {
  const LibraryMirrorRepository({
    required String this.releasesPath,
    this.latestTag,
  }) : releases = null;

  const LibraryMirrorRepository.of(List<Map<String, dynamic>> this.releases)
    : releasesPath = null,
      latestTag = null;

  /// קובץ JSON עם רשימת ה-releases כפי ש-GitHub מחזיר אותה, מהחדש לישן.
  final String? releasesPath;

  /// אותה רשימה, במראה שנבנתה מהקבצים עצמם ([LibraryMirror.ofReleases]).
  final List<Map<String, dynamic>>? releases;

  /// התג ש-`releases/latest` מחזיר; בלעדיו — ה-release היציב הראשון ברשימה.
  final String? latestTag;
}

/// מראה עדכונים על כונן נייד: רשימות ה-releases בצורת ה-API של GitHub ומפה
/// מכל כתובת הורדה לקובץ בכונן. הנתיבים יחסיים, כי אות הכונן משתנה.
class LibraryMirror {
  LibraryMirror._(this.rootPath, this._repositories, this._files);

  /// מראה של תיקייה בלי אינדקס: מי שמכיר את הקבצים שבה מונה אותם.
  LibraryMirror.ofReleases(
    this.rootPath, {
    required Map<String, List<Map<String, dynamic>>> releases,
    required Map<Uri, LibraryMirrorFile> files,
  }) : _repositories = {
         for (final MapEntry(:key, :value) in releases.entries)
           key.toLowerCase(): LibraryMirrorRepository.of(value),
       },
       _files = {
         for (final MapEntry(:key, :value) in files.entries) urlKey(key): value,
       };

  static const String indexFileName = 'otzaria-mirror-api.json';

  /// גרסת האינדקס שאוצריא קוראת; מתפרסמת כ-`libraryUpdateFromMirror` ב-
  /// otzaria_capabilities.json, כדי שהמעדכן לא יכתוב גרסה שאינה נקראת.
  static const int formatVersion = 1;

  final String rootPath;
  final Map<String, LibraryMirrorRepository> _repositories;
  final Map<String, LibraryMirrorFile> _files;

  /// קורא ומאמת את האינדקס שב-[rootPath]. זורק [LibraryMirrorException].
  static Future<LibraryMirror> open(String rootPath) async {
    final root = p.normalize(p.absolute(rootPath));
    final indexPath = p.join(root, indexFileName);
    final String text;
    try {
      text = await (await _readableFile(root, indexPath)).readAsString();
    } on FileSystemException {
      throw LibraryMirrorException(LibraryMessages.mirrorIndexMissing(root));
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      throw const LibraryMirrorException(LibraryMessages.mirrorIndexInvalid);
    }
    return parse(root, decoded);
  }

  /// בונה מראה מאינדקס שכבר פוענח. זורק [LibraryMirrorException].
  static LibraryMirror parse(String rootPath, Object? json) {
    if (json is! Map<String, dynamic>) throw _invalid();
    final version = json['formatVersion'];
    if (version is! int) throw _invalid();
    if (version > formatVersion) {
      throw LibraryMirrorException(
        LibraryMessages.mirrorFormatUnsupported(version),
      );
    }
    final repositoriesJson = json['repositories'];
    final filesJson = json['files'];
    if (repositoriesJson is! Map<String, dynamic> ||
        filesJson is! Map<String, dynamic>) {
      throw _invalid();
    }

    final repositories = <String, LibraryMirrorRepository>{};
    for (final MapEntry(:key, :value) in repositoriesJson.entries) {
      final parts = key.split('/');
      if (parts.length != 2 || parts.any((part) => part.isEmpty)) {
        throw _invalid();
      }
      if (value is! Map<String, dynamic>) throw _invalid();
      final latest = value['latest'];
      if (latest != null && latest is! String) throw _invalid();
      repositories[_repositoryKey(
        parts[0],
        parts[1],
      )] = LibraryMirrorRepository(
        releasesPath: _resolve(rootPath, value['releases']),
        latestTag: latest as String?,
      );
    }

    final files = <String, LibraryMirrorFile>{};
    for (final MapEntry(:key, :value) in filesJson.entries) {
      final url = Uri.tryParse(key);
      if (url == null || !url.hasScheme || url.host.isEmpty) throw _invalid();
      if (value is! Map<String, dynamic>) throw _invalid();
      final size = value['size'];
      final sha256 = value['sha256'];
      if (size is! int || size < 0) throw _invalid();
      if (sha256 != null &&
          (sha256 is! String || !_sha256Pattern.hasMatch(sha256))) {
        throw _invalid();
      }
      files[urlKey(url)] = LibraryMirrorFile(
        path: _resolve(rootPath, value['path']),
        size: size,
        sha256: (sha256 as String?)?.toLowerCase(),
      );
    }
    return LibraryMirror._(rootPath, repositories, files);
  }

  LibraryMirrorRepository? repository(String owner, String name) =>
      _repositories[_repositoryKey(owner, name)];

  LibraryMirrorFile? file(Uri url) => _files[urlKey(url)];

  /// קובצי רשימות ה-releases של כל המאגרים.
  Iterable<String> get releaseLists => _repositories.values
      .map((repository) => repository.releasesPath)
      .nonNulls;

  /// כל הקבצים שהאינדקס מונה, בלי האינדקס עצמו.
  Set<String> get paths => {
    ...releaseLists,
    for (final file in _files.values) file.path,
  };

  /// פותח לקריאה רק קובץ רגיל מתוך המראה, בלי לעבור דרך קישורים.
  Future<File> readableFile(String path) async {
    try {
      return await _readableFile(rootPath, path);
    } on FileSystemException {
      throw LibraryMirrorException(
        LibraryMessages.mirrorFileUnavailable(p.basename(path)),
      );
    }
  }

  static Future<File> _readableFile(String root, String path) async {
    if (!p.isWithin(root, path)) {
      throw FileSystemException('File is outside the mirror', path);
    }
    final segments = p.split(p.relative(path, from: root));
    var current = root;
    for (var i = 0; i < segments.length; i++) {
      current = p.join(current, segments[i]);
      final expected = i == segments.length - 1
          ? FileSystemEntityType.file
          : FileSystemEntityType.directory;
      if (await FileSystemEntity.type(current, followLinks: false) !=
          expected) {
        throw FileSystemException('Mirror file is unavailable', path);
      }
    }
    return File(path);
  }

  /// מפתח השוואה לכתובת: בלי query ו-fragment, ומקודד באופן אחיד.
  static String urlKey(Uri url) => Uri(
    scheme: url.scheme.toLowerCase(),
    host: url.host.toLowerCase(),
    pathSegments: url.pathSegments,
  ).toString();

  // שמות מאגרים ב-GitHub אינם רגישים לאותיות גדולות/קטנות.
  static String _repositoryKey(String owner, String name) =>
      '${owner.toLowerCase()}/${name.toLowerCase()}';

  static final _sha256Pattern = RegExp(r'^[0-9a-fA-F]{64}$');

  static LibraryMirrorException _invalid() =>
      const LibraryMirrorException(LibraryMessages.mirrorIndexInvalid);

  /// נתיב יחסי בסגנון `a/b/c` שחייב להישאר בתוך [rootPath].
  static String _resolve(String rootPath, Object? relative) {
    if (relative is! String || relative.isEmpty) throw _invalid();
    final segments = relative.split('/');
    final escapes =
        p.posix.isAbsolute(relative) ||
        relative.contains(r'\') ||
        relative.contains(':') ||
        segments.any(
          (s) =>
              s.isEmpty ||
              s == '.' ||
              s == '..' ||
              (Platform.isWindows && (s.endsWith('.') || s.endsWith(' '))),
        );
    if (escapes) throw _invalid();
    return p.joinAll([rootPath, ...segments]);
  }
}
