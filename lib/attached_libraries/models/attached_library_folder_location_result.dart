import 'package:otzaria/attached_libraries/models/attached_library.dart';
import 'package:otzaria/attached_libraries/models/attached_library_location_result.dart';

/// צילום תיקיית המקור והמסדים שהוצגו לפני פתיחת בורר המיקום.
class AttachedLibraryFolderSelection {
  AttachedLibraryFolderSelection({
    required this.path,
    required Iterable<AttachedLibrary> libraries,
  }) : libraries = List.unmodifiable(libraries);

  final String path;
  final List<AttachedLibrary> libraries;
}

class AttachedLibraryFolderLocationResult {
  const AttachedLibraryFolderLocationResult.success(
    AttachedLibraryFolderSelection this.selection,
  ) : problem = null;

  const AttachedLibraryFolderLocationResult.failure(
    AttachedLibraryLocationProblem this.problem,
  ) : selection = null;

  final AttachedLibraryFolderSelection? selection;
  final AttachedLibraryLocationProblem? problem;

  bool get isOk => selection != null;
}
