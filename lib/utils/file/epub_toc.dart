import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:xml/xml.dart' as xml;

import 'package:otzaria/utils/file/epub_package.dart';
import 'package:otzaria/utils/file/html_to_otzaria.dart'
    show collapseHtmlWhitespace, stripSelfClosingRawTextTags;

/// רשומת תוכן-עניינים מ-NCX/nav: יעד (נתיב+עוגן), כותרת ועומק קינון.
class EpubTocRef {
  final String pathLower;
  final String? fragment;
  final String title;
  final int depth;
  const EpubTocRef(this.pathLower, this.fragment, this.title, this.depth);
}

xml.XmlElement? _childByLocal(xml.XmlElement parent, String local) {
  for (final c in parent.childElements) {
    if (c.name.local == local) return c;
  }
  return null;
}

/// קורא את רשומות ה-TOC של הספר: קודם מסמך הניווט של EPUB3 (`nav`), ואם
/// אין — `toc.ncx` של EPUB2. משמש לסינתוז כותרות בספרים שפרקיהם בלי
/// תגיות `<h1>`–`<h6>` (שמהן נבנה תוכן העניינים של אוצריא).
List<EpubTocRef> parseEpubTocEntries(
  EpubArchiveFiles files,
  Map<String, EpubManifestItem> manifest,
) {
  final entries = <EpubTocRef>[];

  void addEntry(String baseDir, String href, String title, int depth) {
    if (title.isEmpty || href.isEmpty) return;
    final hash = href.indexOf('#');
    var fragment = hash >= 0 ? href.substring(hash + 1) : null;
    if (fragment != null) {
      try {
        fragment = Uri.decodeComponent(fragment);
      } catch (_) {}
    }
    final path = resolveEpubHref(baseDir, href);
    if (path.isEmpty) return;
    entries.add(EpubTocRef(path.toLowerCase(), fragment, title, depth));
  }

  // EPUB3: מסמך ניווט (properties="nav") — עץ <ol>/<li>/<a>.
  for (final item in manifest.values) {
    if (!item.properties.split(' ').contains('nav')) continue;
    final bytes = files.read(item.path);
    if (bytes == null) break;
    final dom.Document doc;
    try {
      doc = html_parser.parse(
        stripSelfClosingRawTextTags(decodeEpubBytes(bytes)),
      );
    } catch (_) {
      break;
    }
    final navBase = epubDirOf(item.path);
    dom.Element? toc;
    for (final nav in doc.querySelectorAll('nav')) {
      if (hasEpubType(nav, const {'toc'})) {
        toc = nav;
        break;
      }
      toc ??= nav;
    }
    if (toc == null) break;

    void walkOl(dom.Element ol, int depth) {
      for (final li in ol.children.where((e) => e.localName == 'li')) {
        dom.Element? link;
        dom.Element? childOl;
        for (final c in li.children) {
          if (c.localName == 'a' && link == null) link = c;
          if (c.localName == 'ol' && childOl == null) childOl = c;
        }
        if (link != null) {
          addEntry(
            navBase,
            link.attributes['href'] ?? '',
            collapseHtmlWhitespace(link.text).trim(),
            depth,
          );
        }
        if (childOl != null) walkOl(childOl, depth + 1);
      }
    }

    for (final ol in toc.children.where((e) => e.localName == 'ol')) {
      walkOl(ol, 1);
    }
    break;
  }
  if (entries.isNotEmpty) return entries;

  // EPUB2: קובץ NCX — עץ <navMap>/<navPoint>.
  for (final item in manifest.values) {
    final isNcx =
        item.mediaType == 'application/x-dtbncx+xml' ||
        item.path.toLowerCase().endsWith('.ncx');
    if (!isNcx) continue;
    final bytes = files.read(item.path);
    if (bytes == null) break;
    final xml.XmlDocument doc;
    try {
      doc = xml.XmlDocument.parse(decodeEpubBytes(bytes));
    } catch (_) {
      break;
    }
    final ncxBase = epubDirOf(item.path);

    void walkNavPoints(Iterable<xml.XmlElement> elements, int depth) {
      for (final np in elements.where((e) => e.name.local == 'navPoint')) {
        final label = _childByLocal(np, 'navLabel');
        final text = label == null ? null : _childByLocal(label, 'text');
        final src = _childByLocal(np, 'content')?.getAttribute('src');
        if (text != null && src != null) {
          addEntry(
            ncxBase,
            src,
            collapseHtmlWhitespace(text.innerText).trim(),
            depth,
          );
        }
        walkNavPoints(np.childElements, depth + 1);
      }
    }

    for (final el in doc.descendantElements) {
      if (el.name.local == 'navMap') {
        walkNavPoints(el.childElements, 1);
        break;
      }
    }
    break;
  }
  return entries;
}
