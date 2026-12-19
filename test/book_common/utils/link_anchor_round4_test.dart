import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/utils/link_anchor_markers.dart';
import 'package:otzaria/book_common/utils/link_anchor_variants.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/theme/app_colors.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_theme_data.dart';

// #4394, סבב 4 (Bshlomecha, PR #7346): רווח שווה משני צדי הציון, נתיבות המשפט
// בסגנון אחד וקצות החושן בכתב מרובע, וגוון בהיר יותר לפי הקומה.

Link _link(String title, int anchorStart, String label) => Link(
  heRef: '$title, א, $label',
  index1: 1,
  path2: title,
  index2: 1,
  connectionType: 'commentary',
  anchorStart: anchorStart,
  anchorLabel: label,
);

LinkAnchorVariant _variantOf(String title) =>
    kLinkAnchorVariants[linkAnchorStyleIndexFor(title)];

/// הטקסט הגלוי של שורת HTML שאין בה entities.
String _visible(String html) => html.replaceAll(RegExp('<[^>]*>'), '');

/// תווי הרווח שבין הציון [glyph] למילה שלפניו ושאחריו בטקסט הגלוי.
///
/// ביישור לשני הצדדים נמתח כל רווח שאפשר לשבור בו את השורה (גם רווח דק);
/// רווח שאינו נשבר (U+00A0) נשאר ברוחבו.
/// באפליקציה האמיתית (ספריה v43, 1280x800, או"ח א) נמדד לפני התיקון "כי אם
/// (ב) מלאחריו": 10.5px מימין לציון (רווח נמתח ורווח דק) מול 2.6px משמאלו
/// (רווח דק בלבד). ציון באמצע — אותם תווי רווח משני צדיו.
({String before, String after}) _spacesAround(String text, String glyph) {
  final start = text.indexOf(glyph);
  expect(start, greaterThan(0), reason: text);
  final end = start + glyph.length;
  var prev = start;
  while (prev > 0 && text[prev - 1].trim().isEmpty) {
    prev--;
  }
  var next = end;
  while (next < text.length && text[next].trim().isEmpty) {
    next++;
  }
  return (
    before: text.substring(prev, start),
    after: text.substring(end, next),
  );
}

String _codes(String s) =>
    s.codeUnits.map((c) => 'U+${c.toRadixString(16).padLeft(4, '0')}').join();

void main() {
  // הערה א של Bshlomecha על PR #7346 (16.12): הציון קרוב מעט יותר למילה
  // שאחריו. לפניו רווח רגיל (נמתח ביישור), ואחריו רווח שאינו נשבר בגופן
  // הציון — המדידה עצמה ב-link_anchor_marker_spacing_test.
  group('רווח רגיל לפני הציון, ורווח שאינו נשבר אחריו', () {
    void expectCentered(String text, String glyph) {
      final spaces = _spacesAround(text, glyph);
      final reason =
          '$glyph: מימין ${_codes(spaces.before)}, '
          'משמאל ${_codes(spaces.after)}';
      expect(spaces.before, ' ', reason: reason);
      expect(spaces.after, kLinkAnchorTrailingGap, reason: reason);
    }

    test('עוגן בתחילת המילה הבאה (אחרי הרווח) — כמו "כי אם (ב) מלאחריו"', () {
      // או"ח א: העוגן במסד הוא תחילת המילה שאחרי הציון.
      const line = 'כי אם מלאחריו';
      final link = _link('מגן אברהם', line.indexOf('מלאחריו'), 'ב');
      final html = injectLinkAnchorMarkers(
        rawLine: line,
        anchorLinks: [link],
        styleIndexByCommentator: anchorStyleIndexByCommentator([link]),
      );
      expectCentered(_visible(html), '(ב)');
    });

    test('עוגן בסוף המילה (לפני הרווח)', () {
      const line = 'כי אם מלאחריו';
      final link = _link('מגן אברהם', line.indexOf(' מלאחריו'), 'ב');
      final html = injectLinkAnchorMarkers(
        rawLine: line,
        anchorLinks: [link],
        styleIndexByCommentator: anchorStyleIndexByCommentator([link]),
      );
      expectCentered(_visible(html), '(ב)');
    });

    test('כמה ציונים באותו מקום — רווח שאינו נשבר בין כל שניים', () {
      const line = 'המשכים לבית הכנסת';
      final at = line.indexOf('לבית');
      final links = [
        _link('מגן אברהם', at, 'א'),
        _link('טורי זהב על שולחן ערוך אורח חיים', at, 'ב'),
        _link('משנה ברורה', at, 'ג'),
      ];
      final html = injectLinkAnchorMarkers(
        rawLine: line,
        anchorLinks: links,
        styleIndexByCommentator: anchorStyleIndexByCommentator(links),
      );
      // הקבוצה צמודה, כמו בשו"ע הנדפס, ואינה נשברת בסוף שורה.
      const gap = kLinkAnchorTrailingGap;
      // מג"א וט"ז מקבילים — אותם סוגריים, מג"א בכתב מרובע (הערה ב).
      expect(_visible(html), 'המשכים (א)$gap(ב)$gap{ג}$gapלבית הכנסת');
    });

    test('ציון עילי ואחריו ציון בשורה באותו מקום — "וכו\'. ב [א]"', () {
      const line = "וכו'. כתב הרמב\"ם";
      final at = line.indexOf('כתב');
      final links = [
        _link('באר הגולה על שולחן ערוך אורח חיים', at, 'ב'),
        _link('טורי זהב על שולחן ערוך אורח חיים', at, 'א'),
      ];
      final html = injectLinkAnchorMarkers(
        rawLine: line,
        anchorLinks: links,
        styleIndexByCommentator: anchorStyleIndexByCommentator(links),
      );
      final text = _visible(html);
      // לפני סבב 4: "וכו'. ב" + רווח דק בלבד לפני [א] (8.0px מול 2.6px).
      expect(
        text,
        contains(
          "וכו'. ב$kLinkAnchorTrailingGap(א)$kLinkAnchorTrailingGap"
          'כתב',
        ),
      );
    });

    test('בתוך מילה — רווח דק משני הצדדים, כמו קודם', () {
      final link = _link('מגן אברהם', 2, 'א');
      final html = injectLinkAnchorMarkers(
        rawLine: 'המשכים',
        anchorLinks: [link],
        styleIndexByCommentator: anchorStyleIndexByCommentator([link]),
      );
      expect(
        _visible(html),
        'המ$kLinkAnchorInlineGap(א)$kLinkAnchorInlineGap'
        'שכים',
      );
    });

    test('רווח כפול בטקסט — כמה ציונים באותו מקום אינם נצמדים זה לזה', () {
      const line = 'המשכים  לבית';
      final at = line.indexOf('  ') + 1;
      final links = [
        _link('מגן אברהם', at, 'א'),
        _link('טורי זהב על שולחן ערוך אורח חיים', at, 'ב'),
      ];
      final html = injectLinkAnchorMarkers(
        rawLine: line,
        anchorLinks: links,
        styleIndexByCommentator: anchorStyleIndexByCommentator(links),
      );
      // לפני סבב 4: "המשכים (א)[ב] לבית". הקבוצה צמודה למילה שאחריה.
      expect(
        _visible(html),
        'המשכים  (א)$kLinkAnchorTrailingGap(ב)$kLinkAnchorTrailingGap'
        'לבית',
      );

      // וכך גם בסוף שורה שמסתיימת ברווח.
      final atEnd = [
        for (final link in links)
          _link(link.path2, 'המשכים '.length, link.anchorLabel!),
      ];
      final endHtml = injectLinkAnchorMarkers(
        rawLine: 'המשכים ',
        anchorLinks: atEnd,
        styleIndexByCommentator: anchorStyleIndexByCommentator(atEnd),
      );
      expect(_visible(endHtml), 'המשכים (א) (ב)');
    });
  });

  group('סגנונות בחושן משפט', () {
    const chidushim = 'נתיבות המשפט, חידושים על שולחן ערוך חושן משפט';
    const biurim = 'נתיבות המשפט, ביאורים על שולחן ערוך חושן משפט';
    const ketzot = 'קצות החושן על שולחן ערוך חושן משפט';

    test('חידושים וביאורים של נתיבות המשפט — סגנון אחד', () {
      expect(
        linkAnchorStyleIndexFor(chidushim),
        linkAnchorStyleIndexFor(biurim),
      );
    });

    test('קצות החושן נבדל מנתיבות המשפט, בכתב מרובע ולא בהדגשה', () {
      expect(
        linkAnchorStyleIndexFor(ketzot),
        isNot(linkAnchorStyleIndexFor(chidushim)),
      );
      final variant = _variantOf(ketzot);
      expect(variant.square, isTrue);
      expect(variant.bold, isFalse);
      expect(variant.fontFamily, 'FrankRuhlCLM');
      expect(
        applyLinkAnchorVariant(variant, const TextStyle()).fontFamily,
        'FrankRuhlCLM',
      );
      expect(linkAnchorVariantCss(variant)['font-family'], 'FrankRuhlCLM');
    });

    test('כתב מרובע במקום הדגשה: אף מפרש בטבלה אינו מודגש', () {
      for (final MapEntry(:key, value: variant)
          in kLinkAnchorCommentatorVariants.entries) {
        expect(variant.bold, isFalse, reason: key);
      }
    });
  });

  group('גוון לפי הקומה', () {
    double contrast(Color a, Color b) {
      final la = a.computeLuminance();
      final lb = b.computeLuminance();
      final hi = la > lb ? la : lb;
      final lo = la > lb ? lb : la;
      return (hi + 0.05) / (lo + 0.05);
    }

    /// הניגודיות של ציון בכל קומה לרקע הקריאה, בערכת ברירת המחדל.
    Map<LinkAnchorTier, double> contrasts(Brightness brightness) {
      final cs = AppThemeData.createColorScheme(
        brightness == Brightness.light
            ? AppSeedColors.defaultLight
            : AppSeedColors.defaultDark,
        brightness,
      );
      final background = brightness == Brightness.dark
          ? AppColors.darkScaffold
          : cs.surface;
      return {
        for (final tier in LinkAnchorTier.values)
          tier: contrast(
            Color.alphaBlend(
              AppSurfaces.anchorMarkerTone(
                AppSurfaces.readerLink(cs),
                tier.opacity,
              ),
              background,
            ),
            background,
          ),
      };
    }

    test('כל קומה קריאה ברקע הקריאה — ניגודיות 3:1 לפחות, בהיר וכהה', () {
      for (final brightness in Brightness.values) {
        for (final MapEntry(key: tier, value: ratio) in contrasts(
          brightness,
        ).entries) {
          expect(ratio, greaterThanOrEqualTo(3.0), reason: '$brightness $tier');
        }
      }
    });

    test('קומה שלישית בהירה בערך פי שניים מהראשונה, השנייה ביניהן', () {
      for (final brightness in Brightness.values) {
        final c = contrasts(brightness);
        final primary = c[LinkAnchorTier.primary]!;
        final secondary = c[LinkAnchorTier.secondary]!;
        final tertiary = c[LinkAnchorTier.tertiary]!;
        expect(tertiary / primary, lessThanOrEqualTo(0.62), reason: '$c');
        expect(secondary, lessThan(primary), reason: '$c');
        expect(secondary, greaterThan(tertiary), reason: '$c');
      }
    });
  });
}
