import 'package:flutter/widgets.dart';
import 'package:otzaria/settings/l10n/settings_text.dart';

({String text, String emphasis}) personalBooksStorageNote(
  BuildContext context,
) => (
  text: context.settingsText(
    'נדרש עוד שטח לאינדקס. אפשר לבחור „בלי ספרים אישיים”.',
  ),
  emphasis: context.settingsText('עוד שטח לאינדקס'),
);
