import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter/rendering.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_date_helpers.dart';
import 'package:otzaria/widgets/layout/meta_chip.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';

/// פאנל האירועים של לוח השנה.
class CalendarEventsPanel extends StatefulWidget {
  final CalendarState state;
  final void Function({CustomEvent? existingEvent, DateTime? specificDate})
  onCreateEvent;

  /// במצב מנותק סנכרון Google קפוא, כמו בהגדרות לוח השנה.
  final bool isOfflineMode;

  const CalendarEventsPanel({
    super.key,
    required this.state,
    required this.onCreateEvent,
    this.isOfflineMode = false,
  });

  @override
  State<CalendarEventsPanel> createState() => _CalendarEventsPanelState();
}

class _CalendarEventsPanelState extends State<CalendarEventsPanel> {
  final TextEditingController _searchController = TextEditingController();

  /// האירועים להצגה, כל אחד עם התאריך שמוצג בשורה שלו.
  List<({CustomEvent event, DateTime date})> _resolveVisibleCalendarEvents(
    CalendarState state,
    CalendarCubit cubit,
  ) {
    if (state.eventSearchQuery.isEmpty &&
        state.eventsView == CalendarEventsView.upcoming) {
      return cubit.upcomingEvents();
    }
    final List<CustomEvent> events;
    if (state.eventSearchQuery.isNotEmpty) {
      events = cubit.getFilteredEvents(state.eventSearchQuery);
    } else if (state.eventsView == CalendarEventsView.all) {
      events = List<CustomEvent>.from(state.events)
        ..sort(compareCalendarEventsChronologically);
    } else {
      events = cubit.eventsForDate(state.selectedGregorianDate);
    }
    return [for (final e in events) (event: e, date: e.baseGregorianDate)];
  }

  String _resolveEmptyEventsMessage(CalendarState state) {
    if (state.eventSearchQuery.isNotEmpty) {
      return 'לא נמצאו אירועים מתאימים';
    }
    return switch (state.eventsView) {
      CalendarEventsView.day => 'אין אירועים ביום זה',
      CalendarEventsView.upcoming => 'אין אירועים קרובים',
      CalendarEventsView.all => 'אין אירועים במערכת',
    };
  }

  @override
  void initState() {
    super.initState();
    _searchController.text = widget.state.eventSearchQuery;
  }

  @override
  void didUpdateWidget(covariant CalendarEventsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_searchController.text != widget.state.eventSearchQuery) {
      _searchController.text = widget.state.eventSearchQuery;
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      // החלונית מרופדת ב-start (ימין, התוכן תמיד RTL) רק 4px בשביל פס הגלילה
      // של חלונית הזמנים; כאן משלימים את המרווח בצד הזה.
      padding: const EdgeInsetsDirectional.only(
        top: AppTokens.spaceSM,
        bottom: AppTokens.spaceSM,
        start: AppTokens.spaceSMD,
        end: AppTokens.spaceSMD,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: OtzariaSearchField(
                  controller: _searchController,
                  hintText: 'חפש אירועים...',
                  onChanged: (query) =>
                      context.read<CalendarCubit>().setEventSearchQuery(query),
                  onClear: () =>
                      context.read<CalendarCubit>().setEventSearchQuery(''),
                ),
              ),
              const SizedBox(width: 8),
              BarButton.icon(
                tooltip: widget.state.searchInDescriptions
                    ? 'חפש רק בכותרת'
                    : 'חפש גם בתיאור',
                icon: widget.state.searchInDescriptions
                    ? OtzariaIcons.search_in_text_24_regular
                    : OtzariaIcons.search_in_document_24_regular,
                onPressed: () =>
                    context.read<CalendarCubit>().toggleSearchInDescriptions(
                      !widget.state.searchInDescriptions,
                    ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // שורה אחת כשהכול נכנס; אחרת הבורר יורד לשורה משלו, ממורכז.
          _CreateAndSelectorBar(
            textDirection: Directionality.of(context),
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ActionButton.recommended(
                    text: 'צור אירוע',
                    icon: FluentIcons.add_24_regular,
                    onPressed: () => widget.onCreateEvent(),
                  ),
                  if (widget.state.googleCalendarEnabled &&
                      !widget.isOfflineMode)
                    BarButton.icon(
                      tooltip: widget.state.googleCalendarConnected
                          ? 'סנכרן Google'
                          : 'חבר ל-Google',
                      icon: FluentIcons.arrow_sync_24_regular,
                      selected: widget.state.googleCalendarSyncInProgress,
                      onPressed: widget.state.googleCalendarSyncInProgress
                          ? () {}
                          : () {
                              final cubit = context.read<CalendarCubit>();
                              if (widget.state.googleCalendarConnected) {
                                cubit.syncGoogleCalendar(interactive: true);
                              } else {
                                cubit.connectGoogleCalendar();
                              }
                            },
                    ),
                ],
              ),
              AppSegmentedControl<CalendarEventsView>(
                currentValue: widget.state.eventsView,
                onChanged: context.read<CalendarCubit>().setEventsView,
                options: const [
                  SegmentOption(
                    value: CalendarEventsView.day,
                    label: 'יום',
                    tooltip: 'אירועי היום הנבחר',
                    icon: FluentIcons.calendar_day_24_regular,
                  ),
                  SegmentOption(
                    value: CalendarEventsView.upcoming,
                    label: 'קרובים',
                    tooltip: 'אירועים מהיום והלאה, לפי המועד הקרוב',
                    icon: FluentIcons.calendar_clock_24_regular,
                  ),
                  SegmentOption(
                    value: CalendarEventsView.all,
                    label: 'הכל',
                    tooltip: 'כל האירועים, כולל שעברו',
                    icon: FluentIcons.calendar_month_24_regular,
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          _buildEventsList(context),
        ],
      ),
    );
  }

  Widget _buildEventsList(BuildContext context) {
    final cubit = context.read<CalendarCubit>();
    final events = _resolveVisibleCalendarEvents(widget.state, cubit);
    // בקרובים התאריך שבשורה הוא מופע, ואליו עוברים בלחיצה.
    final showsOccurrence =
        widget.state.eventSearchQuery.isEmpty &&
        widget.state.eventsView == CalendarEventsView.upcoming;

    if (events.isEmpty) {
      return OtzariaEmptyState(
        isCompact: true,
        icon: OtzariaIcons.calendar_24_regular,
        title: _resolveEmptyEventsMessage(widget.state),
      );
    }

    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        for (final (:event, :date) in events)
          Padding(
            padding: const EdgeInsets.only(bottom: AppTokens.listItemGap),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                const iconOnlyDeleteBelow = 560.0, splitDateBelow = 360.0;
                final iconOnlyDelete = width < iconOnlyDeleteBelow;
                final splitDate = width < splitDateBelow;
                final dateLabel = formatEventDate(date);
                final eventColor = CalendarEventColors.colorForIndex(
                  event.displayColorIndex,
                  Theme.of(context).brightness,
                );

                final deleteAction = _DeleteEventAction(
                  iconOnly: iconOnlyDelete,
                  onPressed: () async {
                    final confirmed = await showConfirmationDialog(
                      context: context,
                      title: 'אישור מחיקה',
                      content:
                          'האם אתה בטוח שברצונך למחוק את האירוע "${event.title}"?',
                      confirmText: 'מחק',
                      isDangerous: true,
                    );
                    if (confirmed == true && context.mounted) {
                      await context.read<CalendarCubit>().deleteEvent(
                        event.id,
                        pluginScope: event.pluginScope,
                      );
                    }
                  },
                );

                final actionButtons = Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    BarButton.icon(
                      tooltip: 'ערוך אירוע',
                      icon: FluentIcons.edit_24_regular,
                      onPressed: () => widget.onCreateEvent(
                        existingEvent: event,
                      ),
                    ),
                    const SizedBox(width: AppTokens.spaceSM),
                    deleteAction,
                  ],
                );

                final titleRow = Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (eventColor != null)
                            Padding(
                              padding: const EdgeInsetsDirectional.only(end: 8),
                              child: Container(
                                width: 12,
                                height: 12,
                                decoration: BoxDecoration(
                                  color: eventColor,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ),
                          Flexible(
                            // ריחוף רק כשהכותרת נקטעת.
                            child: OverflowTooltipText(
                              text: event.title,
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                          if (event.googleEventId != null &&
                              event.googleEventId!.isNotEmpty)
                            Padding(
                              padding: const EdgeInsetsDirectional.only(
                                start: AppTokens.spaceXS,
                              ),
                              child: Icon(
                                FluentIcons.arrow_sync_24_regular,
                                size: AppTokens.iconXS,
                                color: scheme.primary,
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Align(
                        alignment: AlignmentDirectional.topEnd,
                        child: _eventChip(
                          icon: event.eventTime != null
                              ? FluentIcons.clock_24_filled
                              : FluentIcons.calendar_day_24_filled,
                          text: event.eventTime != null
                              ? '${event.eventTime!.hour.toString().padLeft(2, '0')}:${event.eventTime!.minute.toString().padLeft(2, '0')}'
                              : 'כל היום',
                          tone: event.eventTime != null
                              ? MetaChipTone.primary
                              : MetaChipTone.neutral,
                        ),
                      ),
                    ),
                  ],
                );

                final content = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    titleRow,
                    if (event.description.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Tooltip(
                        message: event.description,
                        child: Text(
                          truncateDescription(event.description),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                        ),
                      ),
                    ],
                    const SizedBox(height: AppTokens.spaceSM),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (event.recurring)
                          _eventChip(
                            icon: FluentIcons.arrow_repeat_all_24_regular,
                            text: getRecurrenceLabel(event.recurrenceType),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: Align(
                            alignment: AlignmentDirectional.bottomStart,
                            child: _eventChip(
                              icon: OtzariaIcons.calendar_24_regular,
                              text: splitDate
                                  ? dateLabel.replaceFirst(' • ', '\n')
                                  : dateLabel,
                              tooltip: dateLabel,
                              tone: MetaChipTone.primary,
                              maxLines: splitDate ? 2 : 1,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        actionButtons,
                      ],
                    ),
                  ],
                );

                return AppCard(
                  padding: AppTokens.cardPadding,
                  onTap: () => cubit.jumpToDate(
                    showsOccurrence
                        ? date
                        : event.nextOccurrenceFrom(
                            cubit.state.selectedGregorianDate,
                          ),
                  ),
                  child: content,
                );
              },
            ),
          ),
      ],
    );
  }
}

class _DeleteEventAction extends StatelessWidget {
  final bool iconOnly;
  final VoidCallback onPressed;

  const _DeleteEventAction({
    required this.iconOnly,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    if (iconOnly) {
      return BarButton.icon(
        tooltip: 'מחק אירוע',
        icon: FluentIcons.delete_24_regular,
        onPressed: onPressed,
      );
    }

    return ActionButton.neutral(
      text: 'מחק',
      onPressed: onPressed,
    );
  }
}

/// תגית מטא של אירוע, עם הטקסט המלא בריחוף כשהתווית נחתכת.
Widget _eventChip({
  required IconData icon,
  required String text,
  MetaChipTone tone = MetaChipTone.neutral,
  String? tooltip,
  int maxLines = 1,
}) => MetaChip(
  icon: icon,
  label: text,
  tone: tone,
  tooltip: tooltip ?? text,
  maxLines: maxLines,
);

/// "צור אירוע" (וכפתור Google) בקצה ההתחלה והבורר בקצה הסוף כשהכול נכנס
/// בשורה אחת. כשאין מקום הבורר יורד לשורה משלו וממורכז, ו"צור אירוע" נשאר
/// במקומו בקצה ההתחלה (issue #7558).
class _CreateAndSelectorBar extends MultiChildRenderObjectWidget {
  const _CreateAndSelectorBar({
    required this.textDirection,
    required super.children,
  });

  final TextDirection textDirection;

  @override
  _RenderCreateAndSelectorBar createRenderObject(BuildContext context) =>
      _RenderCreateAndSelectorBar(textDirection);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderCreateAndSelectorBar renderObject,
  ) {
    renderObject.textDirection = textDirection;
  }
}

class _RenderCreateAndSelectorBar extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, MultiChildLayoutParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, MultiChildLayoutParentData> {
  _RenderCreateAndSelectorBar(this._textDirection);

  static const double _spacing = AppTokens.spaceSM;

  TextDirection _textDirection;
  set textDirection(TextDirection value) {
    if (value == _textDirection) return;
    _textDirection = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! MultiChildLayoutParentData) {
      child.parentData = MultiChildLayoutParentData();
    }
  }

  @override
  void performLayout() {
    final create = firstChild!;
    final selector = childAfter(create)!;
    final width = constraints.maxWidth;
    create.layout(constraints.loosen(), parentUsesSize: true);
    selector.layout(constraints.loosen(), parentUsesSize: true);
    final rtl = _textDirection == TextDirection.rtl;
    double start(RenderBox child) => rtl ? width - child.size.width : 0;
    double end(RenderBox child) => rtl ? 0 : width - child.size.width;
    final createData = create.parentData! as MultiChildLayoutParentData;
    final selectorData = selector.parentData! as MultiChildLayoutParentData;
    if (create.size.width + _spacing + selector.size.width <= width) {
      final height = create.size.height > selector.size.height
          ? create.size.height
          : selector.size.height;
      createData.offset = Offset(
        start(create),
        (height - create.size.height) / 2,
      );
      selectorData.offset = Offset(
        end(selector),
        (height - selector.size.height) / 2,
      );
      size = constraints.constrain(Size(width, height));
    } else {
      createData.offset = Offset(start(create), 0);
      final top = create.size.height + _spacing;
      selectorData.offset = Offset((width - selector.size.width) / 2, top);
      size = constraints.constrain(
        Size(width, top + selector.size.height),
      );
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
