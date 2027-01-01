program PathEnvProbe;
{$mode objfpc}{$H+}
uses SysUtils;

const
  HKCU = 1;
var
  PathValue: String;
  I: Integer;

// כמו Lowercase של Inno Setup 6.7.1 כשהתוצאה משורשרת (נמדד על Windows,
// דף קוד 1252): תו שאינו ASCII הופך ל-'?'. כל בית הופך ל-'?' כדי שהאורך
// יישאר כמו במקור, כמו ב-UTF-16 של Inno.
function Lowercase(const S: String): String;
var
  J: Integer;
begin
  Result := SysUtils.LowerCase(S);
  for J := 1 to Length(Result) do
    if Ord(Result[J]) >= $80 then
      Result[J] := '?';
end;

function RegQueryStringValue(RootKey: Integer; const SubKey, Name: String;
  var Value: String): Boolean;
begin
  Value := PathValue;
  Result := True;
end;

function RegWriteExpandStringValue(RootKey: Integer; const SubKey, Name,
  Value: String): Boolean;
begin
  PathValue := Value;
  Result := True;
end;

{ROUTINES}

begin
  I := 1;
  while I + 2 <= ParamCount do
  begin
    PathValue := ParamStr(I + 1);
    if ParamStr(I) = 'contains' then
      WriteLn(BoolToStr(PathValueContains(HKCU, 'Environment', ParamStr(I + 2)), 'True', 'False'))
    else
    begin
      RemoveAppFromPathValue(HKCU, 'Environment', ParamStr(I + 2));
      WriteLn('[' + PathValue + ']');
    end;
    I := I + 3;
  end;
end.
