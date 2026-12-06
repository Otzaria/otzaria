import 'package:flutter/material.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/text_book/view/strategies/text_book_view_strategy.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:otzaria/widgets/feedback/otzaria_error_state.dart';

import '../repository/talmud_daf_availability.dart';
import '../repository/talmud_daf_repository.dart';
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
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: TalmudDafAvailability.changes,
    builder: (context, generation, child) {
      if (TalmudDafRepository.libraryWriting) return const LoadingIndicator();
      return FutureBuilder<String>(
        key: ValueKey(generation),
        future: TalmudDafAvailability.databasePath(),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const OtzariaErrorState(title: CommonMessages.loadFailed);
          }
          if (!snapshot.hasData) return const LoadingIndicator();
          return KeyedSubtree(
            key: ValueKey((generation, snapshot.data)),
            child: TalmudDafStrategyImpl(dbPath: snapshot.data!)
                .buildView(context, widget.config),
          );
        },
      );
    },
  );
}
