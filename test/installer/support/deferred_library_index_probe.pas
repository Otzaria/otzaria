program DeferredLibraryIndexProbe;
{$mode objfpc}{$H+}
uses Classes, SysUtils;

type TArrayOfString = array of String;
const
  stExcludeEmpty = 1;
  ReleaseManifestAsset = 'otzaria-release-manifest.json';
  SignedRepository = 'Otzaria/otzaria';
  TestTag = '0.9.98.3+test';
  TestPins = '0123456789ABCDEF0123456789ABCDEF01234567';
  IndexName = 'otzaria-0.9.98-library-index.tar.zst';
var
  Root, TempDir, SourceDir, OutDir, NetworkDir, Scenario: String;
  DeferredIndexInstallers, TargetPlatform, VerifiedTag, VerifierPins: String;
  VerifiedManifestCopy, LoadErrorMsg, LoadErrorTech, LastArgs, LastManifest: String;
  CompId, CompType, AssetKind, AssetRepo, AssetTag, AssetName, AssetManifest: TArrayOfString;
  CompSelected: array of Boolean;
  CompAssetStart, CompAssetCount, AssetComp: array of Integer;
  VerifyCalls, AssemblyCalls, FetchCalls, MockCode: Integer;

procedure Check(Value: Boolean; const Detail: String);
begin
  if not Value then raise Exception.Create(Scenario + ': ' + Detail);
end;

function NativePath(const Value: String): String;
begin
  Result := StringReplace(Value, '\', PathDelim, [rfReplaceAll]);
end;

function AddBackslash(const Value: String): String;
begin
  Result := IncludeTrailingPathDelimiter(NativePath(Value));
end;

function FileExists(const Value: String): Boolean;
begin
  Result := SysUtils.FileExists(NativePath(Value));
end;

function DeleteFile(const Value: String): Boolean;
begin
  Result := SysUtils.DeleteFile(NativePath(Value));
end;

function ForceDirectories(const Value: String): Boolean;
begin
  Result := SysUtils.ForceDirectories(NativePath(Value));
end;

procedure Put(const Path, Value: String);
var F: TFileStream;
begin
  ForceDirectories(ExtractFileDir(NativePath(Path)));
  F := TFileStream.Create(NativePath(Path), fmCreate);
  try
    if Length(Value) > 0 then F.WriteBuffer(Value[1], Length(Value));
  finally F.Free; end;
end;

function LoadStringFromFile(const Path: String; var Raw: AnsiString): Boolean;
var F: TFileStream;
begin
  Result := FileExists(Path);
  if not Result then exit;
  F := TFileStream.Create(NativePath(Path), fmOpenRead);
  try
    SetLength(Raw, F.Size);
    if Length(Raw) > 0 then F.ReadBuffer(Raw[1], Length(Raw));
  finally F.Free; end;
end;

function Contents(const Path: String): String;
var Raw: AnsiString;
begin
  Check(LoadStringFromFile(Path, Raw), 'missing file ' + Path);
  Result := Raw;
end;

function CopyFile(const Source, Dest: String; FailIfExists: Boolean): Boolean;
var Raw: AnsiString;
begin
  Result := False;
  if FailIfExists and FileExists(Dest) then exit;
  if not LoadStringFromFile(Source, Raw) then exit;
  Put(Dest, Raw);
  Result := True;
end;

function ExpandConstant(const Value: String): String;
begin
  Result := NativePath(StringReplace(Value, '{tmp}', TempDir, [rfReplaceAll]));
end;

procedure StringChangeEx(var Value: String; const OldValue, NewValue: String; All: Boolean);
begin
  Value := StringReplace(Value, OldValue, NewValue, [rfReplaceAll]);
end;

function StringSplitEx(const Value: String; Separators: array of Char;
  Quote: Char; Options: Integer): TArrayOfString;
var L: TStringList; I, N: Integer;
begin
  Result := nil;
  L := TStringList.Create;
  try
    L.StrictDelimiter := True;
    L.Delimiter := Separators[0];
    L.QuoteChar := Quote;
    L.DelimitedText := Value;
    for I := 0 to L.Count - 1 do
      if L[I] <> '' then
      begin
        N := Length(Result);
        SetLength(Result, N + 1);
        Result[N] := L[I];
      end;
  finally L.Free; end;
end;

function GetExceptionMessage(): String;
begin
  Result := Exception(ExceptObject).Message;
end;

procedure Log(const Value: String);
begin end;

function CustomMessage(const Key: String): String;
begin Result := Key; end;

function Msg1(const Key, Value: String): String;
begin Result := Key + ': ' + Value; end;

procedure InstTellSuppressible(const Title, Message: String);
begin end;

procedure ExtractTemporaryFile(const Name: String);
begin
  Check(Name = 'otzaria_verify.exe', 'unexpected executable extraction');
end;

{SHARED_ROUTINES}

function RunVerifier(const Args: String): Integer;
begin
  Inc(VerifyCalls);
  LastArgs := Args;
  Check(Pos(' --repository "Otzaria/otzaria"', Args) > 0, 'repository was not pinned');
  Check(Pos(' --tag "' + TestTag + '"', Args) > 0, 'release tag was not pinned');
  Check(Pos(' --fingerprint ' + TestPins, Args) > 0, 'compiled key was not pinned');
  Check(Pos(' --file "', Args) > 0, 'split manifest was not authenticated');
  Result := MockCode;
  if (Scenario = 'installer-changed-copy') and (MockCode = 0) then
    Put(AddBackslash(TempDir) + 'deferred-library-index/' + IndexName + '.manifest.json', 'changed');
  if (Scenario = 'assistant-bad-output') and (VerifyCalls = 2) then Result := 13;
end;

function RunAndCaptureErrors(const Exe, Params: String;
  var ResultCode: Integer; var CapturedOutput: String): Boolean;
begin
  Check(ExtractFileName(NativePath(Exe)) = 'otzaria_verify.exe', 'unbundled verifier');
  ResultCode := RunVerifier(Params);
  CapturedOutput := IntToStr(ResultCode);
  Result := True;
end;

function PrepareSplitArchive(const Manifest, Archive, What, Dir: String;
  var ArchivePath: String): Boolean;
begin
  Inc(AssemblyCalls);
  LastManifest := Manifest;
  Check(Archive = IndexName, 'archive identity changed');
  if Manifest <> 'library_index.manifest.json' then
    Check(VerifyCalls = 1, 'parse/assembly started before signature verification');
  ArchivePath := 'assembled';
  Result := True;
end;

{INSTALLER_ROUTINES}

function InstallerFor(ComponentIndex: Integer): Integer;
begin
  Result := 0;
  if Scenario = 'assistant-missing-installer' then Result := -1;
end;

function IsSignedAsset(AssetIndex: Integer): Boolean;
begin
  Result := (VerifiedTag <> '') and (AssetRepo[AssetIndex] = SignedRepository) and
    (AssetTag[AssetIndex] = VerifiedTag);
end;

function AssetOutputDir(AssetIndex: Integer): String;
begin Result := OutDir; end;

function AssetUrl(const Repository, Tag, Name: String): String;
begin Result := Repository + '/' + Tag + '/' + Name; end;

procedure FetchToTemp(const Url, Name: String);
begin
  Inc(FetchCalls);
  Check(Url = SignedRepository + '/' + TestTag + '/' + IndexName + '.manifest.json',
    'download identity changed');
  if Scenario = 'assistant-network-failure' then raise Exception.Create('network failure');
  Check(CopyFile(AddBackslash(NetworkDir) + Name, AddBackslash(TempDir) + Name, False),
    'original manifest was not available');
end;

function VerifierBaseArgs(): String;
begin
  Result := ReleaseVerifierBundleArgs(TempDir, VerifiedManifestCopy, VerifiedTag, VerifierPins);
end;

procedure VerifyFail(const Key: String);
begin LoadErrorMsg := Key; end;

function VerifierMessageKey(Code: Integer): String;
begin Result := 'VerifyError' + IntToStr(Code); end;

{ASSISTANT_ROUTINES}

procedure SeedBundle(const Dir: String);
var Names: TArrayOfString; I: Integer;
begin
  Names := ReleaseVerifierBundleNames();
  for I := 0 to Length(Names) - 1 do Put(AddBackslash(Dir) + Names[I], 'fixture:' + Names[I]);
  Put(AddBackslash(Dir) + IndexName + '.manifest.json', '{ "original": true }' + #10);
end;

procedure SeedAssistant;
begin
  SetLength(CompId, 2); SetLength(CompType, 2); SetLength(CompSelected, 2);
  SetLength(CompAssetStart, 2); SetLength(CompAssetCount, 2);
  SetLength(AssetKind, 2); SetLength(AssetRepo, 2); SetLength(AssetTag, 2);
  SetLength(AssetName, 2); SetLength(AssetManifest, 2); SetLength(AssetComp, 2);
  CompId[0] := 'otzaria-windows-x64'; CompId[1] := 'library-index';
  CompType[0] := 'application'; CompType[1] := 'library-index';
  CompSelected[0] := True; CompSelected[1] := True;
  CompAssetStart[0] := 0; CompAssetStart[1] := 1;
  CompAssetCount[0] := 1; CompAssetCount[1] := 1;
  AssetComp[0] := 0; AssetComp[1] := 1;
  AssetKind[0] := 'single'; AssetKind[1] := 'split';
  AssetRepo[0] := SignedRepository; AssetRepo[1] := SignedRepository;
  AssetTag[0] := TestTag; AssetTag[1] := TestTag;
  AssetName[0] := 'installer.exe'; AssetName[1] := IndexName;
  AssetManifest[1] := IndexName + '.manifest.json';
  DeferredIndexInstallers := 'otzaria-windows-x64,';
  TargetPlatform := 'windows'; VerifiedTag := TestTag;
  Check(ReleaseVerifierPins(TestPins, VerifierPins), 'fixture pins');
  SeedBundle(TempDir); SeedBundle(NetworkDir);
  VerifiedManifestCopy := AddBackslash(TempDir) + 'verify/' + ReleaseManifestAsset;
  Put(VerifiedManifestCopy, 'private verified release manifest');
end;

var
  Path, Args, Raw: String;
  Names: TArrayOfString;
  I: Integer;
  Ok, Expected: Boolean;
begin
  Scenario := ParamStr(1);
  Root := AddBackslash(ParamStr(2)) + Scenario;
  TempDir := AddBackslash(Root) + 'tmp'; SourceDir := AddBackslash(Root) + 'source';
  OutDir := AddBackslash(Root) + 'output'; NetworkDir := AddBackslash(Root) + 'network';
  ForceDirectories(TempDir); ForceDirectories(SourceDir); ForceDirectories(OutDir);
  if Scenario = 'pins' then
  begin
    Check(ReleaseVerifierPins(LowerCase(TestPins) + ',' + TestPins, Args), 'valid pins rejected');
    Check(not ReleaseVerifierPins('', Args), 'empty pins accepted');
    Check(not ReleaseVerifierPins(TestPins + ';invalid', Args), 'invalid second pin accepted');
    Check(not ReleaseVerifierPins('" --repository evil', Args), 'argument injection accepted');
  end
  else if Scenario = 'capability' then
  begin
    Raw := Contents(ParamStr(3));
    Expected := ParamStr(4) = 'true';
    Check(ReadDeferredIndexCapability(Raw) = Expected, 'capability verdict');
    WriteLn(DeferredIndexInstallers);
  end
  else if Pos('installer-', Scenario) = 1 then
  begin
    SeedBundle(SourceDir);
    if Scenario = 'installer-missing-bundle' then DeleteFile(AddBackslash(SourceDir) + 'SHA256SUMS.asc');
    if (Scenario = 'installer-missing-manifest') or (Scenario = 'installer-embedded') then
      DeleteFile(AddBackslash(SourceDir) + IndexName + '.manifest.json');
    if Pos('installer-reject-', Scenario) = 1 then MockCode := StrToInt(Copy(Scenario, 18, 10));
    if Scenario = 'installer-bad-with-embedded' then MockCode := 11;
    Ok := PrepareLibraryIndexParts(SourceDir, Path);
    Expected := (Scenario = 'installer-success') or (Scenario = 'installer-embedded');
    Check(Ok = (Expected or (Scenario = 'installer-missing-manifest')), 'installer verdict');
    Check((AssemblyCalls = Ord(Expected)) and ((Path <> '') = Expected), 'unexpected assembly/fallback');
    if Scenario = 'installer-missing-manifest' then
      Check(VerifyCalls = 0, 'unexpected verification without a manifest');
    if Scenario = 'installer-success' then
    begin
      Check(Pos('deferred-library-index', LastManifest) > 0, 'unverified source path parsed');
      Check(Contents(LastManifest) = Contents(AddBackslash(SourceDir) + IndexName + '.manifest.json'),
        'original manifest bytes changed');
    end;
  end
  else if Pos('assistant-', Scenario) = 1 then
  begin
    SeedAssistant;
    if Scenario = 'assistant-legacy' then DeferredIndexInstallers := '';
    if Scenario = 'assistant-books-only' then CompSelected[1] := False;
    if Scenario = 'assistant-missing-manifest' then AssetManifest[1] := '';
    if Scenario = 'assistant-wrong-repository' then AssetRepo[1] := 'Other/repo';
    if Scenario = 'assistant-wrong-tag' then AssetTag[1] := 'wrong';
    if Scenario = 'assistant-old-installer' then DeferredIndexInstallers := 'otzaria-windows-arm64,';
    if Scenario = 'assistant-unselected-installer' then CompSelected[0] := False;
    if Scenario = 'assistant-bad-signature' then MockCode := 11;
    Ok := PrepareDeferredIndexOutput();
    Expected := (Scenario = 'assistant-success') or (Scenario = 'assistant-legacy') or
      (Scenario = 'assistant-books-only');
    Check(Ok = Expected, 'assistant verdict: ' + LoadErrorTech);
    if Scenario = 'assistant-success' then
    begin
      Check(VerifyCalls = 2, 'source and output both need verification');
      Check(Contents(AddBackslash(OutDir) + IndexName + '.manifest.json') =
        Contents(AddBackslash(NetworkDir) + IndexName + '.manifest.json'), 'manifest was rewritten');
      Check(Contents(AddBackslash(OutDir) + ReleaseManifestAsset) = Contents(VerifiedManifestCopy),
        'unverified release manifest copied');
      Names := ReleaseVerifierBundleNames();
      for I := 0 to Length(Names) - 1 do Check(FileExists(AddBackslash(OutDir) + Names[I]), 'missing bundle file');
    end
    else if (Scenario = 'assistant-legacy') or (Scenario = 'assistant-books-only') or
      (Scenario = 'assistant-unsigned') then
      Check((VerifyCalls = 0) and (FetchCalls = 0), 'unexpected network or verifier call');
  end
  else raise Exception.Create('unknown scenario');
end.
