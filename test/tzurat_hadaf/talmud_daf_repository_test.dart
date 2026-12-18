import 'dart:convert';
import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_fonts.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';
import 'package:path/path.dart' as p;
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import 'talmud_daf_test_support.dart';

void main() {
  late Directory dir;

  setUp(() => dir = tempDir());
  tearDown(() async {
    await TalmudDafRepository.debugCloseAll();
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // קובץ מסד שעוד פתוח ב-Windows; תיקייה זמנית.
    }
  });

  test('font metrics: none for a missing or unreadable file', () {
    expect(TalmudDafFontLoader.metricsOf(null), isNull);
    expect(TalmudDafFontLoader.metricsOf(Uint8List(4)), isNull);
    expect(
      TalmudDafFontLoader.metricsOf(Uint8List.fromList(List.filled(64, 7))),
      isNull,
    );
  });

  group('bundled fonts', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    setUp(TalmudDafFontLoader.debugReset);
    tearDown(TalmudDafFontLoader.debugReset);

    test('OT Vilna and Mekorot load from the app assets', () async {
      final set = await TalmudDafFontLoader.load();
      expect(set.isComplete, isTrue);
      final f = set.fonts;
      expect(f.square, TalmudDafFontLoader.squareFamily);
      expect(f.title, TalmudDafFontLoader.squareFamily);
      expect(f.rashi, TalmudDafFontLoader.rashiFamily);
      // OT Vilna: the default square font of the package
      const d = DafFonts();
      expect(f.squareBaseline, closeTo(d.squareBaseline, 1e-4));
      expect(f.titleBaseline, f.squareBaseline);
      expect(f.titleSizeAdjust, f.squareSizeAdjust);
      // Mekorot: the baseline comes from the file that was loaded
      expect(f.rashiBaseline, inInclusiveRange(0.6, 1.0));
      expect(identical(await TalmudDafFontLoader.load(), set), isTrue);
    });

    test('Frank Ruehl editions load their own square font', () async {
      final vilna = await TalmudDafFontLoader.load();
      final set = await TalmudDafFontLoader.load(
        face: DafSquareFace.frankRuehl,
      );
      expect(set.isComplete, isTrue);
      final f = set.fonts;
      expect(f.square, TalmudDafFontLoader.frankRuehlFamily);
      expect(f.title, TalmudDafFontLoader.frankRuehlFamily);
      expect(f.squareSizeAdjust, 1.0);
      expect(f.squareBaseline, inInclusiveRange(0.6, 1.0));
      expect(identical(await TalmudDafFontLoader.load(), vilna), isTrue);
    });

    test('a page draws the Otzaria fonts it names, and only them', () async {
      final set = await TalmudDafFontLoader.load();
      expect(set.faces.keys, {
        TalmudDafFontLoader.vilnaFaceName,
        TalmudDafFontLoader.frankRuehlFaceName,
        TalmudDafFontLoader.rashiFaceName,
        'OTVilna-Bold',
        'RommVilna-Regular',
        'Mekorot-Regular',
        'Mekorot-Light',
        'Mekorot-Bold',
      });
      expect(set.faces.keys.toSet(), TalmudDafFontLoader.faceNames);
      final frank = set.faces[TalmudDafFontLoader.frankRuehlFaceName]!;
      expect(frank.family, TalmudDafFontLoader.frankRuehlFamily);
      expect(frank.sizeAdjust, 1.0);
      expect(frank.baseline, inInclusiveRange(0.6, 1.0));
      final vilna = set.faces[TalmudDafFontLoader.vilnaFaceName]!;
      expect(vilna.family, TalmudDafFontLoader.squareFamily);
      expect(vilna.baseline, closeTo(set.fonts.squareBaseline, 1e-9));
      expect(vilna.sizeAdjust, set.fonts.squareSizeAdjust);
      final rashi = set.faces[TalmudDafFontLoader.rashiFaceName]!;
      expect(rashi.family, TalmudDafFontLoader.rashiFamily);
      expect(rashi.baseline, set.fonts.rashiBaseline);

      final style = DafStyle(fonts: set.fonts, faces: set.faces);
      DafPage page(Map<String, String> fonts) => DafPage.fromJson({
        'v': 1,
        'tract': 'T',
        'page': 'P',
        'w': 900,
        'h': 1273,
        'boldEm': 1.0,
        'leadEm': 1.0,
        'fonts': fonts,
        'els': const [],
      });
      final named = page({
        'square': TalmudDafFontLoader.frankRuehlFaceName,
        'title': TalmudDafFontLoader.frankRuehlFaceName,
      });
      expect(
        style.fontsFor(named).square,
        TalmudDafFontLoader.frankRuehlFamily,
      );
      expect(style.fontsFor(named).title, TalmudDafFontLoader.frankRuehlFamily);
      expect(style.fontsFor(named).rashi, TalmudDafFontLoader.rashiFamily);
      expect(style.missingFaces(named), isEmpty);
      // גופן שאינו באוצריא אינו נטען: התפקיד נשאר בגופן של המהדורה ומדווח.
      final foreign = page({'square': 'Romm Vilna Title'});
      expect(style.fontsFor(foreign).square, TalmudDafFontLoader.squareFamily);
      expect(style.missingFaces(foreign), {'Romm Vilna Title'});
    });

    test('the extra fonts load by name, each with its own baseline', () async {
      final set = await TalmudDafFontLoader.load();
      final families = <String>{};
      for (final MapEntry(key: name, value: (family, assets))
          in TalmudDafFontLoader.extraFaces.entries) {
        final face = set.faces[name]!;
        expect(face.family, family, reason: name);
        final size = name == 'OTVilna-Bold' ? set.fonts.squareSizeAdjust : 1.0;
        expect(face.sizeAdjust, size, reason: name);
        expect(face.baseline, inInclusiveRange(0.6, 1.0), reason: name);
        // הקו נגזר מהקובץ עצמו, כמו בגופני הש"ס.
        final data = await rootBundle.load(assets.first);
        final metrics = TalmudDafFontLoader.metricsOf(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        )!;
        expect(
          face.baseline,
          closeTo(metrics.baseline(sizeAdjust: size), 1e-9),
          reason: name,
        );
        families.add(face.family);
      }
      expect(families, hasLength(TalmudDafFontLoader.extraFaces.length));
      // עמוד רמב"ם: הטקסט והכותרות ב-Romm Vilna, המפרשים ב-Mekorot.
      final style = DafStyle(fonts: set.fonts, faces: set.faces);
      final page = DafPage.fromJson({
        'v': 1,
        'tract': 'T',
        'page': 'P',
        'w': 900,
        'h': 1273,
        'boldEm': 1.0,
        'leadEm': 1.0,
        'fonts': {
          'square': 'RommVilna-Regular',
          'title': 'RommVilna-Regular',
          'rashi': 'Mekorot-Regular',
        },
        'els': const [],
      });
      final fonts = style.fontsFor(page);
      expect(fonts.square, 'TzuratHadafRommVilna');
      expect(fonts.title, 'TzuratHadafRommVilna');
      expect(fonts.rashi, 'TzuratHadafMekorotRegular');
      expect(style.missingFaces(page), isEmpty);
    });

    test('every built-in name loads its own file as the text font', () async {
      const mekorot = 'packages/otzaria_mekorot';
      const files = {
        'Mekorot-Light': '$mekorot/Mekorot-Light.ttf',
        'Mekorot-Regular': '$mekorot/Mekorot-Regular.ttf',
        'Mekorot-SemiBold': '$mekorot/Mekorot-SemiBold.ttf',
        'Mekorot-Bold': '$mekorot/Mekorot-Bold.ttf',
        'OTVilna-Regular': 'fonts/tzurat_hadaf/OTVilna-Regular.otf',
        'OTVilna-Bold': 'fonts/tzurat_hadaf/OTVilna-Bold.otf',
        'RommVilna-Regular': 'fonts/tzurat_hadaf/RommVilna-Regular.ttf',
        'FrankRuehlCLM-Medium': 'fonts/FrankRuehlCLM-Medium.ttf',
      };
      final set = await TalmudDafFontLoader.load();
      expect(set.faces.keys.toSet(), files.keys.toSet());
      for (final MapEntry(key: name, value: asset) in files.entries) {
        final data = await rootBundle.load(asset);
        expect(
          TalmudDafFontLoader.registeredFaces(set.faces[name]!.family)!.first,
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          reason: name,
        );
      }
      expect({
        for (final face in set.faces.values) face.family,
      }, hasLength(files.length));
    });

    test('a bold file is a font of its own name and still the bold of its '
        'family', () async {
      final set = await TalmudDafFontLoader.load();
      double width(String family, FontWeight weight) {
        final painter = TextPainter(
          text: TextSpan(
            text: 'אמר רבי יוחנן',
            style: TextStyle(
              fontFamily: family,
              fontSize: 100,
              fontWeight: weight,
            ),
          ),
          textDirection: TextDirection.rtl,
        )..layout();
        addTearDown(painter.dispose);
        return painter.width;
      }

      for (final (regular, bold, asset) in [
        (
          TalmudDafFontLoader.vilnaFaceName,
          'OTVilna-Bold',
          TalmudDafFontLoader.squareAssets.last,
        ),
        (
          TalmudDafFontLoader.rashiFaceName,
          'Mekorot-Bold',
          TalmudDafFontLoader.rashiAssets.last,
        ),
      ]) {
        final family = set.faces[regular]!.family;
        final own = set.faces[bold]!.family;
        expect(own, isNot(family));
        final data = await rootBundle.load(asset);
        final bytes = data.buffer.asUint8List(
          data.offsetInBytes,
          data.lengthInBytes,
        );
        expect(TalmudDafFontLoader.registeredFaces(own)!.single, bytes);
        expect(TalmudDafFontLoader.registeredFaces(family)!.last, bytes);
        // משקל הטקסט במשפחה העצמאית הוא הקובץ המודגש, ולא הרגיל.
        final drawn = width(own, FontWeight.w400);
        expect(drawn, width(family, FontWeight.w700), reason: bold);
        expect(drawn, isNot(width(family, FontWeight.w400)), reason: bold);
      }
    });

    test('a page face uses its built-in font at its own size and features, '
        'and a face without its font is missing', () async {
      final set = await TalmudDafFontLoader.load();
      final style = DafStyle(fonts: set.fonts, faces: set.faces);
      DafPage page(Map<String, String> fonts) => DafPage.fromJson({
        'v': 1,
        'tract': 'T',
        'page': 'P',
        'w': 900,
        'h': 1273,
        'boldEm': 1.0,
        'leadEm': 1.0,
        'faces': {
          'label': {'font': 'OTVilna-Bold', 'size': 0.96544},
          'closing': {
            'font': 'OTVilna-Bold',
            'size': 0.862,
            'features': {'ss01': 1},
          },
          'heading': {'font': 'RommVilna-Title', 'size': 0.9},
        },
        'fonts': fonts,
        'els': const [],
      });
      final bold = set.faces['OTVilna-Bold']!;

      final label = page({'square': 'OTVilna-Regular', 'title': 'label'});
      final fonts = style.fontsFor(label);
      expect(style.missingFaces(label), isEmpty);
      expect(fonts.square, TalmudDafFontLoader.squareFamily);
      expect(fonts.title, bold.family);
      expect(fonts.titleSizeAdjust, 0.96544);
      expect(fonts.features(DafFontRole.title), isEmpty);

      final closing = style.fontsFor(page({'title': 'closing'}));
      expect(closing.title, bold.family);
      expect(closing.titleBaseline, closeTo(bold.baseline, 1e-9));
      expect(closing.features(DafFontRole.title), const [
        FontFeature('ss01', 1),
      ]);

      final plain = style.fontsFor(page({'title': 'OTVilna-Bold'}));
      expect(plain.title, bold.family);
      expect(plain.titleSizeAdjust, set.fonts.squareSizeAdjust);

      expect(style.missingFaces(page({'title': 'heading'})), {
        'RommVilna-Title',
      });
    });

    test('concurrent square faces share the same Rashi registration', () async {
      final bundle = _TrackingFontBundle();
      final frank = TalmudDafFontLoader.load(
        bundle: bundle,
        face: DafSquareFace.frankRuehl,
      );
      expect(
        TalmudDafFontLoader.load(
          bundle: bundle,
          face: DafSquareFace.frankRuehl,
        ),
        same(frank),
      );
      final sets = await Future.wait([
        frank,
        TalmudDafFontLoader.load(bundle: bundle),
      ]);
      expect(sets.every((set) => set.isComplete), isTrue);
      for (final asset in TalmudDafFontLoader.rashiAssets) {
        expect(bundle.requests[asset], 1, reason: asset);
      }
    });

    test('an incomplete Frank Ruehl asset pair is retried', () async {
      final bold = TalmudDafFontLoader.frankRuehlAssets.last;
      final bundle = _TrackingFontBundle(failOnce: bold);
      final first = await TalmudDafFontLoader.load(
        bundle: bundle,
        face: DafSquareFace.frankRuehl,
      );
      expect(first.fallbackRoles, {DafFontRole.square, DafFontRole.title});
      final second = await TalmudDafFontLoader.load(
        bundle: bundle,
        face: DafSquareFace.frankRuehl,
      );
      expect(second.isComplete, isTrue);
      expect(second.fonts.square, TalmudDafFontLoader.frankRuehlFamily);
      expect(bundle.requests[bold], 2);
      for (final asset in TalmudDafFontLoader.rashiAssets) {
        expect(bundle.requests[asset], 1, reason: asset);
      }
    });

    test('missing assets fall back to the app fonts', () async {
      final set = await TalmudDafFontLoader.load(bundle: _EmptyBundle());
      expect(set.isComplete, isFalse);
      expect(set.fallbackRoles, {
        DafFontRole.square,
        DafFontRole.title,
        DafFontRole.rashi,
      });
      expect(set.fonts.square, TalmudDafFontLoader.appSquareFamily);
      expect(set.fonts.rashi, TalmudDafFontLoader.appRashiFamily);
      // a fallback is not kept: the next call tries the assets again
      expect(identical(await TalmudDafFontLoader.load(), set), isFalse);
      expect((await TalmudDafFontLoader.load()).isComplete, isTrue);
    });
  });

  test('missing file: missing data', () async {
    await expectLater(
      TalmudDafRepository.open(p.join(dir.path, 'none.db')),
      throwsA(isA<TalmudDafMissingDataException>()),
    );
  });

  test('a file that is not a database: invalid data', () async {
    final path = p.join(dir.path, 'junk.db');
    File(path).writeAsStringSync('not sqlite at all, just text' * 40);
    await expectLater(
      TalmudDafRepository.open(path),
      throwsA(isA<TalmudDafInvalidDataException>()),
    );
  });

  test('another format version: invalid data', () async {
    final path = p.join(dir.path, 'v3.db');
    writeTestDb(
      path,
      {
        'ברכות': ['ב-א'],
      },
      meta: const {
        'format': 'tzurat-hadaf-page',
        'version': '3',
        'compression': 'zstd',
      },
    );
    await expectLater(
      TalmudDafRepository.open(path),
      throwsA(isA<TalmudDafInvalidDataException>()),
    );
  });

  test('lists tracts and pages in order, loads a page, closes', () async {
    final path = p.join(dir.path, 'ok.db');
    writeTestDb(path, {
      'ברכות': ['ב-א', 'ב-ב', 'ג-א'],
      'שבת': ['ב-א'],
    });
    final repo = await TalmudDafRepository.open(
      path,
      decompressor: identityDecompressor,
    );
    expect([for (final t in repo.tracts) t.name], ['ברכות', 'שבת']);
    expect(repo.pageCount, 4);
    expect(
      [for (final r in repo.pages('ברכות')) r.page],
      [
        'ב-א',
        'ב-ב',
        'ג-א',
      ],
    );
    expect(repo.pages('חולין'), isEmpty);

    final page = await repo.load(repo.pages('ברכות')[1]);
    expect(page.page, 'ב-ב');
    expect(page.elements, hasLength(1));

    repo.close();
    expect(repo.isClosed, isTrue);
    await expectLater(
      repo.load(repo.pages('שבת').first),
      throwsA(isA<StateError>()),
    );
  });

  test('rejects a page payload with a different identity', () async {
    final path = p.join(dir.path, 'wrong-page.db');
    writeTestDb(path, {
      'ברכות': ['ב-א'],
    });
    final repo = await TalmudDafRepository.open(
      path,
      decompressor: _decodeOtherPage,
    );
    addTearDown(repo.close);
    await expectLater(
      repo.load(repo.pages('ברכות').single),
      throwsA(isA<DafFormatException>()),
    );
  });

  test('acquire shares one connection until the last release', () async {
    final path = p.join(dir.path, 'shared.db');
    writeTestDb(path, {
      'ברכות': ['ב-א'],
    });
    final a = await TalmudDafRepository.acquire(path);
    final b = await TalmudDafRepository.acquire(path);
    expect(identical(a, b), isTrue);
    await a.release();
    expect(a.isClosed, isFalse);
    await b.release();
    expect(a.isClosed, isTrue);
    final c = await TalmudDafRepository.acquire(path);
    expect(identical(a, c), isFalse);
    await c.release();
  });

  test('a failed acquire can be retried', () async {
    final path = p.join(dir.path, 'later.db');
    await expectLater(
      TalmudDafRepository.acquire(path),
      throwsA(isA<TalmudDafMissingDataException>()),
    );
    writeTestDb(path, {
      'ברכות': ['ב-א'],
    });
    final repo = await TalmudDafRepository.acquire(path);
    expect(repo.pageCount, 1);
    await repo.release();
  });
}

class _EmptyBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) =>
      Future.error(StateError('no asset $key'));
}

Future<Uint8List> _decodeOtherPage(Uint8List frame) async {
  final page = jsonDecode(utf8.decode(frame)) as Map<String, Object?>;
  page['page'] = 'ג-א';
  return Uint8List.fromList(utf8.encode(jsonEncode(page)));
}

class _TrackingFontBundle extends CachingAssetBundle {
  _TrackingFontBundle({this.failOnce});

  final String? failOnce;
  final requests = <String, int>{};

  @override
  Future<ByteData> load(String key) async {
    final count = requests.update(key, (count) => count + 1, ifAbsent: () => 1);
    if (key == failOnce && count == 1) throw StateError('temporary miss');
    return rootBundle.load(key);
  }
}
