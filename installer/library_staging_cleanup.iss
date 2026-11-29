// נקרא רק עבור תיקיות ההכנה של ההתקנה הנוכחית, גם כשחילוץ חלקי נעצר.
// כשל בניקוי מתועד ואינו מחליף את השגיאה המקורית של ההתקנה.
procedure CleanupLibraryStaging(const Path: String);
begin
  if not DirExists(Path) then
    exit;
  try
    if not DelTree(Path, True, True, True) then
      Log('Could not remove library installation staging: ' + Path);
  except
    Log('Could not remove library installation staging: ' + Path +
      ' - ' + GetExceptionMessage);
  end;
end;
