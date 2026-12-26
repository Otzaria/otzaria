import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/info/app_info_service.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/app_report/bloc/app_report_bloc.dart';
import 'package:otzaria/app_report/bloc/app_report_event.dart';
import 'package:otzaria/app_report/bloc/app_report_state.dart';
import 'package:otzaria/app_report/repository/app_report_collector.dart';
import 'package:otzaria/app_report/services/app_report_service.dart';
import 'package:otzaria/app_report/services/crash_report_decision.dart';
import 'package:otzaria/app_report/services/crash_report_flow.dart';
import 'package:otzaria/app_report/services/session_context_snapshot.dart';
import 'package:otzaria/app_report/services/unclean_exit_detector.dart';
import 'package:otzaria/app_report/view/app_report_result_snack.dart';
import 'package:otzaria/app_report/view/widgets/app_report_preview_section.dart';
import 'package:otzaria/core/messages/report_messages.dart';
import 'package:otzaria/reports/view_scope.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_header.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/controls/segmented_control.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';
import 'package:otzaria/widgets/dialogs/dialog_teardown.dart';

/// מציג את ההצעה לדווח על קריסה של ההפעלה הקודמת.
Future<AppReportDeliveryResult?> showCrashPromptDialog(
  BuildContext context, {
  required CrashCandidate candidate,
  AppReportBloc Function()? createBloc,
  Future<void> Function(AppCrashReportMode mode)? saveMode,
  bool isDevelopmentBuild = false,
}) {
  return showDialogUntilTornDown<AppReportDeliveryResult>(
    context: context,
    barrierDismissible: false,
    builder: reportDialogBuilder(
      context,
      (_) => CrashPromptDialog(
        candidate: candidate,
        createBloc: createBloc,
        saveMode: saveMode,
        isDevelopmentBuild: isDevelopmentBuild,
      ),
    ),
  );
}

bool _crashPromptOpen = false;

/// מציג את ההצעה מעל ה-Navigator הראשי; false כשאין בו context, או כשהצעה
/// אחרת כבר פתוחה — הצעות אינן נערמות זו על זו.
Future<bool> showCrashPromptOnNavigator(
  CrashCandidate candidate, {
  @visibleForTesting
  Future<void> Function(BuildContext context, CrashCandidate candidate)? show,
}) async {
  if (_crashPromptOpen) return false;
  final context = navigatorKey.currentContext;
  if (context == null || !context.mounted) return false;
  _crashPromptOpen = true;
  try {
    await (show ?? _showDefault)(context, candidate);
  } finally {
    _crashPromptOpen = false;
  }
  return true;
}

Future<void> _showDefault(BuildContext context, CrashCandidate candidate) =>
    showCrashPromptDialog(
      context,
      candidate: candidate,
      isDevelopmentBuild:
          AppInfoService.isDevelopmentBuild ||
          candidate.previousSession?.developmentBuild == true,
    );

/// "אוצריא נסגרה באופן לא צפוי": תיאור ומייל רשות, תצוגה מקדימה, ובחירה
/// מה לעשות בקריסות הבאות.
class CrashPromptDialog extends StatefulWidget {
  const CrashPromptDialog({
    super.key,
    required this.candidate,
    this.createBloc,
    this.saveMode,
    this.isDevelopmentBuild = false,
  });

  final CrashCandidate candidate;
  final AppReportBloc Function()? createBloc;
  final Future<void> Function(AppCrashReportMode mode)? saveMode;

  /// בנייה של מפתח: גם במצב "תמיד לשלוח" הדיווח מגיע לכאן, עם הבהרה.
  final bool isDevelopmentBuild;

  static const String developmentBuildNotice =
      'זו בנייה של מפתח ולא גרסה רשמית, ולכן הדיווח לא נשלח אוטומטית. '
      'שלחו אותו רק אם התקלה אינה קשורה לשינויים המקומיים.';

  /// בקריסה מהפעלה קודמת החלון הנוכחי אינו מה שהיה פתוח בה.
  @visibleForTesting
  static AppReportCollector collectorFor(CrashCandidate candidate) =>
      AppReportCollector(
        includeCurrentContext: !candidate.occurredInPreviousRun,
        previousRunContext: () => SessionContextSnapshot.instance.previousFor(
          candidate.previousSession,
        ),
      );

  static const String title = 'אוצריא נסגרה באופן לא צפוי';
  static const String hangTitle = 'אוצריא נתקעה';
  static const String exitTitle = 'אוצריא קרסה בזמן הסגירה';

  @override
  State<CrashPromptDialog> createState() => _CrashPromptDialogState();
}

class _CrashPromptDialogState extends State<CrashPromptDialog> {
  late final AppReportBloc _bloc;
  final _description = TextEditingController();
  final _email = TextEditingController();
  late final AppCrashReportMode _initialMode;
  late AppCrashReportMode _nextTime;

  @override
  void initState() {
    super.initState();
    _initialMode = CrashReportFlow.currentMode();
    _nextTime = _initialMode;
    _bloc =
        (widget.createBloc?.call() ??
              AppReportBloc(
                trigger: AppReportTrigger.crashPrompt,
                collector: CrashPromptDialog.collectorFor(widget.candidate),
                initialType: CrashReportDecision.reportTypeFor(
                  widget.candidate,
                ),
                initialTitle: CrashReportDecision.titleFor(widget.candidate),
                signature: widget.candidate.signature,
                minidumpFile: widget.candidate.minidump,
                details: widget.candidate.details ?? '',
              ))
          ..add(const AppReportAttachmentsRequested());
  }

  @override
  void dispose() {
    _bloc.close();
    _description.dispose();
    _email.dispose();
    super.dispose();
  }

  Future<void> _saveMode() async {
    if (_nextTime == _initialMode) return;
    final save = widget.saveMode;
    if (save != null) return save(_nextTime);
    if (!Settings.isInitialized) return;
    await Settings.setValue(
      SettingsRepository.keyAppCrashReportMode,
      _nextTime.wireName,
    );
  }

  void _leave() {
    final state = _bloc.state;
    if (state is AppReportEditing && !state.isSending) {
      _bloc.add(const AppReportDraftSaved());
    }
  }

  void _dismiss() => _bloc.add(const AppReportDraftDiscarded());

  @override
  Widget build(BuildContext context) {
    return BlocProvider.value(
      value: _bloc,
      child: BlocConsumer<AppReportBloc, AppReportState>(
        listenWhen: (previous, current) =>
            current is AppReportEditing &&
            (current.isFinished ||
                current.draftSaved ||
                current.draftDiscarded ||
                current.invalidField !=
                    (previous is AppReportEditing
                        ? previous.invalidField
                        : null)),
        listener: (context, state) async {
          final editing = state as AppReportEditing;
          if (editing.invalidField case final field?) {
            UiSnack.showError(
              appReportInvalidFieldMessage(
                field,
                emailEmpty: editing.email.trim().isEmpty,
                context: context,
              ),
            );
          }
          if (editing.draftSaved || editing.draftDiscarded) {
            await _saveMode();
            if (!context.mounted) return;
            UiSnack.show(
              context.settingsText(
                editing.draftDiscarded
                    ? ReportMessages.appReportDraftDiscarded
                    : ReportMessages.appReportDraftSaved,
              ),
            );
            Navigator.of(context).pop();
          } else if (editing.isFinished && editing.result != null) {
            await _saveMode();
            if (!context.mounted) return;
            showAppReportResultSnack(editing.result!, context: context);
            Navigator.of(context).pop(editing.result);
          }
        },
        builder: (context, state) {
          final editing = state is AppReportEditing ? state : null;
          if (editing != null && _email.text != editing.email) {
            _email.text = editing.email;
          }
          return AppDialogFrame(
            title: context.settingsText(
              widget.candidate.isHang
                  ? CrashPromptDialog.hangTitle
                  : widget.candidate.duringExit
                  ? CrashPromptDialog.exitTitle
                  : CrashPromptDialog.title,
            ),
            subtitle: _incidentText(context),
            icon: FluentIcons.warning_24_regular,
            tone: AppDialogHeaderTone.error,
            scrollable: true,
            closeEnabled: !(editing?.isSending ?? false),
            // X, Escape ולחיצה בחוץ שומרים טיוטה, והמאזין סוגר.
            onDismissRequest: _leave,
            actions: _buildActions(context, editing),
            child: _buildBody(context, editing),
          );
        },
      ),
    );
  }

  String _incidentText(BuildContext context) {
    final candidate = widget.candidate;
    if (candidate.duringExit) {
      return context.settingsText(
        'בפעם הקודמת שסגרת את התוכנה, היא קרסה במהלך הסגירה.',
      );
    }
    if (!candidate.isHang) {
      return context.settingsText(
        'בהפעלה הקודמת התוכנה נסגרה בלי סגירה מסודרת.',
      );
    }
    if (candidate.occurredInPreviousRun) {
      return context.settingsText('בהפעלה הקודמת התוכנה הפסיקה להגיב.');
    }
    final seconds = candidate.hangDuration?.inSeconds ?? 0;
    return seconds > 0
        ? context.settingsText(
            'התוכנה הפסיקה להגיב למשך {seconds} שניות.',
            args: {'seconds': seconds},
          )
        : context.settingsText('התוכנה הפסיקה להגיב.');
  }

  Widget _buildBody(BuildContext context, AppReportEditing? state) {
    final theme = Theme.of(context);
    final bloc = context.read<AppReportBloc>();
    final enabled = state != null && !state.isSending;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.settingsText(
            'שליחת דיווח תעזור לנו למצוא את הסיבה ולתקן אותה.',
          ),
          style: theme.textTheme.bodyMedium,
        ),
        if (widget.isDevelopmentBuild) ...[
          const SizedBox(height: AppTokens.spaceSM),
          Text(
            context.settingsText(CrashPromptDialog.developmentBuildNotice),
            key: const ValueKey('crash-prompt-development-build'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
        ],
        const SizedBox(height: AppTokens.spaceMD),
        RtlTextField(
          key: const ValueKey('crash-prompt-description'),
          controller: _description,
          enabled: enabled,
          minLines: 2,
          maxLines: 5,
          decoration: InputDecoration(
            filled: true,
            fillColor: AppSurfaces.card(context),
            labelText: context.settingsText(
              widget.candidate.isHang
                  ? 'מה עשית לפני שהתוכנה נתקעה? (לא חובה)'
                  : 'מה עשית לפני הסגירה? (לא חובה)',
            ),
            alignLabelWithHint: true,
          ),
          onChanged: (value) => bloc.add(AppReportDescriptionChanged(value)),
        ),
        const SizedBox(height: 12),
        RtlTextField(
          key: const ValueKey('crash-prompt-email'),
          controller: _email,
          enabled: enabled,
          keyboardType: TextInputType.emailAddress,
          decoration: InputDecoration(
            filled: true,
            fillColor: AppSurfaces.card(context),
            labelText: context.settingsText('דואר אלקטרוני (לא חובה)'),
            errorText: state?.invalidField == 'reporterEmail'
                ? context.settingsText('הכתובת אינה תקינה')
                : null,
          ),
          onChanged: (value) => bloc.add(AppReportEmailChanged(value)),
        ),
        const SizedBox(height: 16),
        if (state == null)
          const Padding(
            padding: EdgeInsets.all(AppTokens.spaceLG),
            child: LoadingIndicator(),
          )
        else
          AppReportPreviewSection(
            diagnostics: state.diagnostics,
            errorLog: state.errorLog,
            includeDiagnostics: state.includeDiagnostics,
            includeErrorLog: state.includeErrorLog,
            minidump: state.minidump,
            includeMinidump: state.includeMinidump,
            onMinidumpChanged: (include) =>
                bloc.add(AppReportMinidumpToggled(include)),
            enabled: enabled,
            onDiagnosticsChanged: (include) =>
                bloc.add(AppReportDiagnosticsToggled(include)),
            onErrorLogChanged: (include) =>
                bloc.add(AppReportErrorLogToggled(include)),
          ),
        const SizedBox(height: 16),
        Text(
          context.settingsText('בפעם הבאה שזה יקרה:'),
          style: theme.textTheme.labelLarge,
        ),
        const SizedBox(height: 8),
        AppSegmentedControl<AppCrashReportMode>(
          // "תמיד לשלוח אוטומטית" לא נכנסת בשורה בדיאלוג צר או בטקסט מוגדל.
          maxLabelLines: AppDensity.of(context).isCompact ? 2 : 1,
          options: [
            SegmentOption(
              value: AppCrashReportMode.ask,
              label: context.settingsText('שאל אותי'),
            ),
            SegmentOption(
              value: AppCrashReportMode.always,
              label: context.settingsText('תמיד לשלוח אוטומטית'),
            ),
            SegmentOption(
              value: AppCrashReportMode.never,
              label: context.settingsText('אל תשאל שוב'),
            ),
          ],
          currentValue: _nextTime,
          expandToFillWidth: true,
          onChanged: (mode) => setState(() => _nextTime = mode),
        ),
        const SizedBox(height: 8),
      ],
    );
  }

  List<Widget> _buildActions(BuildContext context, AppReportEditing? state) {
    final isSending = state?.isSending ?? false;
    return [
      ActionButton.ghost(
        key: const ValueKey('crash-prompt-dismiss'),
        text: context.settingsText('השלך טיוטה'),
        onPressed: isSending ? null : _dismiss,
      ),
      ActionButton.ghost(
        key: const ValueKey('crash-prompt-save-draft'),
        text: context.settingsText('שמור טיוטה וצא זמנית'),
        onPressed: state == null || isSending ? null : _leave,
      ),
      ActionButton.recommended(
        key: const ValueKey('crash-prompt-send'),
        text: context.settingsText('שלח דיווח'),
        icon: FluentIcons.send_24_regular,
        isLoading: isSending,
        onPressed: state == null || isSending
            ? null
            : () => _bloc.add(const AppReportSubmitted()),
      ),
    ];
  }
}
