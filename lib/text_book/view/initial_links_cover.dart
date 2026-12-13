import 'package:flutter/widgets.dart';
import 'package:otzaria/settings/l10n/settings_text.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

/// אזור הטקסט בזמן ההמתנה לציוני המפרשים בפתיחה (issue #6610): נפרס ונגלל
/// כרגיל, כדי שמיקום הקריאה והשורות הנראות ידווחו, אבל אינו מצויר, אינו
/// מקבל לחיצות ואינו מקבל פוקוס. במקומו — מחוון הטעינה של הספר.
class InitialLinksCover extends StatelessWidget {
  const InitialLinksCover({
    super.key,
    required this.awaiting,
    required this.child,
  });

  final bool awaiting;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.passthrough,
      children: [
        ExcludeFocus(
          excluding: awaiting,
          child: Visibility(
            visible: !awaiting,
            maintainState: true,
            maintainAnimation: true,
            maintainSize: true,
            child: child,
          ),
        ),
        if (awaiting)
          Positioned.fill(
            child: LoadingIndicator(
              strokeWidth: 3,
              icon: OtzariaIcons.book_open_medium_24_regular,
              message: context.settingsText('טוען את הספר'),
            ),
          ),
      ],
    );
  }
}
