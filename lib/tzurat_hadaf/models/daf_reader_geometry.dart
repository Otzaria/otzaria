import 'dart:math' as math;

import 'package:flutter/widgets.dart';

enum DafBookLayout { single, cover, pairs }

/// הצד של העמוד הראשון בספר. ספר שמתחיל בעמוד ב' של דף מתחיל מימין.
enum DafFirstSide { left, right }

/// הכפולה נקראת מימין לשמאל; בכריכה העמוד הראשון לבדו משמאל, אלא אם
/// [firstSide] מימין ואז השני לצידו.
List<int?> dafSpread(
  int page,
  int length,
  DafBookLayout mode, {
  DafFirstSide firstSide = DafFirstSide.left,
}) {
  if (mode == DafBookLayout.single) return [page];
  final cover = mode == DafBookLayout.cover && firstSide == DafFirstSide.left;
  if (cover && page == 0) return [null, 0];
  final offset = cover ? 1 : 0;
  final first = offset + ((page - offset) ~/ 2) * 2;
  return [first, first + 1 < length ? first + 1 : null];
}

class DafReaderGeometry {
  DafReaderGeometry({
    required this.viewport,
    required this.aspect,
    required this.columns,
  });
  final Size viewport;
  final double aspect;
  final int columns;
  double get margin => math.max(8.0, viewport.width * .025);
  double get pageWidth =>
      math.max(1, (viewport.width - margin * (columns + 1)) / columns);
  Size get scene => Size(viewport.width, pageWidth * aspect + margin * 2);
  double get fitWidth => 1;
  double get fitPage => math.min(1, viewport.height / scene.height);
  Offset constrain(Offset proposed, double scale) {
    double axis(double p, double view, double content) => content <= view
        ? (view - content) / 2
        : p.clamp(view - content, 0).toDouble();
    return Offset(
      axis(proposed.dx, viewport.width, scene.width * scale),
      axis(proposed.dy, viewport.height, scene.height * scale),
    );
  }
}
