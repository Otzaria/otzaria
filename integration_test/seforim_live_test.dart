// Live run of the real app on the user's real data (seforim-engine branch).
// Drives search, in-book search, fuzzy, vocalized, semantic, user documents,
// hidden books and tab restore; writes a log (no Hebrew) and PNG screenshots.
// Run: flutter test integration_test/seforim_live_test.dart -d windows
//   --dart-define=LIVE_OUT=<dir>
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kReleaseMode;

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:otzaria/app.dart';
import 'package:otzaria/core/startup_timeline.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/indexing/bloc/indexing_bloc.dart';
import 'package:otzaria/indexing/bloc/indexing_event.dart';
import 'package:otzaria/indexing/bloc/indexing_state.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/hidden/hidden_library_store.dart';
import 'package:otzaria/main.dart' as app;
import 'package:otzaria/models/books.dart';
import 'package:otzaria/pdf_book/utils/pdf_rendering_policy.dart'
    show pdfOpeningTrace;
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:otzaria/search_feedback/search_feedback_service.dart';
import 'package:otzaria/semantic_search/repository/semantic_search_repository.dart';
import 'package:otzaria/semantic_search/models/semantic_availability.dart';
import 'package:otzaria/search/seforim/request_translation.dart'
    show OtzariaOption;
import 'package:otzaria/search/view/tantivy_search_results.dart';
import 'package:otzaria/semantic_search/bloc/semantic_results_state.dart';
import 'package:otzaria/semantic_search/models/semantic_result_item.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/settings/services/custom_folders/bloc/custom_folders_bloc.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/tabs/models/semantic_search_tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/text_book_search_screen.dart';
import 'package:path/path.dart' as p;
import 'package:otzaria_search/seforim_db.dart'
    show IndexBuildProgress, IndexBuildStage;

const _out = String.fromEnvironment('LIVE_OUT');
const _only = String.fromEnvironment('LIVE_ONLY');

// Queries as escapes (no Hebrew in sources' output).
const qWord = 'שבת';
const qPhrase = 'אמר רבי';
const qTypo = 'שבתות';
const qVocal = 'בְּרֵאשִׁית';
const qSemantic = 'הלכות שבת';

late IOSink _log;
String esc(String? t) => t == null
    ? 'null'
    : t.runes
          .map(
            (r) =>
                r < 128 ? String.fromCharCode(r) : 'U+${r.toRadixString(16)}',
          )
          .join();
void log(String s) {
  final line = '${DateTime.now().toIso8601String()} $s';
  _log.writeln(line);
  // ignore: avoid_print
  print('[LIVE] $s');
}

Future<void> waitFor(
  bool Function() ready,
  String what, {
  Duration timeout = const Duration(seconds: 90),
  String Function()? onTimeout,
}) async {
  final c = Stopwatch()..start();
  while (!ready()) {
    if (c.elapsed >= timeout) {
      throw TimeoutException(
        'waiting for $what ${onTimeout?.call() ?? ''}',
        timeout,
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 16));
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('seforim live', timeout: const Timeout(Duration(minutes: 230)), (
    tester,
  ) async {
    final out = Directory(
      _out.isEmpty ? p.join(Directory.systemTemp.path, 'seforim_live') : _out,
    );
    await out.create(recursive: true);
    _log = File(p.join(out.path, 'live_test.log')).openWrite();
    final results = <String, String>{};
    var releaseExit = 1;

    Future<void> dismissDialogs() async {
      for (var i = 0; i < 5; i++) {
        final d = find.byType(AppDialogFrame);
        if (d.evaluate().isEmpty) return;
        Navigator.of(tester.element(d.first)).pop();
        await tester.pump();
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
    }

    Finder visibleCards() => find.descendant(
      of: find.byWidgetPredicate(
        (w) =>
            w is TantivySearchResults &&
            identical(
              w.tab,
              tester
                  .element(find.byType(App))
                  .read<TabsBloc>()
                  .state
                  .currentTab,
            ),
      ),
      matching: find.byType(EngineResultCard),
    );

    Future<void> openFirstResult() async {
      await dismissDialogs();
      // the visible tab's card (other tabs keep theirs offstage); preview
      // mode opens on a double tap, so call the card's own double-tap handler
      // the cards paint after the results arrive (slower under xvfb)
      await waitFor(
        () => visibleCards().evaluate().isNotEmpty,
        'result cards',
        timeout: const Duration(seconds: 30),
      );
      final card = visibleCards().first;
      final ink = tester.widget<InkWell>(
        find.ancestor(of: card, matching: find.byType(InkWell)).first,
      );
      (ink.onDoubleTap ?? ink.onTap)!();
      await tester.pump();
    }

    Future<void> shot(String name) async {
      for (var i = 0; i < 20; i++) {
        await tester.pump();
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      try {
        final rv = tester.binding.renderViews.first;
        final layer = rv.debugLayer! as OffsetLayer;
        final size = tester.view.physicalSize;
        final img = await layer.toImage(Offset.zero & size);
        final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
        final f = File(p.join(out.path, '$name.png'));
        await f.writeAsBytes(bytes!.buffer.asUint8List());
        log('screenshot ${f.path}');
      } catch (e) {
        log('screenshot $name failed: $e');
      }
    }

    Future<void> scenario(String name, Future<void> Function() body) async {
      if (_only.isNotEmpty && !_only.split(',').any(name.startsWith)) return;
      log('=== $name');
      try {
        await body();
        results[name] ??= 'PASS';
      } catch (e, st) {
        results[name] = 'FAIL: $e';
        log('FAIL $name: $e\n$st');
        await shot('${name}_fail');
      }
      log('=== $name -> ${results[name]}');
    }

    // The app installs its own error handlers (main.dart _installGlobalErrorHandlers);
    // the test binding requires its own back when the test ends.
    final savedOnError = FlutterError.onError;
    final savedPlatformOnError = ui.PlatformDispatcher.instance.onError;
    final index = _IndexMonitor(log);
    try {
      log(
        'runner: processors=${Platform.numberOfProcessors} (the engine picks its indexing thread count; not reported to the app)',
      );
      app.main(const []);
      final boot = Stopwatch()..start();
      var lastBootLog = 0;
      await waitFor(
        () {
          if (boot.elapsedMilliseconds - lastBootLog >= 30000) {
            lastBootLog = boot.elapsedMilliseconds;
            log(
              'waiting for reveal: ${_fmtMs(boot.elapsedMilliseconds)} ${index.status()}',
            );
          }
          return find.byType(App).evaluate().isNotEmpty &&
              StartupTimeline.instance.toJson()['revealMs'] != null;
        },
        'app window',
        timeout: const Duration(minutes: 150),
        onTimeout: index.status,
      );
      log(
        'app revealed after ${boot.elapsedMilliseconds} ms, timeline ${StartupTimeline.instance.toJson()['revealMs']} ms',
      );
      // the library index (built on first run): wait for it with progress
      final open = Stopwatch()..start();
      var opened = false;
      unawaited(
        SeforimBackend.instance.library().then(
          (_) => opened = true,
          onError: (Object e) {
            log('library open failed: $e');
            opened = true;
          },
        ),
      );
      var lastOpenLog = 0;
      await waitFor(
        () {
          if (open.elapsedMilliseconds - lastOpenLog >= 30000) {
            lastOpenLog = open.elapsedMilliseconds;
            log(
              'waiting for the library index: ${_fmtMs(open.elapsedMilliseconds)} ${index.status()}',
            );
          }
          return opened;
        },
        'library index',
        timeout: const Duration(minutes: 150),
        onTimeout: index.status,
      );
      index.finish();
      log(
        'library open (index ready) ${_fmtMs(open.elapsedMilliseconds)} after reveal; since start ${_fmtMs(boot.elapsedMilliseconds)}',
      );
      final context = tester.element(find.byType(App));
      final tabs = context.read<TabsBloc>();
      final nav = context.read<NavigationBloc>();
      var library = await DataRepository.instance.library;
      log('library books: ${library.getAllBooks().length}');
      await Future<void>.delayed(const Duration(seconds: 5));
      await dismissDialogs();
      await shot('00_main');

      Future<SearchingTab> search(
        String label,
        String query, {
        SearchConfiguration config = const SearchConfiguration(
          searchMode: SearchMode.advanced,
          distance: 2,
          numResults: 100,
          resultGrouping: ResultGroupingMode.none,
        ),
        Map<String, bool> global = const {},
      }) async {
        final tab = SearchingTab(
          SearchingTab.titleForQuery(query),
          query,
          initialConfiguration: config,
        );
        tab.globalSearchOptions.addAll(global);
        final sw = Stopwatch()..start();
        // as the app opens a smart search (main_window_screen _runExternalSemanticSearch)
        tabs.add(AddTab(tab));
        nav.add(NavigateToScreen(Screen.search));
        int? first;
        await waitFor(
          () {
            final s = tab.searchBloc.state;
            if (s.errorMessage != null) {
              throw StateError('search error ${esc(s.errorMessage)}');
            }
            if (first == null &&
                s.searchQuery == query &&
                s.results.isNotEmpty) {
              first = sw.elapsedMilliseconds;
            }
            return s.searchQuery == query && !s.isLoading && !s.isCounting;
          },
          'search $label',
          timeout: const Duration(minutes: 3),
          onTimeout: () {
            final s = tab.searchBloc.state;
            return 'loading=${s.isLoading} counting=${s.isCounting} sameQuery=${s.searchQuery == query} '
                'results=${s.results.length} total=${s.totalResults} first=$first current=${identical(tabs.state.currentTab, tab)}';
          },
        );
        final s = tab.searchBloc.state;
        log(
          'search $label: total=${s.totalResults} shown=${s.results.length} truncated=${s.resultsTruncated} '
          'firstPage=${first ?? -1} ms total=${sw.elapsedMilliseconds} ms',
        );
        return tab;
      }

      Future<void> closeAll() async {
        tabs.add(CloseAllTabs());
        await waitFor(() => tabs.state.tabs.isEmpty, 'tabs closed');
        await tester.pump();
      }

      Future<TextBookTab> waitTextTab() async {
        await waitFor(() => tabs.state.currentTab is TextBookTab, 'text tab');
        final tab = tabs.state.currentTab! as TextBookTab;
        await waitFor(() => tab.bloc.state is TextBookLoaded, 'book loaded');
        await Future<void>.delayed(const Duration(seconds: 2));
        return tab;
      }

      // 1. search page
      await scenario('1_search', () async {
        final t = await search('word', qWord);
        if (t.searchBloc.state.totalResults == 0) {
          throw StateError('no hits for word');
        }
        try {
          await waitFor(
            () => visibleCards().evaluate().isNotEmpty,
            'result cards',
            timeout: const Duration(seconds: 30),
          );
        } on TimeoutException {
          throw StateError('no result cards painted');
        }
        await shot('01_search_word');
        final t2 = await search('phrase', qPhrase);
        if (t2.searchBloc.state.totalResults == 0) {
          throw StateError('no hits for phrase');
        }
        await shot('01_search_phrase');
        await openFirstResult();
        final book = await waitTextTab();
        log(
          'opened hit: book index=${book.index} searchTextLen=${book.searchText.length}',
        );
        await shot('01_hit_opened');
      });

      // 2. in-book search
      await scenario('2_in_book', () async {
        await closeAll();
        final b = library.getAllBooks().whereType<TextBook>().firstWhere(
          (b) => b.title.isNotEmpty,
        );
        final tab = TextBookTab(
          book: b,
          index: 0,
          searchText: qWord,
          openLeftPane: true,
        );
        nav.add(NavigateToScreen(Screen.reading));
        final sw = Stopwatch()..start();
        tabs.add(AddTab(tab));
        await waitTextTab();
        await waitFor(
          () => find.byType(TextBookSearchView).evaluate().isNotEmpty,
          'in-book pane',
          timeout: const Duration(seconds: 30),
        );
        final st = tester.state<TextBookSearchViewState>(
          find.byType(TextBookSearchView),
        );
        await waitFor(
          () => st.searchResults.isNotEmpty,
          'in-book results',
          timeout: const Duration(seconds: 60),
        );
        log(
          'in-book: results=${st.searchResults.length} in ${sw.elapsedMilliseconds} ms (book chars=${b.title.length})',
        );
        await shot('02_in_book');
      });

      // 3. fuzzy + nikud/teamim
      await scenario('3_fuzzy_nikud', () async {
        await closeAll();
        for (final d in [1, 2]) {
          final t = await search(
            'fuzzy d$d',
            qTypo,
            config: SearchConfiguration(
              searchMode: SearchMode.fuzzy,
              distance: d,
              numResults: 100,
              resultGrouping: ResultGroupingMode.none,
            ),
          );
          if (t.searchBloc.state.totalResults == 0) {
            throw StateError('fuzzy d$d: 0 hits');
          }
          await shot('03_fuzzy_d$d');
        }
        final off = await search('vocal nikud off', qVocal);
        final on = await search(
          'vocal nikud on',
          qVocal,
          global: {OtzariaOption.nikud: true},
        );
        final te = await search(
          'vocal teamim on',
          qVocal,
          global: {OtzariaOption.teamim: true},
        );
        await shot('03_vocal_nikud_on');
        log(
          'vocal: off=${off.searchBloc.state.totalResults} nikud=${on.searchBloc.state.totalResults} teamim=${te.searchBloc.state.totalResults}',
        );
        if (off.searchBloc.state.totalResults == 0) {
          throw StateError('vocal off: 0 hits');
        }
        if (on.searchBloc.state.totalResults >
            off.searchBloc.state.totalResults) {
          throw StateError('nikud on > off');
        }
      });

      // 4. semantic
      await scenario('4_semantic', () async {
        await closeAll();
        // model + vectors through the app's own download (consent first, as a user gives it)
        final repo = SemanticSearchRepository.instance;
        final first = await repo.refresh();
        // the engine serves keyed vector sets only; Otzaria publishes OXV
        // sets, whose backend is not in this build: nothing to search yet
        // (the keyed path is covered by keyed_semantic_backend_test.dart)
        if (first.hiddenReason == SemanticHiddenReason.engineNotInBuild) {
          log(
            'semantic: no keyed vector set installed; OXV sets are not served by this build',
          );
          results['4_semantic'] = 'SKIP: no keyed vector set published';
          return;
        }
        if (repo.availability.phase.name != 'ready') {
          await SearchFeedbackService.instance.grant();
          final dl = Stopwatch()..start();
          var lastDl = 0;
          var finished = false;
          unawaited(
            repo.enableAndDownload().whenComplete(() => finished = true),
          );
          await waitFor(
            () {
              if (dl.elapsedMilliseconds - lastDl >= 30000) {
                lastDl = dl.elapsedMilliseconds;
                final a = repo.availability;
                log(
                  'semantic download: phase=${a.phase.name} progress=${a.progress} failure=${a.failure}',
                );
              }
              return finished;
            },
            'semantic download',
            timeout: const Duration(minutes: 60),
          );
          await repo.pendingJob;
          final a = repo.availability;
          log(
            'semantic data: phase=${a.phase.name} failure=${a.failure} in ${_fmtMs(dl.elapsedMilliseconds)}',
          );
        }
        final tab = SemanticSearchTab(
          options: const SemanticQueryOptions(query: qSemantic),
          runOnFirstShow: true,
        );
        nav.add(NavigateToScreen(Screen.reading));
        final sw = Stopwatch()..start();
        tabs.add(AddTab(tab));
        await waitFor(
          () {
            final s = tab.resultsBloc.state.status;
            return s != SemanticResultsStatus.initial &&
                s != SemanticResultsStatus.loading;
          },
          'semantic',
          timeout: const Duration(minutes: 30),
        );
        final s = tab.resultsBloc.state;
        log(
          'semantic: status=${s.status} items=${s.items.length} onlyLexical=${s.onlyLexical} message=${esc(s.message)} in ${sw.elapsedMilliseconds} ms',
        );
        await shot('04_semantic');
        if (s.status != SemanticResultsStatus.loaded) {
          results['4_semantic'] = 'NOT LOADED: ${s.status}';
        }
      });

      // 5. user documents
      await scenario('5_user_docs', () async {
        await closeAll();
        final dir = Directory(p.join(out.path, 'LiveTestUser'));
        await dir.create(recursive: true);
        final txt = File(p.join(dir.path, 'LiveTestText.txt'));
        if (!txt.existsSync()) {
          txt.writeAsStringSync('first line\nquokkatxtword second line\n');
        }
        final pdf = File(p.join(dir.path, 'LiveTestPdf.pdf'));
        pdf.writeAsBytesSync(
          _wordOnPage2Pdf('quokkapdfword'),
        ); // always: an older 2-page copy would be reused
        final cf = context.read<CustomFoldersBloc>();
        final idx = context.read<IndexingBloc>();
        cf.add(AddCustomFolder(dir.path));
        try {
          await Future<void>.delayed(const Duration(seconds: 1));
          await waitFor(
            () => !cf.state.isSyncing,
            'custom folder scan',
            timeout: const Duration(minutes: 3),
          );
          log(
            'custom folder added: error=${cf.state.error != null} folders=${cf.state.folders.length}',
          );
          for (var i = 0; i < 60; i++) {
            await Future<void>.delayed(const Duration(seconds: 2));
            library = await DataRepository.instance.library;
            if (library
                    .getAllBooks()
                    .where((b) => b.title.startsWith('LiveTest'))
                    .length >=
                2) {
              break;
            }
          }
          final found = library
              .getAllBooks()
              .where((b) => b.title.startsWith('LiveTest'))
              .map((b) => '${b.title}:${b.runtimeType}')
              .toList();
          log('user books in library: $found');
          final done = Completer<void>();
          final sw = Stopwatch()..start();
          idx.add(StartIndexing(library, onSettled: done.complete));
          await done.future.timeout(const Duration(minutes: 15));
          log(
            'indexing settled in ${sw.elapsedMilliseconds} ms state=${idx.state.runtimeType}'
            '${idx.state is IndexingComplete ? ' failures=${(idx.state as IndexingComplete).failures.length}' : ''}',
          );
          for (final (word, label, pdf) in [
            ('quokkatxtword', 'txt', false),
            ('quokkapdfword', 'pdf', true),
          ]) {
            final t = await search('user $label', word);
            final s = t.searchBloc.state;
            if (s.results.isEmpty) throw StateError('user $label: 0 hits');
            final r = s.results.first;
            log(
              'user $label hit: isPdf=${r.isPdf} segment=${r.segment} file=${p.basename(r.filePath)}',
            );
            await shot('05_user_${label}_results');
            await openFirstResult();
            if (pdf) {
              await waitFor(
                () => tabs.state.currentTab is PdfBookTab,
                'pdf tab',
              );
              final pt = tabs.state.currentTab! as PdfBookTab;
              // every change of the viewer's state over 6 s (100 ms steps):
              // view size, zoom, the page tops, the matrix's position, the
              // page the controller reports and the tab's page
              String? last;
              final watch = Stopwatch()..start();
              while (watch.elapsedMilliseconds <= 6000) {
                final c = pt.pdfViewerController;
                final String state;
                if (!c.isReady) {
                  state = 'tab page=${pt.pageNumber} viewer ready=false';
                } else {
                  final tops = [
                    for (final l in c.layout.pageLayouts.take(3))
                      l.top.toStringAsFixed(0),
                  ].join('/');
                  state =
                      'tab page=${pt.pageNumber} viewer page=${c.pageNumber}'
                      ' pages=${c.pageCount} view=${c.viewSize.width.toStringAsFixed(0)}'
                      'x${c.viewSize.height.toStringAsFixed(0)}'
                      ' zoom=${c.currentZoom.toStringAsFixed(3)}'
                      ' center=${c.centerPosition.dx.toStringAsFixed(0)},'
                      '${c.centerPosition.dy.toStringAsFixed(0)}'
                      ' pageTops=$tops';
                }
                if (state != last) {
                  log('pdf t=${watch.elapsedMilliseconds}ms $state');
                  last = state;
                }
                await Future<void>.delayed(const Duration(milliseconds: 100));
              }
              for (final line in pdfOpeningTrace) {
                log('pdf-open $line');
              }
              log('pdf opened at page ${pt.pageNumber} (expected 2)');
              if (pt.pageNumber != 2) {
                results['5_user_docs'] = 'FAIL: pdf page ${pt.pageNumber}';
              }
            } else {
              final tt = await waitTextTab();
              log('txt opened at index ${tt.index} (hit segment ${r.segment})');
            }
            await shot('05_user_${label}_opened');
          }
          await closeAll();
        } finally {
          final rm = Completer<String?>();
          final added = cf.state.folders
              .where((f) => p.equals(f.path, dir.path))
              .firstOrNull;
          if (added != null) {
            cf.add(
              RemoveCustomFolder(added, deleteFromDb: true, completer: rm),
            );
            log('custom folder removed: error=${(await rm.future) != null}');
          }
        }
        await Future<void>.delayed(const Duration(seconds: 5));
        library = await DataRepository.instance.library;
        final done2 = Completer<void>();
        idx.add(StartIndexing(library, onSettled: done2.complete));
        await done2.future.timeout(const Duration(minutes: 15));
        final gone = await search('user txt after delete', 'quokkatxtword');
        log(
          'after cleanup: user txt hits=${gone.searchBloc.state.totalResults}',
        );
      });

      // 6. hidden books
      await scenario('6_hidden', () async {
        await closeAll();
        final t = await search('before hide', qPhrase);
        final first = t.searchBloc.state.results.first;
        final book = library.getAllBooks().firstWhere(
          (b) => b.title == first.title,
        );
        final before = t.searchBloc.state.results
            .where((r) => r.title == first.title)
            .length;
        final store = HiddenLibraryStore();
        final orig = store.load();
        try {
          await store.save(
            HiddenLibrarySelection(
              bookKeys: {...orig.bookKeys, PerBookSettings.bookKey(book)},
              categoryPaths: orig.categoryPaths,
            ),
          );
          context.read<LibraryBloc>().add(const HiddenBooksChanged());
          await Future<void>.delayed(const Duration(seconds: 5));
          final t2 = await search('after hide', qPhrase);
          final after = t2.searchBloc.state.results
              .where((r) => r.title == first.title)
              .length;
          log(
            'hidden: hits of that book in first page before=$before after=$after; total ${t.searchBloc.state.totalResults} -> ${t2.searchBloc.state.totalResults}',
          );
          await shot('06_hidden_after');
          if (after != 0) throw StateError('hidden book still has $after hits');
        } finally {
          await store.save(orig);
          context.read<LibraryBloc>().add(const HiddenBooksChanged());
          await Future<void>.delayed(const Duration(seconds: 3));
        }
      });

      // 7. restored tab
      await scenario('7_restore', () async {
        await closeAll();
        await search('restore seed', qWord);
        await openFirstResult();
        final opened = await waitTextTab();
        final json = opened.toJson();
        await closeAll();
        final restored = TextBookTab.fromJson(json);
        nav.add(NavigateToScreen(Screen.reading));
        tabs.add(AddTab(restored));
        final rt = await waitTextTab();
        final st = rt.bloc.state as TextBookLoaded;
        log(
          'restored: index=${rt.index} searchTextLen=${rt.searchText.length} highlightLen=${st.highlightText.length}',
        );
        await shot('07_restored');
      });

      // timings already logged per query (8)
      await closeAll();
      log('RESULTS');
      results.forEach((k, v) => log('  $k: $v'));
      final failed = {
        for (final e in results.entries)
          if (e.value != 'PASS' && !e.value.startsWith('SKIP')) e.key: e.value,
      };
      log('failures: ${failed.length}');
      releaseExit = failed.isEmpty ? 0 : 1;
      // A failed scenario fails the test (and the job), after every scenario ran.
      expect(failed, isEmpty, reason: 'live scenarios failed');
    } finally {
      index.dispose();
      FlutterError.onError = savedOnError;
      ui.PlatformDispatcher.instance.onError = savedPlatformOnError;
      await _log.flush();
      await _log.close();
      // a release build runs this test as its entry point (no test runner to
      // end the process): it ends here, 0 when every scenario passed
      if (kReleaseMode) exit(releaseExit);
    }
  });
}

String _fmtMs(int ms) =>
    ms < 1000 ? '$ms ms' : '${(ms / 60000).toStringAsFixed(2)} min';

/// Logs the library index build: every stage change with the time of the
/// stage before it, lines done / total and lines per second while indexing.
class _IndexMonitor {
  _IndexMonitor(this._log) {
    SeforimBackend.instance.progress.addListener(_on);
  }
  final void Function(String) _log;
  final _stage = Stopwatch();
  final _stages = <String, int>{};
  final _clock = Stopwatch()..start();
  String? _currentKey;
  IndexBuildProgress? _last;
  int _lastLog = 0;

  void _on() {
    final p = SeforimBackend.instance.progress.value;
    if (p != null) _last = p;
    final key = p == null
        ? null
        : '${p.stage.name}${p.message == null ? '' : '(${p.message})'}';
    if (key != _currentKey) {
      if (_currentKey != null) {
        _stages[_currentKey!] =
            (_stages[_currentKey!] ?? 0) + _stage.elapsedMilliseconds;
        _log(
          'index stage $_currentKey done in ${_fmtMs(_stage.elapsedMilliseconds)}',
        );
      }
      if (p != null) _log('index stage $key started');
      _currentKey = key;
      _stage
        ..reset()
        ..start();
    }
    if (p != null && _clock.elapsedMilliseconds - _lastLog >= 30000) {
      _lastLog = _clock.elapsedMilliseconds;
      _log('index progress ${status()}');
    }
  }

  String status() {
    final p = SeforimBackend.instance.progress.value;
    if (p == null) {
      return _last == null
          ? 'index: no build seen'
          : 'index: idle (last ${_last!.stage.name})';
    }
    final s = _stage.elapsedMilliseconds;
    final indexing = p.stage == IndexBuildStage.indexing;
    final rate = indexing && s > 0
        ? ' ${(p.done * 1000 / s).round()} lines/s'
        : '';
    final eta = indexing && p.done > 0 && p.total > p.done
        ? ' eta ${_fmtMs(((p.total - p.done) * s / p.done).round())}'
        : '';
    return 'index: ${p.stage.name} ${p.done}/${p.total}$rate$eta engine=${_fmtMs(p.elapsedMs)} '
        'stage ${_fmtMs(s)}${p.message == null ? '' : ' msg=${p.message}'}';
  }

  void finish() {
    _on();
    if (_last == null) {
      _log('INDEX: no build or update ran (index already current)');
      return;
    }
    final sum = _stages.values.fold<int>(0, (a, b) => a + b);
    _log(
      'INDEX TOTAL ${_fmtMs(sum)} (${_last!.total} lines in the last progress report)',
    );
    _stages.forEach((k, v) => _log('INDEX STAGE $k ${_fmtMs(v)}'));
  }

  void dispose() => SeforimBackend.instance.progress.removeListener(_on);
}

/// A six-page PDF whose second page holds [word] (the user-documents scenario).
List<int> _wordOnPage2Pdf(String word) {
  String stream(String c) => '<< /Length ${c.length} >>\nstream\n$c\nendstream';
  // Page 2 holds the word; pages after it let the viewer scroll page 2 to the
  // top (with two pages both fit a tall window and page 1 reads as current).
  const pages = 6;
  final texts = [for (var i = 1; i <= pages; i++) i == 2 ? word : 'page $i'];
  // objects: 1 catalog, 2 pages, then per page its page and content, then the font
  const font = 3 + 2 * pages;
  final kids = [for (var i = 0; i < pages; i++) '${3 + 2 * i} 0 R'].join(' ');
  final objs = <String>[
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [$kids] /Count $pages >>',
    for (var i = 0; i < pages; i++) ...[
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 $font 0 R >> >> /Contents ${4 + 2 * i} 0 R >>',
      stream('BT /F1 24 Tf 72 700 Td (${texts[i]}) Tj ET'),
    ],
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  ];
  final b = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[];
  for (var i = 0; i < objs.length; i++) {
    offsets.add(b.length);
    b.write('${i + 1} 0 obj\n${objs[i]}\nendobj\n');
  }
  final xref = b.length;
  b.write('xref\n0 ${objs.length + 1}\n0000000000 65535 f \n');
  for (final o in offsets) {
    b.write('${o.toString().padLeft(10, '0')} 00000 n \n');
  }
  b.write(
    'trailer\n<< /Size ${objs.length + 1} /Root 1 0 R >>\nstartxref\n$xref\n%%EOF\n',
  );
  return b.toString().codeUnits;
}
