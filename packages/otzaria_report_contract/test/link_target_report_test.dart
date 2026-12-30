import 'dart:convert';
import 'dart:io';

import 'package:otzaria_report_contract/otzaria_report_contract.dart';
import 'package:test/test.dart';

Map<String, dynamic> _fixture() =>
    jsonDecode(
          File(
            'test/fixtures/link_target_report_schema2.json',
          ).readAsStringSync(),
        )
        as Map<String, dynamic>;

Map<String, dynamic> _stored() => _fixture()['stored'] as Map<String, dynamic>;
Map<String, dynamic> _data() => _stored()['linkTarget'] as Map<String, dynamic>;
Map<String, dynamic> _context() =>
    _data()['link_context'] as Map<String, dynamic>;

void main() {
  test(
    'the shared server fixture has the same payload and canonical digest',
    () {
      final fixture = _fixture();
      final report = DirectErrorReport.fromJson(_stored());
      expect(report.isLinkTarget, isTrue);
      expect(report.correction, isNull);
      expect(report.sourceFolder, 'sefaria');
      expect(report.toApiPayload(), fixture['payload']);
      expect(report.contentDigest, fixture['sha256']);
      expect(canonicalJsonEncode(fixture['digestInput']), fixture['canonical']);
      expect(canonicalJsonSha256(fixture['digestInput']), fixture['sha256']);
      expect(DirectErrorReport.fromJson(report.toJson()), report);
      expect(
        report.copyWith(senderEmail: 'other@example.com').contentDigest,
        report.contentDigest,
      );
      expect(report.withId('retry').linkTarget, report.linkTarget);
      expect(
        report
            .copyWith(rejectionReason: 'old')
            .copyWith(clearRejectionReason: true)
            .rejectionReason,
        isNull,
      );
    },
  );

  test('smaller legacy hints never reject or truncate exact link context', () {
    final stored = _stored();
    stored['location']['heRef'] = 'א' * 501;
    stored['location']['libraryBuildId'] = 'v' * 101;
    stored['linkTarget']['link_context']['sourceReference'] = 'א' * 501;
    stored['linkTarget']['link_context']['sourceBook']['filePath'] = 'p' * 1001;
    stored['filePath'] = 'p' * 1001;
    stored['sourceFolder'] = 's' * 201;
    final report = DirectErrorReport.fromJson(stored);
    final payload = report.toApiPayload();
    expect(payload['location']['he_ref'], isNull);
    expect(payload['location']['library_build_id'], isNull);
    expect(payload['source_hint']['library_relative_path'], isNull);
    expect(payload['source_hint']['source_folder'], isNull);
    expect(payload['link_context']['sourceReference'], 'א' * 501);
    expect(payload['link_context']['sourceBook']['filePath'], 'p' * 1001);
    expect(payload['file_path'], 'p' * 1001);
    expect(payload['source_folder'], 's' * 201);
  });

  test('context is frozen deeply without changing exact text', () {
    final raw = _context();
    final data = LinkTargetReportData(
      context: raw,
      proposedTarget: '  יעד 😀  ',
    );
    final captured = jsonEncode(data.toJson());
    (raw['sourceBook'] as Map)['id'] = 900;
    (raw['anchor'] as Map)['spans'].clear();
    expect(jsonEncode(data.toJson()), captured);
    expect(() => data.context['sourceBook']['id'] = 1, throwsUnsupportedError);
    expect(
      () => data.context['anchor']['spans'].clear(),
      throwsUnsupportedError,
    );
    expect(data.proposedTarget, '  יעד 😀  ');
  });

  test('visible anchors include notes and cannot be bounded by sourceText', () {
    final context = _context();
    expect((context['sourceText'] as String).length, lessThan(45));
    final data = LinkTargetReportData(context: context, proposedTarget: 'יעד');
    expect(data.context['anchor']['spans'][1]['end'], 45);
    expect(data.context['selectedAnchorIndex'], isNull);
    expect(data.context['sourceText'], '<b>ראה</b> ברכות &amp; 😀');
  });

  test(
    'optional metadata is nullable or absent, and source text stays exact',
    () {
      final context = _context();
      context['sourceText'] = null;
      context['sourceReference'] = null;
      for (final field in [
        'id',
        'categoryId',
        'source',
        'versionTitle',
        'fileType',
        'filePath',
        'externalLibraryId',
      ]) {
        (context['sourceBook'] as Map).remove(field);
      }
      for (final field in ['id', 'categoryId', 'source', 'fileType']) {
        context['targetBook'][field] = null;
      }
      expect(
        LinkTargetReportData(
          context: context,
          proposedTarget: 'יעד',
        ).context['sourceText'],
        isNull,
      );
      context['sourceText'] = 'א' * LinkTargetReportData.maxSourceTextLength;
      expect(
        LinkTargetReportData(
          context: context,
          proposedTarget: 'יעד',
        ).context['sourceText'],
        context['sourceText'],
      );
      context['sourceText'] += 'א';
      expect(
        () => LinkTargetReportData(context: context, proposedTarget: 'יעד'),
        throwsArgumentError,
      );
    },
  );

  test('the proposed target limit is measured in UTF16 without truncation', () {
    expect(
      LinkTargetReportData(
        context: _context(),
        proposedTarget: '😀' * 1000,
      ).proposedTarget!.length,
      2000,
    );
    for (final proposal in ['', '  \n', '😀' * 1001, '\uD800']) {
      expect(
        () =>
            LinkTargetReportData(context: _context(), proposedTarget: proposal),
        throwsArgumentError,
      );
    }
  });

  final invalid = <String, void Function(Map<String, dynamic>)>{
    'unknown context version': (c) => c['version'] = 2,
    'zero based line numbering': (c) => c['line_index_base'] = 0,
    'unknown key': (c) => c['selected_span'] = null,
    'blank source title': (c) => c['sourceBook']['title'] = '  ',
    'blank target locator': (c) => c['targetBook']['path'] = '',
    'unsafe book id': (c) => c['sourceBook']['id'] = 9007199254740992,
    'fractional id': (c) => c['targetBook']['id'] = 1.5,
    'source line zero': (c) => c['sourceLines']['first'] = 0,
    'reversed target range': (c) => c['targetLines']['last'] = 1,
    'negative anchor': (c) => c['anchor']['start'] = -1,
    'end without start': (c) => c['targetAnchor']['start'] = null,
    'wrong coordinate space': (c) =>
        c['anchor']['coordinate_space'] = 'raw_text',
    'wrong unit': (c) => c['legacySpan']['unit'] = 'codepoints',
    'unknown selected anchor': (c) => c['selectedAnchorIndex'] = 2,
    'missing span start': (c) => c['anchor']['spans'][0]['start'] = null,
    'too many spans': (c) => c['anchor']['spans'] = List.generate(
      257,
      (i) => {'start': i, 'end': i + 1},
    ),
    'long reference': (c) => c['sourceReference'] = 'א' * 2001,
    'lone surrogate': (c) => c['sourceText'] = '\uD800',
  };
  for (final entry in invalid.entries) {
    test('rejects ${entry.key}', () {
      final context = _context();
      entry.value(context);
      expect(
        () => LinkTargetReportData(context: context, proposedTarget: 'יעד'),
        throwsArgumentError,
      );
    });
  }

  test('context and proposal are both part of the deduplication digest', () {
    final report = DirectErrorReport.fromJson(_stored());
    final context = _context();
    context['sourceBook']['id'] = 43;
    expect(
      report
          .copyWith(
            linkTarget: LinkTargetReportData(
              context: context,
              proposedTarget: report.linkTarget!.proposedTarget,
            ),
          )
          .contentDigest,
      isNot(report.contentDigest),
    );
    expect(
      report
          .copyWith(
            linkTarget: LinkTargetReportData(
              context: _context(),
              proposedTarget: 'יעד אחר',
            ),
          )
          .contentDigest,
      isNot(report.contentDigest),
    );
  });

  test('unknown or malformed link records never become free text', () {
    for (final mutate in <void Function(Map<String, dynamic>)>[
      (s) => s['reportKind'] = 'future_kind',
      (s) => s.remove('linkTarget'),
      (s) => s['linkTarget']['proposed_target'] = '',
      (s) => s['reportKind'] = 'free_text',
      (s) => s['schemaVersion'] = 1,
      (s) => s['schemaVersion'] = 3,
      (s) => s['correction'] = {'originalLine': 'x'},
    ]) {
      final stored = _stored();
      mutate(stored);
      expect(() => DirectErrorReport.fromJson(stored), throwsArgumentError);
    }
    expect(
      DirectErrorReportKind.fromApiName(null),
      DirectErrorReportKind.freeText,
    );
    expect(ReportServerResponse(200, {}).linkTargetSupported, isFalse);
    expect(ReportServerResponse(200, null).confirmsImages(1), isFalse);
    for (final (body, confirmed) in [
      ({'success': true, 'images': 2}, true),
      ({'success': true, 'images': 1}, false),
      ({'success': true}, false),
      ({'images': 2}, false),
      ({'success': true, 'images': '2'}, false),
    ]) {
      expect(ReportServerResponse(200, body).confirmsImages(2), confirmed);
    }
    expect(
      ReportServerResponse(200, {
        'link_target_supported': true,
      }).linkTargetSupported,
      isTrue,
    );
  });
}
