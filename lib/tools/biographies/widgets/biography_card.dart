import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/core/external_link_launcher.dart';
import 'package:otzaria/utils/text/copy_utils.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tools/biographies/models/biographies_bundle.dart';
import 'package:otzaria/tools/biographies/models/biography.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/controls/copy_feedback.dart';
import 'package:otzaria/widgets/layout/meta_chip.dart';
import 'package:otzaria/widgets/layout/tool_result_card_shell.dart';
import 'package:otzaria/widgets/misc/expanding_chevron.dart';
import 'package:otzaria/widgets/text/app_inline_link.dart';
import 'package:otzaria/widgets/text/overflow_tooltip_text.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:otzaria/widgets/feedback/app_info_banner.dart';

class BiographyCard extends StatefulWidget {
  final Biography biography;

  /// Whether a related person's [RelatedPerson.ref] has an entry to open.
  final bool Function(String id) canOpen;

  /// Opens the entry with this id.
  final ValueChanged<String>? onOpen;

  /// The library book of a work, if any.
  final Book? Function(BiographyWork work) bookForWork;

  /// Opens a book of the library.
  final ValueChanged<Book>? onOpenBook;

  final bool initiallyExpanded;

  const BiographyCard({
    super.key,
    required this.biography,
    this.canOpen = _never,
    this.onOpen,
    this.bookForWork = _noBook,
    this.onOpenBook,
    this.initiallyExpanded = false,
  });

  static bool _never(String id) => false;

  static Book? _noBook(BiographyWork work) => null;

  @override
  State<BiographyCard> createState() => _BiographyCardState();
}

final _summaryOverflowCache = newTextOverflowCache();

class _BiographyCardState extends State<BiographyCard> {
  /// Summary lines shown before expanding.
  static const int _collapsedLines = 3;

  /// Width of the label column of the expanded details.
  static const double _labelWidth = 112;

  late bool _expanded = widget.initiallyExpanded;

  /// The source links are shown only on request: the app is offline first.
  bool _sourcesOpen = false;

  Biography get _bio => widget.biography;

  String? get _metaLine {
    final parts = <String>[
      [?_bio.eraLabel, ?_bio.generation].join(', '),
      if (_bio.born != null) 'נולד: ${_bio.born!.display}',
      if (_bio.died != null) 'נפטר: ${_bio.died!.display}',
    ].where((part) => part.isNotEmpty).toList();
    return parts.isEmpty ? null : parts.join('  •  ');
  }

  String? get _knownAsLine =>
      _bio.knownAs.isEmpty ? null : 'נודע גם: ${_bio.knownAs.join(' · ')}';

  /// Labeled detail rows shown when expanded, in the order of the viewer.
  List<(String, String, IconData)> get _detailRows => [
    if (_bio.region.isNotEmpty)
      ('מקומות', _bio.region.join(', '), FluentIcons.globe_24_regular),
    if (_bio.buried != null)
      ('מקום מנוחתו', _bio.buried!, FluentIcons.location_24_regular),
    if (_bio.mentionedIn != null)
      ('מוזכר ב', _bio.mentionedIn!, OtzariaIcons.book_link_24_regular),
    if (_bio.roles.isNotEmpty)
      ('תפקידים', _bio.roles.join(' · '), FluentIcons.briefcase_24_regular),
  ];

  bool get _hasDetails =>
      _detailRows.isNotEmpty ||
      _bio.teachers.isNotEmpty ||
      _bio.students.isNotEmpty ||
      _bio.family.isNotEmpty ||
      _bio.works.isNotEmpty ||
      _bio.remember != null ||
      _bio.sources.isNotEmpty;

  Future<bool> _copy() {
    String people(List<RelatedPerson> list) =>
        list.map((p) => p.display).join(' · ');
    final text = [
      _bio.fullName,
      _knownAsLine,
      _metaLine,
      _bio.summary,
      if (_expanded) ...[
        for (final (label, value, _) in _detailRows) '$label: $value',
        if (_bio.teachers.isNotEmpty) 'רבותיו: ${people(_bio.teachers)}',
        if (_bio.students.isNotEmpty) 'תלמידיו: ${people(_bio.students)}',
        if (_bio.family.isNotEmpty) 'משפחה: ${people(_bio.family)}',
        if (_bio.works.isNotEmpty)
          'חיבוריו: ${_bio.works.map((w) => w.display).join(' · ')}',
        _bio.remember,
      ],
      BiographiesBundle.authorCredit,
    ].whereType<String>().join('\n');
    return CopyUtils.copyPlainTextToClipboard(text);
  }

  void _toggle() => setState(() => _expanded = !_expanded);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bodyStyle = TextStyle(
      fontSize: AppTokens.fontMD,
      height: 1.5,
      color: cs.onSurface,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final textWidth =
            constraints.maxWidth - AppTokens.cardPadding.horizontal;
        final summary = _bio.summary;
        final clamped =
            summary != null &&
            textOverflows(
              context: context,
              text: summary,
              style: bodyStyle,
              maxLines: _collapsedLines,
              maxWidth: textWidth,
              cache: _summaryOverflowCache,
            );
        return _buildCard(cs, bodyStyle, _hasDetails || clamped);
      },
    );
  }

  Widget _buildCard(ColorScheme cs, TextStyle bodyStyle, bool hasBody) {
    final mutedStyle = TextStyle(
      fontSize: AppTokens.fontMD,
      color: cs.onSurfaceVariant,
    );
    return ToolResultCardShell(
      onTap: hasBody ? _toggle : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text.rich(
                  TextSpan(
                    text: _bio.name,
                    children: [
                      if (_bio.honorific != null)
                        TextSpan(
                          text: ' ${_bio.honorific}',
                          style: TextStyle(
                            fontSize: AppTokens.fontMD,
                            fontWeight: FontWeight.normal,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                  style: TextStyle(
                    fontSize: AppTokens.fontXL,
                    fontWeight: FontWeight.w700,
                    color: cs.primary,
                  ),
                ),
              ),
              const SizedBox(width: AppTokens.spaceSM),
              CopyFeedbackBuilder(
                copyIdentity: (_bio.id, _expanded),
                onCopy: _copy,
                builder: (context, icon, onPressed) => SecondaryIconButton(
                  icon: icon,
                  tooltip: 'העתק',
                  onPressed: onPressed!,
                ),
              ),
            ],
          ),
          if (_knownAsLine != null)
            Padding(
              padding: const EdgeInsets.only(top: AppTokens.spaceXS),
              child: Text(_knownAsLine!, style: mutedStyle),
            ),
          if (_bio.eraLabel != null || _bio.generation != null)
            Padding(
              padding: const EdgeInsets.only(top: AppTokens.spaceSM),
              child: Wrap(
                spacing: AppTokens.spaceSM,
                runSpacing: AppTokens.spaceXS,
                children: [
                  if (_bio.eraLabel != null)
                    MetaChip(
                      label: _bio.eraLabel!,
                      icon: FluentIcons.history_24_regular,
                    ),
                  if (_bio.generation != null)
                    MetaChip(
                      label: _bio.generation!,
                      icon: FluentIcons.people_24_regular,
                    ),
                ],
              ),
            ),
          if (_bio.born != null || _bio.died != null)
            Padding(
              padding: const EdgeInsets.only(top: AppTokens.spaceSM),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: AppTokens.spaceXS,
                children: [
                  if (_bio.born != null)
                    _lifeEvent('נולד', _bio.born!, cs, bodyStyle),
                  if (_bio.died != null)
                    _lifeEvent('נפטר', _bio.died!, cs, bodyStyle),
                  if (_bio.died?.yearsAgo(DateTime.now()) case final ago?)
                    Text(ago, style: mutedStyle),
                ],
              ),
            ),
          if (_bio.summary != null)
            Padding(
              padding: const EdgeInsets.only(top: AppTokens.spaceSM),
              child: Text(
                _bio.summary!,
                style: bodyStyle,
                maxLines: _expanded ? null : _collapsedLines,
                overflow: _expanded ? null : TextOverflow.ellipsis,
              ),
            ),
          if (_expanded) ..._buildDetails(cs, bodyStyle),
          if (hasBody)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: ActionButton.ghost(
                onPressed: _toggle,
                icon: _expanded
                    ? FluentIcons.chevron_up_24_regular
                    : FluentIcons.chevron_down_24_regular,
                iconAlignment: IconAlignment.end,
                text: _expanded ? 'הצג פחות' : 'הצג עוד',
              ),
            ),
        ],
      ),
    );
  }

  Widget _lifeEvent(
    String label,
    LifeEvent event,
    ColorScheme cs,
    TextStyle bodyStyle,
  ) {
    return Text.rich(
      TextSpan(
        text: '$label  ',
        style: bodyStyle.copyWith(
          fontSize: AppTokens.fontSM,
          color: cs.onSurfaceVariant,
        ),
        children: [TextSpan(text: event.display, style: bodyStyle)],
      ),
    );
  }

  /// The name of the source site; the page title is added only to tell apart
  /// several pages of the same site. Without a known site: title, else URL.
  String _sourceLabel(BiographySource source) {
    final name = source.creditName;
    final title = source.title;
    if (name == null) return title ?? source.url;
    final pages = _bio.sources.where((s) => s.credit == source.credit).length;
    return pages > 1 && title != null ? '$name: $title' : name;
  }

  /// A work's title, as a link when it has a book in the library.
  Widget _work(BiographyWork work, ColorScheme cs, TextStyle bodyStyle) {
    final book = widget.onOpenBook == null ? null : widget.bookForWork(work);
    return Text.rich(
      TextSpan(
        style: bodyStyle.copyWith(fontWeight: FontWeight.w600),
        children: [
          if (book == null)
            TextSpan(text: work.title)
          else
            WidgetSpan(
              alignment: PlaceholderAlignment.baseline,
              baseline: TextBaseline.alphabetic,
              child: Semantics(
                container: true,
                link: true,
                child: AppInlineLink(
                  text: work.title,
                  onTap: () => widget.onOpenBook!(book),
                  tooltip: 'פתח את הספר',
                  style: bodyStyle.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
            ),
          if (work.description != null)
            TextSpan(
              text: ' - ${work.description}',
              style: TextStyle(
                fontWeight: FontWeight.normal,
                color: cs.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _buildDetails(ColorScheme cs, TextStyle bodyStyle) {
    final labelStyle = bodyStyle.copyWith(
      fontSize: AppTokens.fontSM,
      fontWeight: FontWeight.w600,
      color: cs.onSurfaceVariant,
    );

    // baseline: ערך שאינו טקסט פשוט (כפתור) מיושר לקו התווית. הסמלים לא
    // נספרים: שורה מתיישרת לקו הבסיס הגבוה של ילדיה, וזה היה של הסמל.
    Widget row(
      String label,
      IconData icon,
      Widget value, {
      bool baseline = false,
    }) => Padding(
      padding: const EdgeInsets.only(top: AppTokens.spaceSM),
      child: Row(
        crossAxisAlignment: baseline
            ? CrossAxisAlignment.baseline
            : CrossAxisAlignment.start,
        textBaseline: TextBaseline.alphabetic,
        children: [
          SizedBox(
            width: _labelWidth,
            child: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Row(
                children: [
                  _NoBaseline(
                    child: Icon(
                      icon,
                      size: AppTokens.iconSM,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: AppTokens.spaceXS),
                  Expanded(child: Text(label, style: labelStyle)),
                ],
              ),
            ),
          ),
          Expanded(child: value),
        ],
      ),
    );

    Widget values(List<Widget> items) => Wrap(
      spacing: AppTokens.spaceMD,
      runSpacing: AppTokens.spaceXS,
      children: items,
    );

    Widget person(RelatedPerson p) {
      final ref = p.ref;
      if (ref == null || widget.onOpen == null || !widget.canOpen(ref)) {
        return Text(p.display, style: bodyStyle);
      }
      final prefix = p.relation == null ? '' : '${p.relation}: ';
      return Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (prefix.isNotEmpty) Text(prefix, style: bodyStyle),
          AppInlineLink(
            text: p.name,
            onTap: () => widget.onOpen!(ref),
            style: bodyStyle,
          ),
        ],
      );
    }

    return [
      const SizedBox(height: AppTokens.spaceSM),
      Divider(height: 1, color: cs.outlineVariant),
      for (final (label, value, icon) in _detailRows)
        row(label, icon, Text(value, style: bodyStyle)),
      if (_bio.teachers.isNotEmpty)
        row(
          'רבותיו',
          OtzariaIcons.lectern_24_regular,
          values(_bio.teachers.map(person).toList()),
        ),
      if (_bio.students.isNotEmpty)
        row(
          'תלמידיו',
          OtzariaIcons.person_portrait_24_regular,
          values(_bio.students.map(person).toList()),
        ),
      if (_bio.family.isNotEmpty)
        row(
          'משפחה',
          FluentIcons.people_community_24_regular,
          values(_bio.family.map(person).toList()),
        ),
      if (_bio.works.isNotEmpty)
        row(
          'חיבוריו',
          OtzariaIcons.book_person_24_regular,
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final work in _bio.works)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppTokens.spaceXS),
                  child: _work(work, cs, bodyStyle),
                ),
            ],
          ),
        ),
      if (_bio.sources.isNotEmpty)
        row(
          'מקורות',
          OtzariaIcons.link_24_regular,
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ActionButton.inline(
                text: _sourcesOpen ? 'הסתר מקורות' : 'הצג מקורות',
                iconWidget: _NoBaseline(
                  child: ExpandingChevron(isExpanded: _sourcesOpen),
                ),
                iconAlignment: IconAlignment.end,
                onPressed: () => setState(() => _sourcesOpen = !_sourcesOpen),
              ),
              if (_sourcesOpen)
                values([
                  for (final source in _bio.sources)
                    AppInlineLink(
                      text: _sourceLabel(source),
                      onTap: () => launchExternalUrl(
                        Uri.parse(source.url),
                        mode: LaunchMode.externalApplication,
                        context: context,
                      ),
                      style: bodyStyle,
                      textDirection:
                          source.creditName == null && source.title == null
                          ? TextDirection.ltr
                          : null,
                    ),
                ]),
            ],
          ),
          baseline: true,
        ),
      if (_bio.remember != null)
        Padding(
          padding: const EdgeInsets.only(top: AppTokens.spaceMD),
          child: AppInfoBanner(
            icon: OtzariaIcons.text_citation_24_regular,
            message: _bio.remember!,
          ),
        ),
    ];
  }
}

/// ילד שאינו מדווח קו בסיס, כדי ששורה המיושרת לפי קו בסיס תתיישר לטקסט שלה
/// ולא לתחתית של סמל (בגופני הסמלים קו הבסיס הוא תחתית הסמל).
class _NoBaseline extends SingleChildRenderObjectWidget {
  const _NoBaseline({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderNoBaseline();
}

class _RenderNoBaseline extends RenderProxyBox {
  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) => null;

  @override
  double? computeDryBaseline(
    BoxConstraints constraints,
    TextBaseline baseline,
  ) => null;
}
