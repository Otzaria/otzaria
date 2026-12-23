/// חישוב במדות ושיעורים שאפשר לשתף כקישור `otzaria://open/measurements?...`.
///
/// הערכים הם השמות שמוצגים בכלי (קטגוריה, יחידות ושיטה). המסך בודק אותם מול
/// הנתונים שלו, וערך שאינו מכיר נשאר כפי שהיה.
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

  /// מפענח את פרמטרי הקישור; `null` כשחסר אחד מפרמטרי החובה.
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

  String toUri() => Uri(
    scheme: 'otzaria',
    host: 'open',
    path: '/measurements',
    queryParameters: {
      'category': category,
      'value': value,
      'from': fromUnit,
      'to': toUnit,
      'opinion': ?opinion,
    },
  ).toString();
}
