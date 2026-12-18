import 'package:flutter/material.dart';
import 'package:otzaria/widgets/dialogs/dialog_teardown.dart';

import '../models/talmud_daf_ref.dart';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/theme/app_tokens.dart';

/// בוחר טווח ב-[pages]; כשהם חוצים מסכתות, כל קצה נבחר במסכת ובעמוד.
/// [groupTitle] הוא השם המשותף של המסכתות שברשימה.
Future<(int, int)?> showDafPrintRange(
  BuildContext context,
  List<DafPageRef> pages,
  int current, {
  String? Function(int)? labelForPage,
  String Function(String)? tractLabel,
  String? groupTitle,
}) {
  final tracts = <String, (int, int)>{};
  for (var i = 0; i < pages.length; i++) {
    final (start, _) = tracts[pages[i].tract] ?? (i, i);
    tracts[pages[i].tract] = (start, i);
  }
  final multiple = tracts.length > 1;
  var first = current, last = current;
  String label(int i) =>
      labelForPage?.call(i) ??
      TalmudDafPosition.fromStem(pages[i].page)?.tocLabel ??
      pages[i].page;

  return showDialogUntilTornDown<(int, int)>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (context, setState) {
        void confirm() {
          if (first <= last) Navigator.of(dialog).pop((first, last));
        }

        List<Widget> endpoint(
          String name,
          int value,
          bool isLast,
          ValueChanged<int> set,
        ) {
          final (start, end) = tracts[pages[value].tract]!;
          return [
            if (multiple) ...[
              AppDropdownField<String>(
                value: pages[value].tract,
                semanticLabel: '$name: מסכת',
                enableSearch: true,
                entries: [
                  for (final tract in tracts.keys)
                    AppMenuEntry(
                      value: tract,
                      label: tractLabel?.call(tract) ?? tract,
                    ),
                ],
                onSelected: (tract) {
                  if (tract == null) return;
                  final (a, b) = tracts[tract]!;
                  setState(() => set(isLast ? b : a));
                },
              ),
              const SizedBox(height: AppTokens.spaceSM),
            ],
            AppDropdownField<int>(
              value: value,
              semanticLabel: name,
              enableSearch: true,
              entries: [
                for (var i = start; i <= end; i++)
                  AppMenuEntry(value: i, label: label(i)),
              ],
              onSelected: (i) {
                if (i != null) setState(() => set(i));
              },
            ),
          ];
        }

        return AppDialogFrame(
          title: 'טווח עמודים להדפסה',
          subtitle: multiple ? groupTitle : null,
          icon: FluentIcons.print_24_regular,
          size: AppDialogSize.small,
          onConfirm: confirm,
          actions: [
            ActionButton.neutral(
              text: 'ביטול',
              onPressed: () => Navigator.of(dialog).pop(),
            ),
            ActionButton.recommended(
              text: 'המשך',
              onPressed: first <= last ? confirm : null,
            ),
          ],
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ...endpoint('מעמוד', first, false, (i) => first = i),
              const SizedBox(height: AppTokens.spaceMD),
              ...endpoint('עד עמוד', last, true, (i) => last = i),
            ],
          ),
        );
      },
    ),
  );
}
