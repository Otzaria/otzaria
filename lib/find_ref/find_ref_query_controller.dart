import 'package:flutter/widgets.dart';

/// שומר את מקורו של קלט מלא גם כשהדיאלוג נפתח אחרי קישור חיצוני.
class FindRefQueryController extends TextEditingController {
  FindRefQueryController({super.text});

  String? _fullQuery;

  /// ההרכבה בסגירה האחרונה, גם אם החיפוש המקומי עדיין ממתין או רץ.
  String? lastDialogQuery;

  bool get isFullQuery => _fullQuery != null && text == _fullQuery;

  @override
  set value(TextEditingValue newValue) {
    if (newValue.text != _fullQuery) _fullQuery = null;
    super.value = newValue;
  }

  void setFullQuery(String query) {
    final previous = value;
    _fullQuery = query;
    value = TextEditingValue(
      text: query,
      selection: TextSelection.collapsed(offset: query.length),
    );
    if (value == previous) notifyListeners();
  }

  void useFixedPart() {
    if (_fullQuery == null) return;
    _fullQuery = null;
    notifyListeners();
  }

  String compose(
    String input, {
    required String fixedPart,
    required bool enabled,
  }) {
    if (!enabled || input == _fullQuery || input.trim().isEmpty) return input;
    final prefix = fixedPart.trim();
    return prefix.isEmpty ? input : '$prefix ${input.trim()}';
  }
}
