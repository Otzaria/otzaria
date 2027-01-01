part of 'attached_external_links_test.dart';

void _forwardDirectionTests() {
  group('כיוון ישיר — קורא ספר מהמסד המצורף', () {
    test('heRef גובר על מספר השורה, ומספר השורה משמש כשאין heRef', () async {
      final library = await attach(
        attachedDb(
          'ext',
          rows: [
            // מספר השורה שגוי בכוונה — ה-heRef קובע.
            _row(0, targetRef: officialRef(1), targetLineIndex: 0),
            _row(1, targetSource: null, targetLineIndex: 2),
          ],
        ),
      );
      final book = await bookOf(
        BookSource.attached(library.slug),
        _commentaryTitle,
      );

      final external = await externalIn(book);
      expect(
        [for (final l in external) (l.index1, l.index2, l.path2)],
        [
          (1, 2, SeforimFixtureIds.bereshitTitle),
          (2, 3, SeforimFixtureIds.bereshitTitle),
        ],
      );
      expect(external.every((l) => l.targetSource.isOfficial), isTrue);
      expect(external.first.heRef, officialRef(1));
      expect(external.first.targetCategoryId, isNotNull);
    });

    test('חלון ישיר שומר על הסדר ועל כל הקישורים בגבולות', () async {
      final library = await attach(
        attachedDb(
          'range',
          rows: [
            _row(4, targetLineIndex: 0),
            _row(2, targetLineIndex: 1),
            _row(0, targetLineIndex: 0),
            _row(3, targetLineIndex: 2),
            _row(2, targetLineIndex: 0),
          ],
        ),
      );

      Future<List<Link>> window(int start, int end) => links.linksInRange(
        title: _commentaryTitle,
        categoryId: null,
        source: BookSource.attached(library.slug),
        startLineIndex: start,
        endLineIndex: end,
      );

      final all = await window(0, 4);
      expect(all.map((link) => link.index1), [1, 3, 3, 4, 5]);
      final middle = await window(2, 3);
      expect(
        middle.map((link) => (link.index1, link.index2)),
        all.skip(1).take(3).map((link) => (link.index1, link.index2)),
      );
      final singleLine = await window(2, 2);
      expect(singleLine.map((link) => link.index2), unorderedEquals([1, 2]));
      expect(await window(1, 1), isEmpty);
      expect(await window(5, 7), isEmpty);
      expect(await window(3, 2), isEmpty);
    });

    test('יעד שלא נפתר נשמט בשקט', () async {
      final library = await attach(
        attachedDb(
          'ext',
          rows: [
            _row(0, targetTitle: 'no such book', targetLineIndex: 0),
            _row(0, targetLineIndex: 99),
            _row(1, targetSource: 'no-such-library', targetLineIndex: 0),
          ],
        ),
      );
      final book = await bookOf(
        BookSource.attached(library.slug),
        _commentaryTitle,
      );
      expect(await externalIn(book), isEmpty);
    });

    test('מסד בלי טבלת external_link — אין קישורים ואין אינדקס', () async {
      final library = await attach(attachedDb('plain'));
      expect(
        library.capabilities,
        isNot(contains(AttachedLibraryCapability.externalLinks)),
      );
      final book = await bookOf(
        BookSource.attached(library.slug),
        _commentaryTitle,
      );
      expect(await externalIn(book), isEmpty);
      expect(await links.sync(), isEmpty);
      final official = await bookOf(
        BookSource.official,
        SeforimFixtureIds.bereshitTitle,
      );
      expect(await externalIn(official), isEmpty);
    });
  });

  group('מפרש ממסד מצורף כמפרש ברירת מחדל של ספר רשמי', () {
    const bereshit = SeforimFixtureIds.bereshitTitle;

    /// מסד ששני ספריו ([_commentaryTitle] = 2, [baseTitle] = 1) מקושרים
    /// לבראשית הרשמי, אלא אם [linked] מצמצם.
    String commentatorsDb(
      String name, {
      String baseTitle = _baseTitle,
      Set<int> linked = const {
        SeforimFixtureIds.rashiId,
        SeforimFixtureIds.bereshitId,
      },
      required List<(String?, String, int, String, int)> defaults,
    }) {
      final path = attachedDb(name);
      final db = sqlite3.sqlite3.open(path);
      db.execute('UPDATE book SET title = ? WHERE id = ?', [
        baseTitle,
        SeforimFixtureIds.bereshitId,
      ]);
      db.close();
      SeforimFixtureDb.addExternalLinks(path, [
        for (final id in linked)
          (
            sourceBookId: id,
            sourceLineIndex: 0,
            targetSource: 'official',
            targetTitle: bereshit,
            targetRef: null,
            targetLineIndex: 1,
            connectionType: 'SOURCE',
          ),
      ]);
      SeforimFixtureDb.addExternalDefaultCommentators(path, defaults);
      return path;
    }

    Future<
      ({
        List<({String title, int position})> commentators,
        List<String> targums,
      })
    >
    officialDefaults() async {
      await links.sync();
      return DefaultCommentators.fetchDefaults(
        await bookOf(BookSource.official, bereshit),
      );
    }

    test('אחרי מפרשי הספר עצמו, לפי עדיפות המסד ואז position', () async {
      await attach(
        commentatorsDb(
          'first',
          defaults: [
            ('official', bereshit, SeforimFixtureIds.rashiId, 'commentator', 5),
            (
              'official',
              bereshit,
              SeforimFixtureIds.bereshitId,
              'commentator',
              1,
            ),
          ],
        ),
      );
      final second = commentatorsDb(
        'second',
        baseTitle: 'ספר ג',
        linked: const {SeforimFixtureIds.bereshitId},
        defaults: [
          (
            'official',
            bereshit,
            SeforimFixtureIds.bereshitId,
            'commentator',
            0,
          ),
        ],
      );
      final db = sqlite3.sqlite3.open(second);
      db.execute('UPDATE book SET title = ? WHERE id = ?', [
        'ספר ד',
        SeforimFixtureIds.rashiId,
      ]);
      db.close();
      await attach(second);

      final defaults = await officialDefaults();
      expect(defaults.commentators, [
        (title: SeforimFixtureIds.rashiTitle, position: 1),
        (title: _baseTitle, position: 2),
        (title: _commentaryTitle, position: 3),
        (title: 'ספר ג', position: 4),
      ]);
      expect(defaults.targums, isEmpty);
    });

    test('ספר שאינו מקושר לספר היעד — מתעלמים בשקט', () async {
      await attach(
        commentatorsDb(
          'partial',
          linked: const {SeforimFixtureIds.rashiId},
          defaults: [
            (
              'official',
              bereshit,
              SeforimFixtureIds.bereshitId,
              'commentator',
              0,
            ),
            ('official', bereshit, SeforimFixtureIds.rashiId, 'commentator', 1),
          ],
        ),
      );
      final defaults = await officialDefaults();
      expect(defaults.commentators.map((c) => c.title), [
        SeforimFixtureIds.rashiTitle,
        _commentaryTitle,
      ]);
    });

    test('מפרש ברירת מחדל מסווג לפי דור המסד המצורף', () async {
      final path = commentatorsDb(
        'same-title',
        baseTitle: bereshit,
        defaults: [
          (
            'official',
            bereshit,
            SeforimFixtureIds.bereshitId,
            'commentator',
            0,
          ),
        ],
      );
      final db = sqlite3.sqlite3.open(path);
      db.execute("UPDATE generation SET name = 'גאונים'");
      db.execute('INSERT INTO book_generation VALUES (?, 1)', [
        SeforimFixtureIds.bereshitId,
      ]);
      db.close();
      await attach(path);

      final duplicate = commentatorsDb(
        'duplicate-default',
        baseTitle: SeforimFixtureIds.rashiTitle,
        defaults: [
          (
            'official',
            bereshit,
            SeforimFixtureIds.bereshitId,
            'commentator',
            0,
          ),
        ],
      );
      final other = sqlite3.sqlite3.open(duplicate);
      other.execute("UPDATE generation SET name = 'תורה שבכתב'");
      other.execute('INSERT INTO book_generation VALUES (?, 1)', [
        SeforimFixtureIds.bereshitId,
      ]);
      other.close();
      final duplicateLibrary = await attach(duplicate);

      final defaults = await officialDefaults();
      expect(defaults.commentators.map((c) => c.title), [
        SeforimFixtureIds.rashiTitle,
        bereshit,
      ]);
      expect(
        (await links.commentatorSources(
          title: bereshit,
          categoryId: SeforimFixtureIds.torahCategoryId,
          source: BookSource.official,
        ))[SeforimFixtureIds.rashiTitle],
        BookSource.attached(duplicateLibrary.slug),
      );
      expect(
        await DefaultCommentators.getBaseCommentators(
          await bookOf(BookSource.official, bereshit),
        ),
        [bereshit, SeforimFixtureIds.rashiTitle],
      );
    });

    test('targum, targetSource ריק ומקור יעד אחר', () async {
      await attach(
        commentatorsDb(
          'targums',
          defaults: [
            (null, bereshit, SeforimFixtureIds.rashiId, 'targum', 0),
            ('other.db', bereshit, SeforimFixtureIds.bereshitId, 'targum', 1),
          ],
        ),
      );
      final defaults = await officialDefaults();
      expect(defaults.commentators.map((c) => c.title), [
        SeforimFixtureIds.rashiTitle,
      ]);
      expect(defaults.targums, [_commentaryTitle]);
      expect(
        await DefaultCommentators.getBaseCommentators(
          await bookOf(BookSource.official, bereshit),
        ),
        [SeforimFixtureIds.rashiTitle, _commentaryTitle],
      );
    });
  });
}
