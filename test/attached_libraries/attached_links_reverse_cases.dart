part of 'attached_external_links_test.dart';

void _reverseDirectionTests() {
  group('כיוון הפוך — מפרש מהמסד המצורף על הספר הרשמי', () {
    test('מופיע בטווח, ברשימת המפרשים ובדור של המסד שלו', () async {
      final library = await attach(
        attachedDb(
          'ext',
          rows: [
            _row(0, targetRef: officialRef(1)),
            _row(1, targetLineIndex: 2),
          ],
        ),
      );
      expect(await links.sync(), {library.slug});
      final book = await bookOf(
        BookSource.official,
        SeforimFixtureIds.bereshitTitle,
      );

      final reverse = await externalIn(book);
      expect(
        [for (final l in reverse) (l.index1, l.index2, l.connectionType)],
        [(2, 1, 'COMMENTARY'), (3, 2, 'COMMENTARY')],
      );
      expect(reverse.first.path2, _commentaryTitle);
      expect(reverse.first.targetSource, BookSource.attached(library.slug));

      // חלון שאינו מכיל את שורות היעד — בלי קישורים הפוכים.
      final narrow = await TextBookRepository(
        fileSystem: FileSystemData.instance,
      ).getBookLinksInRange(book, startIndex: 0, endIndex: 0);
      expect(narrow.where((l) => l.path2 == _commentaryTitle), isEmpty);

      final repository = TextBookRepository(
        fileSystem: FileSystemData.instance,
      );
      final detailed = await repository.getCommentatorsDetailed(book);
      expect(
        detailed.commentators
            .singleWhere((c) => c.title == _commentaryTitle)
            .source,
        BookSource.attached(library.slug),
      );
      final sources = await repository.getExternalCommentatorSources(book);
      expect(sources, {_commentaryTitle: BookSource.attached(library.slug)});
      final eras = await utils.splitByEra([
        _commentaryTitle,
      ], sourceByTitle: sources);
      expect(eras[_laterEra], [_commentaryTitle]);
    });

    test('מפרשים באותה כותרת ממסדים מצורפים נשארים בלי מקור יחיד', () async {
      final first = await attach(
        attachedDb('first', rows: [_row(0, targetLineIndex: 1)]),
      );
      final second = await attach(
        attachedDb('second', rows: [_row(0, targetLineIndex: 2)]),
      );
      await links.sync();
      final book = await bookOf(
        BookSource.official,
        SeforimFixtureIds.bereshitTitle,
      );

      final sources = await links.commentatorTargetSources(
        title: book.title,
        categoryId: book.categoryId,
        source: book.source,
      );
      expect(sources[_commentaryTitle], {
        BookSource.attached(first.slug),
        BookSource.attached(second.slug),
      });

      final detailed = await TextBookRepository(
        fileSystem: FileSystemData.instance,
      ).getCommentatorsDetailed(book);
      final commentator = detailed.commentators.singleWhere(
        (c) => c.title == _commentaryTitle,
      );
      expect(commentator.source, isNull);
      expect(commentator.targets, {
        (
          source: BookSource.attached(first.slug),
          bookId: SeforimFixtureIds.rashiId,
        ),
        (
          source: BookSource.attached(second.slug),
          bookId: SeforimFixtureIds.rashiId,
        ),
      });
    });

    test('נבנה מחדש רק כשהקובץ השתנה', () async {
      final path = attachedDb('ext', rows: [_row(0, targetLineIndex: 1)]);
      final library = await attach(path);
      expect(await links.sync(), {library.slug});
      expect(await links.sync(), isEmpty);

      SeforimFixtureDb.addExternalLinks(path, [_row(1, targetLineIndex: 2)]);
      touch(path);
      await attached.rescan();
      expect(await links.sync(), {library.slug});
      expect(indexRows(library.slug), 2);
    });

    test(
      'רענון הספרייה בונה מחדש קישורים חיצוניים ומשמר חיבור מצורף',
      () async {
        final library = await attach(
          attachedDb('ext', rows: [_row(0, targetLineIndex: 1)]),
        );
        await buildCatalog();
        expect(await links.sync(), {library.slug});

        final db = sqlite3.sqlite3.open(officialPath);
        db.execute(
          "UPDATE schema_meta SET value = '2' WHERE key = 'db_version'",
        );
        db.close();
        final attachedRepository = await registry.repositoryFor(library.slug);
        final attachedConnection = await attachedRepository!.database.database;
        await const LibraryRuntimeRefreshService().refreshAfterDbUpdate();
        expect(
          await registry.repositoryFor(library.slug),
          same(attachedRepository),
        );
        expect(
          await attachedRepository.database.database,
          same(attachedConnection),
        );
        expect(await links.sync(), {library.slug});
      },
    );

    test('הסרת המסד מוחקת את שורותיו', () async {
      final library = await attach(
        attachedDb('ext', rows: [_row(0, targetLineIndex: 1)]),
      );
      await links.sync();
      expect(indexRows(library.slug), 1);

      await attached.remove(library);
      await links.sync();
      expect(indexRows(library.slug), 0);
    });

    test('מסד לא נגיש — השורות נשמרות אך אינן מוגשות', () async {
      final path = attachedDb('ext', rows: [_row(0, targetLineIndex: 1)]);
      final library = await attach(path);
      await links.sync();
      final book = await bookOf(
        BookSource.official,
        SeforimFixtureIds.bereshitTitle,
      );
      expect(await externalIn(book), hasLength(1));

      await registry.closeAll();
      File(path).renameSync('$path.away');
      await attached.rescan();
      expect(
        registry.libraries.single.status,
        AttachedLibraryStatus.unreachable,
      );
      await links.sync();
      expect(indexRows(library.slug), 1);
      expect(await externalIn(book), isEmpty);
    });

    test('יעדי אינדקס עם Unicode ו-NUL פנימי נשמרים בנפרד', () async {
      final titles = [
        'א',
        'א\u0000ב',
        'א\u0000ג',
        'A',
        'a',
        'é',
        'e\u0301',
        '😀',
        '𐀀',
      ];
      final db = sqlite3.sqlite3.open(officialPath);
      try {
        for (var i = 0; i < titles.length; i++) {
          db.execute(
            'INSERT INTO book (id, title, categoryId, sourceId) '
            'VALUES (?, ?, 1, 1)',
            [9000 + i, titles[i]],
          );
          db.execute(
            'INSERT INTO line (id, bookId, lineIndex, heRef, content) '
            'VALUES (?, ?, 1, ?, ?)',
            [90000 + i, 9000 + i, titles[i], 'שורת יעד'],
          );
        }
      } finally {
        db.close();
      }
      final library = await attach(
        attachedDb(
          'unicode',
          rows: [
            for (final title in titles)
              _row(0, targetTitle: title, targetLineIndex: 1),
          ],
        ),
      );
      await links.sync();
      expect(indexRows(library.slug), titles.length);
      for (final title in titles) {
        final reverse = await links.linksInRange(
          title: title,
          categoryId: null,
          source: BookSource.official,
          startLineIndex: 0,
          endLineIndex: 3,
        );
        expect(reverse, hasLength(1), reason: title.codeUnits.toString());
        expect(reverse.single.targetSource, BookSource.attached(library.slug));
      }
    });

    test('כל יעדי האינדקס נמצאים — כמה כותרות בכמה מסדים', () async {
      final target = await attach(attachedDb('ext'));
      final library = await attach(
        attachedDb(
          'src',
          rows: [
            _row(0, targetLineIndex: 1),
            _row(
              1,
              targetTitle: SeforimFixtureIds.rashiTitle,
              targetLineIndex: 0,
            ),
            _row(
              2,
              targetSource: 'ext',
              targetTitle: _baseTitle,
              targetLineIndex: 1,
            ),
          ],
        ),
      );
      expect(await links.sync(), containsAll([library.slug]));
      final source = BookSource.attached(library.slug);
      for (final (bookSource, title) in [
        (BookSource.official, SeforimFixtureIds.bereshitTitle),
        (BookSource.official, SeforimFixtureIds.rashiTitle),
        (BookSource.attached(target.slug), _baseTitle),
      ]) {
        final reverse = await externalIn(await bookOf(bookSource, title));
        expect(
          reverse.where((l) => l.targetSource == source),
          hasLength(1),
          reason: '$bookSource $title',
        );
      }
      final unlinked = await bookOf(
        BookSource.attached(target.slug),
        _commentaryTitle,
      );
      expect(await externalIn(unlinked), isEmpty);
    });
  });
}
