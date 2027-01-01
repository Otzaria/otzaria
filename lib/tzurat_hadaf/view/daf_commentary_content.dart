import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/utils/per_book_display_settings.dart';
import 'package:otzaria/text_book/view/tabbed_commentary_panel.dart';
import 'package:otzaria/text_book/widgets/text_book_state_builder.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tzurat_hadaf/models/daf_commentary_scope.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_selection_sources.dart';
import 'package:otzaria/widgets/commentary/links_list_view.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:otzaria/widgets/navigation/responsive_action_bar.dart';
import 'package:otzaria/widgets/text/app_section_label.dart';

/// לשונית המפרשים בצורת הדף: הבחירה בין עמוד לקטע, ומתחתיה הרשימה המשותפת.
class DafCommentaryContent extends StatelessWidget {
  const DafCommentaryContent({
    super.key,
    required this.scope,
    required this.isPaneOpen,
    required this.buildList,
    required this.openBookCallback,
  });

  final DafCommentaryScope scope;

  /// חלונית סגורה נשארת בעץ; בחירה בדף לא בונה בה רשימות ולא טוענת מפרשים.
  final bool isPaneOpen;
  final CommentaryListBuilder buildList;
  final void Function(OpenedTab) openBookCallback;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([if (isPaneOpen) scope]),
    builder: (context, _) => Column(
      children: [
        ResponsiveActionBar(
          actions: [
            _scopeAction(context, bySegment: false),
            _scopeAction(context, bySegment: true),
          ],
          alwaysInMenu: const [],
        ),
        if (scope.bySegment && scope.sources.isNotEmpty)
          Padding(
            padding: const EdgeInsets.all(AppTokens.spaceSM),
            child: Text(
              scope.sources
                  .map((s) => s.ref.isEmpty ? s.title! : s.ref)
                  .join(' · '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        Expanded(child: _body()),
      ],
    ),
  );

  ActionButtonData _scopeAction(
    BuildContext context, {
    required bool bySegment,
  }) => ActionButtonData.simple(
    icon: bySegment
        ? FluentIcons.text_quote_24_regular
        : FluentIcons.document_one_page_24_regular,
    tooltip: bySegment ? 'מפרשים לפי קטע מסומן או לחוץ' : 'מפרשים לפי עמוד',
    compact: AppDensity.of(context).isCompact,
    selected: scope.bySegment == bySegment,
    actionId: bySegment
        ? ToolbarActionId.commentaryScopeSegment
        : ToolbarActionId.commentaryScopePage,
    onPressed: () => scope.choose(bySegment: bySegment),
  );

  Widget _body() {
    if (!scope.bySegment) return buildList(scope.pageLines);
    if (scope.sources.isEmpty) {
      return const OtzariaEmptyState(
        icon: FluentIcons.book_question_mark_24_regular,
        title: 'בחר או לחץ על קטע בעל עוגן מקור',
      );
    }
    final lines = scope.segmentLines;
    if (scope.foreignSources.isEmpty) return buildList(lines);
    if (lines.isEmpty) return _foreignLinks();
    // קטע מעורב: מפרשי שורות הספר, ומתחתם מפרשי המקורות מספרים אחרים.
    return Column(
      children: [
        Expanded(child: buildList(lines)),
        const AppSectionLabel('מקורות מספרים אחרים'),
        Expanded(child: _foreignLinks()),
      ],
    );
  }

  Widget _foreignLinks() => FutureBuilder<List<Link>>(
    future: scope.foreignLinks,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const LoadingIndicator();
      }
      if (snapshot.hasError) {
        return const OtzariaEmptyState(
          icon: FluentIcons.book_question_mark_24_regular,
          title: 'לא ניתן לטעון מפרשים לקטע זה',
        );
      }
      final links = snapshot.data ?? const <Link>[];
      return BlocBuilder<SettingsBloc, SettingsState>(
        builder: (context, settings) => TextBookStateBuilder(
          builder: (context, state) => LinksListView(
            links: links,
            chipSourceLinks: links,
            openBookTitle: state.book.title,
            selectedLinkTypes: state.selectedLinkTypes,
            onSelectedLinkTypesChanged: (types) =>
                context.read<TextBookBloc>().add(UpdateLinkTypeFilter(types)),
            openBookCallback: openBookCallback,
            fontSize: commentatorsFontSizeOf(context, settings),
            displayProfile: state.commentaryDisplayProfile,
            copyDisplayProfile: state.displayProfile(
              target: TextTarget.commentary,
              channel: TextChannel.copy,
            ),
            contentScopeKey: scope.foreignSources
                .whereType<DafCoveredTextSource>()
                .map((s) => '${s.bookId}:${s.lineIndex}')
                .join('|'),
            emptyMessage: 'אין מפרשים לקטע זה',
            personalNotesLoader: loadStoredPersonalNotes,
          ),
        ),
      );
    },
  );
}
