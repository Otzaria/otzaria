import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/tools/biographies/models/author_lineage.dart';
import 'package:otzaria/tools/biographies/models/hebrew_years.dart';
import 'package:otzaria/tools/biographies/models/timeline_landmarks.dart';
import 'package:otzaria/widgets/dialogs/details_info_section.dart';
import 'package:otzaria/widgets/text/app_inline_link.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

/// The author's place: the generation before and after, and the years.
class AuthorLineagePanel extends StatelessWidget {
  const AuthorLineagePanel({
    super.key,
    required this.lineage,
    required this.openBiography,
    this.landmarks = kTimelineLandmarks,
  });

  final AuthorLineage lineage;
  final ValueChanged<String> openBiography;
  final List<TimelineLandmark> landmarks;

  /// Whether there is anything to draw for [lineage].
  static bool hasContent(AuthorLineage lineage) =>
      lineage.hasRelations ||
      HebrewYears.of(lineage.author.born) != null ||
      HebrewYears.of(lineage.author.died) != null;

  @override
  Widget build(BuildContext context) {
    final born = HebrewYears.of(lineage.author.born);
    final died = HebrewYears.of(lineage.author.died);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (lineage.hasRelations)
          DetailsCard(
            title: 'קשרים',
            icon: OtzariaIcons.person_24_regular,
            children: [
              _LineageDiagram(lineage: lineage, openBiography: openBiography),
            ],
          ),
        if (lineage.hasRelations && (born != null || died != null))
          const SizedBox(height: AppTokens.spaceMD),
        if (born != null || died != null)
          DetailsCard(
            title: 'ציר השנים',
            children: [
              AuthorTimelineStrip(
                id: lineage.author.id,
                name: lineage.author.name,
                born: born,
                died: died,
                landmarks: landmarks,
              ),
            ],
          ),
      ],
    );
  }
}

Color _kindColor(LineageKind kind, ColorScheme cs) => switch (kind) {
  LineageKind.study => cs.primary,
  LineageKind.family => cs.secondary,
  LineageKind.marriage => cs.tertiary,
};

class _LineageDiagram extends StatelessWidget {
  const _LineageDiagram({required this.lineage, required this.openBiography});

  /// People listed on each side before "ועוד".
  static const int _maxPerSide = 5;

  final AuthorLineage lineage;
  final ValueChanged<String> openBiography;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppTokens.spaceSMD),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ..._side(context, lineage.above),
          if (lineage.above.isNotEmpty) _connector(cs),
          Center(
            child: Container(
              key: const ValueKey('author-lineage-self'),
              padding: const EdgeInsets.symmetric(
                horizontal: AppTokens.spaceSMD,
                vertical: AppTokens.spaceXS,
              ),
              decoration: BoxDecoration(
                color: cs.primaryContainer,
                borderRadius: AppTokens.borderRadiusAll,
              ),
              child: Text(
                lineage.author.name,
                textAlign: TextAlign.center,
                style: text.titleSmall?.copyWith(color: cs.onPrimaryContainer),
              ),
            ),
          ),
          if (lineage.below.isNotEmpty) _connector(cs),
          ..._side(context, lineage.below),
        ],
      ),
    );
  }

  Widget _connector(ColorScheme cs) => Center(
    child: Container(
      width: AppTokens.borderThin,
      height: AppTokens.spaceMD,
      color: cs.outlineVariant,
    ),
  );

  List<Widget> _side(BuildContext context, List<LineagePerson> people) {
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final shown = people.take(_maxPerSide);
    return [
      for (final person in shown)
        Container(
          margin: const EdgeInsets.symmetric(vertical: 2),
          padding: const EdgeInsets.symmetric(
            horizontal: AppTokens.spaceSM,
            vertical: AppTokens.spaceXS,
          ),
          decoration: BoxDecoration(
            border: BorderDirectional(
              start: BorderSide(color: _kindColor(person.kind, cs), width: 2),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                person.role,
                style: text.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
              if (person.biography case final biography?)
                AppInlineLink(
                  text: person.name,
                  onTap: () => openBiography(biography.id),
                  style: text.bodyMedium?.copyWith(color: cs.onSurface),
                )
              else
                Text(person.name, style: text.bodyMedium),
            ],
          ),
        ),
      if (people.length > _maxPerSide)
        Padding(
          padding: const EdgeInsets.all(AppTokens.spaceXS),
          child: Text(
            'ועוד ${people.length - _maxPerSide}',
            textAlign: TextAlign.center,
            style: text.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
        ),
    ];
  }
}

/// A thin vertical axis of Hebrew years, the earliest at the top, with the
/// author's lifetime and, faintly behind it, the leading sages of the
/// generations around. A row of names is about a generation.
class AuthorTimelineStrip extends StatelessWidget {
  const AuthorTimelineStrip({
    super.key,
    required this.id,
    required this.name,
    required this.born,
    required this.died,
    this.landmarks = kTimelineLandmarks,
  }) : assert(born != null || died != null);

  /// The entry of the author, who is not his own landmark.
  final String id;
  final String name;
  final HebrewYears? born;
  final HebrewYears? died;
  final List<TimelineLandmark> landmarks;

  /// Years shown on each side of the author's lifetime, up to the present.
  static const int _reach = 300;
  static const double _height = 360;
  static const double _labelHeight = 18;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final small = Theme.of(context).textTheme.bodySmall!;
    final start = (born ?? died!).first;
    final end = (died ?? born!).last;
    final from = ((start - _reach) ~/ 100) * 100;
    // Not past the present century.
    final now = DateTime.now().year + 3760;
    final to = ((math.min(end + _reach, now) ~/ 100) + 1) * 100;
    double yOf(num year) => (year - from) / (to - from) * _height;

    final selfY = yOf((start + end) / 2);
    final span = [?born?.text, ?died?.text].join(' – ');

    return Semantics(
      label: '$name, $span',
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppTokens.spaceSMD),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: _height + _labelHeight,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  const axis = 58.0;
                  final textWidth = math.max(
                    0.0,
                    constraints.maxWidth - axis - AppTokens.spaceSMD,
                  );
                  final faint = small.copyWith(
                    color: AppSurfaces.timelineLandmark(cs),
                  );
                  final rows = _landmarkRows(
                    selfY: selfY,
                    yOf: yOf,
                    fits: (text) => _widthOf(context, text, faint) <= textWidth,
                  );
                  Widget label(double y, String text, TextStyle style) =>
                      PositionedDirectional(
                        top: y,
                        start: axis + AppTokens.spaceSMD,
                        width: textWidth,
                        height: _labelHeight,
                        child: Text(
                          text,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: style,
                        ),
                      );
                  return Stack(
                    children: [
                      Positioned.fill(
                        child: CustomPaint(
                          painter: _AxisPainter(
                            from: from,
                            to: to,
                            top: _labelHeight / 2,
                            height: _height,
                            axis: axis,
                            start: start,
                            end: end,
                            direction: Directionality.of(context),
                            line: AppSurfaces.subtleDivider(cs),
                            span: cs.primary,
                            textStyle: small.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                      for (final (y, text) in rows) label(y, text, faint),
                      label(
                        selfY,
                        name,
                        small.copyWith(
                          fontWeight: FontWeight.w600,
                          color: cs.primary,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
            const SizedBox(height: AppTokens.spaceXS),
            Text(
              span,
              textAlign: TextAlign.center,
              style: small.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  /// The landmarks in rows above and below the author's own. Each goes to the
  /// row of his time, or to the one beside it; [landmarks] is in order of
  /// precedence, so the name left out of a full row is the lesser one.
  List<(double, String)> _landmarkRows({
    required double selfY,
    required double Function(num year) yOf,
    required bool Function(String text) fits,
  }) {
    final rows = <int, List<TimelineLandmark>>{};
    String textOf(Iterable<TimelineLandmark> row) =>
        row.map((mark) => mark.name).join(' · ');
    for (final mark in landmarks) {
      if (mark.id == id) continue;
      final exact = (yOf(mark.middle) - selfY) / _labelHeight;
      final near = exact.round();
      final beside = exact < near ? near - 1 : near + 1;
      for (final index in [near, beside]) {
        final y = selfY + index * _labelHeight;
        if (index == 0 || y < 0 || y > _height) continue;
        final row = [...?rows[index], mark]
          ..sort((a, b) => a.died.compareTo(b.died));
        if (!fits(textOf(row))) continue;
        rows[index] = row;
        break;
      }
    }
    return [
      for (final MapEntry(:key, :value) in rows.entries)
        (selfY + key * _labelHeight, textOf(value)),
    ];
  }

  static double _widthOf(BuildContext context, String text, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }
}

class _AxisPainter extends CustomPainter {
  _AxisPainter({
    required this.from,
    required this.to,
    required this.top,
    required this.height,
    required this.axis,
    required this.start,
    required this.end,
    required this.direction,
    required this.line,
    required this.span,
    required this.textStyle,
  });

  final int from;
  final int to;
  final double top;
  final double height;

  /// Distance of the axis from the start edge.
  final double axis;
  final int start;
  final int end;
  final TextDirection direction;
  final Color line;
  final Color span;
  final TextStyle textStyle;

  @override
  void paint(Canvas canvas, Size size) {
    final rtl = direction == TextDirection.rtl;
    final x = rtl ? size.width - axis : axis;
    double yOf(num year) => top + (year - from) / (to - from) * height;

    canvas.drawLine(
      Offset(x, top),
      Offset(x, top + height),
      Paint()
        ..color = line
        ..strokeWidth = 1,
    );
    final step = (to - from) > 900 ? 500 : 200;
    for (var year = (from ~/ step + 1) * step; year < to; year += step) {
      final text = TextPainter(
        text: TextSpan(text: formatFullHebrewYear(year), style: textStyle),
        textDirection: direction,
      )..layout(maxWidth: axis - 6);
      final left = rtl ? x + 6 : x - 6 - text.width;
      text.paint(canvas, Offset(left, yOf(year) - text.height / 2));
      text.dispose();
      canvas.drawLine(
        Offset(x - 3, yOf(year)),
        Offset(x + 3, yOf(year)),
        Paint()..color = line,
      );
    }
    final from_ = yOf(start);
    final to_ = math.max(yOf(end), from_ + 8);
    canvas.drawRRect(
      RRect.fromLTRBR(x - 3, from_, x + 3, to_, const Radius.circular(3)),
      Paint()..color = span,
    );
  }

  @override
  bool shouldRepaint(_AxisPainter old) =>
      old.from != from ||
      old.to != to ||
      old.start != start ||
      old.end != end ||
      old.direction != direction ||
      old.span != span;
}
