import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/services/backup/backup_import_merge.dart';
import 'package:otzaria/tools/shamor_zachor/models/book_model.dart';
import 'package:otzaria/tools/shamor_zachor/models/error_model.dart';
import 'package:otzaria/tools/shamor_zachor/models/mishnah_progress_record.dart';
import 'package:otzaria/tools/shamor_zachor/models/progress_model.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_progress_provider.dart';
import 'package:otzaria/tools/shamor_zachor/services/progress_service.dart';

import 'helpers/mishnah_tracking_fixture.dart';

void main() {
  late MishnahProgressCache cache;

  setUp(() async {
    cache = MishnahProgressCache();
    await Settings.init(cacheProvider: cache);
  });

  Future<ShamorZachorProgressProvider> provider({
    ProgressService? service,
  }) async {
    final result = ShamorZachorProgressProvider(progressService: service);
    addTearDown(result.dispose);
    await result.ensureLoaded();
    return result;
  }

  Future<void> seedChapters() async {
    await Settings.setValue(
      'sz:progress_by_id',
      jsonEncode({
        '42': {
          '0': {'learn': true, 'review2': true, 'custom': true},
          '1': {'review1': true},
        },
      }),
    );
    await Settings.setValue(
      'sz:completion_dates_by_id',
      jsonEncode({'42': '2025-01-02T03:04:05.000'}),
    );
    await Settings.setValue(
      'sz:column_completion_dates',
      jsonEncode({
        '42': {'custom': '2025-01-01T00:00:00.000'},
      }),
    );
    await Settings.setValue('sz:last_touched:42', 1);
  }

  test(
    'chapters remain the default and reading does not migrate storage',
    () async {
      await seedChapters();
      final before = cache.storedBooks;
      final p = await provider();
      final book = mishnahBookFixture();
      expect(p.bookDetailsForTracking(book), same(book));
      expect(book.totalLearnableItems, 2);
      expect(p.getProgressForItemById(42, 0).learn, isTrue);
      expect(cache.storedBooks, before);
      expect(cache.progressWrites, 1);
    },
  );

  test(
    'opt-in copies five first-chapter units and preserves all archived fields',
    () async {
      await seedChapters();
      final before = cache.storedBooks['42'];
      final p = await provider();
      final chapters = mishnahBookFixture();
      expect(
        await p.enableMishnahTracking(chapters, isCurrent: () => true),
        isTrue,
      );
      final book = p.bookDetailsForTracking(chapters);
      expect(book.tracksMishnayot, isTrue);
      expect(book.totalLearnableItems, 8);
      for (var index = 0; index < 8; index++) {
        final mark = p.getProgressForItemById(42, index, bookDetails: book);
        expect(mark.learn, index < 5);
        expect(mark.review2, index < 5);
        expect(mark.getProperty('custom'), index < 5);
        expect(mark.review1, index >= 5);
      }
      final record = cache.storedBooks['42'] as Map;
      expect(record['format'], MishnahProgressRecord.format);
      expect(record['legacy'], {
        'progress': before,
        'completionDate': '2025-01-02T03:04:05.000',
        'columnCompletionDates': {'custom': '2025-01-01T00:00:00.000'},
        'lastTouchedIndex': 1,
      });
      expect(record['lastTouchedKey'], 'mishnah:201');
      expect(p.lastTouchedIndexById(42, bookDetails: book), 5);
      expect(p.getCompletionDateSyncById(42), '2025-01-02T03:04:05.000');
      expect(p.getProgressForItemById(42, 0).isEmpty, isTrue);
    },
  );

  test(
    'record snapshots are independent of mutable marks and exported JSON',
    () {
      final mark = PageProgress(learn: true);
      final record = MishnahProgressRecord.fromChapters(
        chapters: mishnahBookFixture(),
        progress: {'0': mark},
        completionDate: null,
        columnCompletionDates: {},
        lastTouchedIndex: null,
      );
      mark.setProperty('learn', false);
      final json = record.toJson();
      (json['legacy'] as Map).clear();
      record.progress['mishnah:101']!.setProperty('learn', false);
      expect(record.progress['mishnah:101']!.learn, isTrue);
      expect((record.toJson()['legacy'] as Map)['progress'], {
        '0': {'learn': true},
      });
    },
  );

  for (final failure in ['before', 'after', 'flush']) {
    test('retry preserves the same record after $failure failure', () async {
      await seedChapters();
      final service = ProgressService();
      final p = await provider(service: service);
      final chapters = mishnahBookFixture();
      cache.failBeforeWrite = failure == 'before';
      cache.failAfterWrite = failure == 'after';
      cache.failFlush = failure == 'flush';
      expect(
        await p.enableMishnahTracking(chapters, isCurrent: () => true),
        isFalse,
      );
      final candidate = service.pendingMishnahRecord(42)!.toJson();
      expect(p.error, isNull);
      expect(p.mishnahWriteError(42), isNotNull);
      expect(p.bookDetailsForTracking(chapters).tracksMishnayot, isFalse);
      expect(service.mishnahRecord(42), isNull);
      cache.failBeforeWrite = false;
      cache.failAfterWrite = false;
      cache.failFlush = false;
      await p.retryMishnahProgress(chapters, isCurrent: () => true);
      expect(cache.storedBooks['42'], candidate);
      expect(service.mishnahRecord(42)!.toJson(), candidate);
      expect(p.hasPendingMishnahWrite(42), isFalse);
      expect(p.mishnahWriteError(42), isNull);
      expect(p.bookDetailsForTracking(chapters).tracksMishnayot, isTrue);
      expect(cache.progressWrites, failure == 'before' ? 3 : 2);
    });
  }

  test(
    'a second view cannot adopt a record while its durability check fails',
    () async {
      final chapters = mishnahBookFixture();
      final first = await provider();
      cache.failFlush = true;
      await first.enableMishnahTracking(chapters, isCurrent: () => true);
      final service = ProgressService();
      final second = await provider(service: service);
      expect(second.error, isNotNull);
      expect(service.mishnahRecord(42), isNull);
      expect(second.bookDetailsForTracking(chapters).tracksMishnayot, isFalse);
      cache.failFlush = false;
      await second.retry();
      expect(second.error, isNull);
      expect(second.bookDetailsForTracking(chapters).tracksMishnayot, isTrue);
      await first.retryMishnahProgress(chapters, isCurrent: () => true);
    },
  );

  test('a changed catalog during flush prevents publication', () async {
    final chapters = mishnahBookFixture();
    final service = ProgressService();
    final p = await provider(service: service);
    var current = true;
    final entered = cache.holdFlush();
    final saving = p.enableMishnahTracking(chapters, isCurrent: () => current);
    try {
      await entered;
      expect(service.mishnahRecord(42), isNull);
      expect(p.bookDetailsForTracking(chapters).tracksMishnayot, isFalse);
      current = false;
    } finally {
      cache.releaseFlush();
      await saving;
    }
    expect(service.mishnahRecord(42), isNull);
    expect(p.mishnahWriteError(42), isNotNull);
    final replacement = mishnahBookFixture(bookRef: 'משנה שבת');
    await p.retryMishnahProgress(replacement, isCurrent: () => true);
    expect(service.mishnahRecord(42), isNull);
    expect(p.hasPendingMishnahWrite(42), isTrue);
  });

  test(
    'disposal while flushing emits neither notification nor completion',
    () async {
      final service = ProgressService();
      final p = ShamorZachorProgressProvider(progressService: service);
      await p.ensureLoaded();
      var notified = 0;
      final events = <CompletionEvent>[];
      p.addListener(() => notified++);
      final subscription = p.completionEvents.listen(events.add);
      final entered = cache.holdFlush();
      final saving = p.enableMishnahTracking(
        mishnahBookFixture(),
        isCurrent: () => true,
      );
      var disposed = false;
      try {
        await entered;
        p.dispose();
        disposed = true;
        final before = notified;
        cache.releaseFlush();
        expect(await saving, isFalse);
        expect(notified, before);
        expect(events, isEmpty);
        expect(service.mishnahRecord(42), isNull);
      } finally {
        cache.releaseFlush();
        await saving;
        if (!disposed) p.dispose();
        await subscription.cancel();
      }
    },
  );

  for (final change in ['delete', 'replace']) {
    test('retry cannot revive a record after external $change', () async {
      final chapters = mishnahBookFixture();
      final p = await provider();
      cache.failFlush = true;
      await p.enableMishnahTracking(chapters, isCurrent: () => true);
      cache.failFlush = false;
      final replacement = change == 'delete'
          ? <String, dynamic>{}
          : <String, dynamic>{
              '42': {
                '1': {'learn': true},
              },
            };
      await Settings.setValue('sz:progress_by_id', jsonEncode(replacement));
      await p.retryMishnahProgress(chapters, isCurrent: () => true);
      expect(cache.storedBooks, replacement);
      expect(p.mishnahWriteError(42), isNotNull);
      expect(p.hasPendingMishnahWrite(42), isTrue);
      final writes = cache.progressWrites;
      await p.reloadMishnahProgress(42);
      expect(cache.progressWrites, writes);
      expect(p.hasPendingMishnahWrite(42), isFalse);
      expect(p.mishnahWriteError(42), isNull);
      expect(p.bookDetailsForTracking(chapters).tracksMishnayot, isFalse);
      expect(p.getProgressForItemById(42, 1).learn, change == 'replace');
    });
  }

  test('conflict before pending cannot be cleared by a no-op retry', () async {
    final chapters = mishnahBookFixture();
    final p = await provider();
    await Settings.setValue(
      'sz:progress_by_id',
      jsonEncode({
        '42': {
          '1': {'learn': true},
        },
      }),
    );
    await p.enableMishnahTracking(chapters, isCurrent: () => true);
    expect(p.hasPendingMishnahWrite(42), isFalse);
    expect(p.mishnahWriteError(42), isNotNull);
    final before = cache.storedBooks;
    await p.retryMishnahProgress(chapters, isCurrent: () => true);
    expect(p.mishnahWriteError(42), isNotNull);
    expect(cache.storedBooks, before);
    await p.reloadMishnahProgress(42);
    expect(p.mishnahWriteError(42), isNull);
    expect(p.getProgressForItemById(42, 1).learn, isTrue);
  });

  test('another edit cannot replace the pending candidate', () async {
    final chapters = mishnahBookFixture();
    final service = ProgressService();
    final p = await provider(service: service);
    await p.enableMishnahTracking(chapters, isCurrent: () => true);
    final book = p.bookDetailsForTracking(chapters);
    cache.failFlush = true;
    await p.updateProgressById(42, 0, 'learn', true, book);
    final candidate = service.pendingMishnahRecord(42)!.toJson();
    await p.updateProgressById(42, 1, 'learn', true, book);
    expect(service.pendingMishnahRecord(42)!.toJson(), candidate);
    cache.failFlush = false;
    await p.retryMishnahProgress(book, isCurrent: () => true);
    expect(p.getProgressForItemById(42, 0, bookDetails: book).learn, isTrue);
    expect(p.getProgressForItemById(42, 1, bookDetails: book).learn, isFalse);
  });

  test(
    'stable IDs keep marks when positions move and reject reused identities',
    () async {
      final chapters = mishnahBookFixture();
      final p = await provider();
      await p.enableMishnahTracking(chapters, isCurrent: () => true);
      final book = p.bookDetailsForTracking(chapters);
      await p.updateProgressById(42, 0, 'learn', true, book);
      final reordered = mishnahBookFixture(
        unitIds: [102, 101, 103, 104, 105, 201, 202, 203],
        referenceOverrides: {
          'mishnah:101': 'משנה ברכות, א, א',
          'mishnah:102': 'משנה ברכות, א, ב',
        },
      ).forMishnahTracking;
      expect(
        p.getProgressForItemById(42, 1, bookDetails: reordered).learn,
        isTrue,
      );
      expect(p.lastTouchedIndexById(42, bookDetails: reordered), 1);
      final reused = mishnahBookFixture(
        referenceOverrides: {
          'mishnah:101': 'משנה ברכות, ב, א',
        },
      ).forMishnahTracking;
      expect(
        p.getProgressForItemById(42, 0, bookDetails: reused).isEmpty,
        isTrue,
      );
      expect(p.lastTouchedIndexById(42, bookDetails: reused), isNull);
      final before = cache.storedBooks;
      await p.updateProgressById(42, 0, 'review1', true, reused);
      expect(p.mishnahWriteError(42), isNotNull);
      expect(cache.storedBooks, before);
      final missing = mishnahBookFixture(
        unitIds: [999, 102, 103, 104, 105, 201, 202, 203],
      ).forMishnahTracking;
      expect(
        p.getProgressForItemById(42, 0, bookDetails: missing).isEmpty,
        isTrue,
      );
      expect(p.lastTouchedIndexById(42, bookDetails: missing), isNull);
    },
  );

  test(
    'unknown version remains opaque through unrelated legacy saves',
    () async {
      const future = {
        'format': 'mishnah-v999',
        '0': {'learn': true},
        'opaque': [1, 2],
      };
      await Settings.setValue('sz:progress_by_id', jsonEncode({'42': future}));
      final p = await provider();
      final book = mishnahBookFixture();
      expect(p.error, isNull);
      expect(p.trackingUnavailable(book), isTrue);
      expect(p.getProgressForItemById(42, 0).isEmpty, isTrue);
      await p.updateProgressById(
        99,
        0,
        'learn',
        true,
        mishnahBookFixture(bookId: 99),
      );
      expect(cache.storedBooks['42'], future);
      await p.enableMishnahTracking(book, isCurrent: () => true);
      expect(cache.storedBooks['42'], future);
      expect(p.mishnahWriteError(42), isNotNull);
    },
  );

  test(
    'an old chapter view cannot write numeric keys over a converted book',
    () async {
      final chapters = mishnahBookFixture();
      final oldService = ProgressService();
      await oldService.loadProgressDataById();
      addTearDown(oldService.dispose);
      final p = await provider();
      await p.enableMishnahTracking(chapters, isCurrent: () => true);
      final before = cache.storedBooks;
      await expectLater(
        oldService.saveProgressDataById({
          42: {'0': PageProgress(learn: true)},
        }),
        throwsA(isA<ShamorZachorError>()),
      );
      expect(cache.storedBooks, before);
      await p.updateProgressById(42, 0, 'learn', true, chapters);
      expect(cache.storedBooks, before);
      expect(p.error, isNull);
      expect(p.mishnahWriteError(42), isNotNull);
    },
  );

  test(
    'chapter, range, and all controls use the same stable unit keys',
    () async {
      final p = await provider();
      final chapters = mishnahBookFixture();
      await p.enableMishnahTracking(chapters, isCurrent: () => true);
      final book = p.bookDetailsForTracking(chapters);
      await p.toggleSectionColumnById(42, book, 'chapter:א', 'learn', true);
      for (var index = 0; index < 8; index++) {
        expect(
          p.getProgressForItemById(42, index, bookDetails: book).learn,
          index < 5,
        );
      }
      await p.toggleRangeForColumnById(42, book, 'review1', 3, 6, true);
      await p.toggleSelectAllForColumnById(42, book, 'review2', true);
      for (var index = 0; index < 8; index++) {
        final mark = p.getProgressForItemById(42, index, bookDetails: book);
        expect(mark.review1, index >= 3 && index <= 6);
        expect(mark.review2, isTrue);
      }
      expect(
        (cache.storedBooks['42']['progress'] as Map).keys,
        everyElement(startsWith('mishnah:')),
      );
      expect(p.getColumnCompletionDate(42, 'review2'), isNotNull);
      expect(p.getLearnProgressPercentageById(42, chapters), 5 / 8);
    },
  );

  test(
    'completion retry emits once and preserves candidate timestamps',
    () async {
      final p = await provider();
      final chapters = mishnahBookFixture();
      await p.enableMishnahTracking(chapters, isCurrent: () => true);
      final book = p.bookDetailsForTracking(chapters);
      final events = <CompletionEvent>[];
      final sub = p.completionEvents.listen(events.add);
      addTearDown(sub.cancel);
      cache.failFlush = true;
      await p.toggleSelectAllForColumnById(42, book, 'learn', true);
      final candidate = cache.storedBooks['42'];
      expect(events, isEmpty);
      cache.failFlush = false;
      await p.retryMishnahProgress(book, isCurrent: () => true);
      await Future<void>.delayed(Duration.zero);
      expect(
        events.where(
          (event) => event.type == CompletionEventType.reviewCycleCompleted,
        ),
        hasLength(1),
      );
      expect(cache.storedBooks['42'], candidate);
      await p.retryMishnahProgress(book, isCurrent: () => true);
      await Future<void>.delayed(Duration.zero);
      expect(events, hasLength(1));
      expect(cache.storedBooks['42'], candidate);
    },
  );

  test('clear keeps the mode and archived chapters across restart', () async {
    await seedChapters();
    final p = await provider();
    final chapters = mishnahBookFixture();
    await p.enableMishnahTracking(chapters, isCurrent: () => true);
    p.bookDetailsForTracking(chapters);
    final legacy = cache.storedBooks['42']['legacy'];
    await p.clearBookProgressById(42);
    final record = cache.storedBooks['42'];
    expect(record['format'], MishnahProgressRecord.format);
    expect(record['progress'], isEmpty);
    expect(record['completionDate'], isNull);
    expect(record['columnCompletionDates'], isEmpty);
    expect(record['lastTouchedKey'], isNull);
    expect(record['legacy'], legacy);
    final reopened = await provider();
    expect(reopened.bookDetailsForTracking(chapters).tracksMishnayot, isTrue);
    expect(reopened.getProgressForBookById(42), isEmpty);
  });

  test(
    'column removal retry publishes the column and marks together',
    () async {
      await seedChapters();
      final p = await provider();
      final chapters = mishnahBookFixture();
      await p.enableMishnahTracking(chapters, isCurrent: () => true);
      final book = p.bookDetailsForTracking(chapters);
      final before = p
          .getColumnsForBook(42)
          .map((column) => column.id)
          .toList();
      cache.failFlush = true;
      await p.removeColumn(42, 'review2');
      expect(p.getColumnsForBook(42).map((column) => column.id), before);
      expect(
        p.getProgressForItemById(42, 0, bookDetails: book).review2,
        isTrue,
      );
      cache.failFlush = false;
      await p.retryMishnahProgress(book, isCurrent: () => true);
      expect(
        p.getColumnsForBook(42).map((column) => column.id),
        isNot(contains('review2')),
      );
      expect(
        p.getProgressForItemById(42, 0, bookDetails: book).review2,
        isFalse,
      );
      final reopened = await provider();
      expect(
        reopened.getColumnsForBook(42).map((column) => column.id),
        isNot(contains('review2')),
      );
    },
  );

  test(
    'column removal uses the current columns when its turn arrives',
    () async {
      await seedChapters();
      final p = await provider();
      final chapters = mishnahBookFixture();
      await p.enableMishnahTracking(chapters, isCurrent: () => true);
      await Future.wait([
        p.removeColumn(42, 'review1'),
        p.removeColumn(42, 'review2'),
      ]);
      expect(p.getColumnsForBook(42).map((column) => column.id), [
        'learn',
        'review3',
      ]);
      final record = cache.storedBooks['42']['progress'] as Map;
      expect(
        record.values.where((mark) => (mark as Map).containsKey('review1')),
        isEmpty,
      );
      expect(
        record.values.where((mark) => (mark as Map).containsKey('review2')),
        isEmpty,
      );
    },
  );

  test(
    'older records use legacy columns until their first column edit',
    () async {
      await seedChapters();
      final chapters = mishnahBookFixture();
      final original = await provider();
      await original.enableMishnahTracking(chapters, isCurrent: () => true);
      final oldRecord = (cache.storedBooks['42'] as Map)..remove('columns');
      await Settings.setValue(
        'sz:progress_by_id',
        jsonEncode({'42': oldRecord}),
      );
      await Settings.setValue(
        'sz:book_columns',
        jsonEncode({
          '42': [
            {'id': 'learn', 'label': 'לימוד קודם'},
            {'id': 'review2', 'label': 'חזרה קודמת'},
          ],
        }),
      );
      final restored = await provider();
      expect(restored.getColumnsForBook(42).first.label, 'לימוד קודם');
      final book = restored.bookDetailsForTracking(chapters);
      await restored.renameColumn(42, 'learn', 'לימוד חדש');
      await restored.addColumn(42, 'חזרה חדשה');
      await restored.updateProgressById(42, 0, 'learn', false, book);
      expect(restored.getColumnsForBook(42).map((column) => column.label), [
        'לימוד חדש',
        'חזרה קודמת',
        'חזרה חדשה',
      ]);
      expect(
        jsonDecode(
          Settings.getValue<String>('sz:book_columns')!,
        )['42'][0]['label'],
        'לימוד קודם',
      );
      final reopened = await provider();
      expect(reopened.getColumnsForBook(42), restored.getColumnsForBook(42));
      expect((cache.storedBooks['42'] as Map)['legacy'], oldRecord['legacy']);
    },
  );

  for (final bulk in [false, true]) {
    test(
      'completing a chapter book keeps Mishnah completion dates (bulk: $bulk)',
      () async {
        final p = await provider();
        final chapters = mishnahBookFixture();
        await p.enableMishnahTracking(chapters, isCurrent: () => true);
        final mishnah = p.bookDetailsForTracking(chapters);
        for (final column in p.getColumnsForBook(42)) {
          await p.toggleSelectAllForColumnById(42, mishnah, column.id, true);
        }
        final completion = p.getCompletionDateSyncById(42);
        expect(completion, isNotNull);
        final other = BookDetails(
          id: 43,
          contentType: 'text',
          parts: const [BookPart(name: 'ראשי', startPage: 1, endPage: 1)],
        );
        for (final column in p.getColumnsForBook(43)) {
          if (bulk) {
            await p.toggleSelectAllForColumnById(43, other, column.id, true);
          } else {
            await p.updateProgressById(43, 0, column.id, true, other);
          }
        }
        expect(p.getCompletionDateSyncById(43), isNotNull);
        expect(p.getCompletionDateSyncById(42), completion);
      },
    );
  }

  test('conversion uses chapter columns saved by another window', () async {
    await seedChapters();
    final first = await provider();
    final second = await provider();
    await first.renameColumn(42, 'learn', 'לימוד מעודכן');
    final chapters = mishnahBookFixture();
    expect(
      await second.enableMishnahTracking(chapters, isCurrent: () => true),
      isTrue,
    );
    expect(second.getColumnsForBook(42).first.label, 'לימוד מעודכן');
    final reopened = await provider();
    expect(reopened.getColumnsForBook(42).first.label, 'לימוד מעודכן');
  });

  test('a stale chapter window cannot edit columns after conversion', () async {
    await seedChapters();
    final stale = await provider();
    final active = await provider();
    final chapters = mishnahBookFixture();
    expect(
      await active.enableMishnahTracking(chapters, isCurrent: () => true),
      isTrue,
    );
    final before = cache.storedBooks;
    await stale.renameColumn(42, 'learn', 'שינוי מחלון ישן');
    expect(Settings.getValue<String>('sz:book_columns'), isNull);
    expect(cache.storedBooks, before);
    expect(stale.mishnahWriteError(42), isNotNull);
    await stale.reloadMishnahProgress(42);
    expect(stale.bookDetailsForTracking(chapters).tracksMishnayot, isTrue);
  });

  test('backup merge keeps whole envelopes and local ownership', () async {
    await seedChapters();
    final p = await provider();
    final chapters = mishnahBookFixture();
    await p.enableMishnahTracking(chapters, isCurrent: () => true);
    final envelope = cache.storedBooks['42'];
    final incoming = {
      'sz:progress_by_id': jsonEncode({'42': envelope}),
    };
    final added = BackupImportMerge.mergeShamorZachor({}, incoming);
    expect(added.addedBooks, 1);
    expect(
      jsonDecode(added.toWrite['sz:progress_by_id'] as String)['42'],
      envelope,
    );
    final existing = {
      'sz:progress_by_id': jsonEncode({
        '42': {
          '0': {'learn': true},
        },
      }),
    };
    final merged = BackupImportMerge.mergeShamorZachor(existing, incoming);
    expect(merged.addedBooks, 0);
    expect(merged.toWrite.containsKey('sz:progress_by_id'), isFalse);
    await Settings.setValue(
      'sz:progress_by_id',
      added.toWrite['sz:progress_by_id'],
    );
    final restored = await provider();
    expect(restored.bookDetailsForTracking(chapters).tracksMishnayot, isTrue);
    expect(cache.storedBooks['42'], envelope);
    expect(
      restored.trackingUnavailable(mishnahBookFixture(bookRef: 'משנה שבת')),
      isTrue,
    );
  });
}
