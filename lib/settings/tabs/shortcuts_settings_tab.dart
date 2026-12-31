import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/search/settings_anchor.dart';
import 'package:otzaria/settings/search/settings_search_registry.dart';
import 'package:otzaria/settings/shortcuts/accordion_scroll.dart';
import 'package:otzaria/settings/shortcuts/shortcut_editor.dart';
import 'package:otzaria/settings/shortcuts/shortcut_list_builder.dart';
import 'package:otzaria/settings/shortcuts/shortcut_list_model.dart';
import 'package:otzaria/settings/shortcuts/shortcut_row_tile.dart';
import 'package:otzaria/settings/shortcuts/shortcut_search_entries.dart';
import 'package:otzaria/settings/widgets/settings_tab_scroll_view.dart';
import 'package:otzaria/settings/widgets/settings_widgets_exports.dart';
import 'package:otzaria/shortcuts/catalog/shortcut_action.dart';
import 'package:otzaria/shortcuts/catalog/shortcut_catalog.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/layout/meta_chip.dart';
import 'package:otzaria/widgets/widgets_exports.dart';

/// לשונית קיצורי המקשים — מוצגת רק בדסקטופ. הפעולות מחולקות לנושאים נפתחים
/// ([ShortcutCatalog]), ורק אחד פתוח בכל פעם.
class ShortcutsSettingsTab extends StatefulWidget {
  const ShortcutsSettingsTab({super.key});

  @override
  State<ShortcutsSettingsTab> createState() => _ShortcutsSettingsTabState();
}

class _ShortcutsSettingsTabState extends State<ShortcutsSettingsTab>
    with SingleTickerProviderStateMixin {
  late final AccordionScroll _scroll = AccordionScroll(this);
  late final _registry = SettingsSearchRegistry.of(context);

  /// הקטע הפתוח: מזהה נושא, או אחד מהקטעים של "הקיצורים שלך".
  String? _openId;

  /// הכותרת "קיצורים ששינית" מקבלת את הפוקוס כשהשורה שהחזיקה בו נעלמת. כשאין
  /// שינויים היא אינה לחיצה, ולכן העטיפה שלה מקבלת אותו.
  final _changedHeaderNode = FocusNode(debugLabel: 'changed_header');
  final _changedEmptyNode = FocusNode(debugLabel: 'changed_header_empty');
  final _resetAllNode = FocusNode(debugLabel: 'reset_all_shortcuts');
  Set<String> _changedIds = const {};

  final Map<String, GlobalKey> _sectionKeys = {};
  final Map<String, GlobalKey> _headerKeys = {};

  GlobalKey _sectionKey(String id) => _sectionKeys[id] ??= GlobalKey();
  GlobalKey _headerKey(String id) => _headerKeys[id] ??= GlobalKey();

  @override
  void initState() {
    super.initState();
    _registry.registerSectionOpener(
      ShortcutSearchEntries.cardId,
      _reveal,
      scrollsItself: true,
    );
  }

  @override
  void dispose() {
    _registry.unregisterSectionOpener(
      ShortcutSearchEntries.cardId,
      _reveal,
    );
    _changedHeaderNode.dispose();
    _resetAllNode.dispose();
    _changedEmptyNode.dispose();
    _scroll.dispose();
    super.dispose();
  }

  // ── פתיחה וסגירה ────────────────────────────────────────────────────────

  RenderBox? _boxOf(GlobalKey key) =>
      key.currentContext?.findRenderObject() as RenderBox?;

  void _toggle(String id) {
    final previous = _openId;
    final opening = previous != id;
    final header = _headerKey(id).currentContext;
    if (header != null) {
      _scroll.run(
        header: header,
        closingHeight: opening && previous != null
            ? _heightClosingAbove(id, previous)
            : 0,
        opening: opening,
      );
    }
    setState(() => _openId = opening ? id : null);
  }

  /// גובה התוכן של [previous] אם הוא מעל [id], ולכן סגירתו מזיזה את [id].
  double _heightClosingAbove(String id, String previous) {
    final section = _boxOf(_sectionKey(previous));
    final previousHeader = _boxOf(_headerKey(previous));
    final header = _boxOf(_headerKey(id));
    if (section == null || previousHeader == null || header == null) return 0;
    final isAbove =
        previousHeader.localToGlobal(Offset.zero).dy <
        header.localToGlobal(Offset.zero).dy;
    return isAbove ? section.size.height - previousHeader.size.height : 0;
  }

  /// שורה שחזרה לברירת המחדל נעלמת מ"קיצורים ששינית" יחד עם הפוקוס שבה.
  void _keepFocusInChanged(List<ShortcutRow> changed) {
    final ids = {for (final row in changed) row.id};
    final removed = _changedIds.difference(ids);
    _changedIds = ids;
    if (ids.isNotEmpty && _changedEmptyNode.hasPrimaryFocus) {
      _focusAfterFrame(_changedHeaderNode);
      return;
    }
    if (removed.isEmpty || _openId != ShortcutListModel.changedId) return;
    final section = _sectionKey(ShortcutListModel.changedId).currentContext;
    final focused = FocusManager.instance.primaryFocus?.context;
    if (section == null || focused == null) return;
    var isInside = false;
    focused.visitAncestorElements((element) {
      isInside = element == section;
      return !isInside;
    });
    final row = focused.findAncestorWidgetOfExactType<ShortcutRowTile>()?.row;
    if (!isInside || (ids.isNotEmpty && !removed.contains(row?.id))) return;
    _focusAfterFrame(ids.isEmpty ? _changedEmptyNode : _changedHeaderNode);
  }

  void _focusAfterFrame(FocusNode node) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) node.requestFocus();
      });

  /// ניווט מתוצאת חיפוש: פותח את הקטע של [target], גולל אל השורה ומבזיק אותה.
  Future<void> _reveal(String target, {bool Function()? isCurrent}) async {
    if (!mounted || isCurrent?.call() == false) return;
    final section = ShortcutCatalog.topicOf(target)?.id ?? target;
    final alreadyOpen = _openId == section;
    setState(() => _openId = section);
    if (!alreadyOpen) {
      await Future.delayed(AppMotion.duration(context, AppTokens.animNormal));
      await WidgetsBinding.instance.endOfFrame;
    }
    if (!mounted || isCurrent?.call() == false) return;
    await _registry.scrollAndHighlight(
      section == target
          ? _sectionAnchor(section)
          : ShortcutRowTile.anchorId(target),
      isCurrent: isCurrent,
    );
  }

  static String _sectionAnchor(String id) => 'shortcuts.section.$id';

  // ── בנייה ───────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) => SettingsTabScrollView(
    child: ToolPanelWrapper(child: ShortcutListBuilder(builder: _buildContent)),
  );

  Widget _buildContent(BuildContext context, ShortcutListModel model) {
    final plugins = model.group(ShortcutListModel.pluginsId);
    final dynamicShortcuts = model.group(ShortcutListModel.dynamicId);
    final changed = model.changedRows;
    _keepFocusInChanged(changed);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsCard(
          cardId: ShortcutSearchEntries.cardId,
          title: context.settingsText('פעולות לפי נושא'),
          subtitle: context.settingsText(
            'בחר נושא, או חפש למעלה שם של פעולה או צירוף מקשים',
          ),
          children: [
            for (final topic in ShortcutCatalog.topics)
              _section(
                id: topic.id,
                icon: topic.icon,
                title: context.settingsText(topic.title),
                subtitle: context.settingsText(topic.hint),
                hasConflict: model
                    .group(topic.id)
                    .rows
                    .any((row) => model.conflictNames(row).isNotEmpty),
                children: () => [
                  for (final part in topic.sections)
                    ..._topicRows(context, model, part),
                ],
              ),
          ],
        ),
        SettingsCard(
          title: context.settingsText('הקיצורים שלך'),
          children: [
            _section(
              id: ShortcutListModel.changedId,
              icon: FluentIcons.options_24_regular,
              title: context.settingsText('קיצורים ששינית'),
              subtitle: _changedSummary(context, changed),
              focusNode: _changedHeaderNode,
              emptyFocusNode: _changedEmptyNode,
              children: changed.isEmpty
                  ? null
                  : () => [
                      for (final row in changed)
                        _row(model, row, showDefault: true),
                      _resetAllRow(context, changed.length),
                    ],
            ),
            _section(
              id: ShortcutListModel.dynamicId,
              icon: FluentIcons.flash_24_regular,
              title: context.settingsText('קיצורים דינמיים'),
              subtitle: context.settingsText(
                'קיצור לפעולה שאתה מגדיר בעצמך: שינוי ניקוד, טעמים או פיסוק, או העתקה עם תצוגה שונה',
              ),
              children: () => [
                for (final row in dynamicShortcuts.rows) _row(model, row),
                _addDynamicRow(context),
              ],
            ),
            if (plugins.rows.isNotEmpty)
              _section(
                id: ShortcutListModel.pluginsId,
                icon: FluentIcons.puzzle_piece_24_regular,
                title: context.settingsText('תוספים'),
                subtitle: context.settingsText(
                  'פתיחת תוסף, וקיצורים שתוספים הוסיפו',
                ),
                children: () => [
                  for (final row in plugins.rows) _row(model, row),
                ],
              ),
          ],
        ),
      ],
    );
  }

  /// [children] null = אין מה לפתוח: בלי חץ ובלי לחיצה.
  Widget _section({
    required String id,
    required IconData icon,
    required String title,
    required String subtitle,
    required List<Widget> Function()? children,
    bool hasConflict = false,
    FocusNode? focusNode,
    FocusNode? emptyFocusNode,
  }) {
    final isExpanded = _openId == id && children != null;
    final header = ExpandableSettingsTile(
      headerKey: _headerKey(id),
      icon: icon,
      title: title,
      subtitle: subtitle,
      subtitleColor: AppSurfaces.quietText(Theme.of(context).colorScheme),
      trailing: hasConflict
          ? MetaChip(
              icon: FluentIcons.warning_16_regular,
              label: context.settingsText('התנגשות'),
              tone: MetaChipTone.error,
            )
          : null,
      isExpanded: isExpanded,
      focusNode: focusNode,
      onTap: children == null ? null : () => _toggle(id),
    );
    return SettingsAnchor(
      cardId: _sectionAnchor(id),
      child: KeyedSubtree(
        key: _sectionKey(id),
        child: ExpandableCard(
          wrapInCard: false,
          isExpanded: isExpanded,
          header: emptyFocusNode == null
              ? header
              : _FocusableHeader(focusNode: emptyFocusNode, child: header),
          children: isExpanded ? _onSectionBackground(children()) : const [],
        ),
      ),
    );
  }

  /// הזחת השורות מתחת לכותרת הנושא וכותרות הביניים.
  static double _rowIndent(BuildContext context) =>
      WindowClass.of(context).isCompact ? AppTokens.spaceSM : AppTokens.spaceLG;

  /// רקע נפרד לשורות, כדי שיהיה ברור איפה הנושא נגמר. ב"לבן" בבהיר הרקע כמעט
  /// לא נראה, ולכן גם קו האזורים מעליהן ומתחתיהן. המפריד הרגיל של הכרטיס
  /// אינו נראה על הרקע הזה, ולכן כאן הקו בין השורות מצויר.
  List<Widget> _onSectionBackground(List<Widget> rows) {
    final border = AppSurfaces.regionBorder(context);
    final line = border == null ? BorderSide.none : BorderSide(color: border);
    final divider = BorderSide(
      color: AppSurfaces.subtleDivider(Theme.of(context).colorScheme),
    );
    return [
      for (final (index, row) in rows.indexed)
        Material(
          color: AppSurfaces.panelSection(context),
          shape: Border(
            top: index == 0 ? line : BorderSide.none,
            bottom: index == rows.length - 1 ? line : divider,
          ),
          child: ListTileTheme.merge(
            // רווח שווה בשני הצדדים.
            contentPadding: EdgeInsets.symmetric(
              horizontal: AppTokens.spaceMD + _rowIndent(context),
            ),
            child: row,
          ),
        ),
    ];
  }

  List<Widget> _topicRows(
    BuildContext context,
    ShortcutListModel model,
    ShortcutSection part,
  ) {
    final rows = [
      for (final id in [
        for (final action in part.actions) action.key,
        for (final shortcut in part.fixed) shortcut.id,
      ])
        if (model.rowById[id] case final row?) _row(model, row),
    ];
    final title = part.title;
    if (title == null || rows.isEmpty) return rows;
    return [
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [_SubHeading(context.settingsText(title)), rows.first],
      ),
      ...rows.skip(1),
    ];
  }

  Widget _row(
    ShortcutListModel model,
    ShortcutRow row, {
    bool showDefault = false,
  }) => ShortcutRowTile(
    key: ValueKey(row.id),
    row: row,
    model: model,
    showDefault: showDefault,
  );

  static String _changedSummary(BuildContext context, List<ShortcutRow> rows) {
    if (rows.isEmpty) {
      return context.settingsText('כל הקיצורים כמו בברירת המחדל');
    }
    return rows.length <= 3
        ? rows.map((row) => row.title).join(', ')
        : context.settingsText('{count} פעולות', args: {'count': rows.length});
  }

  Widget _resetAllRow(BuildContext context, int changedCount) => Padding(
    padding: EdgeInsetsDirectional.only(
      start: AppTokens.spaceSM + _rowIndent(context),
      end: AppTokens.spaceSM,
      top: AppTokens.spaceXS,
      bottom: AppTokens.spaceXS,
    ),
    child: Align(
      alignment: AlignmentDirectional.centerStart,
      child: ActionButton.ghost(
        icon: FluentIcons.arrow_reset_24_regular,
        text: context.settingsText('איפוס כל הקיצורים'),
        focusNode: _resetAllNode,
        onPressed: () {
          _resetAllNode.requestFocus();
          ShortcutEditor(context).resetAll(changedCount);
        },
      ),
    ),
  );

  Widget _addDynamicRow(BuildContext context) => SettingsActionTile.text(
    icon: FluentIcons.add_24_regular,
    title: context.settingsText('הוסף קיצור דינמי'),
    actions: [
      ActionButton.recommended(
        text: context.settingsText('הוסף'),
        onPressed: () => ShortcutEditor(context).editDynamic(),
      ),
    ],
  );
}

/// כותרת שיכולה להחזיק בפוקוס גם כשאינה לחיצה, עם טבעת בניווט מקלדת.
class _FocusableHeader extends StatelessWidget {
  const _FocusableHeader({required this.focusNode, required this.child});

  final FocusNode focusNode;
  final Widget child;

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: focusNode,
    skipTraversal: true,
    child: ListenableBuilder(
      listenable: Listenable.merge([
        focusNode,
        AppFocusRing.keyboardFocusChanges,
      ]),
      builder: (context, child) => DecoratedBox(
        position: DecorationPosition.foreground,
        decoration:
            AppFocusRing.isKeyboardFocusVisible && focusNode.hasPrimaryFocus
            ? AppSurfaces.focusRingDecoration(Theme.of(context).colorScheme)
            : const BoxDecoration(),
        child: child,
      ),
      child: child,
    ),
  );
}

/// כותרת של קבוצת שורות בתוך נושא פתוח.
class _SubHeading extends StatelessWidget {
  const _SubHeading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsetsDirectional.only(
        start: AppTokens.spaceMD,
        end: AppTokens.spaceMD,
        top: AppTokens.spaceMD,
        bottom: AppTokens.spaceXS,
      ),
      child: Semantics(
        header: true,
        child: Text(
          text,
          style: theme.textTheme.titleSmall?.copyWith(
            color: theme.colorScheme.primary,
          ),
        ),
      ),
    );
  }
}
