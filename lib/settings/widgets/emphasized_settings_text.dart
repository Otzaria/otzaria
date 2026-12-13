import 'package:flutter/material.dart';

TextSpan emphasizedSettingsText(String text, String emphasis) {
  assert(emphasis.isEmpty || text.contains(emphasis));
  final start = text.indexOf(emphasis);
  if (start < 0 || emphasis.isEmpty) return TextSpan(text: text);
  final end = start + emphasis.length;
  return TextSpan(
    children: [
      TextSpan(text: text.substring(0, start)),
      TextSpan(
        text: emphasis,
        style: const TextStyle(fontWeight: FontWeight.bold),
      ),
      TextSpan(text: text.substring(end)),
    ],
  );
}
