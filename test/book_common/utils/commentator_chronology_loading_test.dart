import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/models/book_sort_order.dart';
import 'package:otzaria/book_common/repository/book_chronology_repository.dart';
import 'package:otzaria/book_common/utils/commentator_group_builder.dart';
import 'package:otzaria/models/book_source.dart';

class _PendingChronology extends BookChronologyRepository {
  final started = Completer<void>();
  final result = Completer<Map<String, int>>();
  var calls = 0;

  @override
  Future<Map<String, int>> forCommentators(
    Iterable<String> titles, {
    BookSource source = BookSource.official,
    Map<String, BookSource> sourceByTitle = const {},
  }) {
    calls++;
    if (!started.isCompleted) started.complete();
    return result.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const titles = ['מאוחר', 'מוקדם', 'הערות על מוקדם'];

  for (final order in [BookSortOrder.catalog, BookSortOrder.alphabetical]) {
    test('${order.name} groups do not request or await chronology', () async {
      final chronology = _PendingChronology();
      final pending = groupCommentatorsByEra(
        titles,
        sortOrder: order,
        chronologyRepository: chronology,
      );
      try {
        await Future.any<void>([
          pending.then<void>((_) {}),
          chronology.started.future,
        ]).timeout(const Duration(seconds: 3));
        expect(chronology.calls, 0);
        final groups = await pending.timeout(const Duration(seconds: 3));
        expect(groups.expand((group) => group.commentators), titles);
        expect(groups.every((group) => group.deathYears.isEmpty), isTrue);
      } finally {
        if (!chronology.result.isCompleted) chronology.result.complete({});
        await pending.timeout(const Duration(seconds: 3));
      }
    });
  }

  test('chronological groups wait for years and keep note anchors', () async {
    final chronology = _PendingChronology();
    final pending = groupCommentatorsByEra(
      titles,
      sortOrder: BookSortOrder.chronological,
      chronologyRepository: chronology,
    );
    try {
      await chronology.started.future.timeout(const Duration(seconds: 3));
      expect(chronology.calls, 1);
      chronology.result.complete({'מאוחר': 1800, 'מוקדם': 1204});
      final groups = await pending.timeout(const Duration(seconds: 3));
      expect(groups.expand((group) => group.commentators), titles);
      expect(
        orderCommentatorGroups(
          groups,
          BookSortOrder.chronological,
        ).expand((group) => group.commentators),
        ['מוקדם', 'הערות על מוקדם', 'מאוחר'],
      );
    } finally {
      if (!chronology.result.isCompleted) chronology.result.complete({});
    }
  });
}
