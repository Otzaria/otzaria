program DownloadAssistantCacheProbe;
{$mode objfpc}{$H+}
uses
  Classes, SysUtils{$IFDEF UNIX}, BaseUnix{$ENDIF};

type
  TArrayOfString = array of String;
  TFindRec = record
    Search: TSearchRec;
    Name: String;
    Attributes: LongInt;
  end;

const
  FILE_ATTRIBUTE_DIRECTORY = 16;
  ZmanenuArchive = 'zmanenu-offline.tar.zst';

var
  Root, Scenario, OutBase, OutSubDir, ZmanenuOutDir, LogMessages: String;
  CacheLeaseName: String;
  ManifestLoaded, ZmanenuLoaded, ZmanenuIsSelected: Boolean;
  CacheSessionActive, FailMutex, FailHardLink, MutexHeld: Boolean;
  CompId, CompOutputFolder, ZmanenuName, ZmanenuSha: TArrayOfString;
  CompSelected: array of Boolean;
  CompAssetStart, CompAssetCount: array of Integer;
  AssetKind, AssetName, AssetSha: TArrayOfString;
  AssetPartStart, AssetPartCount, AssetComp: array of Integer;
  PartName, PartSha, LockedFiles, GoodLegacyFiles: TArrayOfString;

function NativePath(const Value: String): String;
begin
  Result := StringReplace(Value, '\', PathDelim, [rfReplaceAll]);
end;

function DirExists(const Path: String): Boolean;
begin
  Result := DirectoryExists(NativePath(Path));
end;

function FileExists(const Path: String): Boolean;
begin
  Result := SysUtils.FileExists(NativePath(Path));
end;

function DeleteFile(const Path: String): Boolean;
begin
  Result := SysUtils.DeleteFile(NativePath(Path));
end;

function RenameFile(const OldName, NewName: String): Boolean;
begin
  Result := SysUtils.RenameFile(NativePath(OldName), NativePath(NewName));
end;

function RemoveBackslashUnlessRoot(const Path: String): String;
begin
  Result := ExcludeTrailingPathDelimiter(NativePath(Path));
end;

function AddBackslash(const Path: String): String;
begin
  Result := IncludeTrailingPathDelimiter(NativePath(Path));
end;

function ForceDirectories(const Dir: String): Boolean;
begin
  Result := SysUtils.ForceDirectories(NativePath(Dir));
end;

function FindFirst(const Pattern: String; var Rec: TFindRec): Boolean;
begin
  Result := SysUtils.FindFirst(NativePath(Pattern), faAnyFile, Rec.Search) = 0;
  if Result then
  begin
    Rec.Name := Rec.Search.Name;
    if (Rec.Search.Attr and faDirectory) <> 0 then
      Rec.Attributes := FILE_ATTRIBUTE_DIRECTORY
    else
      Rec.Attributes := 0;
  end;
end;

function FindNext(var Rec: TFindRec): Boolean;
begin
  Result := SysUtils.FindNext(Rec.Search) = 0;
  if Result then
  begin
    Rec.Name := Rec.Search.Name;
    if (Rec.Search.Attr and faDirectory) <> 0 then
      Rec.Attributes := FILE_ATTRIBUTE_DIRECTORY
    else
      Rec.Attributes := 0;
  end;
end;

procedure FindClose(var Rec: TFindRec);
begin
  SysUtils.FindClose(Rec.Search);
end;

procedure Log(const S: String);
begin
  LogMessages := LogMessages + S + #10;
end;

function LegacyCacheDir(): String;
begin
  Result := Root + '\cache';
end;

function LegacyCachePath(const Name: String): String;
begin
  Result := LegacyCacheDir() + '\' + Name;
end;

function CacheDir(): String;
begin
  Result := Root + '\managed-cache\downloads-v1';
end;

function CachePath(const Name: String): String;
begin
  Result := CacheDir() + '\' + Name;
end;

function MarkerPath(const Name: String): String;
begin
  Result := CachePath(Name) + '.sha256';
end;

function OutputBaseDir(): String;
begin
  Result := OutBase;
end;

function OutputDir(): String;
begin
  Result := OutSubDir;
end;

function AssetOutputDir(AssetIndex: Integer): String;
var
  Folder: String;
begin
  Result := OutputDir();
  Folder := CompOutputFolder[AssetComp[AssetIndex]];
  if Folder <> '' then
    Result := Result + '\' + StringReplace(Folder, '/', '\', [rfReplaceAll]);
end;

function ZmanenuSelected(): Boolean;
begin
  Result := ZmanenuIsSelected;
end;

function ExistingDirectoryPath(const Dir: String): String;
begin
  Result := Lowercase(RemoveBackslashUnlessRoot(ExpandFileName(NativePath(Dir))));
end;

function CacheFileIsLocked(const Path: String): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to Length(LockedFiles) - 1 do
    if CompareText(NativePath(LockedFiles[I]), NativePath(Path)) = 0 then
    begin
      Result := True;
      exit;
    end;
end;

function CacheLockMutex(): Boolean;
begin
  if FailMutex then
    exit(False);
  MutexHeld := True;
  Result := True;
end;

procedure CacheUnlockMutex();
begin
  MutexHeld := False;
end;

procedure PutFile(const Path, Content: String);
var
  F: TFileStream;
  Native: String;
begin
  Native := NativePath(Path);
  SysUtils.ForceDirectories(ExtractFileDir(Native));
  F := TFileStream.Create(Native, fmCreate);
  try
    if Length(Content) > 0 then
      F.WriteBuffer(Content[1], Length(Content));
  finally
    F.Free;
  end;
end;

function ReadText(const Path: String): String;
var
  F: TFileStream;
begin
  F := TFileStream.Create(NativePath(Path), fmOpenRead);
  try
    SetLength(Result, F.Size);
    if F.Size > 0 then
      F.ReadBuffer(Result[1], F.Size);
  finally
    F.Free;
  end;
end;

procedure WriteMarker(const Name, Sha: String);
begin
  PutFile(MarkerPath(Name), Lowercase(Sha) + '  ' + Name + #10);
end;

function CachedFileIsGood(const Name: String; Size: Int64; const Sha: String): Boolean;
var
  Content: String;
begin
  Result := False;
  if (Sha = '') or not FileExists(CachePath(Name)) or not FileExists(MarkerPath(Name)) then
    exit;
  Content := ReadText(CachePath(Name));
  Result := (Length(Content) = Size) and (Pos(Lowercase(Sha), Lowercase(ReadText(MarkerPath(Name)))) = 1);
end;

function LegacyFileIsGood(const Name: String; Size: Int64; const Sha: String): Boolean;
var
  I: Integer;
  Content: String;
begin
  Result := False;
  if (Sha = '') or not FileExists(LegacyCachePath(Name)) then
    exit;
  Content := ReadText(LegacyCachePath(Name));
  if Length(Content) <> Size then
    exit;
  for I := 0 to Length(GoodLegacyFiles) - 1 do
    if CompareText(GoodLegacyFiles[I], Name) = 0 then
      exit(True);
end;

function HashFile(const Path: String): String;
begin
  Result := '';
  if FileExists(Path) and (ReadText(Path) = 'setup') then
    Result := Lowercase(AssetSha[0]);
end;

function CreateHardLink(const Dest, Src: String; Reserved: Integer): Boolean;
begin
  if FailHardLink then
    exit(False);
  {$IFDEF UNIX}
  Result := fpLink(PChar(NativePath(Src)), PChar(NativePath(Dest))) = 0;
  {$ELSE}
  Result := False;
  {$ENDIF}
end;

function CopyFile(const Src, Dest: String; FailIfExists: Boolean): Boolean;
var
  InS, OutS: TFileStream;
begin
  Result := False;
  if FailIfExists and FileExists(Dest) then
    exit;
  try
    SysUtils.ForceDirectories(ExtractFileDir(NativePath(Dest)));
    InS := TFileStream.Create(NativePath(Src), fmOpenRead);
    try
      OutS := TFileStream.Create(NativePath(Dest), fmCreate);
      try
        if InS.Size > 0 then
          OutS.CopyFrom(InS, InS.Size);
      finally
        OutS.Free;
      end;
    finally
      InS.Free;
    end;
    Result := True;
  except
    Result := False;
  end;
end;

function FileSize64(const Path: String; var Size: Int64): Boolean;
begin
  Result := FileExists(Path);
  if Result then
    Size := Length(ReadText(Path));
end;

const
  CacheOwnerName = '.assistant-cache-owner-v1';

{EXTRACTED_ROUTINES}

procedure Check(Condition: Boolean; const Message: String);
begin
  if not Condition then
  begin
    Writeln(Message);
    Halt(1);
  end;
end;

procedure SeedManifest();
begin
  ManifestLoaded := True;
  CacheSessionActive := True;
  CacheLeaseName := '.assistant-1.lease';
  FailMutex := False;
  FailHardLink := False;
  MutexHeld := False;
  SetLength(LockedFiles, 0);
  SetLength(GoodLegacyFiles, 0);
  SetLength(CompId, 2);
  SetLength(CompOutputFolder, 2);
  SetLength(CompSelected, 2);
  SetLength(CompAssetStart, 2);
  SetLength(CompAssetCount, 2);
  CompId[0] := 'app';
  CompOutputFolder[0] := '';
  CompSelected[0] := True;
  CompAssetStart[0] := 0;
  CompAssetCount[0] := 1;
  CompId[1] := 'library';
  CompOutputFolder[1] := '';
  CompSelected[1] := False;
  CompAssetStart[1] := 1;
  CompAssetCount[1] := 1;

  SetLength(AssetKind, 2);
  SetLength(AssetName, 2);
  SetLength(AssetSha, 2);
  SetLength(AssetPartStart, 2);
  SetLength(AssetPartCount, 2);
  SetLength(AssetComp, 2);
  AssetKind[0] := 'file';
  AssetName[0] := 'otzaria_0.9.99_setup.exe';
  AssetSha[0] := 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  AssetPartStart[0] := 0;
  AssetPartCount[0] := 0;
  AssetComp[0] := 0;

  AssetKind[1] := 'split';
  AssetName[1] := 'otzaria-library.7z';
  AssetSha[1] := 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
  AssetPartStart[1] := 0;
  AssetPartCount[1] := 2;
  AssetComp[1] := 1;

  SetLength(PartName, 2);
  SetLength(PartSha, 2);
  PartName[0] := 'otzaria-library.7z.001';
  PartSha[0] := '1111111111111111111111111111111111111111111111111111111111111111';
  PartName[1] := 'otzaria-library.7z.002';
  PartSha[1] := '2222222222222222222222222222222222222222222222222222222222222222';
end;

begin
  Scenario := ParamStr(1);
  Root := ExcludeTrailingPathDelimiter(ParamStr(2)) + '\' + Scenario;
  OutBase := Root + '\out';
  OutSubDir := OutBase;
  ZmanenuOutDir := Root + '\zmanenu_drop';
  ForceDirectories(CacheDir());
  ForceDirectories(LegacyCacheDir());
  ForceDirectories(OutSubDir);
  ForceDirectories(ZmanenuOutDir);
  SeedManifest();

  if Scenario = 'legacy-untouched' then
  begin
    ZmanenuLoaded := True;
    PutFile(LegacyCachePath('otzaria_0.9.98_setup.exe'), 'legacy-old');
    PutFile(LegacyCachePath('user-chosen-file.txt'), 'user-output-in-legacy');
    PutFile(LegacyCachePath('otzaria_0.9.99_setup.exe'), 'legacy-setup');
    PutFile(CachePath('otzaria_0.9.98_setup.exe'), 'managed-old');
    PutFile(ExtractFileDir(NativePath(CacheDir())) + '\otzaria_0.9.98_setup.exe',
      'user-output-in-managed-parent');
    PutFile(CachePath('otzaria_0.9.99_setup.exe'), 'managed-setup');
    PruneManagedCache();
    CleanupManagedCache('');
    Check(not MutexHeld, 'mutex remained locked');
    Check(not FileExists(CachePath('otzaria_0.9.98_setup.exe')), 'stale managed file remained');
    Check(ReadText(ExtractFileDir(NativePath(CacheDir())) + '\otzaria_0.9.98_setup.exe') =
      'user-output-in-managed-parent', 'user output in managed parent was deleted');
    Check(not FileExists(CachePath('otzaria_0.9.99_setup.exe')), 'prepared managed file remained');
    Check(FileExists(LegacyCachePath('otzaria_0.9.98_setup.exe')), 'legacy old file deleted');
    Check(FileExists(LegacyCachePath('user-chosen-file.txt')), 'legacy user file deleted');
    Check(FileExists(LegacyCachePath('otzaria_0.9.99_setup.exe')), 'legacy current file deleted');
  end
  else if Scenario = 'adopt-legacy-file' then
  begin
    PutFile(LegacyCachePath('otzaria_0.9.99_setup.exe'), 'setup');
    SetLength(GoodLegacyFiles, 1);
    GoodLegacyFiles[0] := 'otzaria_0.9.99_setup.exe';
    AdoptLegacyCacheFile('otzaria_0.9.99_setup.exe', 5, AssetSha[0]);
    Check(CachedFileIsGood('otzaria_0.9.99_setup.exe', 5, AssetSha[0]), 'adopted file not good in managed cache');
    Check(FileExists(LegacyCachePath('otzaria_0.9.99_setup.exe')), 'legacy source removed on adopt');
    Check(Pos('legacy cache file otzaria_0.9.99_setup.exe', LogMessages) > 0, 'adopt log missing');

    { Also test CopyFile + PromoteToCache fallback when hardlink fails }
    DeleteFile(CachePath('otzaria_0.9.99_setup.exe'));
    DeleteFile(MarkerPath('otzaria_0.9.99_setup.exe'));
    FailHardLink := True;
    AdoptLegacyCacheFile('otzaria_0.9.99_setup.exe', 5, AssetSha[0]);
    Check(CachedFileIsGood('otzaria_0.9.99_setup.exe', 5, AssetSha[0]), 'fallback copy adopt failed');
    Check(ReadText(CachePath('otzaria_0.9.99_setup.exe')) = 'setup', 'fallback adopted content corrupted');
    Check(FileExists(LegacyCachePath('otzaria_0.9.99_setup.exe')), 'legacy source removed on copy fallback');

    DeleteFile(CachePath('otzaria_0.9.99_setup.exe'));
    DeleteFile(MarkerPath('otzaria_0.9.99_setup.exe'));
    PutFile(LegacyCachePath('otzaria_0.9.99_setup.exe'), 'wrong');
    AdoptLegacyCacheFile('otzaria_0.9.99_setup.exe', 5, AssetSha[0]);
    Check(not FileExists(CachePath('otzaria_0.9.99_setup.exe')), 'wrong copy was adopted');
    FailHardLink := False;
    AdoptLegacyCacheFile('otzaria_0.9.99_setup.exe', 5, AssetSha[0]);
    Check(not FileExists(CachePath('otzaria_0.9.99_setup.exe')), 'wrong hardlink was adopted');
    PutFile(LegacyCachePath('otzaria_0.9.99_setup.exe'), 'setup');
    AdoptLegacyCacheFile('otzaria_0.9.99_setup.exe', 5, AssetSha[0]);

    { Cleanup removes only managed-cache copy, legacy untouched }
    CleanupManagedCache('');
    Check(not FileExists(CachePath('otzaria_0.9.99_setup.exe')), 'managed copy remained after cleanup');
    Check(FileExists(LegacyCachePath('otzaria_0.9.99_setup.exe')), 'legacy source deleted on cleanup');
  end
  else if Scenario = 'resume-legacy-partials' then
  begin
    { Locked legacy partial must not be copied }
    PutFile(LegacyCachePath('otzaria-library.7z.001.111111111111.partial'), 'part1-bytes');
    PutFile(LegacyCachePath('otzaria-library.7z.001.111111111111.probe.partial'), 'probe');
    PutFile(LegacyCachePath('otzaria-library.7z.001.partial.lock'), '');
    SetLength(LockedFiles, 1);
    LockedFiles[0] := LegacyCachePath('otzaria-library.7z.001.partial.lock');
    CurlAdoptLegacyPartials('otzaria-library.7z.001', PartSha[0]);
    Check(not FileExists(CachePath('otzaria-library.7z.001.111111111111.partial')), 'copied locked legacy partial');

    { Unlocked legacy partial is copied to managed-cache for resume, legacy untouched }
    SetLength(LockedFiles, 0);
    CurlAdoptLegacyPartials('otzaria-library.7z.001', PartSha[0]);
    Check(FileExists(CachePath('otzaria-library.7z.001.111111111111.partial')), 'legacy partial not adopted');
    Check(ReadText(CachePath('otzaria-library.7z.001.111111111111.partial')) = 'part1-bytes', 'partial content corrupted');
    Check(not FileExists(CachePath('otzaria-library.7z.001.111111111111.probe.partial')), 'probe partial copied');
    Check(FileExists(LegacyCachePath('otzaria-library.7z.001.111111111111.partial')), 'legacy partial deleted');

    { Existing managed partial must not be overwritten by legacy partial }
    PutFile(CachePath('otzaria-library.7z.001.111111111111.partial'), 'newer-managed');
    CurlAdoptLegacyPartials('otzaria-library.7z.001', PartSha[0]);
    Check(ReadText(CachePath('otzaria-library.7z.001.111111111111.partial')) = 'newer-managed', 'existing managed partial overwritten');
  end
  else if Scenario = 'prune-managed' then
  begin
    ZmanenuLoaded := False;
    PutFile(CachePath('.assistant-1.lease'), '');
    PutFile(CachePath('otzaria_0.9.99_setup.exe'), 'setup');
    PutFile(MarkerPath('otzaria_0.9.99_setup.exe'), 'sha');
    PutFile(CachePath('otzaria-library.7z.001.111111111111.partial'), 'part1');
    PutFile(CachePath('otzaria-library.7z.001.111111111111.seg1of4.partial'), 'seg');
    PutFile(CachePath('otzaria-library.7z.001.partial.lock'), '');
    PutFile(CachePath('zmanenu-offline.tar.zst.part-000'), 'zm0');
    PutFile(CachePath('otzaria_0.9.98_setup.exe'), 'old');
    PutFile(MarkerPath('otzaria_0.9.98_setup.exe'), 'oldsha');
    PutFile(CachePath('otzaria-library.7z.001.999999999999.partial'), 'oldpart');
    PutFile(CachePath('otzaria_0.9.99_setup.exe.download'), 'temp');
    PutFile(CachePath('otzaria_0.9.99_setup.exe.aaaaaaaaaaaa.probe.partial'), 'probe');
    PruneManagedCache();
    Check(FileExists(CachePath('.assistant-1.lease')), 'own lease removed');
    Check(FileExists(CachePath('otzaria_0.9.99_setup.exe')), 'current setup lost');
    Check(FileExists(MarkerPath('otzaria_0.9.99_setup.exe')), 'current marker lost');
    Check(FileExists(CachePath('otzaria-library.7z.001.111111111111.partial')), 'current partial lost');
    Check(FileExists(CachePath('otzaria-library.7z.001.111111111111.seg1of4.partial')), 'current seg lost');
    Check(FileExists(CachePath('otzaria-library.7z.001.partial.lock')), 'current lock lost');
    Check(FileExists(CachePath('zmanenu-offline.tar.zst.part-000')), 'zmanenu removed before load');
    Check(not FileExists(CachePath('otzaria_0.9.98_setup.exe')), 'old setup retained');
    Check(not FileExists(MarkerPath('otzaria_0.9.98_setup.exe')), 'old marker retained');
    Check(not FileExists(CachePath('otzaria-library.7z.001.999999999999.partial')), 'old sha partial retained');
    Check(not FileExists(CachePath('otzaria_0.9.99_setup.exe.download')), 'stale download retained');
    Check(not FileExists(CachePath('otzaria_0.9.99_setup.exe.aaaaaaaaaaaa.probe.partial')), 'probe retained');

    ZmanenuLoaded := True;
    SetLength(ZmanenuName, 1);
    SetLength(ZmanenuSha, 1);
    ZmanenuName[0] := 'zmanenu-offline.tar.zst';
    ZmanenuSha[0] := 'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc';
    PutFile(CachePath('zmanenu-offline.tar.zst'), 'zm-whole');
    PruneManagedCache();
    Check(not FileExists(CachePath('zmanenu-offline.tar.zst.part-000')), 'stale zmanenu part retained');
    Check(FileExists(CachePath('zmanenu-offline.tar.zst')), 'current zmanenu whole lost');
  end
  else if Scenario = 'cleanup-managed' then
  begin
    ZmanenuLoaded := True;
    ZmanenuIsSelected := True;
    SetLength(ZmanenuName, 1);
    SetLength(ZmanenuSha, 1);
    ZmanenuName[0] := 'zmanenu-offline.tar.zst';
    ZmanenuSha[0] := 'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc';
    PutFile(CachePath('otzaria_0.9.99_setup.exe'), 'setup');
    PutFile(MarkerPath('otzaria_0.9.99_setup.exe'), 'sha');
    PutFile(CachePath('otzaria_0.9.99_setup.exe.aaaaaaaaaaaa.partial'), 'part');
    PutFile(CachePath('otzaria_0.9.99_setup.exe.partial.lock'), '');
    PutFile(CachePath('zmanenu-offline.tar.zst'), 'zm');
    PutFile(MarkerPath('zmanenu-offline.tar.zst'), 'zmsha');
    PutFile(CachePath('otzaria-library.7z.001'), 'unselected-part1');
    PutFile(CachePath('otzaria-library.7z.002.222222222222.partial'), 'unselected-partial2');
    CleanupManagedCache(ZmanenuOutDir);
    Check(not FileExists(CachePath('otzaria_0.9.99_setup.exe')), 'prepared setup stayed in cache');
    Check(not FileExists(MarkerPath('otzaria_0.9.99_setup.exe')), 'prepared marker stayed in cache');
    Check(not FileExists(CachePath('otzaria_0.9.99_setup.exe.aaaaaaaaaaaa.partial')), 'prepared partial stayed');
    Check(FileExists(CachePath('otzaria_0.9.99_setup.exe.partial.lock')), 'lock file deleted');
    Check(not FileExists(CachePath('zmanenu-offline.tar.zst')), 'prepared zmanenu stayed in cache');
    Check(not FileExists(MarkerPath('zmanenu-offline.tar.zst')), 'prepared zmanenu marker stayed');
    Check(FileExists(CachePath('otzaria-library.7z.001')), 'incomplete unselected component lost');
    Check(FileExists(CachePath('otzaria-library.7z.002.222222222222.partial')), 'incomplete unselected partial lost');
  end
  else if Scenario = 'parallel-mutex-and-lease' then
  begin
    ZmanenuLoaded := True;
    PutFile(CachePath('.assistant-1.lease'), '');
    PutFile(CachePath('.assistant-2.lease'), '');
    PutFile(CachePath('otzaria_0.9.98_setup.exe'), 'old');
    PutFile(CachePath('otzaria_0.9.99_setup.exe'), 'setup');
    PutFile(CachePath('otzaria_0.9.99_setup.exe.aaaaaaaaaaaa.partial.more'), 'more');

    { Peer lease active -> no deletion }
    SetLength(LockedFiles, 1);
    LockedFiles[0] := CachePath('.assistant-2.lease');
    PruneManagedCache();
    CleanupManagedCache('');
    Check(not MutexHeld, 'mutex left locked');
    Check(FileExists(CachePath('otzaria_0.9.98_setup.exe')), 'pruned while peer lease active');
    Check(FileExists(CachePath('otzaria_0.9.99_setup.exe')), 'cleaned while peer lease active');
    Check(FileExists(CachePath('otzaria_0.9.99_setup.exe.aaaaaaaaaaaa.partial.more')), 'removed curl temp of peer');

    { Mutex timeout / session inactive -> fail-safe, no deletion }
    SetLength(LockedFiles, 0);
    FailMutex := True;
    PruneManagedCache();
    CleanupManagedCache('');
    Check(FileExists(CachePath('otzaria_0.9.98_setup.exe')), 'pruned without mutex');
    Check(FileExists(CachePath('otzaria_0.9.99_setup.exe')), 'cleaned without mutex');
    FailMutex := False;

    { Dead orphan lease is cleaned and does not block }
    PruneManagedCache();
    CleanupManagedCache('');
    Check(not FileExists(CachePath('.assistant-2.lease')), 'dead orphan lease remained');
    Check(not FileExists(CachePath('otzaria_0.9.98_setup.exe')), 'stale file remained after peer finished');
    Check(not FileExists(CachePath('otzaria_0.9.99_setup.exe')), 'prepared file remained after peer finished');
  end
  else if Scenario = 'subdir-in-cache' then
  begin
    ZmanenuLoaded := True;
    ZmanenuIsSelected := True;
    SetLength(ZmanenuName, 1);
    SetLength(ZmanenuSha, 1);
    ZmanenuName[0] := 'zmanenu-offline.tar.zst';
    ZmanenuSha[0] := '';
    OutBase := CacheDir();
    OutSubDir := CacheDir();
    CompOutputFolder[0] := 'nested';
    PutFile(CachePath('otzaria_0.9.99_setup.exe'), 'setup');
    PutFile(CachePath('nested\otzaria_0.9.99_setup.exe'), 'nested-setup');
    PutFile(CachePath('zmanenu-offline.tar.zst'), 'zm-empty-sha');
    PutFile(CachePath('zmanenu-offline.tar.zst.deadbeef1234.partial'), 'zm-stale-partial');
    PruneManagedCache();
    Check(FileExists(CachePath('zmanenu-offline.tar.zst')), 'zmanenu empty-sha lost on prune');
    CleanupManagedCache(ZmanenuOutDir);
    Check(FileExists(CachePath('otzaria_0.9.99_setup.exe')), 'cache-as-output deleted asset');
    Check(FileExists(CachePath('nested\otzaria_0.9.99_setup.exe')), 'nested cache-as-output deleted asset');
    Check(not FileExists(CachePath('zmanenu-offline.tar.zst')), 'external zmanenu stayed in cache');
    Check(not FileExists(CachePath('zmanenu-offline.tar.zst.deadbeef1234.partial')), 'orphan zmanenu partial stayed');
  end
  else if Scenario = 'hardlink-preserved' then
  begin
    PutFile(CachePath('otzaria_0.9.99_setup.exe'), 'linked-installer-bytes');
    {$IFDEF UNIX}
    Check(fpLink(PChar(NativePath(CachePath('otzaria_0.9.99_setup.exe'))),
      PChar(NativePath(OutSubDir + '\otzaria_0.9.99_setup.exe'))) = 0,
      'failed to create hardlink in test');
    {$ELSE}
    PutFile(OutSubDir + '\otzaria_0.9.99_setup.exe', 'linked-installer-bytes');
    {$ENDIF}
    CleanupManagedCache('');
    Check(not FileExists(CachePath('otzaria_0.9.99_setup.exe')), 'cache file not removed');
    Check(FileExists(OutSubDir + '\otzaria_0.9.99_setup.exe'), 'output file disappeared after cache removal');
    Check(ReadText(OutSubDir + '\otzaria_0.9.99_setup.exe') = 'linked-installer-bytes',
      'output file content corrupted');
  end
  else
  begin
    Writeln('unknown scenario: ', Scenario);
    Halt(2);
  end;
  Writeln('PASS ', Scenario);
end.
