import 'dart:async';

import 'package:flutter/material.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/messages/tools_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/tools/calendar/helpers/zmanim_helpers.dart'
    as zmanim_helpers;
import 'package:otzaria/tools/calendar/dialogs/calendar_zman_alert_dialog.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:otzaria/tools/calendar/widgets/calendar_time_entry.dart';

/// מפעיל פעולת cubit ברקע (fire-and-forget) ומציג שגיאות דרך UiSnack
/// במקום לבלוע אותן בשקט. נדרש כי await ישיר גורם לקפיאת UI בזמן
/// שכלול ההתראות (חישוב זמנים יומי + תזמון notifications מערכת).
void runZmanAlertOp(Future<void> future) {
  unawaited(
    future.catchError((Object error, StackTrace stackTrace) {
      debugPrint('ZmanAlert op failed: $error\n$stackTrace');
      UiSnack.showError(ToolsMessages.zmanAlertUpdateError);
    }),
  );
}

String _formatAlertMinutes(int minutes) {
  if (minutes < 60) return "$minutes דק'";
  final hours = minutes ~/ 60;
  final mins = minutes % 60;
  if (mins == 0) return hours == 1 ? 'שעה' : '$hours שעות';
  return hours == 1 ? "שעה ו$mins דק'" : "$hours שעות ו$mins דק'";
}

/// מה ששני כרטיסים באותה שורה בגריד חולקים, כדי שיהיו באותו גובה: אם
/// לאחד מהם יש התראה פעילה, שורת ההתראה נשמרת (שקופה) גם בשני.
class ZmanRowLayout {
  final bool reserveAlertLine;

  /// האם לכרטיס כלשהו בשורה יש כותרת משנית. אם לא, כרטיס בלי כותרת משנית
  /// מוותר על השורה שלה כליל, והפעמון עובר לשורת השעה.
  final bool reserveLabelRow;

  const ZmanRowLayout({
    required this.reserveAlertLine,
    required this.reserveLabelRow,
  });

  factory ZmanRowLayout.of(
    List<CalendarTimeEntry> row,
    Map<String, ZmanAlertPreference?> alerts,
  ) {
    bool hasAlert(CalendarTimeEntry e) =>
        alerts[e.id] != null ||
        e.alertOptions.any((option) => alerts[option.id] != null);
    return ZmanRowLayout(
      reserveAlertLine: row.any(hasAlert),
      reserveLabelRow: row.any(
        (e) => ZmanCard._segmentsOf(e).any((s) => s.label.isNotEmpty),
      ),
    );
  }
}

/// חצי אחד בכרטיס כפול (למשל מג"א / גר"א): כותרת, שעה והתראה משלו.
class _ZmanSegment {
  final String label;
  final String time;
  final CalendarTimeAlertOption? alertOption;

  const _ZmanSegment({
    required this.label,
    required this.time,
    required this.alertOption,
  });

  /// התווית נבנית כ-"<כותרת> <שעה>" (`pairedCalendarTimeEntry`); מפרקים ברווח האחרון.
  factory _ZmanSegment.parse(String text, CalendarTimeAlertOption? option) {
    final lastSpace = text.lastIndexOf(' ');
    return _ZmanSegment(
      label: lastSpace == -1 ? '' : text.substring(0, lastSpace),
      time: lastSpace == -1 ? text : text.substring(lastSpace + 1),
      alertOption: option,
    );
  }
}

class _ZmanCardColors {
  final Color background;
  final Color primary;
  final Color secondary;
  final Color accent;

  const _ZmanCardColors({
    required this.background,
    required this.primary,
    required this.secondary,
    required this.accent,
  });
}

/// כרטיס של זמן אחד בחלונית הזמנים.
///
/// מבנה: שם הזמן (ופירוט השיטה) בראש, מקש ההתראה בפינה, והשעה עצמה
/// ממורכזת ובולטת מתחת. התראה פעילה: הפעמון מלא בצבע הראשי, ושורה קטנה
/// מתחת לשעה אומרת כמה זמן לפני. בכרטיס כפול שני חצאים, לכל אחד שעה
/// ופעמון משלו, וביניהם קו דק.
class ZmanCard extends StatelessWidget {
  final CalendarTimeEntry timeData;
  final Map<String, ZmanAlertPreference?> zmanAlerts;
  final bool twelveHourClock;
  final ZmanRowLayout layout;

  const ZmanCard({
    super.key,
    required this.timeData,
    required this.zmanAlerts,
    required this.twelveHourClock,
    required this.layout,
  });

  /// גודל מקש הפעמון (AppIconButtonSize.small), לשמירת גובה גם בלעדיו.
  static const double _bellExtent = 32;

  /// גובה שורת הכותרת המשנית — נמוך מהפעמון, כדי שהכותרת תהיה צמודה לשעה.
  static const double _labelRowHeight = 20;

  /// גובה שורת השעה (titleMedium: 16 × גובה שורה 1.5).
  static const double _timeLineHeight = 24;

  /// רוחב מינימלי לחלק בכרטיס מאוחד: כותרת קצרה, פעמון ושעה בלי דחיסה.
  static const double _segmentMinWidth = 120;

  String _display(String text) => zmanim_helpers.zmanTimeForDisplay(
    text,
    twelveHourClock: twelveHourClock,
  );

  /// החצאים של כרטיס כפול. כשרק אחד מבני-הזוג קיים היום, alertOptions
  /// מכיל אפשרות אחת — והיא שייכת לחצי הקיים.
  List<_ZmanSegment> _segments() => _segmentsOf(timeData);

  static List<_ZmanSegment> _segmentsOf(CalendarTimeEntry timeData) {
    if (timeData.members.isNotEmpty) {
      return [for (final member in timeData.members) ..._segmentsOf(member)];
    }
    if (!timeData.isComposite) {
      return [
        _ZmanSegment(
          label: timeData.subtitle,
          time: timeData.time,
          alertOption: timeData.canAlert && timeData.alertOptions.length == 1
              ? timeData.alertOptions.single
              : null,
        ),
      ];
    }
    final labels = <String>[
      if (timeData.trailingLabel != null) timeData.trailingLabel!,
      if (timeData.leadingLabel != null) timeData.leadingLabel!,
    ];
    final options = timeData.canAlert
        ? timeData.alertOptions
        : const <CalendarTimeAlertOption>[];
    // `pairedCalendarTimeEntry` בונה את alertOptions באותו סדר ובאותה נוכחות כמו
    // התוויות, ולכן אפשרות i שייכת לחצי i — גם כשמוצג רק חצי אחד, והפעמון
    // שלו יושב תמיד בשורת הכותרת המשנית ולא ליד שם הזמן.
    return [
      for (var i = 0; i < labels.length; i++)
        _ZmanSegment.parse(
          labels[i],
          i < options.length ? options[i] : null,
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final special = timeData.isHolidaySpecial;
    final colors = _ZmanCardColors(
      background: special
          ? AppSurfaces.calendarSpecialDayCard(scheme)
          : AppSurfaces.card(context),
      primary: special
          ? AppSurfaces.onCalendarSpecialDayCard(scheme)
          : scheme.onSurface,
      secondary: special
          ? AppSurfaces.onCalendarSpecialDayCardVariant(scheme)
          : scheme.onSurfaceVariant,
      accent: special
          ? AppSurfaces.onCalendarSpecialDayCard(scheme)
          : scheme.primary,
    );

    final Widget body;
    if (timeData.isComposite) {
      final segments = _segments();
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // בכרטיס כפול הפעמונים תמיד בחצאים, לא ליד שם הזמן
          _header(context, colors),
          const SizedBox(height: AppTokens.spaceXS),
          // מספר החלקים בשורה לפי רוחב הכרטיס (1–3), כדי שחלק לא יימרח:
          // כל חלק לפחות _segmentMinWidth. מקום שנשאר ריק בשורה האחרונה
          // נשמר, כדי שהעמודות יישארו מיושרות — גם בין כרטיסים.
          LayoutBuilder(
            builder: (context, constraints) {
              const dividerSlot = AppTokens.spaceSM * 2 + AppTokens.borderThin;
              final columns =
                  ((constraints.maxWidth + dividerSlot) /
                          (_segmentMinWidth + dividerSlot))
                      .floor()
                      .clamp(1, 3);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var r = 0; r < segments.length; r += columns) ...[
                    // מרווח ברור בין שורות, כדי שהשעה לא תיצמד לכותרת שמתחתיה
                    if (r > 0) const SizedBox(height: AppTokens.spaceMD),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (var c = 0; c < columns; c++) ...[
                          if (c > 0)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppTokens.spaceSM,
                              ),
                              child: SizedBox(
                                width: AppTokens.borderThin,
                                height: _bellExtent + AppTokens.spaceLG,
                                child: r + c < segments.length
                                    ? ColoredBox(
                                        color: AppSurfaces.subtleDivider(
                                          scheme,
                                        ),
                                      )
                                    : null,
                              ),
                            ),
                          Expanded(
                            child: r + c < segments.length
                                ? _segment(context, segments[r + c], colors)
                                : const SizedBox.shrink(),
                          ),
                        ],
                      ],
                    ),
                  ],
                ],
              );
            },
          ),
        ],
      );
    } else {
      final option = timeData.canAlert && timeData.alertOptions.length == 1
          ? timeData.alertOptions.single
          : null;
      // כרטיס בודד בנוי כמו חצי של כרטיס כפול: שם הזמן למעלה, ומתחתיו
      // שורת הפירוט עם הפעמון, ואז השעה — כך הפעמון באותו מקום בשניהם.
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(context, colors),
          const SizedBox(height: AppTokens.spaceXS),
          _segment(
            context,
            _ZmanSegment(
              label: timeData.subtitle,
              time: timeData.time,
              alertOption: option,
            ),
            colors,
          ),
        ],
      );
    }

    return Material(
      color: colors.background,
      surfaceTintColor: Colors.transparent,
      shape: AppCard.shape(scheme),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: AppTokens.cardPadding, child: body),
    );
  }

  /// שם הזמן בראש הכרטיס. הפעמונים תמיד בשורת הפירוט שמתחתיו.
  ///
  /// תמיד בשורה אחת: שם ארוך מתכווץ במקום להישבר לשתי שורות, כדי שכל
  /// הכרטיסים יהיו באותו גובה ובאותו מבנה (אחרת הכרטיס השכן נשאר עם
  /// רווח ריק בתחתית).
  Widget _header(BuildContext context, _ZmanCardColors colors) {
    // כרטיס עם זמן אחד בלבד — כותרת קטנה יותר; כרטיס עם כמה זמנים — גדולה
    final textTheme = Theme.of(context).textTheme;
    final multiple = timeData.isComposite && _segments().length > 1;
    final style = (multiple ? textTheme.titleMedium : textTheme.bodyMedium)
        ?.copyWith(
          fontWeight: FontWeight.w600,
          color: colors.primary,
        );
    return Align(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(timeData.name, maxLines: 1, style: style),
      ),
    );
  }

  Widget _segment(
    BuildContext context,
    _ZmanSegment segment,
    _ZmanCardColors colors,
  ) {
    final option = segment.alertOption;
    if (segment.label.isEmpty) {
      // בלי כותרת משנית: הפעמון עובר לשורת השעה, ולא נשארת שורה ריקה
      // שכל תוכנה הוא פעמון. השעה נשארת ממורכזת — מקום הפעמון שמור משני הצדדים.
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // שומר גובה מול כרטיס שכן בשורה שיש לו כותרת משנית
          if (layout.reserveLabelRow)
            SizedBox(height: _reservedLabelHeight(context)),
          SizedBox(
            height: _bellExtent,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: _bellExtent),
                  child: _timeText(context, segment.time, colors),
                ),
                if (option != null)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    // במרכוז מתמטי העינבל של הפעמון מגיע רק לאמצע הספרות
                    // (נבדק בעין במסך); מורידים כדי שתחתיתו תהיה בקו הספרות.
                    child: Transform.translate(
                      offset: const Offset(0, AppTokens.space2XS),
                      child: _bell(context, option, colors),
                    ),
                  ),
              ],
            ),
          ),
          if (layout.reserveAlertLine)
            _alertLine(
              context,
              option == null ? null : zmanAlerts[option.id],
              colors,
            ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // הכותרת המשנית ממורכזת לרוחב החלק, והפעמון בצד — עם מקום שמור
        // לפעמון משני הצדדים, כדי שהוא לא יזיז את הכותרת מהאמצע. השורה
        // נמוכה מהפעמון (_labelRowHeight), כדי שהכותרת תהיה קרובה לשעה;
        // הפעמון שומר על גודלו ובולט מעט מעל השורה ומתחתיה.
        SizedBox(
          height: _labelRowHeight,
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: _bellExtent),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    segment.label,
                    maxLines: 1,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: colors.secondary,
                    ),
                  ),
                ),
              ),
              if (option != null)
                // הפעמון בתחילת השורה — בצד ימין בעברית
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  // OverflowBox ממלא את כל הרוחב וממרכז כברירת מחדל — לכן
                  // היישור שלו חייב להיות לתחילת השורה, אחרת הפעמון על הכותרת
                  child: OverflowBox(
                    alignment: AlignmentDirectional.centerStart,
                    maxHeight: _bellExtent,
                    // במרכוז מתמטי הפעמון נראה גבוה מהכותרת המשנית (נבדק
                    // בעין במסך). מורידים אותו מעט כדי שייראה באותו קו.
                    child: Transform.translate(
                      offset: const Offset(0, AppTokens.space2XS),
                      child: _bell(context, option, colors),
                    ),
                  ),
                ),
            ],
          ),
        ),
        _timeText(context, segment.time, colors),
        if (layout.reserveAlertLine)
          _alertLine(
            context,
            option == null ? null : zmanAlerts[option.id],
            colors,
          ),
      ],
    );
  }

  double _reservedLabelHeight(BuildContext context) {
    final fontSize = MediaQuery.textScalerOf(context).scale(AppTokens.fontLG);
    final timeLineHeight = (_timeLineHeight * fontSize / AppTokens.fontLG)
        .roundToDouble();
    return (_labelRowHeight + timeLineHeight - _bellExtent).clamp(
      0.0,
      double.infinity,
    );
  }

  Widget _timeText(BuildContext context, String time, _ZmanCardColors colors) {
    final display = _display(time);
    // סימן השניות שבסוף השעה (05:13. / 05:13:) מזיז את הספרות מציר הכותרת
    // המשנית בחצי רוחבו. עותק שקוף שלו בצד השני (אחרי ה-isolate, ולכן
    // משמאל) מאזן אותו, והספרות יושבות במרכז. רק כשכל הטקסט הוא שעה: בתווית
    // לילה עברית (קידוש לבנה) העותק היה מזיז את כל התווית מהמרכז.
    final marker = RegExp(
      r'^\u2066\d{1,2}:\d{2}([.:])\u2069$',
    ).firstMatch(display)?[1];
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Text.rich(
        TextSpan(
          text: display,
          children: [
            if (marker != null)
              TextSpan(
                text: '\u2066$marker\u2069',
                style: const TextStyle(color: Colors.transparent),
              ),
          ],
        ),
        semanticsLabel: display,
        maxLines: 1,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w700,
          color: colors.primary,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }

  /// "התראה 5 דק' לפני" — שקופה כשאין התראה, כדי לשמור גובה מול השכן.
  Widget _alertLine(
    BuildContext context,
    ZmanAlertPreference? alert,
    _ZmanCardColors colors,
  ) {
    return Opacity(
      opacity: alert == null ? 0 : 1,
      child: Text(
        alert == null
            ? ' '
            : 'התראה ${_formatAlertMinutes(alert.minutesBefore)} לפני',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: colors.accent,
        ),
      ),
    );
  }

  Widget _bell(
    BuildContext context,
    CalendarTimeAlertOption option,
    _ZmanCardColors colors,
  ) {
    final alert = zmanAlerts[option.id];
    return AppIconButton(
      size: AppIconButtonSize.small,
      isSelected: alert != null,
      tooltip: alert != null
          ? 'התראה פעילה ל${_formatAlertMinutes(alert.minutesBefore)} לפני הזמן'
          : 'הפעל התראה לזמן זה',
      icon: Icon(
        alert != null
            ? FluentIcons.alert_24_filled
            : FluentIcons.alert_24_regular,
        color: alert != null ? colors.accent : colors.secondary,
      ),
      onPressed: () => _openAlertDialogForOption(context, option),
    );
  }

  Future<void> _openAlertDialogForOption(
    BuildContext context,
    CalendarTimeAlertOption option,
  ) async {
    if (option.time == '--:--') {
      UiSnack.showError(ToolsMessages.zmanAlertUnavailableTime);
      return;
    }
    final cubit = context.read<CalendarCubit>();
    final existingAlert = cubit.state.zmanAlerts[option.id];
    final result = await showZmanAlertDialog(
      context,
      zmanName: option.name,
      timeLabel: _display(option.time),
      initialMinutesBefore: existingAlert?.minutesBefore ?? 5,
      isEnabled: existingAlert != null,
    );
    if (result == null) return;
    if (result.cancelAlert) {
      runZmanAlertOp(cubit.cancelZmanAlertPreference(timeId: option.id));
      return;
    }
    runZmanAlertOp(
      cubit.setZmanAlertPreference(
        timeId: option.id,
        displayName: option.name,
        minutesBefore: result.minutesBefore,
      ),
    );
  }
}
