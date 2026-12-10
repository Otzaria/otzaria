import 'dart:ui' show TextDirection;

import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart'
    show CssDeclarationExtension, DomElementExtension;
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

/// כיוון הבסיס לפי הטקסט הגלוי: אות ראשונה לטינית, לפחות שלוש אותיות
/// לטיניות ויותר אותיות לטיניות מאותיות עבריות או ערביות.
TextDirection lineBaseDirection(String html) =>
    isLtrDominantLine(html) ? TextDirection.ltr : TextDirection.rtl;

/// מספר האותיות הלטיניות המינימלי לשורת LTR.
const int minLatinLetters = 3;

/// האם השורה לועזית בלי תג בלוק או כיוון מפורש. מסלולי הרינדור מעבירים
/// את [nodes] שכבר פוענחו כדי לחסוך פרסור חוזר.
bool isLtrDominantLine(String html, {List<dom.Node>? nodes}) {
  var latin = 0;
  var rtl = 0;
  for (var i = 0; i < html.length; i++) {
    final c = html.codeUnitAt(i);
    if (c == 0x3C || c == 0x26) {
      if (nodes == null && _leadingBlockTag.hasMatch(html)) return false;
      final tally = _VisibleLetters();
      return tally.visit(nodes ?? html_parser.parseFragment(html).nodes) &&
          tally.isLtr;
    }
    if (_isLatinLetter(c)) {
      latin++;
    } else if (_isRtlLetter(c)) {
      if (latin == 0) return false;
      rtl++;
    }
  }
  return latin >= minLatinLetters && latin > rtl;
}

bool _isLatinLetter(int c) =>
    (c >= 0x41 && c <= 0x5A) ||
    (c >= 0x61 && c <= 0x7A) ||
    (c >= 0xC0 && c <= 0x24F && c != 0xD7 && c != 0xF7);

bool _isRtlLetter(int c) =>
    (c >= 0x05D0 && c <= 0x05F2) ||
    (c >= 0xFB1D && c <= 0xFB4F) ||
    (c >= 0x0620 && c <= 0x064A) ||
    (c >= 0x066E && c <= 0x06D3);

const Set<String> _blockTags = {
  'p', 'div', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'ul', 'ol', 'li', //
  'table', 'tr', 'td', 'th', 'blockquote', 'pre', 'center', 'hr', //
  'details', 'summary', 'dl', 'dt', 'dd', 'section', 'article',
  'address', 'aside', 'figure', 'figcaption', 'footer', 'header', 'main', 'nav',
};

final _leadingBlockTag = RegExp(
  '^\\s*<(?:${_blockTags.join('|')})(?=[\\s/>])',
  caseSensitive: false,
);

class _VisibleLetters {
  var _latin = 0;
  var _rtl = 0;

  bool get isLtr => _latin >= minLatinLetters && _latin > _rtl;

  bool visit(List<dom.Node> nodes) {
    for (final node in nodes) {
      if (node is dom.Text) {
        if (!_count(node.data)) return false;
      } else if (node is dom.Element) {
        final tag = node.localName;
        if (_blockTags.contains(tag) || node.attributes.containsKey('dir')) {
          return false;
        }
        if (tag == 'style' ||
            tag == 'script' ||
            tag == 'title' ||
            (tag == 'i' && node.classes.contains('footnote'))) {
          continue;
        }
        var hidden = false;
        for (final declaration in node.styles) {
          if (declaration.property == 'direction') return false;
          if (declaration.property == 'display') {
            final value = declaration.term;
            if (value == 'block' || value == 'table' || value == 'flex') {
              return false;
            }
            hidden = value == 'none';
          }
        }
        if (!hidden && !visit(node.nodes)) return false;
      }
    }
    return true;
  }

  bool _count(String text) {
    for (var i = 0; i < text.length; i++) {
      final c = text.codeUnitAt(i);
      if (_isLatinLetter(c)) {
        _latin++;
      } else if (_isRtlLetter(c)) {
        if (_latin == 0) return false;
        _rtl++;
      }
    }
    return true;
  }
}
