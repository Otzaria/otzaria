import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/bloc/search_state.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/search_query_builder.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/theme/theme_exports.dart';

/// "שמור על סדר המילים המקורי": מסומן — המילים לפי הסדר (ברירת המחדל);
/// מבוטל — בכל סדר בתוך מגבלת המרווח. מושבת כשהסדר אינו חל.
class WordOrderCheckbox extends StatelessWidget {
  const WordOrderCheckbox({
    super.key,
    required this.tab,
    this.triggerSearch = true,
  });

  final SearchingTab tab;
  final bool triggerSearch;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: tab.spacingValuesChanged,
      builder: (context, _, _) => BlocBuilder<SearchBloc, SearchState>(
        builder: (context, state) => _build(context, state),
      ),
    );
  }

  Widget _build(BuildContext context, SearchState state) {
    final advanced = state.isAdvancedSearchEnabled;
    final String? disabledReason;
    if (advanced && state.wordMatchMode != WordMatchMode.all) {
      disabledReason = context.settingsText(
        'סדר המילים חל רק כשכל המילים נדרשות.',
      );
    } else if (advanced && state.proximityScope != SearchScope.wordDistance) {
      disabledReason = context.settingsText(
        'סדר המילים חל רק בטווח "מרווח בין מילים".',
      );
    } else if (advanced &&
        SearchQueryBuilder.hasCustomSpacing(tab.spacingValues)) {
      disabledReason = context.settingsText(
        'סדר המילים אינו חל כשמוגדרים מרווחים ידניים.',
      );
    } else {
      disabledReason = null;
    }
    final enabled = disabledReason == null;
    // כשהסדר אינו חל מוצג "שמור", כדי שתיבה ריקה לא תרמוז ש"בכל סדר" פעיל.
    final keepOrder = !enabled || !state.anyOrder;
    void onChanged(bool keep) => context.read<SearchBloc>().add(
      triggerSearch
          ? UpdateWordOrder(!keep)
          : UpdateWordOrderWithoutSearch(!keep),
    );
    final colorScheme = Theme.of(context).colorScheme;
    return Tooltip(
      message:
          disabledReason ??
          context.settingsText(
            'כשמבוטל, מילות החיפוש נמצאות בכל סדר בתוך מגבלת המרווח.',
          ),
      child: InkWell(
        key: const ValueKey('search-word-order-checkbox'),
        onTap: enabled ? () => onChanged(!keepOrder) : null,
        borderRadius: AppTokens.borderRadiusAll,
        child: Padding(
          padding: const EdgeInsetsDirectional.only(end: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Checkbox(
                value: keepOrder,
                onChanged: enabled ? (value) => onChanged(value ?? true) : null,
                visualDensity: VisualDensity.compact,
              ),
              Flexible(
                child: Text(
                  context.settingsText('שמור על סדר המילים המקורי'),
                  style: TextStyle(
                    color: enabled ? null : colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
