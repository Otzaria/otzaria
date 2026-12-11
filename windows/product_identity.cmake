# Windows VERSIONINFO numbers for Otzaria's own binaries. Same rule as
# tool/windows/OtzariaVersion.ps1; test/installer/product_identity_version_test.dart
# runs both against one table of cases. Rule: docs/security/file-properties-map.md.
#
#   FILEVERSION / PRODUCTVERSION = major.minor.patch.hotfix (each at most 65535)
#   hotfix = build number - (major*1000000 + minor*10000 + patch*100), valid 0..99
#   FileVersion / ProductVersion text = the full pubspec version, build number included
#
# The build number itself never goes into a numeric field: it exceeds 16 bits.

# Sets <hotfix_out> from FLUTTER_VERSION_MAJOR/MINOR/PATCH/BUILD.
function(otzaria_resolve_hotfix hotfix_out)
  foreach(part FLUTTER_VERSION_MAJOR FLUTTER_VERSION_MINOR FLUTTER_VERSION_PATCH)
    if(${part} GREATER 65535)
      message(FATAL_ERROR "${part}=${${part}} does not fit a 16-bit VERSIONINFO field")
    endif()
  endforeach()
  math(EXPR version_base
       "${FLUTTER_VERSION_MAJOR} * 1000000 + ${FLUTTER_VERSION_MINOR} * 10000 + ${FLUTTER_VERSION_PATCH} * 100")
  math(EXPR hotfix "${FLUTTER_VERSION_BUILD} - ${version_base}")
  if(hotfix LESS 0 OR hotfix GREATER 99)
    message(WARNING "Build number ${FLUTTER_VERSION_BUILD} is not the version code of "
                    "${FLUTTER_VERSION_MAJOR}.${FLUTTER_VERSION_MINOR}.${FLUTTER_VERSION_PATCH}; hotfix field set to 0")
    set(hotfix 0)
  endif()
  set(${hotfix_out} ${hotfix} PARENT_SCOPE)
endfunction()

function(otzaria_apply_version_info target)
  otzaria_resolve_hotfix(otz_version_hotfix)
  target_compile_definitions(${target} PRIVATE
    "OTZ_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}"
    "OTZ_VERSION_MINOR=${FLUTTER_VERSION_MINOR}"
    "OTZ_VERSION_PATCH=${FLUTTER_VERSION_PATCH}"
    "OTZ_VERSION_HOTFIX=${otz_version_hotfix}"
    "OTZ_VERSION_TEXT=\"${FLUTTER_VERSION}\"")
endfunction()
