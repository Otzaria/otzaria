import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/library_update/bloc/library_update_bloc.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:provider/provider.dart';

/// ההודעה היחידה בזמן פתיחת צורת הדף, מבחירת המסד ועד שהעמוד הראשון מוכן.
const fixedPageLoading = LoadingIndicator(message: 'טוען את צורת הדף...');

/// צורת הדף אינה זמינה, עם דרך יציאה: חזרה לטקסט ([onBackToText]), וכשהנתונים
/// חסרים ([offerLibraryUpdate]) גם עדכון ספרייה.
class FixedPageUnavailable extends StatelessWidget {
  const FixedPageUnavailable({
    super.key,
    required this.title,
    this.onBackToText,
    this.offerLibraryUpdate = false,
  });

  static const missingDataTitle = 'נתוני צורת הדף אינם מותקנים';
  static const noFixedPageTitle = 'אין לספר הזה צורת דף';

  final String title;
  final VoidCallback? onBackToText;
  final bool offerLibraryUpdate;

  @override
  Widget build(BuildContext context) {
    final updates = offerLibraryUpdate
        ? Provider.of<LibraryUpdateBloc?>(context, listen: false)
        : null;
    Widget content(LibraryUpdateState? update) => OtzariaEmptyState(
      icon: FluentIcons.book_question_mark_24_regular,
      title: title,
      message: update == null || update.message.isEmpty ? null : update.message,
      actions: [
        if (onBackToText != null)
          ActionButton.neutral(
            text: context.settingsText('חזרה לטקסט'),
            onPressed: onBackToText,
          ),
        if (updates != null)
          ActionButton.recommended(
            text: context.settingsText('עדכון ספרייה'),
            isLoading: update?.isBusy ?? false,
            onPressed: update?.isBusy ?? false
                ? null
                : () => updates.add(const StartLibraryUpdate()),
          ),
      ],
    );
    if (updates == null) return content(null);
    return BlocBuilder<LibraryUpdateBloc, LibraryUpdateState>(
      bloc: updates,
      builder: (context, state) => content(state),
    );
  }
}
