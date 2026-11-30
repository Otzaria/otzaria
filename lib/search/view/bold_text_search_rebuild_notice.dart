import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/indexing/bloc/indexing_bloc.dart';
import 'package:otzaria/indexing/bloc/indexing_event.dart';
import 'package:otzaria/indexing/bloc/indexing_state.dart';
import 'package:otzaria/settings/l10n/settings_text.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';

/// The old index stays intact until the user requests its normal rebuild flow.
class BoldTextSearchRebuildNotice extends StatelessWidget {
  const BoldTextSearchRebuildNotice({super.key});

  @override
  Widget build(BuildContext context) {
    final bloc = context.watch<IndexingBloc?>();
    final building = bloc?.state is IndexingInProgress;
    return ValueListenableBuilder<bool>(
      valueListenable: TantivyDataProvider.instance.isIndexingDeferred,
      builder: (context, deferred, _) => OtzariaEmptyState(
        icon: FluentIcons.text_bold_24_regular,
        title: context.settingsText('חיפוש בטקסט מודגש'),
        message: [
          context.settingsText(LibraryMessages.boldTextSearchRequiresRebuild),
          if (deferred)
            context.settingsText('האינדקס ייבנה אוטומטית בסיום עדכון הספרייה.'),
        ].join('\n\n'),
        actions: [
          ActionButton.recommended(
            text: context.settingsText(
              building ? 'אינדקס החיפוש בבנייה' : 'אפס ובנה מחדש',
            ),
            icon: FluentIcons.arrow_sync_24_regular,
            onPressed: bloc == null || building || deferred
                ? null
                : () async {
                    final library = await DataRepository.instance.library;
                    if (context.mounted && !bloc.isClosed) {
                      bloc.add(ResetAndIndex(library));
                    }
                  },
          ),
        ],
      ),
    );
  }
}
