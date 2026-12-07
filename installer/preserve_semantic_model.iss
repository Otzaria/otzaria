const
  // חייב להתאים ל-SemanticPaths.modelDirectory באפליקציה.
  SemanticModelFolderName = 'meivin-qa491-onnx';

// מעתיק לפני ההחלפה: כשל כתיבה או rename חייב להשאיר גם את המודל הישן שלם.
function CopyPreservedDirectory(const SourceDir, TargetDir: String; FailIfExists: Boolean): Boolean;
var
  FindRec: TFindRec;
  SourcePath, TargetPath: String;
begin
  Result := True;
  if not DirExists(SourceDir) then
    exit;
  Result := False;
  if not ForceDirectories(TargetDir) then
    exit;
  if not FindFirst(SourceDir + '\*', FindRec) then
    exit;
  try
    Result := True;
    repeat
      if (FindRec.Name <> '.') and (FindRec.Name <> '..') then
      begin
        SourcePath := SourceDir + '\' + FindRec.Name;
        TargetPath := TargetDir + '\' + FindRec.Name;
        if (FindRec.Attributes and FILE_ATTRIBUTE_DIRECTORY) <> 0 then
          Result := CopyPreservedDirectory(SourcePath, TargetPath, FailIfExists)
        else
          Result := CopyFile(SourcePath, TargetPath, FailIfExists);
        if not Result then
          exit;
      end;
    until not FindNext(FindRec);
  finally
    FindClose(FindRec);
  end;
end;

function CopySemanticModelDirectory(const SourceDir, TargetDir: String): Boolean;
begin
  Result := CopyPreservedDirectory(SourceDir, TargetDir, True);
end;

// ה-PDFים הקיימים הם קובצי משתמש; אריזת ספרייה חדשה אינה מחליפה אותם.
function CopyExistingPdfFiles(const SourceRoot, TargetRoot: String): Boolean;
var
  FindRec: TFindRec;
  ExistingBavli: String;
begin
  ExistingBavli := SourceRoot + '\תלמוד בבלי';
  if not DirExists(ExistingBavli) and DirExists(ExistingBavli + '.update-old') then
    ExistingBavli := ExistingBavli + '.update-old';
  Result := CopyPreservedDirectory(ExistingBavli, TargetRoot + '\תלמוד בבלי', False);
  if not Result then
    exit;
  // If both versions exist, keep the interrupted swap backup as well.
  if DirExists(SourceRoot + '\תלמוד בבלי') then
    Result := CopyPreservedDirectory(SourceRoot + '\תלמוד בבלי.update-old',
      TargetRoot + '\תלמוד בבלי.update-old', False);
  if not Result then
    exit;
  if not DirExists(SourceRoot) then
    exit;
  if not FindFirst(SourceRoot + '\*.pdf', FindRec) then
    exit;
  try
    repeat
      if (FindRec.Attributes and FILE_ATTRIBUTE_DIRECTORY) = 0 then
      begin
        Result := CopyFile(SourceRoot + '\' + FindRec.Name,
          TargetRoot + '\' + FindRec.Name, True);
        if not Result then
          exit;
      end;
    until not FindNext(FindRec);
  finally
    FindClose(FindRec);
  end;
end;
