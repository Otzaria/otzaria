import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/library_update/library_update_work_status.dart'
    show libraryUpdateStatusText;
import 'package:otzaria/library_update/bloc/library_update_bloc.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:provider/provider.dart';

/// ההודעה היחידה בזמן פתיחת צורת הדף, מבחירת המסד ועד שהעמוד הראשון מוכן.
class FixedPageLoading extends StatelessWidget {
  const FixedPageLoading({super.key});

  static const message = 'טוען את צורת הדף...';

  @override
  Widget build(BuildContext context) =>
      LoadingIndicator(message: context.settingsText(message));
}

/// צורת הדף אינה זמינה, עם דרך יציאה: חזרה לטקסט ([onBackToText]), וכשהנתונים
/// חסרים ([offerLibraryUpdate]) גם עדכון ספרייה.
class FixedPageUnavailable extends StatefulWidget {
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
  State<FixedPageUnavailable> createState() => _FixedPageUnavailableState();
}

class _FixedPageUnavailableState extends State<FixedPageUnavailable> {
  /// אחרי לחיצה מוצגת גם הודעת מנוחה (למשל "מצב לא מקוון — עדכון מושבת").
  bool _requested = false;
  static const _updateLabel = 'עדכון ספרייה';

  String? _status(LibraryUpdateState? update) {
    if (update == null) return null;
    if (update.status != LibraryUpdateStatus.idle) {
      final status = libraryUpdateStatusText(update);
      // חוסם בגרסת התוכנה מחזיר את שם הכפתור, שכבר מוצג.
      return status == _updateLabel ? null : context.settingsText(status);
    }
    return _requested && update.message.isNotEmpty
        ? context.settingsText(update.message)
        : null;
  }

  @override
  Widget build(BuildContext context) {
    final updates = widget.offerLibraryUpdate
        ? Provider.of<LibraryUpdateBloc?>(context, listen: false)
        : null;
    Widget content(LibraryUpdateState? update) {
      final busy = update?.isBusy ?? false;
      return OtzariaEmptyState(
        icon: FluentIcons.book_question_mark_24_regular,
        title: context.settingsText(widget.title),
        message: _status(update),
        actions: [
          if (widget.onBackToText != null)
            ActionButton.neutral(
              text: context.settingsText('חזרה לטקסט'),
              onPressed: widget.onBackToText,
            ),
          if (updates != null)
            ActionButton.recommended(
              text: context.settingsText(_updateLabel),
              isLoading: busy,
              onPressed: busy
                  ? null
                  : () {
                      setState(() => _requested = true);
                      updates.add(const StartLibraryUpdate());
                    },
            ),
        ],
      );
    }

    if (updates == null) return content(null);
    return BlocBuilder<LibraryUpdateBloc, LibraryUpdateState>(
      bloc: updates,
      builder: (context, state) => content(state),
    );
  }
}
