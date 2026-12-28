import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:kosher_dart/kosher_dart.dart';
import 'package:otzaria/core/external_link_launcher.dart';
import 'package:otzaria/book_common/view/book_author_biographies.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/external_catalog/repository/external_catalog_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/view/category_details_dialog.dart';
import 'package:otzaria/migration/models/category.dart' as migration_models;
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/text/app_inline_link.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_date_helpers.dart'
    show formatHebrewYear;
import 'package:otzaria/tools/biographies/models/biography.dart';
import 'package:otzaria/tools/biographies/repository/biographies_repository.dart';
import 'package:otzaria/tools/open_tool_tab.dart';
import 'package:otzaria/tools/tool_query.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/services/book_details_service.dart';
import 'package:otzaria/widgets/dialogs/dialogs_exports.dart';
import 'package:otzaria/utils/navigation/otzar_utils.dart';
import 'package:otzaria/widgets/misc/app_selection_area.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:otzaria/widgets/feedback/app_scrollbar.dart';

// ביטוי רגולרי להסרת תווים מפרידים (מקפים, קווים תחתונים, רווחים)
final _sourceNormalizationRegex = RegExp(r'[-_\s]');

/// נכס הלוגו של "ים החכמה" — לוגו צבעוני, מוצג בצבעיו המקוריים.
const String kYamHaHachmaLogoAsset = 'assets/logo_books/yam_hahachma.svg';

/// לוגואים שמוצגים בצבעיהם המקוריים; כל השאר נצבעים בצבע הטקסט, כך שנראים
/// היטב גם בערכת נושא כהה (כמו בהגדרות → אודות).
const _originalColorLogos = {
  kYamHaHachmaLogoAsset,
  'assets/logo_books/ToratEmet.svg',
  'assets/logo_books/Orayta.svg',
  'assets/logo_books/wikisource.svg',
  'assets/logo_books/hameshiv.svg',
};

// מיפוי שמות המקורות לטקסט בעברית, קישור ולוגו (ללא כפילויות).
// logo ריק = אין לוגו למקור. תמונות הלוגו ב-assets/logo_books.
const _sourceMappings = {
  'sefaria': (
    text: 'ספריא',
    url: 'https://www.sefaria.org/texts',
    logo: 'assets/logo_books/safria.svg',
  ),
  'benyehuda': (text: 'פרוייקט בן י.', url: 'https://benyehuda.org/', logo: ''),
  'dicta': (
    text: 'ספריית דיקטה',
    url: 'https://library.dicta.org.il/',
    logo: 'assets/logo_books/dicta.svg',
  ),
  'onyourway': (
    text: 'ובלכתך בדרך',
    url: 'https://mobile.tora.ws/',
    logo: 'assets/logo_books/OnYourWay.svg',
  ),
  'orayta': (
    text: 'אורייתא',
    url: 'https://github.com/MosheWagner/Orayta-Books',
    logo: 'assets/logo_books/Orayta.svg',
  ),
  'tashma': (
    text: 'תא שמע',
    url: 'https://tashma.co.il/',
    logo: 'assets/logo_books/tashma.svg',
  ),
  'pninim': (
    text: 'פנינים',
    url: 'https://pninim.org/',
    logo: 'assets/logo_books/pninim.svg',
  ),
  'wikisource': (
    text: 'ויקיטקסט',
    url: 'https://he.wikisource.org/wiki',
    logo: 'assets/logo_books/wikisource.svg',
  ),
  'wikijewishbooks': (
    text: 'אוצר הספרים היהודי השיתופי',
    url: 'https://wiki.jewishbooks.org.il/',
    logo: 'assets/logo_books/JewishBook.svg',
  ),
  'nationallibrary': (
    text: 'יד הרמב"ם',
    url: 'https://fjms.genizah.org/',
    logo: 'assets/logo_books/friedberg.svg',
  ),
  'toratemet': (
    text: 'תורת אמת',
    url: 'https://www.toratemetfreeware.com/index.html',
    logo: 'assets/logo_books/ToratEmet.svg',
  ),
  'hameshiv': (
    text: 'המשיב',
    url: 'https://hameshiv.com',
    logo: 'assets/logo_books/hameshiv.svg',
  ),
  // רישיון "ים החכמה" מחייב להציג את שם המאגר, הלוגו וקישור אליו
  // בכל מקום שבו מוצג מקור הספר.
  'yamhahachma': (
    text: 'ים החכמה',
    url: 'https://github.com/torahtyh/yam-HaHachma',
    logo: kYamHaHachmaLogoAsset,
  ),
  'morebooks': (
    text: 'ספרים פרטיים או מקורות נוספים',
    url: '',
    logo: '',
  ),
  'ksk': (text: 'קובץ שיטות קמאי', url: '', logo: ''),
  'beitaharonveyisrael': (
    text: 'מכון בית אהרן וישראל',
    url: 'https://machon.co.il/',
    logo: 'assets/logo_books/machon.svg',
  ),
  'unknown': (text: 'מקור לא ידוע', url: '', logo: ''),
};

/// המרת שם המקור לטקסט מתאים עם קישור
/// תומך בשמות המקורות כפי שהם מאוחסנים ב-DB (case-insensitive)
({String text, String url, String logo}) getSourceDisplayInfo(String source) {
  // נרמול המחרוזת: הסרת רווחים, המרה לאותיות קטנות והסרת תווים מפרידים
  final normalized = source.toLowerCase().replaceAll(
    _sourceNormalizationRegex,
    '',
  );

  var key = normalized;

  // טיפול מיוחד ב-ToratEmet (בגלל בעיה עם תווים)
  if (key.contains('toratemet')) {
    key = 'toratemet';
  }
  // טיפול בסיומת 'tootzaria' שנוספה לחלק מהמקורות ב-DB
  else if (key.endsWith('tootzaria') && key != 'tootzaria') {
    key = key.substring(0, key.length - 'tootzaria'.length);
  }

  // חיפוש במיפוי, אם לא נמצא - מחזירים את המקור המקורי
  return _sourceMappings[key] ?? (text: source, url: '', logo: '');
}

/// קישור הבית של "תא שמע"
const _tashmaUrl = 'https://tashma.co.il/';

/// בודק האם מקור הספר הוא "תא שמע".
/// הנרמול המאוחד מזהה גם וריאציות כתיב של שם תיקיית המקור.
bool isTashmaSource(String? sourceFolder) {
  final normalized = (sourceFolder ?? '').toLowerCase().replaceAll(
    _sourceNormalizationRegex,
    '',
  );
  return normalized.contains('tashma');
}

/// נקודת הזרקה לבדיקות: ספרי אוצר החכמה הממופים לספר אוצריא.
@visibleForTesting
Future<List<ExternalLibraryBook>> Function(int otzariaId)
otzarBooksForOtzariaId = (id) =>
    ExternalCatalogRepository.instance.getOtzarBooksForOtzariaId(id);

/// נקודת הזרקה לבדיקות: פתיחת ספר באוצר החכמה (בתוכנה או באתר).
@visibleForTesting
Future<bool> Function(int? bookId, String link) openOtzarBook = (
  bookId,
  link,
) => OtzarUtils.openBook(bookId, link);

/// מציג את כל פרטי הספר הזמינים, גם מחוץ לקורא הטקסט.
Future<void> showBookDetailsDialog(
  BuildContext context,
  Book book, {
  BookInformation? information,
}) {
  final direction = Directionality.of(context);
  return showDialogUntilTornDown<void>(
    context: context,
    builder: (_) => Directionality(
      textDirection: direction,
      child: _BookDetailsDialog(
        book: book,
        information: information,
        openBiography: (dialogContext, id) {
          Navigator.of(dialogContext).pop();
          if (context.mounted) {
            openToolTabById(
              context,
              'builtin.biographies',
              query: ToolQuery.biography(id),
            );
          }
        },
      ),
    ),
  );
}

/// "אודות הספר". תיאור מדף מחליף את תוכן החלון במקום להיפתח בחלון מעליו,
/// וכל דרכי הסגירה מחזירות ממנו לספר. תוכן הספר נשאר בנוי מתחתיו, ולכן החזרה
/// מיידית ובאותו מקום גלילה.
class _BookDetailsDialog extends StatefulWidget {
  const _BookDetailsDialog({
    required this.book,
    required this.openBiography,
    this.information,
  });

  final Book book;
  final BookInformation? information;
  final void Function(BuildContext, String) openBiography;

  @override
  State<_BookDetailsDialog> createState() => _BookDetailsDialogState();
}

class _BookDetailsDialogState extends State<_BookDetailsDialog> {
  Category? _shelf;

  void _openShelf(Category shelf) {
    final focused = FocusManager.instance.primaryFocus;
    // רשומת היסטוריה בתוך ה-route: X, "סגור", Escape ולחיצה בחוץ סוגרים אותה
    // לפני החלון, וסגירת חלון התוכנה אינה נעצרת בה.
    ModalRoute.of(context)!.addLocalHistoryEntry(
      LocalHistoryEntry(
        onRemove: () {
          if (!mounted) return;
          setState(() => _shelf = null);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && (focused?.context?.mounted ?? false)) {
              focused!.requestFocus();
            }
          });
        },
      ),
    );
    setState(() => _shelf = shelf);
  }

  @override
  Widget build(BuildContext context) {
    final shelf = _shelf;
    return AppDialog.singleAction(
      title: shelf == null ? 'אודות הספר' : CategoryDetailsContent.dialogTitle,
      icon: shelf == null
          ? OtzariaIcons.book_information_24_regular
          : CategoryDetailsContent.dialogIcon,
      size: AppDialogSize.medium,
      confirmText: 'סגור',
      customContent: Stack(
        fit: StackFit.passthrough,
        children: [
          Visibility(
            visible: shelf == null,
            maintainState: true,
            // בלעדיו הבועית של הקישור קופאת באמצע ההיעלמות, מעל המדף.
            maintainAnimation: true,
            child: _BookDetailsDialogContent(
              book: widget.book,
              information: widget.information,
              openBiography: widget.openBiography,
              openShelf: _openShelf,
            ),
          ),
          if (shelf != null) CategoryDetailsContent(category: shelf),
        ],
      ),
    );
  }
}

class _BookDetailsDialogContent extends StatefulWidget {
  final Book book;
  final BookInformation? information;

  final void Function(BuildContext, String) openBiography;
  final ValueChanged<Category> openShelf;

  const _BookDetailsDialogContent({
    required this.book,
    required this.openBiography,
    required this.openShelf,
    this.information,
  });

  @override
  State<_BookDetailsDialogContent> createState() =>
      _BookDetailsDialogContentState();
}

class _BookDetailsDialogContentState extends State<_BookDetailsDialogContent> {
  late final Future<BookInformation> _informationFuture;
  final _scroll = ScrollController();
  List<ExternalLibraryBook> _otzarBooks = const [];
  List<Biography> _authorBiographies = const [];
  final _biographies = BiographiesRepository.instance;

  @override
  void dispose() {
    _biographies.removeListener(_refreshAuthorBiographies);
    _scroll.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    final information = widget.information;
    _informationFuture = information != null
        ? Future.value(information)
        : BookDetailsService().getBookInformation(widget.book);
    _biographies.addListener(_refreshAuthorBiographies);
    _refreshAuthorBiographies();
    // המיפוי ממופתח במזהי seforim.db; מזהה של מסד אחר חופף להם ואינו אותו ספר.
    final otzariaId = widget.book.isOfficialLibraryBook ? widget.book.id : null;
    if (otzariaId != null) {
      otzarBooksForOtzariaId(otzariaId).then(
        (books) {
          if (mounted && books.isNotEmpty) setState(() => _otzarBooks = books);
        },
        onError: (Object error) =>
            debugPrint('Otzar HaChochma mapping failed: $error'),
      );
    }
  }

  void _refreshAuthorBiographies() {
    _informationFuture.then(_loadAuthorBiographies, onError: (Object _) {});
  }

  Future<void> _loadAuthorBiographies(BookInformation information) async {
    final revision = _biographies.revision;
    final names = information.catalogAuthorNames;
    if (!mounted || names.isEmpty) return;
    try {
      final found = await _biographies.forCatalogAuthors(names);
      final authors = found.values.toSet().toList();
      if (mounted &&
          revision == _biographies.revision &&
          (authors.isNotEmpty || _authorBiographies.isNotEmpty)) {
        setState(() => _authorBiographies = authors);
      }
    } catch (e) {
      debugPrint('Author biographies unavailable: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    // פס הגלילה והגלילה קיימים מהפריים הראשון והתוכן נטען בתוכם: פס גלילה
    // שנבנה רק אחרי שהמידע הגיע לא צויר בכלל. פס קבוע, כי תיאור מורחב ארוך
    // חותך את הכרטיסים שמתחתיו ובלי פס אין סימן לכך שיש המשך.
    return SizedBox(
      width: 500,
      child: AppScrollbar(
        controller: _scroll,
        thumbVisibility: true,
        child: SingleChildScrollView(
          controller: _scroll,
          child: FutureBuilder<BookInformation>(
            future: _informationFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const SizedBox(
                  height: 120,
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              if (snapshot.hasError || snapshot.data == null) {
                return const Text('לא ניתן לטעון את מידע הספר.');
              }
              return _buildBookDetailsContent(
                context,
                widget.book,
                snapshot.data!,
                _otzarBooks,
                _authorBiographies,
                (id) => widget.openBiography(context, id),
                widget.openShelf,
              );
            },
          ),
        ),
      ),
    );
  }
}

Widget _buildBookDetailsContent(
  BuildContext context,
  Book book,
  BookInformation information,
  List<ExternalLibraryBook> otzarBooks,
  List<Biography> authorBiographies,
  ValueChanged<String> openBiography,
  ValueChanged<Category> openShelf,
) {
  final bookDetails = information.fileDetails;
  final bookSource = information.source ?? 'לא נמצא מקור';
  final sourceInfo = getSourceDisplayInfo(bookSource);
  // שם הספק של תוסף אינו עובר את מיפוי המקורות: אחרת תוסף ששמו כשם מקור
  // מוכר היה מקבל את הלוגו והקישור של אותו מקור.
  final pluginProviderName = information.pluginProviderName;
  final isTashma = pluginProviderName == null && isTashmaSource(bookSource);
  final mergedDescription = splitShortAndFullDescription(
    information.shortDescription,
    information.fullDescription,
  );
  final hasPath =
      bookDetails['נתיב הקובץ'] != BookDetailsService.bookNotFoundText;

  // "דור" במסד (ראשונים, אחרונים...) הוא התקופה של הספר.
  final era =
      [
            information.generation,
            book.heEra,
          ]
          .map((value) => value?.trim())
          .firstWhere(
            (value) => value != null && value.isNotEmpty,
            orElse: () => null,
          );

  // שורות הפרטים; כרטיס שאין בו שורות לא מוצג.
  final facts = <Widget>[
    if (era != null && era.isNotEmpty)
      DetailsInfoSection(
        icon: FluentIcons.history_24_regular,
        title: 'תקופה:',
        value: era,
      ),
    if (information.categories != null)
      DetailsInfoSection(
        title: 'מדף:',
        icon: FluentIcons.folder_24_regular,
        value: information.categories!,
        valueChild: _shelfPath(information, openShelf),
      ),
    if (book.compDateStringHe != null && book.compDateStringHe!.isNotEmpty)
      DetailsInfoSection(
        title: 'תאריך חיבור:',
        icon: OtzariaIcons.calendar_24_regular,
        value: book.compDateStringHe!,
      ),
    if (book.compPlaceStringHe != null && book.compPlaceStringHe!.isNotEmpty)
      DetailsInfoSection(
        title: 'מקום חיבור:',
        icon: FluentIcons.location_24_regular,
        value: book.compPlaceStringHe!,
      ),
    if (information.publicationDates.isNotEmpty)
      DetailsInfoSection(
        title: 'תאריך פרסום:',
        icon: FluentIcons.print_24_regular,
        value: information.publicationDates
            .map(hebrewPublicationDate)
            .join(', '),
      ),
    if (information.publicationPlaces.isNotEmpty)
      DetailsInfoSection(
        title: 'מקום פרסום:',
        icon: FluentIcons.building_24_regular,
        value: information.publicationPlaces.join(', '),
      ),
    if (information.topics.isNotEmpty)
      DetailsInfoSection(
        title: 'נושאים:',
        icon: FluentIcons.tag_24_regular,
        value: information.topics.join(', '),
      ),
    for (final mapped in otzarBooks)
      DetailsInfoSection(
        title: otzarBooks.length == 1
            ? 'אוצר החכמה'
            : 'אוצר החכמה – ${_otzarBookLabel(mapped, otzarBooks)}',
        icon: OtzariaIcons.book_24_regular,
        value: 'פתח באוצר החכמה',
        tapTooltip: 'פתיחה בתוכנת אוצר החכמה כשהספר על הכונן, אחרת באתר',
        onTap: () => _openInOtzar(mapped),
      ),
  ];

  const gap = SizedBox(height: AppTokens.spaceMD);
  return AppSelectionArea(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DetailsHeading(
          title: book.title,
          subtitle: information.authors.join(', '),
        ),
        gap,
        if (authorBiographies.isNotEmpty) ...[
          BookAuthorBiographies(
            biographies: authorBiographies,
            openBiography: openBiography,
          ),
          gap,
        ],
        if (facts.isNotEmpty) ...[
          DetailsCard(
            title: 'פרטי הספר',
            icon: OtzariaIcons.book_information_24_regular,
            children: facts,
          ),
          gap,
        ],
        if (mergedDescription != null) ...[
          DetailsCard(
            title: 'תיאור',
            icon: FluentIcons.document_text_24_regular,
            children: [
              _MergedDescriptionSection(
                lead: mergedDescription.lead,
                rest: mergedDescription.rest,
              ),
            ],
          ),
          gap,
        ] else if (information.shortDescription != null ||
            information.fullDescription != null) ...[
          DetailsCard(
            title: 'תיאור',
            icon: FluentIcons.document_text_24_regular,
            children: [
              if (information.shortDescription != null)
                DetailsText(information.shortDescription!, bold: true),
              if (information.fullDescription != null)
                DetailsText(information.fullDescription!),
            ],
          ),
          gap,
        ],
        DetailsCard(
          title: 'מקור הספר',
          icon: OtzariaIcons.book_information_24_filled,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(
                vertical: AppTokens.spaceSMD,
              ),
              child: pluginProviderName != null
                  ? Text('ספר מתוסף: $pluginProviderName')
                  : isTashma
                  ? const _TashmaCopyrightNotice()
                  : _SourceCredit(info: sourceInfo),
            ),
            if (hasPath) _buildFilePathSection(bookDetails['נתיב הקובץ']!),
          ],
        ),
      ],
    ),
  );
}

/// גם לאותו כרך יש מהדורות; פרטים נוספים נדרשים רק כשהכותר והשנה חופפים.
String _otzarBookLabel(
  ExternalLibraryBook mapped,
  List<ExternalLibraryBook> books,
) {
  String baseLabel(ExternalLibraryBook entry) {
    final years = entry.pubDate?.trim() ?? '';
    return years.isEmpty ? entry.title : '${entry.title} ($years)';
  }

  final label = baseLabel(mapped);
  if (books.where((entry) => baseLabel(entry) == label).length < 2) {
    return label;
  }
  final details = [mapped.author, mapped.pubPlace].nonNulls
      .map((value) => value.trim())
      .where((value) => value.isNotEmpty)
      .join(', ');
  return details.isEmpty ? label : '$label – $details';
}

Future<void> _openInOtzar(ExternalLibraryBook book) async {
  if (!await openOtzarBook(book.id, book.link)) {
    UiSnack.showError(LibraryMessages.cannotOpenLinkInBrowser);
  }
}

/// שם המקור כפי שמוצג למשתמש: לוגו, שם המאגר, והכל לחיץ כקישור לאתר המקור כשקיים.
class _SourceCredit extends StatelessWidget {
  const _SourceCredit({required this.info});

  final ({String text, String url, String logo}) info;

  Future<void> _openSource() async {
    final uri = Uri.parse(info.url);
    if (await canLaunchUrl(uri)) {
      await launchExternalUrl(uri);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasUrl = info.url.isNotEmpty;
    final label = Text(
      info.text,
      style: hasUrl ? AppInlineLink.styleOf(context) : null,
    );

    final content = info.logo.isEmpty
        ? label
        : Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              _SourceLogo(logo: info.logo, semanticsLabel: info.text),
              const SizedBox(width: 8),
              Flexible(child: label),
            ],
          );

    if (!hasUrl) return content;
    return InkWell(onTap: _openSource, child: content);
  }
}

/// לוגו מקור בצבעיו המקוריים, או בצבע הטקסט (ראו [_originalColorLogos]).
class _SourceLogo extends StatelessWidget {
  const _SourceLogo({required this.logo, required this.semanticsLabel});

  final String logo;
  final String semanticsLabel;

  @override
  Widget build(BuildContext context) {
    return SvgPicture.asset(
      logo,
      height: 36,
      semanticsLabel: semanticsLabel,
      colorFilter: _originalColorLogos.contains(logo)
          ? null
          : ColorFilter.mode(
              Theme.of(context).colorScheme.onSurface,
              BlendMode.srcIn,
            ),
    );
  }
}

/// נתיב קובץ בספריית אוצריא כפי שמוצג למשתמש: בלי הקידומת `אוצריא/` ובלי
/// הסיומת. מחזיר null לנתיב שאינו בספרייה (למשל נתיב מוחלט של ספר אישי).
String? libraryDisplayPath(String filePath) {
  const libraryPrefix = 'אוצריא/';
  if (!filePath.startsWith(libraryPrefix)) return null;
  final relative = filePath.substring(libraryPrefix.length);
  final lastSlash = relative.lastIndexOf('/');
  final lastDot = relative.lastIndexOf('.');
  return lastDot > lastSlash ? relative.substring(0, lastDot) : relative;
}

final _yearOnly = RegExp(r'^\d{4}$');

/// ערך קטן מזה אינו שנת דפוס סבירה (ראשית הדפוס העברי במאה ה-15).
const _minGregorianYear = 1400;

/// שנת פרסום לועזית ב-DB (למשל "1884") כשנה עברית, עם הלועזית בסוגריים.
/// המרה לפי אמצע השנה הלועזית; ערך שאינו שנה לועזית סבירה נשאר כמות שהוא —
/// גם שנה עברית בת ארבע ספרות (למשל 5644) לא תומר.
String hebrewPublicationDate(String date) {
  final value = date.trim();
  if (!_yearOnly.hasMatch(value)) return value;
  final year = int.parse(value);
  if (year < _minGregorianYear || year > DateTime.now().year + 1) return value;
  final hebrewYear = JewishDate.fromDateTime(
    DateTime(year, 7, 1),
  ).getJewishYear();
  return '${formatHebrewYear(hebrewYear)} ($value)';
}

/// תווים שמתעלמים מהם בבדיקה אם התיאור הארוך פותח בקצר: רווחים (כולל
/// רווח קשיח), פיסוק וגרשיים בצורותיהם השונות.
final _descriptionNoise = RegExp(r'''[\s.,;:!?\-–—"'״׳“”‘’()]''');

final _descriptionQuotes = RegExp(r'''["'״׳“”‘’]''');

/// מפצל את התיאור לקצר (מודגש) ולהמשך הארוך, כשהתיאור הארוך פותח בקצר.
/// מחזיר null כשאין מה למזג (אחד מהם חסר/ריק, או שהארוך אינו פותח בקצר),
/// ואז מוצגים שני השדות כמו קודם. ההשוואה מתעלמת מרווחים, פיסוק וגרשיים.
({String lead, String rest})? splitShortAndFullDescription(
  String? shortDescription,
  String? fullDescription,
) {
  final lead = shortDescription?.trim() ?? '';
  final full = fullDescription?.trim() ?? '';
  final leadEnd = _endOfLead(lead, full);
  if (leadEnd == null) return null;
  // תיאור ארוך שפותח בקצר ממשיך לרוב אחריו בנקודה או בפסיק; הם לא פותחים את
  // הפסקה החדשה.
  final rest = full
      .substring(leadEnd)
      .replaceFirst(RegExp(r'^[\s.,;:\-–—]+'), '');
  return (lead: lead, rest: rest);
}

/// המיקום ב-[full] שבו מסתיים [lead], או null כש-[full] אינו פותח בו.
int? _endOfLead(String lead, String full) {
  final wanted = lead.replaceAll(_descriptionNoise, '');
  if (wanted.isEmpty) return null;
  if (full.startsWith(lead)) return lead.length;
  var matched = 0;
  for (var i = 0; i < full.length; i++) {
    if (_descriptionNoise.hasMatch(full[i])) continue;
    if (full[i] != wanted[matched]) return null;
    if (++matched == wanted.length) {
      final suffix = lead.substring(lead.lastIndexOf(wanted[matched - 1]) + 1);
      final end = i + 1 + suffix.length;
      return end <= full.length &&
              full.substring(i + 1, end).replaceAll(_descriptionQuotes, '"') ==
                  suffix.replaceAll(_descriptionQuotes, '"')
          ? end
          : null;
    }
  }
  return null;
}

/// גודל מה שבסוגריים עגולים וגודל ההמשך והמרובעים, יחסית לגודל התיאור.
const _roundScale = 0.78;
const _bracketScale = 0.92;

final _parenthetical = RegExp(r'\([^()]*\)|\[[^\[\]]*\]');

/// קטעי טקסט של תיאור: מה שבסוגריים עגולים מוקטן ועמום, ומה שבמרובעים מוקטן
/// מעט. אף אחד מהם אינו מודגש.
List<InlineSpan> descriptionSpans(
  String text,
  double fontSize,
  Color mutedColor,
) {
  final spans = <InlineSpan>[];
  var from = 0;
  for (final match in _parenthetical.allMatches(text)) {
    if (match.start > from) {
      spans.add(TextSpan(text: text.substring(from, match.start)));
    }
    final round = text[match.start] == '(';
    spans.add(
      TextSpan(
        text: match.group(0),
        style: TextStyle(
          fontSize: fontSize * (round ? _roundScale : _bracketScale),
          fontWeight: FontWeight.normal,
          color: round ? mutedColor : null,
        ),
      ),
    );
    from = match.end;
  }
  if (from < text.length) spans.add(TextSpan(text: text.substring(from)));
  return spans;
}

/// תיאור הספר בלי כותרות: הקצר בהדגשה מעודנת (כמו ערכי שורות הפרטים), ואחריו
/// (בפסקה חדשה) המשך הארוך בכתב מוקטן מעט.
class _MergedDescriptionSection extends StatelessWidget {
  const _MergedDescriptionSection({required this.lead, required this.rest});

  final String lead;
  final String rest;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const restSize = AppTokens.fontMD * _bracketScale;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppTokens.spaceSMD),
      child: Text.rich(
        TextSpan(
          style: TextStyle(
            fontSize: AppTokens.fontMD,
            height: 1.4,
            color: scheme.onSurface,
          ),
          children: [
            TextSpan(
              style: const TextStyle(fontWeight: FontWeight.w600),
              children: descriptionSpans(
                lead,
                AppTokens.fontMD,
                scheme.onSurfaceVariant,
              ),
            ),
            if (rest.isNotEmpty) ...[
              const TextSpan(text: '\n\n'),
              TextSpan(
                style: const TextStyle(fontSize: restSize),
                children: descriptionSpans(
                  rest,
                  restSize,
                  scheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// נתיב המדף שכל צלע בו פותחת את תיאור המדף שלה; null כשאין מה לפתוח, או
/// כשהנתיב המוצג אינו נתיב הספר במסד.
Widget? _shelfPath(
  BookInformation information,
  ValueChanged<Category> openShelf,
) {
  final shelves = information.shelves;
  final titles = shelves.map((shelf) => shelf.title);
  final shown = information.categories;
  if (shown != titles.join(', ') && shown != titles.join('/')) return null;
  if (!shelves.any(_hasDescription)) return null;
  return _ShelfPath(shelves: shelves, openShelf: openShelf);
}

bool _hasDescription(migration_models.Category shelf) =>
    (shelf.heDesc ?? '').trim().isNotEmpty ||
    (shelf.heShortDesc ?? '').trim().isNotEmpty;

class _ShelfPath extends StatelessWidget {
  const _ShelfPath({required this.shelves, required this.openShelf});

  final List<migration_models.Category> shelves;
  final ValueChanged<Category> openShelf;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      children: [
        for (final (index, shelf) in shelves.indexed)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: AppInlineLink(
                  text: shelf.title,
                  tooltip: 'תיאור המדף',
                  onTap: _hasDescription(shelf)
                      ? () => openShelf(
                          Category(
                            title: shelf.title,
                            description: shelf.heDesc ?? '',
                            shortDescription: shelf.heShortDesc ?? '',
                            order: shelf.orderIndex,
                            subCategories: [],
                            books: [],
                            parent: null,
                          ),
                        )
                      : null,
                ),
              ),
              if (index < shelves.length - 1) const Text(', '),
            ],
          ),
      ],
    );
  }
}

Widget _buildFilePathSection(String filePath) {
  final libraryPath = libraryDisplayPath(filePath);
  return DetailsInfoSection(
    title: 'נתיב הקובץ:',
    icon: FluentIcons.folder_open_24_regular,
    value: libraryPath ?? filePath,
    valueDirection: libraryPath == null ? TextDirection.ltr : null,
    block: true,
  );
}

/// נוסח זכויות היוצרים עבור ספרי "תא שמע".
/// המילים "תא שמע" מוצגות כקישור לאתר תא שמע.
class _TashmaCopyrightNotice extends StatefulWidget {
  const _TashmaCopyrightNotice();

  @override
  State<_TashmaCopyrightNotice> createState() => _TashmaCopyrightNoticeState();
}

class _TashmaCopyrightNoticeState extends State<_TashmaCopyrightNotice> {
  late final TapGestureRecognizer _recognizer;

  @override
  void initState() {
    super.initState();
    _recognizer = TapGestureRecognizer()
      ..onTap = () async {
        final uri = Uri.parse(_tashmaUrl);
        if (await canLaunchUrl(uri)) {
          await launchExternalUrl(uri);
        }
      };
  }

  @override
  void dispose() {
    _recognizer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final notice = Text.rich(
      TextSpan(
        children: [
          const TextSpan(text: 'כל הזכויות שמורות ל'),
          TextSpan(
            text: 'תא שמע',
            style: AppInlineLink.styleOf(context),
            recognizer: _recognizer,
          ),
          const TextSpan(
            text:
                '. השימוש מותר במסגרת תוכנת אוצריא בלבד. '
                'אין לבצע שימוש אחר ללא אישור.',
          ),
        ],
      ),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const _SourceLogo(
          logo: 'assets/logo_books/tashma.svg',
          semanticsLabel: 'תא שמע',
        ),
        const SizedBox(width: 8),
        Flexible(child: notice),
      ],
    );
  }
}
