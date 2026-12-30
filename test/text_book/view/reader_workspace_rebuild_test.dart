// עדכון של רשימת שולחנות העבודה אינו בונה מחדש את הקורא (Refs #1692).
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/view/text_book_scaffold.dart';
import 'package:otzaria/text_book/view/text_book_screen.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as text_utils;
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/workspaces/bloc/workspace_state.dart';
import 'package:otzaria/workspaces/workspace.dart';

import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/reader_screen_rig.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    DataRepository.instance.library = Future.value(
      Library(categories: const []),
    );
    await text_utils.splitByEra(const []);
  });

  Future<ReaderRig> pumpReader(
    WidgetTester tester, {
    WorkspaceBloc? workspaces,
  }) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final rig = ReaderRig.create();
    addTearDown(rig.dispose);
    Widget app = MaterialApp(
      home: Builder(
        builder: (context) => TextBookViewerBloc(
          tab: context.read<TabsBloc>().state.tabs.single as TextBookTab,
          isInCombinedView: false,
          openBookCallback: (_) {},
        ),
      ),
    );
    if (workspaces != null) {
      app = BlocProvider<WorkspaceBloc>.value(value: workspaces, child: app);
    }
    await tester.pumpWidget(rig.wrap(app));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    return rig;
  }

  /// בניות של הקורא מכאן ואילך.
  int Function() countReaderBuilds() {
    var readerBuilds = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      final widget = element.widget;
      if (widget is TextBookViewerBloc || widget is TextBookScaffold) {
        readerBuilds++;
      }
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    return () => readerBuilds;
  }

  testWidgets('עדכון של שולחן העבודה אינו בונה מחדש את הקורא', (tester) async {
    final workspaces = _TestWorkspaceBloc(
      WorkspaceState(
        workspaces: [Workspace(id: 'a', name: 'א', tabs: [])],
        activeWorkspaceId: 'a',
      ),
    );
    addTearDown(workspaces.close);
    await pumpReader(tester, workspaces: workspaces);
    final readerBuilds = countReaderBuilds();

    // כמו פתיחת חלון השולחנות: LoadWorkspaces פולט טעינה ואז את הרשימה.
    workspaces.push(workspaces.state.copyWith(isLoading: true));
    await tester.pump();
    workspaces.push(workspaces.state.copyWith(isLoading: false));
    await tester.pump();
    expect(readerBuilds(), 0);
  });
}

class _TestWorkspaceBloc extends Cubit<WorkspaceState>
    implements WorkspaceBloc {
  _TestWorkspaceBloc(super.initial);

  void push(WorkspaceState state) => emit(state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
