import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/tools/biographies/models/author_lineage.dart';
import 'package:otzaria/tools/biographies/models/biography.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_date_helpers.dart'
    show formatHebrewYear;
import 'package:otzaria/widgets/dialogs/details_info_section.dart';
import 'package:otzaria/widgets/text/app_inline_link.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

/// A well known sage marked on the timeline, to place the author in time.
class TimelineLandmark {
  const TimelineLandmark({required this.name, required this.hebrewYear});

  final String name;
  final int hebrewYear;
}

/// The sages marked on every author's timeline. The list is an editorial
/// choice and is left empty until it is decided.
const List<TimelineLandmark> kTimelineLandmarks = [];

int? _hebrewYearOf(LifeEvent? event) => switch (event?.gregorianYear) {
  final int year when year > 0 => year + 3760,
  final int year => year + 3761,
  null => null,
};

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
      _hebrewYearOf(lineage.author.born) != null ||
      _hebrewYearOf(lineage.author.died) != null;

  @override
  Widget build(BuildContext context) {
    final born = _hebrewYearOf(lineage.author.born);
    final died = _hebrewYearOf(lineage.author.died);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (lineage.hasRelations)
          DetailsCard(
            title: 'מקומו',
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
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                lineage.author.name,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: AppTokens.fontMD,
                  fontWeight: FontWeight.w600,
                  color: cs.onPrimaryContainer,
                ),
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
                style: TextStyle(
                  fontSize: AppTokens.fontSM,
                  color: cs.onSurfaceVariant,
                ),
              ),
              AppInlineLink(
                text: person.biography.name,
                onTap: () => openBiography(person.biography.id),
                style: TextStyle(
                  fontSize: AppTokens.fontMD,
                  color: cs.onSurface,
                ),
              ),
            ],
          ),
        ),
      if (people.length > _maxPerSide)
        Padding(
          padding: const EdgeInsets.all(AppTokens.spaceXS),
          child: Text(
            'ועוד ${people.length - _maxPerSide}',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: AppTokens.fontSM,
              color: cs.onSurfaceVariant,
            ),
          ),
        ),
    ];
  }
}

/// A thin vertical axis of Hebrew years, the earliest at the top, with the
/// author's lifetime and the landmarks that fall around it.
class AuthorTimelineStrip extends StatelessWidget {
  const AuthorTimelineStrip({
    super.key,
    required this.name,
    required this.born,
    required this.died,
    this.landmarks = kTimelineLandmarks,
  }) : assert(born != null || died != null);

  final String name;
  final int? born;
  final int? died;
  final List<TimelineLandmark> landmarks;

  /// Years shown on each side of the author's lifetime.
  static const int _reach = 300;
  static const double _height = 180;
  static const double _labelHeight = 18;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final start = born ?? died!;
    final end = died ?? born!;
    final from = ((start - _reach) ~/ 100) * 100;
    final to = (((end + _reach) ~/ 100) + 1) * 100;
    double yOf(num year) => (year - from) / (to - from) * _height;

    final labels = <({double y, String text, bool self})>[
      (y: yOf((start + end) / 2), text: name, self: true),
    ];
    for (final mark in landmarks) {
      if (mark.hebrewYear < from || mark.hebrewYear > to) continue;
      final y = yOf(mark.hebrewYear);
      // A landmark that would cover a label already placed is skipped.
      if (labels.any((other) => (other.y - y).abs() < _labelHeight)) continue;
      labels.add((y: y, text: mark.name, self: false));
    }

    final span = [
      if (born != null) formatHebrewYear(born!),
      if (died != null) formatHebrewYear(died!),
    ].join(' – ');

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
                            dot: cs.outline,
                            marks: [
                              for (final label in labels)
                                if (!label.self) label.y,
                            ],
                            textStyle: DefaultTextStyle.of(context).style
                                .copyWith(
                                  fontSize: AppTokens.fontSM,
                                  color: cs.onSurfaceVariant,
                                ),
                          ),
                        ),
                      ),
                      for (final label in labels)
                        PositionedDirectional(
                          top: label.y,
                          start: axis + AppTokens.spaceSMD,
                          width: textWidth,
                          height: _labelHeight,
                          child: Text(
                            label.text,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: AppTokens.fontSM,
                              fontWeight: label.self
                                  ? FontWeight.w600
                                  : FontWeight.normal,
                              color: label.self
                                  ? cs.primary
                                  : cs.onSurfaceVariant,
                            ),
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
              style: TextStyle(
                fontSize: AppTokens.fontSM,
                color: cs.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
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
    required this.dot,
    required this.marks,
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
  final Color dot;
  final List<double> marks;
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
        text: TextSpan(text: formatHebrewYear(year), style: textStyle),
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
    for (final y in marks) {
      canvas.drawCircle(Offset(x, y + top), 3, Paint()..color = dot);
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
      old.span != span ||
      old.marks.length != marks.length;
}
