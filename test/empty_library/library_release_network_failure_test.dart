import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/core/foreground_work.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/empty_library/bloc/empty_library_bloc.dart';
import 'package:otzaria/empty_library/bloc/empty_library_event.dart';
import 'package:otzaria/empty_library/bloc/empty_library_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:path/path.dart' as p;
import 'package:seforim_library_updater/seforim_library_updater.dart';

import '../test_helpers/memory_cache_provider.dart';
import 'library_release_test_support.dart';

final _releaseUri = Uri.parse(
  'https://api.github.com/repos/Otzaria/SeforimLibrary/releases/latest',
);
final _databaseUri = Uri.parse(
  'https://example.com/releases/seforim.db.zst',
);
const _lookupError = SocketException(
  "Failed host lookup: 'api.github.com'",
  osError: OSError('No such host is known', 11001),
);
final _lookupStack = StackTrace.fromString(
  'release lookup fixture (issue 4941)',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final realTemp = Directory.systemTemp;
  late Directory temp;
  late String target;
  late List<EmptyLibraryBloc> blocs;
  late List<(String, Object, StackTrace)> logs;

  setUp(() async {
    temp = await realTemp.createTemp('otzaria-release-network-');
    IOOverrides.global = _TempOverrides(temp);
    EmptyLibraryBloc.tempRootOverride = temp.path;
    target = p.join(temp.path, 'chosen-library');
    blocs = [];
    logs = [];
    await Settings.init(cacheProvider: MemoryCacheProvider());
    await Settings.setValue<String>(SettingsRepository.keyLibraryPath, '');
  });

  tearDown(() async {
    for (final bloc in blocs) {
      await bloc.close();
    }
    EmptyLibraryBloc.tempRootOverride = null;
    IOOverrides.global = null;
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  EmptyLibraryBloc createBloc(http.Client client) {
    final bloc = EmptyLibraryBloc(
      httpClient: client,
      defaultLibraryPathOverride: p.join(temp.path, 'default-library'),
      downloadSpaceChecker: (_) async => null,
      extractCompressedDatabase: copyAsExtracted,
      extractTarArchive: ignoreTarArchive,
      verifyDatabase: verifyFixtureDatabase,
      foregroundWork: ForegroundWork(isAndroid: false),
      logError: (title, error, stack) => logs.add((title, error, stack)),
    );
    blocs.add(bloc);
    return bloc;
  }

  Future<EmptyLibraryError> downloadFailure(EmptyLibraryBloc bloc) {
    final failed = bloc.stream
        .where((state) => state is EmptyLibraryError)
        .cast<EmptyLibraryError>()
        .first;
    bloc.add(DownloadLibraryRequested(targetPath: target));
    return failed.timeout(const Duration(seconds: 10));
  }

  for (final failure in <String, Object>{
    'DNS SocketException': _lookupError,
    'HTTP ClientException': http.ClientException(
      _lookupError.toString(),
      _releaseUri,
    ),
  }.entries) {
    test(
      '${failure.key} before metadata gives a retryable message and logs details',
      () async {
        final requests = <Uri>[];
        final bloc = createBloc(
          MockClient((request) async {
            requests.add(request.url);
            Error.throwWithStackTrace(failure.value, _lookupStack);
          }),
        );
        final states = <EmptyLibraryState>[];
        final subscription = bloc.stream.listen(states.add);
        addTearDown(subscription.cancel);

        final failed = await downloadFailure(bloc);

        expect(
          failed.errorMessage,
          LibraryMessages.invalidLibraryReleaseResponse,
        );
        expect(failed.isLoading, isFalse);
        expect(failed.errorMessage, isNot(contains('SocketException')));
        expect(failed.errorMessage, isNot(contains('11001')));
        expect(
          failed.errorMessage,
          isNot(contains(LibraryMessages.downloadPausedResumable)),
        );
        expect(states.whereType<EmptyLibraryLoading>(), hasLength(1));
        expect(requests, [_releaseUri]);
        // The operation lock may create the target directory before networking.
        expect(
          File(p.join(target, DatabaseConstants.databaseFileName)).existsSync(),
          isFalse,
        );
        expect(logs, hasLength(1));
        expect(logs.single.$1, 'Library Download Error');
        expect(logs.single.$2.toString(), failure.value.toString());
        expect(logs.single.$3.toString(), _lookupStack.toString());
      },
    );
  }

  test(
    'untrusted TLS certificate gives the certificate message (issue 5938)',
    () async {
      const certificateError = HandshakeException(
        'Handshake error in client',
        OSError(
          'CERTIFICATE_VERIFY_FAILED: unable to get local issuer certificate',
        ),
      );
      final bloc = createBloc(MockClient((_) async => throw certificateError));

      final failed = await downloadFailure(bloc);

      expect(
        failed.errorMessage,
        LibraryMessages.libraryDownloadCertificateRejected,
      );
      expect(failed.errorMessage, isNot(contains('CERTIFICATE_VERIFY_FAILED')));
      expect(logs.single.$2, same(certificateError));
    },
  );

  test(
    'expired TLS certificate points to the clock and the filter certificate '
    '(issue 7908)',
    () async {
      const certificateError = HandshakeException(
        'Handshake error in client',
        OSError(
          'CERTIFICATE_VERIFY_FAILED: certificate has expired'
          '(../../../flutter/third_party/boringssl/src/ssl/handshake.cc:320)',
        ),
      );
      final bloc = createBloc(MockClient((_) async => throw certificateError));

      final failed = await downloadFailure(bloc);

      expect(
        failed.errorMessage,
        LibraryMessages.libraryDownloadCertificateExpired,
      );
      expect(failed.errorMessage, isNot(contains('CERTIFICATE_VERIFY_FAILED')));
    },
  );

  test('a certificate failure wrapped by the download retry is recognized', () {
    const certificateError = HandshakeException(
      'Handshake error in client',
      OSError(
        'CERTIFICATE_VERIFY_FAILED: unable to get local issuer certificate',
      ),
    );
    expect(
      EmptyLibraryBloc.isCertificateRejected(
        const PatchNetworkException(certificateError),
      ),
      isTrue,
    );
    expect(
      EmptyLibraryBloc.isCertificateRejected(
        const PatchNetworkException(
          HandshakeException('Connection terminated during handshake'),
        ),
      ),
      isFalse,
    );
  });

  test('other TLS handshake failures keep the generic message', () async {
    final bloc = createBloc(
      MockClient(
        (_) async => throw const HandshakeException(
          'Connection terminated during handshake',
        ),
      ),
    );

    final failed = await downloadFailure(bloc);

    expect(failed.errorMessage, LibraryMessages.libraryDownloadFailed);
  });

  test(
    'retry in the same bloc clears the error and installs at the chosen path',
    () async {
      var releaseRequests = 0;
      final inner = fakeLibraryReleaseClient(() => 'retried-db');
      addTearDown(inner.close);
      final bloc = createBloc(
        MockClient((request) async {
          if (request.url == _releaseUri && ++releaseRequests == 1) {
            Error.throwWithStackTrace(_lookupError, _lookupStack);
          }
          return http.Response.fromStream(
            await inner.send(
              http.Request(request.method, request.url)
                ..headers.addAll(request.headers),
            ),
          );
        }),
      );
      final failed = await downloadFailure(bloc);
      expect(
        failed.errorMessage,
        LibraryMessages.invalidLibraryReleaseResponse,
      );

      final retryStates = <EmptyLibraryState>[];
      final subscription = bloc.stream.listen(retryStates.add);
      addTearDown(subscription.cancel);
      final completed = bloc.stream.firstWhere(
        (state) =>
            state is EmptyLibraryDirectorySelected ||
            state is EmptyLibraryError,
      );
      bloc.add(DownloadLibraryRequested(targetPath: target));
      final selected = await completed.timeout(const Duration(seconds: 10));

      expect(selected, isA<EmptyLibraryDirectorySelected>());
      expect(selected.selectedPath, target);
      expect(selected.errorMessage, isNull);
      expect(releaseRequests, 2);
      expect(retryStates.whereType<EmptyLibraryLoading>(), hasLength(1));
      expect(retryStates.whereType<EmptyLibraryError>(), isEmpty);
      expect(
        await File(p.join(target, DatabaseConstants.databaseFileName))
            .readAsString(),
        'retried-db',
      );
      expect(
        Settings.getValue<String>(SettingsRepository.keyLibraryPath),
        target,
      );
      expect(
        File(
          p.join(
            temp.path,
            'default-library',
            DatabaseConstants.databaseFileName,
          ),
        ).existsSync(),
        isFalse,
      );
      expect(logs, hasLength(1));
    },
  );

  for (final status in [403, 429]) {
    test('metadata HTTP $status keeps details in the diagnostic log', () async {
      final bloc = createBloc(
        MockClient((_) async => http.Response('denied', status)),
      );

      final failed = await downloadFailure(bloc);

      expect(failed.errorMessage, LibraryMessages.libraryDownloadFailed);
      expect(failed.errorMessage, isNot(contains('$status')));
      expect(logs.single.$2.toString(), contains('$status'));
    });
  }

  test('HTML metadata logs the page title and server (issue 6010)', () async {
    final bloc = createBloc(
      MockClient(
        (_) async => http.Response(
          '<html>\n<head><TITLE> Site blocked </TITLE></head></html>',
          200,
          headers: {'content-type': 'text/html', 'server': 'filter-proxy'},
        ),
      ),
    );

    final failed = await downloadFailure(bloc);

    expect(failed.errorMessage, LibraryMessages.invalidLibraryReleaseResponse);
    final logged = logs.single.$2.toString();
    expect(logged, contains('title: Site blocked'));
    expect(logged, contains('Server: filter-proxy'));
    expect(logged, contains('Content-Type: text/html'));
  });

  test(
    'malformed metadata JSON details stay out of the user message',
    () async {
      final bloc = createBloc(
        MockClient((_) async => http.Response('{"assets":', 200)),
      );

      final failed = await downloadFailure(bloc);

      expect(failed.errorMessage, LibraryMessages.libraryDownloadFailed);
      expect(failed.errorMessage, isNot(contains('FormatException')));
      expect(logs.single.$2, isA<FormatException>());
    },
  );

  test('non-object metadata JSON does not expose exception text', () async {
    final bloc = createBloc(MockClient((_) async => http.Response('[]', 200)));

    final failed = await downloadFailure(bloc);

    expect(failed.errorMessage, LibraryMessages.libraryDownloadFailed);
    expect(failed.errorMessage, isNot(contains('מבנה תשובת GitHub')));
  });

  test(
    'a payload host lookup failure is not reported as a metadata failure',
    () async {
      final inner = fakeLibraryReleaseClient(() => 'new-db');
      addTearDown(inner.close);
      final requests = <(String, Uri)>[];
      final payloadError = http.ClientException(
        "Failed host lookup: 'example.com'",
        _databaseUri,
      );
      final bloc = createBloc(
        MockClient((request) async {
          requests.add((request.method, request.url));
          if (request.url == _databaseUri) throw payloadError;
          return http.Response.fromStream(
            await inner.send(
              http.Request(request.method, request.url)
                ..headers.addAll(request.headers),
            ),
          );
        }),
      );

      final failed = await downloadFailure(bloc);

      expect(requests, contains(('HEAD', _databaseUri)));
      expect(failed.errorMessage, LibraryMessages.libraryDownloadFailed);
      expect(failed.errorMessage, isNot(contains('example.com')));
      expect(
        failed.errorMessage,
        isNot(LibraryMessages.invalidLibraryReleaseResponse),
      );
      expect(
        failed.errorMessage,
        isNot(contains(LibraryMessages.downloadPausedResumable)),
      );
      expect(logs.single.$2, same(payloadError));
    },
  );

  test(
    'payload HTTP failure after metadata and HEAD keeps its diagnosis',
    () async {
      final inner = fakeLibraryReleaseClient(() => 'new-db');
      addTearDown(inner.close);
      final requests = <(String, Uri)>[];
      final bloc = createBloc(
        MockClient((request) async {
          requests.add((request.method, request.url));
          if (request.url == _databaseUri && request.method == 'GET') {
            return http.Response('forbidden payload', 403);
          }
          return http.Response.fromStream(
            await inner.send(
              http.Request(request.method, request.url)
                ..headers.addAll(request.headers),
            ),
          );
        }),
      );

      final failed = await downloadFailure(bloc);

      expect(requests, contains(('HEAD', _databaseUri)));
      expect(requests, contains(('GET', _databaseUri)));
      expect(failed.errorMessage, LibraryMessages.libraryDownloadFailed);
      expect(failed.errorMessage, isNot(contains('403')));
      expect(
        failed.errorMessage,
        isNot(LibraryMessages.invalidLibraryReleaseResponse),
      );
      expect(
        failed.errorMessage,
        isNot(contains(LibraryMessages.downloadPausedResumable)),
      );
      expect(
        File(p.join(target, DatabaseConstants.databaseFileName)).existsSync(),
        isFalse,
      );
    },
  );

  test('file-system failure details stay out of the user message', () async {
    const diskFailure = FileSystemException(
      'write failed',
      '/private/library/seforim.db',
      OSError('private filesystem detail', -99),
    );
    final bloc = createBloc(MockClient((_) async => throw diskFailure));

    final failed = await downloadFailure(bloc);

    expect(failed.errorMessage, LibraryMessages.libraryDownloadFailed);
    expect(failed.errorMessage, isNot(contains('/private/library')));
    expect(failed.errorMessage, isNot(contains('private filesystem detail')));
    expect(logs.single.$2, same(diskFailure));
  });

  test(
    'disk-full failure keeps its specific user message without details',
    () async {
      const diskFailure = FileSystemException(
        'write failed',
        '/private/library/seforim.db',
        OSError('disk full', 28),
      );
      final bloc = createBloc(MockClient((_) async => throw diskFailure));

      final failed = await downloadFailure(bloc);

      expect(failed.errorMessage, LibraryMessages.libraryDownloadDiskFull);
      expect(failed.errorMessage, isNot(contains('/private/library')));
      expect(failed.errorMessage, isNot(contains('disk full')));
      expect(logs.single.$2, same(diskFailure));
    },
  );
}

final class _TempOverrides extends IOOverrides {
  _TempOverrides(this.root);
  final Directory root;

  @override
  Directory getSystemTempDirectory() => root;
}
