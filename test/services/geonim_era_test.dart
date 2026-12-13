import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/services/commentary_service.dart';

LinkGroup _group(String title) => LinkGroup(
  bookTitle: title,
  links: [
    Link(
      heRef: title,
      index1: 1,
      path2: title,
      index2: 1,
      connectionType: 'COMMENTARY',
    ),
  ],
);

void main() {
  setUp(CommentaryService.clearEraCache);
  tearDown(CommentaryService.clearEraCache);

  test('גאונים מזוהים בשם קבוע בין חז"ל לראשונים', () {
    expect(
      CommentaryEra.fromHebrewName('גאונים'),
      CommentaryEra.geonim,
    );
    expect(
      CommentaryEra.geonim.order,
      greaterThan(CommentaryEra.chazal.order),
    );
    expect(
      CommentaryEra.geonim.order,
      lessThan(CommentaryEra.rishonim.order),
    );
    expect(
      CommentaryEra.values.map((era) => era.order).toSet(),
      hasLength(CommentaryEra.values.length),
    );
    expect(CommentaryEra.geonim.linkPanelName, 'גאונים');
    expect(
      CommentaryService.eraChipKey(CommentaryEra.geonim),
      'ERA:GEONIM',
    );
    expect(
      CommentaryService.eraChipKey(CommentaryEra.rishonim),
      'ERA:RISHONIM',
    );
    expect(
      CommentaryEra.fromHebrewName('דור הגאונים'),
      CommentaryEra.other,
    );
  });

  test('קבוצות הקישורים מסודרות לפי הדור והערות נשארות עם הבסיס', () {
    CommentaryService.seedEraCache(const {
      'ברכות': CommentaryEra.chazal,
      'האמונות והדעות': CommentaryEra.geonim,
      'רמב"ם': CommentaryEra.rishonim,
      'דברי גאונים': CommentaryEra.acharonim,
      'הערות על האמונות והדעות': CommentaryEra.modern,
    });
    final sorted = CommentaryService.sortGroupsByEraSync([
      _group('דברי גאונים'),
      _group('רמב"ם'),
      _group('הערות על האמונות והדעות'),
      _group('האמונות והדעות'),
      _group('ברכות'),
    ]);
    expect(sorted.map((group) => group.bookTitle), [
      'ברכות',
      'האמונות והדעות',
      'הערות על האמונות והדעות',
      'רמב"ם',
      'דברי גאונים',
    ]);
  });
}
