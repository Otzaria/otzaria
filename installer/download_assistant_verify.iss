{ אימות חתימות ה-release: נכלל מ-download_assistant.iss בתוך [Code], אחרי FetchToTemp ולפני
  LoadReleaseManifest. הבדיקה עצמה נעשית בתוכנית העצמאית tool/verify/otzaria_verify.dart
  (אותו קוד Dart של העדכון בתוך האפליקציה), שנארזת בתוך המסייע ורצה כתהליך נפרד.

  PinnedFingerprints ריק: הקובץ הזה מגדיר רק שגרות ריקות. המסייע אינו מוריד
  את SHA256SUMS, אינו מריץ מאמת ואינו מציג מחרוזת חדשה, כלומר מתנהג בדיוק כמו קודם: מניפסט
  ה-release הלא-חתום וה-sha256 שבו הם האמון היחיד.

  PinnedFingerprints אינו ריק (מצב מחמיר): המניפסט נטען רק אחרי שהמאמת החזיר 0 על העתק
  פרטי שלו, ו-ParseManifest מקבל רק את הבתים האלה. כל קוד יציאה אחר מכשיל את הטעינה והמסייע
  אינו מציע ואינו מוריד דבר. הקבצים עצמם נבדקים שוב מול הרשימה החתומה לפני ההרכבה, אחרי
  ההנחה בתיקיית היעד ולפני הפעלת מתקין. חותם המטמון (sha256) אינו מספיק: המאמת מחשב hash.

  קבצים של מאגרים או תגים אחרים (הספרייה, מחברי זמננו) מאומתים רק דרך המניפסט החתום.
  אסור לכתוב כאן סוגריים מסולסלים בתוך הערות, ואסור לכתוב בהן את שם הקבוע של תיקיית הזמניים. }

#ifdef LedgerMetadata
  #ifndef LedgerMinimumSequence
    #error LedgerMetadata requires LedgerMinimumSequence from a verified ledger issuance
  #endif
  #define private LedgerMinimumSequenceValue Int(LedgerMinimumSequence)
  #if LedgerMinimumSequenceValue <= 0
    #error LedgerMinimumSequence must be positive
  #endif
  #if PinnedFingerprints == ""
    #error LedgerMetadata requires release signing fingerprints
  #endif
#endif

var
  { מונים לבדיקות הפיתוח (DevVerifyDump): כמה פעמים הורץ המאמת וכמה קובצי חתימה נמשכו. }
  VerifierRuns, SignatureFetches: Integer;
  { קוד היציאה האחרון של המאמת: -1 לפני הריצה הראשונה, -2 כשאי אפשר היה להריץ אותו. }
  VerifierLastCode: Integer;
  { קוד אימות המטא-דאטה; -1 כשלא נבדק. }
  LedgerCode: Integer;
  LedgerFetches: Integer;
  { מפתח ה-CustomMessages של הכישלון האחרון באימות; ריק כשלא היה. }
  VerifyLastKey: String;
  { התג ש-ReadVerifiedManifest אימת. ריק כל עוד לא אומת: מצב מחמיר אינו פועל בלעדיו. }
  VerifiedTag: String;

#ifdef DevVerifyDump
{ פיתוח בלבד (/DDevVerifyDump): פרמטר שורת פקודה בזמן ריצה, /DevXxx=ערך. }
function DevParam(const Name: String): String;
begin
  Result := ExpandConstant('{param:' + Name + '|}');
end;
#endif

#if PinnedFingerprints != ""

function ShouldAssembleSingleFile(AssetIndex: Integer): Boolean; forward;
function AssetOutputDir(AssetIndex: Integer): String; forward;

const
  VerifierExeName = 'otzaria_verify.exe';
  SignedRepository = 'Otzaria/otzaria';
  SumsAssetName = 'SHA256SUMS';
  SumsSigAssetName = 'SHA256SUMS.asc';
  KeyAssetName = 'otzaria-release-signing-key.asc';
  SignedListAssetName = 'otzaria-release-assets.json';
  SignedListSigAssetName = 'otzaria-release-assets.json.asc';
  LedgerDocumentAsset = 'otzaria-library-metadata.json';
  LedgerDocumentSigAsset = 'otzaria-library-metadata.json.asc';

var
  { ההעתק הפרטי של המניפסט שאומת, ורשימת --fingerprint. }
  VerifiedManifestCopy, VerifierPins: String;
  VerifierReady: Boolean;

{ טבלת קודי היציאה של tool/verify/otzaria_verify.dart: קוד, מפתח הודעה. CI משווה אותה למתועד
  בראש הקובץ ול-exitCodeFor. קוד לא מוכר, וגם -2 כשאי אפשר להריץ את המאמת, הם VerifyFailed. }
function VerifierMessageKey(Code: Integer): String;
begin
  case Code of
    2: Result := 'VerifyFailed';
    3: Result := 'VerifyUnreadable';
    10: Result := 'VerifyUnsigned';
    11: Result := 'VerifyBadSignature';
    12: Result := 'VerifyUntrusted';
    13: Result := 'VerifyMismatch';
    14: Result := 'VerifyWrongRelease';
    15: Result := 'VerifyMalformed';
    16: Result := 'VerifyRollback';
  else
    Result := 'VerifyFailed';
  end;
end;

procedure VerifyFail(const Key: String);
begin
  VerifyLastKey := Key;
  LoadErrorMsg := CustomMessage(Key);
end;

#include "release_verifier_bundle.iss"

function PreparePins(): Boolean;
begin
  Result := ReleaseVerifierPins('{#PinnedFingerprints}', VerifierPins);
end;

function VerifierPath(): String;
begin
  Result := ExpandConstant('{tmp}\') + VerifierExeName;
end;

{ המאמת נשלף מתוך המסייע פעם אחת בכל ריצה. }
function EnsureVerifier(): Boolean;
begin
  Result := VerifierReady;
  if Result then
    exit;
  try
    ExtractTemporaryFile(VerifierExeName);
  except
    Log('DownloadAssistant: cannot extract the verifier: ' + GetExceptionMessage);
  end;
  VerifierReady := FileExists(VerifierPath());
  Result := VerifierReady;
end;

{ Exec ישיר, בלי מעטפת: הארגומנטים במרכאות והחלון מוסתר. הפלט (JSON אחד) נכתב ליומן. }
function RunVerifier(const Args: String): Integer;
var
  Code: Integer;
begin
  Result := -2;
  VerifierLastCode := -2;
  if not EnsureVerifier() then
  begin
    LoadErrorTech := 'the bundled verifier is not available';
    exit;
  end;
  VerifierRuns := VerifierRuns + 1;
  Log('DownloadAssistant: running the verifier');
  if not ExecAndLogOutput(VerifierPath(), Args, ExpandConstant('{tmp}'), SW_HIDE,
    ewWaitUntilTerminated, Code, nil) then
  begin
    LoadErrorTech := 'cannot run the bundled verifier: ' + SysErrorMessage(Code);
    exit;
  end;
  Result := Code;
  VerifierLastCode := Code;
  Log('DownloadAssistant: the verifier exited with ' + IntToStr(Code));
end;

procedure FetchSignatureAsset(const Name: String);
begin
  SignatureFetches := SignatureFetches + 1;
#ifdef DevVerifyDump
  { פיתוח בלבד: קבצי ה-release מתיקייה מקומית במקום מהרשת. קובץ חסר נכשל כמו 404. }
  if DevParam('DevDir') <> '' then
  begin
    if not CopyFile(AddBackslash(DevParam('DevDir')) + Name,
      ExpandConstant('{tmp}\') + Name, False) then
      RaiseException('cannot read ' + Name);
    exit;
  end;
#endif
  FetchToTemp(AssetUrl(SignedRepository, PinnedTag, Name), Name);
end;

{ כל הארגומנטים המשותפים. כולל --legacy-manifest ו---tag, ולכן כל ריצה בודקת גם שהמניפסט
  הישן מתאים ל-SHA256SUMS ושה-release הוא התג שננעל. }
function VerifierBaseArgs(): String;
begin
  Result := ReleaseVerifierBundleArgs(ExpandConstant('{tmp}'),
    VerifiedManifestCopy, VerifiedTag, VerifierPins);
end;

#ifdef LedgerMetadata
procedure OmitSemanticComponents(var Raw: AnsiString);
var
  ArrPos, CompPos, ArrEnd: Integer;
  Kind: String;
  Kept: AnsiString;
begin
  ArrPos := JFind(Raw, 1, 'components');
  if ArrPos = 0 then
    RaiseException('verified manifest has no components');
  ArrEnd := JSkipValue(Raw, ArrPos);
  Kept := '[';
  CompPos := JArrFirst(Raw, ArrPos);
  while CompPos > 0 do
  begin
    Kind := JStr(Raw, CompPos, 'type');
    if (Kind <> 'semantic-model') and (Kind <> 'semantic-vectors') then
    begin
      if Kept <> '[' then
        Kept := Kept + ',';
      Kept := Kept + Copy(Raw, CompPos, JSkipValue(Raw, CompPos) - CompPos);
    end;
    CompPos := JArrNext(Raw, CompPos);
  end;
  Raw := Copy(Raw, 1, ArrPos - 1) + Kept + ']' + Copy(Raw, ArrEnd, Length(Raw));
end;

function LedgerStatePath(): String;
begin
  Result := ExpandConstant('{userappdata}\otzaria\library_metadata_state.json');
#ifdef DevVerifyDump
  if DevParam('DevLedgerDir') <> '' then
  begin
    Result := DevParam('DevLedgerState');
    if Result = '' then
      RaiseException('DevLedgerState is required for an isolated verification test');
  end;
#endif
end;

procedure CheckLibraryMetadata(var Raw: AnsiString);
var
  Dir, Tag, LibraryTag, StatePath, SelectedPath, Args: String;
  Selected: AnsiString;
  SavedRuns, SavedCode: Integer;
  Accepted: Boolean;
begin
  LedgerCode := -1;
  Dir := ExpandConstant('{tmp}\');
  SavedRuns := VerifierRuns;
  SavedCode := VerifierLastCode;
  SelectedPath := Dir + 'ledger-selected-manifest.json';
  DeleteFile(SelectedPath);
  Accepted := False;
  try
    try
      StatePath := LedgerStatePath();
      LibraryTag := JStr(Raw, 1, 'libraryReleaseTag');
      if not IsSafeName(LibraryTag) then
        RaiseException('verified manifest has no usable libraryReleaseTag');
      Args := 'library-metadata' + VerifierPins +
        ' --sums "' + Dir + SumsAssetName + '"' +
        ' --sums-sig "' + Dir + SumsSigAssetName + '"' +
        ' --sums-key "' + Dir + KeyAssetName + '"' +
        ' --manifest "' + VerifiedManifestCopy + '"' +
        ' --app-tag "' + VerifiedTag + '"' +
        ' --library-tag "' + LibraryTag + '"' +
        ' --state "' + StatePath + '"' +
        ' --minimum-sequence {#LedgerMinimumSequenceValue}' +
        ' --output-manifest "' + SelectedPath + '"';
#ifdef DevVerifyDump
      if DevParam('DevLedgerDir') <> '' then
      begin
        Dir := AddBackslash(DevParam('DevLedgerDir'));
        Tag := DevParam('DevLedgerTag');
        if not IsSafeName(Tag) then
          RaiseException('DevLedgerTag must name the scoped issuance');
        Args := Args + ' --document "' + Dir + LedgerDocumentAsset + '"' +
          ' --document-sig "' + Dir + LedgerDocumentSigAsset + '"' +
          ' --document-key "' + Dir + KeyAssetName + '"' +
          ' --ledger-tag "' + Tag + '"';
      end
      else
#endif
        Args := Args + ' --discover';
      LedgerCode := RunVerifier(Args);
      Accepted := (LedgerCode = 0) and LoadStringFromFile(SelectedPath, Selected);
      if Accepted then
        Raw := Selected;
    except
      Log('DownloadAssistant: library metadata unavailable: ' + GetExceptionMessage);
    end;
  finally
    VerifierRuns := SavedRuns;
    VerifierLastCode := SavedCode;
    DeleteFile(SelectedPath);
  end;
  if not Accepted then
    OmitSemanticComponents(Raw);
  Log('DownloadAssistant: library metadata verifier code ' + IntToStr(LedgerCode));
end;
#endif

{ מחזיר את בתי המניפסט רק אחרי שהמאמת קיבל 0 על ההעתק הפרטי שלהם. SourcePath הוא הקובץ
  שירד (או קובץ הפיתוח); הבתים נקראים שוב מההעתק ונבדקים שלא השתנו בזמן הריצה. }
function ReadVerifiedManifest(const SourcePath: String; var Raw: AnsiString): Boolean;
var
  WorkDir, Message: String;
  Before: AnsiString;
  Code: Integer;
begin
  Result := False;
  VerifiedTag := '';
  VerifyLastKey := '';
  VerifiedManifestCopy := '';
  if not PreparePins() then
  begin
    VerifyFail('VerifyFailed');
    LoadErrorTech := 'PinnedFingerprints is not a list of 40-digit fingerprints';
    exit;
  end;
  if PinnedTag = '' then
  begin
    VerifyFail('VerifyFailed');
    LoadErrorTech := 'there is no release tag to verify';
    exit;
  end;
  try
    FetchSignatureAsset(SumsAssetName);
    FetchSignatureAsset(SumsSigAssetName);
    FetchSignatureAsset(KeyAssetName);
    FetchSignatureAsset(SignedListAssetName);
    FetchSignatureAsset(SignedListSigAssetName);
  except
    Message := GetExceptionMessage;
    if IsNetworkError(Message) then
    begin
      VerifyLastKey := 'ErrorConnect';
      LoadErrorMsg := CustomMessage('ErrorConnect');
      LoadErrorTech := Message;
    end
    else
    begin
      VerifyFail('VerifyUnsigned');
      LoadErrorTech := 'a signature file is missing: ' + Message;
    end;
    exit;
  end;
  WorkDir := ExpandConstant('{tmp}\verify');
  if not ForceDirectories(WorkDir) then
  begin
    VerifyFail('VerifyFailed');
    LoadErrorTech := 'cannot create ' + WorkDir;
    exit;
  end;
  { המאמת מחפש את המניפסט הישן לפי שמו ברשימה החתומה, ולכן ההעתק נקרא בשם הרשמי. }
  VerifiedManifestCopy := WorkDir + '\' + ReleaseManifestAsset;
  DeleteFile(VerifiedManifestCopy);
  if not CopyFile(SourcePath, VerifiedManifestCopy, False) or
     not LoadStringFromFile(VerifiedManifestCopy, Before) then
  begin
    VerifyFail('VerifyUnreadable');
    LoadErrorTech := 'cannot read the manifest ' + SourcePath;
    exit;
  end;
  VerifiedTag := PinnedTag;
  Code := RunVerifier(VerifierBaseArgs());
  if Code <> 0 then
  begin
    VerifiedTag := '';
    VerifyFail(VerifierMessageKey(Code));
    LoadErrorTech := 'signature verification failed, exit code ' +
      IntToStr(Code);
    exit;
  end;
  if not LoadStringFromFile(VerifiedManifestCopy, Raw) or (Raw <> Before) then
  begin
    VerifiedTag := '';
    VerifyFail('VerifyMismatch');
    LoadErrorTech := 'the manifest copy changed during verification';
    exit;
  end;
#ifdef LedgerMetadata
  CheckLibraryMetadata(Raw);
#endif
  Result := True;
end;

procedure PathsAdd(var Paths: TArrayOfString; const Path: String);
var
  N: Integer;
begin
  N := GetArrayLength(Paths);
  SetArrayLength(Paths, N + 1);
  Paths[N] := Path;
end;

{ רק קבצים של Otzaria/otzaria בתג שאומת מכוסים ברשימה החתומה. אחרים (הספרייה, מחברי זמננו)
  מאומתים דרך ה-sha256 של המניפסט החתום בלבד. }
function IsSignedAsset(AssetIndex: Integer): Boolean;
begin
  Result := (VerifiedTag <> '') and (CompareText(AssetRepo[AssetIndex], SignedRepository) = 0) and
    (AssetTag[AssetIndex] = VerifiedTag);
end;

{ קובץ שאינו תואם נמחק יחד עם חותמו. החותם הוא של המטמון לפי שם הקובץ. }
procedure DiscardVerifiedFile(const Path: String);
begin
  DeleteFile(Path);
  DeleteFile(MarkerPath(ExtractFileName(Path)));
end;

{ המאמת בודק את כל הקבצים לפי שם הבסיס שלהם מול הרשימה החתומה (hash וגודל). כשנכשל על
  אי-התאמה, בודקים כל קובץ לחוד ומוחקים את הפגומים, כדי ש"נסה שוב" יוריד רק אותם. }
function VerifyFileList(const Paths: TArrayOfString): Boolean;
var
  Text, ListPath: String;
  I, Code: Integer;
begin
  Result := True;
  if GetArrayLength(Paths) = 0 then
    exit;
  Text := '';
  for I := 0 to GetArrayLength(Paths) - 1 do
    Text := Text + Paths[I] + #10;
  ListPath := ExpandConstant('{tmp}\verify\files.txt');
  if not SaveStringToFile(ListPath, Utf8Encode(Text), False) then
  begin
    VerifyFail('VerifyFailed');
    LoadErrorTech := 'cannot write the file list';
    Result := False;
    exit;
  end;
  Code := RunVerifier(VerifierBaseArgs() + ' --list "' + ListPath + '"');
  DeleteFile(ListPath);
  if Code = 0 then
    exit;
  Result := False;
  VerifyFail(VerifierMessageKey(Code));
  LoadErrorTech := 'file verification failed, exit code ' +
    IntToStr(Code);
  if Code <> 13 then
    exit;
  for I := 0 to GetArrayLength(Paths) - 1 do
    if FileExists(Paths[I]) and
       (RunVerifier(VerifierBaseArgs() + ' --file "' + Paths[I] + '"') = 13) then
    begin
      Log('DownloadAssistant: discarding ' + Paths[I] + ', it does not match the signed list');
      DiscardVerifiedFile(Paths[I]);
    end;
  VerifyFail('VerifyMismatch');
  LoadErrorTech := 'file verification failed, exit code 13';
end;

{ קובץ מורכב: ה-sha256 שלו הוא של המניפסט שאומת (הבתים שלו חתומים), ולא של SHA256SUMS. }
function VerifyManifestFile(const Path, Sha: String; Size: Int64): Boolean;
var
  Actual: Int64;
begin
  Result := FileSize64(Path, Actual) and (Actual = Size) and (HashFile(Path) = Lowercase(Sha));
  if not Result then
  begin
    DiscardVerifiedFile(Path);
    VerifyFail('VerifyMismatch');
    LoadErrorTech := 'the file does not match the verified metadata: ' + ExtractFileName(Path);
  end;
end;

function VerifyWholeFile(AssetIndex: Integer; const Path: String): Boolean;
begin
  Result := VerifyManifestFile(Path, AssetSha[AssetIndex], AssetSize[AssetIndex]);
end;

procedure ShowCheckingSignatures();
begin
  if Assigned(WorkPage) then
  begin
    WorkPage.SetText(CustomMessage('CheckingSignatures'), '');
    WorkPage.SetProgress(0, 1);
  end;
end;

{ לפני כל שימוש בקבצי המטמון (הרכבה, העתקה): החלקים והקבצים הבודדים שבמטמון. חלק שכבר נבלע
  בהרכבה קודמת אינו במטמון, והקובץ המורכב עצמו נבדק מול ה-sha256 של המניפסט בהרכבה ובסוף. }
function StrictVerifyCache(): Boolean;
var
  Paths: TArrayOfString;
  C, A, P: Integer;
begin
  Result := False;
  if VerifiedTag = '' then
  begin
    VerifyFail('VerifyFailed');
    LoadErrorTech := 'the release signature was not verified';
    exit;
  end;
  ShowCheckingSignatures();
  SetArrayLength(Paths, 0);
  for C := 0 to GetArrayLength(CompId) - 1 do
  begin
    if not CompSelected[C] then
      Continue;
    for A := CompAssetStart[C] to CompAssetStart[C] + CompAssetCount[C] - 1 do
    begin
      if not IsSignedAsset(A) then
      begin
        if AssetKind[A] = 'split' then
        begin
          for P := AssetPartStart[A] to AssetPartStart[A] + AssetPartCount[A] - 1 do
            if FileExists(CachePath(PartName[P])) and
               not VerifyManifestFile(CachePath(PartName[P]), PartSha[P], PartSize[P]) then
              exit;
        end
        else if FileExists(CachePath(AssetName[A])) and
                not VerifyWholeFile(A, CachePath(AssetName[A])) then
          exit;
        Continue;
      end;
      if AssetKind[A] = 'split' then
      begin
        for P := AssetPartStart[A] to AssetPartStart[A] + AssetPartCount[A] - 1 do
          if FileExists(CachePath(PartName[P])) then
            PathsAdd(Paths, CachePath(PartName[P]));
      end
      else if FileExists(CachePath(AssetName[A])) then
        PathsAdd(Paths, CachePath(AssetName[A]));
    end;
  end;
  Result := VerifyFileList(Paths);
end;

{ תיקיית היעד של נכס. בבדיקות הפיתוח אפשר להפנות אותה (/DevOut) כי אין אשף. }
function VerifyOutDir(AssetIndex: Integer): String;
begin
#ifdef DevVerifyDump
  if DevParam('DevOut') <> '' then
  begin
    Result := RemoveBackslashUnlessRoot(DevParam('DevOut'));
    exit;
  end;
#endif
  Result := AssetOutputDir(AssetIndex);
end;

{ בסוף PrepareOutput, לפני שהמסייע מדווח הצלחה: הקבצים כפי שהונחו בתיקיית היעד. }
function StrictVerifyOutput(): Boolean;
var
  Paths: TArrayOfString;
  C, A, P: Integer;
  Dir: String;
begin
  Result := False;
  if VerifiedTag = '' then
  begin
    VerifyFail('VerifyFailed');
    LoadErrorTech := 'the release signature was not verified';
    exit;
  end;
  ShowCheckingSignatures();
  SetArrayLength(Paths, 0);
  for C := 0 to GetArrayLength(CompId) - 1 do
  begin
    if not CompSelected[C] then
      Continue;
    for A := CompAssetStart[C] to CompAssetStart[C] + CompAssetCount[C] - 1 do
    begin
      Dir := VerifyOutDir(A);
      if not IsSignedAsset(A) then
      begin
        if (AssetKind[A] <> 'split') or ShouldAssembleSingleFile(A) then
        begin
          if not VerifyWholeFile(A, Dir + '\' + AssetName[A]) then
            exit;
        end
        else
          for P := AssetPartStart[A] to AssetPartStart[A] + AssetPartCount[A] - 1 do
            if not VerifyManifestFile(Dir + '\' + PartName[P], PartSha[P], PartSize[P]) then
              exit;
        Continue;
      end;
      if AssetKind[A] <> 'split' then
        PathsAdd(Paths, Dir + '\' + AssetName[A])
      else if ShouldAssembleSingleFile(A) then
      begin
        if not VerifyWholeFile(A, Dir + '\' + AssetName[A]) then
          exit;
      end
      else
        for P := AssetPartStart[A] to AssetPartStart[A] + AssetPartCount[A] - 1 do
          PathsAdd(Paths, Dir + '\' + PartName[P]);
    end;
  end;
  Result := VerifyFileList(Paths);
end;

{ ממש לפני הפעלת המתקין שהוכן (RunAfterExe): מתקין שאינו מכוסה ברשימה החתומה אינו רץ. }
function StrictVerifyRunTarget(): Boolean;
var
  Paths: TArrayOfString;
  C, A: Integer;
  Name: String;
begin
  Result := False;
  if (VerifiedTag = '') or (RunAfterExe = '') then
  begin
    VerifyFail('VerifyFailed');
    LoadErrorTech := 'nothing verified to run';
    exit;
  end;
  Name := ExtractFileName(RunAfterExe);
  for C := 0 to GetArrayLength(CompId) - 1 do
    for A := CompAssetStart[C] to CompAssetStart[C] + CompAssetCount[C] - 1 do
      if CompSelected[C] and (AssetName[A] = Name) then
      begin
        if not IsSignedAsset(A) then
        begin
          VerifyFail('VerifyFailed');
          LoadErrorTech := 'the installer is not covered by the signed list: ' + Name;
          exit;
        end;
        if AssetKind[A] = 'split' then
          Result := VerifyWholeFile(A, RunAfterExe)
        else
        begin
          SetArrayLength(Paths, 0);
          PathsAdd(Paths, RunAfterExe);
          Result := VerifyFileList(Paths);
        end;
        exit;
      end;
  VerifyFail('VerifyFailed');
  LoadErrorTech := 'the installer is not a selected asset: ' + Name;
end;

#else

{ PinnedFingerprints ריק: כמו לפני התכונה. אין כאן הורדה, אין מאמת ואין הודעה. }
function ReadVerifiedManifest(const SourcePath: String; var Raw: AnsiString): Boolean;
begin
  Result := LoadStringFromFile(SourcePath, Raw);
end;

function StrictVerifyCache(): Boolean;
begin
  Result := True;
end;

function StrictVerifyOutput(): Boolean;
begin
  Result := True;
end;

function StrictVerifyRunTarget(): Boolean;
begin
  Result := True;
end;

#endif

#ifdef DevVerifyDump
function DevWord(Ok: Boolean): String;
begin
  if Ok then
    Result := 'ok'
  else
    Result := 'fail';
end;

function DevOneLine(const Value: String): String;
begin
  Result := Value;
  StringChangeEx(Result, #13, ' ', True);
  StringChangeEx(Result, #10, ' ', True);
end;

{ פיתוח בלבד (/DDevVerifyDump): מריץ את אימות החתימות בלי אשף, מול קבצים מקומיים, וכותב את
  התוצאה ל-/DevResult. פרמטרים: DevDir (קובצי ה-release), DevManifest (המניפסט שירד), DevTag,
  DevCache (תיקיית המטמון), DevOut (תיקיית היעד), DevTarget (פלטפורמה), DevRun (מתקין להפעלה). CI מריץ אותו עם
  המאמת האמיתי ועם fixtures; ה-CI של השחרור לעולם אינו מגדיר את ההגדרה. }
procedure DevVerifyRun();
var
  Raw: AnsiString;
  Text: String;
  Ok: Boolean;
  I: Integer;
begin
  VerifierRuns := 0;
  SignatureFetches := 0;
  VerifierLastCode := -1;
  LedgerCode := -1;
  LedgerFetches := 0;
  LoadErrorMsg := '';
  LoadErrorTech := '';
  StopRequested := False;
  PinnedTag := DevParam('DevTag');
  TargetPlatform := DevParam('DevTarget');
  if TargetPlatform = '' then
    TargetPlatform := 'windows';
  if '{#PinnedFingerprints}' <> '' then
    Text := 'strict=1' + #10
  else
    Text := 'strict=0' + #10;

  { אותו רצף כמו LoadReleaseManifest: אימות ההעתק, ואז ParseManifest של הבתים המאומתים בלבד. }
  Ok := ReadVerifiedManifest(DevParam('DevManifest'), Raw);
  if Ok then
    Ok := ParseManifest(Raw);
  Text := Text + 'load=' + DevWord(Ok) + #10 + 'load.key=' + VerifyLastKey + #10 +
    'load.code=' + IntToStr(VerifierLastCode) + #10 +
    'load.tech=' + DevOneLine(LoadErrorTech) + #10 +
    'components=' + IntToStr(GetArrayLength(CompId)) + #10;

  if Ok then
  begin
    for I := 0 to GetArrayLength(CompSelected) - 1 do
    begin
      CompSelected[I] := True;
      Text := Text + 'component.' + IntToStr(I) + '=' + CompId[I] + #10;
    end;
    for I := 0 to GetArrayLength(AssetName) - 1 do
      Text := Text + 'asset.' + IntToStr(I) + '=' + AssetName[I] + ':' + AssetSha[I] + #10;
    { ההפעלה (RunInstaller) נבדקת לפני ההכנה: DevRun הוא הנתיב של RunAfterExe. }
    RunAfterExe := DevParam('DevRun');
    if RunAfterExe <> '' then
    begin
      VerifyLastKey := '';
      Text := Text + 'run=' + DevWord(StrictVerifyRunTarget()) + #10 +
        'run.key=' + VerifyLastKey + #10;
    end
    else
      Text := Text + 'run=none' + #10;
    VerifyLastKey := '';
    Text := Text + 'cache=' + DevWord(StrictVerifyCache()) + #10 +
      'cache.key=' + VerifyLastKey + #10;
    VerifyLastKey := '';
    Text := Text + 'output=' + DevWord(StrictVerifyOutput()) + #10 +
      'output.key=' + VerifyLastKey + #10;
  end
  else
    Text := Text + 'run=skipped' + #10 + 'cache=skipped' + #10 + 'output=skipped' + #10;

  Text := Text + 'verifier.runs=' + IntToStr(VerifierRuns) + #10 +
    'signature.fetches=' + IntToStr(SignatureFetches) + #10 +
    'ledger.code=' + IntToStr(LedgerCode) + #10 +
    'ledger.fetches=' + IntToStr(LedgerFetches) + #10 + 'done=1' + #10;
  SaveStringToFile(DevParam('DevResult'), Utf8Encode(Text), False);
end;
#endif
