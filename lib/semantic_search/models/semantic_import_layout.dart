/// המבנה שמסייע ההורדה מכין לחיפוש הסמנטי, ושהאפליקציה מזהה ב-`<root>`
/// (ההורה של תיקיית הספרייה, ראה `SemanticPaths.root`):
///
/// ```text
/// <root>/semantic-import/meivin-qa491-onnx/   קובצי המודל
/// <root>/semantic-import/vectors/              קובצי הוקטורים והמניפסט שלהם
/// ```
///
/// קובץ פשוט, בלי Flutter — גם `tool/release` קורא אותו.
library;

/// תיקיית הנתונים המוכנים, ליד תיקיית הספרייה.
const String kSemanticImportFolderName = 'semantic-import';

/// תת-התיקייה של סט הוקטורים בתוך [kSemanticImportFolderName].
const String kSemanticImportVectorsFolderName = 'vectors';

/// המאגר שבו מתפרסמים releases הוקטורים (`vectors-qa491-<תג הספרייה>`).
const String kSemanticVectorsRepository = 'Otzaria/SeforimLibrary';

/// קידומת ושם הסיום של מניפסט הוקטורים ב-release.
const String kSemanticVectorsManifestPrefix = 'otzaria-vectors-';
const String kSemanticVectorsManifestSuffix = '.manifest.json';

/// קובצי המפתחות שלצד סט במבנה של המנוע; המניפסט אינו מונה אותם.
const List<String> kSemanticKeyAssets = ['keys.olk', 'keys.oka'];

/// סיומת קובץ הסיבוב, שיש רק לסט שהמניפסט שלו נוקב בו.
const String kSemanticRotationSuffix = '.ivf.rot';

/// שם קובץ בלי נתיב.
bool isPlainSemanticFileName(String name) =>
    name.isNotEmpty &&
    name != '.' &&
    name != '..' &&
    !name.contains('/') &&
    !name.contains(r'\');

/// כתובת ההורדה של נכס ב-release הוקטורים של [libraryTag]; [releaseTagPrefix]
/// היא תחילית המשפחה.
String semanticVectorsAssetUrl(
  String libraryTag,
  String name, {
  String releaseTagPrefix = 'vectors-qa491-',
}) =>
    'https://github.com/$kSemanticVectorsRepository/releases/download/'
    '$releaseTagPrefix$libraryTag/$name';
