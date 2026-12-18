import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/view/in_book_snippet_style.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;

void main() {
  group('withHolyNamesSetting', () {
    const text = 'ויאמר יהוה אל משה';

    test('replaces the holy names in the style the setting asks for', () {
      final settings = SettingsState.initial().copyWith(
        replaceHolyNames: true,
        holyNameStyle: utils.HolyNameStyle.hehApostrophe,
      );
      expect(withHolyNamesSetting(text, settings), "ויאמר ה' אל משה");
    });

    test('keeps the text as is otherwise', () {
      final settings = SettingsState.initial().copyWith(
        replaceHolyNames: false,
      );
      expect(withHolyNamesSetting(text, settings), text);
    });
  });
}
