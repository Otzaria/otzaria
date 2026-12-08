#ifndef RUNNER_IN_PAGE_ERROR_H_
#define RUNNER_IN_PAGE_ERROR_H_

#include <windows.h>

#include <psapi.h>

#include <cstdio>
#include <string>

// ב-EXCEPTION_IN_PAGE_ERROR ה-NTSTATUS והקובץ הממופה מבחינים בין כונן שנותק,
// ענן או רשת לבין באג, גם בלי minidump.
inline void AppendInPageError(HANDLE process, const EXCEPTION_RECORD& record,
                              std::string* report) {
  if (record.ExceptionCode != EXCEPTION_IN_PAGE_ERROR ||
      record.NumberParameters < 3) {
    return;
  }
  const ULONG_PTR kind = record.ExceptionInformation[0];
  const ULONG_PTR address = record.ExceptionInformation[1];
  char line[128];
  snprintf(line, sizeof(line), "In-page error: %s 0x%llx, status 0x%08lx\n",
           kind == 0 ? "read" : kind == 8 ? "execute" : "write",
           static_cast<unsigned long long>(address),
           static_cast<unsigned long>(record.ExceptionInformation[2]));
  *report += line;
  wchar_t path[MAX_PATH * 2] = {0};
  const DWORD length = ::GetMappedFileNameW(
      process, reinterpret_cast<LPVOID>(address), path, ARRAYSIZE(path));
  if (length == 0 || length >= ARRAYSIZE(path)) return;
  char narrow[ARRAYSIZE(path) * 3] = {0};
  if (::WideCharToMultiByte(CP_UTF8, 0, path, -1, narrow, sizeof(narrow),
                            nullptr, nullptr) > 0) {
    *report += std::string("Mapped file: ") + narrow + "\n";
  }
}

#endif  // RUNNER_IN_PAGE_ERROR_H_
