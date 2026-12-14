import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/search/utils/literal_search_pattern.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart' as engine;

import 'personal_notes_search_cancellation.dart';
import 'personal_notes_search_models.dart';
import 'personal_notes_search_normalizer.dart';
import 'personal_notes_search_sql.dart';
import 'personal_notes_sql_read.dart';
import 'personal_notes_text_query.dart';

export 'personal_notes_search_cancellation.dart';
export 'personal_notes_search_models.dart';
export 'personal_notes_text_query.dart';

/// לקוח אחד לכל תצוגה: בקשה חדשה מבטלת את הקודמת וממתינה לשחרור הקורא שלה.
/// החיפוש מתבצע ישירות במסד ההערות, בלי אינדקס ספרים ובלי טעינת תוכנם.
class PersonalNotesSearch {
  PersonalNotesSearch({
    PersonalNotesDatabase? database,
    @visibleForTesting Future<void> Function()? initializeNormalizer,
  }) : _database = database ?? PersonalNotesDatabase.instance,
       _initializeNormalizer =
           initializeNormalizer ?? PersonalNotesSearchNormalizer.ensureLoaded;

  final PersonalNotesDatabase _database;
  final Future<void> Function() _initializeNormalizer;
  Future<void> _tail = Future.value();
  PersonalNotesSearchCancellation? _active;
  bool _disposed = false;

  Future<PersonalNotesSearchPage> query(
    String text, {
    PersonalNotesSearchOptions options = const PersonalNotesSearchOptions(),
    PersonalNotesTextQuery? textQuery,
    Set<String>? bookFilter,
    bool includeTotalWithoutBookFilter = false,
    int offset = 0,
    int limit = 50,
    PersonalNotesSearchRevision? expectedRevision,
    PersonalNotesSearchCancellation? cancellation,
  }) async {
    if (offset < 0) throw ArgumentError.value(offset, 'offset');
    if (limit < 1 || limit > 200) throw ArgumentError.value(limit, 'limit');
    final result = await _read(
      () async {
        if (text.trim().isNotEmpty) await _initializeNormalizer();
        final normalized = textQuery != null || text.trim().isEmpty
            ? ''
            : normalizePersonalNotesSearchText(text).trim();
        String? snippetPattern;
        // הכנת התבנית שייכת לאותה בקשה, גם כשהאתחול הנייטיבי ממתין.
        // מחרוזת בלבד מועברת ל-worker; החיפוש אינו מוגבל לאורך התבנית.
        if (normalized.isNotEmpty && normalized.length <= 200) {
          final source = engine.generateLiteralHighlightPattern(
            query: normalized,
          );
          snippetPattern = source == null
              ? null
              : stripWordBoundaryWrapper(source) ?? source;
        }
        return PersonalNotesReadRequest(
          kind: PersonalNotesReadKind.page,
          text: text,
          normalizedText: normalized,
          snippetPattern: snippetPattern,
          textQuery: textQuery,
          normalizerLibraryPath:
              PersonalNotesSearchNormalizer.workerLibraryPath,
          options: options,
          bookFilter: bookFilter?.toList(),
          includeTotalWithoutBookFilter: includeTotalWithoutBookFilter,
          offset: offset,
          limit: limit,
        );
      },
      cancellation: cancellation,
      expectedRevision: expectedRevision,
    );
    final page = result.value as PersonalNotesSqlPage;
    return PersonalNotesSearchPage(
      hits: page.hits,
      total: page.total,
      totalWithoutBookFilter: page.totalWithoutBookFilter,
      offset: offset,
      revision: result.revision,
    );
  }

  Future<PersonalNotesSearchCatalog> catalog({
    PersonalNotesSearchCancellation? cancellation,
  }) async {
    final result = await _read(
      () => const PersonalNotesReadRequest(kind: PersonalNotesReadKind.catalog),
      cancellation: cancellation,
    );
    final catalog = result.value as PersonalNotesSqlCatalog;
    return PersonalNotesSearchCatalog(
      books: catalog.books,
      tags: catalog.tags,
      missingCount: catalog.missingCount,
      revision: result.revision,
    );
  }

  /// snapshot מלא רק לפעולה מפורשת כגון ייצוא או בחירת קישור בעורך.
  /// אינו מושפע משאילתה, מסננים או מהעמוד שהמשתמש רואה במנהל.
  Future<List<PersonalNote>> snapshot({
    PersonalNotesSearchCancellation? cancellation,
  }) async {
    final result = await _read(
      () =>
          const PersonalNotesReadRequest(kind: PersonalNotesReadKind.snapshot),
      cancellation: cancellation,
    );
    return List.unmodifiable(result.value as List<PersonalNote>);
  }

  /// בודק אם מותר להמשיך להציג עמודים קיימים, ללא סריקת הערות.
  Future<void> checkRevision(
    PersonalNotesSearchRevision revision, {
    PersonalNotesSearchCancellation? cancellation,
  }) async {
    await _read(
      () => const _RevisionCheck(),
      cancellation: cancellation,
      expectedRevision: revision,
    );
  }

  Future<({Object value, PersonalNotesSearchRevision revision})> _read(
    FutureOr<PersonalNotesSqlRead<Object>> Function() prepare, {
    PersonalNotesSearchCancellation? cancellation,
    PersonalNotesSearchRevision? expectedRevision,
  }) {
    final token = cancellation ?? PersonalNotesSearchCancellation();
    if (!identical(_active, token)) _active?.cancel();
    _active = token;
    final previous = _tail;
    final operation = () async {
      await previous;
      if (_disposed) token.cancel();
      token.throwIfCancelled();
      final request = await prepare();
      token.throwIfCancelled();
      return _database.readForSearch(
        token,
        request,
        expectedRevision: expectedRevision,
      );
    }();
    _tail = operation.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return operation;
  }

  Future<void> dispose() {
    _disposed = true;
    _active?.cancel();
    return _tail;
  }
}

class _RevisionCheck implements PersonalNotesSqlRead<Object> {
  const _RevisionCheck();

  @override
  Future<Object> run(Database db, Future<void> Function() checkpoint) async =>
      true;
}
