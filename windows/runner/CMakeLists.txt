cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME} WIN32
  "crash_record.cpp"
  "flutter_window.cpp"
  "hang_monitor.cpp"
  "image_identity.cpp"
  "drag_preview_window.cpp"
  "jump_list_manager.cpp"
  "main.cpp"
  "native_exception_log.cpp"
  "phantom_mouse_button_filter.cpp"
  "shift_key_normalizer.cpp"
  "snap_layouts.cpp"
  "splash_window.cpp"
  "startup_watchdog.cpp"
  "tab_drag_ole.cpp"
  "system_caret.cpp"
  "taskbar_concealer.cpp"
  "touch_keyboard.cpp"
  "utils.cpp"
  "win32_window.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# C++/WinRT needs exceptions; the Flutter runner itself uses _HAS_EXCEPTIONS=0.
add_library(otzaria_report_capture OBJECT "app_report_window_capture.cpp")
target_compile_features(otzaria_report_capture PRIVATE cxx_std_17)
target_compile_options(otzaria_report_capture PRIVATE /W4 /WX /EHsc /utf-8)
target_compile_definitions(otzaria_report_capture PRIVATE NOMINMAX _HAS_EXCEPTIONS=1)
target_link_libraries(${BINARY_NAME} PRIVATE otzaria_report_capture d3d11 windowsapp)

# Add preprocessor definitions for the build version.
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION=\"${FLUTTER_VERSION}\"")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}")
otzaria_apply_version_info(${BINARY_NAME})

# ה-commit בדוחות התקיעה. `flutter build`/`run` מריצים configure בכל בנייה,
# ולכן הערך עדכני; רק הקבצים שמקבלים אותו מקומפלים מחדש כשהוא משתנה.
find_package(Git QUIET)
if(GIT_FOUND)
  execute_process(
    COMMAND "${GIT_EXECUTABLE}" rev-parse --short=12 HEAD
    WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}"
    OUTPUT_VARIABLE OTZARIA_BUILD_COMMIT
    OUTPUT_STRIP_TRAILING_WHITESPACE
    ERROR_QUIET)
  execute_process(
    COMMAND "${GIT_EXECUTABLE}" status --porcelain --untracked-files=no
    WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}"
    OUTPUT_VARIABLE OTZARIA_BUILD_CHANGES
    OUTPUT_STRIP_TRAILING_WHITESPACE
    ERROR_QUIET)
  # שלבי ההכנה ב-CI משנים קבצים במעקב, ושם "שינויים" אינם עבודה מקומית.
  if(OTZARIA_BUILD_COMMIT AND OTZARIA_BUILD_CHANGES AND NOT DEFINED ENV{GITHUB_ACTIONS})
    string(APPEND OTZARIA_BUILD_COMMIT "-dirty")
  endif()
endif()
if(OTZARIA_BUILD_COMMIT)
  set_property(SOURCE "startup_watchdog.cpp" "crash_record.cpp" APPEND PROPERTY
    COMPILE_DEFINITIONS "OTZARIA_BUILD_COMMIT=\"${OTZARIA_BUILD_COMMIT}\"")
endif()
# מקור ה-build מזהה את ריצת ה-CI שהפיקה אותו.
if(DEFINED ENV{GITHUB_RUN_ID} AND NOT "$ENV{GITHUB_RUN_ID}" STREQUAL "")
  set(OTZARIA_BUILD_SOURCE "ci-$ENV{GITHUB_RUN_ID}")
else()
  set(OTZARIA_BUILD_SOURCE "local")
endif()
set_property(SOURCE "startup_watchdog.cpp" "crash_record.cpp" APPEND PROPERTY
  COMPILE_DEFINITIONS "OTZARIA_BUILD_SOURCE=\"${OTZARIA_BUILD_SOURCE}\"")

if("$ENV{OTZARIA_DISTRIBUTION_BUILD}" STREQUAL "true")
  set_property(SOURCE "crash_record.cpp" APPEND PROPERTY
    COMPILE_DEFINITIONS "$<$<CONFIG:Release>:OTZARIA_DISTRIBUTION_BUILD>")
endif()

# Disable Windows macros that collide with C++ standard library functions.
target_compile_definitions(${BINARY_NAME} PRIVATE "NOMINMAX")

# Add dependency libraries and include directories. Add any application-specific
# dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter flutter_wrapper_app)
target_link_libraries(${BINARY_NAME} PRIVATE "dwmapi.lib")
# windowscodecs (WIC) — פענוח ה-PNG של סמל ה-splash הנייטיב (splash_window.cpp).
target_link_libraries(${BINARY_NAME} PRIVATE "windowscodecs.lib")
# ole32/shell32/propsys — Jump List מותאם (ICustomDestinationList, IShellLink,
# InitPropVariantFromString) ב-jump_list_manager.cpp.
target_link_libraries(${BINARY_NAME} PRIVATE "ole32.lib")
target_link_libraries(${BINARY_NAME} PRIVATE "shell32.lib")
target_link_libraries(${BINARY_NAME} PRIVATE "propsys.lib")
# psapi — מפת המודולים של גלאי התקיעות (startup_watchdog.cpp).
target_link_libraries(${BINARY_NAME} PRIVATE "psapi.lib")
# comctl32 — SetWindowSubclass של phantom_mouse_button_filter.cpp ו-shift_key_normalizer.cpp.
target_link_libraries(${BINARY_NAME} PRIVATE "comctl32.lib")
# סמן המערכת: בדיקת הרכבת IME (system_caret.cpp).
target_link_libraries(${BINARY_NAME} PRIVATE "imm32.lib")
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

add_dependencies(${BINARY_NAME} otzaria_crash_wer)

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)
