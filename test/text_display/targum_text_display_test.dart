import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_text_target.dart';
import 'package:otzaria/text_display/text_display_exports.dart';

const _targum = TextDisplaySlot(
  target: TextTarget.targum,
  view: TextView.pageShape,
  channel: TextChannel.display,
);

TextDisplayPolicy _tanachPolicy() => TextDisplayPolicy(
  general: TextDisplayLayer({
    TextDisplaySlot.root: const TextDisplayPatch(nikud: MarkVisibility.hide),
  }),
  tanach: TextDisplayLayer({
    TextDisplaySlot.root: const TextDisplayPatch(nikud: MarkVisibility.show),
    TextDisplaySlot.commentaryDisplay: const TextDisplayPatch(
      nikud: MarkVisibility.hide,
    ),
  }),
);

Link _link({
  String type = LinkTypes.targum,
  String title = 'אונקלוס',
  BookSource source = BookSource.official,
  int? id = 7,
  int? categoryId = 4,
}) => Link(
  heRef: '$title א',
  index1: 1,
  path2: '$title.txt',
  index2: 1,
  connectionType: type,
  targetSource: source,
  targetBookId: id,
  targetCategoryId: categoryId,
);

void main() {
  test('תרגום יורש מפרשים לפני גוף, בכל ערוץ ותצוגה', () {
    final layer = TextDisplayLayer({
      TextDisplaySlot.root: const TextDisplayPatch(nikud: MarkVisibility.show),
      TextDisplaySlot.commentaryDisplay: const TextDisplayPatch(
        nikud: MarkVisibility.hide,
      ),
    });
    for (final view in TextView.values) {
      for (final channel in TextChannel.values) {
        final slot = TextDisplaySlot(
          target: TextTarget.targum,
          view: view,
          channel: channel,
        );
        expect(
          TextDisplayResolver.resolve(slot: slot, layers: [layer]).removeNikud,
          isTrue,
          reason: slot.key,
        );
      }
    }
  });

  test('חומש ותרגום מנוקדים, בלי לשנות את פרופיל שאר המפרשים', () {
    final policy = _tanachPolicy();
    final layers = [
      TextDisplayLayer({
        _targum: const TextDisplayPatch(nikud: MarkVisibility.show),
      }),
      ...policy.layersFor(isTanach: true),
    ];
    TextDisplayProfile resolve(TextTarget target) => TextDisplayResolver.resolve(
      slot: _targum.copyWith(target: target),
      layers: layers,
    );
    expect(resolve(TextTarget.body).removeNikud, isFalse);
    expect(resolve(TextTarget.targum).removeNikud, isFalse);
    expect(resolve(TextTarget.commentary).removeNikud, isTrue);
    expect(
      TextDisplayResolver.resolve(
        slot: _targum.copyWith(view: TextView.regular),
        layers: layers,
      ).removeNikud,
      isTrue,
    );
  });

  for (final channel in [TextChannel.copy, TextChannel.export]) {
    test('עקיפת $channel מפורשת גוברת על תצוגת התרגום', () {
      final layers = [
        TextDisplayLayer({
          _targum: const TextDisplayPatch(nikud: MarkVisibility.show),
        }),
        TextDisplayLayer({
          _targum.copyWith(
            target: TextTarget.commentary,
            channel: channel,
          ): const TextDisplayPatch(nikud: MarkVisibility.hide),
        }),
      ];
      expect(
        TextDisplayResolver.resolve(slot: _targum, layers: layers).removeNikud,
        isFalse,
      );
      expect(
        TextDisplayResolver.resolve(
          slot: _targum.copyWith(channel: channel),
          layers: layers,
        ).removeNikud,
        isTrue,
      );
    });
  }

  test('בלי הגדרת העתקה התרגום יורש את תצוגתו; שאר השדות יורשים מפרשים', () {
    final layers = [
      TextDisplayLayer({
        _targum: const TextDisplayPatch(nikud: MarkVisibility.show),
        TextDisplaySlot.commentaryDisplay: const TextDisplayPatch(
          nikud: MarkVisibility.hide,
          punctuation: MarkVisibility.hide,
          holyName: HolyNameDisplay.hehApostrophe,
        ),
      }),
    ];
    final profile = TextDisplayResolver.resolve(
      slot: _targum.copyWith(channel: TextChannel.copy),
      layers: layers,
    );
    expect(profile.removeNikud, isFalse);
    expect(profile.removePunctuation, isTrue);
    expect(profile.holyName, HolyNameDisplay.hehApostrophe);
  });

  test('שמירת שכבה מחזירה חריץ תרגום עצמאי וממשיכה לקבל מפתחות ישנים', () {
    final layer = TextDisplayLayer({
      _targum: const TextDisplayPatch(nikud: MarkVisibility.show),
      TextDisplaySlot.commentaryDisplay: const TextDisplayPatch(
        nikud: MarkVisibility.hide,
      ),
    });
    final restored = TextDisplayLayer.fromJson(layer.toJson());
    expect(restored, layer);
    expect(restored.toJson()['targum.pageShape.display'], {'nikud': 'show'});
    expect(
      TextDisplaySlot.fromKey('commentary.regular.display'),
      TextDisplaySlot.commentaryDisplay,
    );
    expect(TextDisplaySlot.fromKey('unknown.pageShape.display'), isNull);
  });

  test('יעד התרגום אינו נוסף ליעדי קיצור כלליים שנשמרו ב־JSON', () {
    final shortcut = DynamicShortcut(
      id: 'copy-commentary',
      key: 'ctrl+c',
      kind: DynamicShortcutKind.copySelectionWith,
      target: TextTarget.commentary,
      change: const DynamicDisplayChange(),
    );
    expect(
      DynamicShortcut.fromJson(shortcut.toJson())?.target,
      TextTarget.commentary,
    );
    final unsupported = {...shortcut.toJson(), 'target': 'targum'};
    expect(
      DynamicShortcut.fromJson(unsupported)?.target,
      TextTarget.body,
      reason: 'ההתנהגות הקיימת של יעד לא מוכר נשמרת',
    );
  });

  group('סיווג טור מתוך מטא־נתונים של הספר שנטען', () {
    late PageShapeCommentaryDisplayRole role;
    late TextBook book;

    setUp(() {
      role = PageShapeCommentaryDisplayRole();
      book = TextBook(id: 7, title: 'אונקלוס', categoryId: 4);
    });

    test('TARGUM מזוהה גם בלי המילה תרגום בכותרת וברישיות שונה', () {
      role.update(book, [_link(type: ' targum ')]);
      expect(role.target, TextTarget.targum);
    });

    test('שם המכיל תרגום אינו הופך COMMENTARY לתרגום', () {
      role.update(TextBook(title: 'פירוש התרגום'), [
        _link(title: 'פירוש התרגום', type: LinkTypes.commentary),
      ]);
      expect(role.target, TextTarget.commentary);
    });

    test('מקור, id, קטגוריה וכותרת שגויים אינם מסווגים ספר אחר', () {
      role.update(book, [
        _link(source: BookSource.attached('other')),
        _link(id: 8),
        _link(categoryId: 5),
        _link(title: 'ספר אחר'),
      ]);
      expect(role.target, TextTarget.commentary);
      role.update(book, [_link()]);
      expect(role.target, TextTarget.targum);
    });

    test('קישורי מקור והפניות אינם מוכיחים תפקיד תרגום', () {
      role.update(book, [
        _link(type: LinkTypes.source),
        _link(type: LinkTypes.reference),
      ]);
      expect(role.target, TextTarget.commentary);
      role.update(book, [_link()]);
      expect(role.target, TextTarget.targum);
    });

    test('סוג תלוי אחר לאותו ספר שומר על ברירת המפרשים גם לאחר פינוי', () {
      role.update(book, [_link()]);
      role.update(book, [_link(type: LinkTypes.commentary)]);
      expect(role.target, TextTarget.commentary);
      role.update(book, [_link()]);
      expect(role.target, TextTarget.commentary);
    });

    test('COMMENTARY של מקור אחר אינו משנה את הספר שבטור', () {
      role.update(book, [
        _link(),
        _link(
          type: LinkTypes.commentary,
          source: BookSource.attached('duplicate'),
        ),
      ]);
      expect(role.target, TextTarget.targum);
    });

    test('פינוי חלון ומופע חדש של אותה זהות משמרים סיווג מאומת', () {
      role.update(book, [_link()]);
      role.update(TextBook(id: 7, title: 'אונקלוס', categoryId: 4), const []);
      expect(role.target, TextTarget.targum);
    });

    test('החלפת מקור או id באותה כותרת מאפסת את הסיווג', () {
      role.update(book, [_link()]);
      final attached = BookSource.attached('new-library');
      role.update(
        TextBook(id: 7, title: 'אונקלוס', categoryId: 4, source: attached),
        const [],
      );
      expect(role.target, TextTarget.commentary);
      role.update(book, [_link()]);
      role.update(TextBook(id: 8, title: 'אונקלוס', categoryId: 4), const []);
      expect(role.target, TextTarget.commentary);
    });

    test('שינוי נתיב, מהדורה ופירוק הספר מאפסים את המטא־נתונים', () {
      role.update(book, [_link()]);
      book.filePath = '/another-edition.txt';
      role.update(book, const []);
      expect(role.target, TextTarget.commentary);
      role.update(book, [_link()]);
      role.update(
        TextBook(
          id: 7,
          title: 'אונקלוס',
          categoryId: 4,
          versionTitle: 'מהדורה אחרת',
        ),
        const [],
      );
      expect(role.target, TextTarget.commentary);
      role.update(book, [_link()]);
      role.update(null, const []);
      expect(role.target, TextTarget.commentary);
    });
  });
}
