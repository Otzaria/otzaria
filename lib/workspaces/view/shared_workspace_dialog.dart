import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/feedback/app_info_banner.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/workspaces/bloc/workspace_event.dart';
import 'package:otzaria/workspaces/shared_workspace_capture.dart';
import 'package:otzaria/workspaces/shared_workspace_catalog.dart';
import 'package:otzaria/workspaces/shared_workspace_link.dart';

Future<void> showSharedWorkspaceExport(
  BuildContext context, {
  required SharedWorkspaceCapture? capture,
}) {
  String? url;
  try {
    url = capture?.link?.toUri().toString();
  } on FormatException {
    // The dialog explains the size limit before anything reaches the clipboard.
  }
  final windowKeys = AppWindowKeys.of(context);
  return showDialogUntilTornDown<void>(
    context: context,
    builder: settingsDialogBuilder(
      context,
      (_) => SharedWorkspaceExportDialog(
        capture: capture,
        url: url,
        windowKeys: windowKeys,
      ),
    ),
  );
}

Future<bool> showSharedWorkspaceImport(
  BuildContext context,
  SharedWorkspaceLink link,
) async {
  final bloc = context.read<WorkspaceBloc>();
  final windowKeys = AppWindowKeys.of(context);
  final added = await showDialogUntilTornDown<bool>(
    context: context,
    builder: settingsDialogBuilder(
      context,
      (_) => SharedWorkspaceImportDialog(link: link, workspaceBloc: bloc),
    ),
  );
  if (added == true && context.mounted) {
    UiSnack.show(CommonMessages.savedSuccessfully, window: windowKeys);
  }
  return added == true;
}

class SharedWorkspaceExportDialog extends StatefulWidget {
  const SharedWorkspaceExportDialog({
    super.key,
    required this.capture,
    required this.url,
    required this.windowKeys,
  });

  final SharedWorkspaceCapture? capture;
  final String? url;
  final AppWindowKeys windowKeys;

  @override
  State<SharedWorkspaceExportDialog> createState() =>
      _SharedWorkspaceExportDialogState();
}

class _SharedWorkspaceExportDialogState
    extends State<SharedWorkspaceExportDialog> {
  bool _copying = false;

  Future<void> _copy() async {
    final url = widget.url;
    if (url == null || _copying) return;
    setState(() => _copying = true);
    try {
      await Clipboard.setData(ClipboardData(text: url));
      if (!mounted) return;
      UiSnack.show(CommonMessages.linkCopied, window: widget.windowKeys);
      Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        UiSnack.showError(
          CommonMessages.clipboardCopyError,
          window: widget.windowKeys,
        );
      }
    } finally {
      if (mounted) setState(() => _copying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final capture = widget.capture;
    final link = capture?.link;
    return AppDialogFrame(
      title: context.settingsText('שיתוף שולחן עבודה בקישור'),
      icon: FluentIcons.share_24_regular,
      size: AppDialogSize.large,
      scrollable: true,
      closeEnabled: !_copying,
      onConfirm: widget.url == null ? null : _copy,
      actions: [
        ActionButton.neutral(
          text: context.settingsText('ביטול'),
          onPressed: _copying ? null : () => Navigator.of(context).pop(),
        ),
        ActionButton.recommended(
          key: const ValueKey('copy-shared-workspace-link'),
          text: context.settingsText('העתק קישור'),
          icon: FluentIcons.copy_24_regular,
          isLoading: _copying,
          onPressed: widget.url == null || _copying ? null : _copy,
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppInfoBanner(
            message: context.settingsText(
              'הקישור משתף שמות ספרים ומיקומי קריאה. הוא אינו כולל הערות, חיפושים או הגדרות תצוגה. חלוניות מפוצלות ייפתחו ככרטיסיות נפרדות.',
            ),
          ),
          const SizedBox(height: AppTokens.spaceMD),
          if (widget.url == null)
            AppInfoBanner(
              tone: AppInfoBannerTone.warning,
              message: capture == null || link != null
                  ? context.settingsText(
                      'שולחן העבודה גדול מדי לקישור. אפשר לשתף עד {count} ספרים ובאורך קישור מוגבל.',
                      args: {'count': SharedWorkspaceLink.maxBooks},
                    )
                  : context.settingsText(
                      'אין בשולחן ספרים שניתן לשתף. שיתוף זמין לספרי טקסט ו־PDF מהספרייה הרשמית, בנוסח הראשי.',
                    ),
            ),
          if (link != null) ...[
            Text(link.name, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: AppTokens.spaceSM),
            _SharedBookList(books: link.books),
          ],
          if ((capture?.excludedCount ?? 0) > 0) ...[
            const SizedBox(height: AppTokens.spaceMD),
            AppInfoBanner(
              tone: AppInfoBannerTone.warning,
              message: context.settingsText(
                'כרטיסיות שאינן נכללות בקישור: {count}. ספרים אישיים או מצורפים, מהדורות חלופיות ותוכן שאינו ספר רשמי.',
                args: {'count': capture!.excludedCount},
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class SharedWorkspaceImportDialog extends StatefulWidget {
  const SharedWorkspaceImportDialog({
    super.key,
    required this.link,
    required this.workspaceBloc,
  });

  final SharedWorkspaceLink link;
  final WorkspaceBloc workspaceBloc;

  @override
  State<SharedWorkspaceImportDialog> createState() =>
      _SharedWorkspaceImportDialogState();
}

class _SharedWorkspaceImportDialogState
    extends State<SharedWorkspaceImportDialog> {
  SharedWorkspaceCatalog? _catalog;
  bool _loading = true;
  bool _saving = false;
  bool _failed = false;
  bool _changed = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final request = ++_request;
    setState(() {
      _loading = true;
      _failed = false;
      _catalog = null;
    });
    try {
      final catalog = await widget.workspaceBloc.sharedWorkspaceCatalogLoader();
      if (!mounted || request != _request) return;
      setState(() {
        _loading = false;
        _catalog = catalog.isCurrent ? catalog : null;
        _failed = !catalog.isCurrent;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  List<int> _available(SharedWorkspaceCatalog catalog) => [
    for (var i = 0; i < widget.link.books.length; i++)
      if (catalog.resolve(widget.link.books[i]) != null) i,
  ];

  void _import() {
    final catalog = _catalog;
    final bloc = widget.workspaceBloc;
    if (_saving || _loading || catalog == null || bloc.isClosed) return;
    final included = _available(catalog);
    if (included.isEmpty) return;
    setState(() => _saving = true);
    bloc.add(
      ImportSharedWorkspace(
        link: widget.link,
        catalogIdentity: catalog.identity,
        includedBookIndices: included,
        onCompleted: (result) {
          if (!mounted) return;
          setState(() => _saving = false);
          switch (result) {
            case SharedWorkspaceImportResult.created:
              Navigator.of(context).pop(true);
            case SharedWorkspaceImportResult.catalogChanged:
            case SharedWorkspaceImportResult.unavailable:
              _changed = true;
              unawaited(_load());
            case SharedWorkspaceImportResult.cancelled:
            case SharedWorkspaceImportResult.failed:
              setState(() => _failed = true);
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final catalog = _catalog;
    final available = catalog == null ? const <int>[] : _available(catalog);
    final canImport =
        !_loading &&
        !_saving &&
        !_failed &&
        !widget.workspaceBloc.isClosed &&
        available.isNotEmpty;
    return AppDialogFrame(
      title: context.settingsText('הוספת שולחן עבודה מקישור'),
      icon: FluentIcons.folder_add_24_regular,
      size: AppDialogSize.large,
      scrollable: true,
      closeEnabled: !_saving,
      onConfirm: canImport ? _import : null,
      actions: [
        ActionButton.neutral(
          text: context.settingsText('ביטול'),
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
        ),
        if (_failed)
          ActionButton.neutral(
            text: context.settingsText('נסה שוב'),
            onPressed: _saving ? null : _load,
          ),
        ActionButton.recommended(
          key: const ValueKey('import-shared-workspace'),
          text: context.settingsText('הוסף לשולחנות העבודה'),
          icon: FluentIcons.add_24_regular,
          isLoading: _saving,
          onPressed: canImport ? _import : null,
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.link.name,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: AppTokens.spaceSM),
          AppInfoBanner(
            message: context.settingsText(
              'ייווצר שולחן חדש עם הספרים שנמצאו בספרייה שלך. שולחן העבודה הפעיל יישאר ללא שינוי.',
            ),
          ),
          const SizedBox(height: AppTokens.spaceMD),
          if (_changed) ...[
            AppInfoBanner(
              tone: AppInfoBannerTone.warning,
              message: context.settingsText(
                'הספרייה השתנתה. בדוק שוב את הספרים לפני ההוספה.',
              ),
            ),
            const SizedBox(height: AppTokens.spaceMD),
          ],
          if (_loading)
            const LoadingIndicator()
          else if (_failed)
            AppInfoBanner(
              tone: AppInfoBannerTone.error,
              message: context.settingsText(
                'לא ניתן להוסיף את שולחן העבודה כרגע. נסה שוב.',
              ),
            )
          else ...[
            Text(
              context.settingsText(
                '{found} מתוך {total} ספרים זמינים להוספה',
                args: {
                  'found': available.length,
                  'total': widget.link.books.length,
                },
              ),
            ),
            const SizedBox(height: AppTokens.spaceSM),
            _SharedBookList(
              books: widget.link.books,
              availableIndices: available.toSet(),
            ),
          ],
        ],
      ),
    );
  }
}

class _SharedBookList extends StatelessWidget {
  const _SharedBookList({
    required this.books,
    this.availableIndices,
  });

  final List<SharedWorkspaceBook> books;
  final Set<int>? availableIndices;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (var i = 0; i < books.length; i++)
        Padding(
          key: ValueKey('shared-workspace-book-$i'),
          padding: const EdgeInsets.symmetric(vertical: AppTokens.spaceSM),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ContentDirectionality(child: Text(books[i].title)),
              Text(
                books[i].kind == SharedWorkspaceBookKind.pdf
                    ? context.settingsText(
                        'עמוד {page}',
                        args: {'page': books[i].position},
                      )
                    : context.settingsText(
                        'שורת מקור {line}',
                        args: {'line': books[i].position + 1},
                      ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (availableIndices != null && !availableIndices!.contains(i))
                Text(
                  context.settingsText('לא נמצא בספרייה המותקנת'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
          ),
        ),
    ],
  );
}
