import 'package:flutter/material.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/text_book/view/strategies/text_book_view_strategy.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:otzaria/widgets/feedback/otzaria_error_state.dart';

import '../repository/talmud_daf_availability.dart';
import '../repository/talmud_daf_repository.dart';
import 'fixed_page_unavailable.dart';
import 'talmud_daf_strategy.dart';

class FixedPageStrategyImpl extends TextBookViewStrategy {
  @override
  Widget buildView(BuildContext context, TextBookViewConfig config) =>
      _FixedPageHost(key: ValueKey(config.tab), config: config);
}

class _FixedPageHost extends StatefulWidget {
  const _FixedPageHost({super.key, required this.config});
  final TextBookViewConfig config;

  @override
  State<_FixedPageHost> createState() => _FixedPageHostState();
}

class _FixedPageHostState extends State<_FixedPageHost> {
  // הנתיב נקרא פעם אחת לכל מצב ספרייה; חזרה לחלון אינה בונה את הקורא מחדש.
  Future<String>? _path;
  int? _pathSerial;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      TalmudDafRepository.writing,
      TalmudDafRepository.libraryChanges,
    ]),
    builder: (context, child) {
      if (TalmudDafRepository.writing.value) return const _LibraryUpdating();
      final serial = TalmudDafRepository.librarySerial;
      if (_pathSerial != serial) {
        _pathSerial = serial;
        _path = TalmudDafAvailability.databasePath();
      }
      return FutureBuilder<String>(
        future: _path,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const OtzariaErrorState(title: CommonMessages.loadFailed);
          }
          if (!snapshot.hasData) return fixedPageLoading;
          return KeyedSubtree(
            key: ValueKey((serial, snapshot.data)),
            child: TalmudDafStrategyImpl(dbPath: snapshot.data!)
                .buildView(context, widget.config),
          );
        },
      );
    },
  );
}

class _LibraryUpdating extends StatelessWidget {
  const _LibraryUpdating();

  @override
  Widget build(BuildContext context) => const OtzariaEmptyState(
    icon: FluentIcons.arrow_sync_24_regular,
    title: kFixedPageLibraryUpdating,
  );
}
