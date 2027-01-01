import 'dart:convert';
import 'dart:io';

import 'package:otzaria_report_contract/otzaria_report_contract.dart';
import 'package:test/test.dart';

Map<String, dynamic> _json(String name) =>
    jsonDecode(File('test/fixtures/$name').readAsStringSync())
        as Map<String, dynamic>;

/// הרשומה השמורה של דוגמת הקישור הקיימת, עם הנתונים של מקרה מהדוגמאות החדשות.
Map<String, dynamic> _storedFor(Map<String, dynamic> payload) {
  final stored =
      _json('link_target_report_schema2.json')['stored']
          as Map<String, dynamic>;
  stored['id'] = payload['report_id'];
  stored['subject'] = payload['subject'];
  stored['errorDetails'] = payload['error_details'];
  stored['linkTarget'] = {
    'link_context': payload['link_context'],
    'link_problem': payload['link_problem'],
    if (payload.containsKey('proposed_target'))
      'proposed_target': payload['proposed_target'],
  };
  return stored;
}

List<Map<String, dynamic>> _cases() =>
    (_json('link_problem_reports_schema2.json')['cases'] as List)
        .cast<Map<String, dynamic>>();

Map<String, dynamic> _contextOf(String name) =>
    jsonDecode(
          jsonEncode(
            (_cases().firstWhere((c) => c['name'] == name)['payload']
                as Map<String, dynamic>)['link_context'],
          ),
        )
        as Map<String, dynamic>;

void main() {
  test(
    'every shared link-problem case gives the server payload and digest',
    () {
      expect(_cases().length, greaterThanOrEqualTo(6));
      for (final c in _cases()) {
        final name = c['name'] as String;
        final payload = c['payload'] as Map<String, dynamic>;
        final report = DirectErrorReport.fromJson(_storedFor(payload));
        expect(report.linkTarget!.linkProblem, payload['link_problem']);
        expect(report.toApiPayload(), payload, reason: name);
        expect(report.contentDigest, c['sha256'], reason: name);
        expect(canonicalJsonEncode(c['digestInput']), c['canonical']);
        expect(DirectErrorReport.fromJson(report.toJson()), report);
      }
    },
  );

  test('a target report is stored and signed exactly as before the field', () {
    final fixture = _json('link_target_report_schema2.json');
    final report = DirectErrorReport.fromJson(
      fixture['stored'] as Map<String, dynamic>,
    );
    expect(report.linkTarget!.linkProblem, LinkTargetReportData.target);
    expect(report.toJson()['linkTarget'], {
      'link_context': report.linkTarget!.context,
      'proposed_target': report.linkTarget!.proposedTarget,
    });
    expect(report.toApiPayload().containsKey('link_problem'), isFalse);
    expect(report.contentDigest, fixture['sha256']);
  });

  test('only a target report requires a proposed target', () {
    final context = _contextOf('not_a_link');
    expect(
      () => LinkTargetReportData(context: context, proposedTarget: null),
      throwsArgumentError,
    );
    expect(
      () => LinkTargetReportData(context: context, proposedTarget: '  '),
      throwsArgumentError,
    );
    for (final problem in [
      LinkTargetReportData.notALink,
      LinkTargetReportData.wrongTarget,
    ]) {
      for (final proposal in [null, '']) {
        expect(
          LinkTargetReportData(
            context: context,
            proposedTarget: proposal,
            linkProblem: problem,
          ).proposedTarget,
          proposal,
        );
      }
    }
    expect(
      () => LinkTargetReportData(
        context: context,
        proposedTarget: null,
        linkProblem: 'remove',
      ),
      throwsArgumentError,
    );
    expect(
      () => LinkTargetReportData(
        context: context,
        proposedTarget: 'א' * 2001,
        linkProblem: LinkTargetReportData.wrongTarget,
      ),
      throwsArgumentError,
    );
  });

  test('the target book may name its text provider (#8507)', () {
    LinkTargetReportData wrongTarget(Map<String, dynamic> context) =>
        LinkTargetReportData(
          context: context,
          proposedTarget: null,
          linkProblem: LinkTargetReportData.wrongTarget,
        );
    final context = _contextOf('wrong_target_sefaria_link');
    expect(
      (wrongTarget(context).context['targetBook'] as Map)['sourceFolder'],
      'sefaria',
    );
    // A queued report of an older client has no such field.
    final old = _contextOf('wrong_target_sefaria_link');
    (old['targetBook'] as Map).remove('sourceFolder');
    expect(
      wrongTarget(old).context['targetBook'],
      isNot(contains('sourceFolder')),
    );
    for (final bad in ['x' * 201, 7]) {
      final invalid = _contextOf('wrong_target_sefaria_link');
      (invalid['targetBook'] as Map)['sourceFolder'] = bad;
      expect(() => wrongTarget(invalid), throwsArgumentError, reason: '$bad');
    }
    final onSource = _contextOf('wrong_target_sefaria_link');
    (onSource['sourceBook'] as Map)['sourceFolder'] = 'sefaria';
    expect(() => wrongTarget(onSource), throwsArgumentError);
  });

  test(
    'a missing link has no target fields, and an existing link has them',
    () {
      final context = _contextOf('missing_link');
      final existing = _contextOf('not_a_link');
      expect(
        LinkTargetReportData(
          context: context,
          proposedTarget: null,
          linkProblem: LinkTargetReportData.missingLink,
        ).isMissingLink,
        isTrue,
      );
      expect(
        () => LinkTargetReportData(
          context: existing,
          proposedTarget: null,
          linkProblem: LinkTargetReportData.missingLink,
        ),
        throwsArgumentError,
      );
      expect(
        () => LinkTargetReportData(
          context: context,
          proposedTarget: null,
          linkProblem: LinkTargetReportData.wrongTarget,
        ),
        throwsArgumentError,
      );
      for (final mutate in <void Function(Map<String, dynamic>)>[
        (c) => c['selectedText'] = ' ',
        (c) => c.remove('selectedText'),
        (c) => c['connectionType'] = 'LINKER',
        (c) => c['selection'] = {
          'start': 9,
          'end': 4,
          'unit': 'utf16_code_units',
          'coordinate_space': 'visible_text_with_notes',
        },
      ]) {
        final copy = _contextOf('missing_link');
        mutate(copy);
        expect(
          () => LinkTargetReportData(
            context: copy,
            proposedTarget: null,
            linkProblem: LinkTargetReportData.missingLink,
          ),
          throwsArgumentError,
        );
      }
    },
  );

  test('the server acknowledgement of a problem type is read explicitly', () {
    expect(ReportServerResponse(200, {}).linkProblemSupported, isFalse);
    expect(
      ReportServerResponse(200, {
        'link_target_supported': true,
      }).linkProblemSupported,
      isFalse,
    );
    expect(
      ReportServerResponse(200, {
        'link_problem_supported': true,
      }).linkProblemSupported,
      isTrue,
    );
  });
}
