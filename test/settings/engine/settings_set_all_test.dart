import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../../helpers/real_settings_stores.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final (name, init) in realSettingsStores) {
    group(name, () {
      setUp(init);

      test('setAll כותב ומוחק יחד, וכבר לפני סוף הכתיבה', () async {
        await Settings.setValue<String>('old', 'x');
        final writing = Settings.setAll({'old': null, 'a': '1', 'b': 2});
        expect(Settings.containsKey('old'), isFalse);
        expect(Settings.getValue<String>('a'), '1');
        expect(Settings.getValue<int>('b'), 2);
        await writing;
        expect(Settings.containsKey('old'), isFalse);
        expect(Settings.getValue<int>('b'), 2);
      });

      test('מפה נשמרת ונקראת', () async {
        await Settings.setAll({
          'map': {'a': '1'},
        });
        expect(Settings.getValue<Map<dynamic, dynamic>>('map'), {'a': '1'});
        expect(Settings.getValue<int>('map'), isNull);
      });
    });
  }
}
