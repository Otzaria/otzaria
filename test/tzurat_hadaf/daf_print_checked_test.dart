import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/printing/pdf_export_cancellation.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_coverage.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_print.dart';
import 'package:otzaria/tzurat_hadaf/view/talmud_daf_strategy.dart';

class _FakeRepository {
  int users = 0;
}

void main() {
  late _FakeRepository repository;
  late DafPrintPdfCache cache;
  late int builds;
  late int checks;
  late BookProtection Function(int check) protectionAt;

  setUp(() {
    repository = _FakeRepository();
    cache = DafPrintPdfCache();
    builds = 0;
    checks = 0;
    protectionAt = (_) => BookProtection.none;
  });

  Future<Uint8List> request({
    Object key = 'a4',
    bool Function()? isCancelled,
  }) => dafPrintPdfChecked<_FakeRepository>(
    acquire: () async {
      repository.users++;
      return repository;
    },
    release: (r) async => r.users--,
    check: (_) async {
      final policy = DafOutputPolicy(
        const DafSourceCoverage({}),
        resolve: (_) async => BookProtection.none,
      );
      policy.protection = protectionAt(checks++);
      return policy;
    },
    shown: BookProtection.none,
    cache: cache,
    key: key,
    captureValidity: () async => () {},
    isCancelled: isCancelled,
    build: (_, checked) async {
      builds++;
      return Uint8List.fromList([builds]);
    },
  );

  test(
    'a second request with the same settings reuses the PDF and rechecks',
    () async {
      final first = await request();
      final second = await request();
      expect(second, same(first));
      expect(builds, 1);
      expect(checks, 4);
      expect(repository.users, 0);

      await request(key: 'a5');
      expect(builds, 2);
    },
  );

  test('protection changing during generation fails and releases', () async {
    protectionAt = (check) =>
        check == 0 ? BookProtection.none : const BookProtection(level: 2);
    await expectLater(request(), throwsStateError);
    expect(repository.users, 0);
  });

  test('a stricter source than the screen showed blocks the PDF', () async {
    protectionAt = (_) => const BookProtection(level: 2);
    await expectLater(request(), throwsStateError);
    expect(builds, 0);
    expect(repository.users, 0);
  });

  test('a cached PDF is not reused once protection changes', () async {
    await request();
    protectionAt = (_) => const BookProtection(level: 1, bannerText: 'credit');
    await request();
    expect(builds, 2);
  });

  test(
    'cancellation during preflight releases the source without building',
    () async {
      await expectLater(
        request(isCancelled: () => checks > 0),
        throwsA(isA<PdfExportCancelledException>()),
      );
      expect(repository.users, 0);
      expect(builds, 0);
      expect(checks, 1);
    },
  );
}
