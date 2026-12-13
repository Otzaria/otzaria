import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/l10n/settings_language.dart';
import 'package:otzaria/settings/l10n/settings_text_scope.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/reader_shamor_zachor_actions.dart';
import 'package:otzaria/tools/shamor_zachor/models/book_model.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_data_provider.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_progress_provider.dart';
import 'package:provider/provider.dart';

import '../../shamor_zachor/helpers/mishnah_tracking_fixture.dart';

class _LoadGate {
  final entered = Completer<void>();
  final released = Completer<void>();

  Future<void> wait() async {
    if (!entered.isCompleted) entered.complete();
    await released.future;
  }

  void release() {
    if (!released.isCompleted) released.complete();
  }
}

class _Catalog extends ShamorZachorDataProvider {
  _Catalog(this.book);
  final BookDetails book;
  _LoadGate? gate;

  @override
  bool get hasData => true;

  @override
  Future<void> ensureLoaded() async {
    await gate?.wait();
  }

  @override
  (BookDetails, String, String)? getBookById(int id) =>
      id == book.id ? (book, 'משנה ברכות', 'משנה') : null;
}

class _Progress extends ShamorZachorProgressProvider {
  _LoadGate? gate;

  @override
  Future<void> ensureLoaded() async {
    await gate?.wait();
    await super.ensureLoaded();
  }
}

class _ReaderBook extends TextBook {
  _ReaderBook() : super(title: 'משנה ברכות', id: 42);

  @override
  Future<List<TocEntry>> get tableOfContents async => const [];
}

class _ReaderBloc extends Cubit<TextBookState> implements TextBookBloc {
  _ReaderBloc(TextBook book, int index)
    : super(
        TextBookLoaded.initial(
          book: book,
          index: index,
          showLeftPane: false,
          splitView: false,
        ),
      );

  Future<void>? closing;

  void replaceState(TextBook book, int index) {
    emit(
      TextBookLoaded.initial(
        book: book,
        index: index,
        showLeftPane: false,
        splitView: false,
      ),
    );
  }

  @override
  Future<void> close() => closing ??= super.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ReaderHost extends StatefulWidget {
  const _ReaderHost({required this.tab, super.key});
  final TextBookTab tab;

  @override
  State<_ReaderHost> createState() => _ReaderHostState();
}

class _ReaderHostState extends State<_ReaderHost>
    with ReaderShamorZachorActions<_ReaderHost> {
  @override
  TextBookTab get readerTab => widget.tab;

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

Future<void> _finish(WidgetTester tester, Future<void> future) async {
  var completed = false;
  Object? failure;
  StackTrace? failureStack;
  future.then(
    (_) => completed = true,
    onError: (Object error, StackTrace stack) {
      failure = error;
      failureStack = stack;
      completed = true;
    },
  );
  for (var frame = 0; frame < 40 && !completed; frame++) {
    await tester.pump(Duration.zero);
  }
  expect(completed, isTrue, reason: 'In-memory reader work must finish');
  if (failure != null) Error.throwWithStackTrace(failure!, failureStack!);
}

class _Harness {
  _Harness(this.cache, {required int line})
    : data = _Catalog(mishnahBookFixture()) {
    current = ValueNotifier(createTab(line));
  }

  final MishnahProgressCache cache;
  final _Catalog data;
  final _Progress progress = _Progress();
  final _ReaderBook book = _ReaderBook();
  final keys = AppWindowKeys(id: const AppWindowId('mishnah-reader-test'));
  final host = GlobalKey<_ReaderHostState>();
  final tabs = <TextBookTab>[];
  final blocs = <_ReaderBloc>[];
  final pending = <Future<void>>[];
  late final ValueNotifier<TextBookTab> current;

  TextBookTab get tab => current.value;
  _ReaderBloc get bloc => blocs[tabs.indexOf(tab)];

  TextBookTab createTab(int line) {
    final bloc = _ReaderBloc(book, line);
    final tab = TextBookTab(
      book: book,
      index: line,
      blocOverride: bloc,
      splitedView: false,
      showPageShapeView: false,
    );
    blocs.add(bloc);
    tabs.add(tab);
    return tab;
  }

  Future<void> pump(WidgetTester tester, {required bool individual}) async {
    await progress.ensureLoaded();
    if (individual) {
      expect(
        await progress.enableMishnahTracking(data.book, isCurrent: () => true),
        isTrue,
      );
    }
    AppWindowKeys.register(keys);
    AppWindowKeys.activate(keys);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ShamorZachorDataProvider>.value(value: data),
          ChangeNotifierProvider<ShamorZachorProgressProvider>.value(
            value: progress,
          ),
        ],
        child: SettingsTextScope(
          language: SettingsLanguage.hebrew,
          child: MaterialApp(
            navigatorKey: keys.navigator,
            home: Scaffold(
              body: ValueListenableBuilder<TextBookTab>(
                valueListenable: current,
                builder: (context, tab, _) => BlocProvider<TextBookBloc>.value(
                  value: tab.bloc,
                  child: _ReaderHost(key: host, tab: tab),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> mark() {
    final result = host.currentState!.markShamorZachorProgress(book.title);
    pending.add(result);
    return result;
  }

  Future<void> close(WidgetTester tester) async {
    UiSnack.hide(window: keys);
    try {
      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      data.gate?.release();
      progress.gate?.release();
      cache.releaseFlush();
      try {
        await _finish(tester, Future.wait(pending).then<void>((_) {}));
      } finally {
        // TextBookTab owns its Bloc. Join those closes without closing again.
        for (final tab in tabs) {
          tab.dispose();
        }
        try {
          await _finish(
            tester,
            Future.wait(blocs.map((bloc) => bloc.closing!)).then<void>((_) {}),
          );
          await tester.pump(const Duration(seconds: 3));
        } finally {
          progress.dispose();
          data.dispose();
          current.dispose();
          UiSnack.hide(window: keys);
          AppWindowKeys.unregister(keys);
          AppWindowKeys.resetForTest();
        }
      }
    }
  }
}

void main() {
  late MishnahProgressCache cache;

  setUp(() async {
    cache = MishnahProgressCache();
    await Settings.init(cacheProvider: cache);
    AppWindowKeys.resetForTest();
  });

  Future<void> scenario(
    WidgetTester tester,
    Future<void> Function(_Harness harness) body, {
    bool individual = true,
    int line = 2,
  }) async {
    final harness = _Harness(cache, line: line);
    try {
      await harness.pump(tester, individual: individual);
      await body(harness);
    } finally {
      await harness.close(tester);
    }
  }

  testWidgets('reader marks the exact Mishnah and then its next review slot', (
    tester,
  ) async {
    await scenario(tester, (h) async {
      final before = cache.progressWrites;
      await _finish(tester, h.mark());
      await tester.pump();
      final details = h.progress.bookDetailsForTracking(h.data.book);
      expect(details.tracksMishnayot, isTrue);
      expect(
        h.progress.getProgressForItemById(42, 6, bookDetails: details).learn,
        isTrue,
      );
      expect(
        h.progress.getProgressForItemById(42, 5, bookDetails: details).learn,
        isFalse,
      );
      expect(
        h.progress.getProgressForItemById(42, 7, bookDetails: details).learn,
        isFalse,
      );
      expect(
        (cache.storedBooks['42'] as Map)['progress'],
        {
          'mishnah:202': {'learn': true},
        },
      );
      expect(find.textContaining('סומן כנלמד בהצלחה'), findsOneWidget);
      await _finish(tester, h.mark());
      expect(
        h.progress
            .getProgressForItemById(42, 6, bookDetails: details)
            .getProperty('review1'),
        isTrue,
      );
      expect(cache.progressWrites, before + 2);
    }, line: 9);
  });

  testWidgets('reader marks the first available custom Mishnah column', (
    tester,
  ) async {
    await scenario(tester, (h) async {
      await _finish(tester, h.progress.addColumn(42, 'חזרה מותאמת'));
      final activeColumns = h.progress.getColumnsForBook(42).toList();
      for (final column in activeColumns.take(4)) {
        await _finish(tester, h.progress.removeColumn(42, column.id));
      }
      final custom = h.progress.getColumnsForBook(42).single;
      final before = cache.progressWrites;
      await _finish(tester, h.mark());
      await tester.pump();
      expect(cache.progressWrites, before + 1);
      expect(cache.storedBooks['42']['progress'], {
        'mishnah:101': {custom.id: true},
      });
      expect(find.textContaining('חזרה מותאמת'), findsOneWidget);
    });
  });

  testWidgets('chapter mode keeps the existing whole-chapter reader action', (
    tester,
  ) async {
    await scenario(
      tester,
      (h) async {
        await _finish(tester, h.mark());
        expect(
          h.progress.bookDetailsForTracking(h.data.book),
          same(h.data.book),
        );
        expect(h.progress.getProgressForItemById(42, 1).learn, isTrue);
        expect(h.progress.getProgressForItemById(42, 0).learn, isFalse);
        expect((cache.storedBooks['42'] as Map).containsKey('format'), isFalse);
      },
      individual: false,
      line: 9,
    );
  });

  testWidgets('chapter heading cannot fall back to a numeric Mishnah index', (
    tester,
  ) async {
    await scenario(tester, (h) async {
      final before = cache.storedBooks;
      final writes = cache.progressWrites;
      await _finish(tester, h.mark());
      await tester.pump();
      expect(cache.storedBooks, before);
      expect(cache.progressWrites, writes);
      expect(find.textContaining('שגיאה בסימון'), findsOneWidget);
      expect(find.textContaining('סומן כ'), findsNothing);
    }, line: 7);
  });

  for (final stage in ['catalog', 'progress']) {
    for (final change in ['tab', 'line', 'unmount']) {
      testWidgets(
        'reader $change during $stage load cancels the captured mark',
        (tester) async {
          await scenario(tester, (h) async {
            final gate = _LoadGate();
            if (stage == 'catalog') {
              h.data.gate = gate;
            } else {
              h.progress.gate = gate;
            }
            final before = cache.storedBooks;
            final writes = cache.progressWrites;
            final marking = h.mark();
            try {
              await _finish(tester, gate.entered.future);
              if (change == 'tab') {
                h.current.value = h.createTab(9);
                await tester.pump();
                expect(h.tab.index, 9);
              } else if (change == 'line') {
                h.tab.lines.reportExternalLine(9);
                expect(h.tab.index, 9);
              } else {
                await tester.pumpWidget(const SizedBox.shrink());
              }
              gate.release();
              await _finish(tester, marking);
              expect(cache.storedBooks, before);
              expect(cache.progressWrites, writes);
              expect(h.progress.hasPendingMishnahWrite(42), isFalse);
              expect(find.textContaining('סומן כ'), findsNothing);
              expect(tester.takeException(), isNull);
            } finally {
              gate.release();
              await _finish(tester, marking);
            }
          });
        },
      );
    }
  }

  testWidgets('a different loaded reader state invalidates the captured mark', (
    tester,
  ) async {
    await scenario(tester, (h) async {
      final gate = h.data.gate = _LoadGate();
      final before = cache.storedBooks;
      final writes = cache.progressWrites;
      final marking = h.mark();
      try {
        await _finish(tester, gate.entered.future);
        h.bloc.replaceState(TextBook(title: 'ספר אחר', id: 99), 2);
        await tester.pump();
        gate.release();
        await _finish(tester, marking);
        expect(cache.storedBooks, before);
        expect(cache.progressWrites, writes);
        expect(find.textContaining('סומן כ'), findsNothing);
      } finally {
        gate.release();
        await _finish(tester, marking);
      }
    });
  });
}
