import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/services/safer_pdf_export_repository.dart';
import 'package:otzaria/widgets/dialogs/selection_dialog.dart';

Future<SaferPdfExportFolder?> chooseSaferPdfExportFolder({
  required BuildContext context,
  required SaferPdfExportRepository repository,
  required bool Function() isCancelled,
}) async {
  final folders = await repository.availableFolders();
  if (!context.mounted || isCancelled()) return null;
  if (folders.isEmpty) throw const SaferPdfExportDenied();
  if (folders.length == 1) return folders.single;
  final selected = await showSelectionDialog<SaferPdfExportFolder>(
    context: context,
    title: context.settingsText('בחירת תיקייה מאושרת ל-PDF'),
    icon: FluentIcons.folder_24_regular,
    items: [
      for (final folder in folders)
        SelectionItem(
          value: folder,
          label: '\u2066${folder.path}\u2069',
          searchValue: folder.path,
        ),
    ],
  );
  return context.mounted && !isCancelled() ? selected : null;
}
