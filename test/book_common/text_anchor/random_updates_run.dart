// Random updates of a book in which every grapheme and paragraph has an identity
// that the code under test never sees (random_updates_model.dart). Counts marks
// in a wrong place and valid marks that were not found separately, for every
// consumer of the shared anchor.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:characters/characters.dart';
import 'package:flutter_test/flutter_test.dart';

import 'random_updates_model.dart';

const _formula = [
  'אמר',
  'רבא',
  'הלכה',
  'כאביי',
  'תנו',
  'רבנן',
  'מצוה',
  'כל',
  'כלי',
];
const _wide = [
  'מאימתי',
  'קורין',
  'את',
  'שמע',
  'בערבית',
  'משעה',
  'שהכהנים',
  'נכנסים',
  'לאכול',
  'בתרומתן',
  'עד',
  'סוף',
  'האשמורה',
  'הראשונה',
  'דברי',
  'רבי',
  'אליעזר',
  'וחכמים',
  'אומרים',
  'חצות',
  'גמליאל',
  'אומר',
  'שיעלה',
  'עמוד',
  'השחר',
  'מעשה',
  'ובאו',
  'בניו',
  'מבית',
  'המשתה',
  'אמרו',
  'לו',
  'לא',
  'קרינו',
  'אם',
  'עלה',
  'חייבין',
  'אתם',
  'לקרות',
  'ולא',
  'זו',
  'בלבד',
  'תורה',
  'צוה',
  'משה',
  'מורשה',
  'קהלת',
  'יעקב',
  'שָׁלוֹם',
  'וַיֹּאמֶר',
  'אֱלֹהִים',
  'יְהִי',
];

class _Book {
  _Book(this.r, this.style);
  final Random r;
  final String style;

  String word() => switch (style) {
    'formula' => _formula[r.nextInt(_formula.length)],
    _ => _wide[r.nextInt(_wide.length)],
  };

  String line() {
    final n = switch (style) {
      'short' => 1 + r.nextInt(3),
      'formula' => 4 + r.nextInt(8),
      _ => 6 + r.nextInt(20),
    };
    final words = [
      for (var i = 0; i < n; i++)
        word() + (r.nextInt(9) == 0 ? (r.nextBool() ? ',' : ':') : ''),
    ];
    return words.join(' ');
  }

  Doc doc() {
    final paras = <Para>[];
    final n = 6 + r.nextInt(14);
    for (var i = 0; i < n; i++) {
      // some paragraphs repeat word for word, and some are blank
      if (paras.isNotEmpty && r.nextInt(style == 'wide' ? 12 : 6) == 0) {
        paras.add(paras[r.nextInt(paras.length)].twin());
      } else if (r.nextInt(15) == 0) {
        paras.add(Para([]));
      } else {
        paras.add(Para.of(line()));
      }
    }
    if (paras.every((p) => p.g.isEmpty)) paras.add(Para.of(line()));
    return Doc(paras);
  }

  Target target(Doc d) {
    final withText = [
      for (var i = 0; i < d.paras.length; i++)
        if (d.paras[i].g.isNotEmpty) i,
    ];
    final i = withText[r.nextInt(withText.length)];
    if (r.nextInt(5) == 0) {
      final n = r.nextInt(3) == 0 ? 1 + r.nextInt(3) : 1;
      final to = min(d.paras.length, i + n);
      final paras = d.paras.sublist(i, to);
      if (paras.last.g.isNotEmpty) return Target.lines(paras);
      return Target.lines([d.paras[i]]);
    }
    final g = d.paras[i].g;
    final starts = [
      for (var k = 0; k < g.length; k++)
        if (g[k].c != ' ' && (k == 0 || g[k - 1].c == ' ')) k,
    ];
    final s = r.nextInt(starts.length);
    final e = min(starts.length, s + 1 + r.nextInt(3));
    var from = starts[s];
    var to = e == starts.length ? g.length : starts[e] - 1;
    // half a word
    if (r.nextInt(8) == 0 && to - from > 2) from++;
    if (r.nextInt(8) == 0 && to - from > 2) to--;
    return Target.words(d.paras[i], from, to);
  }

  /// one editing step; returns its name
  String edit(Doc d, Target t) {
    final home = homeOf(d, t);
    int any() => r.nextInt(d.paras.length);
    final kind = r.nextInt(16);
    switch (kind) {
      case 0 || 1:
        final n = 1 + r.nextInt(7);
        d.paras.insertAll(r.nextInt(d.paras.length + 1), [
          for (var i = 0; i < n; i++) Para.of(line()),
        ]);
        return 'insert$n';
      case 2 || 3:
        if (home == null) return 'none';
        final p = d.paras.removeAt(home);
        d.paras.insert(r.nextInt(d.paras.length + 1), p);
        return 'move';
      case 4:
        d.paras.insert(
          r.nextInt(d.paras.length + 1),
          d.paras[home ?? any()].twin(),
        );
        return 'twin';
      case 5:
        if (home == null) return 'none';
        // the original moves away with a neighbour, and a twin takes its place
        if (d.paras.length < 5) return 'none';
        final from = r.nextBool() && home > 0 ? home - 1 : home;
        final to = min(d.paras.length, from + 2);
        final block = d.paras.sublist(from, to);
        d.paras.replaceRange(from, to, [d.paras[home].twin()]);
        d.paras.insertAll(r.nextInt(d.paras.length + 1), block);
        return 'twin-in-place';
      case 6:
        if (d.paras.length < 4) return 'none';
        final i = any();
        d.paras.removeAt(i);
        return i == home ? 'delete-target-line' : 'delete-line';
      case 7 || 8:
        final i = r.nextInt(3) == 0 ? any() : home ?? any();
        final g = d.paras[i].g;
        final at = _gap(g);
        final add = [for (final c in '${word()} '.characters) G(c)];
        d.paras[i] = Para.same(
          d.paras[i].id,
          [...g.sublist(0, at), ...add, ...g.sublist(at)],
        );
        return 'add-word';
      case 9 || 10:
        final i = r.nextInt(3) == 0 ? any() : home ?? any();
        final g = d.paras[i].g;
        final at = _gap(g);
        var to = at;
        while (to < g.length && g[to].c != ' ') {
          to++;
        }
        if (to < g.length) to++;
        if (at == 0 && to == g.length) return 'none';
        d.paras[i] = Para.same(
          d.paras[i].id,
          [...g.sublist(0, at), ...g.sublist(to)],
        );
        return 'drop-word';
      case 11:
        // only marks and punctuation change
        final i = home ?? any();
        d.paras[i] = Para.same(d.paras[i].id, [
          for (final x in d.paras[i].g)
            if (x.c != ',' && x.c != ':')
              G.same(x.id, String.fromCharCodes(x.c.runes.take(1))),
        ]);
        return 'nikud';
      case 12:
        if (home == null) return 'none';
        final g = d.paras[home].g;
        final at = _gap(g);
        if (at == 0) return 'none';
        d.paras[home] = Para.same(d.paras[home].id, g.sublist(0, at - 1));
        d.paras.insert(home + 1, Para(g.sublist(at)));
        return 'split';
      case 13:
        final i = r.nextInt(3) == 0 ? any() : home ?? any();
        if (i + 1 >= d.paras.length) return 'none';
        final a = d.paras[i], b = d.paras.removeAt(i + 1);
        d.paras[i] = Para.same(a.id, [
          ...a.g,
          if (a.g.isNotEmpty && b.g.isNotEmpty) G(' '),
          ...b.g,
        ]);
        return 'merge';
      case 14:
        // the quotation: the sentence is copied elsewhere and a marked word
        // is dropped from the original
        if (home == null || t.lines) return 'none';
        final p = d.paras[home];
        final copy = p.twin();
        d.paras[home] = Para.same(p.id, [
          for (final x in p.g)
            if (!t.ids.contains(x.id)) x,
        ]);
        d.paras.insert(r.nextInt(d.paras.length + 1), copy);
        return 'delete-target-quoted';
      default:
        final i = any(), j = any();
        final p = d.paras[i];
        d.paras[i] = d.paras[j];
        d.paras[j] = p;
        return 'swap';
    }
  }

  int _gap(List<G> g) {
    final at = [
      0,
      for (var k = 1; k < g.length; k++)
        if (g[k - 1].c == ' ') k,
    ];
    return at[r.nextInt(at.length)];
  }
}

bool _same(Seen a, Seen b) =>
    a.painted.length == b.painted.length &&
    a.painted.containsAll(b.painted) &&
    a.navigatesTo == b.navigatesTo;

/// Runs the updates on each of [makers] and holds them to the same ceilings.
void testRandomUpdates(List<Consumer Function()> makers) {
  final rounds = int.parse(Platform.environment['ANCHOR_ROUNDS'] ?? '250');
  final seeds = [
    for (final s in (Platform.environment['ANCHOR_SEEDS'] ?? '1,2').split(','))
      int.parse(s),
  ];
  final out = Platform.environment['ANCHOR_OUT'];

  test(
    'random updates',
    timeout: const Timeout(Duration(minutes: 60)),
    () async {
      final consumers = <String, _Tally>{};
      final failures = <Map<String, Object?>>[];
      var updates = 0;
      for (final seed in seeds) {
        final r = Random(seed);
        for (var round = 0; round < rounds; round++) {
          final style = const ['wide', 'formula', 'short'][round % 3];
          final book = _Book(r, style);
          final origin = book.doc();
          final target = book.target(origin);
          final steps = 1 + r.nextInt(3);
          final versions = [origin.copy()];
          final names = <String>[];
          for (var s = 0; s < steps; s++) {
            final next = versions.last.copy();
            names.add(book.edit(next, target));
            versions.add(next);
          }
          updates += steps;
          final kind = target.lines
              ? (target.paraIds.length > 1 ? 'lines' : 'line')
              : 'words';
          for (final make in makers) {
            final consumer = make();
            final tally = consumers[consumer.name] ??= _Tally(
              provable: consumer.provable,
            );
            final plugin = consumer is PluginConsumer;
            void log(String stage, String verdict, Doc doc, Seen seen) =>
                failures.add({
                  'verdict': verdict,
                  'consumer': consumer.name,
                  'kind': kind,
                  'style': style,
                  'seed': seed,
                  'round': round,
                  'stage': stage,
                  'edits': names,
                  'status': seen.status,
                  'told': seen.estimated,
                  'target': _textOf(origin, target.ids.contains),
                  'painted': _textOf(doc, seen.painted.contains),
                  'homeWas': homeOf(origin, target),
                  'homeNow': homeOf(doc, target),
                  'seenLine': seen.navigatesTo == null
                      ? null
                      : doc.indexOf(seen.navigatesTo!),
                  'was': origin.lines,
                  'now': doc.lines,
                });

            if (!await consumer.create(origin, target)) {
              tally.add('created', kind, 'notCreated');
              consumer.dispose();
              continue;
            }
            final kept = consumer.kept;
            void check(String stage, String where, Doc doc, Seen seen) {
              final v = judge(
                origin,
                doc,
                target,
                seen,
                record: consumer.record,
                plugin: plugin,
              );
              tally.add(stage, kind, v.name);
              if (isWrong(v)) {
                tally.add('$stage told', '', seen.estimated ? 'yes' : 'no');
              }
              tally.parts(
                stage,
                origin,
                doc,
                target,
                seen,
                record: consumer.record,
                plugin: plugin,
              );
              if (consumer.kept != kept) {
                tally.add(stage, kind, 'anchorChanged');
                log(where, 'anchorChanged', doc, seen);
              }
              if (isWrong(v) ||
                  v == Verdict.missed ||
                  v == Verdict.indistinguishable ||
                  stage != 'update' &&
                      stage != 'restart' &&
                      v != Verdict.exact) {
                log(where, v.name, doc, seen);
              }
            }

            check('created', 'created', origin, await consumer.see(origin));
            Seen? last;
            for (var s = 1; s < versions.length; s++) {
              last = await consumer.see(versions[s]);
              check('update', 'step$s', versions[s], last);
            }
            // skipping the versions between shows what going through them does
            if (steps > 1) {
              final direct = make();
              await direct.create(origin, target);
              await direct.see(origin);
              final seen = await direct.see(versions.last);
              final v = judge(
                origin,
                versions.last,
                target,
                seen,
                record: direct.record,
                plugin: plugin,
              );
              tally.add('direct', kind, v.name);
              if (isWrong(v)) {
                tally.add('direct told', '', seen.estimated ? 'yes' : 'no');
              }
              if (!_same(seen, last!)) {
                tally.add('direct', kind, 'pathDependent');
                log('direct', 'pathDependent', versions.last, seen);
              }
              direct.dispose();
            }
            // closing the app and opening the same book shows the same
            await consumer.restart();
            final again = await consumer.see(versions.last);
            check('restart', 'restart', versions.last, again);
            if (!_same(again, last!)) {
              tally.add('restart', kind, 'notStable');
              log('restart', 'notStable', versions.last, again);
            }
            // the original edition returns
            check('back', 'back', origin, await consumer.see(origin));
            consumer.dispose();
          }
        }
      }
      // ignore: avoid_print
      print('QA updates=$updates');
      for (final MapEntry(key: name, value: tally) in consumers.entries) {
        for (final line in tally.lines) {
          // ignore: avoid_print
          print('QA $name $line');
        }
      }
      if (out != null) {
        File('$out.json').writeAsStringSync(
          const JsonEncoder.withIndent(' ').convert({
            'updates': updates,
            'rounds': rounds,
            'seeds': seeds,
            'consumers': {
              for (final MapEntry(:key, :value) in consumers.entries)
                key: value.counts,
            },
          }),
        );
        File('$out-failures.jsonl').writeAsStringSync(
          failures.map(jsonEncode).join('\n'),
        );
      }
      for (final MapEntry(key: name, value: tally) in consumers.entries) {
        for (final stage in ['created', if (tally.provable) 'back']) {
          expect(
            tally.sum(stage, (v) => v != Verdict.exact.name),
            tally.sum(stage, (v) => v == 'notCreated'),
            reason: '$name $stage',
          );
        }
        // An estimate never outlives the return of the text that was marked. A
        // copy that was alone, and in the very line that an old version saved,
        // when the book was first opened is not known to be an estimate.
        expect(
          tally.sum('back', _Tally.isWrongName),
          lessThanOrEqualTo(tally.provable ? 0 : rounds * seeds.length ~/ 1000),
          reason: name,
        );
        for (final stage in ['created', 'update', 'back']) {
          expect(
            tally.sum('$stage click', (v) => v == 'wrong'),
            0,
            reason: '$name $stage click',
          );
        }
        expect(tally.sum('restart', (v) => v == 'notStable'), 0, reason: name);
        expect(tally.sum('update', (v) => v == 'anchorChanged'), 0);
        for (final stage in ['update', 'direct', 'restart']) {
          // the denominator is only what the consumer can represent
          final checked = tally.sum(stage, _Tally.isChecked);
          // a place that is shown as an estimate is not taken for the original
          final wrong = tally.sum('$stage told', (v) => v == 'no');
          if (!tally.provable) {
            expect(wrong / checked, lessThan(0.02), reason: '$name $stage');
            continue;
          }
          final missed = tally.sum(stage, (v) => v == Verdict.missed.name);
          // Ceilings, not goals: what is left is text in which nothing visible
          // tells the original from its copy. The pull request lists the kinds.
          expect(wrong / checked, lessThan(0.005), reason: '$name $stage');
          expect(missed / checked, lessThan(0.02), reason: '$name $stage');
          // the versions between do not change the place that is shown
          expect(tally.sum(stage, (v) => v == 'pathDependent'), 0);
        }
      }
    },
  );
}

String _textOf(Doc doc, bool Function(int id) of) => [
  for (final p in doc.paras)
    for (final x in p.g)
      if (of(x.id)) x.c,
].join();

/// Counts of one consumer: by stage, then `kind/verdict`, and for each part of
/// what the user sees on its own.
class _Tally {
  _Tally({required this.provable});
  final bool provable;
  final counts = <String, Map<String, int>>{};

  void add(String stage, String kind, String verdict) {
    final c = counts[stage] ??= {};
    c['$kind/$verdict'] = (c['$kind/$verdict'] ?? 0) + 1;
  }

  void parts(
    String stage,
    Doc was,
    Doc now,
    Target t,
    Seen seen, {
    required String record,
    required bool plugin,
  }) {
    final paint = judgePaint(was, now, t, seen, plugin: plugin);
    add('$stage paint', '', paint.name);
    if (paint == Verdict.unsupported) return;
    add('$stage click', '', clicksRight(seen, record) ? 'right' : 'wrong');
    add(
      '$stage open',
      '',
      seen.navigatesTo == null
          ? 'none'
          : judgeOpen(was, now, t, seen, plugin: plugin).name,
    );
  }

  int sum(String stage, bool Function(String verdict) of) =>
      (counts[stage] ?? const {}).entries
          .where((c) => of(c.key.split('/').last))
          .fold(0, (sum, c) => sum + c.value);

  static bool isChecked(String name) => Verdict.values.any(
    (v) => v.name == name && v != Verdict.unsupported,
  );
  static bool isWrongName(String name) =>
      Verdict.values.any((v) => v.name == name && isWrong(v));

  Iterable<String> get lines sync* {
    for (final stage in counts.keys) {
      final by = <String, int>{};
      for (final MapEntry(:key, :value) in counts[stage]!.entries) {
        final verdict = key.split('/').last;
        by[verdict] = (by[verdict] ?? 0) + value;
      }
      final checked = sum(stage, isChecked);
      yield checked == 0
          ? '$stage ${jsonEncode(by)}'
          : '$stage checked=$checked wrong=${sum(stage, isWrongName)} '
                '${jsonEncode(by)}';
    }
  }
}
