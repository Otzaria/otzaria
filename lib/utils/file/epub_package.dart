import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:html/dom.dart' as dom;
import 'package:xml/xml.dart' as xml;

import 'package:otzaria/utils/file/document_format.dart';
import 'package:otzaria/utils/file/zip_limits.dart';
import 'package:otzaria/utils/file/text_encoding.dart'
    show decodeTextBytesSmart;

/// גישה לקבצי הארכיון לפי נתיב, עם fallback חסר-רגישות-לרישיות — קבצי EPUB
/// מהשטח לא תמיד עקביים ברישיות בין ה-OPF לשמות הקבצים בפועל.
class EpubArchiveFiles {
  final Map<String, ArchiveFile> _byPath = {};
  final Map<String, ArchiveFile> _byLowerPath = {};

  EpubArchiveFiles(Archive archive) {
    for (final file in archive) {
      if (!file.isFile) continue;
      final normalized = normalizeEpubPath(file.name);
      _byPath[normalized] = file;
      _byLowerPath[normalized.toLowerCase()] = file;
    }
  }

  List<int>? read(String path) {
    final file = _find(path);
    return file == null
        ? null
        : readArchiveEntry(file, format: DocumentFormat.epub);
  }

  int? size(String path) => _find(path)?.size;

  ArchiveFile? _find(String path) =>
      _byPath[path] ?? _byLowerPath[path.toLowerCase()];

  Iterable<String> get paths => _byPath.keys;
}

/// פענוח בייטים לטקסט עם זיהוי BOM/UTF-16 — EPUB רשאי להישמר גם ב-UTF-16.
String decodeEpubBytes(List<int> bytes) => decodeTextBytesSmart(
  bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
);

/// מנרמל נתיב בתוך הארכיון: מפריד `/`, פתרון `.`/`..`, והסרת `/` מוביל.
String normalizeEpubPath(String path) {
  final parts = path.replaceAll('\\', '/').split('/');
  final resolved = <String>[];
  for (final part in parts) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..') {
      if (resolved.isNotEmpty) resolved.removeLast();
      continue;
    }
    resolved.add(part);
  }
  return resolved.join('/');
}

String epubDirOf(String path) {
  final i = path.lastIndexOf('/');
  return i < 0 ? '' : path.substring(0, i);
}

/// href עם scheme (http:, mailto:, data:…) — יעד חיצוני לארכיון.
final _schemeRegExp = RegExp('^[a-zA-Z][a-zA-Z0-9+.-]*:');

/// פותר href יחסי (כולל percent-encoding) לנתיב מנורמל בארכיון, בלי fragment.
/// קישור חיצוני (עם scheme) מחזיר '' — אינו קובץ בארכיון.
String resolveEpubHref(String baseDir, String href) {
  var h = href;
  final hash = h.indexOf('#');
  if (hash >= 0) h = h.substring(0, hash);
  final query = h.indexOf('?');
  if (query >= 0) h = h.substring(0, query);
  if (_schemeRegExp.hasMatch(h)) return '';
  try {
    h = Uri.decodeFull(h);
  } catch (_) {}
  if (h.isEmpty) return '';
  // נתיב שורש-מוחלט ('/x') נפתר משורש הארכיון, לא מתיקיית הפרק.
  if (h.startsWith('/')) return normalizeEpubPath(h);
  return normalizeEpubPath(baseDir.isEmpty ? h : '$baseDir/$h');
}

/// איטרציה על אלמנטים לפי שם מקומי, בלי תלות ב-namespace prefix —
/// container.xml וה-OPF מגיעים עם default namespaces משתנים בין קבצים.
Iterable<xml.XmlElement> epubElementsByLocal(xml.XmlNode root, String local) =>
    root.descendantElements.where((e) => e.name.local == local);

/// מאתר את נתיב קובץ ה-OPF דרך `META-INF/container.xml`, עם fallback לחיפוש
/// ישיר של קובץ `.opf` בארכיון (קבצים שאינם תקניים לגמרי).
String? findEpubOpfPath(EpubArchiveFiles files) {
  final containerBytes = files.read('META-INF/container.xml');
  if (containerBytes != null) {
    try {
      final doc = xml.XmlDocument.parse(decodeEpubBytes(containerBytes));
      for (final rootfile in epubElementsByLocal(doc, 'rootfile')) {
        final fullPath = rootfile.getAttribute('full-path');
        if (fullPath != null && fullPath.isNotEmpty) {
          return normalizeEpubPath(fullPath);
        }
      }
    } catch (_) {}
  }
  for (final path in files.paths) {
    if (path.toLowerCase().endsWith('.opf')) return path;
  }
  return null;
}

class EpubManifestItem {
  final String path;
  final String mediaType;
  final String properties;
  const EpubManifestItem(this.path, this.mediaType, this.properties);
}

/// `id` → פריט manifest עם נתיב פתור (יחסית לתיקיית ה-OPF).
Map<String, EpubManifestItem> parseEpubManifest(
  xml.XmlDocument opf,
  String opfDir,
) {
  final items = <String, EpubManifestItem>{};
  for (final item in epubElementsByLocal(opf, 'item')) {
    final id = item.getAttribute('id');
    final href = item.getAttribute('href');
    if (id == null || href == null) continue;
    items[id] = EpubManifestItem(
      resolveEpubHref(opfDir, href),
      item.getAttribute('media-type') ?? '',
      item.getAttribute('properties') ?? '',
    );
  }
  return items;
}

/// נתיבי פרקי התוכן לפי סדר ה-spine. פריטי `linear="no"` ומסמך הניווט
/// (`properties="nav"`) מדולגים — הם עמודי עזר, לא תוכן הספר.
List<String> parseEpubSpine(
  xml.XmlDocument opf,
  Map<String, EpubManifestItem> manifest,
) {
  final result = <String>[];
  final seen = <String>{};
  for (final itemref in epubElementsByLocal(opf, 'itemref')) {
    if (itemref.getAttribute('linear') == 'no') continue;
    final idref = itemref.getAttribute('idref');
    final item = idref != null ? manifest[idref] : null;
    if (item == null) continue;
    if (item.properties.split(' ').contains('nav')) continue;
    // spine פגום שמפנה לאותו קובץ פעמיים — בלי הסינון התוכן היה מוכפל.
    if (!seen.add(item.path)) continue;
    result.add(item.path);
  }
  return result;
}

/// ערך מאפיין גם כשהמפתח אינו String רגיל (package:html שומר מאפייני
/// namespace כמו `epub:type` תחת מפתח מסוג AttributeName).
String? epubAttr(dom.Element e, String name) {
  final direct = e.attributes[name];
  if (direct != null) return direct;
  for (final entry in e.attributes.entries) {
    if (entry.key.toString() == name) return entry.value;
  }
  return null;
}

bool hasEpubType(dom.Element e, Set<String> types) {
  final t = epubAttr(e, 'epub:type');
  if (t == null) return false;
  return t.split(' ').any(types.contains);
}
