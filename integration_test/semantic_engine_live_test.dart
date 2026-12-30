// Live semantic search on the engine's Otzaria layer,
// run against the RELEASE build in CI (flutter drive --release). Real library
// (seforim.db), the app's own download of the real model and vector set, then
// the user's flow: semantic search tabs, hybrid and semantic only, a second
// page, and a library line found by its own text. Asserts the results; logs
// counts only (no Hebrew).
// Flutter Driver does not run release builds, so CI builds the app in
// release with this file as its entry point (flutter build <os> --release
// --target ... --dart-define=LIVE_OUT=<dir>) and runs the built executable:
// the test runs inside it, writes LIVE_OUT/semantic_live.log and ends the
// process with 0 (all passed) or 1. Locally: flutter test <this file> -d <os>.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show DebugPrintCallback;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:otzaria/app.dart';
import 'package:otzaria/core/messages/semantic_search_messages.dart';
import 'package:otzaria/core/startup_timeline.dart';
import 'package:otzaria/main.dart' as app;
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:otzaria/search_feedback/search_feedback_service.dart';
import 'package:otzaria/semantic_search/bloc/semantic_results_event.dart';
import 'package:otzaria/semantic_search/bloc/semantic_results_state.dart';
import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:otzaria/semantic_search/models/semantic_result_item.dart';
import 'package:otzaria/semantic_search/repository/semantic_results_source.dart';
import 'package:otzaria/semantic_search/repository/semantic_search_repository.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/semantic_search_tab.dart';

// queries as code points (no Hebrew in the log)
/// Ends the test after a failed search (fail fast).
class _StopAtFailure implements Exception {
  const _StopAtFailure();
}

const _queries = ['הלכות שבת', 'כיבוד אב ואם', 'תשובה ביום הכיפורים'];

const _out = String.fromEnvironment('LIVE_OUT');
IOSink? _file;

void _log(String s) {
  // ignore: avoid_print
  print('[SEMANTIC-LIVE] $s');
  _file?.writeln('${DateTime.now().toIso8601String()} $s');
}

Future<void> _waitFor(
  bool Function() ready,
  String what,
  Duration timeout, {
  String Function()? state,
}) async {
  final c = Stopwatch()..start();
  var lastLog = 0;
  while (!ready()) {
    if (c.elapsed >= timeout) {
      throw TimeoutException(
        'waiting for $what ${state?.call() ?? ''}',
        timeout,
      );
    }
    if (c.elapsedMilliseconds - lastLog >= 60000) {
      lastLog = c.elapsedMilliseconds;
      _log(
        'waiting for $what: ${c.elapsed.inSeconds} s ${state?.call() ?? ''}',
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
}

var _frames = 0;

/// Where the start-up stands: the last start-up phases and marks, and whether
/// frames are being drawn (the App widget appears only in a frame).
String _startup() {
  final t = StartupTimeline.instance.toJson();
  List<Object?> last(String key) {
    final all = (t[key] as List?) ?? const [];
    return [
      for (final e in all.skip(all.length > 4 ? all.length - 4 : 0))
        (e as Map)['name'],
    ];
  }

  final s = SchedulerBinding.instance;
  return 'reveal=${t['revealMs']} phases=${last('phases')} marks=${last('marks')} '
      'frames=$_frames scheduled=${s.hasScheduledFrame} schedulerPhase=${s.schedulerPhase.name}';
}

/// Until GitHub's rate limit resets: the reset time in the failure message
/// (`reset: <DateTime>`, local or UTC) plus a minute, at most an hour; 15 minutes when
/// the message gives none.
Duration _rateLimitWait(String message) {
  final m = RegExp(r'reset: (\d{4}-\d\d-\d\d \d\d:\d\d:\d\d(?:\.\d+)?Z?)')
      .firstMatch(message);
  final reset = m == null ? null : DateTime.tryParse(m.group(1)!);
  if (reset == null) return const Duration(minutes: 15);
  final wait = reset.difference(DateTime.now()) + const Duration(minutes: 1);
  if (wait.isNegative) return const Duration(minutes: 1);
  return wait > const Duration(hours: 1) ? const Duration(hours: 1) : wait;
}

String _plain(String html) => html
    .replaceAll(RegExp(r'<[^>]*>'), '')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&amp;', '&')
    .trim();

void main() {
  // Every frame the app asks for is drawn. The binding's default policy
  // (fadePointers) draws only frames the test pumps: the app's own frames
  // (the bootstrap's setState that builds App, everything after) were
  // skipped, so App never appeared and the window was never revealed
  // (run 50578805101: frames=0 with a frame scheduled, on Linux).
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('semantic search on the engine layer, live', (tester) async {
    final savedOnError = FlutterError.onError;
    // the app's own debugPrint (main silences it in a release build)
    DebugPrintCallback? appDebugPrint;
    final failures = <String>[];
    final testClock = Stopwatch()..start();
    const hardExit = Duration(minutes: 270);
    // kept for the searches after the download
    const searchReserve = Duration(minutes: 40);
    if (_out.isNotEmpty) {
      // a release run must end: an error that escapes the test would hang it;
      // the log still ends with the summary the workflow reads
      Timer(hardExit, () async {
        try {
          _log('failures: 1');
          _log('  error: hard exit after ${hardExit.inMinutes} min');
          await _file?.flush().timeout(const Duration(seconds: 10));
        } catch (_) {
          // the exit below matters more than the log line
        } finally {
          exit(2);
        }
      });
    }
    void check(bool ok, String what) {
      _log('${ok ? 'PASS' : 'FAIL'} $what');
      if (!ok) failures.add(what);
    }

    try {
      if (_out.isNotEmpty) {
        Directory(_out).createSync(recursive: true);
        _file = File('$_out/semantic_live.log').openWrite();
      }
      SchedulerBinding.instance.addPersistentFrameCallback((_) => _frames++);
      app.main(const []);
      // the semantic results' own error lines (an error the bloc shows only
      // as a message) go to the log the workflow prints; set after main's
      // synchronous start, which silences debugPrint in a release build
      final appPrint = appDebugPrint = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null && message.contains('[SemanticResults]')) {
          _log(message);
        }
        appPrint(message, wrapWidth: wrapWidth);
      };
      await _waitFor(
        () => find.byType(App).evaluate().isNotEmpty,
        'app widget',
        const Duration(minutes: 10),
        state: _startup,
      );
      _log('app widget up; ${_startup()}');
      final open = Stopwatch()..start();
      var opened = false;
      Object? openError;
      unawaited(
        SeforimBackend.instance.library().then(
          (_) => opened = true,
          onError: (Object e) {
            openError = e;
            opened = true;
          },
        ),
      );
      await _waitFor(
        () => opened,
        'library index',
        const Duration(minutes: 150),
      );
      if (openError != null) {
        throw StateError('library open failed: $openError');
      }
      _log('library index ready in ${open.elapsed.inSeconds} s');

      // model + vectors through the app's own download (consent as a user gives it)
      final repo = SemanticSearchRepository.instance;
      if (repo.availability.phase.name != 'ready') {
        await SearchFeedbackService.instance.grant();
        final dl = Stopwatch()..start();
        // Linux runners draw in software, over a second a frame, on the thread
        // that also reads the download: no frames until it is done.
        if (Platform.isLinux) {
          binding.framePolicy =
              LiveTestWidgetsFlutterBindingFramePolicy.benchmark;
        }
        // GitHub's unauthenticated API limit is per address, and hosted
        // runners share addresses: a rate-limited download is tried again
        // after the reset GitHub gave, a network failure after a minute, as a
        // user would (at most 3 tries)
        for (var attempt = 1; ; attempt++) {
          var finished = false;
          unawaited(
            repo.enableAndDownload().whenComplete(() => finished = true),
          );
          // each try gets at most 90 minutes and leaves the searches their time
          final left = hardExit - testClock.elapsed - searchReserve;
          final budget = left < const Duration(minutes: 90)
              ? left
              : const Duration(minutes: 90);
          await _waitFor(
            () => finished,
            'semantic download',
            budget.isNegative ? Duration.zero : budget,
            state: () {
              final a = repo.availability;
              final p = a.progress;
              final progress = p == null
                  ? 'none'
                  : '${p.item.name} step ${p.step}/${p.stepCount} ${p.receivedBytes}/${p.totalBytes ?? '?'} bytes'
                        '${p.checking ? ' checking' : ''}${p.staged ? ' staged' : ''}';
              return 'phase=${a.phase.name} progress=$progress failure=${a.failure}';
            },
          );
          await repo.pendingJob;
          final failure = repo.availability.failure;
          final kind = failure?.kind;
          if ((kind != SemanticFailureKind.rateLimited &&
                  kind != SemanticFailureKind.network) ||
              attempt == 3) {
            break;
          }
          // a network failure (a timed-out request) is tried again after a minute
          final wait = kind == SemanticFailureKind.network
              ? const Duration(minutes: 1)
              : _rateLimitWait(failure!.message);
          // the wait, a download and the searches must end before the hard exit
          if (hardExit - testClock.elapsed - searchReserve - wait <
              const Duration(minutes: 20)) {
            _log(
              'semantic download failed (${kind!.name}, try $attempt); no time left to wait ${wait.inMinutes} min',
            );
            break;
          }
          _log(
            'semantic download failed (${kind!.name}, try $attempt): ${failure!.message}; trying again in ${wait.inMinutes} min',
          );
          await Future<void>.delayed(wait);
        }
        if (Platform.isLinux) {
          binding.framePolicy =
              LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
          binding.scheduleForcedFrame();
        }
        _log('semantic data in ${dl.elapsed.inSeconds} s');
      }
      final a = repo.availability;
      _log('semantic availability: phase=${a.phase.name} failure=${a.failure}');
      check(a.phase.name == 'ready', 'semantic data ready');
      if (failures.isNotEmpty) throw const _StopAtFailure();

      final context = tester.element(find.byType(App));
      final tabs = context.read<TabsBloc>();
      final nav = context.read<NavigationBloc>();
      nav.add(NavigateToScreen(Screen.reading));

      // the failure probe runs once in the whole test (its time fits the reserve)
      var probed = false;
      Future<SemanticResultsState> run(
        String label,
        SemanticQueryOptions options,
      ) async {
        final tab = SemanticSearchTab(options: options, runOnFirstShow: true);
        final sw = Stopwatch()..start();
        tabs.add(AddTab(tab));
        await _waitFor(
          () {
            final s = tab.resultsBloc.state.status;
            return s != SemanticResultsStatus.initial &&
                s != SemanticResultsStatus.loading;
          },
          'search $label',
          const Duration(minutes: 5),
          state: () => 'status=${tab.resultsBloc.state.status.name}',
        );
        var s = tab.resultsBloc.state;
        _log(
          '$label: status=${s.status.name} items=${s.items.length} more=${s.morePages} '
          'onlyLexical=${s.onlyLexical} in ${sw.elapsedMilliseconds} ms',
        );
        String page2State() {
          final x = tab.resultsBloc.state;
          return 'status=${x.status.name} loadingMore=${x.isLoadingMore} items=${x.items.length} '
              'more=${x.morePages} message=${x.message}';
        }

        // one Load More, by the request's own transitions: taken
        // (loadingMore), then ended with a settled state (the next page, an
        // empty page, a message, or a search refreshed from the start)
        Future<void> loadMore() async {
          var taken = false;
          var ended = false;
          final sub = tab.resultsBloc.stream.listen((x) {
            if (x.isLoadingMore) {
              taken = true;
            } else if (taken &&
                x.status != SemanticResultsStatus.loading &&
                x.status != SemanticResultsStatus.initial) {
              ended = true;
            }
          });
          try {
            tab.resultsBloc.add(const SemanticMoreResultsRequested());
            await _waitFor(
              () => taken,
              'page 2 of $label to start',
              const Duration(seconds: 30),
              state: page2State,
            );
            await _waitFor(
              () => ended,
              'page 2 of $label',
              const Duration(minutes: 3),
              state: page2State,
            );
          } finally {
            await sub.cancel();
          }
        }

        if (s.status == SemanticResultsStatus.loaded && s.morePages) {
          final first = s.items.length;
          final page2 = Stopwatch()..start();
          await loadMore();
          s = tab.resultsBloc.state;
          _log(
            '$label page 2: ${page2State()} in ${page2.elapsedMilliseconds} ms',
          );
          // a fresh search has no reason to restart its engine session or
          // change mode on its first Load More: a refresh is a failure
          check(
            s.message != SemanticSearchMessages.resultsRefreshed,
            '$label: page 2 without a refresh',
          );
          check(s.message == null, '$label: page 2 without a failure');
          if (s.message != null &&
              s.message != SemanticSearchMessages.resultsRefreshed &&
              !probed) {
            probed = true;
            // a second look beside the bloc's own error line (logged through
            // debugPrint): the same request again (page 1, then page 2 as the
            // bloc asked) on a fresh source; once per test, 2 min a page
            final probe = EngineSemanticResultsSource(repo);
            final limit = tab.resultsBloc.pageSize;
            try {
              for (final offset in [0, first]) {
                final page = await probe
                    .fetch(options, offset: offset, limit: limit)
                    .timeout(const Duration(minutes: 2));
                _log(
                  '$label probe offset $offset: items=${page?.items.length} more=${page?.hasMore} '
                  'restarted=${page?.sessionRestarted} mode=${page?.executedMode}',
                );
              }
            } catch (e, st) {
              _log('$label probe threw: $e\n$st');
            } finally {
              probe.cancel();
            }
          }
          final ids = s.items.map((i) => i.id).toSet();
          check(
            ids.length == s.items.length,
            '$label: page 2 repeats no result',
          );
          if (s.items.length == first && !s.morePages && s.message == null) {
            // the bloc's own rule: an empty page ends the list
            _log('$label: page 2 was empty (no more results)');
          } else {
            check(s.items.length > first, '$label: page 2 has results');
          }
        }
        return s;
      }

      // fail fast: the leg stops after the checks of the first search with a
      // failed check (its own checks and diagnostics are logged first); the
      // waits above are far over the times seen (search 5-10 s, page 2 1-8 s,
      // runs 50590357437 and 50599983881)
      void stopIfFailed() {
        if (failures.isNotEmpty) throw const _StopAtFailure();
      }

      SemanticResultItem? sample;
      for (final (i, q) in _queries.indexed) {
        final hybrid = await run('hybrid $i', SemanticQueryOptions(query: q));
        check(
          hybrid.status == SemanticResultsStatus.loaded,
          'hybrid $i loaded',
        );
        check(hybrid.items.isNotEmpty, 'hybrid $i has results');
        check(!hybrid.onlyLexical, 'hybrid $i ran the semantic side');
        check(
          hybrid.items.any((r) => r.semanticScore != null),
          'hybrid $i has semantic hits',
        );
        check(
          hybrid.items.every((r) => r.title.isNotEmpty),
          'hybrid $i results have titles',
        );
        stopIfFailed();
        final semantic = await run(
          'semantic-only $i',
          SemanticQueryOptions(query: q, includeLexical: false),
        );
        check(
          semantic.status == SemanticResultsStatus.loaded,
          'semantic-only $i loaded',
        );
        check(semantic.items.isNotEmpty, 'semantic-only $i has results');
        check(
          semantic.items.every((r) => r.semanticScore != null),
          'semantic-only $i: every hit is semantic',
        );
        stopIfFailed();
        sample ??= semantic.items.firstWhere(
          (r) => _plain(r.snippetHtml).length >= 40,
          orElse: () => semantic.items.first,
        );
      }

      // a library line finds itself by meaning (its own text as the query)
      final line = sample;
      if (line != null) {
        final text = _plain(line.snippetHtml);
        final query = text.length > 200 ? text.substring(0, 200) : text;
        final self = await run(
          'self',
          SemanticQueryOptions(query: query, includeLexical: false),
        );
        final at = self.items.indexWhere(
          (r) => r.id == line.id || r.merged.any((m) => m.id == line.id),
        );
        _log(
          'self: line found at ${at < 0 ? 'none' : at + 1} of ${self.items.length}',
        );
        check(
          at >= 0 && at < 10,
          'a line finds itself in the top 10 (semantic only)',
        );
        stopIfFailed();
        final hybrid = await run(
          'self hybrid',
          SemanticQueryOptions(query: query),
        );
        final h = hybrid.items.indexWhere(
          (r) => r.id == line.id || r.merged.any((m) => m.id == line.id),
        );
        check(h >= 0 && h < 10, 'a line finds itself in the top 10 (hybrid)');
      } else {
        check(false, 'a sample line for the self search');
      }
    } on _StopAtFailure {
      _log('stopped at the first failure');
    } catch (e, st) {
      failures.add('error: $e');
      _log('ERROR $e\n$st');
    } finally {
      FlutterError.onError = savedOnError;
      if (appDebugPrint != null) debugPrint = appDebugPrint;
    }
    _log('failures: ${failures.length}');
    for (final f in failures) {
      _log('  $f');
    }
    if (_out.isNotEmpty) {
      // the release build runs this file as the app: end the process with the result
      await _file?.flush();
      await _file?.close();
      exit(failures.isEmpty ? 0 : 1);
    }
    expect(failures, isEmpty);
  }, timeout: Timeout.none);
}
