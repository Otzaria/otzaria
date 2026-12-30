import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/book_common/repository/book_chronology_repository.dart';
import 'package:otzaria/services/commentary_service.dart';

/// issue #8012: בתפריט "מפרשים נוספים" המפרשים בתוך דור היו לפי האלפבית,
/// ולכן "פסקי תוספות" לפני "תוספות" ורש"י כמעט בסוף.
///
/// המזהים, הכותרות והשנים הם נתוני אמת: seforim.db ספרייה 44, ושנות הפטירה
/// מחבילת הביוגרפיות (author_biographies.json + biographies-app.json.gz)
/// כפי ש-[BookChronologyRepository] מחשב אותן.
const _years = <int, int>{
  2460: 1103, // רי"ף ברכות
  2182: 1105, // רש"י על ברכות
  2418: 1263, // רבנו יונה על ברכות
  2480: 1310, // רשב״א על ברכות
  2051: 1327, // פסקי הרא"ש על ברכות
  2694: 1756, // פני יהושע על ברכות
  2630: 1837, // גליון הש"ס על ברכות
};

Link _link(int bookId, String title, {int index2 = 1}) => Link(
  heRef: title,
  index1: 1,
  path2: '/books/$title.txt',
  index2: index2,
  connectionType: 'commentary',
  targetBookId: bookId,
);

final _rif = _link(2460, 'רי"ף ברכות');
final _rashi = _link(2182, 'רש"י על ברכות');
final _rabbeinuYona = _link(2418, 'רבנו יונה על ברכות');
final _rashba = _link(2480, 'רשב״א על ברכות');
final _piskeiHarosh = _link(2051, 'פסקי הרא"ש על ברכות');
final _tosafot = _link(1927, 'תוספות על ברכות'); // "בעלי התוספות": אין שנה
final _piskeiTosafot = _link(2080, 'פסקי תוספות על ברכות'); // אין מחבר
final _pneiYehoshua = _link(2694, 'פני יהושע על ברכות');
final _gilyon = _link(2630, 'גליון הש"ס על ברכות');

List<String> _titles(List<Link> links) => [for (final l in links) l.heRef];

void main() {
  setUp(() {
    CommentaryService.clearEraCache();
    CommentaryService.seedEraCache({
      for (final l in [
        _rif,
        _rashi,
        _rabbeinuYona,
        _rashba,
        _piskeiHarosh,
        _tosafot,
        _piskeiTosafot,
      ])
        l.heRef: CommentaryEra.rishonim,
      _pneiYehoshua.heRef: CommentaryEra.acharonim,
      _gilyon.heRef: CommentaryEra.acharonim,
    });
    CommentaryService.deathYearOfBookId = (id) => _years[id];
    CommentaryService.warmUpDeathYears = () async {};
  });
  final originalWarmUp = CommentaryService.warmUpDeathYears;
  tearDown(() {
    CommentaryService.deathYearOfBookId =
        BookChronologyRepository.instance.cachedDeathYearById;
    CommentaryService.warmUpDeathYears = originalWarmUp;
    CommentaryService.clearEraCache();
  });

  test('בתוך דור: לפי שנת הפטירה, ו"פסקי תוספות" מיד אחרי "תוספות"', () async {
    final sorted = await CommentaryService.sortLinksByEra([
      _gilyon,
      _piskeiTosafot,
      _piskeiHarosh,
      _rashba,
      _tosafot,
      _rashi,
      _pneiYehoshua,
      _rabbeinuYona,
      _rif,
    ]);

    expect(_titles(sorted), [
      'רי"ף ברכות',
      'רש"י על ברכות',
      'רבנו יונה על ברכות',
      'רשב״א על ברכות',
      'פסקי הרא"ש על ברכות',
      // בלי שנה: בסוף הדור לפי האלפבית, וספר שנקרא על שם ספר שברשימה מיד אחריו.
      'תוספות על ברכות',
      'פסקי תוספות על ברכות',
      'פני יהושע על ברכות',
      'גליון הש"ס על ברכות',
    ]);
  });

  test('בלי שנים בכלל: הסדר האלפביתי של היום', () async {
    CommentaryService.deathYearOfBookId = (_) => null;

    final sorted = await CommentaryService.sortLinksByEra([
      _rashi,
      _rif,
      _rashba,
      _rabbeinuYona,
    ]);

    expect(_titles(sorted), [
      'רבנו יונה על ברכות',
      'רי"ף ברכות',
      'רש"י על ברכות',
      'רשב״א על ברכות',
    ]);
  });

  test('תורה שבכתב וחז"ל נשארים בסדר של היום', () async {
    final genesis = _link(1, 'בראשית');
    final shemot = _link(2, 'שמות');
    CommentaryService.seedEraCache({
      'בראשית': CommentaryEra.torahShebichtav,
      'שמות': CommentaryEra.torahShebichtav,
    });
    // שנה מדומה רק כדי לוודא שאינה משפיעה בדור הזה.
    CommentaryService.deathYearOfBookId = (id) => id == 2 ? 1 : 2;

    final sorted = await CommentaryService.sortLinksByEra([shemot, genesis]);

    expect(_titles(sorted), ['בראשית', 'שמות']);
  });

  test('אותו ספר: סדר הקטעים נשמר', () async {
    final a = _link(2182, 'רש"י על ברכות', index2: 7);
    final b = _link(2182, 'רש"י על ברכות', index2: 3);

    final sorted = await CommentaryService.sortLinksByEra([a, _rif, b]);

    expect([for (final l in sorted) l.index2], [1, 3, 7]);
  });

  test(
    '"מפרשים נוספים" (המיון האסינכרוני) ממתין לטעינת השנים לפני המיון',
    () async {
      var loaded = false;
      CommentaryService.warmUpDeathYears = () async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        loaded = true;
      };
      CommentaryService.deathYearOfBookId = (id) => loaded ? _years[id] : null;

      final sorted = await CommentaryService.sortLinksByEra([
        _rashba,
        _rashi,
        _rabbeinuYona,
        _rif,
      ]);

      expect(_titles(sorted), [
        'רי"ף ברכות',
        'רש"י על ברכות',
        'רבנו יונה על ברכות',
        'רשב״א על ברכות',
      ]);
    },
  );

  test(
    'כשל בטעינת השנים (אין קטלוג): המיון האסינכרוני נשאר אלפביתי ואינו נכשל',
    () async {
      CommentaryService.warmUpDeathYears = () async =>
          throw StateError('no catalog');
      CommentaryService.deathYearOfBookId = (_) => null;

      final sorted = await CommentaryService.sortLinksByEra([
        _rashi,
        _rif,
        _rashba,
        _rabbeinuYona,
      ]);

      expect(_titles(sorted), [
        'רבנו יונה על ברכות',
        'רי"ף ברכות',
        'רש"י על ברכות',
        'רשב״א על ברכות',
      ]);
    },
  );

  test('סדר מלא ועקבי: כל סידור של אותה רשימה ממוין לאותה תוצאה', () async {
    final notesOnRashi = _link(9001, 'הערות על רש"י על ברכות');
    final notesOnTosafot = _link(9002, 'הערות על תוספות על ברכות');
    CommentaryService.seedEraCache({
      notesOnRashi.heRef: CommentaryEra.acharonim,
      notesOnTosafot.heRef: CommentaryEra.acharonim,
    });
    final links = [
      _rif,
      _link(2460, 'רי"ף ברכות', index2: 5),
      _rashi,
      _link(2182, 'רש"י על ברכות', index2: 9),
      _rabbeinuYona,
      _rashba,
      _piskeiHarosh,
      _tosafot,
      _link(1927, 'תוספות על ברכות', index2: 4),
      _piskeiTosafot,
      _pneiYehoshua,
      _gilyon,
      notesOnRashi,
      notesOnTosafot,
    ];
    String key(List<Link> sorted) =>
        [for (final l in sorted) '${l.heRef}#${l.index2}'].join('|');

    final expected = key(await CommentaryService.sortLinksByEra(links));
    final random = Random(8012);
    for (var i = 0; i < 300; i++) {
      final shuffled = [...links]..shuffle(random);
      expect(key(await CommentaryService.sortLinksByEra(shuffled)), expected);
    }
    // הערות על ספר מיד אחרי הספר, גם כשלספר אין שנה.
    final titles = _titles(await CommentaryService.sortLinksByEra(links));
    expect(
      titles.indexOf(notesOnRashi.heRef),
      titles.lastIndexOf('רש"י על ברכות') + 1,
    );
    expect(
      titles.indexOf(notesOnTosafot.heRef),
      titles.lastIndexOf('תוספות על ברכות') + 1,
    );
  });
  test('מיון סינכרוני של הפניות אינו מחכה לשנים ואינו משנה סדר אלפביתי', () {
    var reads = 0;
    CommentaryService.deathYearOfBookId = (id) {
      reads++;
      return _years[id];
    };
    final links = CommentaryService.sortLinksByEraSync([_rashi, _rabbeinuYona]);
    expect(_titles(links), [_rabbeinuYona.heRef, _rashi.heRef]);
    expect(reads, 0);
  });

  test('מפרש בשם זהה במסד מצורף אינו מקבל שנה מספר רשמי', () async {
    final copy = Link(
      heRef: _rashi.heRef,
      path2: _rashi.path2,
      index1: 1,
      index2: 8,
      connectionType: 'commentary',
      targetSource: BookSource.attached('copy'),
      targetBookId: 2182,
    );
    final sorted = await CommentaryService.sortLinksByEra([
      _rashi,
      copy,
      _rashba,
    ]);
    expect(sorted.first, _rashba);
  });

  test('פסקי ספר בתורה שבכתב אינו משנה את הסדר', () async {
    final base = _link(9991, 'שמות');
    final psak = _link(9992, 'פסקי שמות');
    CommentaryService.seedEraCache({
      base.heRef: CommentaryEra.torahShebichtav,
      psak.heRef: CommentaryEra.torahShebichtav,
    });
    expect(await CommentaryService.sortLinksByEra([base, psak]), [psak, base]);
  });
}
