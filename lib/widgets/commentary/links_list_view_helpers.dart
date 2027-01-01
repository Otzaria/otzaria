part of 'links_list_view.dart';

@visibleForTesting
RenderSettings buildSelectedLinkRenderSettings({
  required SettingsState settingsState,
  required TextDisplayProfile displayProfile,
  required String searchText,
}) {
  return RenderSettings.fromProfile(
    displayProfile,
    searchText: searchText,
    fontSize: settingsState.commentatorsFontSize,
    fontFamily: settingsState.commentatorsFontFamily,
    fontWeight: settingsState.commentatorsFontBold ? FontWeight.bold : null,
    lineHeight: settingsState.lineHeight,
    justifyText: true,
    // חייב להתאים ל-partialWordMatch של הסינון, אחרת קישור נכנס לרשימה
    // בלי שההתאמה שהכניסה אותו מודגשת בו.
    partialWordHighlight: true,
  );
}

String _selectedLinkBookKey(Link link) =>
    '${link.targetSource.wireKey}_${link.targetCategoryId ?? ''}_${link.targetBookId ?? ''}';

@visibleForTesting
String buildSelectedLinkContentKey(Link link) => link.contentIdentityKey;

@visibleForTesting
String buildSelectedLinkInstanceKey(Link link) {
  final target = _selectedLinkBookKey(link);
  return '${link.path2}_${link.index1}_${link.index2}_${link.index2End ?? ''}_${link.heRef}_${link.start}_${link.end}_${link.connectionType}_$target';
}

/// זהות קטע היעד, כולל המסד והספר, בלי שורת המקור (index1).
@visibleForTesting
String buildSelectedLinkTargetKey(Link link) {
  final target = _selectedLinkBookKey(link);
  return '${link.path2}_${link.index2}_${link.index2End ?? ''}_${link.start}_${link.end}_${link.connectionType}_${link.targetFileType ?? ''}_$target';
}

/// מסיר קישורים כפולים לאותו קטע-יעד. הקטע המוצג פורש כמה שורות מקור, ואותו
/// קטע-יעד מקושר לעיתים מכמה מהן — בלי המיזוג הוא מופיע ברשימה כמה פעמים.
List<Link> dedupeLinksByTarget(
  List<Link> links, {
  Set<Link> sectionLinks = const {},
  Set<Link> preferredLinks = const {},
}) {
  final byTarget = <String, Link>{};
  final coveringRanges = lastSectionsByCoveringRange(links, sectionLinks);
  int priority(Link link) => preferredLinks.contains(link)
      ? 2
      : (sectionLinks.contains(link) || coveringRanges.containsKey(link)
            ? 1
            : 0);

  for (final link in links) {
    final key = buildSelectedLinkTargetKey(link);
    final previous = byTarget[key];
    if (previous == null || priority(link) > priority(previous)) {
      byTarget[key] = link;
    }
  }
  return byTarget.values.toList();
}

@visibleForTesting
String buildSelectedLinksSearchKey({
  required String searchQuery,
  required bool searchInContent,
  required List<Link> links,
  Set<String> selectedLinkTypes = const {},
  Set<Link> sectionLinks = const {},
  Set<Link> preferredLinks = const {},
}) {
  // רשימה אינה משתנה אחרי שנבנתה, ולכן הקלדה אינה גוזרת שוב את מפתחות כולה.
  final linksSignature = _linksSignatures[links] ??= links
      .map(buildSelectedLinkInstanceKey)
      .join('|');
  // סדר יציב — Set.toString() אינו מבטיח סדר, ומפתח מתחלף היה מרענן לשווא.
  final typesSignature = (selectedLinkTypes.toList()..sort()).join(',');
  String prioritySignature(Set<Link> group) => group.isEmpty
      ? ''
      : links.where(group.contains).map(buildSelectedLinkInstanceKey).join('|');
  return '${searchQuery}_$searchInContent|$typesSignature|$linksSignature'
      '|${prioritySignature(sectionLinks)}|${prioritySignature(preferredLinks)}';
}

final _linksSignatures = Expando<String>('linksSignature');

/// מפתחות צ׳יפי הסינון של [links], בסדר התצוגה. סוג בעל תווית משמעותית מקבל
/// צ׳יפ משלו; שאר הסוגים ([LinkTypes.eraGroupedTypes]) מקובצים לפי דור ספר
/// היעד. הסדר: סוגים ייעודיים (לפי [_typeChipOrder]) ואז דורות לפי סדר הדורות.
@visibleForTesting
List<String> buildLinkChipKeys(List<Link> links, {String? openBookTitle}) {
  final keys = <String>{};
  for (final link in links) {
    keys.addAll(
      CommentaryService.linkChipKeys(link, openBookTitle: openBookTitle),
    );
  }

  return keys.toList()..sort((a, b) {
    final eraA = CommentaryService.eraFromChipKey(a);
    final eraB = CommentaryService.eraFromChipKey(b);
    // דורות תמיד אחרי הסוגים הייעודיים.
    if ((eraA == null) != (eraB == null)) return eraA == null ? -1 : 1;
    if (eraA != null) return eraA.order.compareTo(eraB!.order);

    final indexA = _typeChipOrder.indexOf(a);
    final indexB = _typeChipOrder.indexOf(b);
    if (indexA != indexB) {
      if (indexA == -1) return 1;
      if (indexB == -1) return -1;
      return indexA.compareTo(indexB);
    }
    return a.compareTo(b);
  });
}

/// הבחירה האפקטיבית: רק מפתחות שקיימים בצ׳יפים. בחירה שאין לה אף צ׳יפ קיים
/// (הגדרה שנשמרה כשמפתחות הצ׳יפים היו אחרים) מוחזרת כריקה = הצג הכל.
@visibleForTesting
Set<String> effectiveSelectedLinkTypes({
  required Set<String> selectedTypes,
  required List<String> availableKeys,
}) {
  if (selectedTypes.isEmpty) return const {};
  final available = availableKeys.toSet();
  return selectedTypes.where(available.contains).toSet();
}

/// חתימת הכותרות שדורותיהן נטענו. גרסת המטמון נכללת כי אחרי `clearEraCache`
/// הכותרות זהות אך המטמון ריק, וטעינה מחדש נדרשת.
@visibleForTesting
String buildEraPreloadSignature(Set<String> titles) =>
    '${CommentaryService.eraCacheVersion}|${(titles.toList()..sort()).join('|')}';

/// קישורי ההפניה שמהם נבנים הצ׳יפים — כל קישורי חלון הקריאה, לא רק הנראים,
/// כדי ששורת הצ׳יפים לא תקפוץ בדפדוף והבחירה לא תתאפס.
@visibleForTesting
List<Link> chipSourceLinks(List<Link> links) => links
    .where(
      (link) =>
          !LinkTypes.isDependentTextLink(link.connectionType) &&
          link.start == null &&
          link.end == null,
    )
    .toList();

@visibleForTesting
const Key linkTypeChipsRowKey = Key('link_type_chips_row');

@visibleForTesting
const Key linkEraChipsRowKey = Key('link_era_chips_row');

/// מפתחות הצ׳יפים מפוצלים לשני צירי המיון: `types` (סוג הקישור) ו-`eras`
/// (דור המחבר). הסדר בתוך כל ציר נשמר כפי שהתקבל.
@visibleForTesting
({List<String> types, List<String> eras}) splitChipKeysByAxis(
  List<String> keys,
) {
  final types = <String>[];
  final eras = <String>[];
  for (final key in keys) {
    (LinkTypes.isEraKey(key) ? eras : types).add(key);
  }
  return (types: types, eras: eras);
}

/// הבחירה השמורה החדשה אחרי לחיצה על צ׳יפ. הצ׳יפים מציגים רק את הבחירה
/// האפקטיבית, ולכן מחילים את הדלתא על הבחירה השמורה המלאה — אחרת כל מפתח
/// שאינו קיים כרגע היה נמחק.
@visibleForTesting
Set<String> applyChipSelectionDelta({
  required Set<String> savedTypes,
  required Set<String> effectiveTypes,
  required Set<String> newSelection,
}) {
  final added = newSelection.difference(effectiveTypes);
  final removed = effectiveTypes.difference(newSelection);
  return savedTypes.union(added).difference(removed);
}

/// סדר הצ׳יפים של הסוגים הייעודיים. סוג שאינו כאן מוצג אחריהם, אלפביתית.
const List<String> _typeChipOrder = [
  // SOURCE הוא ספר הבסיס שממנו נפתח המפרש — המידע הישיר ביותר לקטע הנלמד.
  LinkTypes.source,
  LinkTypes.einMishpat,
  LinkTypes.sifreiMitzvot,
  LinkTypes.mesoratHashas,
  LinkTypes.mishnahInTalmud,
  LinkTypes.quotation,
  LinkTypes.law,
  LinkTypes.liturgy,
  LinkTypes.summary,
  LinkTypes.footnotes,
  LinkTypes.allusion,
  LinkTypes.altToc,
  // אחרון שבסוגים — חוצץ בין הסוגים הייעודיים לצ׳יפי הדורות שאחריהם.
  LinkTypes.onBookKey,
];
