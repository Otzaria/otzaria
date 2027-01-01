import 'dart:io';

import 'package:otzaria/app_report/repository/error_log_blocks.dart';
import 'package:otzaria/app_report/services/session_lock.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';

/// סוג האירוע שמדווחים עליו: סגירה לא צפויה, או תוכנה שהפסיקה להגיב.
enum CrashIncidentKind { crash, hang }

/// קריסה של ההפעלה הקודמת: הנעילה שנשארה, הראיות והחתימה.
class CrashCandidate {
  const CrashCandidate({
    required this.previousSession,
    required this.entries,
    required this.signature,
    required this.hasStartupStall,
    required this.hasMinidump,
    this.minidump,
    this.minidumpSignature,
    this.kind = CrashIncidentKind.crash,
    this.details,
    this.duringExit = false,
    this.requiresManualConfirmation = false,
  }) : hangDuration = null,
       occurredInPreviousRun = true;

  /// תקיעה שזוהתה בזמן ריצה (או ANR של אנדרואיד). [details] נכנס לאבחון
  /// הפרטי, למשל מחסנית שאינה ב-errors.txt.
  const CrashCandidate.hang({
    required this.signature,
    this.hangDuration,
    this.details,
    this.entries = const [],
    this.previousSession,
    this.occurredInPreviousRun = false,
  }) : kind = CrashIncidentKind.hang,
       duringExit = false,
       requiresManualConfirmation = false,
       hasStartupStall = false,
       hasMinidump = false,
       minidump = null,
       minidumpSignature = null;

  final CrashIncidentKind kind;

  /// קובע את נוסח ההצעה: ANR מגיע מההפעלה הקודמת גם בלי [previousSession].
  final bool occurredInPreviousRun;

  bool get isHang => kind == CrashIncidentKind.hang;

  /// הקריסה קרתה אחרי שהמשתמש סגר את התוכנה, בזמן הפירוק.
  final bool duringExit;

  /// משך התקיעה, כשהיא הסתיימה ונמדדה.
  final Duration? hangDuration;

  final String? details;

  /// נעילת ההפעלה הקודמת, כשתהליך המקור מזוהה.
  final SessionLock? previousSession;

  /// דורש אישור כשראיה יכולה להשתייך גם לבניית מפתח וגם להפעלה אחרת.
  final bool requiresManualConfirmation;

  /// רשומות errors.txt מאז תחילת ההפעלה הקודמת, מהישנה לחדשה.
  final List<ErrorLogBlock> entries;

  /// מהרשומה החדשה ביותר, ובלעדיה מה-minidump החדש ביותר; null כשאין
  /// מאיפה (`last_crash` בלבד, או dump שאינו ניתן לפענוח).
  final CrashSignature? signature;
  final bool hasStartupStall;
  final bool hasMinidump;

  /// ה-dump החדש ביותר מאז תחילת ההפעלה הקודמת, לצירוף בהסכמת המשתמש.
  final File? minidump;

  /// חתימת [minidump] גם כש-[signature] נלקחה מרשומה ב-errors.txt.
  final CrashSignature? minidumpSignature;
}
