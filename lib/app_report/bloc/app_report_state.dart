import 'package:equatable/equatable.dart';
import 'package:otzaria/app_report/services/app_report_service.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';

/// שלב השליחה של הטופס.
enum AppReportSubmission { idle, saving, sending, finished }

sealed class AppReportState extends Equatable {
  const AppReportState();

  @override
  List<Object?> get props => const [];
}

/// אוסף את האבחון ואת קטע הלוג; הטופס עדיין לא מוצג.
class AppReportCollecting extends AppReportState {
  const AppReportCollecting();
}

/// הטופס הפעיל, על שדותיו, הצרופות שנאספו ותוצאת השליחה.
class AppReportEditing extends AppReportState {
  const AppReportEditing({
    required this.type,
    required this.title,
    required this.description,
    required this.steps,
    required this.email,
    this.diagnostics,
    this.errorLog,
    this.includeDiagnostics = true,
    this.includeErrorLog = true,
    this.minidump,
    this.includeMinidump = false,
    this.images = const [],
    this.submission = AppReportSubmission.idle,
    this.result,
    this.invalidField,
    this.hasDraft = false,
    this.draftSaved = false,
    this.draftDiscarded = false,
  });

  final AppReportType type;
  final String title;
  final String description;
  final String steps;
  final String email;

  /// הצרופות שנאספו, כבר אחרי הסתרת מידע אישי. `null` כשהאיסוף נכשל.
  final Map<String, dynamic>? diagnostics;
  final String? errorLog;

  final bool includeDiagnostics;
  final bool includeErrorLog;

  /// minidump של הקריסה (בהצעה שאחרי קריסה נייטיבית בלבד). `null` כשאין.
  final AppReportMinidump? minidump;
  final bool includeMinidump;

  /// צילומי המסך שצורפו לדיווח.
  final List<AppReportImage> images;
  final AppReportSubmission submission;
  final AppReportDeliveryResult? result;

  /// השדה שנכשל בבדיקת התקינות המקומית (`title`/`description`/`reporterEmail`).
  final String? invalidField;

  /// הטופס נטען מטיוטה שמורה.
  final bool hasDraft;

  /// הטופס נשמר כטיוטה, וצריך להיסגר.
  final bool draftSaved;
  final bool draftDiscarded;

  bool get isSending =>
      submission == AppReportSubmission.saving ||
      submission == AppReportSubmission.sending;
  bool get isFinished => submission == AppReportSubmission.finished;

  AppReportEditing copyWith({
    AppReportType? type,
    String? title,
    String? description,
    String? steps,
    String? email,
    Map<String, dynamic>? diagnostics,
    String? errorLog,
    bool? includeDiagnostics,
    bool? includeErrorLog,
    bool? includeMinidump,
    List<AppReportImage>? images,
    AppReportSubmission? submission,
    AppReportDeliveryResult? result,
    String? invalidField,
    bool clearInvalidField = false,
    bool? hasDraft,
    bool? draftSaved,
    bool? draftDiscarded,
  }) {
    return AppReportEditing(
      type: type ?? this.type,
      title: title ?? this.title,
      description: description ?? this.description,
      steps: steps ?? this.steps,
      email: email ?? this.email,
      diagnostics: diagnostics ?? this.diagnostics,
      errorLog: errorLog ?? this.errorLog,
      includeDiagnostics: includeDiagnostics ?? this.includeDiagnostics,
      includeErrorLog: includeErrorLog ?? this.includeErrorLog,
      minidump: minidump,
      includeMinidump: includeMinidump ?? this.includeMinidump,
      images: images ?? this.images,
      submission: submission ?? this.submission,
      result: result ?? this.result,
      invalidField: clearInvalidField
          ? null
          : (invalidField ?? this.invalidField),
      hasDraft: hasDraft ?? this.hasDraft,
      draftSaved: draftSaved ?? this.draftSaved,
      draftDiscarded: draftDiscarded ?? this.draftDiscarded,
    );
  }

  @override
  List<Object?> get props => [
    type,
    title,
    description,
    steps,
    email,
    diagnostics,
    errorLog,
    includeDiagnostics,
    includeErrorLog,
    minidump,
    includeMinidump,
    images,
    submission,
    result,
    invalidField,
    hasDraft,
    draftSaved,
    draftDiscarded,
  ];
}
