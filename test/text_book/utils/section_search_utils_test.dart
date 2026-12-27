import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/search/utils/literal_search_pattern.dart';
import 'package:otzaria/text_book/models/search_results.dart';
import 'package:otzaria/text_book/utils/inline_notes_utils.dart' as notes;
import 'package:otzaria/text_book/utils/section_search_utils.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;

import '../../support/search_engine_test_init.dart';
import 'literal_pattern_test_helper.dart';

part 'section_search_content_cases.dart';
part 'section_search_fractions_cases.dart';

Future<void> main() async {
  final engineReady = await tryInitSearchEngine();

  tearDown(() async {
    await resetSectionSearchWorkerForTesting();
  });

  _searchInContentTests(engineReady);

  _fractionTests(engineReady);
}
