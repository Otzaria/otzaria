import 'package:otzaria/attached_libraries/models/attached_library.dart';

enum AttachedLibraryLocationProblem {
  unsupported,
  selectionChanged,
  originalAvailable,
  targetInUse,
  targetUnavailable,
  identityMismatch,
}

/// תוצאת בחירת קובץ חדש לאותה רשומת מסד מקושרת.
class AttachedLibraryLocationResult {
  const AttachedLibraryLocationResult.success(
    AttachedLibrary this.library,
  ) : problem = null;

  const AttachedLibraryLocationResult.failure(
    AttachedLibraryLocationProblem this.problem,
  ) : library = null;

  final AttachedLibrary? library;
  final AttachedLibraryLocationProblem? problem;

  bool get isOk => library != null;
}
