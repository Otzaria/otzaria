import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:otzaria/library_update/services/companion_assets_service.dart';
import 'package:otzaria/library_update/services/update_error_log.dart';

import 'mirror_read_monitor.dart';

/// סימון הגרסה של פריט נלווה במראה: ה-digest של הנכס, ובהיעדרו תג ה-release.
class CompanionMarker {
  const CompanionMarker({
    required this.tag,
    this.digest,
    this.assetDigests = const {},
    this.publishedAt,
  });

  final String tag;
  final String? digest;

  /// `published_at` של ה-release, או `null` כשחסר או פגום.
  final DateTime? publishedAt;

  /// ה-digest של כל נכסי הפריט ב-release, כדי לשייך אליו גם נכס חלופי.
  final Set<String> assetDigests;

  /// הסימון המותקן יכול להיות תג (התקנות ישנות) או digest, ושניהם זהים.
  bool matches(String? marker) =>
      marker != null &&
      marker.isNotEmpty &&
      (marker == digest || marker == tag);

  bool identifies(String marker) =>
      matches(marker) || assetDigests.contains(marker);
}

/// מה מותקן בפועל מפריט נלווה.
sealed class InstalledCompanion {
  const InstalledCompanion();
}

/// אין קובץ שמיש.
final class AbsentCompanion extends InstalledCompanion {
  const AbsentCompanion();
}

/// יש קובץ שמיש עם סימון גרסה תקין: תג או digest. כשיש [contentDigest] הוא
/// מזהה את העותק במקום הסימון, שאולי לא עודכן אחרי החלפת הקובץ.
final class MarkedCompanion extends InstalledCompanion {
  const MarkedCompanion(this.marker, [this.contentDigest]);

  final String marker;
  final Future<String?> Function()? contentDigest;
}

/// יש קובץ שמיש בלי סימון תקין (למשל עותק פרופיל או חבילה באפליקציה).
/// [contentDigest] מחשב את ה-sha256 של תוכנו, או `null` כשאי אפשר לקרוא.
final class UnmarkedCompanion extends InstalledCompanion {
  const UnmarkedCompanion(this.contentDigest);

  final Future<String?> Function() contentDigest;
}

/// איך שער המראה קורא פריט אחד: מה במראה, ומה מותקן.
class MirrorCompanionProbe {
  const MirrorCompanionProbe({
    required this.onMirror,
    required this.installed,
    this.releases,
    this.staged,
    this.followsItem,
    this.baseline,
    this.followedBaseline,
  });

  /// זורק כשהפריט אינו במראה או שאי אפשר לקרוא אותו.
  final Future<CompanionMarker> Function() onMirror;

  final Future<InstalledCompanion> Function() installed;

  /// כל ה-releases שבמראה, לשיוך digest מותקן לתג שלו.
  final Future<List<CompanionMarker>> Function()? releases;

  /// עותק שהורד וממתין להחלפה; גם הוא אינו יכול להידרס בגרסה ישנה.
  final Future<InstalledCompanion> Function()? staged;

  /// פריט בלי תגים משלו: הגרסה שלו היא התג של הפריט הזה שאיתו הגיע.
  final CompanionItem? followsItem;

  /// ה-sha256 של העותק שארוז באפליקציה, או `null` כשאין.
  final Future<String?> Function()? baseline;

  /// ה-sha256 של [followsItem] שארוז באפליקציה, שאיתו באה החבילה של הפריט.
  final Future<String?> Function()? followedBaseline;
}

/// הפריט אינו קיים במראה; אינו כשל קריאה.
class CompanionAbsentOnMirror implements Exception {
  const CompanionAbsentOnMirror();
}

/// רושם החלטה או כשל של השער ב-errors.txt, בלי לשלוח דוח.
void logCompanionGateIssue(String title, Object error, [StackTrace? trace]) =>
    logUpdateIssue('Mirror companions: $title', error, trace);

final _hexDigest = RegExp(r'^[0-9a-fA-F]{64}$');
final _tagShape = RegExp(r'^\S+$');

/// סימון תקין: digest של 64 תווים באותיות קטנות, או תג (מילה אחת). אחר `null`.
String? normalizeMarker(String? raw) {
  final marker = raw?.trim();
  if (marker == null || marker.isEmpty) return null;
  if (_hexDigest.hasMatch(marker)) return marker.toLowerCase();
  return _tagShape.hasMatch(marker) ? marker : null;
}

/// חיובי כש-[tag] חדש מכל release ש-[marker] מזהה; `null` כשאי אפשר להכריע.
/// נכס חלופי מזהה רק כשאין release שהוא נכסו (נכס קפוא חוזר בכמה releases).
@visibleForTesting
int? compareOnDrive(
  List<CompanionMarker> releases,
  String tag,
  String marker, {
  bool againstOldestMatch = false,
}) {
  final newer = releases.indexWhere((r) => r.tag == tag);
  if (newer < 0) return null;
  final direction = _newestFirst(releases);
  var holders = _indexesWhere(releases, (r) => r.matches(marker));
  if (holders.isEmpty) {
    holders = _indexesWhere(releases, (r) => r.identifies(marker));
  }
  int? result;
  for (final older in holders) {
    final order = _order(releases, newer, older, direction);
    if (order == null) return null;
    result = result == null
        ? order
        : (againstOldestMatch ? math.max : math.min)(result, order);
  }
  return result;
}

List<int> _indexesWhere(
  List<CompanionMarker> releases,
  bool Function(CompanionMarker) test,
) => [
  for (var i = 0; i < releases.length; i++)
    if (test(releases[i])) i,
];

/// שני releases מושווים לפי published_at, ובלעדיו לפי המיקום ברשימה, רק
/// כשהתאריכים שבה קובעים את כיוונה.
int? _order(
  List<CompanionMarker> releases,
  int newer,
  int older,
  bool? newestFirst,
) {
  if (newer == older) return 0;
  final a = releases[newer].publishedAt;
  final b = releases[older].publishedAt;
  if (a != null && b != null && a != b) return a.compareTo(b);
  if (newestFirst == null) return null;
  return newestFirst ? older - newer : newer - older;
}

/// כיוון הרשימה לפי התאריכים שבה: `true` מהחדש לישן, `false` להפך, `null`
/// כשאין די תאריכים או שאינם מסודרים בכיוון אחד.
bool? _newestFirst(List<CompanionMarker> releases) {
  bool? direction;
  DateTime? previous;
  for (final date in releases.map((r) => r.publishedAt).nonNulls) {
    if (previous != null && date != previous) {
      final descending = date.isBefore(previous);
      if (direction != null && direction != descending) return null;
      direction = descending;
    }
    previous = date;
  }
  return direction;
}

/// האם [mirror] חדש באופן מוכח ([compareOnDrive]). בלי הוכחה (מותקן שאינו
/// בהיסטוריה, סדר לא ידוע, קובץ לא נקרא) לא מציעים, ורושמים ב-errors.txt.
@visibleForTesting
Future<bool> shouldOffer({
  required CompanionMarker mirror,
  required InstalledCompanion installed,
  required Future<List<CompanionMarker>> Function() releases,
}) async {
  final identity = switch (installed) {
    AbsentCompanion() => null,
    MarkedCompanion(:final contentDigest?) => contentDigest,
    MarkedCompanion(:final marker) => () async => marker,
    UnmarkedCompanion(:final contentDigest) => contentDigest,
  };
  if (identity == null) return true;
  final known = await identity();
  if (known != null) {
    if (mirror.matches(known)) return false;
    final order = compareOnDrive(await releases(), mirror.tag, known);
    if (order != null) return order > 0;
  }
  logCompanionGateIssue(
    'not offered',
    'cannot prove drive ${mirror.tag} is newer than the installed copy',
  );
  return false;
}

/// מונע הורדה אחורה מכונן ישן בלי היסטוריית מסירות: פריט מוצע רק כשחסר או
/// כשהכונן חדש ממה שמותקן באופן מוכח. תג זהה עם תוכן שונה אינו מוצע.
class MirrorCompanionGate implements CompanionItemGate {
  MirrorCompanionGate({
    required this._probes,
    this._provenOffers = const {},
    this._monitor,
    this._catalogReadable,
  });

  final Map<CompanionItem, MirrorCompanionProbe> _probes;

  /// פריטים שההצעה שלהם מוכרעת בהוכחת גרסה משלהם ולא לפי היסטוריית releases;
  /// `null` — אין מה להציע.
  final Map<CompanionItem, Future<CompanionMarker?> Function()> _provenOffers;
  final MirrorReadMonitor? _monitor;
  final Future<bool> Function()? _catalogReadable;
  final _offered = <CompanionItem, CompanionMarker>{};

  /// התג שאיתו הוצע [item] בריצה הזו, או `null`.
  String? offeredTag(CompanionItem item) => _offered[item]?.tag;

  @override
  Future<bool> offers(
    CompanionItem item, {
    bool Function()? isCancelled,
  }) async {
    _offered.remove(item);
    _monitor
      ?..watchCancellation(isCancelled)
      ..clear();
    var offer = false;
    try {
      offer = await _decide(item);
    } finally {
      await _monitor?.settled();
      // ביטול של ריצה שהסתיימה לא יקטע את קריאות הריצה הבאה.
      if (!offer) _monitor?.watchCancellation(null);
    }
    if (!offer) _throwDriveFailure();
    return offer;
  }

  @override
  Future<void> checkSource(CompanionItem item) async {
    await _monitor?.settled();
    _monitor?.watchCancellation(null);
    _throwDriveFailure();
  }

  void _throwDriveFailure() {
    final failure = _monitor?.take();
    if (failure != null) throw CompanionSourceUnreadable(failure);
  }

  Future<bool> _decide(CompanionItem item) async {
    final proven = _provenOffers[item];
    if (proven != null) {
      final marker = await _readDrive(item, proven);
      if (marker != null) _offered[item] = marker;
      return marker != null;
    }
    final probe = _probes[item];
    if (probe == null) return _offersWithoutProbe(item);
    final mirror = await _readDrive(item, probe.onMirror);
    if (mirror == null) return false;
    final installed = await _readInstalled(item, probe);
    if (installed == null) return false;
    final follows = probe.followsItem;
    final offer = follows != null
        ? await _linkedOffer(probe, follows, mirror, installed)
        : await _ownOffer(item, probe, mirror, installed);
    if (offer) _offered[item] = mirror;
    return offer;
  }

  Future<bool> _offersWithoutProbe(CompanionItem item) async {
    final readable = _catalogReadable;
    if (item != CompanionItem.catalog || readable == null) return true;
    if (await readable()) return true;
    logCompanionGateIssue('catalog unreadable', 'catalog version, kept');
    return false;
  }

  Future<InstalledCompanion?> _readInstalled(
    CompanionItem item,
    MirrorCompanionProbe probe,
  ) async {
    try {
      return await probe.installed();
    } on Exception catch (e, st) {
      logCompanionGateIssue('reading installed $item failed', e, st);
      return null;
    }
  }

  Future<bool> _ownOffer(
    CompanionItem item,
    MirrorCompanionProbe probe,
    CompanionMarker mirror,
    InstalledCompanion installed,
  ) async {
    List<CompanionMarker>? known;
    Future<List<CompanionMarker>> releases() async =>
        known ??= await _releasesOf(item, probe);
    return await shouldOffer(
          mirror: mirror,
          installed: installed,
          releases: releases,
        ) &&
        await _stagedAllows(item, probe, mirror, releases);
  }

  Future<List<CompanionMarker>> _releasesOf(
    CompanionItem item,
    MirrorCompanionProbe probe,
  ) async {
    final read = probe.releases;
    return read == null ? const [] : await _readDrive(item, read) ?? const [];
  }

  Future<bool> _stagedAllows(
    CompanionItem item,
    MirrorCompanionProbe probe,
    CompanionMarker mirror,
    Future<List<CompanionMarker>> Function() releases,
  ) async {
    final staged = probe.staged;
    if (staged == null) return true;
    try {
      final pending = await staged();
      // אותו digest מאפשר להשלים החלפה שנכשלה בלי להוריד מחדש.
      if (pending is MarkedCompanion && pending.marker == mirror.digest) {
        return true;
      }
      return await shouldOffer(
        mirror: mirror,
        installed: pending,
        releases: releases,
      );
    } on Exception catch (e, st) {
      logCompanionGateIssue('reading staged $item failed', e, st);
      return false;
    }
  }

  /// גרסת קישורי המחברים היא תג הביוגרפיות שאיתן הגיעו: מוצעים כשחדשים באופן
  /// מוכח מכל עותק קיים ואינם חדשים מהביוגרפיות המותקנות.
  Future<bool> _linkedOffer(
    MirrorCompanionProbe probe,
    CompanionItem follows,
    CompanionMarker mirror,
    InstalledCompanion installed,
  ) async {
    final followed = _probes[follows];
    if (followed == null) return false;
    final bundled = await probe.baseline?.call();
    final versions = await _linkedVersions(probe, installed, bundled);
    if (versions == null) return false;
    final releases = await _releasesOf(follows, followed);
    for (final version in versions) {
      final order = version == null
          ? null
          : compareOnDrive(releases, mirror.tag, version);
      if (order == null || order <= 0) return false;
    }
    return _notNewerThanBiographies(followed, releases, mirror.tag);
  }

  /// הגרסאות שהקישורים חייבים להיות חדשים מהן, או `null` כשהעותק המותקן ירד
  /// מהרשת וגרסתו לא ידועה.
  Future<List<String?>?> _linkedVersions(
    MirrorCompanionProbe probe,
    InstalledCompanion installed,
    String? bundled,
  ) async {
    final versions = <String?>[];
    switch (installed) {
      case AbsentCompanion():
        break;
      case MarkedCompanion(:final marker):
        versions.add(marker);
      case UnmarkedCompanion(:final contentDigest):
        if (await contentDigest() != bundled) return null;
    }
    if (bundled != null) versions.add(await probe.followedBaseline?.call());
    return versions;
  }

  Future<bool> _notNewerThanBiographies(
    MirrorCompanionProbe followed,
    List<CompanionMarker> releases,
    String tag,
  ) async {
    try {
      final biographies = switch (await followed.installed()) {
        MarkedCompanion(:final contentDigest?) => await contentDigest(),
        MarkedCompanion(:final marker) => marker,
        UnmarkedCompanion(:final contentDigest) => await contentDigest(),
        AbsentCompanion() => null,
      };
      final order = biographies == null
          ? null
          : compareOnDrive(
              releases,
              tag,
              biographies,
              againstOldestMatch: true,
            );
      return order != null && order <= 0;
    } on Exception {
      return false;
    }
  }

  /// בדיקה חוזרת ממש לפני ההחלפה: עותק חדש שהותקן בינתיים לא יידרס.
  Future<bool> stillOffered(CompanionItem item) async {
    final mirror = _offered[item];
    final probe = _probes[item];
    if (mirror == null || probe == null) return true;
    try {
      return await shouldOffer(
        mirror: mirror,
        installed: await probe.installed(),
        releases: () => _releasesOf(item, probe),
      );
    } on Exception {
      return false;
    }
  }

  /// `null` כשהפריט אינו במראה; כשל בקריאת הכונן עצמו נזרק כ-
  /// [CompanionSourceUnreadable].
  Future<T?> _readDrive<T>(
    CompanionItem item,
    Future<T> Function() read,
  ) async {
    try {
      return await read();
    } on CompanionAbsentOnMirror {
      return null;
    } on Exception catch (e, st) {
      if (isCompanionControlFlow(e)) rethrow;
      if (MirrorReadMonitor.isDriveFailure(e)) {
        throw CompanionSourceUnreadable(e);
      }
      logCompanionGateIssue('$item is not on the drive', e, st);
      return null;
    } on TypeError catch (e, st) {
      logCompanionGateIssue('$item is malformed on the drive', e, st);
      return null;
    }
  }
}
