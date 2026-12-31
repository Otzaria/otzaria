enum DirectReportDeliveryStatus {
  sent,
  queued,
  failed,
}

class DirectReportDeliveryResult {
  final DirectReportDeliveryStatus status;
  final String message;

  /// השרת קלט את הדיווח אך לא שלח מייל, כי תוכן זהה כבר נשלח בעבר.
  final bool isDuplicate;

  /// אתר ישן קלט הצעת תיקון כטקסט חופשי בלבד (חסר `correction_supported`).
  final bool correctionNotSupported;

  /// 409: השרת מחזיק תוכן אחר תחת אותו `report_id`.
  final bool isIdConflict;

  const DirectReportDeliveryResult._({
    required this.status,
    required this.message,
    this.isDuplicate = false,
    this.correctionNotSupported = false,
    this.isIdConflict = false,
  });

  factory DirectReportDeliveryResult.sent(
    String message, {
    bool isDuplicate = false,
    bool correctionNotSupported = false,
  }) {
    return DirectReportDeliveryResult._(
      status: DirectReportDeliveryStatus.sent,
      message: message,
      isDuplicate: isDuplicate,
      correctionNotSupported: correctionNotSupported,
    );
  }

  factory DirectReportDeliveryResult.queued(String message) {
    return DirectReportDeliveryResult._(
      status: DirectReportDeliveryStatus.queued,
      message: message,
    );
  }

  factory DirectReportDeliveryResult.failed(
    String message, {
    bool isIdConflict = false,
  }) {
    return DirectReportDeliveryResult._(
      status: DirectReportDeliveryStatus.failed,
      message: message,
      isIdConflict: isIdConflict,
    );
  }

  bool get isSent => status == DirectReportDeliveryStatus.sent;

  bool get isQueued => status == DirectReportDeliveryStatus.queued;
}
