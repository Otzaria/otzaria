import 'package:flutter/material.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/widgets/text/otzaria_search_field_button.dart';

// ─────────────────────────────────────────────────────────────────────────────
//  OtzariaSearchAction
// ─────────────────────────────────────────────────────────────────────────────

class OtzariaSearchAction {
  OtzariaSearchAction._();

  /// כפתור הגדרות
  static Widget settings({
    required VoidCallback onPressed,
    String tooltip = 'הגדרות חיפוש',
  }) => OtzariaSearchFieldButton(
    icon: FluentIcons.settings_24_regular,
    onPressed: onPressed,
    tooltip: tooltip,
  );

  /// כפתור עם אייקון מותאם. הגודל מהשדה ([OtzariaSearchActionSize]).
  static Widget icon({
    required IconData iconData,
    required VoidCallback onPressed,
    required String tooltip,
    Color? color,
  }) => OtzariaSearchFieldButton(
    icon: iconData,
    onPressed: onPressed,
    tooltip: tooltip,
    color: color,
  );

  /// ה-X של [OtzariaSearchClearButton], לקורא שמנהל בעצמו מתי הוא מוצג.
  static Widget clear({Key? key, required VoidCallback onPressed}) => Builder(
    key: key,
    builder: (context) => OtzariaSearchFieldButton(
      icon: FluentIcons.dismiss_24_regular,
      onPressed: onPressed,
      tooltip: context.settingsText('נקה'),
      clearGlyph: true,
    ),
  );
}

/// כפתור הניקוי של שדות החיפוש: מוצג רק כשיש טקסט ב-[controller], אלא אם
/// [showWhenEmpty]. הגודל מהשדה ([OtzariaSearchActionSize]).
class OtzariaSearchClearButton extends StatelessWidget {
  final TextEditingController controller;

  /// מופעל אחרי שהטקסט נוקה, לניקוי מצב נלווה.
  final VoidCallback? onCleared;

  /// מפתח הכפתור עצמו, שקיים רק כשהוא מוצג.
  final Key? buttonKey;

  /// כשהניקוי מאפס גם מצב נלווה ([onCleared]), הוא נחוץ גם בשדה ריק.
  final bool showWhenEmpty;

  const OtzariaSearchClearButton({
    super.key,
    required this.controller,
    this.onCleared,
    this.buttonKey,
    this.showWhenEmpty = false,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) => value.text.isEmpty && !showWhenEmpty
          ? const SizedBox.shrink()
          : OtzariaSearchAction.clear(
              key: buttonKey,
              onPressed: () {
                controller.clear();
                onCleared?.call();
              },
            ),
    );
  }
}
