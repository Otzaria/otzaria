program FullInstallerSemanticModelProbe;
{$mode objfpc}{$H+}
uses Classes, SysUtils;

{PDF_FIND_TYPES}

type
  TFindRec = record
    Search: TSearchRec;
    Name: String;
    Attributes: LongInt;
  end;
  TStatusLabel = class
    Caption: String;
    procedure Update;
  end;
  TWizard = class
    StatusLabel: TStatusLabel;
  end;

const
  FILE_ATTRIBUTE_DIRECTORY = 16;
  PartsVariant = {PARTS_VARIANT};
  {MODEL_FOLDER_CONSTANT}
var
  Root, Scenario, SelectedBooksPath, Failure, LogMessages: String;
  OriginalException, BooksRoot, IndexPath, IndexStaging: String;
  BooksBackupPath, IndexBackupPath, PreservedBooksPath: String;
  PreparedLibraryArchive, PreparedIndexArchive: String;
  WizardForm: TWizard;
  LibrarySwapStarted, CleanupAttempted: Boolean;
  CreateAttempts: Integer;
  PdfSearch: array[0..63] of TSearchRec;
  PdfSearchOpen: array[0..63] of Boolean;
  PdfLastError: LongInt;
  PdfCopies: Integer;
  PdfReparsePresented, BooksRenameAttempted, BackupDeleteAttempted: Boolean;

function NativePath(const Value: String): String;
begin Result := StringReplace(Value, '\', PathDelim, [rfReplaceAll]); end;
function DirExists(const Path: String): Boolean;
begin Result := DirectoryExists(NativePath(Path)); end;
function FileExists(const Path: String): Boolean;
begin Result := SysUtils.FileExists(NativePath(Path)); end;
function ExtractFileDir(const Path: String): String;
begin Result := SysUtils.ExtractFileDir(NativePath(Path)); end;
function FileOrDirExists(const Path: String): Boolean;
begin Result := DirExists(Path) or FileExists(Path); end;
function AddBackslash(const Path: String): String;
begin Result := IncludeTrailingPathDelimiter(NativePath(Path)); end;
function ExpandFileName(const Path: String): String;
begin Result := SysUtils.ExpandFileName(NativePath(Path)); end;
function IsStagingPath(const Path: String): Boolean;
begin
  Result := (Pos('.otzaria-books-staging', Path) > 0) or
    (Pos('.otzaria-library-install', Path) > 0);
end;
function ForceDirectories(const Path: String): Boolean;
begin
  if (Scenario = 'mkdir-fails') and
     IsStagingPath(Path) and
     (Pos(SemanticModelFolderName, Path) > 0) then exit(False);
  Result := SysUtils.ForceDirectories(NativePath(Path));
end;
function FindFirst(const Pattern: String; var Rec: TFindRec): Boolean;
begin
  if Scenario = 'pdf-list-fails' then
  begin Result := False; exit; end;
  Result := SysUtils.FindFirst(NativePath(Pattern), faAnyFile, Rec.Search) = 0;
  if Result then begin Rec.Name := Rec.Search.Name; Rec.Attributes := Rec.Search.Attr; end;
end;
function FindNext(var Rec: TFindRec): Boolean;
begin
  Result := SysUtils.FindNext(Rec.Search) = 0;
  if Result then begin Rec.Name := Rec.Search.Name; Rec.Attributes := Rec.Search.Attr; end;
end;
procedure FindClose(var Rec: TFindRec);
begin SysUtils.FindClose(Rec.Search); end;
function CopyFile(const Source, Dest: String; FailIfExists: Boolean): Boolean;
var Input, Output: TFileStream;
begin
  if (Scenario = 'pdf-copy-fails') and (LowerCase(ExtractFileExt(Source)) = '.pdf') then
  begin Result := False; exit; end;
  Result := False;
  if (Scenario = 'copy-fails') and (Pos('tokenizer.json', Source) > 0) then exit;
  if FailIfExists and FileExists(Dest) then exit;
  try
    Input := TFileStream.Create(NativePath(Source), fmOpenRead);
    try
      Output := TFileStream.Create(NativePath(Dest), fmCreate);
      try Output.CopyFrom(Input, 0); finally Output.Free; end;
    finally Input.Free; end;
    if LowerCase(ExtractFileExt(Source)) = '.pdf' then Inc(PdfCopies);
    Result := True;
  except
    Result := False;
  end;
end;
function RenameFile(const Source, Dest: String): Boolean;
begin
  if NativePath(Source) = NativePath(SelectedBooksPath) then BooksRenameAttempted := True;
  if ((Scenario = 'swap-fails') or (Scenario = 'rollback-fails') or
      (Scenario = 'retry-swap-fails')) and IsStagingPath(Source) then exit(False);
  if (Scenario = 'rollback-fails') and (NativePath(Source) = BooksBackupPath) then exit(False);
  if Pos('.otzaria-index-install', Source) > 0 then
  begin
    if Scenario = 'index-target-reappears' then
      SysUtils.ForceDirectories(NativePath(Dest));
    if (Scenario = 'index-swap-fails') or (Scenario = 'index-target-reappears') then
      exit(False);
  end;
  if (Scenario = 'custom-path-success') and
    ((Pos('search volume', Source) > 0) <> (Pos('search volume', Dest) > 0)) then
    raise Exception.Create('rename crossed the fixture volume boundary');
  if DirExists(Dest) or FileExists(Dest) then exit(False);
  if (Scenario = 'books-backup-fails') and (NativePath(Source) = SelectedBooksPath) then exit(False);
  if (Scenario = 'index-backup-fails') and (NativePath(Source) = IndexPath) then exit(False);
  Result := SysUtils.RenameFile(NativePath(Source), NativePath(Dest));
end;
function DelTree(const Path: String; A, B, C: Boolean): Boolean;
var Rec: TSearchRec; Child: String;
begin
  if Pos('.otzaria-books-backup', Path) > 0 then BackupDeleteAttempted := True;
  Result := True;
  if not DirectoryExists(NativePath(Path)) then exit;
  if IsStagingPath(Path) and
     (FileExists(Path + '/seforim.db') or FileExists(Path + '/books/seforim.db')) and
     ((Scenario = 'cleanup-fails') or (Scenario = 'cleanup-raises')) then
  begin
    CleanupAttempted := True;
    if Scenario = 'cleanup-raises' then raise Exception.Create('cleanup fixture failure');
    exit(False);
  end;
  if SysUtils.FindFirst(NativePath(Path) + PathDelim + '*', faAnyFile, Rec) = 0 then
  begin
    repeat
      if (Rec.Name = '.') or (Rec.Name = '..') then continue;
      Child := NativePath(Path) + PathDelim + Rec.Name;
      if (Rec.Attr and faDirectory) <> 0 then
      begin
        if not DelTree(Child, A, B, C) then Result := False;
      end
      else if not SysUtils.DeleteFile(Child) then Result := False;
    until SysUtils.FindNext(Rec) <> 0;
    SysUtils.FindClose(Rec);
  end;
  if not RemoveDir(NativePath(Path)) then Result := False;
end;
function SaveStringToFile(const Path, Value: String; Append: Boolean): Boolean;
var Stream: TFileStream;
begin
  Stream := TFileStream.Create(NativePath(Path), fmCreate);
  try
    if Value <> '' then Stream.WriteBuffer(Value[1], Length(Value));
    Result := True;
  finally Stream.Free; end;
end;
function CreateDir(const Path: String): Boolean;
begin
  Inc(CreateAttempts);
  if Scenario = 'staging-create-fails' then exit(False);
  Result := SysUtils.CreateDir(NativePath(Path));
  if (Scenario = 'staging-create-raced') and Result then
  begin
    SaveStringToFile(Path + '/untouched', 'foreign-staging', False);
    Result := False;
  end;
end;
function ReadFile(const Path: String): String;
var Stream: TFileStream;
begin
  Stream := TFileStream.Create(NativePath(Path), fmOpenRead);
  try
    SetLength(Result, Stream.Size);
    if Result <> '' then Stream.ReadBuffer(Result[1], Length(Result));
  finally Stream.Free; end;
end;
procedure TStatusLabel.Update;
begin end;
function CustomMessage(const Key: String): String;
begin Result := Key; end;
function GetSHA256OfFile(const Path: String): String;
begin Result := 'fixture-digest'; end;
function GetExceptionMessage: String;
begin Result := Exception(ExceptObject).Message; end;
procedure Log(const Value: String);
begin LogMessages := LogMessages + Value + LineEnding; end;
procedure InstReportFailure(const Text, Detail: String; Retry: Boolean);
begin Failure := Text; end;
procedure FailExtraction;
begin
  if (Scenario = 'extract-aborts') or (Scenario = 'catalog-extract-aborts') then
  begin
    InstReportFailure('ExtractionAborted', '', False);
    Abort;
  end;
  raise Exception.Create('extraction fixture failure');
end;
procedure ExtractBundledDatabase(const Archive, Database, Target: String);
begin
  if (Scenario = 'missing-database') and (Database = 'seforim.db') then exit;
  SaveStringToFile(Target + '/' + Database, 'new-library', False);
  if (Scenario = 'catalog-extract-aborts') and (Database <> 'seforim.db') then FailExtraction;
  if (Database = 'seforim.db') and
     ((Scenario = 'extract-aborts') or (Scenario = 'extract-raises') or
      (Scenario = 'cleanup-fails') or (Scenario = 'cleanup-raises') or
      (Scenario = 'custom-path-extract-raises')) then FailExtraction;
end;
procedure ExtractBundledTarArchive(const Archive, Folder, Target: String);
begin
  ForceDirectories(Target + '/' + Folder);
  SaveStringToFile(Target + '/' + Folder + '/partial-book.txt', 'partial-book', False);
  if Scenario = 'catalog-extract-aborts' then FailExtraction;
end;

procedure LibraryInstallFailed(const Text, Detail: String);
begin Failure := Text; end;
procedure ExtractTemporaryFile(const Name: String);
begin end;
function GetLibraryIndexPath(const BooksPath: String): String;
begin
  if (Scenario = 'custom-path-extract-raises') or (Scenario = 'custom-path-success') then
    Result := Root + '/search volume/index'
  else if Scenario = 'index-contains-library' then
    Result := Root + '/index'
  else Result := ExtractFileDir(BooksPath) + '/index';
end;
function UnpackArchive(const Archive, Dest: String; var ErrOutput: String): Boolean;
begin
  if Archive = PreparedLibraryArchive then
  begin
    ForceDirectories(Dest + '/books');
    if Scenario <> 'missing-database' then
      SaveStringToFile(Dest + '/books/seforim.db', 'new-library', False);
    if (Scenario = 'extract-aborts') or (Scenario = 'extract-raises') or
       (Scenario = 'cleanup-fails') or (Scenario = 'cleanup-raises') then FailExtraction;
    if Scenario = 'library-unpack-fails' then exit(False);
  end
  else
  begin
    ForceDirectories(Dest + '/index');
    SaveStringToFile(Dest + '/index/.otzaria_prebuilt_index', 'new-index', False);
    if (Scenario = 'index-extract-raises') or
       (Scenario = 'custom-path-extract-raises') then FailExtraction;
    if Scenario = 'index-unpack-fails' then exit(False);
  end;
  Result := True;
end;

procedure PdfFillFindData(const Rec: TSearchRec; var Data: TPdfFindData);
var I: Integer;
begin
  FillChar(Data, SizeOf(Data), 0);
  Data.Attributes := Rec.Attr;
  for I := 1 to Length(Rec.Name) do Data.FileName[I-1] := Ord(Rec.Name[I]);
  if (Scenario = 'pdf-reparse') and (Rec.Name = 'root.pdf') then
  begin Data.Attributes := Data.Attributes or $400; PdfReparsePresented := True; end;
end;
function DLLGetLastError(): LongInt;
begin Result := PdfLastError; end;
function PdfFindFirstFileW(const Pattern: String; var Data: TPdfFindData): THandle;
var I, Code: Integer;
begin
  Result := THandle(-1);
  if Scenario = 'pdf-list-fails' then begin PdfLastError := 5; exit; end;
  for I := 0 to 63 do
    if not PdfSearchOpen[I] then
    begin
      Code := SysUtils.FindFirst(NativePath(Pattern), faAnyFile, PdfSearch[I]);
      if Code <> 0 then begin PdfLastError := Code; exit; end;
      PdfSearchOpen[I] := True;
      PdfFillFindData(PdfSearch[I], Data);
      Result := I;
      exit;
    end;
  PdfLastError := 4;
end;
function PdfFindNextFileW(Handle: THandle; var Data: TPdfFindData): LongInt;
begin
  Result := 0;
  if (Scenario = 'pdf-next-fails') and (PdfCopies > 0) then
  begin PdfLastError := 5; exit; end;
  if SysUtils.FindNext(PdfSearch[Handle]) <> 0 then
  begin PdfLastError := 18; exit; end;
  PdfFillFindData(PdfSearch[Handle], Data);
  Result := 1;
end;
function PdfFindClose(Handle: THandle): LongInt;
begin
  SysUtils.FindClose(PdfSearch[Handle]);
  PdfSearchOpen[Handle] := False;
  Result := 1;
end;

{EXTRACTED_ROUTINES}

procedure Check(Condition: Boolean; const Message: String);
begin if not Condition then raise Exception.Create(Message); end;

var Model, Staging: String; Failed, FailureExpected, CleanupFailureExpected: Boolean;
begin
  Scenario := ParamStr(1);
  Root := ParamStr(2) + '/' + Scenario;
  SelectedBooksPath := Root + '/books';
  if (Scenario = 'custom-path-extract-raises') or (Scenario = 'custom-path-success') then
    SelectedBooksPath := Root + '/custom ספרים/books';
  if Scenario = 'index-contains-library' then SelectedBooksPath := Root + '/index/books';
  if PartsVariant then Staging := Root + '/.otzaria-library-install'
  else Staging := Root + '/.otzaria-books-staging';
  if Scenario = 'staging-is-library' then SelectedBooksPath := Staging;
  BooksRoot := ExtractFileDir(SelectedBooksPath);
  BooksBackupPath := BooksRoot + '/.otzaria-books-backup';
  IndexPath := GetLibraryIndexPath(SelectedBooksPath);
  IndexStaging := ExtractFileDir(IndexPath) + '/.otzaria-index-install';
  IndexBackupPath := IndexPath + '.otzaria-install-backup';
  PreservedBooksPath := SelectedBooksPath;
  Staging := BooksRoot + '/' + ExtractFileName(Staging);
  if Scenario = 'occupied-staging' then
  begin
    ForceDirectories(Staging);
    SaveStringToFile(Staging + '/untouched', 'foreign-staging', False);
  end;
  ForceDirectories(SelectedBooksPath);
  SaveStringToFile(SelectedBooksPath + '/seforim.db', 'old-library', False);
  ForceDirectories(IndexPath);
  SaveStringToFile(IndexPath + '/.otzaria_prebuilt_index', 'old-index', False);
  if Scenario = 'occupied-staging' then
  begin
    SaveStringToFile(BooksBackupPath, 'foreign-books-backup', False);
    SaveStringToFile(IndexBackupPath, 'foreign-index-backup', False);
  end;
  SaveStringToFile(Root + '/personal notes.txt', 'user-data', False);
  PreparedLibraryArchive := 'library.tar.zst';
  if Scenario <> 'no-index' then PreparedIndexArchive := 'index.tar.zst';
  if (not PartsVariant) or (Scenario = 'no-index') or (Scenario = 'occupied-staging') then
  begin
    ForceDirectories(IndexStaging);
    SaveStringToFile(IndexStaging + '/untouched', 'unrequested-index', False);
  end;
  ForceDirectories(Root + '/.otzaria-indexed-install');
  SaveStringToFile(Root + '/.otzaria-indexed-install/untouched', 'legacy-data', False);
  ForceDirectories(Root + '/DownloadAssistant/cache');
  SaveStringToFile(Root + '/DownloadAssistant/cache/untouched', 'download-cache', False);
  Model := SelectedBooksPath + '/' + SemanticModelFolderName;
  if Scenario = 'empty-model' then ForceDirectories(Model);
  if (Scenario <> 'no-model') and (Scenario <> 'empty-model') then
  begin
    ForceDirectories(Model + '/cache');
    ForceDirectories(Model + '/empty');
    SaveStringToFile(Model + '/query.int8.onnx', 'query-graph', False);
    SaveStringToFile(Model + '/tokenizer.json', 'tokenizer', False);
    SaveStringToFile(Model + '/document.fp32.onnx', 'passage-graph', False);
    SaveStringToFile(Model + '/model.json', 'identity', False);
    SaveStringToFile(Model + '/.otzaria-semantic', '', False);
    SaveStringToFile(Model + '/LICENSE', 'license', False);
    SaveStringToFile(Model + '/cache/entry', 'nested-data', False);
  end;
  ForceDirectories(SelectedBooksPath + '/talmud');
  ForceDirectories(SelectedBooksPath + '/personal/nested');
  SaveStringToFile(SelectedBooksPath + '/talmud/tractate.PDF', 'existing-bavli', False);
  SaveStringToFile(SelectedBooksPath + '/personal/nested/notes.pdf', 'personal-pdf', False);
  SaveStringToFile(SelectedBooksPath + '/root.pdf', 'root-pdf', False);
  if Scenario = 'no-index' then
  begin
    ForceDirectories(IndexBackupPath);
    SaveStringToFile(IndexBackupPath + '/untouched', 'unrequested-index-backup', False);
  end;
  if Scenario = 'retry-swap-fails' then
  begin
    if not RenameFile(SelectedBooksPath, BooksBackupPath) then
      raise Exception.Create('fixture could not stage previous books backup');
    if PartsVariant and not RenameFile(IndexPath, IndexBackupPath) then
      raise Exception.Create('fixture could not stage previous index backup');
  end;
  if (Scenario = 'retry-swap-fails') or (Scenario = 'rollback-fails') then
  begin
    PreservedBooksPath := BooksBackupPath;
    Model := BooksBackupPath + '/' + SemanticModelFolderName;
  end;
  WizardForm := TWizard.Create;
  WizardForm.StatusLabel := TStatusLabel.Create;
  Failed := False;
  FailureExpected := (Pos('fails', Scenario) > 0) or (Pos('aborts', Scenario) > 0) or
    (Pos('raises', Scenario) > 0) or (Scenario = 'pdf-reparse') or (Scenario = 'missing-database') or
    (Scenario = 'index-target-reappears') or (Scenario = 'index-contains-library') or
    (Scenario = 'staging-create-raced');
  CleanupFailureExpected := (Scenario = 'cleanup-fails') or (Scenario = 'cleanup-raises');
  try
    try
      {INSTALL_ROUTINE}
    except
      on E: EAbort do Failed := True;
      on E: Exception do
      begin
        if E.Message <> 'extraction fixture failure' then raise;
        OriginalException := E.Message;
        Failed := True;
      end;
    end;
    Failed := Failed or (Failure <> '');
    if FailureExpected then
    begin
      if Pos('pdf-', Scenario) = 1 then
      begin
        Check(not BooksRenameAttempted, 'PDF failure renamed original books');
        Check(not BackupDeleteAttempted, 'PDF failure deleted backup');
      end;
      if Scenario = 'pdf-next-fails' then Check(PdfCopies > 0, 'failure was not injected after a copied PDF');
      if Scenario = 'pdf-reparse' then Check(PdfReparsePresented, 'reparse was not presented');
      Check(Failed and ((Failure <> '') or (OriginalException <> '')), 'failed installation must preserve its failure');
      Check(FileExists(PreservedBooksPath + '/seforim.db'), 'failed installation lost original database');
      Check(ReadFile(PreservedBooksPath + '/seforim.db') = 'old-library', 'failed installation changed original database');
      if PartsVariant and ((Scenario = 'retry-swap-fails') or (Scenario = 'index-target-reappears')) then
        Check(ReadFile(IndexBackupPath + '/.otzaria_prebuilt_index') = 'old-index', 'failed installation lost index backup')
      else
        Check(ReadFile(IndexPath + '/.otzaria_prebuilt_index') = 'old-index', 'failed installation changed original index');
    end
    else
    begin
      Check(not Failed, 'successful installation aborted');
      Check(ReadFile(SelectedBooksPath + '/seforim.db') = 'new-library', 'new database missing');
      Check(not DirExists(BooksRoot + '/.otzaria-books-backup'), 'successful swap retained old library');
      if PartsVariant and (Scenario <> 'no-index') then
        Check(ReadFile(IndexPath + '/.otzaria_prebuilt_index') = 'new-index', 'new index missing')
      else
        Check(ReadFile(IndexPath + '/.otzaria_prebuilt_index') = 'old-index', 'unrequested index changed');
    end;
    if CleanupFailureExpected then
    begin
      Check(CleanupAttempted, 'cleanup was not attempted');
      Check(DirExists(Staging), 'fixture must retain staging after a failed deletion');
      Check(Pos(NativePath(Staging), NativePath(LogMessages)) > 0, 'cleanup failure did not log its path');
      Check(OriginalException = 'extraction fixture failure', 'cleanup replaced the original exception');
      if Scenario = 'cleanup-raises' then
        Check(Pos('cleanup fixture failure', LogMessages) > 0, 'cleanup exception was not logged');
    end
    else if (Scenario = 'occupied-staging') or (Scenario = 'staging-create-raced') then
      Check(ReadFile(Staging + '/untouched') = 'foreign-staging', 'installation changed preexisting staging')
    else if Scenario <> 'staging-is-library' then
      Check(not DirExists(Staging), 'installation retained staging');
    if Scenario = 'occupied-staging' then
    begin
      Check(ReadFile(BooksBackupPath) = 'foreign-books-backup', 'preexisting books backup changed');
      Check(ReadFile(IndexBackupPath) = 'foreign-index-backup', 'preexisting index backup changed');
      Check(not DirExists(Staging + '-1'), 'owned staging was not cleaned');
      Check(not DirExists(IndexStaging + '-1'), 'owned index staging was not cleaned');
    end;
    if (Scenario = 'staging-create-fails') or (Scenario = 'staging-create-raced') then
      Check(CreateAttempts = 1, 'staging creation retried after a filesystem failure');
    if Scenario = 'index-contains-library' then
      Check(CreateAttempts = 0, 'overlapping targets were not rejected before extraction');
    if Scenario = 'rollback-fails' then
      Check(Pos(NativePath(BooksBackupPath), NativePath(LogMessages)) > 0, 'rollback failure did not log backup path');
    if Scenario = 'index-target-reappears' then
      Check(DirExists(IndexPath), 'rollback removed the newly occupied index directory');
    if Scenario = 'no-index' then
      Check(ReadFile(IndexBackupPath + '/untouched') = 'unrequested-index-backup', 'unrequested index backup changed');
    if PartsVariant and (Scenario <> 'no-index') and (Scenario <> 'occupied-staging') then
      Check(not DirExists(IndexStaging), 'installation retained index staging')
    else Check(ReadFile(IndexStaging + '/untouched') = 'unrequested-index', 'unrequested index staging changed');
    Check(ReadFile(Root + '/personal notes.txt') = 'user-data', 'installation changed unrelated user data');
    Check(ReadFile(Root + '/.otzaria-indexed-install/untouched') = 'legacy-data', 'unowned legacy staging changed');
    Check(ReadFile(Root + '/DownloadAssistant/cache/untouched') = 'download-cache', 'download cache changed');
    Check(ReadFile(PreservedBooksPath + '/talmud/tractate.PDF') = 'existing-bavli', 'bundled PDF lost');
    Check(ReadFile(PreservedBooksPath + '/personal/nested/notes.pdf') = 'personal-pdf', 'nested PDF lost');
    Check(ReadFile(PreservedBooksPath + '/root.pdf') = 'root-pdf', 'root PDF lost');
    for PdfCopies := 0 to 63 do Check(not PdfSearchOpen[PdfCopies], 'enumeration handle leaked');
    if Scenario = 'no-model' then Check(not DirExists(Model), 'fresh install manufactured a model')
    else if Scenario = 'empty-model' then Check(DirExists(Model), 'empty model directory lost')
    else
    begin
      Check(ReadFile(Model + '/query.int8.onnx') = 'query-graph', 'query graph lost');
      Check(ReadFile(Model + '/tokenizer.json') = 'tokenizer', 'tokenizer lost');
      Check(ReadFile(Model + '/document.fp32.onnx') = 'passage-graph', 'passage graph lost');
      Check(ReadFile(Model + '/model.json') = 'identity', 'model identity lost');
      Check(ReadFile(Model + '/LICENSE') = 'license', 'license lost');
      Check(FileExists(Model + '/.otzaria-semantic'), 'ownership marker lost');
      Check(ReadFile(Model + '/cache/entry') = 'nested-data', 'nested model data lost');
      Check(DirExists(Model + '/empty'), 'empty nested model directory lost');
    end;
  finally
    WizardForm.StatusLabel.Free;
    WizardForm.Free;
  end;
  WriteLn('OK ', Scenario);
end.
