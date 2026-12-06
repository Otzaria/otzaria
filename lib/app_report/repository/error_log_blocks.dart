import 'dart:convert';

import 'package:otzaria/app_report/services/android_anr_source.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';

/// רשומה אחת מ-errors.txt, כולל הטקסט המלא שלה.
class ErrorLogBlock {
  const ErrorLogBlock({
    required this.title,
    required this.timestamp,
    required this.text,
  });

  final String title;
  final DateTime? timestamp;

  /// הרשומה כפי שנכתבה, כולל שורת הכותרת.
  final String text;

  bool get isStartupStall => title.startsWith('Startup stall');

  /// תקיעה בזמן ריצה שגלאי הנייטיב רשם (`hang_monitor.cpp`).
  bool get isAppHang => title == 'App hang';
  bool get isAppHangRecovered => title == 'App hang recovered';

  /// שגיאה לא מטופלת או תקיעה — ראיה לקריסה, בניגוד לאזהרות כמו `Slow startup`.
  bool get isCrashEvidence =>
      isStartupStall ||
      isNativeCrash ||
      title == 'FlutterError' ||
      title == 'Unhandled Error';

  /// קריסה שה-runner או מודול ה-WER רשמו (`crash_record.cpp`, `crash_wer.cpp`).
  bool get isNativeCrash => title == 'Native crash';

  int? get nativeCrashPid {
    for (final line in const LineSplitter().convert(text)) {
      if (line.startsWith('Pid: ')) return int.tryParse(line.substring(5));
    }
    return null;
  }

  /// שורת `Exception:` (או `Message:` ברשומות נייטיב), אם קיימת.
  String? get exceptionMessage {
    for (final line in const LineSplitter().convert(text)) {
      for (final prefix in const ['Exception:', 'Message:']) {
        if (line.startsWith(prefix)) {
          return line.substring(prefix.length).trim();
        }
      }
    }
    return null;
  }

  /// השורות שאחרי `Stack:` / `Stack (module+RVA):`, עד בלוק משנה.
  String get stackText {
    final lines = const LineSplitter().convert(text);
    final stack = <String>[];
    var inStack = false;
    for (final line in lines) {
      if (!inStack) {
        inStack = line.trimRight().startsWith('Stack');
        continue;
      }
      if (line.trim().startsWith('---')) break;
      stack.add(line);
    }
    return stack.join('\n');
  }

  /// חתימה לפי ההודעה וה-stack; לרשומה בלי הודעה — לפי הכותרת.
  CrashSignature get signature {
    if (isNativeCrash) return _nativeCrashSignature();
    final message = exceptionMessage ?? title;
    if (!isAppHang) {
      return CrashSignature.fromLogText(
        exceptionMessage: message,
        stackText: stackText,
      );
    }
    return CrashSignature(
      exceptionType: CrashSignature.exceptionTypeFromMessage(message),
      frames: _hangSignatureFrames(stackText),
    );
  }

  /// באותה צורה כמו חתימה מ-minidump, כדי שאותה קריסה תקובץ יחד.
  CrashSignature _nativeCrashSignature() {
    String? field(String name) {
      for (final line in const LineSplitter().convert(text)) {
        if (line.startsWith('$name: ')) return line.substring(name.length + 2);
      }
      return null;
    }

    final code = field('Exception code') ?? title;
    final fault = field('Fault');
    final frame = fault == null ? null : CrashSignature.normalizeFrame(fault);
    final type = frame == null ? code : '$code $frame';
    return CrashSignature(
      exceptionType: type.length <= CrashSignature.maxExceptionTypeLength
          ? type
          : type.substring(0, CrashSignature.maxExceptionTypeLength),
      frames: [?frame],
    );
  }
}

/// בתקיעה הפריימים העליונים הם המתנה של מערכת ההפעלה, זהה לכל התקיעות.
const Set<String> _systemModules = {
  'ntdll.dll',
  'win32u.dll',
  'kernelbase.dll',
  'kernel32.dll',
  'user32.dll',
  'gdi32.dll',
  'gdi32full.dll',
  'combase.dll',
  'ole32.dll',
  'rpcrt4.dll',
  'sechost.dll',
  'advapi32.dll',
  'ucrtbase.dll',
  'msvcrt.dll',
  'msvcp140.dll',
  'vcruntime140.dll',
  'vcruntime140_1.dll',
};

/// פריימי app.so הראשונים הם לרוב SDK כללי (`existsSync`) והקורא עמוק יותר, ולכן
/// נלקחים 8, ארבעה בכל פריט, כי השרת מקבל עד [CrashSignature.maxFrames] פריטים.
const int _hangDartFrames = 8;
const int _hangDartFramesPerEntry = 4;

/// הנייטיב כותב [_hangTopFrames] פריימים עליונים ואחריהם קטעים, כל אחד אחרי `... (N frames omitted) ...`.
/// החתימה רק מהראש, כמו ברשומות שנחתכו בעבר ב-48, כדי שלא תשתנה עם עומק המחסנית.
const int _hangTopFrames = 48;

List<String> _hangSignatureFrames(String stackText) {
  final frames = const LineSplitter()
      .convert(stackText)
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .takeWhile((line) => !line.startsWith('...'))
      .take(_hangTopFrames)
      .toList();
  bool isDart(String frame) => frame.toLowerCase().startsWith('app.so+');
  final dartAt = frames.indexWhere(isDart);
  if (dartAt < 0) {
    // אנדרואיד (`HangMonitorChannel.kt`): מחסנית Java, ונבחרת כמו ב-ANR.
    if (frames.any((f) => f.startsWith('at '))) {
      // תקיעה ב-Dart או במנוע נראית בדיוק כמו looper במנוחה, בלי פריים שמבדיל.
      if (frames.first.startsWith(
        'at android.os.MessageQueue.nativePollOnce',
      )) {
        return const ['MessageQueue.nativePollOnce (Dart or engine)'];
      }
      return anrSignatureFromTrace(stackText).frames;
    }
    return _nativeHangFrames(frames);
  }

  // מתחת לרצף הראשון יש רק כניסת המנוע ולולאת ההודעות, זהות לכל תקיעה.
  var run = frames.skip(dartAt).takeWhile(isDart);
  // מחסנית שמתחילה ב-Dart: הפריים העליון הוא PC של קוד רץ, לא כתובת חזרה, וזז.
  if (dartAt == 0 && run.length > 1) run = run.skip(1);
  // כפילויות (רקורסיה) נדחסות, כדי שעומק שונה לא ישנה את החתימה.
  final distinct = run.toSet().take(_hangDartFrames).toList();
  return [
    for (var i = 0; i < distinct.length; i += _hangDartFramesPerEntry)
      distinct.skip(i).take(_hangDartFramesPerEntry).join(' '),
  ];
}

/// תקיעה בלי קוד Dart: הפריימים הראשונים שאינם המתנה של מערכת ההפעלה.
List<String> _nativeHangFrames(List<String> frames) {
  final kept = frames.where((frame) {
    final plus = frame.indexOf('+');
    return plus <= 0 ||
        !_systemModules.contains(frame.substring(0, plus).toLowerCase());
  }).toList();
  final hasFrame = kept.any((f) => CrashSignature.normalizeFrame(f) != null);
  return CrashSignature.selectFrames((hasFrame ? kept : frames).join('\n'));
}

final RegExp _blockHeader = RegExp(r'^===\s+(.*?)\s+(\S+)\s+===\s*$');

/// מפענח את errors.txt לרשומות. טקסט שלפני הכותרת הראשונה (זנב חתוך) נזרק.
List<ErrorLogBlock> parseErrorLogBlocks(String content) {
  final blocks = <ErrorLogBlock>[];
  String? title;
  DateTime? timestamp;
  var buffer = StringBuffer();

  void flush() {
    if (title == null) return;
    blocks.add(
      ErrorLogBlock(
        title: title,
        timestamp: timestamp,
        text: buffer.toString().trimRight(),
      ),
    );
  }

  for (final line in const LineSplitter().convert(content)) {
    final header = _blockHeader.firstMatch(line);
    if (header != null) {
      flush();
      title = header.group(1)!.trim();
      timestamp = DateTime.tryParse(header.group(2)!);
      buffer = StringBuffer()..writeln(line);
      continue;
    }
    if (title != null) buffer.writeln(line);
  }
  flush();
  return blocks;
}

/// רשומות מ-[since] והלאה, מהחדשה לישנה, בגבול [maxBytes] — הישנות נשמטות.
String recentErrorLogExcerpt(
  String content, {
  required DateTime since,
  required int maxBytes,
}) {
  final recent =
      parseErrorLogBlocks(
          content,
        ).where((block) => !(block.timestamp?.isBefore(since) ?? true)).toList()
        ..sort((a, b) => b.timestamp!.compareTo(a.timestamp!));
  final kept = <String>[];
  var bytes = 0;
  for (final block in recent) {
    final size = utf8.encode(block.text).length + 2;
    if (bytes + size > maxBytes) break;
    kept.add(block.text);
    bytes += size;
  }
  // בקובץ עצמו הסדר כרונולוגי, וכך קל יותר לקרוא.
  return kept.reversed.join('\n\n');
}
