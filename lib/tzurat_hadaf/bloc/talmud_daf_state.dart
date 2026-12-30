import 'package:equatable/equatable.dart';
import 'package:otzaria/tzurat_hadaf/models/talmud_daf_ref.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_fonts.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

sealed class TalmudDafState extends Equatable {
  const TalmudDafState();

  @override
  List<Object?> get props => [];
}

class TalmudDafLoading extends TalmudDafState {
  const TalmudDafLoading();
}

/// אין מסד בנתיב, או שהמסכת אינה בו.
class TalmudDafMissing extends TalmudDafState {
  const TalmudDafMissing();
}

/// הספרייה מתעדכנת; התצוגה תיפתח מחדש בסיום העדכון.
class TalmudDafUpdating extends TalmudDafState {
  const TalmudDafUpdating();
}

/// המסד פגום או בגרסה אחרת. [details] לפירוט טכני מתחת לכותרת.
class TalmudDafFailure extends TalmudDafState {
  const TalmudDafFailure(this.details);

  final Object details;

  @override
  List<Object?> get props => [details];
}

class TalmudDafReady extends TalmudDafState {
  const TalmudDafReady({
    required this.source,
    required this.fonts,
    required this.pages,
    required this.index,
  });

  final TalmudDafPageSource source;
  final TalmudDafFontSet fonts;

  /// עמודי המסכת, בסדר.
  final List<DafPageRef> pages;
  final int index;

  TalmudDafRef get current =>
      TalmudDafRef(pages[index].tract, pages[index].page);

  bool get hasNext => index < pages.length - 1;
  bool get hasPrevious => index > 0;

  TalmudDafReady copyWith({int? index}) => TalmudDafReady(
    source: source,
    fonts: fonts,
    pages: pages,
    index: index ?? this.index,
  );

  @override
  List<Object?> get props => [source, fonts, pages, index];
}
