/// גרשיים (״, U+05F4) כמירכאות (") וגרש (׳, U+05F3) כגרש פשוט ('). בספרייה
/// אותו שם כתוב לפעמים כך ולפעמים כך ("רשב״א" / "רשב"א", "תנ״ך" / "תנ"ך").
String unifyHebrewQuoteMarks(String text) =>
    text.replaceAll('\u05F4', '"').replaceAll('\u05F3', "'");
