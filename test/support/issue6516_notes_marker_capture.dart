import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'issue6516_notes_marker_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const phase = String.fromEnvironment('ISSUE6516_CAPTURE_PHASE');
  const destination = String.fromEnvironment('ISSUE6516_CAPTURE_DIR');
  final output = p.normalize(p.absolute(destination));
  if (!['before', 'after'].contains(phase) ||
      destination.isEmpty ||
      !p.isWithin(p.join(Directory.current.path, 'build'), output)) {
    throw StateError(
      'Capture requires an explicit phase and private build output.',
    );
  }

  late NotesMarkerProfile profile;
  setUpAll(() async {
    profile = await NotesMarkerProfile.create();
    await loadNotesMarkerFonts();
    await Directory(output).create(recursive: true);
  });
  tearDownAll(() => profile.close());

  for (final theme in ['light', 'dark', 'white']) {
    for (final width in [360.0, 1200.0]) {
      testWidgets('notes marker capture $phase $theme ${width.toInt()}', (
        tester,
      ) async {
        final previousShadows = debugDisableShadows;
        debugDisableShadows = false;
        try {
          await withNotesMarkerFixture(
            tester,
            profile,
            NotesMarkerReader.pageShape,
            (fixture) async {
              await fixture.pump(tester, width: width, theme: theme);
              await fixture.clickMarker(tester);
              final fixed = phase == 'after';
              expect(fixture.notes.state.showOnlyVisible, fixed);
              expect(fixture.openedNotes, 1);
              expect(find.text(fixed ? '1/2' : '2/2'), findsOneWidget);
              expect(
                find.text(notesMarkerFarTitle),
                fixed ? findsNothing : findsOneWidget,
              );
              expect(tester.takeException(), isNull);

              final fontWidth = _fontWidth(notesMarkerFont);
              final ahemWidth = _fontWidth('Ahem');
              expect((fontWidth - ahemWidth).abs(), greaterThan(1));
              final viewport = Rect.fromLTWH(0, 0, width, 800);
              final sidebar = tester.getRect(find.byKey(fixture.sidebarKey));
              expect(viewport.contains(sidebar.topLeft), isTrue);
              expect(sidebar.right, lessThanOrEqualTo(viewport.right));
              expect(sidebar.bottom, lessThanOrEqualTo(viewport.bottom));
              final boundary =
                  fixture.boundaryKey.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary;
              final written = await tester.runAsync(() async {
                final image = await boundary.toImage(pixelRatio: 1);
                try {
                  final rgba = await image.toByteData(
                    format: ui.ImageByteFormat.rawRgba,
                  );
                  expect(rgba, isNotNull);
                  final pixels = rgba!.buffer.asUint8List(
                    rgba.offsetInBytes,
                    rgba.lengthInBytes,
                  );
                  var nonOpaque = 0;
                  for (var i = 3; i < pixels.length; i += 4) {
                    if (pixels[i] != 255) {
                      nonOpaque++;
                    }
                  }
                  expect(
                    nonOpaque,
                    0,
                    reason: 'Capture must contain the actual Scaffold surface.',
                  );
                  final png = await image.toByteData(
                    format: ui.ImageByteFormat.png,
                  );
                  expect(png, isNotNull);
                  final stem = '$phase-$theme-${width.toInt()}';
                  await File(p.join(output, '$stem.png')).writeAsBytes(
                    png!.buffer.asUint8List(
                      png.offsetInBytes,
                      png.lengthInBytes,
                    ),
                  );
                  await File(p.join(output, '$stem.json')).writeAsString(
                    const JsonEncoder.withIndent('  ').convert({
                      'phase': phase,
                      'theme': theme,
                      'width': image.width,
                      'height': image.height,
                      'reader': NotesMarkerReader.pageShape.name,
                      'text_scale': 1.3,
                      'direction': 'rtl',
                      'show_only_visible': fixture.notes.state.showOnlyVisible,
                      'global_notes_viewport':
                          fixture.notes.state.visibleLineIndices,
                      'measured_reader_viewport':
                          fixture.tab.lines.position.value!.visibleLines,
                      'expanded_line':
                          fixture.notes.state.expandRequestLineNumber,
                      'opened_notes': fixture.openedNotes,
                      'non_opaque_pixels': nonOpaque,
                      'reader_font_width': fontWidth,
                      'ahem_width': ahemWidth,
                      'native_windows_run': false,
                    }),
                  );
                  return true;
                } finally {
                  image.dispose();
                }
              });
              expect(written, isTrue);
            },
          );
        } finally {
          debugDisableShadows = previousShadows;
        }
      });
    }
  }
}

double _fontWidth(String font) {
  final painter = TextPainter(
    text: TextSpan(
      text: 'לימוד הסוגיה',
      style: TextStyle(fontFamily: font, fontSize: 22),
    ),
    textDirection: TextDirection.rtl,
  )..layout();
  try {
    return painter.width;
  } finally {
    painter.dispose();
  }
}
