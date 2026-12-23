import 'dart:convert';

import 'package:otzaria/core/messages/report_messages.dart';

/// מערכת ההפעלה של המחשב המחובר שאליו מיועד סקריפט השליחה האופליין.
enum OfflineSendScriptTarget { windows, unix }

/// תוצר בניית סקריפט השליחה: תוכן הקובץ ושם הקובץ המתאים.
class OfflineSendScript {
  final String content;
  final String fileName;

  const OfflineSendScript({required this.content, required this.fileName});
}

const String _psBodyMarker = 'OTZARIA_REPORTS_PS_BODY';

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

/// הדיווחים השמורים של סוג אחד (ספרים, תוכנה או תוספים) לשליחה מהסקריפט.
class OfflineReportBatch {
  /// [payloads] - גופי ה-JSON לשליחה, [ids] - מזהה קריא לכל דיווח (מיושר
  /// ל-payloads), [idField] - שם שדה המזהה בתוך ה-payload (להצגה ב-PowerShell).
  const OfflineReportBatch({
    required this.endpoint,
    required this.payloads,
    required this.ids,
    required this.idField,
  });

  final String endpoint;
  final List<Map<String, dynamic>> payloads;
  final List<String> ids;
  final String idField;
}

/// שם קובץ הסקריפט, בלי הסיומת.
const String offlineSendScriptBaseName = 'otzaria_send_reports';

/// בונה סקריפט אחד ששולח את כל הדיווחים השמורים מכל הסוגים, מותאם למערכת
/// ההפעלה של המחשב המחובר שבו יופעל (issue #7873). סוג בלי דיווחים מדולג.
OfflineSendScript buildOfflineReportScript({
  required OfflineSendScriptTarget target,
  required List<OfflineReportBatch> batches,
}) {
  final nonEmpty = batches.where((b) => b.payloads.isNotEmpty).toList();
  switch (target) {
    case OfflineSendScriptTarget.windows:
      return OfflineSendScript(
        content: _buildWindowsBatchScript(nonEmpty),
        fileName: '$offlineSendScriptBaseName.bat',
      );
    case OfflineSendScriptTarget.unix:
      return OfflineSendScript(
        content: _buildUnixShellScript(nonEmpty),
        fileName: '$offlineSendScriptBaseName.sh',
      );
  }
}

/// בונה קובץ .bat קריא: שורת הפעלה קצרה שקוראת את הקובץ עצמו, מחלצת את גוף
/// ה-PowerShell שאחרי הסמן ומריצה אותו. הסמן נבנה ב-PowerShell מ-[char]35
/// כדי שלא יופיע כפי שהוא בשורת הפקודה ויתנגש עם החיפוש.
String _buildWindowsBatchScript(List<OfflineReportBatch> batches) {
  final powerShellBody = _buildWindowsPowerShellBody(batches);
  // chcp 65001 כדי שהודעות ההתקדמות בעברית יוצגו בקונסול ולא כג'יבריש.
  final script =
      '''@echo off
chcp 65001>nul
powershell -NoProfile -ExecutionPolicy Bypass -Command "\$f=[IO.File]::ReadAllText('%~f0',[Text.Encoding]::UTF8); \$m=[char]35+'$_psBodyMarker'; iex \$f.Substring(\$f.IndexOf(\$m)+\$m.Length)"
exit /b %ERRORLEVEL%
#$_psBodyMarker
$powerShellBody''';
  // cmd.exe דורש CRLF; מנרמלים קודם ל-LF כדי שמקור CRLF לא ייצור \r\r\n.
  return script.replaceAll('\r\n', '\n').replaceAll('\n', '\r\n');
}

String _buildWindowsPowerShellBody(List<OfflineReportBatch> batches) {
  // שורת JSON לכל דיווח, שנשלחת כמות שהיא: פענוח וקידוד מחדש ב-PowerShell
  // עלולים לשנות ערכים, והשרת מאמת digest על התוכן.
  final batchesCode = StringBuffer();
  for (final batch in batches) {
    batchesCode
      ..writeln('\$payloadLines = @\'')
      ..writeln(batch.payloads.map(jsonEncode).join('\n'))
      ..writeln("'@")
      ..writeln(
        "\$batches += ,@('${batch.endpoint}', '${batch.idField}', \$payloadLines)",
      );
  }
  return '''Add-Type -AssemblyName System.Windows.Forms | Out-Null
\$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

\$batches = @()
$batchesCode
\$items = @(
  foreach (\$batch in \$batches) {
    foreach (\$line in @(\$batch[2] -split "`r?`n" | Where-Object { \$_ -ne '' })) {
      ,@(\$batch[0], \$batch[1], \$line)
    }
  }
)
\$total = \$items.Count
\$sent = 0
\$failed = 0
\$index = 0
\$lines = @()
\$attemptsByEndpoint = @{}
foreach (\$item in \$items) {
  \$endpoint = \$item[0]
  \$idField = \$item[1]
  \$body = \$item[2]
  \$index++
  Write-Host ('שולח דיווח ' + \$index + ' מתוך ' + \$total + '...')
  \$reportId = '?'
  \$requiresLinkTarget = \$false
  try {
    \$payload = \$body | ConvertFrom-Json
    \$reportId = \$payload.\$idField
    \$requiresLinkTarget = \$payload.report_kind -eq 'link_target'
  } catch {}
  try {
    \$attempts = [int]\$attemptsByEndpoint[\$endpoint]
    if (\$attempts -gt 0 -and (\$attempts % $_rateLimitBatchSize) -eq 0) {
      Write-Host '$_pauseExplanation'
      Start-Sleep -Seconds $_rateLimitPauseSeconds
    }
    \$bodyBytes = [System.Text.Encoding]::UTF8.GetBytes(\$body)
    \$attemptsByEndpoint[\$endpoint] = \$attempts + 1
    \$response = Invoke-WebRequest -Uri \$endpoint -Method Post -ContentType 'application/json; charset=utf-8' -Body \$bodyBytes -UseBasicParsing
    \$supported = -not \$requiresLinkTarget
    if (\$requiresLinkTarget) {
      try {
        \$decoded = \$response.Content | ConvertFrom-Json
        if (\$response.Content.TrimStart().StartsWith('{') -and \$decoded -is [PSCustomObject]) {
          \$property = @(\$decoded.PSObject.Properties | Where-Object { \$_.Name -ceq 'link_target_supported' })
          if (\$property.Count -eq 1) {
            \$ack = \$property[0].Value
            \$supported = (\$ack -is [bool]) -and \$ack
          }
        }
      } catch {}
    }
    if (\$response.StatusCode -eq 200 -and \$supported) {
      \$sent++
      \$line = 'נשלח: ' + \$reportId
    } else {
      \$failed++
      \$line = 'נכשל: ' + \$reportId + ' (סטטוס ' + \$response.StatusCode + ')'
      if (\$requiresLinkTarget -and -not \$supported) {
        \$line = 'נכשל: ' + \$reportId + ' (השרת לא אישר תמיכה בהצעות קישור)'
      }
    }
  } catch {
    \$failed++
    \$line = 'נכשל: ' + \$reportId + ' (' + \$_.Exception.Message + ')'
  }
  \$lines += \$line
  Write-Host \$line
}

\$summary = "נשלחו בהצלחה: \$sent`r`nנכשלו: \$failed`r`n`r`n" + (\$lines -join "`r`n") + "`r`n`r`n$_rerunSafeNote"
[System.Windows.Forms.MessageBox]::Show(\$summary, '${ReportMessages.offlineScriptWindowTitle}') | Out-Null
if (\$failed -gt 0) { exit 1 }''';
}

/// בונה קובץ .sh ל-Linux/macOS: שולח כל דיווח ב-curl ומציג את הסיכום בחלון
/// גרפי (zenity/kdialog/osascript) עם נפילה חזרה לפלט במסוף אם אין כלי גרפי.
String _buildUnixShellScript(List<OfflineReportBatch> batches) {
  final total = batches.fold<int>(
    0,
    (count, batch) => count + batch.payloads.length,
  );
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
    ..writeln('  local body code line supported transport_ok')
    ..writeln('  body="\$(cat)"')
    ..writeln('  index=\$((index + 1))')
    ..writeln('  echo "שולח דיווח \${index} מתוך \${total}..."')
    ..writeln(
      '  if [ "\$requires_link_target" = "1" ] && ! command -v python3 >/dev/null 2>&1; then',
    )
    ..writeln('    failed=\$((failed + 1))')
    ..writeln(
      '    line="נכשל: \$id (לשליחת הצעות קישור נדרש Python 3.)"',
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
      '''      if python3 -c 'import json,sys; value=json.load(sys.stdin); sys.exit(0 if isinstance(value,dict) and value.get("link_target_supported") is True else 1)' < "\$response_file" 2>/dev/null; then supported=1; fi''',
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
    ..writeln('    fi')
    ..writeln('  fi')
    ..writeln('  results="\${results}\\n\${line}"')
    ..writeln('  echo "\$line"')
    ..writeln('}')
    ..writeln('');

  final endpointIndexes = <String, int>{};
  var index = 0;
  for (final batch in batches) {
    final endpointIndex = endpointIndexes.putIfAbsent(
      batch.endpoint,
      () => endpointIndexes.length,
    );
    buffer
      ..writeln("endpoint='${batch.endpoint}'")
      ..writeln('endpoint_index=$endpointIndex');
    for (var i = 0; i < batch.payloads.length; i++, index++) {
      final payload = batch.payloads[i];
      final requiresLinkTarget = payload['report_kind'] == 'link_target';
      final delimiter = 'OTZARIA_PAYLOAD_$index';
      buffer
        ..writeln(
          "send_one ${_shellSingleQuote(batch.ids[i])} ${requiresLinkTarget ? 1 : 0} <<'$delimiter'",
        )
        ..writeln(jsonEncode(payload))
        ..writeln(delimiter);
    }
  }

  buffer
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
