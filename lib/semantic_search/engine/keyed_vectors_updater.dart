import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:otzaria/core/netfree_certificates.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_models.dart';
import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:otzaria_search/semantic_search.dart';

/// התקנה או עדכון אחד של סט הוקטורים ושל המודל שלו, ב-[vectorsDir].
class KeyedVectorsRequest {
  const KeyedVectorsRequest({
    required this.vectorsDir,
    required this.libraryVersion,
    required this.catalogue,
    required this.cancel,
    this.client,
    this.libraryTag,
    this.localFiles = const {},
    this.fromDrive = false,
    this.checkOnly = false,
    this.onProgress,
  });

  final String vectorsDir;
  final int libraryVersion;
  final String? libraryTag;

  /// קטלוג המודלים של גרסת האפליקציה; המנוע אינו מוריד קטלוג אחר.
  final String catalogue;

  /// כל בקשה של המנוע נשלחת דרכו (כונן העדכון); `null` הוא הרשת.
  final http.Client? client;

  /// קבצים שכבר במחשב ואומתו, לפי הכתובת שהמנוע מבקש; אינם יורדים שוב.
  final Map<String, File> localFiles;
  final bool fromDrive;

  /// רק מה יותקן ([SemanticUpdateOutcome.plan]), בלי להוריד.
  final bool checkOnly;
  final SemanticCancelHandle cancel;
  final void Function(SemanticUpdateProgress progress)? onProgress;
}

/// מריץ [KeyedVectorsRequest] עד סופו; זורק [SemanticFailure].
typedef KeyedVectorsUpdate = Future<SemanticUpdateOutcome> Function(
  KeyedVectorsRequest request,
);

/// המנוע זוכר את הקטלוג לפי הכתובת ומסרב לגרסה ישנה ממנה; כתובת של גרסת
/// האפליקציה מתירה חזרה לגרסה קודמת שלה.
const String _catalogueUrl =
    'https://raw.githubusercontent.com/Otzaria/otzaria/'
    '${String.fromEnvironment('OTZARIA_BUILD_COMMIT', defaultValue: 'dev')}'
    '/assets/semantic/catalog.json';
const Duration _poll = Duration(milliseconds: 30);

/// [KeyedVectorsUpdate] במעדכן של המנוע. ההורדה מתחדשת מהקבצים החלקיים,
/// והסט המותקן מוחלף רק אחרי שהחדש ירד ואומת.
Future<SemanticUpdateOutcome> runKeyedVectorsUpdate(
  KeyedVectorsRequest request,
) async {
  if (request.cancel.isCancelled) {
    throw const SemanticFailure(SemanticFailureKind.cancelled);
  }
  final client = request.client;
  if (client == null) return runInDownloadIsolate(request);
  final SemanticUpdate update;
  try {
    update = SemanticUpdate.start(
      vectorsDir: request.vectorsDir,
      libraryVersion: request.libraryVersion,
      libraryTag: request.libraryTag,
      catalogUrl: _catalogueUrl,
      apiBase: 'https://api.github.com/repos/Otzaria/SeforimLibrary',
      webBase: 'https://github.com/Otzaria/SeforimLibrary',
      failWhenBusy: true,
      hostHttp: true,
      localSource: request.fromDrive,
      checkOnly: request.checkOnly,
    );
  } on SemanticSearchException catch (error) {
    throw keyedUpdateFailure(error);
  }
  final unlink = request.cancel.onCancel(update.cancel);
  _Exchange? exchange;
  try {
    while (true) {
      final progress = update.progress;
      request.onProgress?.call(progress);
      if (progress.state != 'running') break;
      final next = update.nextHttpRequest();
      if (next == null) {
        await Future<void>.delayed(_poll);
        continue;
      }
      // המנוע שולח בקשה אחת בכל פעם: בקשה חדשה פירושה שהקודמת ננטשה.
      exchange?.abandon();
      exchange = _Exchange(update, next)..start(request, client);
    }
    return update.wait();
  } on SemanticSearchException catch (error) {
    throw keyedUpdateFailure(error);
  } finally {
    unlink();
    exchange?.abandon();
    update.dispose();
  }
}

/// מריץ את [update] מול הרשת ב-isolate משלו: ב-isolate של הממשק כל מקטע
/// ממתין לציור המסך, וציור איטי עוצר את ההורדה.
@visibleForTesting
Future<SemanticUpdateOutcome> runInDownloadIsolate(
  KeyedVectorsRequest request, {
  KeyedVectorsUpdate update = runKeyedVectorsUpdate,
}) async {
  final certificates = await loadNetfreeCaBytes();
  final events = ReceivePort();
  SendPort? control;
  void cancel() => control?.send(false);
  events.listen((message) {
    if (message is SendPort) {
      control = message;
      message.send(!request.cancel.isCancelled);
    } else {
      request.onProgress?.call(message as SemanticUpdateProgress);
    }
  });
  final unlink = request.cancel.onCancel(cancel);
  try {
    return await _spawn((
      update: update,
      vectorsDir: request.vectorsDir,
      libraryVersion: request.libraryVersion,
      libraryTag: request.libraryTag,
      catalogue: request.catalogue,
      localFiles: request.localFiles,
      fromDrive: request.fromDrive,
      checkOnly: request.checkOnly,
      certificates: certificates,
      events: events.sendPort,
    ));
  } finally {
    unlink();
    events.close();
  }
}

typedef _IsolateJob = ({
  KeyedVectorsUpdate update,
  String vectorsDir,
  int libraryVersion,
  String? libraryTag,
  String catalogue,
  Map<String, File> localFiles,
  bool fromDrive,
  bool checkOnly,
  List<Uint8List> certificates,
  SendPort events,
});

// פונקציה נפרדת: closure בתוך הקוראת היה לוכד את ה-ReceivePort, שאינו עובר.
Future<SemanticUpdateOutcome> _spawn(_IsolateJob job) => Isolate.run(() async {
  trustCertificates(job.certificates);
  final cancel = SemanticCancelHandle();
  final client = http.Client();
  final start = Completer<bool>();
  final control = ReceivePort()
    ..listen((message) {
      if (start.isCompleted) {
        cancel.cancel();
      } else {
        start.complete(message as bool);
      }
    });
  try {
    // מחכים לאישור מהקורא לפני שהמנוע פותח קבצים או פונה לרשת.
    job.events.send(control.sendPort);
    if (!await start.future) {
      throw const SemanticFailure(SemanticFailureKind.cancelled);
    }
    return await job.update(
      KeyedVectorsRequest(
        vectorsDir: job.vectorsDir,
        libraryVersion: job.libraryVersion,
        libraryTag: job.libraryTag,
        catalogue: job.catalogue,
        client: client,
        localFiles: job.localFiles,
        fromDrive: job.fromDrive,
        checkOnly: job.checkOnly,
        cancel: cancel,
        onProgress: job.events.send,
      ),
    );
  } finally {
    client.close();
    control.close();
  }
}, debugName: 'semantic download');

/// הכשל של האפליקציה לכשל של מעדכן המנוע.
SemanticFailure keyedUpdateFailure(SemanticSearchException error) =>
    SemanticFailure(
      switch (error.kind) {
        'cancelled' => SemanticFailureKind.cancelled,
        'busy' => SemanticFailureKind.vectorsBusy,
        'insufficient_space' => SemanticFailureKind.insufficientDiskSpace,
        'network' => SemanticFailureKind.network,
        'rate_limited' => SemanticFailureKind.rateLimited,
        'update' => SemanticFailureKind.releaseMalformed,
        _ => SemanticFailureKind.internal,
      },
      error.message,
    );

/// בקשה אחת של המנוע והתשובה לה.
class _Exchange {
  _Exchange(this._update, this._request);

  final SemanticUpdate _update;
  final SemanticHttpRequest _request;
  final Completer<void> _abandoned = Completer<void>();

  /// אחרי הנטישה אין יותר קריאות אל המעדכן, שאולי כבר שוחרר.
  void abandon() {
    if (!_abandoned.isCompleted) _abandoned.complete();
  }

  void start(KeyedVectorsRequest request, http.Client client) =>
      unawaited(_run(request, client));

  Future<void> _run(KeyedVectorsRequest request, http.Client client) async {
    try {
      final local = _request.url == _catalogueUrl
          ? Stream.value(utf8.encode(request.catalogue))
          : request.localFiles[_request.url]?.openRead();
      if (local != null) {
        if (_update.respondHttp(_request.id, 200, const [])) await _pipe(local);
        return;
      }
      final sent = _answer(client);
      final timeout = _request.timeout;
      await (timeout == null ? sent : sent.timeout(timeout));
    } catch (error) {
      _end('$error');
      abandon();
    }
  }

  Future<void> _answer(http.Client client) async {
    final request =
        http.AbortableRequest(
            _request.method,
            Uri.parse(_request.url),
            abortTrigger: _abandoned.future,
          )
          ..followRedirects = _request.followRedirects
          ..headers.addAll({
            for (final (name, value) in _request.headers) name: value,
          });
    final response = await client.send(request);
    if (_abandoned.isCompleted ||
        !_update.respondHttp(_request.id, response.statusCode, [
          for (final MapEntry(:key, :value) in response.headers.entries)
            (key, value),
        ])) {
      await response.stream.listen((_) {}).cancel();
      return;
    }
    await _pipe(response.stream);
  }

  Future<void> _pipe(Stream<List<int>> body) async {
    await for (final chunk in body) {
      if (!await _send(chunk)) return;
    }
    _end();
  }

  /// `false` כשהמנוע אינו רוצה עוד את התשובה.
  Future<bool> _send(List<int> chunk) async {
    final bytes = chunk is Uint8List ? chunk : Uint8List.fromList(chunk);
    while (!_abandoned.isCompleted) {
      switch (_update.sendHttpBody(_request.id, bytes)) {
        case SemanticBodyResult.taken:
          return true;
        case SemanticBodyResult.gone:
          return false;
        case SemanticBodyResult.full:
          await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }
    return false;
  }

  void _end([String? error]) {
    if (!_abandoned.isCompleted) _update.endHttp(_request.id, error);
  }
}
