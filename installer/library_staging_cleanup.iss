function LibraryPathsOverlap(const First, Second: String): Boolean;
var
  FirstPath, SecondPath: String;
begin
  Result := False;
  if (First = '') or (Second = '') then
    exit;
  FirstPath := Lowercase(AddBackslash(ExpandFileName(First)));
  SecondPath := Lowercase(AddBackslash(ExpandFileName(Second)));
  Result := (Pos(FirstPath, SecondPath) = 1) or (Pos(SecondPath, FirstPath) = 1);
end;

function AvailableLibraryPath(const BasePath, BooksPath, IndexPath: String): String;
var
  Attempt: Integer;
begin
  Result := BasePath;
  for Attempt := 1 to 100 do
  begin
    if not FileOrDirExists(Result) and not LibraryPathsOverlap(Result, BooksPath) and
      not LibraryPathsOverlap(Result, IndexPath) then
      exit;
    Result := BasePath + '-' + IntToStr(Attempt);
  end;
  Result := '';
end;

function CreateLibraryStaging(const BasePath, BooksPath, IndexPath: String): String;
begin
  Result := AvailableLibraryPath(BasePath, BooksPath, IndexPath);
  // CreateDir מצליח רק אם נוצרה תיקייה חדשה, גם כשמתקין אחר מקדים אותנו.
  if (Result <> '') and ForceDirectories(ExtractFileDir(Result)) and CreateDir(Result) then
    exit;
  Log('Could not create library installation staging: ' + BasePath);
  Result := '';
end;

procedure RestoreLibraryBackup(const BackupPath, TargetPath: String);
begin
  if not RenameFile(BackupPath, TargetPath) then
    Log('Could not restore library backup: ' + BackupPath + ' -> ' + TargetPath);
end;

// נקרא רק עבור תיקיות ההכנה של ההתקנה הנוכחית, גם כשחילוץ חלקי נעצר.
// כשל בניקוי מתועד ואינו מחליף את השגיאה המקורית של ההתקנה.
procedure CleanupLibraryStaging(const Path: String);
begin
  if Path = '' then
    exit;
  try
    if not DelTree(Path, True, True, True) then
      Log('Could not remove library installation staging: ' + Path);
  except
    Log('Could not remove library installation staging: ' + Path +
      ' - ' + GetExceptionMessage);
  end;
end;
