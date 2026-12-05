import 'package:flutter/material.dart';
import 'package:otzaria/widgets/dialogs/dialog_teardown.dart';

import '../models/talmud_daf_ref.dart';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/theme/app_tokens.dart';

Future<(int, int)?> showDafPrintRange(
  BuildContext context,
  List<DafPageRef> pages,
  int current, {
  String? Function(int)? labelForPage,
}) {
  var first = current, last = current;
  return showDialogUntilTornDown<(int, int)>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (context, setState) {
        void confirm() {
          if (first <= last) Navigator.of(dialog).pop((first, last));
        }

        return AppDialogFrame(
          title: 'טווח עמודים להדפסה',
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
              AppDropdownField<int>(
                value: first,
                semanticLabel: 'מעמוד',
                enableSearch: true,
                entries: [
                  for (var i = 0; i < pages.length; i++)
                    AppMenuEntry(
                      value: i,
                      label:
                          labelForPage?.call(i) ??
                          TalmudDafPosition.fromStem(pages[i].page)?.tocLabel ??
                          pages[i].page,
                    ),
                ],
                onSelected: (i) {
                  if (i != null) setState(() => first = i);
                },
              ),
              const SizedBox(height: AppTokens.spaceMD),
              AppDropdownField<int>(
                value: last,
                semanticLabel: 'עד עמוד',
                enableSearch: true,
                entries: [
                  for (var i = 0; i < pages.length; i++)
                    AppMenuEntry(
                      value: i,
                      label:
                          labelForPage?.call(i) ??
                          TalmudDafPosition.fromStem(pages[i].page)?.tocLabel ??
                          pages[i].page,
                    ),
                ],
                onSelected: (i) {
                  if (i != null) setState(() => last = i);
                },
              ),
            ],
          ),
        );
      },
    ),
  );
}
