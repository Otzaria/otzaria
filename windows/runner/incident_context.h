#ifndef RUNNER_INCIDENT_CONTEXT_H_
#define RUNNER_INCIDENT_CONTEXT_H_

#include <windows.h>

#include <cstdint>
#include <cstdio>
#include <string>

inline void AppendIncidentContext(uint32_t state, std::string* report) {
  // אותו קידוד כמו NativeIncidentContext.encode ב-Dart.
  constexpr const char* screens[] = {
      "unknown", "library", "find", "reading", "search", "settings"};
  constexpr const char* tabs[] = {
      "none", "text", "pdf", "commentators", "pdfCommentators",
      "search", "tool", "combined", "other"};
  const uint32_t screen = state & 0xfu;
  const uint32_t tab = (state >> 4) & 0xfu;
  if (screen == 0 || screen >= ARRAYSIZE(screens) || tab >= ARRAYSIZE(tabs))
    return;
  constexpr const char* tools[] = {
      "",         "calendar",    "shamorZachor", "measurements",
      "notes",    "tikkunKorim", "gematria",     "aramaicDictionary",
      "acronyms", "biographies", "",             "",
      "",         "",            "builtin",      "plugin"};
  static_assert(ARRAYSIZE(tools) == 16, "Every 4-bit tool code needs a name");
  const uint32_t tool = (state >> 25) & 0xfu;
  char tool_field[48] = "";
  if (tools[tool][0] != '\0') {
    snprintf(tool_field, sizeof(tool_field), "; tool=%s", tools[tool]);
  }
  char line[160];
  snprintf(line, sizeof(line),
           "Context: screen=%s; tabs=%u; tab=%s%s; semantics=%s\n",
           screens[screen], (state >> 9) & 0xffffu, tabs[tab], tool_field,
           (state & 0x100u) != 0 ? "on" : "off");
  *report += line;
}

#endif  // RUNNER_INCIDENT_CONTEXT_H_
