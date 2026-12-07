// Single identity for the VERSIONINFO of Otzaria's own Windows binaries.
// Must match tool/identity/product_identity.json (enforced by
// test/installer/product_identity_test.dart).
#pragma once

#define OTZ_COMPANY_NAME "Otzaria Project"
#define OTZ_PRODUCT_NAME "Otzaria / אוצריא"
#define OTZ_LEGAL_COPYRIGHT "Copyright (c) 2026 Otzaria Project"

// The numeric FILEVERSION keeps the build number, clamped to the 16 bits a
// version field holds.
#if defined(FLUTTER_VERSION_MAJOR) && defined(FLUTTER_VERSION_MINOR) && defined(FLUTTER_VERSION_PATCH) && defined(FLUTTER_VERSION_BUILD)
#define OTZ_VERSION_AS_NUMBER FLUTTER_VERSION_MAJOR,FLUTTER_VERSION_MINOR,FLUTTER_VERSION_PATCH,(FLUTTER_VERSION_BUILD & 0xFFFF)
#else
#define OTZ_VERSION_AS_NUMBER 1,0,0,0
#endif

#if defined(FLUTTER_VERSION)
#define OTZ_VERSION_AS_STRING FLUTTER_VERSION
#else
#define OTZ_VERSION_AS_STRING "1.0.0"
#endif
