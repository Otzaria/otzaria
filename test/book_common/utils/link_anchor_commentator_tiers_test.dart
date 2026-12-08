import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/utils/link_anchor_markers.dart';
import 'package:otzaria/book_common/utils/link_anchor_variants.dart';
import 'package:otzaria/models/links.dart';

// #4394 (העקרונות של Bshlomecha): ציון המפרש לפי קומתו בהיררכיה — ראשי גדול
// בשורה, שני קטן יותר, שלישי בכתב עילי — ובתוך הקומה מרובע או כתב רש"י. בלי
// סוגריים, בלי הדגשה ובלי נטייה, ובגוון בהיר יותר.

LinkAnchorVariant _variantOf(String title) =>
    kLinkAnchorVariants[linkAnchorStyleIndexFor(title)];

void main() {
  test('הקומה והכתב לפי שם המפרש, כפי שהוא במסד', () {
    const expected = {
      'מגן אברהם': (LinkAnchorTier.primary, false),
      'טורי זהב על שולחן ערוך אורח חיים': (LinkAnchorTier.primary, true),
      'משנה ברורה': (LinkAnchorTier.primary, false),
      'באר היטב אורח חיים': (LinkAnchorTier.secondary, false),
      'שערי תשובה על שולחן ערוך אורח חיים': (LinkAnchorTier.secondary, true),
      'שער הציון': (LinkAnchorTier.secondary, false),
      'באר הגולה על שולחן ערוך אורח חיים': (LinkAnchorTier.tertiary, false),
      'נקודות הכסף על שולחן ערוך יורה דעה': (LinkAnchorTier.tertiary, true),
      'יכין ברכות': (LinkAnchorTier.tertiary, false),
    };
    for (final MapEntry(key: title, value: (tier, rashi)) in expected.entries) {
      final variant = _variantOf(title);
      expect(variant.tier, tier, reason: title);
      expect(variant.rashiScript, rashi, reason: title);
    }
  });

  test('מפרש שאינו בטבלה — קומה שנייה', () {
    expect(
      _variantOf('קצות החושן על שולחן ערוך חושן משפט').tier,
      LinkAnchorTier.secondary,
    );
    // תחילית בלי רווח אינה מתאימה: "יכיני" אינו "יכין".
    expect(_variantOf('יכיני הכל').tier, LinkAnchorTier.secondary);
  });

  test('ראשי גדול משני, שני גדול משלישי; רק השלישי מורם', () {
    final primary = LinkAnchorTier.primary;
    final secondary = LinkAnchorTier.secondary;
    final tertiary = LinkAnchorTier.tertiary;
    expect(primary.scale, greaterThan(secondary.scale));
    expect(secondary.scale, greaterThan(tertiary.scale));
    expect(
      [primary.raised, secondary.raised, tertiary.raised],
      [
        false,
        false,
        true,
      ],
    );
    for (final tier in LinkAnchorTier.values) {
      expect(tier.opacity, lessThan(1), reason: '$tier: גוון בהיר יותר');
    }
  });

  test('הציון בלי סוגריים, בלי הדגשה ובלי נטייה', () {
    const title = 'יכין ברכות';
    final link = Link(
      heRef: '$title, א, א',
      index1: 1,
      path2: title,
      index2: 1,
      connectionType: 'commentary',
      anchorStart: 3,
      anchorEnd: null,
      anchorLabel: 'א',
    );
    final html = injectLinkAnchorMarkers(
      rawLine: 'מאימתי קורין',
      anchorLinks: [link],
      styleIndexByCommentator: anchorStyleIndexByCommentator([link]),
    );
    expect(html, contains('">א</span>'));
    expect(anchorMarkerText(link), 'א');

    const bold = TextStyle(
      fontSize: 20,
      fontWeight: FontWeight.bold,
      fontStyle: FontStyle.italic,
    );
    for (final variant in kLinkAnchorVariants) {
      final style = applyLinkAnchorVariant(variant, bold);
      expect(style.fontWeight, FontWeight.normal);
      expect(style.fontStyle, FontStyle.normal);
      expect(
        linkAnchorVariantCss(variant).keys,
        isNot(contains('font-weight')),
      );
    }
  });
}
