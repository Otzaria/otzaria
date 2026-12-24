// משותף ל-otzaria.iss ול-otzaria_full.iss (ראה docs/bundled_plugins.md).
// תוסף שאין בו תועלת בלי רשת מועתק רק אם https://otzaria.org/ עונה 200.

var
  OtzariaSiteChecked: Boolean;
  OtzariaSiteStatus: Integer;
  NetworkChecked: Boolean;
  NetworkMissing: Boolean;

// קוד ה-HTTP שהכתובת החזירה, או 0 כשלא הגיעה תשובה.
function HttpStatus(const Url: String): Integer;
var
  Request: Variant;
begin
  Result := 0;
  try
    // WinHttp ולא DownloadTemporaryFile: רק כאן אפשר לקבוע timeout.
    Request := CreateOleObject('WinHttp.WinHttpRequest.5.1');
    Request.SetTimeouts(5000, 5000, 5000, 5000);
    Request.Open('GET', Url, False);
    Request.Send('');
    Result := Request.Status;
  except
    Log(Url + ' check failed: ' + GetExceptionMessage);
  end;
  Log(Url + ' status: ' + IntToStr(Result));
end;

function OtzariaSiteReachable(): Boolean;
begin
  if not OtzariaSiteChecked then
  begin
    OtzariaSiteChecked := True;
    OtzariaSiteStatus := HttpStatus('https://otzaria.org/');
  end;
  Result := OtzariaSiteStatus = 200;
end;

// חסימה של מסנן, תקלה באתר או כשל TLS אינם ניתוק (issue #7934): כל תשובה
// נחשבת רשת, ובלי תשובה מהאתר שואלים את הכתובת שבה Windows בודק חיבור.
function InstalledWithoutNetwork(): Boolean;
begin
  if not NetworkChecked then
  begin
    NetworkChecked := True;
    if not OtzariaSiteReachable() and (OtzariaSiteStatus = 0) then
      NetworkMissing :=
        HttpStatus('http://www.msftconnecttest.com/connecttest.txt') = 0;
  end;
  Result := NetworkMissing;
end;
