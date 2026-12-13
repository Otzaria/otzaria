import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/attached_libraries/models/attached_library.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/book_common/utils/commentator_search_index.dart';
import 'package:otzaria/data/cache/acronyms_cache.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/links.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../helpers/seforim_fixture_db.dart';

void main() {
  const titles = [
    'רש"י על בבא קמא',
    'רבינו חננאל על בבא קמא',
    'תוספות על בבא קמא',
    'קצות החושן',
  ];

  // כינויים מילוליים כפי שמגיעים מטבלת book_acronym, כבר מנורמלים.
  const aliases = {
    'רבינו חננאל על בבא קמא': ['רח', 'רח בק', 'רבינו חננאל בק'],
  };

  final index = CommentatorSearchIndex(
    titles,
    aliasesOf: (title) => [aliases[title] ?? const []],
  );

  test('שאילתה ריקה או בלי אותיות — אין סינון', () {
    expect(index.match(''), isNull);
    expect(index.match('   '), isNull);
    expect(index.match('"'), isNull);
  });

  test('גרשיים בשאילתה ובשם המפרש אינם משפיעים', () {
    expect(index.match('רשי'), {'רש"י על בבא קמא'});
    expect(index.match('רש"י'), {'רש"י על בבא קמא'});
  });

  test('טעות באות אחת במילה ארוכה עדיין מתאימה', () {
    expect(index.match('החושם'), {'קצות החושן'});
    expect(index.match('חננל'), {'רבינו חננאל על בבא קמא'});
  });

  test('מילים בכל סדר, גם כשחסרה מילת הקישור', () {
    expect(index.match('בבא קמא רשי'), {'רש"י על בבא קמא'});
  });

  test('כינוי מהמאגר מתאים למפרש', () {
    expect(index.match('ר"ח'), {'רבינו חננאל על בבא קמא'});
    expect(index.match('ר"ח ב"ק'), {'רבינו חננאל על בבא קמא'});
  });

  test('כינוי שנגזר מהכותרת מתאים גם בלי רשומה במסד', () {
    final acronyms = AcronymsCache.instance..setAcronymsForTesting(const {});
    addTearDown(acronyms.clear);
    final derived = CommentatorSearchIndex.forGroups(
      const [
        CommentatorGroup(
          title: 'ראשונים',
          commentators: ['רמב"ם על משנה ברכות', 'רש"י על ברכות'],
        ),
      ],
      acronyms: acronyms,
    );
    expect(derived.match('פיהמ ברכות'), {'רמב"ם על משנה ברכות'});
  });

  test(
    'כותרת ומזהה זהים במסדים שונים מקבלים רק כינויי יעדים מקושרים',
    () async {
      const title = SeforimFixtureIds.rashiTitle;
      const id = SeforimFixtureIds.rashiId;
      final attached = BookSource.attached('linked');
      final directory = await Directory.systemTemp.createTemp(
        'commentator-aliases',
      );
      addTearDown(() => directory.delete(recursive: true));
      final path = SeforimFixtureDb.create(
        directory,
        SeforimFixtureVariant.full,
      );
      final db = sqlite3.open(path);
      db.execute('INSERT INTO book_acronym VALUES (?, ?)', [id, 'כנפיים']);
      db.close();
      final previous = AttachedLibraryRegistry.instance;
      final registry = AttachedLibraryRegistry(idleTimeout: null)
        ..update([
          AttachedLibrary(
            slug: 'linked',
            displayName: 'Linked',
            path: path,
            addedAt: DateTime(2026),
          ),
        ]);
      AttachedLibraryRegistry.instance = registry;
      addTearDown(() async {
        AttachedLibraryRegistry.instance = previous;
        await registry.closeAll();
      });
      final cache = AcronymsCache.instance;
      addTearDown(cache.clear);
      cache.setAcronymsForTesting(
        {
          id: ['מפתחות'],
        },
        titlesByBookId: {id: title},
      );
      await cache.warmUpAttached();

      CommentatorSearchIndex linkedTo(Set<LinkTargetIdentity> targets) =>
          CommentatorSearchIndex.forGroups([
            CommentatorGroup(
              title: 'ראשונים',
              commentators: const [title],
              targetsByTitle: {title: targets},
            ),
          ], acronyms: cache);

      final attachedOnly = linkedTo({(source: attached, bookId: id)});
      expect(attachedOnly.match('כנפיים'), {title});
      expect(attachedOnly.match('מפתחות'), isEmpty);
      final both = linkedTo({
        (source: attached, bookId: id),
        (source: BookSource.official, bookId: id),
      });
      expect(both.match('כנפיים'), {title});
      expect(both.match('מפתחות'), {title});
      expect(both.match('כנפיים מפתחות'), isEmpty);

      final replacement = sqlite3.open(path);
      replacement.execute('UPDATE book SET title = ? WHERE id = ?', [
        'ספר אחר',
        id,
      ]);
      replacement.close();
      cache.clearAttached();
      await cache.warmUpAttached();
      final replaced = linkedTo({(source: attached, bookId: id)});
      expect(replaced.match('כנפיים'), isEmpty);
      expect(replaced.match(title), {title});
    },
  );

  test('שם שאינו קיים לא מתאים לאף מפרש', () {
    expect(index.match('אבן עזרא'), isEmpty);
  });
}
