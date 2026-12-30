import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/semantic_search/models/semantic_paths.dart';
import 'package:path/path.dart' as p;

String _routine(String script, String signature) {
  final start = script.indexOf(signature);
  expect(start, isNonNegative, reason: signature);
  return script.substring(start, script.indexOf('\nend;', start) + 5);
}

void main() {
  String? compiler;
  try {
    if (Process.runSync('fpc', ['-iV']).exitCode == 0) compiler = 'fpc';
  } on ProcessException {
    // בדיקת Pascal משתמשת בשגרה האמיתית; ללא FPC נשארת בדיקת החוזה.
  }
  final helper = File(
    'installer/preserve_semantic_model.iss',
  ).readAsStringSync();
  final cleanupHelper = File(
    'installer/library_staging_cleanup.iss',
  ).readAsStringSync();
  final folderConstant =
      "SemanticModelFolderName = '$kSemanticModelFolderName';";
  final skip = compiler == null ? 'נדרש Free Pascal לבדיקת ההחלפה' : false;

  for (final variant in [
    (
      name: 'FULL',
      script: 'installer/otzaria_full.iss',
      routine: 'procedure ExtractEmbeddedLibraryArchives();',
      invoke: 'ExtractEmbeddedLibraryArchives();',
      oldBooks: 'SelectedBooksPath',
      parts: false,
    ),
    (
      name: 'LibraryParts',
      script: 'installer/otzaria.iss',
      routine: 'procedure ExtractLibraryArchives(const BooksPath: String);',
      invoke: 'ExtractLibraryArchives(SelectedBooksPath);',
      oldBooks: 'BooksPath',
      parts: true,
    ),
  ]) {
    group(variant.name, () {
      final script = File(variant.script).readAsStringSync();
      late final String swap;
      late Directory work;
      late String executable;

      test('משמר את תיקיית המודל שהאפליקציה קוראת לפני החלפת הספרייה', () {
        expect(helper, contains(folderConstant));
        expect(script, contains('#include "preserve_semantic_model.iss"'));
        expect(
          swap.indexOf('CopySemanticModelDirectory('),
          allOf(
            isNonNegative,
            lessThan(swap.indexOf('RenameFile(${variant.oldBooks}')),
          ),
        );
      });

      test('רשימת הקבצים של התוכנה זהה לרשימה שבאפליקציה', () {
        final managed = _routine(
          cleanupHelper,
          'function IsManagedLibraryEntry(',
        ).replaceAll(RegExp(r"'\s*\+\s*'"), '');
        for (final name in DatabaseConstants.libraryManagedEntryNames()) {
          expect(managed, contains('|${name.toLowerCase()}|'));
        }
      });

      test('מנקה את תיקיות החילוץ ב־finally גם ביציאה בגלל חריגה', () {
        expect(script, contains('#include "library_staging_cleanup.iss"'));
        expect(
          swap,
          matches(RegExp(r'finally\s+CleanupLibraryStaging\(')),
        );
        if (variant.parts) {
          expect(
            swap,
            matches(
              RegExp(
                r'if WithIndex then\s+CleanupLibraryStaging\(IndexStagingRoot\)',
              ),
            ),
          );
        }
      });

      setUpAll(() async {
        swap = _routine(script, variant.routine);
        if (compiler == null) return;
        work = await Directory.systemTemp.createTemp(
          'installer-semantic-model-',
        );
        executable = p.join(
          work.path,
          'probe${Platform.isWindows ? '.exe' : ''}',
        );
        final template = File(
          'test/installer/support/full_installer_semantic_model_probe.pas',
        ).readAsStringSync();
        final source = template
            .replaceFirst('{MODEL_FOLDER_CONSTANT}', folderConstant)
            .replaceFirst('{PARTS_VARIANT}', '${variant.parts}')
            .replaceFirst('{INSTALL_ROUTINE}', variant.invoke)
            .replaceFirst(
              '{EXTRACTED_ROUTINES}',
              [
                _routine(helper, 'function CopyPreservedDirectory('),
                _routine(helper, 'function CopySemanticModelDirectory('),
                _routine(helper, 'function CopyExistingPdfFiles('),
                cleanupHelper,
                swap,
              ].join('\n\n'),
            );
        final input = File(p.join(work.path, 'probe.pas'));
        await input.writeAsString(source);
        final result = await Process.run(compiler!, [
          '-o$executable',
          input.path,
        ], workingDirectory: work.path);
        expect(
          result.exitCode,
          0,
          reason: '${result.stdout}\n${result.stderr}',
        );
      });

      tearDownAll(() async {
        if (compiler != null) await work.delete(recursive: true);
      });

      for (final scenario in {
        'unrelated-tree-unreadable':
            'upgrade does not enumerate unrelated linked or unreadable trees',
        'user-entry-locked':
            'תיקיית משתמש שלא ניתן להעביר נשארת בגיבוי ואינה נמחקת',
        'user-entry-collision': 'קובץ משתמש בשם שכבר קיים ביעד נשאר בגיבוי',
        'backup-unreadable': 'כשל בסריקת הגיבוי משאיר את קובצי המשתמש במקומם',
        'linked-library-root':
            'גיבוי שהוא קישור נשמר בלי להעביר קבצים מהיעד שלו',
        'late-user-entry': 'קובץ משתמש שנוצר לאחר סריקת הגיבוי נשמר',
        'success': 'החלפת הספרייה משמרת את כל קבצי המודל ונתוני ההדגשה',
        'no-model': 'התקנה בלי מודל קודם אינה יוצרת מודל ריק',
        'empty-model': 'תיקיית מודל ריקה אינה מכשילה את העדכון',
        'copy-fails': 'כשל העתקת מודל משאיר את הספרייה והמודל המקוריים',
        'root-pdf-collision-fails':
            'התנגשות PDF עם החבילה עוצרת לפני החלפת הספרייה',
        'pdf-copy-fails': 'כשל בשימור PDF קיים עוצר לפני החלפת הספרייה',
        'orphaned-bavli': 'גיבוי PDF מהחלפה שנקטעה משוחזר בהתקנה',
        'mkdir-fails': 'כשל יצירת תיקיית המודל עוצר לפני החלפת הספרייה',
        'swap-fails': 'כשל בהחלפת הספרייה משחזר גם את המודל הקיים',
        'occupied-staging': 'תיקיות חילוץ וקובצי גיבוי קיימים נשמרים',
        'staging-create-fails': 'כשל ביצירת תיקיית חילוץ עוצר לאחר ניסיון אחד',
        'staging-create-raced':
            'התנגשות ביצירה משאירה את התיקייה של המתקין השני',
        'staging-is-library': 'שם של תיקיית חילוץ יכול לשמש ספרייה מותאמת',
        'retry-swap-fails': 'התקנה חוזרת שומרת את עותקי הגיבוי היחידים',
        'rollback-fails': 'כשל בשחזור משאיר את הגיבוי ומתעד את נתיבו',
        'books-backup-fails':
            'כשל בגיבוי הספרייה שומר את המקור ומנקה את החילוץ',
        'extract-aborts': 'ביטול אחרי חילוץ חלקי מנקה את התיקיות הזמניות',
        'extract-raises': 'חריגה אחרי חילוץ חלקי מנקה בלי להחליף את החריגה',
        'missing-database': 'חבילה ללא מסד ספרים אינה נשארת בתיקיית החילוץ',
        'cleanup-fails': 'כשל מחיקה מתועד בלי להסתיר את כשל החילוץ',
        'cleanup-raises': 'חריגה בניקוי מתועדת בלי להחליף את חריגת החילוץ',
        'custom-path-success': 'ספרים ואינדקס מותקנים לצד היעדים שנבחרו',
        'custom-path-extract-raises':
            'כשל בנתיב ספרים מותאם מנקה גם אינדקס בנתיב נפרד',
        if (variant.parts) ...{
          'index-swap-fails': 'כשל בהחלפת האינדקס משחזר גם את הספרייה והמודל',
          'index-contains-library':
              'יעדי ספרים ואינדקס חופפים נעצרים לפני חילוץ',
          'index-target-reappears':
              'כשל בהחלפת אינדקס שומר גיבוי ויעד שנוצר בזמן ההחלפה',
          'no-index': 'עדכון ללא אינדקס משמר את האינדקס, הגיבוי והמודל הקיימים',
          'library-unpack-fails': 'כשל חילוץ מדווח מנקה את תיקיות ההכנה',
          'index-unpack-fails': 'כשל חילוץ אינדקס מנקה גם את הספרייה המוכנה',
          'index-extract-raises': 'חריגה בחילוץ אינדקס מנקה את שתי התיקיות',
          'index-backup-fails': 'כשל גיבוי אינדקס משחזר את הספרייה ומנקה חילוץ',
        },
      }.entries) {
        test(scenario.value, () async {
          final result = await Process.run(executable, [
            scenario.key,
            work.path,
          ]);
          expect(
            result.exitCode,
            0,
            reason: '${result.stdout}\n${result.stderr}',
          );
        }, skip: skip);
      }
    });
  }
}
