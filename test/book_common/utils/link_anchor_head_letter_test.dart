import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/selection/selected_text_restore.dart';
import 'package:otzaria/book_common/utils/link_anchor_markers.dart';
import 'package:otzaria/book_common/utils/link_anchor_variants.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';
import 'package:otzaria/widgets/smart_text/raised_markers.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';

// #4394, Bshlomecha על PR #7346 (17.12): בספר מודפס אות הציון שבספר היסוד
// מופיעה גם במפרש בראש הדיבור — "חובה גמורה שהאותיות האלה יהיו מעוצבות
// בהתאמה מלאה לצורת הציון שלהן בגוף הספר". האות שבראש קטע המפרש מקבלת את
// הצורה של ציון אותו קישור בגוף הספר: גופן, סוגריים, קומה וגוון. הטקסט עצמו
// אינו משתנה.

Link _link(String title, String? label, {int? anchorStart = 4}) => Link(
  heRef: '$title, א, ${label ?? 'א'}',
  index1: 1,
  path2: title,
  index2: 1,
  connectionType: 'commentary',
  anchorStart: anchorStart,
  anchorLabel: label,
);

String _visible(String html) => html.replaceAll(RegExp(r'<[^>]+>'), '');

final _mga = _link('מגן אברהם', 'א');
final _taz = _link('טורי זהב על שולחן ערוך אורח חיים', 'ב');
final _shaarei = _link('שערי תשובה על שולחן ערוך אורח חיים', 'ג');
final _mb = _link('משנה ברורה', 'ז');
final _beerHagolah = _link('באר הגולה על שולחן ערוך חושן משפט', 'כ');

void main() {
  group('אות הציון בראש קטע המפרש', () {
    test('"(א)" במגן אברהם — בווריאנט שלו, בלי צורה חלופית', () {
      const text = '(א) <b>מי רואני</b>. ואף על גב';
      final marked = markCommentaryHeadLetter(text, _mga);
      final index = linkAnchorStyleIndexFor('מגן אברהם');
      expect(
        marked,
        '<span class="link-anchor-head link-anchor-$index">(א)</span>'
        ' <b>מי רואני</b>. ואף על גב',
      );
      expect(kLinkAnchorVariants[index].square, isTrue);
      expect(_visible(marked), _visible(text));
    });

    test('"(ב)" בט"ז — במקורות, אותם סוגריים', () {
      final marked = markCommentaryHeadLetter('(ב) <b>שיהא</b>. לכאורה', _taz);
      final index = linkAnchorStyleIndexFor(_taz.path2);
      expect(kLinkAnchorVariants[index].square, isFalse);
      expect(
        marked,
        startsWith(
          '<span class="link-anchor-head link-anchor-$index">(ב)</span>',
        ),
      );
    });

    test('סוגריים אחרים מבגוף הספר — הצורה של גוף הספר מצוירת', () {
      // שערי תשובה בגוף הספר במרובעים: [ג]; בטקסט המפרש (ג).
      final marked = markCommentaryHeadLetter(
        '(ג) <b>מותר</b>. עבה"ט',
        _shaarei,
      );
      final index = linkAnchorStyleIndexFor(_shaarei.path2);
      expect(
        marked,
        '<span class="link-anchor-head link-anchor-$index" data-marker="[ג]">'
        '(ג)</span> <b>מותר</b>. עבה"ט',
      );
    });

    test('משנה ברורה: (ז) ו-{ז} — שניהם בצורת {ז}', () {
      final index = linkAnchorStyleIndexFor('משנה ברורה');
      expect(
        markCommentaryHeadLetter('(ז) ימין תחלה - וגם', _mb),
        '<span class="link-anchor-head link-anchor-$index" data-marker="{ז}">'
        '(ז)</span> ימין תחלה - וגם',
      );
      expect(
        markCommentaryHeadLetter('{ז} ימין תחלה', _mb),
        '<span class="link-anchor-head link-anchor-$index">{ז}</span>'
        ' ימין תחלה',
      );
    });

    test('"כ)" בבאר הגולה בחו"מ — כתב עילי בלי סוגריים, כבגוף הספר', () {
      final index = linkAnchorStyleIndexFor(_beerHagolah.path2);
      expect(kLinkAnchorVariants[index].tier.raised, isTrue);
      expect(
        markCommentaryHeadLetter('כ) כ"כ הרמב"ם', _beerHagolah),
        '<span class="link-anchor-head link-anchor-$index" data-marker="כ">'
        'כ)</span> כ"כ הרמב"ם',
      );
    });

    test('רווח בראש הקטע נשמר לפני הסמן', () {
      final marked = markCommentaryHeadLetter('  (א) טור', _mga);
      expect(marked, startsWith('  <span class="link-anchor-head '));
      expect(_visible(marked), '  (א) טור');
    });

    test('האות היא הציטוט המקושר — עטיפת הטווח נשארת סביבה', () {
      // בחלונית המפרשים: injectAnchorLinks עוטף את הציטוט המקושר, שבנושאי
      // הכלים הוא לא פעם "(א)" עצמה.
      final index = linkAnchorStyleIndexFor('מגן אברהם');
      expect(
        markCommentaryHeadLetter(
          '<span class="link-anchor-range">(א)</span> <b>שיהא</b>.',
          _mga,
        ),
        '<span class="link-anchor-range"><span class="link-anchor-head '
        'link-anchor-$index">(א)</span></span> <b>שיהא</b>.',
      );
      expect(
        markCommentaryHeadLetter(
          '<span class="link-anchor-range">(א) שיהא</span> הוא',
          _mga,
        ),
        startsWith(
          '<span class="link-anchor-range"><span class="link-anchor-head ',
        ),
      );
    });

    test('אות של שתי ספרות וגרשיים בתווית', () {
      final link = _link('מגן אברהם', 'י"א');
      expect(
        markCommentaryHeadLetter('(יא) <b>אסור</b>.', link),
        startsWith('<span class="link-anchor-head '),
      );
      expect(
        markCommentaryHeadLetter('(יא) <b>אסור</b>.', _link('מגן אברהם', 'יא')),
        startsWith('<span class="link-anchor-head '),
      );
    });

    test('בלי תווית — האות מה-heRef של הקישור, כמו בגוף הספר', () {
      final link = Link(
        heRef: 'מגן אברהם, ב, ד',
        index1: 1,
        path2: 'מגן אברהם',
        index2: 1,
        connectionType: 'commentary',
        anchorStart: 0,
      );
      expect(
        markCommentaryHeadLetter('(ד) <b>המשכים</b>.', link),
        startsWith('<span class="link-anchor-head '),
      );
    });

    group('ללא שינוי', () {
      for (final (name, text, link) in [
        ('אות אחרת משל הקישור', '(ב) <b>מי רואני</b>.', _mga),
        ('מילה ולא אות', '<b>הללו. </b> ב"ח כתב', _mga),
        ('מילה בנקודה', 'אחת. ואין חילוק', _link('באר היטב', 'אחת')),
        ('אות בלי סוגר פותח וצמודה למילה', 'א)ב', _mga),
        ('סוגריים לא תואמים', '(א] טור', _mga),
        ('אות צמודה למילה', '(א)טור', _mga),
        ('תג לפני האות', '<b>(א)</b> טור', _mga),
        (
          'ציון מוזרק לפני האות',
          '<span class="link-anchor link-anchor-0">(ב)</span>(א) טור',
          _mga,
        ),
        ('תווית שאינה אות (◆)', '(א) ומיד כשיעור', _link('עטרת זקנים', '♦')),
        ('האות באמצע הקטע', 'טור (א) שם', _mga),
        (
          'קישור בלי עוגן-נקודה',
          '(א) טור',
          _link('מגן אברהם', 'א', anchorStart: null),
        ),
      ]) {
        test(name, () {
          expect(markCommentaryHeadLetter(text, link), text);
        });
      }

      test('ציטוט לינקר (עוגן-טווח) אינו ציון', () {
        final link = Link(
          heRef: 'מגן אברהם, א, א',
          index1: 1,
          path2: 'מגן אברהם',
          index2: 1,
          connectionType: 'commentary',
          anchorStart: 0,
          anchorEnd: 3,
          anchorLabel: 'א',
        );
        expect(markCommentaryHeadLetter('(א) טור', link), '(א) טור');
      });
    });
  });

  group('הטקסט של הקטע אינו משתנה', () {
    final marked = markCommentaryHeadLetter('(ג) <b>מותר</b>. עבה"ט', _shaarei);

    test('העתקה: האות אינה ציון מוזרק, ונשארת בטקסט', () {
      final line = renderSelectionLineWithMarkers(
        rawText: marked,
        settings: const RenderSettings(),
      );
      expect(line.text, '(ג) מותר. עבה"ט');
      expect(line.markers, isEmpty);
    });

    test('עיצוב הסוגריים אינו מקטין את האות (כמו ציון בגוף הספר)', () {
      expect(formatTextWithParentheses(marked), marked);
    });

    test('השכבה המורמת מציירת את צורת גוף הספר על התווים המקוריים', () {
      RaisedMarkers.clearCacheForTesting();
      final markers = RaisedMarkers.extract(marked);
      expect(markers, hasLength(1));
      final marker = markers.single;
      final index = linkAnchorStyleIndexFor(_shaarei.path2);
      expect(marker.text, '(ג)');
      expect(marker.paintText, '[ג]');
      expect(marker.variantIndex, index);
      expect(marker.scale, kLinkAnchorVariants[index].tier.scale);
      expect(marker.useLinkColor, isTrue);
      expect(marker.clickable, isFalse);
    });

    test('אותם סוגריים — אין טקסט חלופי לציור', () {
      RaisedMarkers.clearCacheForTesting();
      final marker = RaisedMarkers.extract(
        markCommentaryHeadLetter('(א) טור', _mga),
      ).single;
      expect(marker.text, '(א)');
      expect(marker.paintText, isNull);
    });
  });
}
