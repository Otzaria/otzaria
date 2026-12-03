import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/view/settings_screen.dart';

void main() {
  group('SettingsScreenController', () {
    test('הלשונית והכרטיס נצרכים יחד, ורק בבקר החלון המקבל', () {
      final first = SettingsScreenController();
      final second = SettingsScreenController();
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      first.openTab(SettingsTab.library, cardId: 'library.attached_libraries');
      expect(second.takeRequestedTarget(), isNull);
      expect(first.takeRequestedTarget(), (
        tab: SettingsTab.library,
        cardId: 'library.attached_libraries',
      ));
      expect(first.takeRequestedTarget(), isNull);
      expect(first.requestedTab, isNull);
    });

    test('פתיחת לשונית רגילה מחליפה גם את יעד הכרטיס הקודם', () {
      final controller = SettingsScreenController();
      addTearDown(controller.dispose);
      controller.openTab(
        SettingsTab.library,
        cardId: 'library.attached_libraries',
      );
      controller.openTab(SettingsTab.design);
      expect(controller.takeRequestedTarget(), (
        tab: SettingsTab.design,
        cardId: null,
      ));
    });

    test('צריכת הלשונית בממשק הישן אינה משאירה כרטיס ממתין', () {
      final controller = SettingsScreenController();
      addTearDown(controller.dispose);
      controller.openTab(
        SettingsTab.library,
        cardId: 'library.attached_libraries',
      );
      expect(controller.takeRequestedTab(), SettingsTab.library);
      expect(controller.takeRequestedTarget(), isNull);
    });

    test('takeRequestedTab consumes the pending tab request', () {
      final controller = SettingsScreenController();

      controller.openTab(SettingsTab.library);

      expect(controller.takeRequestedTab(), SettingsTab.library);
      expect(controller.takeRequestedTab(), isNull);
      expect(controller.requestedTab, isNull);
    });
  });
}
