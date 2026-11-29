; Tiny installer used by signing_native_smoke.yml to prove the real Inno Setup
; SignTool / SignedUninstaller wiring (same block as installer/otzaria.iss).
#define MyAppName "OtzariaSigningSmoke"
[Setup]
AppId={{5C1B8F0E-3B7A-4E2C-9A55-0D7E4B6A1C11}
AppName={#MyAppName}
AppVersion=1.0
DefaultDirName={autopf}\{#MyAppName}
PrivilegesRequired=lowest
Uninstallable=yes
CreateUninstallRegKey=yes
DisableProgramGroupPage=yes
#ifdef SignInstaller
SignTool=otzariasign
SignedUninstaller=yes
#endif
OutputDir={#SmokeOut}
OutputBaseFilename=smoke-setup
Compression=lzma
[Files]
Source: "{#SmokeBin}\otzaria.exe"; DestDir: "{app}"
