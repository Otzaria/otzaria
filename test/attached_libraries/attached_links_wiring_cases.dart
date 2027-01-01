part of 'attached_external_links_test.dart';

void _wiringTests() {
  group('חיווט לסיכומים, למפרשים בטווח ולמפרשים נוספים', () {
    test('כיוון הפוך — סיכום, מפרשים בטווח ומפרשים נוספים', () async {
      final library = await attach(
        attachedDb(
          'ext',
          rows: [
            _row(0, targetRef: officialRef(1)),
            _row(1, targetLineIndex: 2),
          ],
        ),
      );
      await links.sync();
      final book = await bookOf(
        BookSource.official,
        SeforimFixtureIds.bereshitTitle,
      );
      final source = BookSource.attached(library.slug);

      final summary = await provider.getBookLinkTargetsSummary(
        book.title,
        book.categoryId!,
      );
      final entry = summary!.targets.singleWhere(
        (t) => t.targetTitle == _commentaryTitle,
      );
      expect(entry.linkCount, 2);
      expect(entry.targetSource, source);
      expect(summary.maxSourceLine, greaterThanOrEqualTo(3));

      final repository = TextBookRepository(
        fileSystem: FileSystemData.instance,
      );
      final inRange = await repository.getCommentatorsInLineRange(
        book,
        startLine: 0,
        endLine: 5,
      );
      expect(inRange.map((c) => c.title), contains(_commentaryTitle));

      final siblings = await repository.getSiblingCommentaries(
        sourceBookTitle: book.title,
        sourceCategoryId: book.categoryId,
        sourceLineIndex: 1,
        currentBookTitle: 'no such book',
        currentCategoryId: null,
      );
      expect(
        siblings.where((l) => l.path2 == _commentaryTitle).single.targetSource,
        source,
      );
    });

    test('כיוון ישיר — סיכום, ויעד מסומן במקור שלו', () async {
      final library = await attach(
        attachedDb('ext', rows: [_row(0, targetLineIndex: 1)]),
      );
      final book = await bookOf(
        BookSource.attached(library.slug),
        _commentaryTitle,
      );
      final summary = await provider.getBookLinkTargetsSummary(
        book.title,
        book.categoryId!,
        source: book.source,
      );
      final entry = summary!.targets.singleWhere(
        (t) => t.targetSource == BookSource.official,
      );
      expect(entry.targetTitle, SeforimFixtureIds.bereshitTitle);
      expect(entry.linkCount, 1);
    });

    test('targetSource מנורמל כמו ה-slug של המסד', () async {
      final target = await attach(attachedDb('ext'));
      final library = await attach(
        attachedDb(
          'src',
          rows: [
            _row(
              0,
              targetSource: 'EXT!',
              targetTitle: _baseTitle,
              targetLineIndex: 1,
            ),
          ],
        ),
      );
      expect(target.slug, 'ext');
      final book = await bookOf(
        BookSource.attached(library.slug),
        _commentaryTitle,
      );
      final external = await externalIn(book);
      expect(external.single.targetSource, BookSource.attached('ext'));
    });

    test('כיוון ישיר נשמר בזיכרון — גלילה אינה פותחת מחדש את המסד', () async {
      final path = attachedDb('ext', rows: [_row(0, targetLineIndex: 1)]);
      final library = await attach(path);
      final book = await bookOf(
        BookSource.attached(library.slug),
        _commentaryTitle,
      );
      final cached = ExternalLinkRepository(
        registry: registry,
        cacheDbPath: () async => cachePath(),
        officialTarget: () => trustedDbTarget(officialPath),
      );
      Future<List<Link>> window(int start) => cached.linksInRange(
        title: book.title,
        categoryId: book.categoryId,
        source: book.source,
        startLineIndex: start,
        endLineIndex: start + 10,
      );
      expect(await window(0), hasLength(1));

      await registry.closeAll();
      await provider.sqliteProvider.dispose();
      final bytes = File(path).readAsBytesSync();
      File(path).writeAsStringSync('not a database');
      addTearDown(() => File(path).writeAsBytesSync(bytes));
      expect(await window(0), hasLength(1));
      expect(await window(5), isEmpty);
    });

    test('נעילת יעד זמנית אינה נשמרת כתוצאת כיוון ישיר ריקה', () async {
      final library = await attach(
        attachedDb('ext', rows: [_row(0, targetLineIndex: 1)]),
      );
      await links.sync();
      Future<List<Link>> read() => links.linksInRange(
        title: _commentaryTitle,
        categoryId: null,
        source: BookSource.attached(library.slug),
        startLineIndex: 0,
        endLineIndex: 10,
      );

      await withLockedOfficial(() async {
        await expectLater(read(), throwsA(isA<sqlite3.SqliteException>()));
      });
      expect(await read(), hasLength(1));
      expect(await read(), hasLength(1));
    });

    test('סיכום קישורים חיצוניים מסנן יעד לפני איגוד כותרת', () async {
      final path = attachedDb(
        'ext',
        rows: [
          _row(0, targetLineIndex: 1),
          _row(
            0,
            sourceBookId: SeforimFixtureIds.bereshitId,
            targetLineIndex: 1,
          ),
        ],
      );
      final db = sqlite3.sqlite3.open(path);
      db.execute('UPDATE book SET title = ? WHERE id = ?', [
        _commentaryTitle,
        SeforimFixtureIds.bereshitId,
      ]);
      db.close();
      final library = await attach(path);
      await links.sync();
      final source = BookSource.attached(library.slug);

      Future<LinkTargetSummary> read({
        Map<BookSource, Set<int>> hidden = const {},
      }) async {
        final summary = await links.targetsSummary(
          title: SeforimFixtureIds.bereshitTitle,
          categoryId: null,
          source: BookSource.official,
          hiddenCommentaryIds: hidden,
        );
        return summary.targets.singleWhere(
          (target) => target.targetTitle == _commentaryTitle,
        );
      }

      expect((await read()).linkCount, 2);
      final summary = await read(
        hidden: {
          source: {SeforimFixtureIds.rashiId},
        },
      );
      expect(summary.targetBookIds, [SeforimFixtureIds.bereshitId]);
      expect(summary.linkCount, 1);
    });

    test('נעילת יעד זמנית אינה נשמרת כסיכום קישורים ריק', () async {
      final library = await attach(
        attachedDb('ext', rows: [_row(0, targetLineIndex: 1)]),
      );
      await links.sync();
      Future<int> read() async => (await links.targetsSummary(
        title: _commentaryTitle,
        categoryId: null,
        source: BookSource.attached(library.slug),
      )).targets.fold<int>(0, (sum, target) => sum + target.linkCount);

      await withLockedOfficial(() async {
        await expectLater(read(), throwsA(isA<sqlite3.SqliteException>()));
      });
      expect(await read(), 1);
    });

    test('נעילת יעד זמנית אינה נשמרת כמפת מפרשים ריקה', () async {
      final library = await attach(
        attachedDb(
          'ext',
          rows: [_row(0, targetLineIndex: 1, connectionType: 'COMMENTARY')],
        ),
      );
      await links.sync();
      Future<Map<String, BookSource>> read() => links.commentatorSources(
        title: _commentaryTitle,
        categoryId: null,
        source: BookSource.attached(library.slug),
      );

      await withLockedOfficial(() async {
        await expectLater(read(), throwsA(isA<sqlite3.SqliteException>()));
      });
      expect(await read(), {
        SeforimFixtureIds.bereshitTitle: BookSource.official,
      });
    });

    test('מסד רשמי שלא היה זמין נקלט כשהוא נפתח', () async {
      final library = await attach(
        attachedDb('ext', rows: [_row(0, targetLineIndex: 1)]),
      );
      final book = await bookOf(
        BookSource.attached(library.slug),
        _commentaryTitle,
      );
      var available = false;
      final repository = ExternalLinkRepository(
        registry: registry,
        cacheDbPath: () async => cachePath(),
        officialTarget: () => available ? trustedDbTarget(officialPath) : null,
      );
      Future<List<Link>> window() => repository.linksInRange(
        title: book.title,
        categoryId: book.categoryId,
        source: book.source,
        startLineIndex: 0,
        endLineIndex: 10,
      );
      expect(await window(), isEmpty);
      available = true;
      expect(await window(), hasLength(1));
    });

    test('קישור כפול או הדדי מופיע פעם אחת', () {
      Link link(int index2, BookSource target) => Link(
        heRef: 'x',
        index1: 1,
        path2: 'p',
        index2: index2,
        connectionType: 'COMMENTARY',
        targetSource: target,
      );
      final merged = TextBookRepository.mergeExtraLinks(
        [link(1, BookSource.official)],
        [
          link(1, BookSource.official),
          link(2, BookSource.attached('a')),
          link(2, BookSource.attached('a')),
          link(2, BookSource.attached('b')),
        ],
      );
      expect(merged.map((l) => (l.index2, l.targetSource)), [
        (1, BookSource.official),
        (2, BookSource.attached('a')),
        (2, BookSource.attached('b')),
      ]);
    });
  });
}
