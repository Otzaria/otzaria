import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/book_common/selection/selection_source_ranges.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/divine_names/models/divine_name_forms.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/models/plugin_book_filter.dart';
import 'package:otzaria/plugins/models/plugin_context_menu_item.dart';
import 'package:otzaria/plugins/services/context_menu_registry.dart';
import 'package:otzaria/plugins/services/plugin_divine_names_filter.dart';
import 'package:otzaria/plugins/services/plugin_page_launcher.dart';
import 'package:otzaria/plugins/services/plugin_runtime_dispatcher.dart';
import 'package:otzaria/plugins/utils/plugin_filter_book_resolver.dart';
import 'package:otzaria/plugins/utils/plugin_icon_resolver.dart';
import 'package:otzaria/plugins/services/plugin_usage_tracker.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:provider/provider.dart';

/// ביצוע פעולת host דקלרטיבית של פריט תפריט הקשר (`item.action`) —
/// מסופק ע"י DeclarativePluginHost, בלי להעיר את מנוע התוסף.
typedef PluginSelectionActionDispatcher = Future<void> Function(
  String pluginId,
  Map<String, dynamic> actionTemplate,
  Map<String, dynamic> selectionPayload,
);

/// איתור מבצע פעולות הסימון מעץ ה-widgets. עץ בלי PluginSystemBloc
/// (בדיקות widget) מחזיר null — פריט עם action פשוט לא יבצע דבר.
PluginSelectionActionDispatcher? pluginSelectionActionDispatcherOf(
  BuildContext context,
) {
  try {
    return context
        .read<PluginSystemBloc>()
        .declarativeHost
        ?.dispatchSelectionAction;
  } on ProviderNotFoundException {
    return null;
  }
}

/// הטקסט המסומן כפי שיימסר בלחיצה, כשהוא ידוע רק אסינכרונית: הגבלת העתקה
/// שנקראת מהמסד, או בחירת PDF שעמודיה לא נטענו.
typedef PluginSelectedTextResolver = Future<String> Function();

/// כמו [PluginSelectedTextResolver], כשגם מקום הבחירה תלוי בטקסט שהותר: השדות
/// שמוחלפים ב-payload, ובהם `text`.
typedef PluginSelectionResolver = Future<Map<String, dynamic>> Function();

/// האם יש פריטי תוספים כלשהם — לפני חישוב payload שאין מי שיקבל.
bool get hasPluginContextMenuItems =>
    ContextMenuRegistry.instance.getAll().isNotEmpty;

/// שדות הספר והמקום שבכל payload של לחיצה בתפריט ההקשר.
Map<String, dynamic> pluginMenuPayload({
  required Map<String, dynamic> identity,
  required String bookTitle,
  required int sectionIndex,
  required String? currentRef,
  String text = '',
}) => {
  ...identity,
  'bookTitle': bookTitle,
  'currentBook': bookTitle,
  'currentBookId': bookTitle,
  'sectionIndex': sectionIndex,
  'currentIndex': sectionIndex,
  'currentRef': currentRef,
  'text': text,
  'start': null,
  'end': null,
};

/// שדות המקום של בחירה שמופתה לטקסט המקור: `sourceRange`, או `sections` עם
/// איבר לכל קטע. [identity] הן שדות הספר, לכל איבר.
Map<String, dynamic> pluginSelectionRangesPayload(
  List<SectionTextRange> ranges, {
  required Map<String, dynamic> identity,
  required String? Function(int section) refOf,
  bool pages = false,
}) {
  Map<String, dynamic> fields(SectionTextRange target) => {
    'sectionIndex': target.section,
    'currentIndex': target.section,
    if (pages) 'pageNumber': target.section,
    'sourceSelectedText': target.range.exactText,
    'sourceRange': {
      ...target.range.toJson(),
      'bookUid': ?identity['bookUid'],
    },
  };
  return switch (ranges) {
    [] => const {},
    [final only] => fields(only),
    _ => {
      'sections': [
        for (final range in ranges)
          {
            ...identity,
            'currentRef': refOf(range.section),
            ...fields(range),
          },
      ],
    },
  };
}

/// פריטי התוספים של [context] כקבוצה בסוף תפריט: קו מפריד ואחריו הפריטים,
/// או רשימה ריקה כשאין פריט מתאים.
List<AppContextMenuEntry> buildPluginContextMenuSection({
  required String context,
  required Map<String, dynamic> selection,
  required BuildContext menuContext,
  PluginFilterBook? book,
  PluginSelectionResolver? resolveSelection,
  ({String context, Map<String, dynamic> selection})? additionalSection,
  List<(String pluginId, PluginContextMenuItem item)>? records,
  PluginSelectionActionDispatcher? selectionActionDispatcher,
}) {
  final entries = buildPluginContextMenuEntries(
    viewId: View.of(menuContext).viewId,
    windowKeys: AppWindowKeys.of(menuContext),
    records: records ?? ContextMenuRegistry.instance.getAll(),
    selection: selection,
    context: context,
    book: book,
    selectionActionDispatcher:
        selectionActionDispatcher ??
        pluginSelectionActionDispatcherOf(menuContext),
    resolveSelection: resolveSelection,
    additionalSection: additionalSection,
  );
  if (entries.isEmpty) return const [];
  return [const AppContextMenuEntry.divider(), ...entries];
}

/// בונה את פריטי התוספים לתפריט אחד. למקטע נוסף יש הקשר ונתוני לחיצה משלו.
/// [book] הוא הספר שעליו לחצו, שמולו נבדקים מסנני הספר; בלעדיו הוא נקרא
/// מנתוני הלחיצה.
List<AppContextMenuEntry> buildPluginContextMenuEntries({
  required List<(String pluginId, PluginContextMenuItem item)> records,
  required Map<String, dynamic> selection,
  String context = 'reader-selection',
  PluginFilterBook? book,
  ({String context, Map<String, dynamic> selection})? additionalSection,
  PluginRuntimeDispatcher? dispatcher,
  int? viewId,
  AppWindowKeys? windowKeys,
  PluginSelectionActionDispatcher? selectionActionDispatcher,
  PluginSelectedTextResolver? resolveSelectedText,
  PluginSelectionResolver? resolveSelection,
}) {
  final runtime = dispatcher ?? PluginRuntimeDispatcher.instance;
  if (resolveSelection == null && resolveSelectedText != null) {
    resolveSelection = () async => {'text': await resolveSelectedText()};
  }
  final entries = <AppContextMenuEntry>[];
  final visiblePlugins = <String>{};

  void addSection(
    String context,
    Map<String, dynamic> selection, {
    PluginSelectionResolver? resolveSelection,
  }) {
    final selectedText = _selectedTextOf(selection);
    final place = book ?? pluginFilterBookOfPayload(selection);
    final byPlugin = <String, List<PluginContextMenuItem>>{};
    for (final (pluginId, item) in records) {
      if (item.contexts.contains(context) &&
          item.isVisibleForSelection(selectedText) &&
          item.bookFilter.allows(place)) {
        byPlugin.putIfAbsent(pluginId, () => []).add(item);
      }
    }
    if (byPlugin.isEmpty) return;
    if (entries.isNotEmpty && !entries.last.isDivider) {
      entries.add(const AppContextMenuEntry.divider());
    }
    for (final MapEntry(key: pluginId, value: items) in byPlugin.entries) {
      if (entries.isNotEmpty &&
          !entries.last.isDivider &&
          items.first.separatorBefore) {
        entries.add(const AppContextMenuEntry.divider());
      }
      for (final item in items) {
        final entry = _buildEntry(
          pluginId: pluginId,
          item: item,
          selection: selection,
          context: context,
          dispatcher: runtime,
          viewId: viewId,
          windowKeys: windowKeys,
          selectionActionDispatcher: selectionActionDispatcher,
          resolveSelection: resolveSelection,
        );
        if (entry.isDivider && entries.isNotEmpty && entries.last.isDivider) {
          continue;
        }
        entries.add(entry);
        if (!visiblePlugins.contains(pluginId) && _hasPluginMenuAction(entry)) {
          visiblePlugins.add(pluginId);
        }
      }
    }
  }

  addSection(context, selection, resolveSelection: resolveSelection);
  if (additionalSection case final section?) {
    addSection(section.context, section.selection);
  }
  if (visiblePlugins.length < 2) return entries;
  return [
    AppContextMenuEntry(
      label: 'תוספים',
      icon: FluentIcons.puzzle_piece_24_regular,
      children: entries,
    ),
  ];
}

bool _hasPluginMenuAction(AppContextMenuEntry entry) =>
    entry.onTap != null ||
    entry.colorRowActions?.any((action) => action.onTap != null) == true ||
    entry.children?.any(_hasPluginMenuAction) == true;

String _selectedTextOf(Map<String, dynamic> selection) =>
    (selection['renderedSelectedText'] ?? selection['text'] ?? '').toString();

AppContextMenuEntry _buildEntry({
  required String pluginId,
  required PluginContextMenuItem item,
  required Map<String, dynamic> selection,
  required String context,
  required PluginRuntimeDispatcher dispatcher,
  int? viewId,
  AppWindowKeys? windowKeys,
  PluginSelectionActionDispatcher? selectionActionDispatcher,
  PluginSelectionResolver? resolveSelection,
}) {
  if (item.type == 'separator') return const AppContextMenuEntry.divider();
  void withSelection(void Function(Map<String, dynamic> selection) send) {
    PluginUsageTracker.instance.recordUse(pluginId);
    final resolve = resolveSelection;
    if (resolve == null) return send(selection);
    // טקסט שלא נקרא אינו היתר: התוסף מקבל את הלחיצה בלי הטקסט.
    unawaited(
      resolve()
          .then((fields) => fields, onError: (_) => {'text': ''})
          .then((fields) => send({...selection, ...fields})),
    );
  }

  if (item.type == 'color-row') {
    return AppContextMenuEntry.colorRow([
      for (final color in item.colors)
        AppContextMenuColorAction(
          id: color.id,
          color: _parseColor(color.color),
          label: color.label,
          icon: pluginIconFromName(color.icon),
          selected: color.selected,
          onTap: () => withSelection(
            (selection) => dispatcher.dispatchEventToPlugin(
              pluginId,
              item.onColorClickEvent ?? 'contextMenu.colorClicked',
              {
                'itemId': item.id,
                'colorId': color.id,
                'color': color.color,
                'selection': PluginDivineNamesPayload.select(
                  selection,
                  raw: item.rawDivineNames,
                ),
              },
              preferBackground: true,
              viewId: viewId,
              windowKeys: windowKeys,
              instanceId: _targetInstanceId(dispatcher, pluginId, item, viewId),
            ),
          ),
        ),
    ]);
  }
  if (item.type == 'submenu') {
    return AppContextMenuEntry(
      label: item.label,
      icon: pluginIconFromName(item.icon),
      children: [
        for (final child in item.children)
          if (child.contexts.contains(context) &&
              child.isVisibleForSelection(_selectedTextOf(selection)))
            _buildEntry(
              pluginId: pluginId,
              item: child,
              selection: selection,
              context: context,
              dispatcher: dispatcher,
              viewId: viewId,
              windowKeys: windowKeys,
              selectionActionDispatcher: selectionActionDispatcher,
              resolveSelection: resolveSelection,
            ),
      ],
    );
  }
  final action = item.action;
  if (action != null) {
    return AppContextMenuEntry(
      label: item.label,
      icon: pluginIconFromName(item.icon),
      onTap: () => withSelection(
        (selection) => selectionActionDispatcher?.call(
          pluginId,
          action,
          _clickPayload(item: item, selection: selection),
        ),
      ),
    );
  }
  return AppContextMenuEntry(
    label: item.label,
    icon: pluginIconFromName(item.icon),
    onTap: () => withSelection(
      (selection) => dispatchPluginContextMenuItemClick(
        dispatcher: dispatcher,
        viewId: viewId,
        windowKeys: windowKeys,
        pluginId: pluginId,
        item: item,
        selection: selection,
      ),
    ),
  );
}

/// הבחירה נמסרת עם שמות הקודש לפי ההגדרה, או כפי שנשמרו לפריט שביקש
/// `rawDivineNames`.
Map<String, dynamic> _clickPayload({
  required PluginContextMenuItem item,
  required Map<String, dynamic> selection,
}) {
  selection = PluginDivineNamesPayload.select(
    selection,
    raw: item.rawDivineNames,
  );
  return {
    'itemId': item.id,
    'selection': selection,
    'selectedText': withoutDivineNameJoiners(
      (selection['renderedSelectedText'] ?? selection['text'] ?? '').toString(),
    ),
    'currentRef': selection['currentRef'],
    'currentBook': selection['bookTitle'] ?? selection['currentBook'],
    'currentBookId': selection['bookId'] ?? selection['currentBookId'],
    'currentIndex': selection['sectionIndex'] ?? selection['currentIndex'],
    if (selection['id'] != null) 'id': selection['id'],
    if (selection['type'] != null) 'type': selection['type'],
    if (selection['source'] != null) 'source': selection['source'],
    'param': item.param,
  };
}

/// מופע היעד ללחיצה על [item]: קדמי גלוי מבין המופעים שרשמו אותו, אחרת
/// הקדמי האחרון שנרשם; אין קדמי חי — null והדיספצ'ר בוחר (רקע/החייאה).
String? _targetInstanceId(
  PluginRuntimeDispatcher dispatcher,
  String pluginId,
  PluginContextMenuItem item,
  int? viewId,
) => dispatcher.pickContributionTarget(
  pluginId,
  ContextMenuRegistry.instance.instanceIdsForItem(pluginId, item.id),
  viewId: viewId,
);

Future<void> dispatchPluginContextMenuItemClick({
  required PluginRuntimeDispatcher dispatcher,
  int? viewId,
  AppWindowKeys? windowKeys,
  required String pluginId,
  required PluginContextMenuItem item,
  required Map<String, dynamic> selection,
  PluginSelectionActionDispatcher? selectionActionDispatcher,
}) async {
  PluginUsageTracker.instance.recordUse(pluginId);
  final payload = _clickPayload(item: item, selection: selection);
  if (item.action case final action?) {
    await selectionActionDispatcher?.call(pluginId, action, payload);
    return;
  }
  if (item.openPlugin && item.newTab) {
    // אותם אירועים כמו במסלול הרגיל, אבל למופע חדש בלבד.
    PluginPageLauncher.instance.openInNewTab(
      pluginId,
      events: [
        (
          topic: item.onClickEvent ?? 'contextMenu.itemClicked',
          payload: payload,
        ),
        if (item.onClickEvent == null)
          (topic: 'reader.context_menu_item_clicked', payload: payload),
      ],
      viewId: viewId,
      windowKeys: windowKeys,
    );
    return;
  }
  if (item.openPlugin) {
    // שני האירועים נמסרים באותו סדר, עם בקשת ניווט אחת בלבד.
    PluginPageLauncher.instance.openWithEvents(
      pluginId,
      events: [
        (
          topic: item.onClickEvent ?? 'contextMenu.itemClicked',
          payload: payload,
        ),
        if (item.onClickEvent == null)
          (topic: 'reader.context_menu_item_clicked', payload: payload),
      ],
      viewId: viewId,
      windowKeys: windowKeys,
    );
    return;
  }
  final instanceId = _targetInstanceId(dispatcher, pluginId, item, viewId);
  await dispatcher.dispatchEventToPlugin(
    pluginId,
    item.onClickEvent ?? 'contextMenu.itemClicked',
    payload,
    preferBackground: true,
    viewId: viewId,
    windowKeys: windowKeys,
    instanceId: instanceId,
  );
  if (item.onClickEvent == null) {
    await dispatcher.dispatchEventToPlugin(
      pluginId,
      'reader.context_menu_item_clicked',
      payload,
      preferBackground: true,
      viewId: viewId,
      windowKeys: windowKeys,
      instanceId: instanceId,
    );
  }
}

Color _parseColor(String value) {
  final hex = value.substring(1);
  final rgb = int.parse(hex.substring(0, 6), radix: 16);
  final alpha = hex.length == 8
      ? int.parse(hex.substring(6, 8), radix: 16)
      : 0xFF;
  return Color((alpha << 24) | rgb);
}
