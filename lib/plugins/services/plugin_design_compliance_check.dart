import 'dart:io';

import 'package:otzaria/plugins/services/plugin_design_rules.dart';

class DesignComplianceReport {
  final bool compliant;
  final List<String> violations;

  const DesignComplianceReport({
    required this.compliant,
    required this.violations,
  });
}

/// בדיקת תאימות העיצוב של קבצי ה-HTML וה-CSS של תוסף.
abstract final class PluginDesignComplianceCheck {
  // ===== Design compliance =====

  static final RegExp _namedColorRe = RegExp(
    r'\b(black|white|red|green|blue|yellow|gray|grey|purple|orange|pink|brown|cyan|magenta|silver|gold|maroon|navy|teal|olive|aqua|fuchsia|lime|violet|indigo|coral|crimson|salmon|khaki|beige|ivory|wheat|tan|chocolate|tomato|turquoise|orchid)\b',
    caseSensitive: false,
  );
  static final RegExp _hexColorRe = RegExp(r'#[0-9a-fA-F]{3,8}\b');
  static final RegExp _rgbHslRe = RegExp(
    r'\b(?:rgb|rgba|hsl|hsla)\s*\(',
    caseSensitive: false,
  );
  static final RegExp _colorPropRe = RegExp(
    r'(?:^|[\s;{])(color|background(?:-color)?|border(?:-(?:top|right|bottom|left))?(?:-color)?|outline(?:-color)?|fill|stroke)\s*:\s*([^;}]+)',
    caseSensitive: false,
  );

  static DesignComplianceReport check(
    Map<String, File> files,
  ) {
    final violations = <String>[];
    final cssChunks = <_CssChunk>[];
    var sawAnyHtml = false;
    var sawAnyCss = false;

    for (final entry in files.entries) {
      final name = entry.key;
      final file = entry.value;

      if (RegExp(r'\.css$', caseSensitive: false).hasMatch(name)) {
        sawAnyCss = true;
        try {
          cssChunks.add(_CssChunk(name, file.readAsStringSync()));
        } catch (_) {}
      } else if (RegExp(r'\.html?$', caseSensitive: false).hasMatch(name)) {
        sawAnyHtml = true;
        String html;
        try {
          html = file.readAsStringSync();
        } catch (_) {
          continue;
        }

        final rootMatch = RegExp(
          r'<html\b([^>]*)>',
          caseSensitive: false,
        ).firstMatch(html);
        if (rootMatch != null) {
          final attrs = rootMatch.group(1) ?? '';
          if (!RegExp(
            r'''\bdir\s*=\s*['"]\s*rtl\s*['"]''',
            caseSensitive: false,
          ).hasMatch(attrs)) {
            violations.add('$name: תג <html> חייב לכלול dir="rtl"');
          }
          if (!RegExp(
            r'''\blang\s*=\s*['"]\s*he\s*['"]''',
            caseSensitive: false,
          ).hasMatch(attrs)) {
            violations.add('$name: תג <html> חייב לכלול lang="he"');
          }
        }

        final styleRe = RegExp(
          r'<style[^>]*>([\s\S]*?)</style>',
          caseSensitive: false,
        );
        for (final m in styleRe.allMatches(html)) {
          cssChunks.add(_CssChunk('$name (<style>)', m.group(1) ?? ''));
        }
      }
    }

    if (!sawAnyHtml && !sawAnyCss) {
      return const DesignComplianceReport(
        compliant: false,
        violations: [
          'לא נמצאו קבצי HTML/CSS שניתן לבדוק את תאימות העיצוב שלהם',
        ],
      );
    }

    for (final chunk in cssChunks) {
      var stripped = _stripSkippedAtRules(_stripCssComments(chunk.css));
      // הגדרות של CSS custom properties (`--color-foo: #xxx;`,
      // `--font-size-base: 18px;`, וכד') מותרות במפורש לפי DESIGN_GUIDE —
      // הן ברירות מחדל לפני applyTheme. מוציאים אותן מהמחרוזת לפני סריקה
      // כדי שלא יזוהו כהפרה.
      stripped = stripped.replaceAll(
        RegExp(r'--[a-zA-Z_][\w-]*\s*:\s*[^;}]+;?'),
        '',
      );
      final seen = <String>{};
      void addOnce(String type, String message) {
        if (!seen.add(type)) return;
        violations.add(message);
      }

      // 1. צבעי hex
      final hexMatches = _hexColorRe
          .allMatches(stripped)
          .map((m) => m.group(0)!)
          .toList();
      if (hexMatches.isNotEmpty) {
        final sample = hexMatches.toSet().take(3).join(', ');
        addOnce(
          'hex',
          '${chunk.name}: צבעי hex מקודדים ($sample). חובה var(--color-*)',
        );
      }

      // 2. rgb/hsl
      if (_rgbHslRe.hasMatch(stripped)) {
        addOnce(
          'rgb',
          '${chunk.name}: ערכי rgb()/rgba()/hsl()/hsla() מקודדים. חובה var(--color-*)',
        );
      }

      // 3. שמות צבעים באנגלית בערכי color/background/border/outline/fill/stroke
      for (final propMatch in _colorPropRe.allMatches(stripped)) {
        final value = (propMatch.group(2) ?? '').trim();
        if (RegExp(r'var\s*\(').hasMatch(value)) continue;
        final firstToken = value.split(RegExp(r'[\s,]'))[0].toLowerCase();
        if (pluginDesignColorKeywords.contains(firstToken)) continue;
        if (RegExp(r'^[\d.]+(px|em|rem|%)?$').hasMatch(firstToken)) continue;
        if (_namedColorRe.hasMatch(value)) {
          final preview = value.length > 40 ? value.substring(0, 40) : value;
          addOnce(
            'named',
            '${chunk.name}: שם צבע באנגלית בערך CSS ("$preview"). חובה var(--color-*)',
          );
          break;
        }
      }

      // 4. font-family שאינו var(--font-*) ואינו מילת מפתח מותרת
      for (final m in RegExp(
        r'font-family\s*:\s*([^;}]+)',
        caseSensitive: false,
      ).allMatches(stripped)) {
        final value = (m.group(1) ?? '').trim();
        if (RegExp(
          r'var\s*\(\s*--font',
          caseSensitive: false,
        ).hasMatch(value)) {
          continue;
        }
        if (pluginDesignFontFamilyKeywords.contains(value.toLowerCase())) {
          continue;
        }
        final preview = value.length > 50 ? value.substring(0, 50) : value;
        addOnce(
          'font-family',
          '${chunk.name}: font-family מקודד ("$preview"). '
              '$pluginDesignFontFamilyHint',
        );
        break;
      }

      // 5. font-size ב-px קבוע
      for (final m in RegExp(
        r'font-size\s*:\s*([^;}]+)',
        caseSensitive: false,
      ).allMatches(stripped)) {
        final value = (m.group(1) ?? '').trim();
        if (RegExp(r'var\s*\(').hasMatch(value)) continue;
        if (RegExp(
          r'^\d+(?:\.\d+)?\s*(?:em|rem|%)$',
          caseSensitive: false,
        ).hasMatch(value)) {
          continue;
        }
        if (RegExp(r'^0(?:px)?$').hasMatch(value)) continue;
        // חריג פס הכותרת: DESIGN_GUIDE מחייב שם גדלים קשיחים ב-px דווקא, כדי
        // שהפס לא יתנפח עם גופן הקריאה של המשתמש. נאכף לפי שם הסלקטור.
        if (_isTopBarSelector(_selectorAtOffset(stripped, m.start))) continue;
        if (RegExp(r'\d+\s*px', caseSensitive: false).hasMatch(value)) {
          final preview = value.length > 30 ? value.substring(0, 30) : value;
          addOnce(
            'font-size-px',
            '${chunk.name}: font-size ב-px קבוע ("$preview"). '
                '$pluginDesignFontSizeHint',
          );
          break;
        }
      }

      // 6. border-radius ב-px ארביטררי
      for (final m in RegExp(
        r'border-radius\s*:\s*([^;}]+)',
        caseSensitive: false,
      ).allMatches(stripped)) {
        final value = (m.group(1) ?? '').trim();
        if (RegExp(r'var\s*\(').hasMatch(value)) continue;
        if (RegExp(r'^0(?:px)?(?:\s+0(?:px)?)*$').hasMatch(value)) continue;
        if (RegExp(r'^\d+(?:\.\d+)?\s*%$').hasMatch(value)) continue;
        if (RegExp(r'\d+\s*px', caseSensitive: false).hasMatch(value)) {
          final preview = value.length > 30 ? value.substring(0, 30) : value;
          addOnce(
            'radius-px',
            '${chunk.name}: border-radius ב-px קבוע ("$preview"). '
                '$pluginDesignRadiusHint',
          );
          break;
        }
      }
    }

    // נדרש שימוש כלשהו ב-var(--color-*)
    final usesColorVar = cssChunks.any(
      (c) =>
          RegExp(r'var\s*\(\s*--color-', caseSensitive: false).hasMatch(c.css),
    );
    if (cssChunks.isNotEmpty && !usesColorVar) {
      violations.add(
        'לא נמצא שימוש כלשהו ב-var(--color-*) — חובה להזין צבעים מ-API לפי תיעוד העיצוב',
      );
    }

    return DesignComplianceReport(
      compliant: violations.isEmpty,
      violations: violations,
    );
  }

  static String _selectorAtOffset(String css, int index) {
    final open = css.lastIndexOf('{', index);
    if (open <= 0) return '';
    final start = [
      css.lastIndexOf('}', open - 1),
      css.lastIndexOf('{', open - 1),
    ].reduce((a, b) => a > b ? a : b);
    return css.substring(start + 1, open).trim();
  }

  /// פס כותרת התוסף — הסלקטור המוסכם ב-DESIGN_GUIDE (`.topbar` / `.top-bar`).
  static bool _isTopBarSelector(String selector) => RegExp(
    pluginDesignTopBarSelectorPattern,
    caseSensitive: false,
  ).hasMatch(selector);

  static String _stripCssComments(String css) =>
      css.replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '');

  /// מוציא כללי @ שאינם נבדקים (`@font-face`: שם הגופן שם הוא ההגדרה עצמה).
  static String _stripSkippedAtRules(String css) => css.replaceAll(
    RegExp(
      '@(?:${pluginDesignSkippedAtRules.join('|')})'
      r'\s*\{[^}]*\}',
      caseSensitive: false,
    ),
    '',
  );
}

class _CssChunk {
  final String name;
  final String css;
  _CssChunk(this.name, this.css);
}
