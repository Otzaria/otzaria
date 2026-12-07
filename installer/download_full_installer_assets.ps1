# מוריד את נכסי הספרייה וכלי החילוץ שמתקין ה-FULL אורז (otzaria_full.iss),
# אל installer\library_db ו-installer\{zstd,7za}.exe. משותף ל-x64 ול-ARM64.

Set-Location (Split-Path -Parent $PSScriptRoot)

Write-Host "Downloading bundled library assets for full installer..."
$ErrorActionPreference = "Stop"
# אימות מונע רייט-לימיט של api.github.com (ה-IP של ה-runner משותף עם משתמשים אחרים)
$apiHeaders = @{ Authorization = "Bearer $env:GH_TOKEN" }

try {
  # הורדת מסד הספרייה הראשי. LIBRARY_DB_RELEASE_TAG מצמיד את כל ה-jobs של
  # ריצת build-and-announce לאותו release; בלעדיו נלקח האחרון.
  $libraryReleases = "https://api.github.com/repos/Otzaria/SeforimLibrary/releases"
  $libraryTag = $env:LIBRARY_DB_RELEASE_TAG
  $libraryReleaseApi = if ($libraryTag) { "$libraryReleases/tags/$libraryTag" } else { "$libraryReleases/latest" }
  $libraryRelease = Invoke-RestMethod -Uri $libraryReleaseApi -Headers $apiHeaders
  if ($libraryTag -and $libraryRelease.tag_name -cne $libraryTag) {
    Write-Host "::error::$libraryReleaseApi is release $($libraryRelease.tag_name), not the pinned $libraryTag"
    exit 1
  }
  # מסכמה 6 ה-DB מתפרסם בשם משלו; seforim.db.zst שמור לסכמה 5 ומטה.
  # DB מעל מגבלת הנכס של GitHub מתפרסם כ-<name>.part-NNN ולצדם <name>.manifest.json.
  $dbAsset = $null
  $dbManifest = $null
  foreach ($name in @("seforim-schema8.db.zst", "seforim-schema7.db.zst", "seforim-schema6.db.zst", "seforim.db.zst")) {
    $dbAsset = $libraryRelease.assets | Where-Object { $_.name -eq $name }
    if ($dbAsset) { break }
    $dbManifest = $libraryRelease.assets | Where-Object { $_.name -eq "$name.manifest.json" }
    if ($dbManifest) { break }
  }

  if (-not $dbAsset -and -not $dbManifest) {
    Write-Host "::error::Could not find seforim-schema8.db.zst, seforim-schema7.db.zst, seforim-schema6.db.zst or seforim.db.zst, whole or split, in release $($libraryRelease.tag_name)"
    exit 1
  }

  Write-Host "Library version: $($libraryRelease.tag_name)"

  if (Test-Path "installer\library_db") {
    Remove-Item -Path "installer\library_db" -Recurse -Force
  }
  New-Item -ItemType Directory -Path "installer\library_db" -Force | Out-Null

  # הורדת ה-DB הדחוס שה-installer יחלץ בזמן ההתקנה
  $ProgressPreference = 'SilentlyContinue'
  if ($dbAsset) {
    Write-Host "Downloading from: $($dbAsset.browser_download_url)"
    Write-Host "Size: $([math]::Round($dbAsset.size / 1MB, 2)) MB"
    Invoke-WebRequest -Uri $dbAsset.browser_download_url -OutFile "installer\library_db\seforim.db.zst" -UseBasicParsing
  } else {
    $partsDir = "installer\library_db_parts"
    if (Test-Path $partsDir) { Remove-Item -Path $partsDir -Recurse -Force }
    New-Item -ItemType Directory -Path $partsDir -Force | Out-Null
    $manifestPath = Join-Path $partsDir $dbManifest.name
    Invoke-WebRequest -Uri $dbManifest.browser_download_url -OutFile $manifestPath -UseBasicParsing
    foreach ($part in (Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json).parts) {
      $partAsset = $libraryRelease.assets | Where-Object { $_.name -eq $part.name }
      if (-not $partAsset) {
        Write-Host "::error::$($dbManifest.name) lists $($part.name), which the release does not carry"
        exit 1
      }
      Write-Host "Downloading part: $($part.name) ($([math]::Round($part.size / 1MB, 2)) MB)"
      Invoke-WebRequest -Uri $partAsset.browser_download_url -OutFile (Join-Path $partsDir $part.name) -UseBasicParsing
    }
    # מאמת כל חלק ואת השלם לפי ה-sha256 שבמניפסט.
    & "$PSScriptRoot\..\tool\release\assemble_split_asset.ps1" $manifestPath "installer\library_db\seforim.db.zst"
    Remove-Item -Path $partsDir -Recurse -Force
  }
  Write-Host "Compressed library DB downloaded successfully"

  # הורדת מסד הקטלוגים החיצוני
  Write-Host "Downloading external catalog DB for full installer from Otzaria/otzar-HB_catalog..."
  $catalogRelease = Invoke-RestMethod -Uri "https://api.github.com/repos/Otzaria/otzar-HB_catalog/releases/latest" -Headers $apiHeaders
  $catalogAsset = $catalogRelease.assets | Where-Object { $_.name -eq "otzar-HB_catalog.db.zst" }

  if (-not $catalogAsset) {
    Write-Host "::error::Could not find otzar-HB_catalog.db.zst in latest release"
    exit 1
  }

  Write-Host "Catalog version: $($catalogRelease.tag_name)"
  Write-Host "Downloading from: $($catalogAsset.browser_download_url)"
  Write-Host "Size: $([math]::Round($catalogAsset.size / 1MB, 2)) MB"
  Invoke-WebRequest -Uri $catalogAsset.browser_download_url -OutFile "installer\library_db\otzar-HB_catalog.db.zst" -UseBasicParsing
  Write-Host "Compressed external catalog DB downloaded successfully"

  # כלי החילוץ שה-installer אורז (zstd.exe ו-7za.exe): גרסה מדויקת, והורדה מאומתת מול ה-SHA-256
  # שב-tool/signing/windows/components.json. לא "latest": אותו קובץ בכל בנייה, גם ב-ARM64.
  & "$PSScriptRoot\..\tool\signing\windows\stage_third_party.ps1" -Destination "installer" -Tool zstd.exe, 7za.exe
  Write-Host "zstd.exe and 7za.exe prepared successfully"

  # קובץ הארכיון יכול להיות שלם או מפוצל; קוראים את הסכמה מהמסד עצמו.
  $dbProbe = Join-Path ([IO.Path]::GetTempPath()) ("otzaria-schema-" + [guid]::NewGuid() + ".db")
  try {
    & "installer\zstd.exe" -d -f --long=31 --memory=2048MB "installer\library_db\seforim.db.zst" -o $dbProbe
    if ($LASTEXITCODE -ne 0) { throw "Could not decompress the delivered library DB for schema detection" }
    $bavliPolicy = & python "$PSScriptRoot\..\tool\release\bavli_library_schema.py" $dbProbe
    if ($LASTEXITCODE -ne 0) { throw "Could not identify the delivered library schema" }
    if ($bavliPolicy -eq "legacy") {
      $talmudArchiveUrl = "https://github.com/Otzaria/otzaria-library/releases/latest/download/talmud_bavli_latest.tar.zst"
      Invoke-WebRequest -Uri $talmudArchiveUrl -OutFile "installer\library_db\talmud_bavli_latest.tar.zst" -UseBasicParsing
    }
  } finally {
    Remove-Item -LiteralPath $dbProbe -Force -ErrorAction SilentlyContinue
  }

  # מילון המורפולוגיה (lexical.db) של החיפוש המקורב. ב-release הוא אינו
  # דחוס, לכן דוחסים כאן עם zstd שכבר הוכן, כדי שה-installer יחלץ אותו
  # כמו שאר מסדי הנתונים.
  # lexical-v2.db הוא המילון המתוקן; lexical.db קפוא לגרסאות ישנות של התוכנה.
  # מקומית הוא נשמר תמיד כ-lexical.db.
  Write-Host "Downloading morphology dictionary (lexical-v2.db) from Otzaria/SeforimMagicIndexer..."
  $lexicalBase = "https://github.com/Otzaria/SeforimMagicIndexer/releases/latest/download"
  try {
    Invoke-WebRequest -Uri "$lexicalBase/lexical-v2.db" -OutFile "installer\library_db\lexical.db" -UseBasicParsing
  }
  catch {
    Write-Host "lexical-v2.db unavailable, falling back to lexical.db"
    Invoke-WebRequest -Uri "$lexicalBase/lexical.db" -OutFile "installer\library_db\lexical.db" -UseBasicParsing
  }
  & "installer\zstd.exe" -19 --long=31 -T0 -f "installer\library_db\lexical.db" -o "installer\library_db\lexical.db.zst"
  if ($LASTEXITCODE -ne 0) {
    Write-Host "::error::Failed to compress lexical.db"
    exit 1
  }
  Remove-Item -Path "installer\library_db\lexical.db" -Force
  Write-Host "Morphology dictionary compressed successfully"
}
catch {
  Write-Host "::error::Failed to download library: $_"
  exit 1
}
