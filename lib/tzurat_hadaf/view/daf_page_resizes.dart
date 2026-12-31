import 'dart:async';

import 'package:flutter/foundation.dart';

/// שינויי הרוחב של העמודים בקורא אחד. משותף לכולם, כדי שגם עמוד שנכנס למסך
/// באמצע זום רציף ידע שהוא בתנועה. מודיע כשהרוחב התייצב.
class DafPageResizes extends ChangeNotifier {
  double? _width;
  int _count = 0;
  Timer? _settling;

  bool get isSettling => _settling != null;

  /// שינוי בודד נספר עד פעמיים (הבנייה וההתאמה אחריה); מהשלישי זו תנועה רצופה.
  bool get isMoving => _count > 2;

  /// רוחב של עמוד שאינו קטן: נרשם בלבד, כדי שכניסה לתחום הקטן באמצע צביטה
  /// תיספר כשינוי.
  void record(double width) => _width = width;

  void report(double width) {
    final before = _width;
    if (before != null && isSame(width, before)) return;
    _width = width;
    if (before == null) return;
    _count++;
    _settling?.cancel();
    _settling = Timer(const Duration(milliseconds: 200), () {
      _settling = null;
      _count = 0;
      notifyListeners();
    });
  }

  /// הזזה של העמוד מחשבת מחדש את הזום, ומשנה אותו בשגיאת עיגול.
  static bool isSame(double a, double b) => (a - b).abs() <= 1e-6 * b;

  @override
  void dispose() {
    _settling?.cancel();
    super.dispose();
  }
}
