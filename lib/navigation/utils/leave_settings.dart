import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';

/// יוצא מההגדרות אל הכרטיסייה הפתוחה: ספר, או תוצאות חיפוש.
void leaveSettings(BuildContext context) {
  final pane = context.read<TabsBloc?>()?.state.activePane;
  context.read<NavigationBloc>().add(
    NavigateToScreen(pane is SearchingTab ? Screen.search : Screen.reading),
  );
}
