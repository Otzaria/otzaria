import 'package:equatable/equatable.dart';
import 'package:otzaria/semantic_search/models/semantic_availability.dart';
import 'package:otzaria/semantic_search/models/semantic_model_identity.dart';

/// מצב החיפוש הסמנטי לממשק: הזמינות, הדיוק שנבחר והאם מחיקה רצה.
class SemanticSearchState extends Equatable {
  final SemanticAvailability availability;
  final SemanticQuantization quantization;
  final SemanticModelChoice modelChoice;
  final SemanticModelChoice activeModelChoice;
  final bool isRemoving;

  /// בקשת הורדה או בדיקת עדכון של המשתמש רצה; כולל איתור ה-release שלפני ההורדה.
  final bool isRequestingDownload;

  /// ה-filePath באינדקס של הספרים שיש להם וקטורים; `null` = לא ידוע.
  final Set<String>? coveredBookFilePaths;

  const SemanticSearchState({
    this.availability = SemanticAvailability.initial,
    this.quantization = SemanticQuantization.int8,
    this.modelChoice = SemanticModelChoice.meivin,
    this.activeModelChoice = SemanticModelChoice.meivin,
    this.isRemoving = false,
    this.isRequestingDownload = false,
    this.coveredBookFilePaths,
  });

  SemanticSearchState copyWith({
    SemanticAvailability? availability,
    SemanticQuantization? quantization,
    SemanticModelChoice? modelChoice,
    SemanticModelChoice? activeModelChoice,
    bool? isRemoving,
    bool? isRequestingDownload,
    Set<String>? Function()? coveredBookFilePaths,
  }) => SemanticSearchState(
    availability: availability ?? this.availability,
    quantization: quantization ?? this.quantization,
    modelChoice: modelChoice ?? this.modelChoice,
    activeModelChoice: activeModelChoice ?? this.activeModelChoice,
    isRemoving: isRemoving ?? this.isRemoving,
    isRequestingDownload: isRequestingDownload ?? this.isRequestingDownload,
    coveredBookFilePaths: coveredBookFilePaths != null
        ? coveredBookFilePaths()
        : this.coveredBookFilePaths,
  );

  @override
  List<Object?> get props => [
    availability,
    quantization,
    modelChoice,
    activeModelChoice,
    isRemoving,
    isRequestingDownload,
    coveredBookFilePaths,
  ];
}
