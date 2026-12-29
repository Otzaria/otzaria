import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/empty_library/empty_library_screen.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';

/// [LibrarySetupView] של החלון: אחרי ההתקנה הספרייה נבדקת ונטענת מחדש.
class LibrarySetupHost extends StatelessWidget {
  const LibrarySetupHost({super.key});

  @override
  Widget build(BuildContext context) => LibrarySetupView(
    unsupportedDbSchemaVersion:
        SqliteDataProvider.instance.unsupportedDbSchemaVersion,
    onLibraryLoaded: () async {
      final libraryBloc = context.read<LibraryBloc>();
      await context.read<NavigationBloc>().refreshLibrary();
      if (!libraryBloc.isClosed) libraryBloc.add(const RefreshLibrary());
    },
  );
}
