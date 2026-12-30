import 'app_report_image.dart';
import 'reports_queue_format.dart';

/// דיווח משתמש על תוסף, כפי שנשמר בתור המקומי ונשלח לשרת האתר.
class PluginReportRecord {
  final String reportId;
  final String pluginUid;
  final String pluginName;
  final String pluginVersion;
  final String reportType;
  final String details;
  final String? reporterEmail;
  final String? appVersion;
  final String platform;
  final DateTime createdAt;

  /// תמונות שהמשתמש צירף בדיאלוג האישור. נשמרות בתור בלבד, לא בהיסטוריה.
  final List<AppReportImage> images;

  /// בהיסטוריה: מי לקח את הדיווח לשליחה במקום אוצריא, ומתי.
  final String? carriedBy;
  final DateTime? carriedAt;

  const PluginReportRecord({
    required this.reportId,
    required this.pluginUid,
    required this.pluginName,
    required this.pluginVersion,
    required this.reportType,
    required this.details,
    this.reporterEmail,
    this.appVersion,
    required this.platform,
    required this.createdAt,
    this.images = const [],
    this.carriedBy,
    this.carriedAt,
  });

  bool get isCarriedByOfflineUpdate => carriedBy == kCarriedByOfflineUpdate;

  factory PluginReportRecord.fromJson(Map<String, dynamic> json) {
    return PluginReportRecord(
      reportId: json['reportId'] as String? ?? '',
      pluginUid: json['pluginUid'] as String? ?? '',
      pluginName: json['pluginName'] as String? ?? '',
      pluginVersion: json['pluginVersion'] as String? ?? '',
      reportType: json['reportType'] as String? ?? 'other',
      details: json['details'] as String? ?? '',
      reporterEmail: json['reporterEmail'] as String?,
      appVersion: json['appVersion'] as String?,
      platform: json['platform'] as String? ?? '',
      createdAt:
          DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now(),
      images: [
        if (json['images'] case final List<dynamic> images)
          for (final image in images.map(AppReportImage.fromJson)) ?image,
      ],
      carriedBy: switch (json['carriedBy']) {
        final String value => value,
        _ => null,
      },
      carriedAt: switch (json['carriedAt']) {
        final String value => DateTime.tryParse(value),
        _ => null,
      },
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'reportId': reportId,
      'pluginUid': pluginUid,
      'pluginName': pluginName,
      'pluginVersion': pluginVersion,
      'reportType': reportType,
      'details': details,
      if (reporterEmail != null) 'reporterEmail': reporterEmail,
      if (appVersion != null) 'appVersion': appVersion,
      'platform': platform,
      'createdAt': createdAt.toIso8601String(),
      if (images.isNotEmpty)
        'images': [for (final image in images) image.toJson()],
      if (carriedBy != null) 'carriedBy': carriedBy,
      if (carriedAt != null) 'carriedAt': carriedAt!.toUtc().toIso8601String(),
    };
  }

  PluginReportRecord copyWith({
    String? reportId,
    String? reportType,
    String? details,
    List<AppReportImage>? images,
  }) {
    return PluginReportRecord(
      reportId: reportId ?? this.reportId,
      pluginUid: pluginUid,
      pluginName: pluginName,
      pluginVersion: pluginVersion,
      reportType: reportType ?? this.reportType,
      details: details ?? this.details,
      reporterEmail: reporterEmail,
      appVersion: appVersion,
      platform: platform,
      createdAt: createdAt,
      images: images ?? this.images,
      carriedBy: carriedBy,
      carriedAt: carriedAt,
    );
  }

  /// רשומת היסטוריה: בלי התמונות, כדי שמאה דיווחים לא ינפחו את המסד.
  PluginReportRecord withoutImages() => copyWith(images: const []);

  /// גוף הבקשה לשרת — שמות השדות קבועים בחוזה מול האתר.
  /// `attachments.images` מופיע רק כשיש תמונות, במבנה של `AppReport`.
  Map<String, dynamic> toApiPayload() {
    return {
      'reportId': reportId,
      'pluginUid': pluginUid,
      'pluginName': pluginName,
      'pluginVersion': pluginVersion,
      'reportType': reportType,
      'details': details,
      if (reporterEmail != null && reporterEmail!.isNotEmpty)
        'reporterEmail': reporterEmail,
      if (appVersion != null) 'appVersion': appVersion,
      'platform': platform,
      if (images.isNotEmpty)
        'attachments': {
          'images': [for (final image in images) image.toJson()],
        },
    };
  }
}
