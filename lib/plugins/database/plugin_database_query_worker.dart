import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:otzaria/data/sqlite/sqlite3_api.dart' as sqlite3_pkg;
import 'package:otzaria/utils/text/text_manipulation.dart'
    show HolyNameStyle, replaceHolyNames;

import 'plugin_database_service.dart' show PluginDatabaseException;

class PluginDatabaseQueryRequest {
  final String databasePath;
  final String sourceId;
  final String sql;
  final List<Object?> params;
  final String rowFormat;
  final int effectiveLimit;
  final int offset;
  final int maxResultBytes;

  /// שם הוי"ה במחרוזות התוצאה מוחלף לסגנון הזה.
  final HolyNameStyle? holyNameStyle;

  const PluginDatabaseQueryRequest({
    required this.databasePath,
    required this.sourceId,
    required this.sql,
    required this.params,
    required this.rowFormat,
    required this.effectiveLimit,
    required this.offset,
    required this.maxResultBytes,
    this.holyNameStyle,
  });
}

class _DatabaseQueryWorkerMessage {
  final SendPort responsePort;
  final PluginDatabaseQueryRequest request;

  const _DatabaseQueryWorkerMessage(this.responsePort, this.request);
}

Future<Map<String, dynamic>> runPluginDatabaseQueryWorker(
  PluginDatabaseQueryRequest request, {
  required Duration timeout,
}) {
  final responsePort = ReceivePort();
  final errorPort = ReceivePort();
  final completer = Completer<Map<String, dynamic>>();
  Isolate? isolate;
  var disposed = false;

  responsePort.listen((message) {
    if (completer.isCompleted || message is! Map) return;
    final response = Map<String, dynamic>.from(message);
    final error = response['error'];
    if (error is Map) {
      final errorMap = Map<String, dynamic>.from(error);
      completer.completeError(
        PluginDatabaseException(
          errorMap['code'] as String? ?? 'database.query_failed',
          errorMap['message'] as String? ?? 'Database query failed',
        ),
      );
      return;
    }
    final result = response['result'];
    if (result is Map) {
      completer.complete(Map<String, dynamic>.from(result));
      return;
    }
    completer.completeError(
      const PluginDatabaseException(
        'database.query_failed',
        'Database worker returned an invalid response',
      ),
    );
  });
  errorPort.listen((message) {
    if (completer.isCompleted) return;
    final parts = message is List ? message : const [];
    completer.completeError(
      PluginDatabaseException(
        'database.query_failed',
        parts.isEmpty ? 'Database worker failed' : '${parts.first}',
      ),
    );
  });

  final timeoutTimer = Timer(timeout, () {
    if (!completer.isCompleted) {
      completer.completeError(
        PluginDatabaseException(
          'database.query_timeout',
          'Database query exceeded ${timeout.inMilliseconds}ms',
        ),
      );
    }
  });
  final result = completer.future.whenComplete(() {
    disposed = true;
    timeoutTimer.cancel();
    // ניתוק ה-finalizer של SQLite חייב להסתיים לפני עצירת ה-isolate.
    isolate?.kill(priority: Isolate.beforeNextEvent);
    responsePort.close();
    errorPort.close();
  });

  try {
    final spawn = Isolate.spawn(
      _databaseQueryWorkerMain,
      _DatabaseQueryWorkerMessage(responsePort.sendPort, request),
      onError: errorPort.sendPort,
      errorsAreFatal: true,
    );
    unawaited(
      spawn.then<void>(
        (worker) {
          isolate = worker;
          if (disposed) worker.kill(priority: Isolate.beforeNextEvent);
        },
        onError: (Object error, StackTrace stackTrace) {
          if (!completer.isCompleted) {
            completer.completeError(
              PluginDatabaseException(
                'database.query_failed',
                'Failed to start database worker: $error',
              ),
              stackTrace,
            );
          }
        },
      ),
    );
  } catch (error, stackTrace) {
    if (!completer.isCompleted) {
      completer.completeError(
        PluginDatabaseException(
          'database.query_failed',
          'Failed to start database worker: $error',
        ),
        stackTrace,
      );
    }
  }
  return result;
}

void _databaseQueryWorkerMain(_DatabaseQueryWorkerMessage message) {
  try {
    message.responsePort.send({
      'result': _executeDatabaseQuery(message.request),
    });
  } on PluginDatabaseException catch (error) {
    message.responsePort.send({
      'error': {'code': error.code, 'message': error.message},
    });
  } catch (error) {
    message.responsePort.send({
      'error': {
        'code': 'database.query_failed',
        'message': 'Database query failed: $error',
      },
    });
  }
}

Map<String, dynamic> _executeDatabaseQuery(PluginDatabaseQueryRequest request) {
  final database = sqlite3_pkg.sqlite3.open(
    request.databasePath,
    mode: sqlite3_pkg.OpenMode.readOnly,
  );
  final stopwatch = Stopwatch()..start();
  try {
    database.execute('PRAGMA query_only = ON');
    final resultSet = database.select(request.sql, request.params);
    stopwatch.stop();
    final columns = resultSet.columnNames;
    final hasMore = resultSet.length > request.effectiveLimit;
    final rawRows = hasMore
        ? resultSet.take(request.effectiveLimit).toList()
        : resultSet.toList();
    var resultBytes = 0;

    // המכסה נמדדת על הערך השמור; ההחלפה אינה מאריכה את שם הוי"ה.
    final holyNameStyle = request.holyNameStyle;
    Object? checkedValue(Object? value) {
      resultBytes += estimatePluginDatabaseValueBytes(value);
      if (resultBytes > request.maxResultBytes) {
        throw PluginDatabaseException(
          'database.query_too_large',
          'Query result exceeds maxResultBytes (${request.maxResultBytes})',
        );
      }
      if (holyNameStyle != null && value is String) {
        return replaceHolyNames(value, style: holyNameStyle);
      }
      return value;
    }

    final List<dynamic> rows;
    if (request.rowFormat == 'object') {
      final seen = <String>{};
      for (final column in columns) {
        if (!seen.add(column)) {
          throw PluginDatabaseException(
            'database.invalid_spec',
            'Duplicate column name "$column" in result set — add "as" aliases to disambiguate',
          );
        }
      }
      rows = rawRows.map((row) {
        final object = <String, dynamic>{};
        for (var index = 0; index < columns.length; index++) {
          object[columns[index]] = checkedValue(row.columnAt(index));
        }
        return object;
      }).toList();
    } else {
      rows = rawRows
          .map((row) => row.values.map(checkedValue).toList())
          .toList();
    }

    return {
      'meta': {
        'sourceId': request.sourceId,
        'rowCount': rows.length,
        'limit': request.effectiveLimit,
        'offset': request.offset,
        'hasMore': hasMore,
        'elapsedMs': stopwatch.elapsedMilliseconds,
      },
      'columns': columns.map((column) => {'name': column}).toList(),
      'rows': rows,
    };
  } finally {
    database.close();
  }
}

int estimatePluginDatabaseValueBytes(Object? value) {
  if (value == null) return 0;
  if (value is String) return value.codeUnits.length * 2;
  if (value is Uint8List) return value.length;
  return 8;
}
