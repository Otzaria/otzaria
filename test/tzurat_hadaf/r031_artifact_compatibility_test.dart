import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_coverage.dart';
import 'package:otzaria/tzurat_hadaf/repository/integrated_page_database.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_fonts.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final root = Platform.environment['OTZARIA_R031_ROOT'];
  for (final book in [
    'Genesis',
    'Exodus',
    'Leviticus',
    'Numbers',
    'Deuteronomy',
  ]) {
    test(
      '$book approved R031 payloads load with shared fonts and source hits',
      () async {
        final sourcePath = '$root/$book/genesis-schema8.db';
        final source = sqlite3.open(sourcePath, mode: OpenMode.readOnly);
        final directory = Directory.systemTemp.createTempSync('r031_reader_');
        final path = '${directory.path}/sample.db';
        final sample = sqlite3.open(path);
        addTearDown(() {
          sample.dispose();
          source.dispose();
          directory.deleteSync(recursive: true);
        });

        for (final table in [
          'book',
          'fixed_page_edition',
          'fixed_page_dependency',
          'fixed_page_page',
          'fixed_page_font',
        ]) {
          sample.execute(
            source.select('SELECT sql FROM sqlite_master WHERE name=?', [
                  table,
                ]).single['sql']
                as String,
          );
          if (table == 'fixed_page_page') continue;
          for (final row in source.select('SELECT * FROM $table')) {
            sample.execute(
              'INSERT INTO $table VALUES(${List.filled(row.length, '?').join(',')})',
              row.values.toList(),
            );
          }
        }
        // Only this disposable fixture gets a renderer declaration. Approved
        // recipes and payload bytes remain untouched pending compatibility QA.
        sample.execute(
          r"UPDATE fixed_page_edition SET recipeJson=json_set(recipeJson,'$.reviewedArtifact.requiredRenderer',?)",
          [kDafRendererVersion],
        );
        final count =
            source
                    .select('SELECT COUNT(*) AS n FROM fixed_page_page')
                    .single['n']
                as int;
        final ordinals = <int>{
          0,
          1,
          2,
          if (book == 'Genesis') ...[16, 17, 18],
          count ~/ 2,
          count - 2,
          count - 1,
        }.toList()..sort();
        for (final (ordinal, original) in ordinals.indexed) {
          final row = source.select(
            'SELECT * FROM fixed_page_page WHERE ordinal=?',
            [original],
          ).single;
          final values = row.values.toList();
          values[row.keys.toList().indexOf('ordinal')] = ordinal;
          sample.execute(
            'INSERT INTO fixed_page_page VALUES(?,?,?,?,?,?,?)',
            values,
          );
        }
        sample.execute(
          'CREATE TABLE fixed_page_font_data(sha256 TEXT PRIMARY KEY,data BLOB NOT NULL)',
        );
        sample.execute(
          'INSERT INTO fixed_page_font_data SELECT sha256,data FROM fixed_page_font GROUP BY sha256',
        );
        sample.execute('ALTER TABLE fixed_page_font DROP COLUMN data');

        final index = readIntegratedPageIndex(path)!;
        expect(index.tracts, hasLength(1));
        final tract = index.tracts.single.name;
        final fonts = index.fonts[tract]!;
        expect(fonts, hasLength(5));
        for (final font in fonts.values) {
          expect(
            TalmudDafFontLoader.metricsOf(
              loadIntegratedFont(
                path,
                font.editionId,
                font.name,
                font.sha256,
              ),
            ),
            isNotNull,
          );
        }
        final set = await TalmudDafFontLoader.withEditionFaces(
          const TalmudDafFontSet(DafFonts()),
          fonts,
          (edition, name, sha) async {
            return loadIntegratedFont(path, edition, name, sha);
          },
        );
        expect(
          set.faces.keys,
          containsAll([
            'FrankRuehlCLM-Medium',
            'Mekorot-Regular',
            'Taamey_D',
          ]),
        );
        expect(set.fallbackFaces, isEmpty);
        final style = DafStyle(fonts: set.fonts, faces: set.faces);
        for (final ref in index.pages[tract]!) {
          final key = DafSourceCoverage.pageKey(tract, ref.page);
          final page = loadIntegratedPage(path, ref, index.hashes[key]!);
          expect(style.missingFaces(page), isEmpty);
          final layout = DafLayout.decide(page, style: style, layoutWidth: 900);
          expect(layout.squeezedLines, isEmpty, reason: '$book ${ref.page}');
          final prepared = DafPreparedPage.fromLayout(layout);
          try {
            final renderRoot = Platform.environment['OTZARIA_R031_RENDER_DIR'];
            final printed = ordinals[ref.ord] + 1;
            if (renderRoot != null &&
                book == 'Genesis' &&
                printed >= 17 &&
                printed <= 19) {
              Directory(renderRoot).createSync(recursive: true);
              final recorder = ui.PictureRecorder();
              final canvas = ui.Canvas(recorder)..scale(3);
              canvas.drawColor(const ui.Color(0xfffffdf7), ui.BlendMode.src);
              prepared.paintContent(canvas);
              final picture = recorder.endRecording();
              final image = await picture.toImage(
                (layout.width * 3).ceil(),
                (layout.height * 3).ceil(),
              );
              final png = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              File('$renderRoot/Genesis-$printed.png')
                  .writeAsBytesSync(png!.buffer.asUint8List());
              image.dispose();
              picture.dispose();
            }
            final covered = index.coverage.verify(page);
            var hits = 0;
            for (final line in prepared.exportLayout().lines) {
              for (final run in line.runs) {
                final anchor = page.elements[line.element].runs[run.run].source;
                if (anchor == null || run.words.isEmpty) continue;
                final hit = prepared.hitTest(run.words.first.rect.center);
                if (hit == null ||
                    hit.element != line.element ||
                    hit.run != run.run) {
                  continue;
                }
                final provenance = covered
                    .singleWhere(
                      (entry) =>
                          entry.element == hit.element && entry.run == hit.run,
                    )
                    .source!;
                expect(
                  hit.source!.lineIndex,
                  inInclusiveRange(provenance.firstLine, provenance.lastLine),
                );
                expect(
                  hit.sourceWord,
                  greaterThanOrEqualTo(anchor.firstWord),
                );
                hits++;
              }
            }
            expect(hits, greaterThan(0), reason: '$book ${ref.page}');
          } finally {
            prepared.dispose();
          }
        }
      },
      skip: root == null
          ? 'Set OTZARIA_R031_ROOT to the approved corpus directory'
          : false,
      timeout: const Timeout(Duration(minutes: 3)),
    );
  }
}
