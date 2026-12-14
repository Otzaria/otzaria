import 'package:flutter/widgets.dart';
import 'package:otzaria/settings/l10n/settings_text.dart';

({String text, String emphasis}) personalBooksStorageNote(
  BuildContext context,
) => (
  text: context.settingsText(
    'אינדקס ספרים אישיים תופס שטח. אפשר „בלי ספרים אישיים”.',
  ),
  emphasis: context.settingsText('תופס שטח'),
);
