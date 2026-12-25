// משותף ל-otzaria.iss ול-otzaria_full.iss (ראה docs/bundled_plugins.md).
// תוסף שאין בו תועלת בלי רשת מועתק רק אם https://otzaria.org/ עונה 200.

const
  WinHttpOptionEnableRedirects = 6;
  NetworkProbeTimeoutSeconds = 8;

var
  OtzariaSiteChecked: Boolean;
  OtzariaSiteStatus: Integer;
  NetworkChecked: Boolean;
  NetworkMissing: Boolean;

// קוד ה-HTTP שהכתובת החזירה, או 0 כשלא הגיעה תשובה.
function HttpStatus(const Url: String; ConnectivityProbe: Boolean): Integer;
var
  Request: Variant;
begin
  Result := 0;
  try
    // WinHttp ולא DownloadTemporaryFile: רק כאן אפשר לקבוע timeout.
    Request := CreateOleObject('WinHttp.WinHttpRequest.5.1');
    if ConnectivityProbe then
    begin
      Request.SetTimeouts(5000, 5000, 5000, NetworkProbeTimeoutSeconds * 1000);
      // די בכותרות של התשובה הראשונה, גם כשפורטל מחזיר הפניה.
      Request.Open('HEAD', Url, True);
      Request.Option(WinHttpOptionEnableRedirects) := False;
      Request.Send('');
      // SetTimeouts מגביל כל שלב בנפרד. לבדיקה הנוספת מגבילים את ההמתנה כולה.
      if Request.WaitForResponse(NetworkProbeTimeoutSeconds) then
        Result := Request.Status
      else
        Request.Abort();
    end
    else
    begin
      Request.SetTimeouts(5000, 5000, 5000, 5000);
      Request.Open('GET', Url, False);
      Request.Send('');
      Result := Request.Status;
    end;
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
    OtzariaSiteStatus := HttpStatus('https://otzaria.org/', False);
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
        HttpStatus('http://www.msftconnecttest.com/connecttest.txt', True) = 0;
  end;
  Result := NetworkMissing;
end;
