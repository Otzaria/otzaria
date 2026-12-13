function ReleaseVerifierPins(const RawPins: String; var Args: String): Boolean;
var
  Raw, Token: String;
  Parts: TArrayOfString;
  I, J: Integer;
  C: Char;
begin
  Result := False;
  Args := '';
  Raw := RawPins;
  StringChangeEx(Raw, ',', ' ', True);
  StringChangeEx(Raw, ';', ' ', True);
  Parts := StringSplitEx(Raw, [' '], #0, stExcludeEmpty);
  if GetArrayLength(Parts) = 0 then
    exit;
  for I := 0 to GetArrayLength(Parts) - 1 do
  begin
    Token := Uppercase(Parts[I]);
    if Length(Token) <> 40 then
      exit;
    for J := 1 to Length(Token) do
    begin
      C := Token[J];
      if not (((C >= '0') and (C <= '9')) or ((C >= 'A') and (C <= 'F'))) then
        exit;
    end;
    Args := Args + ' --fingerprint ' + Token;
  end;
  Result := True;
end;

function ReleaseVerifierBundleArgs(const BundleDir, LegacyManifest,
  ReleaseTag, Pins: String): String;
var
  Dir: String;
begin
  Dir := AddBackslash(BundleDir);
  Result := 'verify' + Pins +
    ' --repository "Otzaria/otzaria"' +
    ' --sums "' + Dir + 'SHA256SUMS"' +
    ' --sums-sig "' + Dir + 'SHA256SUMS.asc"' +
    ' --key "' + Dir + 'otzaria-release-signing-key.asc"' +
    ' --manifest "' + Dir + 'otzaria-release-assets.json"' +
    ' --manifest-sig "' + Dir + 'otzaria-release-assets.json.asc"' +
    ' --legacy-manifest "' + LegacyManifest + '"' +
    ' --tag "' + ReleaseTag + '"';
end;

function ReleaseVerifierBundleNames(): TArrayOfString;
begin
  Result := StringSplitEx('SHA256SUMS,SHA256SUMS.asc,' +
    'otzaria-release-signing-key.asc,otzaria-release-assets.json,' +
    'otzaria-release-assets.json.asc,otzaria-release-manifest.json', [','], #0, stExcludeEmpty);
end;
