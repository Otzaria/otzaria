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

// הקבצים שהתוכנה מנהלת בתיקיית הספרייה (DatabaseConstants.libraryManagedEntryNames),
// וקובצי לוואי וארכיונים של המסדים; כל השאר שייך למשתמש.
function IsManagedLibraryEntry(const Name: String): Boolean;
var
  Names: String;
begin
  Names :=
    '|seforim.db|seforim.db-wal|seforim.db-shm|seforim.db-journal|seforim.db.zst' +
    '|lexical.db|lexical.db.version|lexical.db.next|lexical.db.next.version|lexical.db.zst' +
    '|otzar-hb_catalog.db|otzar-hb_catalog.db-wal|otzar-hb_catalog.db-shm' +
    '|otzar-hb_catalog.db-journal|otzar-hb_catalog.db.zst' +
    '|version.txt|files_manifest.json|תלמוד בבלי|תלמוד בבלי.update-old' +
    '|meivin-qa491-onnx|';
  // Lowercase של Inno הופך אותיות עבריות ל-'?', ולכן השם נבדק גם כמו שהוא.
  Result := (Pos('|' + Name + '|', Names) > 0) or
    (Pos('|' + Lowercase(Name) + '|', Names) > 0);
end;

// מוחק את הספרייה שהוחלפה אחרי שקובצי המשתמש שבה עברו לספרייה החדשה.
// פריט שלא עבר משאיר את הגיבוי כולו: זה העותק היחיד שלו.
procedure RemoveReplacedLibrary(const BackupPath, BooksPath: String);
var
  FindRec: TFindRec;
  Entries: TStringList;
  I: Integer;
  EntryPath: String;
  AllMoved, BackupIsLink: Boolean;
begin
  if not FindFirst(BackupPath, FindRec) then
  begin
    Log('Could not inspect the replaced library, keeping the backup: ' + BackupPath);
    exit;
  end;
  BackupIsLink := (FindRec.Attributes and FILE_ATTRIBUTE_REPARSE_POINT) <> 0;
  FindClose(FindRec);
  if BackupIsLink then
  begin
    Log('The replaced library is a link, keeping the backup: ' + BackupPath);
    exit;
  end;
  AllMoved := True;
  Entries := TStringList.Create;
  try
    if FindFirst(BackupPath + '\*', FindRec) then
    try
      repeat
        if (FindRec.Name <> '.') and (FindRec.Name <> '..') then
          Entries.Add(FindRec.Name);
      until not FindNext(FindRec);
    finally
      FindClose(FindRec);
    end;
    for I := 0 to Entries.Count - 1 do
      if not IsManagedLibraryEntry(Entries[I]) and
        not RenameFile(BackupPath + '\' + Entries[I], BooksPath + '\' + Entries[I]) then
        AllMoved := False;
    if AllMoved then
      for I := 0 to Entries.Count - 1 do
        if IsManagedLibraryEntry(Entries[I]) then
        begin
          EntryPath := BackupPath + '\' + Entries[I];
          if not DeleteFile(EntryPath) then
            CleanupLibraryStaging(EntryPath);
        end;
  finally
    Entries.Free;
  end;
  // מחיקה של תיקייה ריקה בלבד מגינה על פריטים שהסריקה לא מצאה.
  if not AllMoved or not RemoveDir(BackupPath) then
    Log('User files could not be moved, keeping the library backup: ' + BackupPath);
end;
