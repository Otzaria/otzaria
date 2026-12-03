#include "preserve_library_pdf_types.iss"

function PdfFindFirstFileW(const Pattern: String; var Data: TPdfFindData): THandle;
  external 'FindFirstFileW@kernel32.dll stdcall';
function PdfFindNextFileW(Handle: THandle; var Data: TPdfFindData): LongInt;
  external 'FindNextFileW@kernel32.dll stdcall';
function PdfFindClose(Handle: THandle): LongInt;
  external 'FindClose@kernel32.dll stdcall';

function PdfFindName(const Data: TPdfFindData): String;
var I: Integer;
begin
  Result := '';
  for I := 0 to 259 do
  begin
    if Data.FileName[I] = 0 then exit;
    Result := Result + Chr(Data.FileName[I]);
  end;
end;

// רק ERROR_NO_MORE_FILES הוא סוף תקין; שגיאה עוצרת לפני החלפת הספרייה.
function CopyExistingLibraryPdfs(const SourceDir, TargetDir: String): Boolean;
var
  Data: TPdfFindData;
  Handle: THandle;
  Name, SourcePath, TargetPath: String;
  ErrorCode: LongInt;
begin
  Result := False;
  if not DirExists(SourceDir) then exit;
  Handle := PdfFindFirstFileW(SourceDir + '\*', Data);
  if Handle = THandle(-1) then
  begin
    ErrorCode := DLLGetLastError();
    Result := (ErrorCode = 2) or (ErrorCode = 18);
    exit;
  end;
  try
    while True do
    begin
      Name := PdfFindName(Data);
      if (Name <> '.') and (Name <> '..') then
      begin
        if (Data.Attributes and $400) <> 0 then exit;
        SourcePath := SourceDir + '\' + Name;
        TargetPath := TargetDir + '\' + Name;
        if (Data.Attributes and FILE_ATTRIBUTE_DIRECTORY) <> 0 then
        begin
          if not CopyExistingLibraryPdfs(SourcePath, TargetPath) then exit;
        end
        else if Lowercase(ExtractFileExt(Name)) = '.pdf' then
        begin
          if not ForceDirectories(TargetDir) then exit;
          if not CopyFile(SourcePath, TargetPath, False) then exit;
        end;
      end;
      if PdfFindNextFileW(Handle, Data) = 0 then
      begin
        ErrorCode := DLLGetLastError();
        Result := ErrorCode = 18;
        exit;
      end;
    end;
  finally
    PdfFindClose(Handle);
  end;
end;
