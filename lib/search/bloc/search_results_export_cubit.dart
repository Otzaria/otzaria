import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/search/utils/result_text_status.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

enum SearchResultsExportWarning {
  truncated,
  cancelled,
  indexChanged,
  missingResults,
  unavailableText,
  restrictedBook,
  sizeLimit,
  failed,
}

class SearchResultsExportState {
  const SearchResultsExportState({
    this.isLoading = true,
    this.collected = 0,
    this.text = '',
    this.warnings = const {},
  });

  final bool isLoading;
  final int collected;
  final String text;
  final Set<SearchResultsExportWarning> warnings;
  bool get isPartial => warnings.isNotEmpty;
}

@immutable
class PreparedSearchResultExport {
  const PreparedSearchResultExport({required String this.text, this.onAccepted})
    : _characterCount = 0,
      onBudgeted = null;

  const PreparedSearchResultExport.blocks({
    required int characterCount,
    this.onBudgeted,
    required this.onAccepted,
  }) : assert(characterCount > 0),
       text = null,
       _characterCount = characterCount;

  final String? text;
  final int _characterCount;
  int get characterCount => text?.length ?? _characterCount;

  /// שומר מכסה פנימית למופעים הבאים באותו עמוד.
  final void Function()? onBudgeted;

  /// מוסיף לפלט רק לאחר אימות העמוד, ללא עבודה אסינכרונית.
  final void Function()? onAccepted;
}

/// מייצא מופעים מכל העמודים, בלי לשנות את הרשימה או לבטל את החיפוש שבמסך.
class SearchResultsExportCubit extends Cubit<SearchResultsExportState> {
  SearchResultsExportCubit({
    required String query,
    required int total,
    required SearchEngineRequest request,
    required SearchRepository repository,
    required Future<String?> Function(SearchResult) formatResult,
    bool truncated = false,
    int pageSize = 200,
    int maxResults = 50000,
    int maxCharacters = 5 * 1024 * 1024,
  }) : this.prepared(
         query: query,
         total: total,
         request: request,
         repository: repository,
         prepareResult: (result) async {
           final text = await formatResult(result);
           return text == null ? null : PreparedSearchResultExport(text: text);
         },
         truncated: truncated,
         pageSize: pageSize,
         maxResults: maxResults,
         maxCharacters: maxCharacters,
       );

  SearchResultsExportCubit.prepared({
    required this.query,
    required this.total,
    required SearchEngineRequest request,
    required this._repository,
    required this._prepareResult,
    bool truncated = false,
    this.pageSize = 200,
    this.maxResults = 50000,
    this.maxCharacters = 5 * 1024 * 1024,
    this.reservedCharacters = 0,
  }) : assert(pageSize > 0),
       assert(maxResults > 0),
       assert(maxCharacters > 0),
       assert(reservedCharacters >= 0),
       _request = request.copyWith(
         grouping: null,
         cancelRequestId: LexicalSearchRequestIds.next(),
       ),
       super(
         SearchResultsExportState(
           warnings: {if (truncated) SearchResultsExportWarning.truncated},
         ),
       );

  final String query;
  final int total;
  final int pageSize;

  /// הייצוא ללוח דורש String מלא. התקציב מגביל גם טקסט וגם מטמוני מקורות,
  /// ונעצרים בגבול מופע עם אזהרה גלויה במקום לחתוך טקסט או למצות זיכרון.
  final int maxResults;
  final int maxCharacters;
  final int reservedCharacters;
  final SearchRepository _repository;
  final SearchEngineRequest _request;
  final Future<PreparedSearchResultExport?> Function(SearchResult)
  _prepareResult;
  final _text = StringBuffer();
  final _seen = <(String, BigInt, bool)>{};
  Future<void>? _loading;
  bool _cancelled = false;

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    if (_cancelled || isClosed) return;
    var offset = 0;
    var characters = reservedCharacters;
    if (characters > maxCharacters) {
      _finish(SearchResultsExportWarning.sizeLimit);
      return;
    }
    try {
      while (!_cancelled && !isClosed && offset < total) {
        if (offset >= maxResults) {
          _finish(SearchResultsExportWarning.sizeLimit);
          return;
        }
        final remaining = total - offset;
        final requested = remaining < pageSize ? remaining : pageSize;
        final available = maxResults - offset;
        final limit = available < requested ? available : requested;
        final results = await _repository.searchTexts(
          _request.copyWith(limit: limit, offset: offset),
        );
        if (_cancelled || isClosed) return;
        if (results.isEmpty) {
          _finish(SearchResultsExportWarning.missingResults);
          return;
        }
        final preparedPage = <PreparedSearchResultExport>[];
        final warnings = {...state.warnings};
        var sizeLimitReached = false;
        for (final result in results) {
          if (_cancelled || isClosed) return;
          if (!_seen.add((result.filePath, result.segment, result.isPdf))) {
            warnings.add(SearchResultsExportWarning.missingResults);
            continue;
          }
          final prepared = await _prepareResult(result);
          if (_cancelled || isClosed) return;
          if (prepared == null) {
            warnings.add(SearchResultsExportWarning.restrictedBook);
            continue;
          }
          final separatorLength = characters == reservedCharacters ? 0 : 2;
          final nextCharacters =
              characters + separatorLength + prepared.characterCount;
          if (nextCharacters > maxCharacters) {
            sizeLimitReached = true;
            break;
          }
          prepared.onBudgeted?.call();
          characters = nextCharacters;
          if (!hasCopyableResultText(result) ||
              result.textStatus != TextStatus.ok) {
            warnings.add(SearchResultsExportWarning.unavailableText);
          }
          preparedPage.add(prepared);
        }
        // ההכנה קוראת מדיניות מהמקור, שעשוי להתחלף אחרי שליפת העמוד.
        if (_request.expectedSnapshot case final expected?) {
          await _repository.verifySearchSnapshot(expected, request: _request);
          if (_cancelled || isClosed) return;
        }
        _commitPage(preparedPage, warnings);
        if (sizeLimitReached) {
          _finish(SearchResultsExportWarning.sizeLimit);
          return;
        }
        // ה-offset סופר תוצאות שהמנוע החזיר, גם כשנפסלה כפילות בפלט.
        offset += results.length;
        if (results.length < limit && offset < total) {
          _finish(SearchResultsExportWarning.missingResults);
          return;
        }
      }
      if (!_cancelled && !isClosed) _finish();
    } on SearchSnapshotChanged {
      if (!_cancelled && !isClosed) {
        _finish(SearchResultsExportWarning.indexChanged);
      }
    } catch (error, stack) {
      if (_cancelled || isClosed) return;
      debugPrint('Search results export failed: $error\n$stack');
      _finish(SearchResultsExportWarning.failed);
    }
  }

  void _commitPage(
    List<PreparedSearchResultExport> page,
    Set<SearchResultsExportWarning> warnings,
  ) {
    var accepted = 0;
    try {
      for (final result in page) {
        result.onAccepted?.call();
        if (result.text case final text?) {
          if (_text.isNotEmpty) _text.writeln('\n');
          _text.write(text);
        }
        accepted++;
      }
    } finally {
      if (accepted > 0 || warnings.length != state.warnings.length) {
        emit(
          SearchResultsExportState(
            collected: state.collected + accepted,
            warnings: Set.unmodifiable(warnings),
          ),
        );
      }
    }
  }

  void _finish([SearchResultsExportWarning? warning]) {
    final text = _text.toString();
    _text.clear();
    _seen.clear();
    emit(
      SearchResultsExportState(
        isLoading: false,
        collected: state.collected,
        text: text,
        warnings: Set.unmodifiable({...state.warnings, ?warning}),
      ),
    );
  }

  Future<void> cancel() async {
    if (_cancelled || !state.isLoading || isClosed) return;
    _cancelled = true;
    _finish(SearchResultsExportWarning.cancelled);
    if (_loading != null) await _cancelEngine();
  }

  Future<void> _cancelEngine() async {
    try {
      await _repository.cancelLexicalSearch(_request.cancelRequestId!);
    } catch (error, stack) {
      debugPrint('Search export cancellation failed: $error\n$stack');
    }
  }

  @override
  Future<void> close() async {
    await cancel();
    await super.close();
  }
}
