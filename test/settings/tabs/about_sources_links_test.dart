import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/tabs/about_settings_data.dart';

void main() {
  test('ספריא ופרויקט בן י. מוצגים באודות בלי קישור חיצוני', () {
    final sources = [...aboutMainSources, ...aboutAdditionalSources];
    for (final name in ['ספריא', 'פרויקט בן י.']) {
      final source = sources.singleWhere((s) => s['name'] == name);
      expect(source.containsKey('url'), isFalse, reason: name);
    }
    expect(
      sources.singleWhere((s) => s['name'] == 'ספריא')['logo'],
      isNotNull,
    );
  });
}
