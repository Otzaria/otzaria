import 'dart:convert';
import 'dart:io';

import 'package:otzaria_report_contract/otzaria_report_contract.dart';

/// Exactly the fixture also validated by the website, read from the app root.
DirectErrorReport buildLinkTargetReport({String id = 'link-target-fixture-1'}) {
  final fixture = jsonDecode(
    File(
      'packages/otzaria_report_contract/test/fixtures/link_target_report_schema2.json',
    ).readAsStringSync(),
  ) as Map<String, dynamic>;
  return DirectErrorReport.fromJson(fixture['stored'] as Map<String, dynamic>)
      .withId(id);
}
