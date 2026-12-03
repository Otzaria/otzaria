import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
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
  if (compiler == null &&
      Platform.environment['OTZARIA_REQUIRE_INSTALLER_PASCAL_TESTS'] == '1') {
    throw StateError('FPC is required for installer preservation tests in CI');
  }
  final pdfHelper = File('installer/preserve_library_pdfs.iss')
      .readAsStringSync()
      .replaceAll('\r\n', '\n');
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

      test('PDF enumeration validates the native end-of-list error', () {
        expect(
          pdfHelper,
          contains("external 'FindNextFileW@kernel32.dll stdcall'"),
        );
        expect(pdfHelper, contains('ErrorCode := DLLGetLastError();'));
        expect(pdfHelper, contains('Result := ErrorCode = 18;'));
        expect(pdfHelper, contains('finally\n    PdfFindClose(Handle);'));
      });

      test('PDF preservation is checked before backing up the old books', () {
        expect(script, contains('#include "preserve_library_pdfs.iss"'));
        expect(
          swap.indexOf('CopyExistingLibraryPdfs('),
          allOf(
            isNonNegative,
            lessThan(swap.indexOf('RenameFile(${variant.oldBooks}')),
          ),
        );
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
            .replaceFirst(
              '{PDF_FIND_TYPES}',
              File('installer/preserve_library_pdf_types.iss')
                  .readAsStringSync(),
            )
            .replaceFirst('{PARTS_VARIANT}', '${variant.parts}')
            .replaceFirst('{INSTALL_ROUTINE}', variant.invoke)
            .replaceFirst(
              '{EXTRACTED_ROUTINES}',
              [
                _routine(helper, 'function CopySemanticModelDirectory('),
                _routine(pdfHelper, 'function PdfFindName('),
                _routine(pdfHelper, 'function CopyExistingLibraryPdfs('),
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
        'success': 'החלפת הספרייה משמרת את כל קבצי המודל ונתוני ההדגשה',
        'no-model': 'התקנה בלי מודל קודם אינה יוצרת מודל ריק',
        'empty-model': 'תיקיית מודל ריקה אינה מכשילה את העדכון',
        'pdf-next-fails':
            'שגיאת enumeration אחרי PDF ראשון עוצרת לפני החלפה ומחיקת גיבוי',
        'pdf-reparse': 'reparse עוצר לפני החלפת הספרייה',
        'pdf-list-fails': 'כשל קריאת רשימת PDF משאיר את הספרייה המקורית',
        'pdf-copy-fails': 'כשל העתקת PDF שומר את הספרייה ואת הקבצים המקוריים',
        'copy-fails': 'כשל העתקת מודל משאיר את הספרייה והמודל המקוריים',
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
        if (!variant.parts)
          'catalog-extract-aborts':
              'כשל בחילוץ מסד נלווה מנקה גם קבצים שחולצו קודם',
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
