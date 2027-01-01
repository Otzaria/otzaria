# Warns when a Release build bundles a flutter_windows.dll other than the pinned patched engine
# (stock lacks accessibility and text input crash fixes). Inputs: OTZARIA_ENGINE_{DLL,MANIFEST,ARCH,CONFIG}.

if(NOT OTZARIA_ENGINE_CONFIG STREQUAL "Release")
  return()
endif()
if(CMAKE_VERSION VERSION_LESS 3.19)
  message(STATUS "Otzaria engine check skipped: CMake ${CMAKE_VERSION} has no string(JSON)")
  return()
endif()
if(NOT EXISTS "${OTZARIA_ENGINE_DLL}" OR NOT EXISTS "${OTZARIA_ENGINE_MANIFEST}")
  message(STATUS "Otzaria engine check skipped: engine DLL or releases.json not found")
  return()
endif()

file(SHA256 "${OTZARIA_ENGINE_DLL}" _otzaria_actual)
file(READ "${OTZARIA_ENGINE_MANIFEST}" _otzaria_manifest)
string(JSON _otzaria_expected ERROR_VARIABLE _otzaria_json_error GET "${_otzaria_manifest}"
  architectures "${OTZARIA_ENGINE_ARCH}" engineBinarySha256 flutter_windows.dll)
if(_otzaria_json_error)
  message(STATUS "Otzaria engine check skipped: no ${OTZARIA_ENGINE_ARCH} engine in releases.json")
  return()
endif()

if(_otzaria_actual STREQUAL _otzaria_expected)
  message(STATUS "Otzaria engine check: patched Flutter engine (${_otzaria_actual})")
else()
  # One unwrapped "<x>: warning <code>:" line: the shape `flutter build windows` surfaces
  # from MSBuild output (WARNING would wrap it and hide the rest).
  message(NOTICE
    "otzaria: warning OTZENGINE: flutter_windows.dll is not the pinned patched engine "
    "(SHA-256 ${_otzaria_actual}, expected ${_otzaria_expected}). This build lacks "
    "Windows crash fixes - do not distribute it. Build with the patched SDK: see AGENTS.md.")
endif()
