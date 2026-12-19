#ifndef RUNNER_INCIDENT_CONTEXT_H_
#define RUNNER_INCIDENT_CONTEXT_H_

#include <windows.h>

#include <cstdint>
#include <cstdio>
#include <cstring>
#include <string>

inline void AppendIncidentContext(uint32_t state, std::string* report) {
  // אותו קידוד כמו NativeIncidentContext.encode ב-Dart.
  constexpr const char* screens[] = {
      "unknown", "library", "find", "reading", "search", "settings"};
  constexpr const char* tabs[] = {
      "none", "text", "pdf", "commentators", "pdfCommentators",
      "search", "tool", "combined", "other"};
  constexpr const char* activities[] = {"libraryUpdate", "indexing",
                                         "pluginInstall"};
  char busy[64] = "";
  for (uint32_t i = 0; i < ARRAYSIZE(activities); ++i) {
    if ((state & (1u << (29 + i))) == 0) continue;
    strcat_s(busy, busy[0] == '\0' ? "; busy=" : ",");
    strcat_s(busy, activities[i]);
  }
  const uint32_t screen = state & 0xfu;
  const uint32_t tab = (state >> 4) & 0xfu;
  if (screen == 0 || screen >= ARRAYSIZE(screens) || tab >= ARRAYSIZE(tabs)) {
    // בלי הקשר מסך (לפני הצילום הראשון) נכתבות רק הפעולות ברקע.
    if (busy[0] != '\0') *report += std::string("Context: ") + (busy + 2) + "\n";
    return;
  }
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
  char line[224];
  snprintf(line, sizeof(line),
           "Context: screen=%s; tabs=%u; tab=%s%s; semantics=%s%s\n",
           screens[screen], (state >> 9) & 0xffffu, tabs[tab], tool_field,
           (state & 0x100u) != 0 ? "on" : "off", busy);
  *report += line;
}

#endif  // RUNNER_INCIDENT_CONTEXT_H_
