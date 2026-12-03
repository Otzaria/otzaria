import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'issue6519_commentary_host.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const output = String.fromEnvironment('ISSUE6519_CAPTURE_DIR');
  const phase = String.fromEnvironment('ISSUE6519_PHASE');
  if (output.isEmpty || !['before', 'after'].contains(phase)) {
    throw StateError(
      'Explicit private capture directory and phase are required.',
    );
  }
  final directory = Directory(output);
  final prefix =
      '${Directory.current.resolveSymbolicLinksSync()}/build/issue6519/';
  if (!directory.existsSync() ||
      !directory.resolveSymbolicLinksSync().startsWith(prefix)) {
    throw StateError(
      'Capture output must already exist under this checkout build/issue6519.',
    );
  }
  setUpAll(loadIssue6519Fonts);

  for (final theme in ['light', 'dark', 'white']) {
    for (final width in [360.0, 1200.0]) {
      testWidgets('$phase $theme ${width.toInt()} commentary body', (
        tester,
      ) async {
        await withIssue6519Host(
          tester,
          source: Issue6519NoteSource.stored,
          fontSize: 25,
          scale: 1.3,
          width: width,
          theme: theme,
          body: (host) async {
            final note = host.geometry(tester, host.noteBody);
            final regular = host.geometry(tester, host.regularBody);
            if (phase == 'after') {
              host.expectBodyParity(tester);
            } else {
              expect(
                note['width'] as double,
                lessThan(regular['width'] as double),
              );
              expect(
                note['height'] as double,
                lessThan(regular['height'] as double),
              );
            }
            host.expectHeaderRole(tester);
            final boundary =
                host.boundaryKey.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final stem = '$phase-$theme-${width.toInt()}';
            await tester.runAsync(() async {
              final image = await boundary.toImage(pixelRatio: 1);
              try {
                expect(image.width, width.toInt());
                expect(image.height, 900);
                final rgba = (await image.toByteData(
                  format: ui.ImageByteFormat.rawRgba,
                ))!;
                final bytes = rgba.buffer.asUint8List(
                  rgba.offsetInBytes,
                  rgba.lengthInBytes,
                );
                for (var index = 3; index < bytes.length; index += 4) {
                  if (bytes[index] != 255) {
                    throw StateError('Capture has a transparent pixel.');
                  }
                }
                final png = (await image.toByteData(
                  format: ui.ImageByteFormat.png,
                ))!;
                await File('${directory.path}/$stem.png').writeAsBytes(
                  png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
                  flush: true,
                );
                await File('${directory.path}/$stem.json').writeAsString(
                  const JsonEncoder.withIndent('  ').convert({
                    'phase': phase,
                    'theme': theme,
                    'width': image.width,
                    'height': image.height,
                    'opaque': true,
                    'note': note,
                    'commentary': regular,
                    'readingFont': 'Actual NotoRashiHebrew asset without a render override',
                    'uiFontFixture': 'Repository golden loader: Rubik registered as Segoe UI',
                  }),
                  flush: true,
                );
              } finally {
                image.dispose();
              }
            });
            expect(tester.takeException(), isNull);
          },
        );
      });
    }
  }
}
