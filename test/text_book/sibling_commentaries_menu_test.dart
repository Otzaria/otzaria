import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/text_book/view/sibling_commentaries_menu.dart';

Link _sourceLink({
  int index1 = 5,
  String path2 = 'ברכות',
  int baseProvenance = 0,
  bool? declaredBase,
  BookSource targetSource = BookSource.official,
}) => Link(
  heRef: 'ברכות ד ב',
  index1: index1,
  path2: path2,
  index2: 10,
  connectionType: LinkTypes.source,
  targetCategoryId: 3,
  targetFileType: 'text',
  baseProvenance: baseProvenance,
  declaredBase: declaredBase,
  targetSource: targetSource,
);

Link _commentaryLink(String title) => Link(
  heRef: title,
  index1: 5,
  path2: title,
  index2: 2,
  connectionType: LinkTypes.commentary,
  targetCategoryId: 4,
  targetFileType: 'text',
);

void main() {
  group('SiblingCommentariesController', () {
    test('sourceLinkForLine מאתר את קישור ה-SOURCE של השורה', () {
      final c = SiblingCommentariesController(loadSiblings: (_) async => []);
      final linksByLine = {
        5: [_commentaryLink('רש"י'), _sourceLink()],
      };
      expect(
        c.sourceLinkForLine(linksByLine, 5)?.connectionType,
        LinkTypes.source,
      );
      expect(c.sourceLinkForLine(linksByLine, 6), isNull);
      c.dispose();
    });

    test('sourceLinkForLine מעדיף את יחס הבסיס המוצהר על ציטוט לטרלי', () {
      final c = SiblingCommentariesController(loadSiblings: (_) async => []);
      // סדר הקישורים בשורה אלפביתי לפי path2, ולכן הציטוט הלטרלי קודם.
      final linksByLine = {
        5: [
          _sourceLink(path2: 'אוצר לעזי רש"י'),
          _sourceLink(path2: 'בבא קמא', baseProvenance: 2),
        ],
      };
      expect(c.sourceLinkForLine(linksByLine, 5)?.path2, 'בבא קמא');
      c.dispose();
    });

    test('sourceLinkForLine מעדיף בסיס מוכר ושומר מקור יחיד', () {
      final c = SiblingCommentariesController(loadSiblings: (_) async => []);
      final tur = _sourceLink(path2: 'טור', declaredBase: false);
      final linksByLine = {
        5: [
          _sourceLink(path2: 'שו"ת מהרי"ק', declaredBase: false),
          _sourceLink(path2: 'טור', declaredBase: true),
        ],
        6: [tur],
      };
      expect(c.sourceLinkForLine(linksByLine, 5)?.path2, 'טור');
      expect(c.sourceLinkForLine(linksByLine, 6), same(tur));
      final preferred = _sourceLink(path2: 'שולחן ערוך', declaredBase: true);
      expect(
        c.sourceLinkForLine(linksByLine, 6, queriedLinks: [preferred]),
        same(preferred),
      );
      c.dispose();
    });

    test('sourceLinkForLine שומר על הראשון כשה-provenance שווה', () {
      final c = SiblingCommentariesController(loadSiblings: (_) async => []);
      final linksByLine = {
        5: [
          _sourceLink(path2: 'ברכות', baseProvenance: 2),
          _sourceLink(path2: 'שבת', baseProvenance: 2),
        ],
      };
      expect(c.sourceLinkForLine(linksByLine, 5)?.path2, 'ברכות');
      c.dispose();
    });

    test('sourceLinkForLine מחזיר null כשבשורה אין קישור SOURCE', () {
      final c = SiblingCommentariesController(loadSiblings: (_) async => []);
      final linksByLine = {
        5: [_commentaryLink('רש"י')],
      };
      expect(c.sourceLinkForLine(linksByLine, 5), isNull);
      c.dispose();
    });

    test('buildEntry מחזיר null כשאין קישור מקור', () {
      final c = SiblingCommentariesController(loadSiblings: (_) async => []);
      expect(
        c.buildEntry(sourceLink: null, onNavigate: (_) {}),
        isNull,
      );
      c.dispose();
    });

    test('מעבר למקור מנווט ומציג תצוגה מקדימה בריחוף', () {
      final c = SiblingCommentariesController(loadSiblings: (_) async => []);
      expect(
        c.buildSourceEntries(
          linksByLine: const {},
          lineIndex: 5,
          onNavigate: (_) {},
        ),
        isEmpty,
      );
      Link? navigated;
      final resolved = <Link>[];
      final source = _sourceLink();
      final entry = c
          .buildSourceEntries(
            linksByLine: {
              5: [source],
            },
            lineIndex: 5,
            onNavigate: (link) => navigated = link,
            onSourceResolved: resolved.add,
          )
          .first;
      expect(resolved, [source]);
      expect(entry.label, 'מעבר למקור: ${source.fallbackDisplayReference}');
      expect(entry.hoverPreviewBuilder, isNotNull);
      expect(entry.childrenBuilder, isNull);
      entry.onTap!();
      expect(navigated, same(source));
      c.dispose();
    });

    for (final invalidate in ['none', 'clear', 'dispose']) {
      test('מקור מאוחר משתף את זהותו רק כשהפריט תקף: $invalidate', () async {
        final c = SiblingCommentariesController(loadSiblings: (_) async => []);
        final pending = Completer<List<Link>?>();
        final resolved = <Link>[];
        final entries = c.buildSourceEntries(
          linksByLine: {
            6: [_sourceLink(index1: 6, path2: 'מקור מאוחר')],
          },
          lineIndex: 4,
          lastLineIndex: 6,
          pendingLinks: pending.future,
          onNavigate: (_) {},
          onSourceResolved: resolved.add,
        );
        expect(resolved, isEmpty);
        if (invalidate == 'clear') c.clear();
        if (invalidate == 'dispose') c.dispose();
        final selected = _sourceLink(path2: 'מקור מוצהר', baseProvenance: 2);
        pending.complete([_sourceLink(), selected]);
        final result = await entries.first.deferredEntry;
        final siblings = await entries.last.deferredEntry;
        if (invalidate == 'none') {
          expect(result!.label, contains('מקור מוצהר'));
          expect(siblings!.label, contains('מקור מוצהר'));
          expect(resolved, [selected]);
        } else {
          expect(result, isNull);
          expect(siblings, isNull);
          expect(resolved, isEmpty);
        }
        if (invalidate != 'dispose') c.dispose();
      });
    }

    test('תוצאת אחים שייכת למקור גם כשהשאילתה משלימה מאגר אחר', () async {
      final official = _sourceLink(index1: 6);
      final attached = _sourceLink(
        index1: 5,
        targetSource: BookSource.attached('extra'),
      );
      final requests = <Link>[];
      final c = SiblingCommentariesController(
        loadSiblings: (link) async {
          requests.add(link);
          return [
            _commentaryLink(
              link.targetSource.isAttached ? 'מפרש מצורף' : 'מפרש רשמי',
            ),
          ];
        },
      );
      addTearDown(c.dispose);

      for (final expected in [official, attached]) {
        final entries = c.buildSourceEntries(
          linksByLine: {
            6: [official],
          },
          lineIndex: 4,
          lastLineIndex: 6,
          pendingLinks: Future.value(expected == official ? null : [attached]),
          onNavigate: (_) {},
        );
        final siblings = (await entries.last.deferredEntry)!;
        final children = siblings.childrenBuilder!;
        final refreshed = c.buildEntry(
          sourceLink: expected,
          onNavigate: (_) {},
        )!;
        children();
        refreshed.childrenBuilder!();
        await Future<void>.delayed(Duration.zero);
        expect(
          children().single.label,
          expected == official ? 'מפרש רשמי' : 'מפרש מצורף',
        );
      }
      expect(requests, [official, attached]);
    });

    test('buildEntry בונה תווית "מפרשים נוספים על ..." עם תת-תפריט', () {
      final c = SiblingCommentariesController(loadSiblings: (_) async => []);
      final entry = c.buildEntry(
        sourceLink: _sourceLink(),
        onNavigate: (_) {},
      );
      expect(entry, isNotNull);
      expect(entry!.label, startsWith('מפרשים נוספים על'));
      expect(entry.childrenBuilder, isNotNull);
      expect(entry.childrenRefreshStream, isNotNull);
      c.dispose();
    });

    test(
      'childrenBuilder: placeholder בטעינה, ואז המפרשים (בלי טעינה כפולה)',
      () async {
        var loadCount = 0;
        final c = SiblingCommentariesController(
          loadSiblings: (_) async {
            loadCount++;
            return [_commentaryLink('ריטב"א'), _commentaryLink('רא"ש')];
          },
        );
        final entry = c.buildEntry(
          sourceLink: _sourceLink(),
          onNavigate: (_) {},
        )!;

        final loading = entry.childrenBuilder!();
        expect(loading.length, 1);
        expect(loading.first.enabled, isFalse);

        await Future<void>.delayed(const Duration(milliseconds: 10));

        final loaded = entry.childrenBuilder!();
        expect(loaded.length, 2);
        expect(loadCount, 1);
        c.dispose();
      },
    );

    test('childrenBuilder מציג "אין מפרשים נוספים" כשאין תוצאות', () async {
      final c = SiblingCommentariesController(loadSiblings: (_) async => []);
      final entry = c.buildEntry(
        sourceLink: _sourceLink(),
        onNavigate: (_) {},
      )!;

      entry.childrenBuilder!();
      await Future<void>.delayed(const Duration(milliseconds: 10));

      final result = entry.childrenBuilder!();
      expect(result.length, 1);
      expect(result.first.label, 'אין מפרשים נוספים');
      expect(result.first.enabled, isFalse);
      c.dispose();
    });

    test('טעינה שהתחילה לפני clear() לא כותבת תוצאות ישנות למטמון', () async {
      final gate = Completer<List<Link>>();
      var loadCount = 0;
      final c = SiblingCommentariesController(
        loadSiblings: (_) {
          loadCount++;
          return gate.future;
        },
      );
      final source = _sourceLink();
      final entry = c.buildEntry(sourceLink: source, onNavigate: (_) {})!;

      entry.childrenBuilder!(); // מתחיל טעינה (Future תלוי)
      c.clear(); // מעבר ספר באמצע הטעינה
      gate.complete([_commentaryLink('ריטב"א')]); // הטעינה הישנה מסתיימת
      await Future<void>.delayed(const Duration(milliseconds: 10));

      // הקריאה הבאה מתחילה טעינה חדשה (המטמון לא זוהם ע"י התוצאה הישנה).
      expect(entry.childrenBuilder!(), isEmpty);
      expect(loadCount, 1);
      final freshEntry = c.buildEntry(sourceLink: source, onNavigate: (_) {})!;
      final result = freshEntry.childrenBuilder!();
      expect(result.length, 1);
      expect(result.first.enabled, isFalse); // "טוען מפרשים…"
      expect(loadCount, 2);
      c.dispose();
    });

    test('clear מנקה את המטמון וגורם לטעינה מחדש', () async {
      var loadCount = 0;
      final c = SiblingCommentariesController(
        loadSiblings: (_) async {
          loadCount++;
          return [_commentaryLink('ריטב"א')];
        },
      );
      final entry = c.buildEntry(
        sourceLink: _sourceLink(),
        onNavigate: (_) {},
      )!;

      entry.childrenBuilder!();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(loadCount, 1);

      c.clear();
      expect(entry.childrenBuilder!(), isEmpty);
      final freshEntry = c.buildEntry(
        sourceLink: _sourceLink(),
        onNavigate: (_) {},
      )!;
      freshEntry.childrenBuilder!();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(loadCount, 2);
      c.dispose();
    });
    test(
      'הצג את כל המפרשים: פותח את המקור עם כל המפרשים הנוספים (issue #4993)',
      () async {
        final c = SiblingCommentariesController(
          loadSiblings: (_) async => [
            _commentaryLink('ריטב"א'),
            _commentaryLink('רא"ש'),
            _commentaryLink('ריטב"א'),
          ],
        );
        Link? openedSource;
        List<String>? openedCommentators;
        final source = _sourceLink();
        final entry = c.buildEntry(
          sourceLink: source,
          onNavigate: (_) {},
          onOpenAll: (link, commentators) {
            openedSource = link;
            openedCommentators = commentators;
          },
        )!;

        entry.childrenBuilder!();
        await Future<void>.delayed(const Duration(milliseconds: 10));

        final loaded = entry.childrenBuilder!();
        expect(loaded.first.label, 'הצג את כל המפרשים');
        loaded.first.onTap!();
        expect(openedSource, same(source));
        expect(openedCommentators, ['ריטב"א', 'רא"ש']);
        c.dispose();
      },
    );
  });
}
