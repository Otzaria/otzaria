/// מספר שלם אי-שלילי מפרמטר JSON (גם 3.0), או null.
int? pluginNonNegativeIntArg(Object? value) {
  if (value is! num || value < 0 || value != value.truncate()) return null;
  return value.toInt();
}
