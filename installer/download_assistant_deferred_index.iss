function IsDeferredIndexAsset(AssetIndex: Integer): Boolean;
begin
  Result := (TargetPlatform = 'windows') and (DeferredIndexInstallers <> '') and
    (CompType[AssetComp[AssetIndex]] = 'library-index');
end;

#if PinnedFingerprints != ""
function VerifyDeferredBundle(const Dir, ManifestName: String): Boolean;
var
  Code: Integer;
begin
  Code := RunVerifier(ReleaseVerifierBundleArgs(Dir,
    AddBackslash(Dir) + ReleaseManifestAsset, VerifiedTag, VerifierPins) +
    ' --file "' + AddBackslash(Dir) + ManifestName + '"');
  Result := Code = 0;
  if not Result then
  begin
    VerifyFail(VerifierMessageKey(Code));
    LoadErrorTech := 'deferred index verification bundle failed, exit code ' + IntToStr(Code);
  end;
end;

function PrepareDeferredIndexAsset(AssetIndex: Integer): Boolean;
var
  C, Installer, I, Code: Integer;
  ManifestName, SourcePath, Dest, Dir: String;
  Names: TArrayOfString;
begin
  Result := False;
  C := AssetComp[AssetIndex];
  Installer := InstallerFor(C);
  ManifestName := AssetManifest[AssetIndex];
  if (Installer < 0) or not IsSignedAsset(AssetIndex) or
    (AssetKind[AssetIndex] <> 'split') or
    (ManifestName <> AssetName[AssetIndex] + '.manifest.json') or
    not IsSafeName(ManifestName) then
  begin
    VerifyFail('VerifyMalformed');
    LoadErrorTech := 'deferred index lacks its original signed split manifest';
    exit;
  end;
  if not CompSelected[Installer] or
    (Pos(',' + CompId[Installer] + ',', ',' + DeferredIndexInstallers) = 0) or
    (CompAssetCount[Installer] <> 1) or
    (CompareText(AssetOutputDir(AssetIndex), AssetOutputDir(CompAssetStart[Installer])) <> 0) then
  begin
    VerifyFail('VerifyMalformed');
    LoadErrorTech := 'deferred index has no selected capable installer in its output folder';
    exit;
  end;
  SourcePath := ExpandConstant('{tmp}\') + ManifestName;
  DeleteFile(SourcePath);
  try
    FetchToTemp(AssetUrl(SignedRepository, VerifiedTag, ManifestName), ManifestName);
  except
    VerifyFail('VerifyUnreadable');
    LoadErrorTech := 'cannot fetch the original deferred index manifest: ' + GetExceptionMessage;
    exit;
  end;
  Code := RunVerifier(VerifierBaseArgs() + ' --file "' + SourcePath + '"');
  if Code <> 0 then
  begin
    VerifyFail(VerifierMessageKey(Code));
    LoadErrorTech := 'deferred index manifest verification failed, exit code ' + IntToStr(Code);
    exit;
  end;
  Dir := AssetOutputDir(AssetIndex);
  Names := ReleaseVerifierBundleNames();
  SetArrayLength(Names, GetArrayLength(Names) + 1);
  Names[GetArrayLength(Names) - 1] := ManifestName;
  for I := 0 to GetArrayLength(Names) - 1 do
  begin
    if Names[I] = ReleaseManifestAsset then
      SourcePath := VerifiedManifestCopy
    else
      SourcePath := ExpandConstant('{tmp}\') + Names[I];
    Dest := AddBackslash(Dir) + Names[I];
    if CompareText(SourcePath, Dest) <> 0 then
    begin
      DeleteFile(Dest);
      if not CopyFile(SourcePath, Dest, True) then
      begin
        VerifyFail('VerifyUnreadable');
        LoadErrorTech := 'cannot copy the deferred index verification bundle: ' + Names[I];
        exit;
      end;
    end;
  end;
  Result := VerifyDeferredBundle(Dir, ManifestName);
end;
#endif

function PrepareDeferredIndexOutput(): Boolean;
var
  C, A: Integer;
begin
  Result := False;
  for C := 0 to GetArrayLength(CompId) - 1 do
    if CompSelected[C] then
      for A := CompAssetStart[C] to CompAssetStart[C] + CompAssetCount[C] - 1 do
        if IsDeferredIndexAsset(A) then
        begin
#if PinnedFingerprints != ""
          if not PrepareDeferredIndexAsset(A) then
            exit;
#else
          LoadErrorMsg := CustomMessage('VerifyUnsigned');
          LoadErrorTech := 'deferred library indexes require pinned release signature verification';
          exit;
#endif
        end;
  Result := True;
end;
