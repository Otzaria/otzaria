function VerifyDeferredIndexManifest(const SourceDir: String;
  var ManifestPath: String): Boolean;
var
  WorkDir, Pins, Params, CapturedOutput, Name: String;
  Names: TArrayOfString;
  Before, After: AnsiString;
  I, ResultCode: Integer;
begin
  Result := False;
  ManifestPath := '';
  if not ReleaseVerifierPins('{#PinnedFingerprints}', Pins) then
    exit;
  WorkDir := ExpandConstant('{tmp}\deferred-library-index');
  if not ForceDirectories(WorkDir) then
    exit;
  Names := ReleaseVerifierBundleNames();
  SetArrayLength(Names, GetArrayLength(Names) + 1);
  Names[GetArrayLength(Names) - 1] := '{#IndexArchiveName}.manifest.json';
  for I := 0 to GetArrayLength(Names) - 1 do
  begin
    Name := Names[I];
    if not CopyFile(AddBackslash(SourceDir) + Name,
      AddBackslash(WorkDir) + Name, False) then
    begin
      Log('Deferred index verification file is missing: ' + Name);
      exit;
    end;
  end;
  ManifestPath := AddBackslash(WorkDir) + '{#IndexArchiveName}.manifest.json';
  if not LoadStringFromFile(ManifestPath, Before) then
    exit;
  ExtractTemporaryFile('otzaria_verify.exe');
  Params := ReleaseVerifierBundleArgs(WorkDir,
    AddBackslash(WorkDir) + 'otzaria-release-manifest.json', '{#ReleaseTag}', Pins) +
    ' --file "' + ManifestPath + '"';
  if (not RunAndCaptureErrors(ExpandConstant('{tmp}\otzaria_verify.exe'), Params,
    ResultCode, CapturedOutput)) or (ResultCode <> 0) then
  begin
    Log('Deferred index signature verification failed: ' + CapturedOutput);
    exit;
  end;
  if not LoadStringFromFile(ManifestPath, After) or (Before <> After) then
  begin
    Log('Deferred index manifest changed during verification');
    exit;
  end;
  Result := True;
end;

function PrepareLibraryIndexParts(const SourceDir: String;
  var ArchivePath: String): Boolean;
var
  ManifestPath: String;
begin
  Result := False;
  if FileExists(AddBackslash(SourceDir) + '{#IndexArchiveName}.manifest.json') then
  begin
    if not VerifyDeferredIndexManifest(SourceDir, ManifestPath) then
    begin
      InstTellSuppressible(CustomMessage('LibraryPartsTitle'),
        Msg1('LibraryManifestInvalid', CustomMessage('IndexWhat')));
      exit;
    end;
    Result := PrepareSplitArchive(ManifestPath, '{#IndexArchiveName}',
      CustomMessage('IndexWhat'), SourceDir, ArchivePath);
  end
  else
  begin
#ifdef EmbeddedLibraryIndexParts
    Result := PrepareSplitArchive('library_index.manifest.json',
      '{#IndexArchiveName}', CustomMessage('IndexWhat'), SourceDir, ArchivePath);
#else
    InstTellSuppressible(CustomMessage('LibraryPartsTitle'),
      Msg1('LibraryManifestInvalid', CustomMessage('IndexWhat')));
#endif
  end;
end;
