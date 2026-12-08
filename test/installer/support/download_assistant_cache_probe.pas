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
  CompId, CompOutputFolder, ZmanenuName, ZmanenuSha: TArrayOfString;
  CompSelected: array of Boolean;
  CompAssetStart, CompAssetCount: array of Integer;
  AssetKind, AssetName, AssetSha: TArrayOfString;
  AssetPartStart, AssetPartCount, AssetComp: array of Integer;
  PartName, PartSha, LockedFiles: TArrayOfString;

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

function RemoveBackslashUnlessRoot(const Path: String): String;
begin
  Result := ExcludeTrailingPathDelimiter(NativePath(Path));
end;

function AddBackslash(const Path: String): String;
begin
  Result := IncludeTrailingPathDelimiter(NativePath(Path));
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

function CacheDir(): String;
begin
  Result := Root + '\cache';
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

{EXTRACTED_ROUTINES}

procedure Check(Condition: Boolean; const Message: String);
begin
  if not Condition then
  begin
    Writeln(Message);
    Halt(1);
  end;
end;

procedure PutFile(const Path, Content: String);
var
  F: TFileStream;
  Native: String;
begin
  Native := NativePath(Path);
  ForceDirectories(ExtractFileDir(Native));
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

procedure SeedManifest();
begin
  ManifestLoaded := True;
  CacheLeaseName := '.assistant-1.lease';
  SetLength(LockedFiles, 0);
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
  ForceDirectories(NativePath(CacheDir()));
  ForceDirectories(NativePath(OutSubDir));
  ForceDirectories(NativePath(ZmanenuOutDir));
  SeedManifest();

  if Scenario = 'prune-stale' then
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
    PruneStaleCache();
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
    Check(Pos('pruned stale cache otzaria_0.9.98_setup.exe', LogMessages) > 0, 'prune log missing');

    ZmanenuLoaded := True;
    SetLength(ZmanenuName, 1);
    SetLength(ZmanenuSha, 1);
    ZmanenuName[0] := 'zmanenu-offline.tar.zst';
    ZmanenuSha[0] := 'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc';
    PutFile(CachePath('zmanenu-offline.tar.zst'), 'zm-whole');
    PruneStaleCache();
    Check(not FileExists(CachePath('zmanenu-offline.tar.zst.part-000')), 'stale zmanenu part retained');
    Check(FileExists(CachePath('zmanenu-offline.tar.zst')), 'current zmanenu whole lost');
  end
  else if Scenario = 'cleanup-prepared' then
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
    CleanupPreparedCache(ZmanenuOutDir);
    Check(not FileExists(CachePath('otzaria_0.9.99_setup.exe')), 'prepared setup stayed in cache');
    Check(not FileExists(MarkerPath('otzaria_0.9.99_setup.exe')), 'prepared marker stayed in cache');
    Check(not FileExists(CachePath('otzaria_0.9.99_setup.exe.aaaaaaaaaaaa.partial')), 'prepared partial stayed');
    Check(FileExists(CachePath('otzaria_0.9.99_setup.exe.partial.lock')), 'lock file deleted');
    Check(not FileExists(CachePath('zmanenu-offline.tar.zst')), 'prepared zmanenu stayed in cache');
    Check(not FileExists(MarkerPath('zmanenu-offline.tar.zst')), 'prepared zmanenu marker stayed');
    Check(FileExists(CachePath('otzaria-library.7z.001')), 'incomplete unselected component lost');
    Check(FileExists(CachePath('otzaria-library.7z.002.222222222222.partial')), 'incomplete unselected partial lost');
    Check(Pos('removed cached otzaria_0.9.99_setup.exe', LogMessages) > 0, 'remove log missing');
  end
  else if Scenario = 'cleanup-split-parts' then
  begin
    CompSelected[0] := False;
    CompSelected[1] := True;
    ZmanenuIsSelected := False;
    PutFile(CachePath('otzaria-library.7z.001'), 'p1');
    PutFile(MarkerPath('otzaria-library.7z.001'), 's1');
    PutFile(CachePath('otzaria-library.7z.002'), 'p2');
    PutFile(MarkerPath('otzaria-library.7z.002'), 's2');
    PutFile(MarkerPath('otzaria-library.7z'), 'assembled-marker');
    CleanupPreparedCache('');
    Check(not FileExists(CachePath('otzaria-library.7z.001')), 'split part 1 stayed');
    Check(not FileExists(MarkerPath('otzaria-library.7z.001')), 'split marker 1 stayed');
    Check(not FileExists(CachePath('otzaria-library.7z.002')), 'split part 2 stayed');
    Check(not FileExists(MarkerPath('otzaria-library.7z.002')), 'split marker 2 stayed');
    Check(FileExists(MarkerPath('otzaria-library.7z')), 'assembled marker lost');
  end
  else if Scenario = 'parallel-assistant' then
  begin
    ZmanenuLoaded := True;
    PutFile(CachePath('.assistant-1.lease'), '');
    PutFile(CachePath('.assistant-2.lease'), '');
    PutFile(CachePath('otzaria_0.9.98_setup.exe'), 'old');
    PutFile(CachePath('otzaria_0.9.99_setup.exe'), 'setup');
    PutFile(CachePath('otzaria_0.9.99_setup.exe.aaaaaaaaaaaa.probe.partial'), 'probe');
    PutFile(CachePath('otzaria_0.9.99_setup.exe.aaaaaaaaaaaa.partial.more'), 'more');
    PutFile(CachePath('otzaria_0.9.99_setup.exe.aaaaaaaaaaaa.partial.hdr'), 'hdr');
    PutFile(CachePath('otzaria_0.9.99_setup.exe.aaaaaaaaaaaa.partial.log'), 'log');

    SetLength(LockedFiles, 1);
    LockedFiles[0] := CachePath('.assistant-2.lease');
    PruneStaleCache();
    CleanupPreparedCache('');
    Check(FileExists(CachePath('otzaria_0.9.98_setup.exe')), 'pruned while peer lease active');
    Check(FileExists(CachePath('otzaria_0.9.99_setup.exe')), 'cleaned while peer lease active');
    Check(FileExists(CachePath('otzaria_0.9.99_setup.exe.aaaaaaaaaaaa.partial.more')), 'removed curl temp of active peer');
    Check(FileExists(CachePath('otzaria_0.9.99_setup.exe.aaaaaaaaaaaa.partial.hdr')), 'removed curl hdr of active peer');

    { Legacy peer without lease, holding .partial.lock }
    PutFile(CachePath('otzaria_0.9.99_setup.exe.partial.lock'), '');
    LockedFiles[0] := CachePath('otzaria_0.9.99_setup.exe.partial.lock');
    PruneStaleCache();
    CleanupPreparedCache('');
    Check(not FileExists(CachePath('.assistant-2.lease')), 'dead orphan lease was not cleaned');
    Check(FileExists(CachePath('otzaria_0.9.98_setup.exe')), 'pruned while partial.lock active');
    Check(FileExists(CachePath('otzaria_0.9.99_setup.exe')), 'cleaned while partial.lock active');

    { After peer finishes and unlocks, cleanup works normally }
    SetLength(LockedFiles, 0);
    PruneStaleCache();
    CleanupPreparedCache('');
    Check(not FileExists(CachePath('otzaria_0.9.98_setup.exe')), 'stale file retained after peer finished');
    Check(not FileExists(CachePath('otzaria_0.9.99_setup.exe')), 'prepared file retained after peer finished');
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
    PruneStaleCache();
    Check(FileExists(CachePath('zmanenu-offline.tar.zst')), 'zmanenu empty-sha lost on prune');
    CleanupPreparedCache(ZmanenuOutDir);
    Check(FileExists(CachePath('otzaria_0.9.99_setup.exe')), 'cache-as-output deleted asset');
    Check(FileExists(CachePath('nested\otzaria_0.9.99_setup.exe')), 'nested cache-as-output deleted asset');
    Check(not FileExists(CachePath('zmanenu-offline.tar.zst')), 'external zmanenu stayed in cache when OutBase=CacheDir');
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
    CleanupPreparedCache('');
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
