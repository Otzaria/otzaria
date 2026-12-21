import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/app_report/bloc/app_report_bloc.dart';
import 'package:otzaria/app_report/repository/app_report_collector.dart';
import 'package:otzaria/app_report/services/app_report_capture_coordinator.dart';
import 'package:otzaria/app_report/services/app_report_screen_recorder.dart';
import 'package:otzaria/core/diagnostics/app_context_snapshot.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/windowing/dialog_owner.dart';
import 'package:otzaria/core/windowing/multiview/in_process_tab_drop.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/reports/view_scope.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/app_report/bloc/app_report_event.dart';
import 'package:otzaria/app_report/bloc/app_report_state.dart';
import 'package:otzaria/app_report/services/app_report_service.dart';
import 'package:otzaria/app_report/view/app_report_result_snack.dart';
import 'package:otzaria/app_report/view/widgets/app_report_images_section.dart';
import 'package:otzaria/app_report/view/widgets/app_report_preview_section.dart';
import 'package:otzaria/core/messages/report_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/feedback/app_info_banner.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:otzaria/widgets/controls/segmented_control.dart';
import 'package:otzaria/widgets/layout/panel_scrollable_content.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';
import 'package:otzaria/widgets/dialogs/dialog_teardown.dart';

// טופס עשוי להישאר מצויר עד סוף אנימציית היציאה.
final _visibleReportDialogs = Expando<Set<Object>>();

class _AppReportCaptureAction {
  const _AppReportCaptureAction({
    required this.mode,
    required this.maxBudgetBytes,
  });

  final AppReportCaptureMode mode;
  final int maxBudgetBytes;
}

/// פותח את טופס הדיווח על התוכנה. מחזיר את תוצאת השליחה, או null בביטול.
///
/// השליחה שייכת לפעולה הזאת ולא לטופס (issue #7022): אפשר לסגור את הטופס
/// בזמן השליחה, והפעולה מסתיימת רק כשהשליחה נגמרת. כך מי שפתח את הטופס
/// מרענן תור והיסטוריה אחרי שעודכנו, התוצאה מוצגת בחלון שפתח את הטופס,
/// ומסירה שהסרת הטיוטה אחריה נכשלה פותחת שוב את הטופס לסיום השמירה המקומית.
Future<AppReportDeliveryResult?> showAppReportDialog(
  BuildContext context, {
  AppReportBloc Function()? createBloc,
  WidgetBuilder Function(BuildContext, WidgetBuilder)? dialogBuilder,
  @visibleForTesting AppReportScreenRecorder? captureRecorder,
  @visibleForTesting RgbaWindowCapturer? captureFrameOverride,
}) async {
  final window = AppWindowKeys.of(context);
  // פתיחה בזמן לכידה מחזירה לטופס שמחזיק את הטיוטה.
  if (window.cancelReportCapture()) return null;
  final visibleDialogs = _visibleReportDialogs[window] ??= {};
  bool canCapture() =>
      !window.isDisposed &&
      (window.id != AppWindowId.primary ||
          InProcessTabDrops.instance.isMainShown);

  // שומרים את מצב החלון הפותח לפני שהמסלול נבנה והפוקוס עשוי לעבור.
  final readingSync = createBloc == null ? _captureReadingSync(context) : null;
  final hwnd = DialogOwner.hwnd(context: context);
  final bloc =
      (createBloc?.call() ??
            AppReportBloc(
              trigger: AppReportTrigger.manual,
              collector: AppReportCollector(readingSync: readingSync),
            ))
        ..add(const AppReportAttachmentsRequested());
  WidgetBuilder builder = (_) => AppReportDialog(bloc: bloc);
  if (dialogBuilder != null) builder = dialogBuilder(context, builder);
  builder = reportDialogBuilder(context, builder);
  try {
    var host = context;
    while (true) {
      if (!host.mounted) return null;
      // מסירה קודמת שנכשלה בניקוי המקומי יכולה לפתוח טופס בזמן לכידה.
      window.cancelReportCapture();
      final dialog = Object();
      visibleDialogs.add(dialog);
      ModalRoute<Object?>? dialogRoute;
      final Object? outcome;
      try {
        outcome = await showDialogUntilTornDown<Object?>(
          context: host,
          barrierDismissible: false,
          builder: (context) {
            dialogRoute = ModalRoute.of<Object?>(context);
            return builder(context);
          },
        );
      } finally {
        final teardown = dialogRoute?.completed;
        if (teardown == null) {
          visibleDialogs.remove(dialog);
        } else {
          unawaited(teardown.then((_) => visibleDialogs.remove(dialog)));
        }
      }
      if (outcome is _AppReportCaptureAction) {
        // pop משלים את התוצאה לפני אנימציית היציאה; הטופס עשוי להכיל מידע פרטי.
        await dialogRoute!.completed;
        if (!host.mounted || !canCapture()) return null;
        final captured = visibleDialogs.isEmpty
            ? await runAppReportScreenCapture(
                windowKeys: window,
                hwnd: hwnd,
                mode: outcome.mode,
                maxBudgetBytes: outcome.maxBudgetBytes,
                recorder: captureRecorder,
                captureFrameOverride: captureFrameOverride,
              )
            : null;
        if (!canCapture()) return null;
        final current = bloc.state;
        final feedback = window.navigator.currentContext;
        if (captured != null && current is AppReportEditing) {
          final merged = mergeAppReportImages(
            current.images,
            [captured],
            otherAttachmentBytes: bloc.otherAttachmentBytes(current),
          );
          if (merged.rejection != null &&
              feedback != null &&
              feedback.mounted) {
            final message = switch (merged.rejection!) {
              AppReportImageRejection.tooLarge => feedback.settingsText(
                ReportMessages.appReportImageTooLargeTemplate,
                args: {
                  'limit': AppReportImage.maxBytes ~/ AppReportImage.megabyte,
                },
              ),
              AppReportImageRejection.totalTooLarge => feedback.settingsText(
                ReportMessages.appReportAttachmentsTooLargeTemplate,
                args: {
                  'limit':
                      AppReportImage.maxTotalBytes ~/ AppReportImage.megabyte,
                },
              ),
              AppReportImageRejection.tooMany => feedback.settingsText(
                ReportMessages.appReportTooManyImagesTemplate,
                args: {'count': AppReportImage.maxCount},
              ),
            };
            UiSnack.showError(message, window: window);
          }
          if (merged.images.length != current.images.length) {
            bloc.add(AppReportImagesChanged(merged.images));
          }
        }
        if (feedback == null || !feedback.mounted) return null;
        host = feedback;
        continue;
      }
      final delivery = bloc.delivery;
      await delivery;
      final state = bloc.state;
      final finished = state is AppReportEditing && state.isFinished;
      final result = finished ? state.result : null;
      final feedback = window.navigator.currentContext;
      if (feedback == null || !feedback.mounted) return result;
      if (result != null) {
        showAppReportResultSnack(result, context: feedback, window: window);
        return result;
      }
      // רק שליחה שהטופס נסגר באמצעה מדווחת כאן; את השאר הטופס כבר הציג.
      if (delivery == null ||
          state is! AppReportEditing ||
          state.invalidField == null) {
        return null;
      }
      // הטופס נסגר באמצע השליחה והיא לא הושלמה; התוכן נשאר בטיוטה.
      _showInvalidField(state, feedback, window);
      if (state.invalidField != 'draftFinalize') return null;
      // נמסר, אבל הטיוטה לא הוסרה: רק הטופס מאפשר לסיים בלי לשלוח שוב.
      host = feedback;
    }
  } finally {
    // כמו בסגירת הטופס: התוצאה לא ממתינה לסגירת ה-bloc.
    unawaited(bloc.close());
  }
}

void _showInvalidField(
  AppReportEditing state,
  BuildContext context,
  AppWindowKeys window,
) => UiSnack.showError(
  appReportInvalidFieldMessage(
    state.invalidField!,
    emailEmpty: state.email.trim().isEmpty,
    context: context,
  ),
  window: window,
);

Map<String, Object?>? _captureReadingSync(BuildContext context) {
  try {
    final tabs = context.read<TabsBloc?>()?.state;
    if (tabs == null) return null;
    final sync = describeReadingSync(tabs);
    if (sync == null) return null;
    return {
      'windowId': AppWindowKeys.of(context).id.value,
      'capturedAt': DateTime.now().toUtc().toIso8601String(),
      ...sync,
    };
  } catch (error) {
    return {'error': error.runtimeType.toString()};
  }
}

/// תוויות סוגי הדיווח בטופס.
String appReportTypeLabel(AppReportType type) => switch (type) {
  AppReportType.bug => 'תקלה',
  AppReportType.crash => 'קריסה',
  AppReportType.performance => 'ביצועים',
  AppReportType.suggestion => 'הצעה',
};

/// האייקון של כל סוג דיווח בבורר. הבורר הוא הפקד הראשון בטופס, והאייקון
/// הוא מה שמבדיל בין ארבע התוויות הקצרות במבט.
IconData appReportTypeIcon(AppReportType type) => switch (type) {
  AppReportType.bug => FluentIcons.bug_24_regular,
  AppReportType.crash => FluentIcons.error_circle_24_regular,
  AppReportType.performance => FluentIcons.top_speed_24_regular,
  AppReportType.suggestion => FluentIcons.lightbulb_24_regular,
};

/// קיצור השליחה, כמו בדיווח על טעות בספר ובעורך ההערות.
const String _sendShortcut = 'ctrl+enter';

/// טופס דיווח ידני על התוכנה: סוג, כותרת, תיאור, שלבי שחזור, מייל (חובה)
/// ותצוגה מקדימה של הצרופות.
class AppReportDialog extends StatefulWidget {
  const AppReportDialog({super.key, required this.bloc});

  /// שייך ל-[showAppReportDialog], שסוגר אותו אחרי שהשליחה הסתיימה.
  final AppReportBloc bloc;

  @override
  State<AppReportDialog> createState() => _AppReportDialogState();
}

class _AppReportDialogState extends State<AppReportDialog> {
  AppReportBloc get _bloc => widget.bloc;
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _steps = TextEditingController();
  final _email = TextEditingController();
  final _deliveryFocus = FocusNode(skipTraversal: true);

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _steps.dispose();
    _email.dispose();
    _deliveryFocus.dispose();
    super.dispose();
  }

  void _syncControllers(AppReportEditing state) {
    if (_email.text != state.email) _email.text = state.email;
    if (_title.text != state.title) _title.text = state.title;
    if (_description.text != state.description) {
      _description.text = state.description;
    }
    if (_steps.text != state.steps) _steps.text = state.steps;
  }

  @override
  Widget build(BuildContext context) {
    return BlocProvider.value(
      value: _bloc,
      child: BlocConsumer<AppReportBloc, AppReportState>(
        listenWhen: (previous, current) =>
            current is AppReportEditing &&
            (previous is! AppReportEditing ||
                (previous.submission != current.submission &&
                    current.submission == AppReportSubmission.sending) ||
                previous.invalidField != current.invalidField ||
                previous.isFinished != current.isFinished ||
                previous.draftSaved != current.draftSaved ||
                previous.draftDiscarded != current.draftDiscarded),
        listener: (context, state) {
          if (state is! AppReportEditing) return;
          // הטופס כבר נסגר באמצע השליחה: התוצאה מוצגת ב-showAppReportDialog.
          final route = ModalRoute.of(context);
          if (route?.isActive == false) return;
          if (state.draftDiscarded ||
              state.draftSaved ||
              (state.isFinished && state.result != null)) {
            if (state.draftDiscarded) {
              UiSnack.show(
                context.settingsText(ReportMessages.appReportDraftDiscarded),
              );
            } else if (state.draftSaved && state.hasDraft) {
              UiSnack.showSuccess(
                context.settingsText(ReportMessages.appReportDraftSaved),
              );
            }
            // טופס נוסף, למשל לניקוי טיוטה, יכול להיפתח מעל הטופס הזה.
            if (route != null && !route.isCurrent) {
              route.navigator?.removeRoute(route);
            } else {
              Navigator.of(context).pop();
            }
            return;
          }
          if (state.submission == AppReportSubmission.sending) {
            // השדות כבויים בזמן שליחה. הפוקוס נשאר בתוך פעולות המקלדת של הטופס.
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted &&
                  route?.isCurrent == true &&
                  AppWindowKeys.isActiveWindow(context) &&
                  identical(_bloc.state, state)) {
                _deliveryFocus.requestFocus();
              }
            });
            return;
          }
          if (state.invalidField != null) {
            _showInvalidField(state, context, AppWindowKeys.of(context));
          }
        },
        builder: (context, state) {
          if (state is AppReportEditing) _syncControllers(state);
          final send = _sendAction(state);
          return CallbackShortcuts(
            bindings: {
              if (send != null)
                for (final activator in ShortcutHelper.activatorsFromShortcut(
                  _sendShortcut,
                ))
                  activator: send,
            },
            child: AppDialogFrame(
              size: AppDialogSize.large,
              icon: FluentIcons.person_feedback_24_regular,
              title: context.settingsText('דיווח על תקלה בתוכנה'),
              subtitle: context.settingsText(
                'ככל שהתיאור מדויק יותר, כך קל יותר לאתר את התקלה ולתקן אותה',
              ),
              closeEnabled: !(_isLocallyBusy(state)),
              // X, Escape ולחיצה בחוץ עוברים ב-_leave: טיוטה, או סגירה.
              onDismissRequest: _leave,
              actions: _buildActions(context, state),
              padding: EdgeInsets.zero,
              child: switch (state) {
                AppReportCollecting() => const Padding(
                  padding: EdgeInsets.all(AppTokens.spaceXL),
                  child: LoadingIndicator(),
                ),
                // הפס גלוי מההתחלה: בחלון נמוך אין סימן אחר לכך שיש עוד שדות
                // מתחת.
                AppReportEditing() => PanelScrollableContent(
                  thumbVisibility: true,
                  padding: const EdgeInsets.fromLTRB(
                    AppTokens.spaceLG,
                    AppTokens.spaceMD,
                    AppTokens.spaceLG,
                    0,
                  ),
                  child: Focus(
                    focusNode: _deliveryFocus,
                    child: _buildForm(context, state),
                  ),
                ),
              },
            ),
          );
        },
      ),
    );
  }

  /// תווית שדה: אייקון שמזהה את סוג המידע, ולצידו שם השדה. הצורה זהה
  /// לשורת ההגדרה שבמסך ההגדרות, ולכן הטופס נקרא כחלק מאותה מערכת.
  Widget _fieldLabel(
    BuildContext context,
    IconData icon,
    String label, {
    String? hint,
  }) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppTokens.spaceXS),
      child: Row(
        children: [
          Icon(
            icon,
            size: AppTokens.iconSM,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: AppTokens.spaceSM),
          // בטלפון התווית וההערה יורדות שורה, ולא גולשות.
          Flexible(
            child: Text.rich(
              TextSpan(
                text: context.settingsText(label),
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
                children: [
                  if (hint != null)
                    TextSpan(
                      text: ' ${context.settingsText(hint)}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildForm(BuildContext context, AppReportEditing state) {
    final bloc = context.read<AppReportBloc>();
    final enabled =
        !state.isSending &&
        state.invalidField != 'draftFinalize' &&
        state.invalidField != 'draftLoad';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (state.hasDraft) ...[
          _buildDraftNotice(context, enabled: enabled),
          const SizedBox(height: AppTokens.spaceMD),
        ],
        AppInfoBanner(
          message: context.settingsText(
            'כאן מדווחים על התוכנה ועל הכלים המובנים בה (למשל לוח השנה '
            'והגימטריה). תוספים הם רכיבים שהותקנו בנפרד ופותחו על ידי '
            'אחרים — על תקלה בתוסף יש לדווח למפתח התוסף, דרך התוסף עצמו.',
          ),
        ),
        const SizedBox(height: AppTokens.spaceMD),
        _fieldLabel(context, FluentIcons.tag_24_regular, 'סוג הדיווח'),
        AppSegmentedControl<AppReportType>(
          options: [
            for (final type in AppReportType.values)
              SegmentOption(
                value: type,
                label: context.settingsText(appReportTypeLabel(type)),
                icon: appReportTypeIcon(type),
              ),
          ],
          currentValue: state.type,
          expandToFillWidth: true,
          onChanged: enabled
              ? (type) => bloc.add(AppReportTypeChanged(type))
              : (_) {},
        ),
        const SizedBox(height: AppTokens.spaceMD),
        _fieldLabel(context, FluentIcons.textbox_24_regular, 'כותרת'),
        RtlTextField(
          key: const ValueKey('app-report-title'),
          controller: _title,
          enabled: enabled,
          autofocus: true,
          decoration: InputDecoration(
            hintText: context.settingsText('משפט אחד שמתאר את הבעיה'),
            errorText: state.invalidField == 'title'
                ? context.settingsText('יש למלא כותרת')
                : null,
          ).filledOnDialog(context),
          onChanged: (value) => bloc.add(AppReportTitleChanged(value)),
        ),
        const SizedBox(height: AppTokens.spaceMD),
        _fieldLabel(
          context,
          OtzariaIcons.alef_exclamation_24_filled,
          'מה קרה?',
        ),
        RtlTextField(
          key: const ValueKey('app-report-description'),
          controller: _description,
          enabled: enabled,
          // השדה גדל עם הטקסט, והטופס הוא אזור הגלילה היחיד: שדה שגולל בעצמו
          // לוכד את הגלגלת ואת הגרירה, ובחלון נמוך הוא כמעט כל הגובה.
          minLines: 3,
          maxLines: null,
          decoration: InputDecoration(
            hintText: context.settingsText('מה ציפית שיקרה, ומה קרה בפועל'),
            alignLabelWithHint: true,
            errorText: state.invalidField == 'description'
                ? context.settingsText('יש לתאר את התקלה')
                : null,
          ).filledOnDialog(context),
          onChanged: (value) => bloc.add(AppReportDescriptionChanged(value)),
        ),
        const SizedBox(height: AppTokens.spaceMD),
        _fieldLabel(
          context,
          OtzariaIcons.text_number_list_24_regular,
          'שלבים לשחזור',
          hint: '(לא חובה)',
        ),
        RtlTextField(
          key: const ValueKey('app-report-steps'),
          controller: _steps,
          enabled: enabled,
          minLines: 2,
          maxLines: null,
          decoration: InputDecoration(
            hintText: context.settingsText('מה עשית לפני שהתקלה הופיעה'),
            alignLabelWithHint: true,
          ).filledOnDialog(context),
          onChanged: (value) => bloc.add(AppReportStepsChanged(value)),
        ),
        const SizedBox(height: AppTokens.spaceMD),
        _fieldLabel(
          context,
          FluentIcons.mail_24_regular,
          'דואר אלקטרוני לחזרה אליך',
        ),
        RtlTextField(
          key: const ValueKey('app-report-email'),
          controller: _email,
          enabled: enabled,
          keyboardType: TextInputType.emailAddress,
          decoration: InputDecoration(
            hintText: 'name@example.com',
            errorText: state.invalidField == 'reporterEmail'
                ? context.settingsText('נדרשת כתובת תקינה')
                : null,
          ).filledOnDialog(context),
          onChanged: (value) => bloc.add(AppReportEmailChanged(value)),
        ),
        const SizedBox(height: AppTokens.spaceMD),
        AppReportImagesSection(
          otherAttachmentBytes: bloc.otherAttachmentBytes(state),
          images: state.images,
          enabled: enabled,
          onChanged: (images) => bloc.add(AppReportImagesChanged(images)),
          onCaptureScreenshot: () =>
              _startCapture(state, AppReportCaptureMode.screenshot),
          onRecordGif: () =>
              _startCapture(state, AppReportCaptureMode.recordGif),
        ),
        const SizedBox(height: AppTokens.spaceLG),
        _fieldLabel(
          context,
          FluentIcons.attach_24_regular,
          'מה נשלח יחד עם הדיווח',
        ),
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
        const SizedBox(height: AppTokens.spaceMD),
      ],
    );
  }

  Widget _buildDraftNotice(BuildContext context, {required bool enabled}) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Icon(
          FluentIcons.drafts_24_regular,
          size: AppTokens.iconSM,
          color: theme.colorScheme.onSurfaceVariant,
        ),
        const SizedBox(width: AppTokens.spaceSM),
        Expanded(
          child: Text(
            context.settingsText('הטופס נטען מטיוטה שמורה'),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        ActionButton.ghost(
          key: const ValueKey('app-report-discard-draft'),
          text: context.settingsText('השלך טיוטה'),
          icon: FluentIcons.delete_24_regular,
          onPressed: enabled ? _discardDraft : null,
        ),
      ],
    );
  }

  bool get _offline =>
      Settings.isInitialized &&
      (Settings.getValue<bool>(SettingsRepository.keyOfflineMode) ?? false);

  /// הפעולה של כפתור השליחה, או null כשהוא כבוי או מוסתר. משותפת לכפתור
  /// ולקיצור, כדי שלא יפעלו בתנאים שונים.
  VoidCallback? _sendAction(AppReportState state) {
    if (state is! AppReportEditing ||
        state.isSending ||
        state.invalidField == 'draftLoad') {
      return null;
    }
    return () => _bloc.add(AppReportSubmitted(queueOnly: _offline));
  }

  /// שמירת טיוטה או השלכתה: הטופס נשאר עד שהן מסתיימות. שליחה אינה נועלת.
  bool _isLocallyBusy(AppReportState state) =>
      state is AppReportEditing &&
      state.submission == AppReportSubmission.saving;

  List<Widget> _buildActions(BuildContext context, AppReportState state) {
    final editing = state is AppReportEditing ? state : null;
    final busy = editing?.isSending ?? false;
    final delivering = editing?.submission == AppReportSubmission.sending;
    final finalizing = editing?.invalidField == 'draftFinalize';
    final loadFailed = editing?.invalidField == 'draftLoad';
    return [
      // ההודעה בשורה משלה מעל הכפתורים.
      if (_offline && !finalizing)
        SizedBox(
          width: double.infinity,
          child: Text(
            context.settingsText(
              'מצב מנותק: הדיווח יישמר בתור לשליחה או להעברה, לאחר השלמת השדות הנדרשים.',
            ),
          ),
        ),
      if (_bloc.supportsDraft && !finalizing && !loadFailed)
        ActionButton.ghost(
          key: const ValueKey('app-report-discard'),
          text: context.settingsText('השלך טיוטה'),
          onPressed: editing == null || busy ? null : _discardDraft,
        ),
      ActionButton.neutral(
        key: const ValueKey('app-report-save-draft'),
        text: context.settingsText(
          _bloc.supportsDraft && !loadFailed && !delivering
              ? 'שמור טיוטה וצא זמנית'
              : 'סגור',
        ),
        onPressed: _isLocallyBusy(state) || finalizing ? null : _leave,
      ),
      if (!_offline && !finalizing && !loadFailed)
        ActionButton.neutral(
          key: const ValueKey('app-report-queue'),
          text: context.settingsText('שמור בתור'),
          onPressed: editing == null || busy
              ? null
              : () => _bloc.add(
                  const AppReportSubmitted(queueOnly: true),
                ),
        ),
      if (!loadFailed)
        ActionButton.recommended(
          key: const ValueKey('app-report-send'),
          text: context.settingsText(
            finalizing
                ? 'סיים שמירה מקומית'
                : _offline
                ? 'שמור בתור'
                : 'שלח',
          ),
          icon: FluentIcons.send_24_regular,
          tooltip: ShortcutHelper.formatShortcutForDisplay(_sendShortcut),
          isLoading: busy,
          onPressed: _sendAction(state),
        ),
    ];
  }

  void _leave() {
    final state = _bloc.state;
    if (_isLocallyBusy(state) ||
        (state is AppReportEditing && state.invalidField == 'draftFinalize')) {
      return;
    }
    // השליחה ממשיכה ברקע, ו-showAppReportDialog ממתין לה.
    if (_bloc.delivery != null) {
      Navigator.of(context).pop();
      return;
    }
    if (_bloc.supportsDraft &&
        state is AppReportEditing &&
        state.invalidField != 'draftLoad') {
      _bloc.add(const AppReportDraftSaved());
    } else {
      Navigator.of(context).pop();
    }
  }

  void _discardDraft() => _bloc.add(const AppReportDraftDiscarded());

  void _startCapture(AppReportEditing state, AppReportCaptureMode mode) {
    if (state.isSending ||
        state.invalidField == 'draftFinalize' ||
        state.invalidField == 'draftLoad') {
      return;
    }
    if (state.images.length >= AppReportImage.maxCount) {
      UiSnack.showError(
        context.settingsText(
          ReportMessages.appReportTooManyImagesTemplate,
          args: {'count': AppReportImage.maxCount},
        ),
      );
      return;
    }
    final usedImagesBytes = state.images.fold<int>(
      0,
      (sum, img) => sum + img.bytes.length,
    );
    final remaining =
        AppReportImage.maxTotalBytes -
        _bloc.otherAttachmentBytes(state) -
        usedImagesBytes;
    if (remaining <= 0) {
      UiSnack.showError(
        context.settingsText(
          ReportMessages.appReportAttachmentsTooLargeTemplate,
          args: {
            'limit': AppReportImage.maxTotalBytes ~/ AppReportImage.megabyte,
          },
        ),
      );
      return;
    }
    Navigator.of(context).pop(
      _AppReportCaptureAction(mode: mode, maxBudgetBytes: remaining),
    );
  }
}
