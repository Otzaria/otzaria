import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/text_book/view/error_report_dialog.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';

import '../test_helpers/link_target_report_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'reader builder preserves exact evidence across legacy hint limits',
    () async {
      final payloads = <Map<String, dynamic>>[];
      for (final boundary in [
        (
          name: 'at_limits',
          reference: 500,
          path: 1000,
          folder: 200,
          build: 100,
        ),
        (
          name: 'over_limits',
          reference: 501,
          path: 1001,
          folder: 201,
          build: 101,
        ),
        (
          name: 'context_limits',
          reference: 2000,
          path: 2000,
          folder: 201,
          build: 101,
        ),
      ]) {
        final fixture = buildLinkTargetReport();
        final context = jsonDecode(
          jsonEncode(fixture.linkTarget!.context),
        ) as Map<String, dynamic>;
        final reference = '${'א' * (boundary.reference - 2)}😀';
        final filePath = '${'א' * (boundary.path - 4)}.txt';
        final sourceFolder = 's' * boundary.folder;
        final libraryVersion = 'v' * boundary.build;
        const sourceText = '  <b>אָב 😀</b>&amp;\r\n';
        const proposedTarget = '  ברכות ב ע״א,\nהקטע המדויק 😀  ';
        context['sourceReference'] = reference;
        context['sourceText'] = sourceText;
        context['sourceBook']['filePath'] = filePath;

        final report = ErrorReportHelper.buildDirectReport(
          senderEmail: fixture.senderEmail,
          reportData: ReportedErrorData(
            selectedText: fixture.selectedText,
            errorDetails: 'בדיקת יעד הקישור',
            linkTarget: LinkTargetReportData(
              context: context,
              proposedTarget: proposedTarget,
            ),
          ),
          bookTitle: fixture.bookTitle,
          currentRef: reference,
          bookDetails: {
            'נתיב הקובץ': filePath,
            'תיקיית המקור': sourceFolder,
          },
          lineNumber: context['sourceLines']['first'] as int,
          contextText: 'הקשר תצוגה קצר',
          libraryVersion: libraryVersion,
        ).withId('independent-link-contract-${boundary.name}');

        final stored =
            jsonDecode(jsonEncode(report.toJson())) as Map<String, dynamic>;
        final restored = DirectErrorReport.fromJson(stored);
        final payload = jsonDecode(restored.apiBody) as Map<String, dynamic>;
        final location = payload['location'] as Map;
        final hint = payload['source_hint'] as Map;

        expect(report.exceedsApiBodyLimit, isFalse, reason: boundary.name);
        expect(
          restored.contentDigest,
          report.contentDigest,
          reason: boundary.name,
        );
        expect(payload['schema_version'], 2);
        expect(payload['report_kind'], 'link_target');
        expect(payload.containsKey('correction'), isFalse);
        expect(payload['link_context'], context, reason: boundary.name);
        expect(payload['proposed_target'], proposedTarget);
        expect(payload['source_folder'], sourceFolder);
        expect(payload['file_path'], filePath);
        expect(payload['library_version'], libraryVersion);
        expect(payload['content_digest'], report.contentDigest);
        expect(
          location['line_index'],
          (context['sourceLines']['first'] as int) - 1,
        );
        expect(location['book_id'], context['sourceBook']['id']);
        expect(
          location['he_ref'],
          boundary.reference <= 500 ? reference : null,
        );
        expect(
          location['library_build_id'],
          boundary.build <= 100 ? libraryVersion : null,
        );
        expect(
          hint['library_relative_path'],
          boundary.path <= 1000 ? filePath : null,
        );
        expect(
          hint['source_folder'],
          boundary.folder <= 200 ? sourceFolder : null,
        );
        payloads.add({'name': boundary.name, 'payload': payload});
      }

      // The independent backend gate validates bodies made by the real builder.
      final output = File(
        'build/reporting_qa/link-target-builder-payloads.json',
      );
      await output.parent.create(recursive: true);
      await output.writeAsString(jsonEncode(payloads));
    },
  );
}
