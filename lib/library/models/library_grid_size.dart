/// גודל הכרטיסים והסמלים בתצוגת הרשת של הספרייה.
enum LibraryGridSize {
  small,
  medium,
  large,
  extraLarge;

  static LibraryGridSize fromName(String? name) => values.firstWhere(
    (size) => size.name == name,
    orElse: () => large,
  );
}
