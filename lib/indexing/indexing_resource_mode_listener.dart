import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/indexing/bloc/indexing_bloc.dart';
import 'package:otzaria/indexing/bloc/indexing_event.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';

/// בחירה במשאבי האינדוקס — מלחצן "מצב חסכוני" בחלונית ההתקדמות או מההגדרות —
/// מסמנת את הלחצן מיד (issue #7735). המנוע עצמו מוחלף רק בגבול הספר הבא.
BlocListener<SettingsBloc, SettingsState> indexingResourceModeListener() =>
    BlocListener<SettingsBloc, SettingsState>(
      listenWhen: (previous, current) =>
          previous.indexingResourceMode != current.indexingResourceMode,
      listener: (context, _) =>
          context.read<IndexingBloc>().add(IndexingResourceModeChanged()),
    );
