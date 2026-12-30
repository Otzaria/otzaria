import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:otzaria/core/messages/report_messages.dart';
import 'package:otzaria/core/user_state/pending_report_store.dart';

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
  /// ל-payloads), [idField] - שם שדה המזהה בתוך ה-payload (להצגה ב-PowerShell).
  /// [confirmsImages] - השרת מאשר כמה תמונות נשמרו, ובלי אישור מלא זה כשל.
  const OfflineReportBatch({
    required this.endpoint,
    required this.payloads,
    required this.ids,
    required this.idField,
    this.confirmsImages = false,
  });

  final String endpoint;
  final List<Map<String, dynamic>> payloads;
  final List<String> ids;
  final String idField;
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
  final buffer = StringBuffer(_scriptStart(target, nonEmpty, total));
  var index = 0;
  for (final batch in nonEmpty) {
    buffer.write(_scriptBatchStart(target, nonEmpty, batch));
    for (var i = 0; i < batch.payloads.length; i++) {
      buffer.write(_scriptItem(target, batch, i, index++));
    }
    buffer.write(_scriptBatchEnd(target));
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
    await output.writeString(_scriptStart(target, headers, total));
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
      await output.writeString(_scriptBatchEnd(target));
    }
    await output.writeString(_scriptEnd(target));
  } finally {
    await output.close();
  }
  return (written: written, isPartial: isPartial);
}

String _scriptStart(
  OfflineSendScriptTarget target,
  List<OfflineReportBatch> batches,
  int total,
) => switch (target) {
  OfflineSendScriptTarget.windows => _crlf(_windowsStart(batches, total)),
  OfflineSendScriptTarget.unix => _unixStart(total),
};

String _scriptBatchStart(
  OfflineSendScriptTarget target,
  List<OfflineReportBatch> batches,
  OfflineReportBatch batch,
) => switch (target) {
  OfflineSendScriptTarget.windows => _crlf("\$payloadLines = @'\n"),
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
  switch (target) {
    case OfflineSendScriptTarget.windows:
      // ConvertFrom-Json נכשל על JSON של מגה-בתים, ולכן המזהה בשורה נפרדת.
      final id = batch.ids[i].replaceAll(RegExp(r'[\r\n]'), ' ');
      final meta = expectedImages == 0
          ? ''
          : '#images=$expectedImages id=$id\n';
      return _crlf('$meta${jsonEncode(payload)}\n');
    case OfflineSendScriptTarget.unix:
      final requiresLinkTarget = payload['report_kind'] == 'link_target';
      final linkProblem = payload['link_problem'];
      final requiresLinkProblem =
          requiresLinkTarget && linkProblem != null && linkProblem != 'target';
      final delimiter = 'OTZARIA_PAYLOAD_$index';
      return 'send_one ${_shellSingleQuote(batch.ids[i])} '
          "${requiresLinkTarget ? 1 : 0} ${requiresLinkProblem ? 1 : 0} $expectedImages <<'$delimiter'\n"
          '${jsonEncode(payload)}\n'
          '$delimiter\n';
  }
}

String _scriptBatchEnd(OfflineSendScriptTarget target) => switch (target) {
  OfflineSendScriptTarget.windows => _crlf("'@\n"),
  OfflineSendScriptTarget.unix => '',
};

String _scriptEnd(OfflineSendScriptTarget target) => switch (target) {
  OfflineSendScriptTarget.windows => '',
  OfflineSendScriptTarget.unix => _unixEnd(),
};

/// cmd.exe דורש CRLF; מנרמלים קודם ל-LF כדי שמקור CRLF לא ייצור \r\r\n.
String _crlf(String text) =>
    text.replaceAll('\r\n', '\n').replaceAll('\n', '\r\n');

/// תחילת קובץ .bat קריא: שורת הפעלה שמחלצת את גוף ה-PowerShell שבין הסמנים.
/// הדיווחים שאחריו נקראים שורה אחר שורה, ולכן הקובץ אינו נטען כולו לזיכרון.
String _windowsStart(List<OfflineReportBatch> batches, int total) {
  // chcp 65001 כדי שהודעות ההתקדמות בעברית יוצגו בקונסול ולא כג'יבריש.
  return '''@echo off
chcp 65001>nul
set "$_psFileVariable=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "\$r=New-Object IO.StreamReader(\$env:$_psFileVariable,[Text.Encoding]::UTF8); \$s=[char]35+'$_psBodyMarker'; \$e=[char]35+'$_psDataMarker'; while((\$l=\$r.ReadLine()) -ne \$null -and \$l -cne \$s){}; \$b=New-Object Text.StringBuilder; while((\$l=\$r.ReadLine()) -ne \$null -and \$l -cne \$e){[void]\$b.AppendLine(\$l)}; \$r.Close(); iex \$b.ToString()"
exit /b %ERRORLEVEL%
#$_psBodyMarker
${_windowsPowerShellBody(batches, total)}
#$_psDataMarker
''';
}

String _windowsPowerShellBody(List<OfflineReportBatch> batches, int total) {
  final batchesCode = [
    for (final batch in batches)
      "\$batches += ,@('${batch.endpoint}', '${batch.idField}')",
  ].join('\n');
  // שורת JSON לכל דיווח, שנשלחת כמות שהיא: פענוח וקידוד מחדש ב-PowerShell
  // עלולים לשנות ערכים, והשרת מאמת digest על התוכן.
  return '''Add-Type -AssemblyName System.Windows.Forms | Out-Null
\$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

function Get-RootValue(\$content, \$name) {
  try {
    \$decoded = \$content | ConvertFrom-Json
    if (\$content.TrimStart().StartsWith('{') -and \$decoded -is [PSCustomObject]) {
      \$property = @(\$decoded.PSObject.Properties | Where-Object { \$_.Name -ceq \$name })
      if (\$property.Count -eq 1) { return ,(\$property[0].Value) }
    }
  } catch {}
  return \$null
}

\$batches = @()
$batchesCode
\$total = $total
\$sent = 0
\$failed = 0
\$index = 0
\$lines = @()
\$attemptsByEndpoint = @{}
\$batchIndex = -1
\$inPayloads = \$false
\$nextImages = 0
\$nextId = '?'
\$scriptFile = \$env:$_psFileVariable
if (-not \$scriptFile) { \$scriptFile = \$PSCommandPath }
\$reader = New-Object System.IO.StreamReader(\$scriptFile, [System.Text.Encoding]::UTF8)
while (\$null -ne (\$body = \$reader.ReadLine())) {
  if (-not \$inPayloads) {
    if (\$body -ceq "`\$payloadLines = @'") {
      \$inPayloads = \$true
      \$batchIndex++
    }
    continue
  }
  if (\$body -ceq "'@") {
    \$inPayloads = \$false
    continue
  }
  if (\$body -cmatch '^#images=(\\d+) id=(.*)\$') {
    \$nextImages = [int]\$Matches[1]
    \$nextId = \$Matches[2]
    continue
  }
  \$expectedImages = \$nextImages
  \$reportId = \$nextId
  \$nextImages = 0
  \$nextId = '?'
  \$endpoint = \$batches[\$batchIndex][0]
  \$idField = \$batches[\$batchIndex][1]
  \$index++
  Write-Host ('שולח דיווח ' + \$index + ' מתוך ' + \$total + '...')
  \$requiresLinkTarget = \$false
  \$requiresLinkProblem = \$false
  if (\$expectedImages -eq 0) {
    try {
      \$payload = \$body | ConvertFrom-Json
      \$reportId = \$payload.\$idField
      \$requiresLinkTarget = \$payload.report_kind -eq 'link_target'
      \$requiresLinkProblem = \$requiresLinkTarget -and (\$null -ne \$payload.link_problem) -and (\$payload.link_problem -cne 'target')
    } catch {}
  }
  try {
    \$attempts = [int]\$attemptsByEndpoint[\$endpoint]
    if (\$attempts -gt 0 -and (\$attempts % $_rateLimitBatchSize) -eq 0) {
      Write-Host '$_pauseExplanation'
      Start-Sleep -Seconds $_rateLimitPauseSeconds
    }
    \$bodyBytes = [System.Text.Encoding]::UTF8.GetBytes(\$body)
    \$attemptsByEndpoint[\$endpoint] = \$attempts + 1
    \$response = Invoke-WebRequest -Uri \$endpoint -Method Post -ContentType 'application/json; charset=utf-8' -Body \$bodyBytes -UseBasicParsing
    \$supported = \$true
    if (\$requiresLinkTarget) {
      \$ack = Get-RootValue \$response.Content 'link_target_supported'
      \$supported = (\$ack -is [bool]) -and \$ack
      if (\$requiresLinkProblem) {
        \$problemAck = Get-RootValue \$response.Content 'link_problem_supported'
        \$supported = \$supported -and (\$problemAck -is [bool]) -and \$problemAck
      }
    } elseif (\$expectedImages -gt 0) {
      \$success = Get-RootValue \$response.Content 'success'
      \$images = Get-RootValue \$response.Content 'images'
      \$supported = (\$success -is [bool]) -and \$success -and ((\$images -is [int]) -or (\$images -is [long])) -and (\$images -ge \$expectedImages)
    }
    if (\$response.StatusCode -eq 200 -and \$supported) {
      \$sent++
      \$line = 'נשלח: ' + \$reportId
    } else {
      \$failed++
      \$line = 'נכשל: ' + \$reportId + ' (סטטוס ' + \$response.StatusCode + ')'
      if (\$requiresLinkTarget -and -not \$supported) {
        \$line = 'נכשל: ' + \$reportId + ' (השרת לא אישר תמיכה בהצעות קישור)'
      } elseif (-not \$supported) {
        \$line = 'נכשל: ' + \$reportId + ' ($_imagesNotConfirmed)'
      }
    }
  } catch {
    \$failed++
    \$line = 'נכשל: ' + \$reportId + ' (' + \$_.Exception.Message + ')'
  }
  \$lines += \$line
  Write-Host \$line
}
\$reader.Close()

\$summary = "נשלחו בהצלחה: \$sent`r`nנכשלו: \$failed`r`n`r`n" + (\$lines -join "`r`n") + "`r`n`r`n$_rerunSafeNote"
[System.Windows.Forms.MessageBox]::Show(\$summary, '${ReportMessages.offlineScriptWindowTitle}') | Out-Null
if (\$failed -gt 0) { exit 1 }
exit 0''';
}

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
