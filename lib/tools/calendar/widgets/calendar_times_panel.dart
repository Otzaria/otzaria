import 'dart:async';

import 'package:flutter/material.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:kosher_dart/kosher_dart.dart';
import 'package:otzaria/core/messages/tools_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/tools/calendar/models/calendar_location.dart';
import 'package:otzaria/tools/calendar/models/zman_definition.dart';
import 'package:otzaria/tools/calendar/helpers/daf_yomi_navigation.dart';
import 'package:otzaria/tools/calendar/helpers/parasha_navigation.dart';
import 'package:otzaria/tools/calendar/helpers/molad_helpers.dart';
import 'package:otzaria/tools/calendar/helpers/zmanim_helpers.dart'
    as zmanim_helpers;
import 'package:otzaria/tools/calendar/dialogs/calendar_zman_alert_dialog.dart';
import 'package:otzaria/tools/calendar/dialogs/zmanim_settings_dialog.dart';
import 'package:otzaria/widgets/feedback/edge_scrollbar_behavior.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:timezone/timezone.dart' as tz;

import 'package:otzaria/tools/calendar/widgets/calendar_time_entry.dart';
import 'package:otzaria/tools/calendar/widgets/zman_card.dart';

export 'package:otzaria/tools/calendar/widgets/calendar_time_entry.dart';

/// פאנל זמני היום.
class CalendarTimesPanel extends StatefulWidget {
  final CalendarState state;
  final Future<void> Function(BuildContext context)
  onOpenCalendarCalculationPage;

  const CalendarTimesPanel({
    super.key,
    required this.state,
    required this.onOpenCalendarCalculationPage,
  });

  @override
  State<CalendarTimesPanel> createState() => _CalendarTimesPanelState();
}

class _CalendarTimesPanelState extends State<CalendarTimesPanel> {
  late final List<String> _cityNames;
  static const double _infoButtonWidth = 40;

  /// בונה את רשימת כרטיסי הזמנים להצגה — לפי רישום הזמנים המרכזי,
  /// מסונן לזמנים שהמשתמש הפעיל ושרלוונטיים ליום הנבחר.
  List<CalendarTimeEntry> _buildCalendarTimeEntries(CalendarState state) {
    final dailyTimes = state.dailyTimes;
    final jewishCalendar = JewishCalendar.fromDateTime(
      state.selectedGregorianDate,
    );
    jewishCalendar.inIsrael = state.inIsrael;

    // אוספים את ההגדרות המופעלות והרלוונטיות, בסדר הרישום.
    final visible = <ZmanDefinition>[];
    for (final def in zmanim_helpers.kZmanimRegistry) {
      if (!state.enabledZmanim.contains(def.id)) continue;
      if (def.isRelevant != null && !def.isRelevant!(jewishCalendar)) continue;
      visible.add(def);
    }

    // מזווגים בלוח שתי הגדרות מופעלות עם אותו pairId לכרטיס composite אחד.
    final entries = <CalendarTimeEntry>[];
    final consumed = <int>{};
    for (var i = 0; i < visible.length; i++) {
      if (consumed.contains(i)) continue;
      final def = visible[i];
      if (def.pairId != null) {
        final j = visible.indexWhere((d) => d.pairId == def.pairId, i + 1);
        if (j != -1) {
          consumed.add(j);
          final paired = pairedCalendarTimeEntry(def, visible[j], dailyTimes);
          if (paired != null) entries.add(paired);
          continue;
        }
      }
      final entry = entryFromZmanDefinition(def, dailyTimes);
      if (entry != null) entries.add(entry);
    }

    // סדר ההופעה הנוכחי (סדר הרישום) — שובר-שוויון יציב לזמנים שאינם
    // שעת-שעון (קידוש לבנה), שמחרוזת התצוגה שלהם אינה ברת-מיון כרונולוגי.
    final order = {for (final (i, e) in entries.indexed) e.id: i};
    entries.sort((a, b) {
      final byTime = zmanim_helpers.compareZmanDisplayTimes(
        a.time,
        b.time,
        aAfterDayTimes: a.displayAfterDayTimes,
        bAfterDayTimes: b.displayAfterDayTimes,
      );
      if (byTime != 0) return byTime;
      return (order[a.id] ?? 0).compareTo(order[b.id] ?? 0);
    });
    return _groupByName(entries);
  }

  /// מאחד כרטיסים עם אותה כותרת (למשל כל שיטות "עלות השחר") לכרטיס אחד,
  /// גם כשאינם זוג מוגדר ברישום. הכרטיס עומד במקום של הזמן המוקדם בקבוצה,
  /// כך שהסדר הכרונולוגי בין הכרטיסים נשמר.
  static List<CalendarTimeEntry> _groupByName(
    List<CalendarTimeEntry> entries,
  ) {
    final groups = <String, List<CalendarTimeEntry>>{};
    for (final entry in entries) {
      (groups[entry.name] ??= []).add(entry);
    }
    return [
      for (final group in groups.values)
        if (group.length == 1) group.single else _mergedEntry(group),
    ];
  }

  /// כרטיס אחד לכל הזמנים בקבוצה: הכותרת פעם אחת, וכל זמן הוא חלק בכרטיס.
  /// הכפולים (זוגות מהרישום) קודמים, כמו קודם, ואחריהם הבודדים לפי הזמן.
  static CalendarTimeEntry _mergedEntry(List<CalendarTimeEntry> group) {
    final members = [
      ...group.where((e) => e.isComposite),
      ...group.where((e) => !e.isComposite),
    ];
    return CalendarTimeEntry(
      id: 'group:${group.first.id}',
      name: group.first.name,
      time: group.first.time,
      isHolidaySpecial: group.any((e) => e.isHolidaySpecial),
      displayAfterDayTimes: group.first.displayAfterDayTimes,
      isComposite: true,
      alertOptions: [for (final e in members) ...e.alertOptions],
      canAlert: group.any((e) => e.canAlert),
      members: members,
    );
  }

  String? _buildOmerInfo(DateTime date) {
    final jewishCalendar = JewishCalendar.fromDateTime(date);
    final omerDay = jewishCalendar.getDayOfOmer();
    if (omerDay == -1) {
      return null;
    }
    return _buildOmerCountingText(omerDay);
  }

  String _resolveOmerAlertTimeLabel() {
    final selectedDate = widget.state.selectedGregorianDate;
    final todayDate = widget.state.todayGregorianDate;
    final cityData = getCityData(widget.state.selectedCity);
    if (cityData == null ||
        selectedDate.year != todayDate.year ||
        selectedDate.month != todayDate.month ||
        selectedDate.day != todayDate.day) {
      return widget.state.dailyTimes['omerCounting'] ?? '--:--';
    }

    final timeZoneId = cityData['timezone'] as String? ?? 'Asia/Jerusalem';
    final tzLocation = tz.getLocation(timeZoneId);
    final nowInCity = tz.TZDateTime.now(tzLocation);
    final currentCivilDate = DateTime(
      nowInCity.year,
      nowInCity.month,
      nowInCity.day,
    );
    final tonightTimes = zmanim_helpers.calculateDailyTimes(
      currentCivilDate,
      widget.state.selectedCity,
    );
    return tonightTimes['omerCounting'] ??
        widget.state.dailyTimes['omerCounting'] ??
        '--:--';
  }

  List<CalendarTimeEntry> _arrangeEntriesForGrid(
    List<CalendarTimeEntry> entries,
    int columnCount,
  ) {
    if (columnCount != 2) {
      return entries;
    }

    final arranged = <CalendarTimeEntry>[];
    final remaining = List<CalendarTimeEntry>.from(entries);
    int occupiedSlotsInRow = 0;

    while (remaining.isNotEmpty) {
      final current = remaining.removeAt(0);
      final currentWidth = current.isComposite ? 2 : 1;

      if (occupiedSlotsInRow == 1 && currentWidth == 2) {
        final replacementIndex = remaining.indexWhere(
          (entry) => entry.isComposite == false,
        );
        if (replacementIndex != -1) {
          final replacement = remaining.removeAt(replacementIndex);
          arranged.add(replacement);
          occupiedSlotsInRow = 0;
          remaining.insert(0, current);
          continue;
        }
      }

      arranged.add(current);
      occupiedSlotsInRow += currentWidth;
      if (occupiedSlotsInRow >= columnCount) {
        occupiedSlotsInRow = 0;
      }
    }

    return arranged;
  }

  String _buildOmerCountingText(int day) {
    final totalDaysText = _buildOmerDayCountText(day);
    final weeks = day ~/ 7;
    final extraDays = day % 7;

    if (weeks == 0) {
      return 'היום $totalDaysText בעומר';
    }

    final weeksText = _buildOmerWeekCountText(weeks);
    if (extraDays == 0) {
      return 'היום $totalDaysText שהם $weeksText בעומר';
    }

    final extraDaysText = _buildOmerDayCountText(extraDays);
    return 'היום $totalDaysText שהם $weeksText ו$extraDaysText בעומר';
  }

  String _buildOmerDayCountText(int day) {
    const ones = [
      '',
      'יום אחד',
      'שני ימים',
      'שלשה ימים',
      'ארבעה ימים',
      'חמשה ימים',
      'ששה ימים',
      'שבעה ימים',
      'שמונה ימים',
      'תשעה ימים',
      'עשרה ימים',
      'אחד עשר יום',
      'שנים עשר יום',
      'שלשה עשר יום',
      'ארבעה עשר יום',
      'חמשה עשר יום',
      'ששה עשר יום',
      'שבעה עשר יום',
      'שמונה עשר יום',
      'תשעה עשר יום',
    ];
    const tens = ['', '', 'עשרים', 'שלשים', 'ארבעים'];
    const onesSimple = [
      '',
      'אחד',
      'שנים',
      'שלשה',
      'ארבעה',
      'חמשה',
      'ששה',
      'שבעה',
      'שמונה',
      'תשעה',
    ];

    if (day <= 0 || day > 49) {
      return 'יום $day';
    }

    if (day < 20) {
      return ones[day];
    }

    final tensText = tens[day ~/ 10];
    final onesValue = day % 10;
    if (onesValue == 0) {
      return '$tensText יום';
    }

    return '${onesSimple[onesValue]} ו$tensText יום';
  }

  String _buildOmerWeekCountText(int weeks) {
    const oneToNine = [
      '',
      'אחד',
      'שני',
      'שלשה',
      'ארבעה',
      'חמשה',
      'ששה',
      'שבעה',
      'שמונה',
      'תשעה',
    ];

    if (weeks <= 0) {
      return '';
    }
    if (weeks == 1) {
      return 'שבוע אחד';
    }
    if (weeks == 2) {
      return 'שני שבועות';
    }

    return '${oneToNine[weeks]} שבועות';
  }

  @override
  void initState() {
    super.initState();
    _cityNames = getCalendarCityNames();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final omerInfo = _buildOmerInfo(widget.state.selectedGregorianDate);
    // פס הגלילה בימין, כמו בשאר האפליקציה — גם כשהחלונית משמאל לתוכן.
    // החלונית הרחבה מרופדת 16px, ולכן הפס לא נופל על ידית הגרירה.
    Widget scrollingPart({Widget? footer}) => ScrollConfiguration(
      behavior: const EdgeScrollbarBehavior.right(),
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(top: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              // בחירת העיר נמתחת לכל רוחב השורה, עד מקש הזמנים הנוספים
              child: Row(
                children: [
                  BarButton.icon(
                    tooltip: 'זמנים נוספים',
                    icon: OtzariaIcons.clock_add_24_regular,
                    // 24 ולא 20 כשאר הסרגל: השעון ב-clock_add אינו ממלא את
                    // הקנבס — הפלוס תופס את הפינה — ולכן הוא נקרא קטן
                    // משמעותית מאייקון פלואנט באותו גודל נומינלי.
                    iconSize: AppTokens.iconLG,
                    compact: true,
                    onPressed: () => showZmanimSettingsDialog(context),
                  ),
                  const SizedBox(width: AppTokens.spaceSM),
                  Expanded(
                    child: _CityDropdown(
                      cityName: widget.state.selectedCity,
                      cityNames: _cityNames,
                    ),
                  ),
                ],
              ),
            ),
            if (omerInfo != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: SizedBox(
                  width: double.infinity,
                  child: _buildOmerButton(context, omerInfo),
                ),
              ),
            Builder(
              builder: (context) {
                final moladInfo = calculateMoladForDate(
                  widget.state.selectedGregorianDate,
                  widget.state.selectedCity,
                );
                if (moladInfo == null) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _MoladCard(info: moladInfo),
                );
              },
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                children: [
                  Row(
                    children: [
                      const SizedBox(width: _infoButtonWidth),
                      Expanded(
                        child: Center(
                          child: Text(
                            'אין לסמוך על הזמנים כלל!',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ),
                      ),
                      SizedBox(
                        width: _infoButtonWidth,
                        child: Center(
                          child: IconButton(
                            tooltip: 'מידע על חישוב הזמנים',
                            onPressed: () =>
                                widget.onOpenCalendarCalculationPage(context),
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints.tightFor(
                              width: _infoButtonWidth,
                              height: _infoButtonWidth,
                            ),
                            icon: Icon(
                              FluentIcons.info_24_regular,
                              size: AppTokens.iconSM,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            _buildTimesGrid(context),
            ?footer,
          ],
        ),
      ),
    );
    final footer = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        _buildDafYomiButtons(context),
        if (_buildParashaButton(context) case final parasha?) ...[
          const SizedBox(height: AppTokens.spaceSM),
          parasha,
        ],
        const SizedBox(height: 8),
      ],
    );
    // הדף היומי ופרשת השבוע קבועים בתחתית החלונית, ורק מה שמעליהם נגלל
    // (PR #8312). בתוך גלילה אחרת (גובה לא מוגבל), או כשהחלונית נמוכה מכדי
    // להשאיר מקום לזמנים מעל הכפתורים (כ-1.5 מגובהם), הם אחרונים בגלילה.
    return LayoutBuilder(
      builder: (context, constraints) =>
          constraints.hasBoundedHeight &&
              constraints.maxHeight >=
                  MediaQuery.textScalerOf(context).scale(180)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: scrollingPart()),
                footer,
              ],
            )
          : scrollingPart(footer: footer),
    );
  }

  Widget _buildTimesGrid(BuildContext context) {
    final filteredTimesList = _buildCalendarTimeEntries(widget.state);
    return LayoutBuilder(
      builder: (context, constraints) {
        const singleColumnBelow = 290.0;
        final isSingleColumn = constraints.maxWidth < singleColumnBelow;
        final columnCount = isSingleColumn ? 1 : 2;
        const spacing = AppTokens.spaceSM;
        final arrangedTimesList = _arrangeEntriesForGrid(
          filteredTimesList,
          columnCount,
        );
        // שורות במקום Wrap: שני כרטיסים באותה שורה מקבלים את אותו מבנה
        // (שורת פירוט / שורת התראה שמורה גם אם רק לאחד מהם יש), וכך הם
        // באותו גובה בלי מדידה מוקדמת (IntrinsicHeight).
        final rows = <List<CalendarTimeEntry>>[];
        for (final entry in arrangedTimesList) {
          final last = rows.isEmpty ? null : rows.last;
          final canJoin =
              columnCount == 2 &&
              !entry.isComposite &&
              last != null &&
              last.length == 1 &&
              !last.single.isComposite;
          if (canJoin) {
            last.add(entry);
          } else {
            rows.add([entry]);
          }
        }

        Widget card(CalendarTimeEntry entry, ZmanRowLayout layout) => ZmanCard(
          timeData: entry,
          zmanAlerts: widget.state.zmanAlerts,
          twelveHourClock: widget.state.twelveHourClock,
          layout: layout,
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < rows.length; i++) ...[
              if (i > 0) const SizedBox(height: spacing),
              Builder(
                builder: (context) {
                  final row = rows[i];
                  final layout = ZmanRowLayout.of(
                    row,
                    widget.state.zmanAlerts,
                  );
                  if (row.length == 1 &&
                      (row.single.isComposite || columnCount == 1)) {
                    return card(row.single, layout);
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: card(row.first, layout)),
                      const SizedBox(width: spacing),
                      Expanded(
                        child: row.length == 2
                            ? card(row.last, layout)
                            : const SizedBox.shrink(),
                      ),
                    ],
                  );
                },
              ),
            ],
          ],
        );
      },
    );
  }

  String _buildDafYomiButtonText(String tractate, String dafLabel) {
    final cleanLabel = dafLabel.trim().replaceAll('.', '');
    if (tractate == 'לא זמין' || cleanLabel.isEmpty) {
      return 'דף היומי בבלי';
    }
    return 'דף היומי: $tractate $cleanLabel';
  }

  String _buildDafNavigationTarget(String dafLabel) {
    final cleanLabel = dafLabel.trim().replaceAll('.', '');
    if (cleanLabel.isEmpty) {
      return '';
    }
    return ' $cleanLabel.';
  }

  Widget _buildDafYomiButtons(BuildContext context) {
    final jewishCalendar = JewishCalendar.fromDateTime(
      widget.state.selectedGregorianDate,
    );
    String bavliTractate;
    int bavliDaf;
    try {
      final daf = YomiCalculator.getDafYomiBavli(jewishCalendar);
      bavliTractate = daf.getMasechta();
      bavliDaf = daf.getDaf();
    } catch (_) {
      bavliTractate = 'לא זמין';
      bavliDaf = 0;
    }
    final dafLabel = bavliDaf > 0
        ? HebrewDateFormatter()
              .formatHebrewNumber(bavliDaf)
              .replaceAll('״', '')
              .replaceAll('׳', '')
        : '';

    return ActionButton.recommended(
      text: _buildDafYomiButtonText(bavliTractate, dafLabel),
      icon: OtzariaIcons.book_24_regular,
      onPressed: bavliTractate == 'לא זמין'
          ? () => UiSnack.showError(ToolsMessages.dafYomiUnavailableForDate)
          : () => openDafYomiBook(
              context,
              bavliTractate,
              _buildDafNavigationTarget(dafLabel),
            ),
    );
  }

  /// פרשת השבוע, כמו הדף היומי: נפתחת בחומש (#8227).
  Widget? _buildParashaButton(BuildContext context) {
    final parasha = weeklyParasha(
      widget.state.selectedGregorianDate,
      inIsrael: widget.state.inIsrael,
    );
    if (parasha == null) return null;
    return ActionButton.recommended(
      text: 'פרשת השבוע: ${parasha.label}',
      icon: OtzariaIcons.book_24_regular,
      onPressed: () => openWeeklyParasha(context, parasha.first),
    );
  }

  Widget _buildOmerButton(BuildContext context, String text) {
    final existingAlert = widget.state.zmanAlerts['omerCounting'];
    final cubit = context.read<CalendarCubit>();
    final cs = Theme.of(context).colorScheme;

    final iconWidget = existingAlert != null
        ? Icon(FluentIcons.alert_24_filled)
        : Icon(
            OtzariaIcons.mount_sinai_24_regular,
            size: AppTokens.iconMD,
            color: cs.onPrimary,
          );

    return ActionButton.recommended(
      text: text,
      iconWidget: iconWidget,
      textAlign: TextAlign.center,
      onPressed: () async {
        final timeLabel = _resolveOmerAlertTimeLabel();
        if (timeLabel == '--:--') {
          UiSnack.showError(ToolsMessages.omerAlertUnavailableToday);
          return;
        }
        final result = await showZmanAlertDialog(
          context,
          zmanName: 'ספירת העומר',
          timeLabel: zmanim_helpers.zmanTimeForDisplay(
            timeLabel,
            twelveHourClock: widget.state.twelveHourClock,
          ),
          initialMinutesBefore: existingAlert?.minutesBefore ?? 60,
          isEnabled: existingAlert != null,
        );
        if (result == null) return;
        if (result.cancelAlert) {
          runZmanAlertOp(
            cubit.cancelZmanAlertPreference(timeId: 'omerCounting'),
          );
          return;
        }
        runZmanAlertOp(
          cubit.setZmanAlertPreference(
            timeId: 'omerCounting',
            displayName: 'ספירת העומר',
            minutesBefore: result.minutesBefore,
          ),
        );
      },
    );
  }
}

class _CityDropdown extends StatelessWidget {
  final String cityName;
  final List<String> cityNames;

  const _CityDropdown({
    required this.cityName,
    required this.cityNames,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: AppDropdownField<String>(
        value: cityName,
        enableSearch: true,
        semanticLabel: 'עיר',
        entries: cityNames
            .map((city) => AppMenuEntry<String>(value: city, label: city))
            .toList(),
        onSelected: (value) {
          if (value == null || value == cityName) return;
          context.read<CalendarCubit>().changeCity(value);
        },
      ),
    );
  }
}

String _moladReasonLabel(MoladDisplayReason reason) {
  switch (reason) {
    case MoladDisplayReason.shabbosMevorchim:
      return 'שבת מברכים';
    case MoladDisplayReason.roshChodesh:
      return 'ראש חודש';
    case MoladDisplayReason.moladDay:
      return 'יום המולד';
  }
}

class _MoladCard extends StatelessWidget {
  final MoladInfo info;
  const _MoladCard({required this.info});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return AppCard(
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // כותרת ממורכזת כמו ב-ZmanCard
          SizedBox(
            width: double.infinity,
            child: Text(
              'מולד ${info.monthName} — ${_moladReasonLabel(info.reason)}',
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: scheme.onSurface,
              ),
            ),
          ),
          const SizedBox(height: 10),
          // קטע 1: המולד הממוצע (הנוסח שמכריזים).
          Text(
            'מולד כפי שנהוג להכריז',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            info.announcementText,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurface,
              fontWeight: FontWeight.w600,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 10),
          // קטע 2: המולד הנראה (אסטרונומי, זמן מקומי בעיר).
          Text(
            'מולד הנראה — ${info.cityName}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '${info.visibleDayName} ${info.visibleHebrewDate} '
            'בשעה ${info.visibleTimeFormatted}',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurface,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
