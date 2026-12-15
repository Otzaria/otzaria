import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html;
import 'package:otzaria/book_common/utils/link_anchor_variants.dart';

// מקור האמת של הווריאנטים משרת שני מסלולי רינדור: CSS (HtmlWidget) ו-TextStyle
// (קריאה רציפה). הטסטים כאן נועלים את שקילות שני התרגומים.
void main() {
  const base = TextStyle(fontSize: 20, fontFamily: 'FrankRuhlCLM');

  group('linkAnchorVariantFromClasses', () {
    test('כל אינדקס ממופה לווריאנט המתאים לו', () {
      for (var index = 0; index < kLinkAnchorVariants.length; index++) {
        expect(
          linkAnchorVariantFromClasses(['link-anchor', 'link-anchor-$index']),
          same(kLinkAnchorVariants[index]),
          reason: 'link-anchor-$index',
        );
      }
    });

    test('בלי מחלקת וריאנט — null', () {
      expect(linkAnchorVariantFromClasses(const ['link-anchor']), isNull);
      expect(linkAnchorVariantFromClasses(const ['link-anchor-range']), isNull);
      expect(linkAnchorVariantFromClasses(const []), isNull);
    });

    test('אינדקס מחוץ לטווח אינו מזוהה', () {
      expect(
        linkAnchorVariantFromClasses([
          'link-anchor-${kLinkAnchorVariants.length}',
        ]),
        isNull,
      );
    });

    test(
      'זהה לבדיקת contains לכל וריאנט, בכל סדר וכפילות של מחלקות (perf)',
      () {
        // אורקל: המימוש הקודם.
        LinkAnchorVariant? oracle(Iterable<String> classes) {
          for (var index = 0; index < kLinkAnchorVariants.length; index++) {
            if (classes.contains('link-anchor-$index')) {
              return kLinkAnchorVariants[index];
            }
          }
          return null;
        }

        const pool = [
          'link-anchor', 'link-anchor-active', 'link-anchor-range', 'x', //
          'link-anchor-0', 'link-anchor-3', 'link-anchor-13', //
          'link-anchor-14', 'link-anchor-05', 'link-anchor-+5', //
          'LINK-ANCHOR-1', //
        ];
        for (final a in pool) {
          for (final b in pool) {
            for (final c in pool) {
              final classes = [a, b, c];
              final element = html
                  .parseFragment('<a class="${classes.join(' ')}">א</a>')
                  .children
                  .single;
              expect(
                linkAnchorVariantFromClasses(classes),
                same(oracle(classes)),
                reason: '$classes',
              );
              expect(
                linkAnchorVariantFromClasses(element.classes),
                same(oracle(element.classes)),
                reason: '$classes',
              );
            }
          }
        }
      },
    );
  });

  group('שקילות CSS ↔ TextStyle', () {
    test('גופן וגודל מוחלים בשני המסלולים על אותם אינדקסים', () {
      for (var index = 0; index < kLinkAnchorVariants.length; index++) {
        final variant = kLinkAnchorVariants[index];
        final css = linkAnchorVariantCss(variant);
        final style = applyLinkAnchorVariant(variant, base);

        expect(
          css['font-family'],
          style.fontFamily,
          reason: 'אינדקס $index — גופן',
        );
        expect(
          css['font-weight'] == 'bold',
          style.fontWeight == FontWeight.bold,
          reason: 'אינדקס $index — הדגשה',
        );
        expect(
          css['font-size'],
          '${linkAnchorVariantScale(index)}em',
          reason: 'אינדקס $index — גודל',
        );
      }
    });

    test('כל הווריאנטים נבדלים זה מזה: קומה × סוגריים × הדגשה × גופן', () {
      final signatures = kLinkAnchorVariants
          .map(
            (variant) => (
              variant.tier,
              variant.delimiter,
              variant.bold,
              variant.square,
            ),
          )
          .toSet();
      expect(signatures.length, kLinkAnchorVariants.length);
      expect(
        signatures.length,
        LinkAnchorTier.values.length * LinkAnchorDelimiter.values.length * 4,
      );
    });

    test('linkAnchorVariantIndex מחזיר את הווריאנט של הקומה והסוגריים', () {
      for (final tier in LinkAnchorTier.values) {
        for (final delimiter in LinkAnchorDelimiter.values) {
          for (final bold in [false, true]) {
            final variant =
                kLinkAnchorVariants[linkAnchorVariantIndex(
                  tier,
                  delimiter: delimiter,
                  bold: bold,
                )];
            expect(
              (variant.tier, variant.delimiter, variant.bold),
              (tier, delimiter, bold),
            );
          }
        }
      }
    });

    test('אינדקס מחוץ לתחום — יחס ההקטנה הכללי', () {
      expect(linkAnchorVariantScale(null), kLinkAnchorMarkerScale);
      expect(linkAnchorVariantScale(-1), kLinkAnchorMarkerScale);
      expect(
        linkAnchorVariantScale(kLinkAnchorVariants.length),
        kLinkAnchorMarkerScale,
      );
    });
  });

  group('סמני מפרשים ללא קו תחתון (issue #4016)', () {
    test('אף וריאנט אינו מצויר עם קו תחתון באף אחד משני המסלולים', () {
      for (var index = 0; index < kLinkAnchorVariants.length; index++) {
        final variant = kLinkAnchorVariants[index];
        expect(
          linkAnchorVariantCss(variant).containsKey('text-decoration'),
          isFalse,
          reason: 'אינדקס $index — CSS',
        );
        expect(
          applyLinkAnchorVariant(variant, base).decoration,
          isNull,
          reason: 'אינדקס $index — TextStyle',
        );
      }
    });
  });

  group('applyLinkAnchorVariant', () {
    test('null מחזיר את הסגנון כמות שהוא', () {
      expect(applyLinkAnchorVariant(null, base), same(base));
    });

    test('גופן הציונים מחליף את גופן הטקסט ושומר על הגודל', () {
      final style = applyLinkAnchorVariant(
        const LinkAnchorVariant(LinkAnchorTier.primary),
        base,
      );
      expect(style.fontFamily, kLinkAnchorMarkerFont);
      expect(style.fontSize, 20);
    });

    test('הדגשה רק כשהווריאנט קובע אותה', () {
      final style = applyLinkAnchorVariant(
        const LinkAnchorVariant(LinkAnchorTier.secondary, bold: true),
        base,
      );
      expect(style.fontWeight, FontWeight.bold);
    });

    test('הדגשה ונטייה של הטקסט הסובב לא עוברות לציון (#4394)', () {
      const inherited = TextStyle(
        fontSize: 20,
        fontFamily: 'NotoSerifHebrew',
        fontWeight: FontWeight.bold,
        fontStyle: FontStyle.italic,
        fontVariations: [FontVariation('wght', 700)],
      );
      final style = applyLinkAnchorVariant(
        const LinkAnchorVariant(LinkAnchorTier.secondary),
        inherited,
      );
      expect(style.fontWeight, FontWeight.normal);
      expect(style.fontStyle, FontStyle.normal);
      expect(style.fontVariations, isEmpty);
    });

    test('הגוון בהיר יותר לפי הקומה', () {
      const color = Color(0xFF102030);
      for (final variant in kLinkAnchorVariants) {
        expect(
          linkAnchorVariantColor(variant, color).a,
          closeTo(variant.tier.opacity, 1e-9),
        );
      }
      expect(linkAnchorVariantColor(null, color), color);
    });
  });
}
