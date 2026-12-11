# Project-level configuration.
cmake_minimum_required(VERSION 3.14)
project(otzaria LANGUAGES CXX)

# Suppress MSVC experimental coroutine deprecation error (VS 2026+)
add_compile_definitions(_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS)

# The name of the executable created for the application. Change this to change
# the on-disk name of your application.
set(BINARY_NAME "otzaria")

# Explicitly opt in to modern CMake behaviors to avoid warnings with recent
# versions of CMake.
cmake_policy(VERSION 3.14...3.25)

# Define build configuration option.
get_property(IS_MULTICONFIG GLOBAL PROPERTY GENERATOR_IS_MULTI_CONFIG)
if(IS_MULTICONFIG)
  set(CMAKE_CONFIGURATION_TYPES "Debug;Profile;Release"
    CACHE STRING "" FORCE)
else()
  if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE "Debug" CACHE
      STRING "Flutter build mode" FORCE)
    set_property(CACHE CMAKE_BUILD_TYPE PROPERTY STRINGS
      "Debug" "Profile" "Release")
  endif()
endif()
# PDBs name the native frames in hang reports. They go to build/.../pdb, outside
# runner/Release, so the bundle and installers don't ship them.
add_compile_options("$<$<NOT:$<CONFIG:Debug>>:/Z7>")
add_link_options("$<$<NOT:$<CONFIG:Debug>>:/DEBUG;/OPT:REF;/OPT:ICF>")
set(CMAKE_PDB_OUTPUT_DIRECTORY_RELEASE "${CMAKE_BINARY_DIR}/pdb/Release")
set(CMAKE_PDB_OUTPUT_DIRECTORY_PROFILE "${CMAKE_BINARY_DIR}/pdb/Profile")
# Define settings for the Profile build mode.
set(CMAKE_EXE_LINKER_FLAGS_PROFILE "${CMAKE_EXE_LINKER_FLAGS_RELEASE}")
set(CMAKE_SHARED_LINKER_FLAGS_PROFILE "${CMAKE_SHARED_LINKER_FLAGS_RELEASE}")
set(CMAKE_C_FLAGS_PROFILE "${CMAKE_C_FLAGS_RELEASE}")
set(CMAKE_CXX_FLAGS_PROFILE "${CMAKE_CXX_FLAGS_RELEASE}")

# Use Unicode for all projects.
add_definitions(-DUNICODE -D_UNICODE)

# Compilation settings that should be applied to most targets.
#
# Be cautious about adding new options here, as plugins use this function by
# default. In most cases, you should add new options to specific targets instead
# of modifying this function.
function(APPLY_STANDARD_SETTINGS TARGET)
  target_compile_features(${TARGET} PUBLIC cxx_std_17)
  target_compile_options(${TARGET} PRIVATE /W4 /WX /wd"4100")
  target_compile_options(${TARGET} PRIVATE /EHsc)
  target_compile_options(${TARGET} PRIVATE /utf-8)
  target_compile_definitions(${TARGET} PRIVATE "_HAS_EXCEPTIONS=0")
  target_compile_definitions(${TARGET} PRIVATE "$<$<CONFIG:Debug>:_DEBUG>")
endfunction()

include("${CMAKE_CURRENT_SOURCE_DIR}/product_identity.cmake")

# Flutter library and tool build rules.
set(FLUTTER_MANAGED_DIR "${CMAKE_CURRENT_SOURCE_DIR}/flutter")
add_subdirectory(${FLUTTER_MANAGED_DIR})

# Application build; see runner/CMakeLists.txt.
add_subdirectory("crash_wer")
add_subdirectory("runner")

# Opens a portable copy from a desktop shortcut; see launcher/launcher.cpp.
add_subdirectory("launcher")


# Keep printing on a recent PDFium build; its private DLL is independent of pdfrx.
set(PDFIUM_VERSION "7811" CACHE STRING "Version of pdfium used" FORCE)

# Generated plugin build rules, which manage building the plugins and adding
# them to the application.
include(flutter/generated_plugins.cmake)


# === Installation ===
# Support files are copied into place next to the executable, so that it can
# run in place. This is done instead of making a separate bundle (as on Linux)
# so that building and running from within Visual Studio will work.
set(BUILD_BUNDLE_DIR "$<TARGET_FILE_DIR:${BINARY_NAME}>")
# Make the "install" step default, as it's required to run.
set(CMAKE_VS_INCLUDE_INSTALL_TO_DEFAULT_BUILD 1)
if(CMAKE_INSTALL_PREFIX_INITIALIZED_TO_DEFAULT)
  set(CMAKE_INSTALL_PREFIX "${BUILD_BUNDLE_DIR}" CACHE PATH "..." FORCE)
endif()

set(INSTALL_BUNDLE_DATA_DIR "${CMAKE_INSTALL_PREFIX}/data")
set(INSTALL_BUNDLE_LIB_DIR "${CMAKE_INSTALL_PREFIX}")

install(TARGETS ${BINARY_NAME} RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)

install(TARGETS otzaria_launcher RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)

install(TARGETS otzaria_crash_wer RUNTIME DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_ICU_DATA_FILE}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)

if(PLUGIN_BUNDLED_LIBRARIES)
  install(FILES "${PLUGIN_BUNDLED_LIBRARIES}"
    DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()

# Copy the native assets provided by the build.dart from all packages.
set(NATIVE_ASSETS_DIR "${PROJECT_BUILD_DIR}native_assets/windows/")

install(DIRECTORY "${NATIVE_ASSETS_DIR}"
   DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
   COMPONENT Runtime)


# Fully re-copy the assets directory on each build to avoid having stale files
# from a previous install.
set(FLUTTER_ASSET_DIR_NAME "flutter_assets")
install(CODE "
  file(REMOVE_RECURSE \"${INSTALL_BUNDLE_DATA_DIR}/${FLUTTER_ASSET_DIR_NAME}\")
  " COMPONENT Runtime)
install(DIRECTORY "${PROJECT_BUILD_DIR}/${FLUTTER_ASSET_DIR_NAME}"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}" COMPONENT Runtime)

# Install the AOT library on non-Debug builds only.
install(FILES "${AOT_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  CONFIGURATIONS Profile;Release
  COMPONENT Runtime)

# Bundle the Microsoft Visual C++ Redistributable runtime DLLs (v14.44+)
# next to otzaria.exe in Release/Profile builds. Windows' DLL search order
# prefers the application directory over System32, so these DLLs are picked
# up by the host EXE and every plugin DLL — including flutter_inappwebview's
# native plugin, which on a user's machine had been crashing inside the
# system's stale MSVCP140 14.36.32532.0 (+0x12f58 NULL read) every time the
# user opened a plugin tab. App-local bundling eliminates the entire class
# of "user has old VC Redist" crashes without requiring vc_redist.x64.exe
# to run at install time (so the regular installer, the silent installer,
# and the portable ZIP all benefit, not just the full installer).
#
# Source DLLs live under installer/vcredist/<arch> in the repo so they're a
# single source of truth across all distribution paths; the .iss files
# pull from build\windows\<arch>\runner\Release\* and therefore inherit
# them automatically. The arch subdir must match the target platform —
# bundling x64 runtime DLLs into an arm64 build would shadow the correct
# System32 ones and break loading.
if(DEFINED FLUTTER_TARGET_PLATFORM)
  string(REPLACE "windows-" "" VCREDIST_ARCH "${FLUTTER_TARGET_PLATFORM}")
else()
  set(VCREDIST_ARCH "x64")
endif()
install(DIRECTORY "${CMAKE_SOURCE_DIR}/../installer/vcredist/${VCREDIST_ARCH}/"
  DESTINATION "${CMAKE_INSTALL_PREFIX}"
  CONFIGURATIONS Profile;Release
  COMPONENT Runtime
  FILES_MATCHING PATTERN "*.dll")

# Release must bundle the pinned patched engine; a stock one only warns (local builds).
install(CODE "
  set(OTZARIA_ENGINE_DLL \"\$ENV{DESTDIR}${INSTALL_BUNDLE_LIB_DIR}/flutter_windows.dll\")
  set(OTZARIA_ENGINE_MANIFEST \"${CMAKE_SOURCE_DIR}/../.github/otzaria-engine/releases.json\")
  set(OTZARIA_ENGINE_ARCH \"${VCREDIST_ARCH}\")
  set(OTZARIA_ENGINE_CONFIG \"\${CMAKE_INSTALL_CONFIG_NAME}\")
  include(\"${CMAKE_SOURCE_DIR}/../tool/ci/check_flutter_engine.cmake\")
  " COMPONENT Runtime)

# ONNX Runtime for semantic search, in its own folder: System32 may hold an
# older onnxruntime.dll, so the app passes this file's full path explicitly.
include("${CMAKE_SOURCE_DIR}/../tool/onnxruntime/onnxruntime.cmake")
otzaria_bundle_onnxruntime("windows-${VCREDIST_ARCH}" "${CMAKE_INSTALL_PREFIX}/onnxruntime")
