import 'package:flutter/material.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/pdf_book/view/pdf_outlines_screen.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/dialogs/app_dialogs.dart';
import 'package:otzaria/widgets/dialogs/dialog_teardown.dart';
import 'package:otzaria/widgets/dialogs/selection_dialog.dart';
import 'package:pdfrx/pdfrx.dart';

Future<void> showPdfBookTocDialog({
  required BuildContext context,
  required String bookTitle,
  required List<PdfOutlineNode> outline,
  required PdfViewerController controller,
  required Future<void> Function(int pageNumber) onNavigateToPage,
}) {
  final direction = Directionality.of(context);
  return showDialogUntilTornDown<void>(
    context: context,
    builder: (_) => Directionality(
      textDirection: direction,
      child: _PdfBookTocDialog(
        bookTitle: bookTitle,
        outline: outline,
        controller: controller,
        onNavigateToPage: onNavigateToPage,
      ),
    ),
  );
}

class _PdfBookTocDialog extends StatefulWidget {
  const _PdfBookTocDialog({
    required this.bookTitle,
    required this.outline,
    required this.controller,
    required this.onNavigateToPage,
  });

  final String bookTitle;
  final List<PdfOutlineNode> outline;
  final PdfViewerController controller;
  final Future<void> Function(int pageNumber) onNavigateToPage;

  @override
  State<_PdfBookTocDialog> createState() => _PdfBookTocDialogState();
}

class _PdfBookTocDialogState extends State<_PdfBookTocDialog>
    with DialogFocusRestorerMixin<_PdfBookTocDialog> {
  final _searchFocus = FocusNode();
  bool _navigating = false;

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
    // תוצאת ניווט מאוחרת סוגרת רק את הבורר, ולא דיאלוג שנפתח מעליו.
    if (route.isCurrent) {
      route.navigator?.pop();
    } else {
      route.navigator?.removeRoute(route);
    }
  }

  Future<void> _navigate(int pageNumber) async {
    if (_navigating) return;
    _navigating = true;
    try {
      await widget.onNavigateToPage(pageNumber);
      _close();
    } finally {
      _navigating = false;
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
    child: OutlineView(
      title: widget.bookTitle,
      outline: widget.outline,
      controller: widget.controller,
      focusNode: _searchFocus,
      onNavigateToPage: _navigate,
    ),
  );
}
