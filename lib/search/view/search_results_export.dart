import 'dart:async';
import 'dart:convert';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:otzaria/book_protection/repository/book_protection_repository.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_results_export_cubit.dart';
import 'package:otzaria/search/bloc/search_state.dart';
import 'package:otzaria/search/search_repository.dart'
    show SearchSnapshotChanged;
import 'package:otzaria/search/utils/search_result_book_display.dart';
import 'package:otzaria/search/utils/search_results_export_formatter.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/combined_tab.dart' show leafPanes;
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/utils/file/save_file_with_extension.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/controls/bar_button.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/dialogs/dialog_teardown.dart';
import 'package:otzaria/widgets/feedback/app_info_banner.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';

class SearchResultsExportAction extends StatelessWidget {
  const SearchResultsExportAction({
    super.key,
    required this.tab,
    this.compact = false,
  });

  final SearchingTab tab;
  final bool compact;

  Future<void> _open(BuildContext context) async {
    final search = tab.searchBloc;
    final tabs = context.read<TabsBloc>();
    bool isOwnerActive() {
      if (search.isClosed || tabs.isClosed) return false;
      final current = tabs.state.currentTab;
      return current != null &&
          leafPanes(current).any((pane) => identical(pane, tab));
    }

    if (!isOwnerActive()) return;
    final settings = context.read<SettingsBloc>().state;
    final formatter = SearchResultsExportFormatter(
      settings: settings,
      unavailableText: context.settingsText('טקסט השורה אינו זמין כעת'),
      loadProtection: (result) async {
        final book = (await search.resolveBookForIndexedPath(
          result.filePath,
          indexedTitle: result.title,
        )).book;
        if (book == null) throw const SearchSnapshotChanged();
        return BookProtectionRepository.instance.forBook(
          book,
          requireAvailable: true,
        );
      },
      loadDisplay: (result) async {
        final book = (await search.resolveBookForIndexedPath(
          result.filePath,
          indexedTitle: result.title,
        )).book;
        return book == null
            ? SearchResultBookDisplay.general
            : SearchResultBookDisplay.load(
                book,
                perBookSettingsEnabled: settings.enablePerBookSettings,
              );
      },
    );
    final export = search.createResultsExport(formatResult: formatter.format);
    if (export == null) return;
    try {
      await showDialogUntilTornDown<void>(
        context: context,
        builder: settingsDialogBuilder(
          context,
          (_) => BlocListener<TabsBloc, TabsState>(
            bloc: tabs,
            listener: (_, _) {
              if (!isOwnerActive()) unawaited(export.cancel());
            },
            child: SearchResultsExportDialog(
              export: export,
              isOwnerActive: isOwnerActive,
            ),
          ),
        ),
      );
    } finally {
      await export.close();
    }
  }

  @override
  Widget build(BuildContext context) =>
      BlocSelector<SearchBloc, SearchState, bool>(
        bloc: tab.searchBloc,
        selector: (_) => tab.searchBloc.canExportResults,
        builder: (context, canExport) => BarButton.icon(
          icon: FluentIcons.document_arrow_right_24_regular,
          tooltip: context.settingsText('העתקה וייצוא תוצאות אוצריא'),
          compact: compact,
          onPressed: canExport ? () => _open(context) : null,
        ),
      );
}

class SearchResultsExportDialog extends StatefulWidget {
  const SearchResultsExportDialog({
    super.key,
    required this.export,
    required this.isOwnerActive,
  });

  final SearchResultsExportCubit export;
  final bool Function() isOwnerActive;

  @override
  State<SearchResultsExportDialog> createState() =>
      _SearchResultsExportDialogState();
}

class _SearchResultsExportDialogState extends State<SearchResultsExportDialog> {
  bool _started = false;
  bool _writing = false;

  void _start() {
    if (!widget.isOwnerActive()) return;
    setState(() => _started = true);
    unawaited(widget.export.load());
  }

  @override
  void dispose() {
    unawaited(widget.export.cancel());
    super.dispose();
  }

  String _warning(SearchResultsExportWarning warning) => switch (warning) {
    SearchResultsExportWarning.truncated => context.settingsText(
      'מנוע החיפוש החזיר תוצאות חלקיות.',
    ),
    SearchResultsExportWarning.cancelled => context.settingsText(
      'האיסוף הופסק לבקשתך.',
    ),
    SearchResultsExportWarning.indexChanged => context.settingsText(
      'האינדקס השתנה במהלך האיסוף. הרץ את החיפוש מחדש לייצוא מלא.',
    ),
    SearchResultsExportWarning.missingResults => context.settingsText(
      'חלק מהתוצאות לא היו זמינות או הופיעו שוב בדפדוף.',
    ),
    SearchResultsExportWarning.unavailableText => context.settingsText(
      'הטקסט של חלק מהתוצאות חסר או אינו עדכני.',
    ),
    SearchResultsExportWarning.restrictedBook => context.settingsText(
      'תוצאות מספרים המוגבלים לייצוא הושמטו מהפלט.',
    ),
    SearchResultsExportWarning.sizeLimit => context.settingsText(
      'הפלט הגיע למגבלת הגודל. צמצם את טווח החיפוש כדי לייצא תוצאות נוספות.',
    ),
    SearchResultsExportWarning.failed => context.settingsText(
      'אירעה שגיאה באיסוף. נשמרו רק התוצאות שנאספו עד כה.',
    ),
  };

  String _count(SearchResultsExportState state) => context.settingsText(
    'נאספו {count} מתוך {total} תוצאות',
    args: {'count': state.collected, 'total': widget.export.total},
  );

  String _document(SearchResultsExportState state) => [
    context.settingsText('תוצאות חיפוש באוצריא'),
    context.settingsText(
      'שאילתה: {query}',
      args: {'query': widget.export.query},
    ),
    _count(state),
    if (state.isPartial) context.settingsText('פלט חלקי'),
    ...state.warnings.map(_warning),
    '',
    state.text,
  ].join('\n');

  Future<void> _write({required bool clipboard}) async {
    if (!mounted || _writing) return;
    final route = ModalRoute.of(context);
    bool hasOwner() => route?.isCurrent == true && widget.isOwnerActive();
    if (!hasOwner()) return;
    final document = _document(widget.export.state);
    setState(() => _writing = true);
    try {
      if (clipboard) {
        await Clipboard.setData(ClipboardData(text: document));
        if (mounted && hasOwner()) UiSnack.show(CommonMessages.textCopied);
      } else {
        final bytes = await compute(const Utf8Encoder().convert, document);
        if (!mounted || !hasOwner()) return;
        final saved = await saveFileWithExtension(
          fileName: context.settingsText('תוצאות חיפוש.txt'),
          extension: 'txt',
          bytes: bytes,
          context: context,
          canSave: () => mounted && hasOwner(),
        );
        if (mounted && hasOwner() && saved != null) {
          UiSnack.show(CommonMessages.savedSuccessfully);
        }
      }
    } catch (error, stack) {
      debugPrint('Writing search results export failed: $error\n$stack');
      if (mounted && hasOwner()) {
        UiSnack.showError(LibraryMessages.searchResultsExportWriteError);
      }
    } finally {
      if (mounted) setState(() => _writing = false);
    }
  }

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<SearchResultsExportCubit, SearchResultsExportState>(
        bloc: widget.export,
        builder: (context, state) => AppDialogFrame(
          title: context.settingsText('ייצוא תוצאות אוצריא'),
          icon: FluentIcons.document_arrow_right_24_regular,
          size: AppDialogSize.medium,
          scrollable: true,
          closeEnabled: !_writing,
          actions: [
            ActionButton.neutral(
              text: context.settingsText('סגור'),
              onPressed: _writing ? null : () => Navigator.of(context).pop(),
            ),
            if (!_started)
              ActionButton.recommended(
                text: context.settingsText('אסוף תוצאות'),
                onPressed: _start,
              )
            else if (state.isLoading)
              ActionButton.neutral(
                text: context.settingsText('עצור איסוף'),
                onPressed: () => unawaited(widget.export.cancel()),
              )
            else ...[
              ActionButton.neutral(
                text: context.settingsText('שמור TXT'),
                icon: FluentIcons.save_24_regular,
                onPressed: state.collected == 0 || _writing
                    ? null
                    : () => _write(clipboard: false),
              ),
              ActionButton.recommended(
                text: state.isPartial
                    ? context.settingsText('העתק פלט חלקי')
                    : context.settingsText('העתק תוצאות'),
                icon: FluentIcons.copy_24_regular,
                isLoading: _writing,
                onPressed: state.collected == 0 || _writing
                    ? null
                    : () => _write(clipboard: true),
              ),
            ],
          ],
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(widget.export.query),
              const SizedBox(height: AppTokens.spaceMD),
              Text(
                context.settingsText(
                  'איסוף תוצאות אוצריא מכל עמודי החיפוש, במגבלות שלהלן. מופעים מאוחדים יופרדו, ולכל מופע יצורפו הספר ומראה המקום. תוצאות תוספים אינן כלולות. תוצאות מספרים המוגבלים לייצוא יושמטו מהפלט.',
                ),
              ),
              const SizedBox(height: AppTokens.spaceMD),
              Text(
                context.settingsText(
                  'האיסוף מוגבל ל־{results} תוצאות ול־{characters} תווים. אם המגבלה תושג, יתקבל פלט חלקי.',
                  args: {
                    'results': NumberFormat.decimalPattern('en')
                        .format(widget.export.maxResults),
                    'characters': NumberFormat.decimalPattern('en')
                        .format(widget.export.maxCharacters),
                  },
                ),
              ),
              const SizedBox(height: AppTokens.spaceMD),
              Semantics(liveRegion: true, child: Text(_count(state))),
              if (_started && state.isLoading) ...[
                const SizedBox(height: AppTokens.spaceMD),
                const LoadingIndicator(),
              ],
              if (state.isPartial) ...[
                const SizedBox(height: AppTokens.spaceMD),
                AppInfoBanner(
                  title: context.settingsText('פלט חלקי'),
                  tone: AppInfoBannerTone.warning,
                  message: state.warnings.map(_warning).join('\n'),
                ),
              ],
            ],
          ),
        ),
      );
}
