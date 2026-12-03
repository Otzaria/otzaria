import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/external_uri_router.dart';
import 'package:otzaria/settings/view/settings_screen.dart';

void main() {
  for (final path in [
    'settings/library/attached-databases',
    'SETTINGS/LIBRARY/ATTACHED-DATABASES',
  ]) {
    test('קישור מוכר לכרטיס: $path', () {
      final action = ExternalUriRouter.parseUri(
        Uri.parse('otzaria://open/$path'),
      );
      expect(action, isA<OpenSettingsTabAction>());
      final settings = action! as OpenSettingsTabAction;
      expect(settings.tab, SettingsTab.library);
      expect(settings.cardId, 'library.attached_libraries');
    });
  }

  for (final path in [
    'settings/library/unknown',
    'settings/library/library.attached_libraries',
    'settings/system/attached-databases',
    'settings/library/attached-databases/extra',
  ]) {
    test('יעד כרטיס שאינו מורשה נדחה: $path', () {
      expect(
        ExternalUriRouter.parseUri(Uri.parse('otzaria://open/$path')),
        isNull,
      );
    });
  }

  test('הנתיב הרגיל אינו מקבל עוגן מפרמטר או fragment', () {
    for (final suffix in [
      '?cardId=library.attached_libraries',
      '#library.attached_libraries',
      '?cardId=system.backup',
    ]) {
      final action =
          ExternalUriRouter.parseUri(
                Uri.parse('otzaria://open/settings/library$suffix'),
              )!
              as OpenSettingsTabAction;
      expect(action.tab, SettingsTab.library);
      expect(action.cardId, isNull);
    }
  });
}
