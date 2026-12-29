import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart'
    show LibraryDbNotReleased;
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/navigation_repository.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/tabs/models/tab.dart' show OpenedTab;

// ─── Fakes ───────────────────────────────────────────────────────────────────

class _DummyTab extends OpenedTab {
  _DummyTab() : super('dummy');

  /// stub חסר state — אין מה לשכפל.
  @override
  OpenedTab clone() => this;

  @override
  Map<String, dynamic> toJson() => {'title': title};
}

class _FakeNavigationRepository implements NavigationRepository {
  bool libraryIsEmpty;
  Object? refreshError;
  int checks = 0;
  _FakeNavigationRepository({this.libraryIsEmpty = false});

  @override
  Future<bool> checkLibraryIsEmpty() async {
    checks++;
    return libraryIsEmpty;
  }

  @override
  Future<void> refreshLibrary() async {
    if (refreshError case final Object error) throw error;
  }
}

class _FakeTabsRepository implements TabsRepository {
  final bool hasTabs;
  _FakeTabsRepository({this.hasTabs = false});

  @override
  List<OpenedTab> loadTabs({bool newRuntime = false}) =>
      hasTabs ? [_DummyTab()] : [];

  @override
  Future<void> flushPendingWrites() async {}

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

// ─── Helpers ─────────────────────────────────────────────────────────────────

NavigationBloc _makeBloc({
  bool libraryIsEmpty = false,
  bool hasTabs = false,
}) => NavigationBloc(
  repository: _FakeNavigationRepository(libraryIsEmpty: libraryIsEmpty),
  tabsRepository: _FakeTabsRepository(hasTabs: hasTabs),
);

// ─── Tests ───────────────────────────────────────────────────────────────────

void main() {
  group('NavigationBloc', () {
    group('initial state', () {
      test('בלי טאבים מתחיל במסך הקריאה הריק', () async {
        final bloc = _makeBloc(hasTabs: false);
        expect(bloc.state.currentScreen, Screen.reading);
        expect(bloc.state.startsEmpty, isTrue);
        await bloc.close();
      });

      test('עם טאבים מתחיל במסך הקריאה וממתין לספר', () async {
        final bloc = _makeBloc(hasTabs: true);
        expect(bloc.state.currentScreen, Screen.reading);
        expect(bloc.state.startsEmpty, isFalse);
        await bloc.close();
      });
    });

    group('NavigateToScreen', () {
      test('מנווט למסך הקריאה', () async {
        final bloc = _makeBloc();
        bloc.add(const NavigateToScreen(Screen.reading));
        await Future<void>.delayed(Duration.zero);
        expect(bloc.state.currentScreen, Screen.reading);
        await bloc.close();
      });

      test('מנווט בין מסכים מרובים בסדר', () async {
        final bloc = _makeBloc();
        bloc.add(const NavigateToScreen(Screen.search));
        bloc.add(const NavigateToScreen(Screen.settings));
        await Future<void>.delayed(Duration.zero);
        expect(bloc.state.currentScreen, Screen.settings);
        await bloc.close();
      });
    });

    group('CheckLibrary', () {
      test('מסמן hasCheckedLibrary כ-true', () async {
        final bloc = _makeBloc();
        bloc.add(const CheckLibrary());
        await Future<void>.delayed(Duration.zero);
        expect(bloc.state.hasCheckedLibrary, isTrue);
        await bloc.close();
      });

      test('מעדכן isLibraryEmpty ל-true כשהספרייה ריקה', () async {
        final bloc = _makeBloc(libraryIsEmpty: true);
        bloc.add(const CheckLibrary());
        await Future<void>.delayed(Duration.zero);
        expect(bloc.state.isLibraryEmpty, isTrue);
        await bloc.close();
      });

      test('אינו משנה את המסך הנוכחי', () async {
        final bloc = _makeBloc(hasTabs: true);
        expect(bloc.state.currentScreen, Screen.reading);
        bloc.add(const CheckLibrary());
        await Future<void>.delayed(Duration.zero);
        expect(bloc.state.currentScreen, Screen.reading);
        await bloc.close();
      });
    });

    // רענון ידני (מסך הספרייה / הגדרות הספרייה) כשמסד הספרייה לא שוחרר.
    testWidgets('רענון שנדחה מציג הודעה ברורה ומאפשר ניסיון חוזר', (
      tester,
    ) async {
      final repository = _FakeNavigationRepository(libraryIsEmpty: true);
      final bloc = NavigationBloc(
        repository: repository,
        tabsRepository: _FakeTabsRepository(),
      );
      addTearDown(bloc.close);
      await tester.pumpWidget(
        MaterialApp(navigatorKey: navigatorKey, home: const SizedBox()),
      );

      repository.refreshError = LibraryDbNotReleased(
        LibraryMessages.libraryDbBusy,
      );
      await bloc.refreshLibrary();
      await tester.pump();
      expect(find.text(LibraryMessages.libraryRefreshDbBusy), findsOneWidget);
      expect(repository.checks, 0, reason: 'no library check after a failure');
      expect(bloc.state.hasCheckedLibrary, isFalse);

      repository.refreshError = null;
      await bloc.refreshLibrary();
      await tester.pump();
      expect(repository.checks, 1);
      expect(bloc.state.hasCheckedLibrary, isTrue);
      expect(bloc.state.isLibraryEmpty, isTrue);
      await tester.pumpAndSettle(const Duration(seconds: 4));
    });
  });
}
