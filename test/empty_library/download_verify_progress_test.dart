import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/empty_library/bloc/empty_library_bloc.dart';
import 'package:otzaria/empty_library/bloc/empty_library_event.dart';
import 'package:otzaria/empty_library/bloc/empty_library_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';

import '../test_helpers/memory_cache_provider.dart';
import 'library_release_test_support.dart';

/// #8508: אחרי חלק גדול של ארכיון מפוצל (part-000, ~2GB) הטווחים מצורפים
/// ונבדק ה-sha256 של החלק. בשלב הזה הפס עמד והזמן הנותר היה קפוא, בלי שום
/// סימן שמשהו קורה. כאן החלק הראשון גדול מסף ההורדה בטווחים (64MB), כדי
/// שיעבור את אותו צירוף ואימות כמו באמת.
void main() {
  final realTemp = Directory.systemTemp;
  late Directory temp;
  setUp(() {
    temp = realTemp.createTempSync('otzaria-verify-progress-');
    EmptyLibraryBloc.tempRootOverride = temp.path;
    // כשהספרייה על אותו כונן, קובצי ההורדה (ונעילותיהם) נכתבים ל-systemTemp
    // בשם קבוע, המשותף לכל תהליכי הבדיקות. כאן ה-temp פרטי לבדיקה.
    IOOverrides.global = _TempOverrides(temp);
  });
  tearDown(() async {
    IOOverrides.global = null;
    EmptyLibraryBloc.tempRootOverride = null;
    try {
      await temp.delete(recursive: true);
    } catch (_) {}
  });

  test('אימות חלק אחרי הורדתו מוצג כ"מאמת את הקובץ…" (Refs #8508)', () async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    await Settings.setValue<String>(SettingsRepository.keyLibraryPath, '');
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryFolderName,
      '',
    );

    const name = 'seforim-schema7.db.zst';
    final part0 = Uint8List((64 << 20) + 4096);
    for (var i = 0; i < part0.length; i += 4096) {
      part0[i] = i ~/ 4096 & 0xff;
    }
    final part1 = Uint8List.fromList(utf8.encode('second-part'));
    final parts = [part0, part1];
    final whole = [...part0, ...part1];
    String partName(int i) => '$name.part-00$i';
    String partUrl(int i) => 'https://example.com/v44/part$i';
    final manifest = jsonEncode({
      'schemaVersion': 1,
      'archive': name,
      'size': whole.length,
      'sha256': sha256.convert(whole).toString(),
      'parts': [
        for (var i = 0; i < parts.length; i++)
          {
            'name': partName(i),
            'size': parts[i].length,
            'sha256': sha256.convert(parts[i]).toString(),
          },
      ],
    });

    final client = MockClient((request) async {
      final url = request.url.toString();
      if (request.url.path.endsWith('/SeforimLibrary/releases/latest')) {
        return http.Response(
          jsonEncode({
            'tag_name': 'v44',
            'assets': [
              {
                'name': '$name.manifest.json',
                'browser_download_url': 'https://example.com/v44/manifest',
                'size': manifest.length,
              },
              for (var i = 0; i < parts.length; i++)
                {
                  'name': partName(i),
                  'browser_download_url': partUrl(i),
                  'size': parts[i].length,
                },
            ],
          }),
          200,
        );
      }
      if (url == 'https://example.com/v44/manifest') {
        return http.Response(manifest, 200);
      }
      for (var i = 0; i < parts.length; i++) {
        if (url != partUrl(i)) continue;
        final bytes = parts[i];
        const headers = {'etag': '"v44"', 'accept-ranges': 'bytes'};
        final range = RegExp(
          r'bytes=(\d+)-(\d*)',
        ).firstMatch(request.headers['range'] ?? '');
        if (request.method == 'HEAD' || range == null) {
          return http.Response.bytes(
            request.method == 'HEAD' ? const [] : bytes,
            200,
            headers: {...headers, 'content-length': '${bytes.length}'},
          );
        }
        final start = int.parse(range.group(1)!);
        final end = range.group(2)!.isEmpty
            ? bytes.length - 1
            : int.parse(range.group(2)!);
        return http.Response.bytes(
          bytes.sublist(start, end + 1),
          206,
          headers: {
            ...headers,
            'content-range': 'bytes $start-$end/${bytes.length}',
          },
        );
      }
      if (request.url.host == 'github.com') {
        return http.Response.bytes(utf8.encode('other'), 200);
      }
      return http.Response('not found', 404);
    });

    final libraryDir = await temp.createTemp('library-');
    final bloc = EmptyLibraryBloc(
      verifyDatabase: verifyFixtureDatabase,
      httpClient: client,
      downloadSpaceChecker: (_) async => null,
      defaultLibraryPathOverride: libraryDir.path,
      extractCompressedDatabase:
          (
            archivePath,
            outputPath,
            onProgress, {
            required maxOutputBytes,
            isCancelled,
          }) async {
            await File(outputPath).writeAsBytes(const [1], flush: true);
          },
      extractCompressedParts:
          (
            archivePaths,
            outputPath, {
            required expectedSize,
            required expectedSha256,
            onProgress,
            required maxOutputBytes,
            isCancelled,
          }) async {
            await File(outputPath).writeAsBytes(const [1], flush: true);
          },
      extractTarArchive: ignoreTarArchive,
    );
    addTearDown(bloc.close);

    final downloading = <EmptyLibraryDownloading>[];
    final sub = bloc.stream.listen((state) {
      if (state is EmptyLibraryDownloading) downloading.add(state);
    });
    addTearDown(sub.cancel);
    final done = bloc.stream
        .where((s) => s is EmptyLibraryDirectorySelected)
        .first;
    bloc.add(DownloadLibraryRequested());
    await done.timeout(const Duration(minutes: 2));

    final verifying = downloading
        .where((s) => s.message.contains('מאמת את הקובץ…'))
        .toList();
    expect(
      verifying,
      isNotEmpty,
      reason: 'צירוף הטווחים ובדיקת ה-sha256 של part-000 עברו בלי שום דיווח',
    );
    // הפס אינו זז אחורה בזמן האימות: הוא נשאר בסוף החלק שהורד.
    final part0End = part0.length / (whole.length + 2 * 'other'.length);
    for (final state in verifying) {
      expect(state.progress, closeTo(part0End, 0.01));
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}

final class _TempOverrides extends IOOverrides {
  _TempOverrides(this.root);
  final Directory root;

  @override
  Directory getSystemTempDirectory() => root;
}
