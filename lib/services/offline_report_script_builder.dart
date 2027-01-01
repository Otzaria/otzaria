import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:otzaria/core/messages/report_messages.dart';
import 'package:otzaria/core/user_state/pending_report_store.dart';
import 'package:otzaria/services/offline_report_windows_script.dart';

/// מערכת ההפעלה של המחשב המחובר שאליו מיועד סקריפט השליחה האופליין.
enum OfflineSendScriptTarget { windows, unix }

/// תוצר בניית סקריפט השליחה: תוכן הקובץ ושם הקובץ המתאים.
class OfflineSendScript {
  final String content;
  final String fileName;

  const OfflineSendScript({required this.content, required this.fileName});
}

const String _psBodyMarker = 'OTZARIA_REPORTS_PS_BODY';
const String _psDataMarker = 'OTZARIA_REPORTS_DATA';
const String _psFileVariable = 'OTZARIA_REPORTS_FILE';
const String _psModeVariable = 'OTZARIA_REPORTS_MODE';
const String _psStyleVariable = 'OTZARIA_REPORTS_STYLE';

/// שרת הדיווחים מגביל לכל כתובת IP עד [_rateLimitBatchSize] ניסיונות בדקה
/// לכל נתיב דיווח; שליחה רצופה מעבר לכך נחסמת ב-429 (issue #1074).
const int _rateLimitBatchSize = 8;
const int _rateLimitPauseSeconds = 65;

const String _rerunSafeNote =
    'ניתן להריץ קובץ זה שוב בבטחה - דיווח שכבר נשלח מסונן אוטומטית בשרת '
    'ולא יישלח פעמיים.';

const String _pauseExplanation =
    'שרת הדיווחים מקבל עד $_rateLimitBatchSize דיווחים בדקה לכל סוג, לכן ממתינים '
    '$_rateLimitPauseSeconds שניות לפני המשך השליחה. נא לא לסגור את החלון - '
    'השליחה תמשיך אוטומטית.';

const String _imagesNotConfirmed =
    'השרת לא אישר שכל התמונות נשמרו; הדיווח עדיין שמור באוצריא';

/// הדיווחים השמורים של סוג אחד (ספרים, תוכנה או תוספים) לשליחה מהסקריפט.
class OfflineReportBatch {
  /// [payloads] - גופי ה-JSON לשליחה, [ids] - מזהה קריא לכל דיווח (מיושר
  /// ל-payloads), [labels] - השם שמוצג לכל דיווח ופרט נוסף, למשל ספר ומיקום.
  /// [confirmsImages] - השרת מאשר כמה תמונות נשמרו, ובלי אישור מלא זה כשל.
  const OfflineReportBatch({
    required this.endpoint,
    required this.payloads,
    required this.ids,
    required this.labels,
    this.confirmsImages = false,
  });

  final String endpoint;
  final List<Map<String, dynamic>> payloads;
  final List<String> ids;
  final List<({String title, String detail})> labels;
  final bool confirmsImages;

  int _expectedImages(int i) {
    if (!confirmsImages) return 0;
    final attachments = payloads[i]['attachments'];
    final images = attachments is Map ? attachments['images'] : null;
    return images is List ? images.length : 0;
  }
}

/// תור של סוג אחד לייצוא. כל דיווח נקרא ומקודד לבדו ב-isolate, כי תור של
/// דיווחים עם מצורפים גדול מכדי להיטען כולו לזיכרון.
class OfflineReportQueue {
  const OfflineReportQueue({
    required this.store,
    required this.kind,
    required this.additionalKind,
    required this.header,
    required this.batchOf,
    this.isReadable,
    this.scanWithout = const [],
  });

  final PendingReportStore store;
  final String kind;
  final String additionalKind;

  /// אצווה ריקה עם פרטי היעד של הסוג.
  final OfflineReportBatch header;

  /// האצווה של שורה אחת, ריקה כשאין מה לשלוח. סטטית, כי היא רצה ב-isolate.
  final OfflineReportBatch Function(PendingReport row) batchOf;

  /// בדיקת שורה לפני בחירת יעד, בלי לבנות את גוף הבקשה.
  final bool Function(PendingReport row)? isReadable;
  final List<String> scanWithout;

  /// השורות שניתן לשלוח; [isPartial] כשחלק מהתור לא נקרא.
  Future<({List<int> rowIds, bool isPartial})> readableRows() async {
    final List<int> rowIds;
    try {
      rowIds = await store.listRowIds(
        kind,
        additionalKind: additionalKind,
        afterId: 0,
        limit: 1 << 30,
      );
    } catch (_) {
      return (rowIds: <int>[], isPartial: true);
    }
    final validate = isReadable;
    if (validate == null) return (rowIds: rowIds, isPartial: false);
    final readable = <int>[];
    var isPartial = false;
    for (final rowId in rowIds) {
      try {
        if (await store.mapRow(
              kind,
              rowId,
              validate,
              additionalKind: additionalKind,
              omitFields: scanWithout,
            ) ??
            false) {
          readable.add(rowId);
        }
      } catch (_) {
        isPartial = true;
      }
    }
    return (rowIds: readable, isPartial: isPartial);
  }

  Future<R?> _mapRow<R>(int rowId, R Function(PendingReport row) map) =>
      store.mapRow(kind, rowId, map, additionalKind: additionalKind);

  static Uint8List? Function(PendingReport) _encoder(
    OfflineReportBatch Function(PendingReport) batchOf,
    OfflineSendScriptTarget target,
    int index,
  ) => (row) {
    final batch = batchOf(row);
    return batch.payloads.isEmpty
        ? null
        : utf8.encode(_scriptItem(target, batch, 0, index));
  };
}

/// שם קובץ הסקריפט, בלי הסיומת.
const String offlineSendScriptBaseName = 'otzaria_send_reports';

String offlineSendScriptFileName(OfflineSendScriptTarget target) =>
    '$offlineSendScriptBaseName.'
    '${target == OfflineSendScriptTarget.windows ? 'bat' : 'sh'}';

/// בונה סקריפט אחד ששולח את כל הדיווחים השמורים מכל הסוגים, מותאם למערכת
/// ההפעלה של המחשב המחובר שבו יופעל (issue #7873). סוג בלי דיווחים מדולג.
/// תור שלם נכתב ב-[writeOfflineReportScript], שאינו מחזיק את כולו בזיכרון.
OfflineSendScript buildOfflineReportScript({
  required OfflineSendScriptTarget target,
  required List<OfflineReportBatch> batches,
}) {
  final nonEmpty = batches.where((b) => b.payloads.isNotEmpty).toList();
  final total = nonEmpty.fold<int>(0, (n, batch) => n + batch.payloads.length);
  final buffer = StringBuffer(_scriptStart(target, total));
  var index = 0;
  for (final batch in nonEmpty) {
    buffer.write(_scriptBatchStart(target, nonEmpty, batch));
    for (var i = 0; i < batch.payloads.length; i++) {
      buffer.write(_scriptItem(target, batch, i, index++));
    }
  }
  buffer.write(_scriptEnd(target));
  return OfflineSendScript(
    content: buffer.toString(),
    fileName: offlineSendScriptFileName(target),
  );
}

/// כותב ל-[file] את הסקריפט של [buildOfflineReportScript] מתוך התורים, כשרק
/// דיווח אחד נמצא בזיכרון. `rowIds` מגיעים מ-[OfflineReportQueue.readableRows].
Future<({int written, bool isPartial})> writeOfflineReportScript({
  required OfflineSendScriptTarget target,
  required List<({OfflineReportQueue queue, List<int> rowIds})> queues,
  required File file,
}) async {
  final nonEmpty = queues.where((q) => q.rowIds.isNotEmpty).toList();
  final headers = [for (final q in nonEmpty) q.queue.header];
  final total = nonEmpty.fold<int>(0, (n, q) => n + q.rowIds.length);
  final output = await file.open(mode: FileMode.write);
  var written = 0;
  var isPartial = false;
  try {
    await output.writeString(_scriptStart(target, total));
    for (final (:queue, :rowIds) in nonEmpty) {
      await output.writeString(
        _scriptBatchStart(target, headers, queue.header),
      );
      for (final rowId in rowIds) {
        final Uint8List? item;
        try {
          item = await queue._mapRow<Uint8List?>(
            rowId,
            OfflineReportQueue._encoder(queue.batchOf, target, written),
          );
        } catch (_) {
          isPartial = true;
          continue;
        }
        // null: הדיווח כבר לא בתור או אינו ניתן לשליחה.
        if (item == null) continue;
        await output.writeFrom(item);
        written++;
      }
    }
    await output.writeString(_scriptEnd(target));
  } finally {
    await output.close();
  }
  return (written: written, isPartial: isPartial);
}

String _scriptStart(OfflineSendScriptTarget target, int total) =>
    switch (target) {
      OfflineSendScriptTarget.windows => _crlf(_windowsStart()),
      OfflineSendScriptTarget.unix => _unixStart(total),
    };

String _scriptBatchStart(
  OfflineSendScriptTarget target,
  List<OfflineReportBatch> batches,
  OfflineReportBatch batch,
) => switch (target) {
  OfflineSendScriptTarget.windows => '',
  OfflineSendScriptTarget.unix =>
    "endpoint='${batch.endpoint}'\n"
        'endpoint_index='
        '${batches.indexWhere((b) => b.endpoint == batch.endpoint)}\n',
};

String _scriptItem(
  OfflineSendScriptTarget target,
  OfflineReportBatch batch,
  int i,
  int index,
) {
  final payload = batch.payloads[i];
  final expectedImages = batch._expectedImages(i);
  final requiresLinkTarget = payload['report_kind'] == 'link_target';
  final linkProblem = payload['link_problem'];
  final requiresLinkProblem =
      requiresLinkTarget && linkProblem != null && linkProblem != 'target';
  switch (target) {
    case OfflineSendScriptTarget.windows:
      // ConvertFrom-Json נכשל על JSON של מגה-בתים, ולכן פרטי הדיווח בשורה נפרדת.
      final meta = jsonEncode({
        'id': batch.ids[i],
        'title': batch.labels[i].title,
        'detail': batch.labels[i].detail,
        'endpoint': batch.endpoint,
        'images': expectedImages,
        'link': requiresLinkTarget,
        'linkProblem': requiresLinkProblem,
      });
      return _crlf('#$meta\n${jsonEncode(payload)}\n');
    case OfflineSendScriptTarget.unix:
      final delimiter = 'OTZARIA_PAYLOAD_$index';
      return 'send_one ${_shellSingleQuote(batch.ids[i])} '
          "${requiresLinkTarget ? 1 : 0} ${requiresLinkProblem ? 1 : 0} $expectedImages <<'$delimiter'\n"
          '${jsonEncode(payload)}\n'
          '$delimiter\n';
  }
}

String _scriptEnd(OfflineSendScriptTarget target) => switch (target) {
  OfflineSendScriptTarget.windows => '',
  OfflineSendScriptTarget.unix => _unixEnd(),
};

/// cmd.exe דורש CRLF; מנרמלים קודם ל-LF כדי שמקור CRLF לא ייצור \r\r\n.
String _crlf(String text) =>
    text.replaceAll('\r\n', '\n').replaceAll('\n', '\r\n');

/// תחילת קובץ .bat קריא: שורת הפעלה שמחלצת את גוף ה-PowerShell שבין הסמנים.
/// אחריו שתי שורות לכל דיווח, פרטים ו-JSON. שורת הפרטים פותחת ב-#, והסקריפט
/// מחליף אותו ב-+ כשהדיווח נשלח.
String _windowsStart() {
  // Windows פותח מסוף גלוי לכל bat. הוא נסגר מיד, והחלון נפתח ממסוף ממוזער
  // ש-PowerShell מסתיר, כך ש-PowerShell עולה פעם אחת בלבד.
  // chcp 65001 כדי שהודעות ההתקדמות בעברית יוצגו בקונסול ולא כג'יבריש.
  return '''@echo off
setlocal EnableExtensions DisableDelayedExpansion
set "$_psFileVariable=%~f0"
if not defined $_psModeVariable set "$_psModeVariable=window" & set "$_psStyleVariable=-WindowStyle Hidden" & start "" /min "%ComSpec%" /d /v:off /c ""%%$_psFileVariable%%"" & exit /b
chcp 65001>nul
powershell %$_psStyleVariable% -NoProfile -ExecutionPolicy Bypass -Command "\$r=New-Object IO.StreamReader(\$env:$_psFileVariable,[Text.Encoding]::UTF8); \$s=[char]35+'$_psBodyMarker'; \$e=[char]35+'$_psDataMarker'; while((\$l=\$r.ReadLine()) -ne \$null -and \$l -cne \$s){}; \$b=New-Object Text.StringBuilder; while((\$l=\$r.ReadLine()) -ne \$null -and \$l -cne \$e){[void]\$b.AppendLine(\$l)}; \$r.Close(); iex \$b.ToString()"
exit /b %ERRORLEVEL%
#$_psBodyMarker
${_windowsPowerShellBody()}
#$_psDataMarker
''';
}

String _windowsPowerShellBody() => offlineReportWindowsScriptBody
    .replaceAll('__RATE_LIMIT__', '$_rateLimitBatchSize')
    .replaceAll('__PAUSE_SECONDS__', '$_rateLimitPauseSeconds')
    .replaceAll('__IMAGES_NOTE__', _imagesNotConfirmed)
    .replaceAll('__PAUSE_NOTE__', _pauseExplanation)
    .replaceAll('__RERUN_NOTE__', _rerunSafeNote)
    .replaceAll('__DATA_MARKER__', _psDataMarker)
    .replaceAll('__WINDOW_TITLE__', ReportMessages.offlineScriptWindowTitle);

/// תחילת קובץ .sh ל-Linux/macOS: הפונקציה ששולחת דיווח אחד ב-curl.
String _unixStart(int total) {
  final buffer = StringBuffer()
    ..writeln('#!/usr/bin/env bash')
    ..writeln('total=$total')
    ..writeln('sent=0')
    ..writeln('failed=0')
    ..writeln('index=0')
    ..writeln('attempts_by_endpoint=()')
    ..writeln('results=""')
    ..writeln('response_file="\$(mktemp)" || exit 1')
    ..writeln('trap \'rm -f "\$response_file"\' EXIT')
    ..writeln('')
    // הגוף מגיע ב-stdin ולא מ-heredoc בתוך $(): bash 3.2 (macOS) נכשל בפענוח
    // heredoc עם גרשיים או סוגריים לא מאוזנים בתוך command substitution.
    ..writeln('send_one() {')
    ..writeln('  local id="\$1"')
    ..writeln('  local requires_link_target="\$2"')
    ..writeln('  local requires_link_problem="\$3"')
    ..writeln('  local expected_images="\$4"')
    ..writeln('  local body code line supported transport_ok')
    ..writeln('  body="\$(cat)"')
    ..writeln('  index=\$((index + 1))')
    ..writeln('  echo "שולח דיווח \${index} מתוך \${total}..."')
    ..writeln(
      '  if { [ "\$requires_link_target" = "1" ] || [ "\$expected_images" -gt 0 ]; } && ! command -v python3 >/dev/null 2>&1; then',
    )
    ..writeln('    failed=\$((failed + 1))')
    ..writeln(
      '    line="נכשל: \$id (לשליחת הצעות קישור נדרש Python 3.)"',
    )
    ..writeln(
      '    if [ "\$expected_images" -gt 0 ]; then line="נכשל: \$id (לשליחת דיווחים עם תמונות נדרש Python 3.)"; fi',
    )
    ..writeln('  else')
    ..writeln(
      '    local attempts="\${attempts_by_endpoint[endpoint_index]:-0}"',
    )
    ..writeln(
      '    if [ "\$attempts" -gt 0 ] && [ \$((attempts % $_rateLimitBatchSize)) -eq 0 ]; then',
    )
    ..writeln("      echo '$_pauseExplanation'")
    ..writeln('      sleep $_rateLimitPauseSeconds')
    ..writeln('    fi')
    ..writeln('    attempts_by_endpoint[endpoint_index]=\$((attempts + 1))')
    ..writeln('    : > "\$response_file"')
    ..writeln(
      "    if code=\$(printf '%s' \"\$body\" | curl -s -o \"\$response_file\" -w '%{http_code}' -X POST -H 'Content-Type: application/json; charset=utf-8' --data-binary @- \"\$endpoint\"); then transport_ok=1; else transport_ok=0; fi",
    )
    ..writeln('    supported=1')
    ..writeln('    if [ "\$requires_link_target" = "1" ]; then')
    ..writeln('      supported=0')
    ..writeln(
      '''      if python3 -c 'import json,sys; value=json.load(sys.stdin); sys.exit(0 if isinstance(value,dict) and value.get("link_target_supported") is True and (sys.argv[1] == "0" or value.get("link_problem_supported") is True) else 1)' "\$requires_link_problem" < "\$response_file" 2>/dev/null; then supported=1; fi''',
    )
    ..writeln('    elif [ "\$expected_images" -gt 0 ]; then')
    ..writeln('      supported=0')
    ..writeln(
      '''      if python3 -c 'import json,sys; value=json.load(sys.stdin); images=value.get("images") if isinstance(value,dict) and value.get("success") is True else None; sys.exit(0 if type(images) is int and images >= int(sys.argv[1]) else 1)' "\$expected_images" < "\$response_file" 2>/dev/null; then supported=1; fi''',
    )
    ..writeln('    fi')
    ..writeln(
      '    if [ "\$transport_ok" = "1" ] && [ "\$code" = "200" ] && [ "\$supported" = "1" ]; then',
    )
    ..writeln('      sent=\$((sent + 1))')
    ..writeln('      line="נשלח: \${id}"')
    ..writeln('    else')
    ..writeln('      failed=\$((failed + 1))')
    ..writeln('      line="נכשל: \${id} (סטטוס \${code})"')
    ..writeln(
      '      if [ "\$requires_link_target" = "1" ] && [ "\$supported" = "0" ]; then line="נכשל: \${id} (השרת לא אישר תמיכה בהצעות קישור)"; fi',
    )
    ..writeln(
      '      if [ "\$expected_images" -gt 0 ] && [ "\$transport_ok" = "1" ] && [ "\$code" = "200" ]; then line="נכשל: \${id} ($_imagesNotConfirmed)"; fi',
    )
    ..writeln('    fi')
    ..writeln('  fi')
    ..writeln('  results="\${results}\\n\${line}"')
    ..writeln('  echo "\$line"')
    ..writeln('}')
    ..writeln('');
  return buffer.toString();
}

/// סוף קובץ ה-.sh: סיכום בחלון גרפי (zenity/kdialog/osascript), עם נפילה חזרה
/// לפלט במסוף אם אין כלי גרפי.
String _unixEnd() {
  final buffer = StringBuffer()
    ..writeln('')
    ..writeln(
      'summary="נשלחו בהצלחה: \${sent}\\nנכשלו: \${failed}\\n\${results}\\n\\n$_rerunSafeNote"',
    )
    ..writeln('tmp="\$(mktemp)"')
    ..writeln("printf '%b\\n' \"\$summary\" > \"\$tmp\"")
    ..writeln('if command -v zenity >/dev/null 2>&1; then')
    ..writeln(
      "  zenity --text-info --filename=\"\$tmp\" --title='${ReportMessages.offlineScriptWindowTitle}'",
    )
    ..writeln('elif command -v kdialog >/dev/null 2>&1; then')
    ..writeln(
      "  kdialog --title '${ReportMessages.offlineScriptWindowTitle}' --textbox \"\$tmp\"",
    )
    ..writeln('elif command -v osascript >/dev/null 2>&1; then')
    ..writeln(
      "  osascript -e \"display dialog (do shell script \\\"cat \\\" & quoted form of \\\"\$tmp\\\") buttons {\\\"סגור\\\"} with title \\\"${ReportMessages.offlineScriptWindowTitle}\\\"\" >/dev/null 2>&1",
    )
    ..writeln('else')
    ..writeln("  cat \"\$tmp\"")
    ..writeln('fi')
    ..writeln('rm -f "\$tmp"')
    ..writeln('if [ "\$failed" -gt 0 ]; then exit 1; fi');

  return buffer.toString();
}

String _shellSingleQuote(String value) {
  return "'${value.replaceAll("'", r"'\''")}'";
}
