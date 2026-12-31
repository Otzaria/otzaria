/// חישוב במדות ושיעורים שאפשר לשתף כקישור `otzaria://open/measurements?...`.
///
/// הערכים הם השמות שמוצגים בכלי (קטגוריה, יחידות ושיטה). המסך בודק אותם מול
/// הנתונים שלו, ומתעלם מחישוב שאינו תקף.
class MeasurementLink {
  const MeasurementLink({
    required this.category,
    required this.value,
    required this.fromUnit,
    required this.toUnit,
    this.opinion,
  });

  final String category;
  final String value;
  final String fromUnit;
  final String toUnit;
  final String? opinion;

  /// מפענח את פרמטרי הקישור; `null` כשחסר פרמטר חובה או שהכמות אינה תקפה.
  static MeasurementLink? fromParameters(Map<String, String> parameters) {
    String? read(String key) {
      final value = parameters[key]?.trim();
      return value == null || value.isEmpty ? null : value;
    }

    final category = read('category');
    final value = read('value');
    final fromUnit = read('from');
    final toUnit = read('to');
    if (category == null ||
        value == null ||
        double.tryParse(value)?.isFinite != true ||
        fromUnit == null ||
        toUnit == null) {
      return null;
    }
    return MeasurementLink(
      category: category,
      value: value,
      fromUnit: fromUnit,
      toUnit: toUnit,
      opinion: read('opinion'),
    );
  }

  /// הפרמטרים ש-[fromParameters] מפענח.
  Map<String, String> toParameters() => {
    'category': category,
    'value': value,
    'from': fromUnit,
    'to': toUnit,
    'opinion': ?opinion,
  };

  String toUri() => Uri(
    scheme: 'otzaria',
    host: 'open',
    path: '/measurements',
    queryParameters: toParameters(),
  ).toString();
}
