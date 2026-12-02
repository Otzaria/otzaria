import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';
import 'package:otzaria/text_book/view/toc_navigator_screen.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/dialogs/app_dialogs.dart';
import 'package:otzaria/widgets/dialogs/dialog_teardown.dart';
import 'package:otzaria/widgets/dialogs/selection_dialog.dart';

/// בורר המיקום משתמש בעץ ובשורות של הספר שממנו נפתח, גם בתצוגה משולבת.
Future<void> showTextBookTocDialog({
  required BuildContext context,
  required LineScrollController lines,
}) {
  final bloc = context.read<TextBookBloc>();
  final direction = Directionality.of(context);
  return showDialogUntilTornDown<void>(
    context: context,
    builder: (_) => BlocProvider<TextBookBloc>.value(
      value: bloc,
      child: Directionality(
        textDirection: direction,
        child: _TextBookTocDialog(lines: lines),
      ),
    ),
  );
}

class _TextBookTocDialog extends StatefulWidget {
  const _TextBookTocDialog({required this.lines});

  final LineScrollController lines;

  @override
  State<_TextBookTocDialog> createState() => _TextBookTocDialogState();
}

class _TextBookTocDialogState extends State<_TextBookTocDialog>
    with DialogFocusRestorerMixin<_TextBookTocDialog> {
  final _searchFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    registerDialogFocusRestorer(_searchFocus);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _searchFocus.dispose();
    super.dispose();
  }

  void _close() {
    if (!mounted) return;
    final route = ModalRoute.of(context);
    if (route == null || !route.isActive) return;
    // ניווט יכול להסתיים לאחר ביטול, או כשכבר נפתח דיאלוג אחר. סוגרים רק
    // את הבורר הזה; לעולם לא את הנתיב שנמצא במקרה בראש ה-Navigator.
    if (route.isCurrent) {
      route.navigator?.pop();
    } else {
      route.navigator?.removeRoute(route);
    }
  }

  @override
  Widget build(BuildContext context) => AppDialogFrame(
    title: context.settingsText('תוכן עניינים'),
    icon: AppDialogIcons.selection,
    size: AppDialogSize.small,
    height: MediaQuery.sizeOf(context).height * SelectionDialog.maxHeightFactor,
    handleEnterKey: false,
    onClose: _close,
    actions: [
      ActionButton.neutral(
        text: context.settingsText('ביטול'),
        onPressed: _close,
      ),
    ],
    child: TocViewer(
      lines: widget.lines,
      focusNode: _searchFocus,
      isVisible: true,
      // TocViewer ממתין לגלילה. החלונית הצדדית נשארת במצבה הקודם.
      closeLeftPaneCallback: _close,
    ),
  );
}
