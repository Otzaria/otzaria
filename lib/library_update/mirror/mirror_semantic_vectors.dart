import 'package:otzaria/library_update/services/companion_assets_service.dart';

import 'mirror_companion_gate.dart';

/// עדכון החיפוש הסמנטי המותקן מכונן המראה, מאחורי שער הנלווים.
abstract interface class MirrorSemanticVectors {
  /// סימון הסט שבכונן כשחדש באופן מוכח מהמותקן, או `null`. זורק
  /// [CompanionSourceUnreadable] או [CompanionItemFailed].
  Future<CompanionMarker?> offer();

  /// מתקין את סט הכונן במקום המותקן ומחכה לסיום. זורק כמו [offer].
  CompanionSemanticVectorsRun get update;
}
