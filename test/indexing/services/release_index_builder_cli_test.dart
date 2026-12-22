import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/indexing/services/release_index_builder_cli.dart';
import 'package:path/path.dart' as p;
import 'package:seforim_search/seforim_search.dart';

void main() {
  late StringBuffer out;
  late StringBuffer err;
  late Directory tmp;

  setUp(() {
    out = StringBuffer();
    err = StringBuffer();
    tmp = Directory.systemTemp.createTempSync('release_index_cli');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('missing arguments are a usage error', () async {
    final code = await ReleaseIndexBuilderCli.run(
      ['--library', 'x'],
      out: out,
      err: err,
    );
    expect(code, ReleaseIndexBuilderCliExitCode.usageError);
    expect(err.toString(), isNotEmpty);
  });

  test('--help prints usage and succeeds', () async {
    final code = await ReleaseIndexBuilderCli.run(
      ['--help'],
      out: out,
      err: err,
    );
    expect(code, ReleaseIndexBuilderCliExitCode.success);
    expect(out.toString(), contains('build-release-index'));
  });

  test('a failed build exits 1', () async {
    final code = await ReleaseIndexBuilderCli.run(
      ['--library=a', '--index=b', '--data=c'],
      out: out,
      err: err,
      build: (config, log) async => throw StateError('boom'),
    );
    expect(code, ReleaseIndexBuilderCliExitCode.buildFailed);
    expect(err.toString(), contains('boom'));
  });

  test('the build gets absolute paths and succeeds', () async {
    ReleaseIndexBuilderConfig? seen;
    final code = await ReleaseIndexBuilderCli.run(
      ['--library', 'a', '--index', 'b', '--data', 'c'],
      out: out,
      err: err,
      build: (config, log) async => seen = config,
    );
    expect(code, ReleaseIndexBuilderCliExitCode.success);
    expect(p.isAbsolute(seen!.indexPath), isTrue);
  });

  test('index meta carries the engine format and schema', () {
    ReleaseIndexBuilderCli.writeIndexMeta(tmp.path);
    final meta = jsonDecode(
      File(
        p.join(tmp.path, ReleaseIndexBuilderCli.indexMetaFileName),
      ).readAsStringSync(),
    );
    expect(meta, {'format': indexFormat, 'schema_version': indexSchemaVersion});
  });

  test('an empty library index is rejected', () {
    expect(
      () => ReleaseIndexBuilderCli.verifyReleaseIndex(tmp.path),
      throwsStateError,
    );
  });

  group('line-count completeness', () {
    test('equal counts pass', () {
      ReleaseIndexBuilderCli.checkLineCounts(
        expected: 10,
        indexed: 10,
        payload: '{"lines":10,"db":"x"}',
      );
    });
    test('fewer indexed lines fail', () {
      expect(
        () => ReleaseIndexBuilderCli.checkLineCounts(
          expected: 10,
          indexed: 9,
          payload: '{"lines":10}',
        ),
        throwsStateError,
      );
    });
    test('a build that fed fewer lines fails', () {
      expect(
        () => ReleaseIndexBuilderCli.checkLineCounts(
          expected: 10,
          indexed: 10,
          payload: '{"lines":9}',
        ),
        throwsStateError,
      );
    });
    test('no payload or an empty catalogue fails', () {
      expect(
        () => ReleaseIndexBuilderCli.checkLineCounts(
          expected: 10,
          indexed: 10,
          payload: null,
        ),
        throwsStateError,
      );
      expect(
        () => ReleaseIndexBuilderCli.checkLineCounts(
          expected: 0,
          indexed: 0,
          payload: '{"lines":0}',
        ),
        throwsStateError,
      );
    });
  });
}
