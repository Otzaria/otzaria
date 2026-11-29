import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/dialogs/dialog_teardown.dart';
import 'package:otzaria/widgets/misc/app_selection_area.dart';

/// הדוגמאות נבדקות מול מנוע החיפוש, לא מול RegExp של Dart.
const searchPatternExamples = [
  (query: '/מש.ה/', explanation: 'נקודה מחליפה תו אחד: משנה, משתה'),
  (
    query: '/תור.*/',
    explanation: 'נקודה וכוכבית מחליפות רצף תווים, גם ריק: תור, תורה, תורות',
  ),
  (
    query: '/מו?שה/',
    explanation: 'סימן שאלה הופך את התו שלפניו לרשות: משה, מושה',
  ),
  (query: '/תורה|משה/', explanation: 'קו אנכי מפריד בין חלופות: תורה או משה'),
  (
    query: '/שמע .* ישראל/',
    explanation: 'אפשר לכלול רווחים: שמע בני ישראל, בתוך אותה שורה',
  ),
];

Future<void> showSearchPatternHelpDialog(BuildContext context) =>
    showDialogUntilTornDown<void>(
      context: context,
      builder: settingsDialogBuilder(
        context,
        (_) => const SearchPatternHelpDialog(),
      ),
    );

class SearchPatternHelpDialog extends StatelessWidget {
  const SearchPatternHelpDialog({super.key});

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return AppDialogFrame(
      title: context.settingsText('חיפוש עם תווים מיוחדים'),
      icon: FluentIcons.question_circle_24_regular,
      scrollable: true,
      actions: [
        ActionButton.neutral(
          text: context.settingsText('סגור'),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.settingsText(
              'כדי לחפש לפי תבנית (ביטוי רגולרי), כתבו את הביטוי כולו בין '
              'לוכסנים, כמו בדוגמאות. התחביר מיועד לחיפוש טקסט, ולא לחיפוש '
              'חכם לפי משמעות או לאיתור מראי מקום.',
            ),
            style: textTheme.bodyMedium,
          ),
          for (final example in searchPatternExamples) ...[
            const SizedBox(height: AppTokens.spaceLG),
            Text(
              context.settingsText(example.explanation),
              style: textTheme.bodyMedium,
            ),
            const SizedBox(height: AppTokens.spaceXS),
            AppSelectionArea(
              child: Text(
                example.query,
                textDirection: TextDirection.ltr,
                style: textTheme.titleSmall,
              ),
            ),
          ],
          const SizedBox(height: AppTokens.spaceLG),
          Text(
            context.settingsText(
              'תבנית של מילה בודדת מותאמת למילים שלמות. למשל, /תורה/ '
              'אינה מוצאת את המילה התורה. הוסיפו .* במקום שבו מותר שיופיעו '
              'תווים נוספים.',
            ),
            style: textTheme.bodyMedium,
          ),
          const SizedBox(height: AppTokens.spaceMD),
          Text(
            context.settingsText(
              'מחוץ ללוכסנים אין לכוכבית ולסימן השאלה את המשמעות הזאת. '
              'ביטוי שאינו תקין או אינו נתמך ייחפש כטקסט רגיל.',
            ),
            style: textTheme.bodyMedium,
          ),
        ],
      ),
    );
  }
}
