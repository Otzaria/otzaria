import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_data_updater.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_coverage.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';

void main() {
  late Directory directory;
  late File installed;
  final bytes = utf8.encode('verified release database fixture');
  final digest = sha256.convert(bytes).toString();
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('daf-updater-');
    installed = File('${directory.path}/tzurat_hadaf.db');
    await installed.writeAsString('previous database');
    TalmudDafRepository.debugApprovedCoverage = {
      digest: const DafSourceCoverage({}),
    };
  });
  tearDown(() async {
    TalmudDafRepository.debugApprovedCoverage = null;
    await directory.delete(recursive: true);
  });

  String release({String? checksum, bool withAsset = true}) => jsonEncode({
    'tag_name': 'v1',
    'assets': [
      if (withAsset)
        {
          'name': 'tzurat_hadaf.db',
          'size': bytes.length,
          'digest': checksum ?? 'sha256:$digest',
          'browser_download_url': 'https://github.com/Otzaria/tzurat_hadaf/releases/download/v1/tzurat_hadaf.db',
        },
    ],
  });

  DafDataUpdater updater({
    int status = 200,
    String? body,
    bool corrupt = false,
    Future<void> Function(String)? validate,
  }) => DafDataUpdater(
    destination: () async => installed.path,
    clientFactory: () => MockClient((request) async {
      expect(request.url.toString(), DafDataUpdater.latestReleaseApi);
      return http.Response(body ?? release(), status);
    }),
    validate: validate ?? (_) async {},
    download:
        ({
          required url,
          required destPath,
          required resumeIdentity,
          expectedSize,
          expectedSha256,
          onProgress,
          isCancelled,
          onWaitingForWifi,
        }) async {
          expect(expectedSize, bytes.length);
          expect(expectedSha256, digest);
          await File(destPath).writeAsBytes(corrupt ? [1, 2, 3] : bytes);
        },
  );

  test(
    'no approved asset skips destination, client and status callbacks',
    () async {
      TalmudDafRepository.debugApprovedCoverage = null;
      final disabledUpdater = DafDataUpdater(
        destination: () async =>
            throw StateError('destination must not be read'),
        clientFactory: () => throw StateError('client must not be created'),
        download: updater().download,
      );
      expect(
        await disabledUpdater.ensureLatest(
          onPhase: (_) => fail('no update phase with empty approval list'),
        ),
        DafDataUpdateResult.disabled,
      );
    },
  );

  test(
    'a release checksum outside the approval list is not downloaded',
    () async {
      TalmudDafRepository.debugApprovedCoverage = {
        sha256.convert([0]).toString(): const DafSourceCoverage({}),
      };
      expect(
        await updater().ensureLatest(),
        DafDataUpdateResult.unapprovedAsset,
      );
      expect(await installed.readAsString(), 'previous database');
      expect(await File('${installed.path}.download').exists(), isFalse);
    },
  );

  test(
    '404 explicitly reports unpublished data and retains installed file',
    () async {
      expect(
        await updater(status: 404).ensureLatest(),
        DafDataUpdateResult.noRelease,
      );
      expect(await installed.readAsString(), 'previous database');
    },
  );
  test('release without the named asset keeps installed file', () async {
    expect(
      await updater(body: release(withAsset: false)).ensureLatest(),
      DafDataUpdateResult.noAsset,
    );
    expect(await installed.readAsString(), 'previous database');
  });
  test('missing digest is never silently accepted', () async {
    expect(
      await updater(body: release(checksum: '')).ensureLatest(),
      DafDataUpdateResult.unverifiedAsset,
    );
    expect(await installed.readAsString(), 'previous database');
  });
  test('corrupt download cannot replace the installed database', () async {
    await expectLater(
      updater(corrupt: true).ensureLatest(),
      throwsFormatException,
    );
    expect(await installed.readAsString(), 'previous database');
  });
  test('unsupported schema preserves the installed database', () async {
    await expectLater(
      updater(
        validate: (_) async {
          throw const FormatException('unsupported schema');
        },
      ).ensureLatest(),
      throwsFormatException,
    );
    expect(await installed.readAsString(), 'previous database');
  });
  test(
    'cancellation after validation retains the installed database',
    () async {
      var cancelled = false;
      expect(
        await updater(
          validate: (_) async {
            cancelled = true;
          },
        ).ensureLatest(
          isCancelled: () => cancelled,
        ),
        DafDataUpdateResult.cancelled,
      );
      expect(await installed.readAsString(), 'previous database');
    },
  );
  test(
    'validated data is published and identical installed data is reused',
    () async {
      var checked = false;
      expect(
        await updater(
          validate: (path) async {
            expect(await File(path).readAsBytes(), bytes);
            expect(await installed.readAsString(), 'previous database');
            checked = true;
          },
        ).ensureLatest(),
        DafDataUpdateResult.updated,
      );
      expect(checked, isTrue);
      expect(await installed.readAsBytes(), bytes);
      expect(await updater().ensureLatest(), DafDataUpdateResult.current);
    },
  );
}
