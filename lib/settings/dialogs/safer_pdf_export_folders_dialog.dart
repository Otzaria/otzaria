import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/messages/settings_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/settings/bloc/safer_pdf_export_folders_bloc.dart';
import 'package:otzaria/settings/dialogs/safer_mode_password_dialog.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/services/safer_pdf_export_repository.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/utils/file/file_picker_dialog_options.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/dialogs/dialog_teardown.dart';

Future<void> showSaferPdfExportFoldersDialog(BuildContext context) async {
  final repository = SaferPdfExportRepository();
  SaferPdfExportAuthorization? authorization;
  final verified = await showDialogUntilTornDown<bool>(
    context: context,
    builder: settingsDialogBuilder(
      context,
      (_) => SaferModePasswordDialog(
        title: context.settingsText('אישור תיקיות לייצוא PDF'),
        hint: context.settingsText('הזן את סיסמת סייפר כדי לשנות יעדי ייצוא'),
        onVerify: (password) async {
          authorization = repository.authorize(password);
          return authorization != null;
        },
      ),
    ),
  );
  if (verified != true || authorization == null || !context.mounted) return;
  await showDialogUntilTornDown<void>(
    context: context,
    builder: settingsDialogBuilder(
      context,
      (_) => SaferPdfExportFoldersDialog(
        repository: repository,
        authorization: authorization!,
      ),
    ),
  );
}

class SaferPdfExportFoldersDialog extends StatelessWidget {
  final SaferPdfExportRepository repository;
  final SaferPdfExportAuthorization authorization;
  @visibleForTesting
  final Future<String?> Function()? pickFolder;

  const SaferPdfExportFoldersDialog({
    super.key,
    required this.repository,
    required this.authorization,
    this.pickFolder,
  });

  @override
  Widget build(BuildContext context) => BlocProvider(
    create: (_) => SaferPdfExportFoldersBloc(
      repository: repository,
      authorization: authorization,
    ),
    child: _FoldersBody(pickFolder: pickFolder),
  );
}

class _FoldersBody extends StatefulWidget {
  final Future<String?> Function()? pickFolder;

  const _FoldersBody({this.pickFolder});

  @override
  State<_FoldersBody> createState() => _FoldersBodyState();
}

class _FoldersBodyState extends State<_FoldersBody> {
  bool _picking = false;

  Future<void> _addFolder() async {
    final bloc = context.read<SaferPdfExportFoldersBloc>();
    if (_picking || bloc.state.busy) return;
    final window = AppWindowKeys.of(context);
    setState(() => _picking = true);
    try {
      final path = widget.pickFolder != null
          ? await widget.pickFolder!()
          : await withFilePickerOwner(
              context,
              (picker) => picker.getDirectoryPath(
                dialogTitle: context.settingsText('אישור תיקייה לייצוא PDF'),
                windowsOptions: modalWindowsOptions(context),
                linuxOptions: kModalLinuxOptions,
              ),
            );
      if (mounted && path != null) bloc.add(AddSaferPdfExportFolder(path));
    } catch (error, stack) {
      debugPrint('Safer PDF folder picker failed: $error\n$stack');
      if (mounted) {
        UiSnack.showError(
          context.settingsText(SettingsMessages.saferPdfFoldersFailed),
          window: window,
        );
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  @override
  Widget build(BuildContext context) =>
      BlocConsumer<SaferPdfExportFoldersBloc, SaferPdfExportFoldersState>(
        listener: (context, state) {
          if (state.failed) {
            UiSnack.showError(
              context.settingsText(SettingsMessages.saferPdfFoldersFailed),
              window: AppWindowKeys.of(context),
            );
          }
        },
        builder: (context, state) {
          final busy = _picking || state.busy;
          return AppDialogFrame(
            title: context.settingsText('תיקיות לייצוא PDF במצב סייפר'),
            icon: FluentIcons.folder_24_regular,
            size: AppDialogSize.medium,
            scrollable: true,
            closeEnabled: !busy,
            handleEnterKey: false,
            actions: [
              ActionButton.neutral(
                text: context.settingsText('סגור'),
                onPressed: busy ? null : () => Navigator.of(context).pop(),
              ),
              ActionButton.recommended(
                text: context.settingsText('אשר תיקייה'),
                icon: FluentIcons.folder_add_24_regular,
                isLoading: busy,
                onPressed: busy ? null : _addFolder,
              ),
            ],
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  context.settingsText(
                    'לתיקיות אלו אפשר לייצא PDF ללא סיסמה. '
                    'כשיש יעד זמין אחד, הקובץ יישמר בו אוטומטית.',
                  ),
                ),
                const SizedBox(height: AppTokens.spaceSM),
                Text(
                  context.settingsText(
                    'האישור מקומי למחשב ולתיקייה. אחרי החלפת התקן או סיסמה '
                    'יש לאשר שוב. קבצים קיימים לא יידרסו.',
                  ),
                ),
                const SizedBox(height: AppTokens.spaceSM),
                if (state.folders.isEmpty)
                  Center(
                    child: Text(
                      context.settingsText(
                        'לא אושרו תיקיות. הייצוא הרגיל נשאר מוגן בסיסמה.',
                      ),
                    ),
                  )
                else
                  ListView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: state.folders.length,
                    itemBuilder: (context, index) {
                      final folder = state.folders[index];
                      return ListTile(
                        title: Text(
                          folder.path,
                          textDirection: TextDirection.ltr,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: ActionButton.ghost(
                          text: context.settingsText('בטל אישור'),
                          onPressed: busy
                              ? null
                              : () => context
                                    .read<SaferPdfExportFoldersBloc>()
                                    .add(
                                      RemoveSaferPdfExportFolder(
                                        folder.id,
                                      ),
                                    ),
                        ),
                      );
                    },
                  ),
              ],
            ),
          );
        },
      );
}
