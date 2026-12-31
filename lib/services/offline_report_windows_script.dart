/// גוף ה-PowerShell של קובץ השליחה ל-Windows, כפי שהוא רץ ב-PowerShell 5.1.
/// שמות באותיות גדולות בין קווים תחתונים כפולים מוחלפים בבונה הסקריפט.
///
/// OTZARIA_REPORTS_MODE: ב-window השליחה מוצגת בחלון WPF, ובכל ערך אחר במסוף.
const String offlineReportWindowsScriptBody = r'''
$ErrorActionPreference = 'Stop'
$mode = $env:OTZARIA_REPORTS_MODE
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}

$s = [hashtable]::Synchronized(@{
  Path = $env:OTZARIA_REPORTS_FILE
  Limit = __RATE_LIMIT__
  PauseSeconds = __PAUSE_SECONDS__
  ImagesNote = '__IMAGES_NOTE__'
  Items = New-Object System.Collections.ArrayList
  Events = New-Object 'System.Collections.Concurrent.ConcurrentQueue[object]'
  Clock = [Diagnostics.Stopwatch]::StartNew()
  Attempts = @{}
  Average = 2.0
  FinishAt = 0.0
  WaitUntil = 0.0
  Sent = 0
  Failed = 0
  Current = -1
  Stop = $false
  Outcome = ''
  Stream = $null
  Before = 0
  CanMark = $true
})

$library = {
  $utf8 = New-Object System.Text.UTF8Encoding($false)

  # הקובץ נשאר נעול עד סוף השליחה, כדי שלא ייפתחו לו שני חלונות וכדי שאוצריא
  # לא תשמור עליו ייצוא חדש באמצע. הכתיבה היחידה אליו היא ב-Set-SentMark.
  function Open-ReportFile {
    for ($try = 1; ; $try++) {
      try {
        $s.Stream = New-Object IO.FileStream($s.Path, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::Read)
        return
      } catch {
        $cause = $_.Exception.GetBaseException()
        # 0x80070020: תוכנה אחרת מחזיקה את הקובץ. כל כשל אחר הוא הגנה מכתיבה.
        if ($cause.HResult -ne -2147024864) {
          $s.CanMark = $false
          $s.Stream = New-Object IO.FileStream($s.Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
          return
        }
        if ($try -ge 10) { throw 'הקובץ פתוח כבר בחלון שליחה אחר או בתוכנה אחרת.' }
        Start-Sleep -Milliseconds 200
      }
    }
  }

  # רושם היכן כל דיווח נמצא בקובץ. התוכן עצמו נקרא רק כשמגיע תורו להישלח.
  function Read-ReportIndex {
    $marker = '#' + '__DATA_MARKER__'
    $head = New-Object byte[] 256
    $count = $s.Stream.Read($head, 0, $head.Length)
    $newline = 1
    if ([Array]::IndexOf($head, [byte]13, 0, $count) -ge 0) { $newline = 2 }
    $s.Stream.Position = 0
    $reader = New-Object IO.StreamReader($s.Stream, $utf8, $false, 65536, $true)
    $offset = [long]0
    $inData = $false
    $meta = $null
    $metaStart = [long]0
    while ($null -ne ($line = $reader.ReadLine())) {
      $start = $offset
      $length = $utf8.GetByteCount($line)
      $offset += $length + $newline
      if (-not $inData) {
        $inData = $line -ceq $marker
      } elseif ($null -ne $meta) {
        if ($length -gt 1 -and $line[0] -eq '{') {
          $title = [string]$meta.title
          if (-not $title.Trim()) { $title = [string]$meta.id }
          [void]$s.Items.Add([hashtable]::Synchronized(@{
            Id = [string]$meta.id
            Title = $title
            Detail = [string]$meta.detail
            Endpoint = [string]$meta.endpoint
            Images = [int]$meta.images
            Link = [bool]$meta.link
            LinkProblem = [bool]$meta.linkProblem
            MarkStart = $metaStart
            BodyStart = $start
            BodyLength = $length
            State = if ($wasSent) { 'sent' } else { 'pending' }
            Note = ''
          }))
          if ($wasSent) { $s.Before++ }
        }
        $meta = $null
      } elseif ($length -gt 2 -and ($line[0] -eq '#' -or $line[0] -eq '+') -and $line[1] -eq '{') {
        $wasSent = $line[0] -eq '+'
        $metaStart = $start
        try { $meta = $line.Substring(1) | ConvertFrom-Json } catch {}
      }
    }
    $s.Sent = $s.Before
    $reader.Dispose()
  }
}

$engine = {
  $s = $args[0]
  $ErrorActionPreference = 'Stop'
  $ProgressPreference = 'SilentlyContinue'
  [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

  function Send-Event($type, $index) {
    $item = $s.Items[$index]
    $s.Events.Enqueue(@{ Type = $type; Index = $index; State = $item.State; Note = $item.Note })
  }

  function Get-RootValue($content, $name) {
    try {
      $decoded = $content | ConvertFrom-Json
      if ($content.TrimStart().StartsWith('{') -and $decoded -is [PSCustomObject]) {
        $property = @($decoded.PSObject.Properties | Where-Object { $_.Name -ceq $name })
        if ($property.Count -eq 1) { return ,($property[0].Value) }
      }
    } catch {}
    return $null
  }

  # מדמה את המשך השליחה, כולל ההמתנות למגבלת הקצב של כל יעד.
  function Update-FinishTime {
    $time = $s.Clock.Elapsed.TotalSeconds
    $logs = @{}
    foreach ($item in $s.Items) {
      if ($item.State -ne 'pending' -and $item.State -ne 'sending') { continue }
      if (-not $logs.ContainsKey($item.Endpoint)) {
        $log = New-Object System.Collections.ArrayList
        if ($s.Attempts.ContainsKey($item.Endpoint)) { $log.AddRange($s.Attempts[$item.Endpoint]) }
        $logs[$item.Endpoint] = $log
      }
      $log = $logs[$item.Endpoint]
      if ($log.Count -ge $s.Limit) {
        $time = [Math]::Max($time, $log[$log.Count - $s.Limit] + $s.PauseSeconds)
      }
      [void]$log.Add($time)
      $time += $s.Average
    }
    $s.FinishAt = $time
  }

  function Wait-Until($time, $index) {
    if ($s.Clock.Elapsed.TotalSeconds -ge $time) { return }
    $s.WaitUntil = $time
    Send-Event 'wait' $index
    while (-not $s.Stop -and $s.Clock.Elapsed.TotalSeconds -lt $time) { Start-Sleep -Milliseconds 100 }
    $s.WaitUntil = 0.0
  }

  function Send-Report($item) {
    $body = New-Object byte[] $item.BodyLength
    $s.Stream.Position = $item.BodyStart
    $read = 0
    while ($read -lt $body.Length) {
      $count = $s.Stream.Read($body, $read, $body.Length - $read)
      if ($count -eq 0) { break }
      $read += $count
    }
    if ($read -ne $body.Length -or $body[0] -ne 123 -or $body[$body.Length - 1] -ne 125) {
      return @{ Ok = $false; Status = -1; Note = 'הדיווח בקובץ פגום' }
    }
    try {
      $response = Invoke-WebRequest -Uri $item.Endpoint -Method Post -ContentType 'application/json; charset=utf-8' -Body $body -UseBasicParsing -TimeoutSec 100
    } catch {
      $status = 0
      try { $status = [int]$_.Exception.Response.StatusCode } catch {}
      if ($status -eq 0) { return @{ Ok = $false; Status = 0; Note = 'לא התקבלה תשובה מהשרת' } }
      return @{ Ok = $false; Status = $status; Note = "השרת החזיר שגיאה $status" }
    }
    $status = [int]$response.StatusCode
    if ($status -ne 200) { return @{ Ok = $false; Status = $status; Note = "השרת החזיר שגיאה $status" } }
    if ($item.Link) {
      $ack = Get-RootValue $response.Content 'link_target_supported'
      $supported = ($ack -is [bool]) -and $ack
      if ($supported -and $item.LinkProblem) {
        $ack = Get-RootValue $response.Content 'link_problem_supported'
        $supported = ($ack -is [bool]) -and $ack
      }
      if (-not $supported) {
        return @{ Ok = $false; Status = $status; Note = 'השרת לא אישר תמיכה בהצעות קישור' }
      }
    } else {
      $success = Get-RootValue $response.Content 'success'
      if ($item.Images -gt 0) {
        $images = Get-RootValue $response.Content 'images'
        if (-not (($success -is [bool]) -and $success -and (($images -is [int]) -or ($images -is [long])) -and ($images -ge $item.Images))) {
          return @{ Ok = $false; Status = $status; Note = $s.ImagesNote }
        }
      } elseif (-not (($success -is [bool]) -and $success)) {
        return @{ Ok = $false; Status = $status; Note = 'השרת לא אישר את קבלת הדיווח' }
      }
    }
    return @{ Ok = $true; Status = $status; Note = '' }
  }

  # דיווח שהתקבל מסומן בקובץ בתו אחד, + במקום #, כדי שהפעלה חוזרת תדלג עליו.
  # כתיבת תו במקום אינה משנה את מבנה הקובץ, גם אם המחשב נכבה באמצע.
  function Set-SentMark($item) {
    if (-not $s.CanMark) { return }
    try {
      $s.Stream.Position = $item.MarkStart
      $s.Stream.WriteByte(43)
      $s.Stream.Flush($true)
    } catch { $s.CanMark = $false }
  }

  $unanswered = 0
  $outcome = 'done'
  $left = $s.Items.Count - $s.Sent
  Update-FinishTime
  $nextEstimate = $s.Clock.Elapsed.TotalSeconds + 1
  for ($i = 0; $i -lt $s.Items.Count; $i++) {
    $item = $s.Items[$i]
    if ($item.State -ne 'pending') { continue }
    if (-not $s.Attempts.ContainsKey($item.Endpoint)) {
      $s.Attempts[$item.Endpoint] = New-Object System.Collections.ArrayList
    }
    $log = $s.Attempts[$item.Endpoint]
    $s.Current = $i
    $result = $null
    for ($try = 1; $try -le 3; $try++) {
      if ($log.Count -ge $s.Limit) {
        Wait-Until ($log[$log.Count - $s.Limit] + $s.PauseSeconds) $i
      }
      if ($s.Stop) { break }
      $item.State = 'sending'
      Send-Event 'state' $i
      $started = $s.Clock.Elapsed.TotalSeconds
      [void]$log.Add($started)
      $result = Send-Report $item
      # 429: המכסה נוצלה כבר, למשל בהרצה קודמת של הקובץ. ממתינים ומנסים שוב.
      if ($result.Status -ne 429 -or $try -eq 3) { break }
      $item.State = 'pending'
      Send-Event 'state' $i
      $result = $null
      $s.FinishAt += $s.PauseSeconds
      Wait-Until ($s.Clock.Elapsed.TotalSeconds + $s.PauseSeconds) $i
      if ($s.Stop) { break }
    }
    if ($null -eq $result) { $outcome = 'paused'; break }
    $s.Average = 0.7 * $s.Average + 0.3 * ($s.Clock.Elapsed.TotalSeconds - $started)
    if ($result.Ok) {
      Set-SentMark $item
      $item.Note = ''
      $item.State = 'sent'
      $s.Sent++
    } else {
      $item.Note = $result.Note
      $item.State = 'failed'
      $s.Failed++
    }
    Send-Event 'state' $i
    $left--
    if ($s.Clock.Elapsed.TotalSeconds -ge $nextEstimate) {
      Update-FinishTime
      $nextEstimate = $s.Clock.Elapsed.TotalSeconds + 1
    }
    $unanswered = if ($result.Status -eq 0) { $unanswered + 1 } else { 0 }
    if ($left -eq 0) { break }
    if ($unanswered -ge 2) { $outcome = 'offline'; break }
    if ($s.Stop) { $outcome = 'paused'; break }
  }
  $s.Outcome = $outcome
}

function Start-Sending {
  $s.Stop = $false
  $s.Outcome = ''
  $s.FinishAt = 0.0
  $shell = [PowerShell]::Create()
  [void]$shell.AddScript($library.ToString() + "`n" + $engine.ToString()).AddArgument($s)
  return @{ Shell = $shell; Handle = $shell.BeginInvoke() }
}

# הקובץ נסגר רק אחרי שהשליחה הסתיימה, כי עד אז הדיווחים נקראים ומסומנים בו.
function Close-ReportFile($worker) {
  if ($worker) {
    $s.Stop = $true
    while (-not $worker.Handle.IsCompleted) { Start-Sleep -Milliseconds 50 }
  }
  if ($s.Stream) { $s.Stream.Close() }
  $s.Stream = $null
}

function Get-LeftText($count) {
  if ($count -eq 1) { return 'נותר דיווח אחד.' }
  return "נותרו $count דיווחים."
}

. $library

if ($mode -ne 'window') {
  $total = 0
  $worker = $null
  try {
    Open-ReportFile
    Read-ReportIndex
    $total = $s.Items.Count
    $worker = Start-Sending
    $message = $null
    do {
      $finished = $worker.Handle.IsCompleted
      while ($s.Events.TryDequeue([ref]$message)) {
        $item = $s.Items[$message.Index]
        $number = $message.Index + 1
        $line = $null
        if ($message.Type -eq 'wait') {
          Write-Host "ממתינים לפני דיווח ${number}: __PAUSE_NOTE__"
        } elseif ($message.State -eq 'sending') {
          Write-Host "שולח דיווח $number מתוך $total... ($($item.Title))"
        } elseif ($message.State -eq 'sent') {
          $line = "נשלח: $($item.Id) - $($item.Title)"
        } elseif ($message.State -eq 'failed') {
          $line = "נכשל: $($item.Id) ($($message.Note)) - $($item.Title)"
        }
        if ($line) {
          Write-Host $line
        }
      }
      if (-not $finished) { Start-Sleep -Milliseconds 50 }
    } until ($finished)
    [void]$worker.Shell.EndInvoke($worker.Handle)
  } catch {
    Write-Host $_.Exception.GetBaseException().Message
  } finally {
    Close-ReportFile $worker
  }
  $left = @($s.Items | Where-Object { $_.State -ne 'sent' }).Count
  Write-Host ''
  if ($s.Before) { Write-Host "נשלחו בהפעלה קודמת: $($s.Before)" }
  Write-Host "נשלחו בהצלחה: $($s.Sent - $s.Before)"
  Write-Host "נכשלו: $($s.Failed)"
  Write-Host "נותרו: $left"
  Write-Host '__RERUN_NOTE__'
  if ($env:OTZARIA_REPORTS_HOLD) { [void](Read-Host 'לסגירה יש ללחוץ Enter') }
  if ($left -gt 0 -or $s.Outcome -ne 'done') { exit 1 }
  exit 0
}

$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="__WINDOW_TITLE__" Width="568" Height="648"
        Background="#FFF8F2"
        ResizeMode="CanMinimize" WindowStartupLocation="CenterScreen"
        FlowDirection="RightToLeft" FontFamily="Segoe UI" FontSize="14"
        Foreground="#201B13" UseLayoutRounding="True" SnapsToDevicePixels="True"
        TextOptions.TextFormattingMode="Display">
  <!-- מסגרת של Windows, עם צל ופינות עגולות. AllowsTransparency מאט את הפתיחה. -->
  <WindowChrome.WindowChrome>
    <WindowChrome CaptionHeight="60" GlassFrameThickness="0,0,0,1" ResizeBorderThickness="0" UseAeroCaptionButtons="False"/>
  </WindowChrome.WindowChrome>
  <Window.TaskbarItemInfo><TaskbarItemInfo/></Window.TaskbarItemInfo>
  <Window.Resources>
    <SolidColorBrush x:Key="Primary" Color="#805610"/>
    <SolidColorBrush x:Key="Muted" Color="#6B5E4F"/>
    <SolidColorBrush x:Key="Line" Color="#E6D8C6"/>
    <SolidColorBrush x:Key="Good" Color="#2E7D32"/>
    <SolidColorBrush x:Key="Bad" Color="#BA1A1A"/>
    <LinearGradientBrush x:Key="Gold" StartPoint="0,0" EndPoint="1,1">
      <GradientStop Color="#F0CB6B" Offset="0"/>
      <GradientStop Color="#B07D1C" Offset="0.55"/>
      <GradientStop Color="#DDB04A" Offset="1"/>
    </LinearGradientBrush>
    <DrawingImage x:Key="Logo">
      <DrawingImage.Drawing>
        <DrawingGroup>
          <GeometryDrawing Geometry="M4,15 V54 H25 Q32,61 39,54 H60 V15">
            <GeometryDrawing.Pen><Pen Brush="{StaticResource Gold}" Thickness="4" LineJoin="Round"/></GeometryDrawing.Pen>
          </GeometryDrawing>
          <GeometryDrawing Brush="#FFFDF7" Geometry="M32,13 C26,6 17,6 9,8 V47 C17,45 26,46 32,52 C38,46 47,45 55,47 V8 C47,6 38,6 32,13 Z">
            <GeometryDrawing.Pen><Pen Brush="{StaticResource Gold}" Thickness="4" LineJoin="Round"/></GeometryDrawing.Pen>
          </GeometryDrawing>
          <GeometryDrawing Geometry="M23,19 H17 V39 H23 M41,19 H47 V39 H41 M26,28 H38 M26,33 H38 M26,38 H38">
            <GeometryDrawing.Pen><Pen Brush="{StaticResource Gold}" Thickness="2.6"/></GeometryDrawing.Pen>
          </GeometryDrawing>
          <GeometryDrawing Brush="{StaticResource Gold}" Geometry="M27,18 H37 V24 H27 Z"/>
        </DrawingGroup>
      </DrawingImage.Drawing>
    </DrawingImage>

    <Style x:Key="ButtonBase" TargetType="Button">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Height" Value="40"/>
      <Setter Property="Padding" Value="24,0"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Grid>
              <Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                      BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="8"/>
              <Border x:Name="Over" Background="{TemplateBinding Foreground}" CornerRadius="8" Opacity="0"/>
              <ContentPresenter Margin="{TemplateBinding Padding}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Over" Property="Opacity" Value="0.10"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="Over" Property="Opacity" Value="0.18"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="FilledButton" TargetType="Button" BasedOn="{StaticResource ButtonBase}">
      <Setter Property="Background" Value="{StaticResource Primary}"/>
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="BorderThickness" Value="0"/>
    </Style>
    <Style x:Key="OutlinedButton" TargetType="Button" BasedOn="{StaticResource ButtonBase}">
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Foreground" Value="{StaticResource Primary}"/>
      <Setter Property="BorderBrush" Value="#C9B08C"/>
      <Setter Property="BorderThickness" Value="1"/>
    </Style>
    <Style x:Key="CaptionButton" TargetType="Button" BasedOn="{StaticResource ButtonBase}">
      <Setter Property="WindowChrome.IsHitTestVisibleInChrome" Value="True"/>
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Foreground" Value="{StaticResource Muted}"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Width" Value="36"/>
      <Setter Property="Height" Value="32"/>
      <Setter Property="Padding" Value="0"/>
      <Setter Property="FontFamily" Value="Segoe MDL2 Assets"/>
      <Setter Property="FontWeight" Value="Normal"/>
      <Setter Property="FontSize" Value="11"/>
    </Style>

    <Style x:Key="ShinyBar" TargetType="ProgressBar">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ProgressBar">
            <Grid>
              <Border x:Name="PART_Track" Background="#EFE2D0" CornerRadius="7"/>
              <Grid x:Name="PART_Indicator" HorizontalAlignment="Left">
                <Border x:Name="Fill" CornerRadius="7">
                  <Border.Background>
                    <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                      <GradientStop Color="#805610" Offset="0"/>
                      <GradientStop Color="#C48A22" Offset="0.7"/>
                      <GradientStop Color="#EBC15A" Offset="1"/>
                    </LinearGradientBrush>
                  </Border.Background>
                </Border>
                <Border CornerRadius="7">
                  <Border.Background>
                    <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
                      <GradientStop Color="#66FFFFFF" Offset="0"/>
                      <GradientStop Color="#00FFFFFF" Offset="0.55"/>
                    </LinearGradientBrush>
                  </Border.Background>
                </Border>
                <Border x:Name="Shine" CornerRadius="7">
                  <Border.Background>
                    <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                      <LinearGradientBrush.RelativeTransform><TranslateTransform X="-1"/></LinearGradientBrush.RelativeTransform>
                      <GradientStop Color="#00FFFFFF" Offset="0.3"/>
                      <GradientStop Color="#B3FFFFFF" Offset="0.5"/>
                      <GradientStop Color="#00FFFFFF" Offset="0.7"/>
                    </LinearGradientBrush>
                  </Border.Background>
                </Border>
              </Grid>
            </Grid>
            <ControlTemplate.Triggers>
              <EventTrigger RoutedEvent="FrameworkElement.Loaded">
                <BeginStoryboard>
                  <Storyboard RepeatBehavior="Forever" Timeline.DesiredFrameRate="30">
                    <DoubleAnimation Storyboard.TargetName="Shine"
                      Storyboard.TargetProperty="(Border.Background).(Brush.RelativeTransform).(TranslateTransform.X)"
                      From="-1" To="1" Duration="0:0:1.8"/>
                  </Storyboard>
                </BeginStoryboard>
              </EventTrigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Shine" Property="Visibility" Value="Collapsed"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="10"/>
      <Setter Property="MinWidth" Value="10"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Track x:Name="PART_Track" IsDirectionReversed="True">
              <Track.Thumb>
                <Thumb>
                  <Thumb.Template>
                    <ControlTemplate TargetType="Thumb">
                      <Border Background="#C9B08C" CornerRadius="3" Margin="2,0"/>
                    </ControlTemplate>
                  </Thumb.Template>
                </Thumb>
              </Track.Thumb>
            </Track>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="Row" TargetType="ListBoxItem">
      <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
      <Setter Property="Focusable" Value="False"/>
      <Setter Property="AutomationProperties.Name" Value="{Binding Summary}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ListBoxItem"><ContentPresenter/></ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <DataTemplate x:Key="ReportRow">
      <Border x:Name="Frame" Padding="12,9" CornerRadius="8" Margin="0,0,6,2" ToolTip="{Binding Id}">
        <Grid>
          <Grid.ColumnDefinitions>
            <ColumnDefinition Width="34"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/>
          </Grid.ColumnDefinitions>
          <Ellipse x:Name="Dot" Width="22" Height="22" HorizontalAlignment="Left" Fill="Transparent" Stroke="#D3C4B4" StrokeThickness="1.5" RenderTransformOrigin="0.5,0.5">
            <Ellipse.RenderTransform><RotateTransform/></Ellipse.RenderTransform>
          </Ellipse>
          <TextBlock x:Name="Mark" Width="22" HorizontalAlignment="Left" VerticalAlignment="Center" TextAlignment="Center"
                     FontFamily="Segoe MDL2 Assets" FontSize="11" Foreground="White"/>
          <StackPanel Grid.Column="1" VerticalAlignment="Center">
            <TextBlock x:Name="Name" Text="{Binding Title}" TextTrimming="CharacterEllipsis" FontWeight="SemiBold"/>
            <TextBlock x:Name="Detail" Text="{Binding Detail}" TextTrimming="CharacterEllipsis" FontSize="12" Foreground="{StaticResource Muted}"/>
            <TextBlock x:Name="Note" Text="{Binding Note}" TextWrapping="Wrap" FontSize="12" Foreground="{StaticResource Bad}"/>
          </StackPanel>
          <TextBlock x:Name="Status" Grid.Column="2" Text="{Binding Status}" Margin="12,0,0,0" VerticalAlignment="Center" FontSize="12" Foreground="{StaticResource Muted}"/>
        </Grid>
      </Border>
      <DataTemplate.Triggers>
        <DataTrigger Binding="{Binding Detail}" Value=""><Setter TargetName="Detail" Property="Visibility" Value="Collapsed"/></DataTrigger>
        <DataTrigger Binding="{Binding Note}" Value=""><Setter TargetName="Note" Property="Visibility" Value="Collapsed"/></DataTrigger>
        <DataTrigger Binding="{Binding State}" Value="sending">
          <Setter TargetName="Frame" Property="Background" Value="#FFEBD0"/>
          <Setter TargetName="Dot" Property="Stroke" Value="{StaticResource Primary}"/>
          <Setter TargetName="Dot" Property="StrokeThickness" Value="3"/>
          <Setter TargetName="Dot" Property="StrokeDashArray" Value="12 7"/>
          <Setter TargetName="Status" Property="Foreground" Value="{StaticResource Primary}"/>
          <DataTrigger.EnterActions>
            <BeginStoryboard>
              <Storyboard RepeatBehavior="Forever">
                <DoubleAnimation Storyboard.TargetName="Dot" Storyboard.TargetProperty="(UIElement.RenderTransform).(RotateTransform.Angle)" From="360" To="0" Duration="0:0:1"/>
              </Storyboard>
            </BeginStoryboard>
          </DataTrigger.EnterActions>
        </DataTrigger>
        <DataTrigger Binding="{Binding State}" Value="sent">
          <Setter TargetName="Dot" Property="Fill" Value="{StaticResource Good}"/>
          <Setter TargetName="Dot" Property="Stroke" Value="{StaticResource Good}"/>
          <Setter TargetName="Mark" Property="Text" Value="&#xE73E;"/>
          <Setter TargetName="Status" Property="Foreground" Value="{StaticResource Good}"/>
        </DataTrigger>
        <DataTrigger Binding="{Binding State}" Value="failed">
          <Setter TargetName="Dot" Property="Fill" Value="{StaticResource Bad}"/>
          <Setter TargetName="Dot" Property="Stroke" Value="{StaticResource Bad}"/>
          <Setter TargetName="Mark" Property="Text" Value="&#xE711;"/>
          <Setter TargetName="Status" Property="Foreground" Value="{StaticResource Bad}"/>
        </DataTrigger>
      </DataTemplate.Triggers>
    </DataTemplate>
  </Window.Resources>

  <DockPanel Background="#FFF8F2">
    <Border DockPanel.Dock="Top" Background="#F8EAD7" Padding="16,10,10,10">
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Top">
          <Button x:Name="Minimize" Style="{StaticResource CaptionButton}" Content="&#xE921;" ToolTip="מזעור" AutomationProperties.Name="מזעור"/>
          <Button x:Name="CloseMark" Style="{StaticResource CaptionButton}" Content="&#xE8BB;" ToolTip="סגירה" AutomationProperties.Name="סגירה"/>
        </StackPanel>
        <Image Source="{StaticResource Logo}" Width="40" Height="40" Margin="0,0,12,0"/>
        <StackPanel VerticalAlignment="Center">
          <TextBlock Text="אוצריא" FontSize="18" FontWeight="Bold" Foreground="{StaticResource Primary}"/>
          <TextBlock Text="שליחת דיווחים שמורים" FontSize="12" Foreground="{StaticResource Muted}"/>
        </StackPanel>
      </DockPanel>
    </Border>

    <DockPanel DockPanel.Dock="Bottom" Margin="24,12,24,20">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="Secondary" Style="{StaticResource OutlinedButton}" Content="סגור" Margin="0,0,8,0" Visibility="Collapsed"/>
        <Button x:Name="Primary" Style="{StaticResource FilledButton}" Content="השהה" MinWidth="112" IsEnabled="False"/>
      </StackPanel>
      <TextBlock x:Name="Footer" VerticalAlignment="Center" TextWrapping="Wrap" FontSize="12" Margin="0,0,16,0" Foreground="{StaticResource Muted}"/>
    </DockPanel>

    <StackPanel DockPanel.Dock="Top" Margin="24,20,24,14">
      <DockPanel>
        <TextBlock x:Name="Percent" FlowDirection="LeftToRight" DockPanel.Dock="Right" FontSize="34" FontWeight="Light" Foreground="{StaticResource Primary}" VerticalAlignment="Center" Margin="16,0,0,0"/>
        <StackPanel VerticalAlignment="Center">
          <TextBlock x:Name="Headline" Text="קורא את הדיווחים" FontSize="20" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
          <TextBlock x:Name="Subline" MinHeight="38" Margin="0,3,0,0" TextWrapping="Wrap" Foreground="{StaticResource Muted}"/>
        </StackPanel>
      </DockPanel>
      <ProgressBar x:Name="Progress" Style="{StaticResource ShinyBar}" Height="14" Minimum="0" Maximum="100" Margin="0,10,0,12" AutomationProperties.Name="התקדמות השליחה"/>
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
          <TextBlock x:Name="SentCount" FontWeight="SemiBold" Foreground="{StaticResource Good}"/>
          <TextBlock x:Name="LeftCount" Margin="16,0,0,0" Foreground="{StaticResource Muted}"/>
          <TextBlock x:Name="FailedCount" Margin="16,0,0,0" FontWeight="SemiBold" Foreground="{StaticResource Bad}"/>
        </StackPanel>
        <TextBlock x:Name="Estimate" FontWeight="SemiBold" Foreground="{StaticResource Primary}"/>
      </DockPanel>
    </StackPanel>

    <Border Margin="24,0" Padding="6,6,2,6" Background="White" BorderBrush="{StaticResource Line}" BorderThickness="1" CornerRadius="8">
      <ListBox x:Name="Reports" Background="Transparent" BorderThickness="0" Padding="0"
               ItemTemplate="{StaticResource ReportRow}" ItemContainerStyle="{StaticResource Row}"
               ScrollViewer.HorizontalScrollBarVisibility="Disabled" ScrollViewer.CanContentScroll="True"
               VirtualizingStackPanel.ScrollUnit="Pixel" AutomationProperties.Name="הדיווחים"/>
    </Border>
  </DockPanel>
</Window>
'@

function New-Row($item) {
  $status = switch ($item.State) {
    'sending' { 'שולח...' }
    'sent' { 'נשלח' }
    'failed' { 'לא נשלח' }
    default { 'ממתין' }
  }
  return [PSCustomObject]@{
    Id = $item.Id
    Title = $item.Title
    Detail = $item.Detail
    Note = $item.Note
    State = $item.State
    Status = $status
    Summary = "$($item.Title), $status"
  }
}

function Format-Remaining($seconds) {
  if ($seconds -lt 8) { return 'עוד רגע מסיימים' }
  if ($seconds -lt 50) { return "עוד כ-$([int][Math]::Ceiling($seconds / 10) * 10) שניות" }
  $minutes = [int][Math]::Ceiling($seconds / 60)
  if ($minutes -eq 1) { return 'עוד כדקה' }
  if ($minutes -eq 60) { return 'עוד כשעה' }
  if ($minutes -gt 60) { return 'עוד כ-{0}:{1:00} שעות' -f [int][Math]::Floor($minutes / 60), ($minutes % 60) }
  return "עוד כ-$minutes דקות"
}

function Set-Phase($phase, $headline, $subline) {
  $ui.Phase = $phase
  $ui.Headline.Text = $headline
  $ui.Subline.Text = $subline
}

function Set-Buttons($primary, $showClose) {
  $ui.Primary.Content = $primary
  $ui.Primary.IsEnabled = $true
  $ui.Secondary.Visibility = if ($showClose) { 'Visible' } else { 'Collapsed' }
}

function Set-Progress {
  $total = $s.Items.Count
  $value = if ($total) { 100.0 * $s.Sent / $total } else { 100.0 }
  if ($value -ne $ui.Value) {
    $ui.Value = $value
    $animation = New-Object Windows.Media.Animation.DoubleAnimation($value, (New-Object Windows.Duration([TimeSpan]::FromMilliseconds(600))))
    $animation.EasingFunction = New-Object Windows.Media.Animation.CubicEase
    $ui.Progress.BeginAnimation([Windows.Controls.Primitives.RangeBase]::ValueProperty, $animation)
    $ui.Window.TaskbarItemInfo.ProgressValue = $value / 100
  }
  $ui.Percent.Text = "$([int][Math]::Floor($value))%"
  $ui.SentCount.Text = "נשלחו $($s.Sent)"
  $ui.LeftCount.Text = "ממתינים $($total - $s.Sent - $s.Failed)"
  $ui.FailedCount.Text = if ($s.Failed) { "לא נשלחו $($s.Failed)" } else { '' }
  $ui.Footer.Text = if ($ui.Phase -ne 'running') { '' }
    elseif ($s.CanMark) { 'אפשר לעצור בכל רגע. בהפעלה הבאה של הקובץ השליחה תמשיך מאותו מקום.' }
    else { 'אפשר להשהות ולהמשיך מאותו מקום, כל עוד החלון פתוח.' }
}

function Start-WindowSending {
  for ($i = 0; $i -lt $s.Items.Count; $i++) {
    $item = $s.Items[$i]
    if ($item.State -eq 'failed' -or $item.State -eq 'sending') {
      $item.State = 'pending'
      $item.Note = ''
      $ui.Rows[$i] = New-Row $item
    }
  }
  $s.Failed = 0
  $ui.Progress.IsEnabled = $true
  $ui.Window.TaskbarItemInfo.ProgressState = 'Normal'
  Set-Phase 'running' 'מתחילים בשליחה' ''
  Set-Buttons 'השהה' $false
  $ui.Worker = Start-Sending
}

function Complete-Sending {
  $problem = ''
  try { [void]$ui.Worker.Shell.EndInvoke($ui.Worker.Handle) } catch { $problem = $_.Exception.GetBaseException().Message }
  $ui.Worker.Shell.Dispose()
  $ui.Worker = $null
  $ui.Estimate.Text = ''
  $ui.Progress.IsEnabled = $false
  if ($ui.Closing) { $ui.Window.Close(); return }
  $failed = $ui.Rows | Where-Object { $_.State -eq 'failed' } | Select-Object -First 1
  if ($failed) { $ui.Reports.ScrollIntoView($failed) }
  $left = Get-LeftText ($s.Items.Count - $s.Sent)
  $ui.Window.TaskbarItemInfo.ProgressState = 'Paused'
  if ($problem) {
    Set-Phase 'stopped' 'השליחה נעצרה' $problem
    Set-Buttons 'המשך' $true
  } elseif ($s.Outcome -eq 'paused') {
    $next = if ($s.CanMark) { 'אפשר להמשיך עכשיו, או לסגור ולהפעיל את הקובץ שוב אחר כך.' } else { 'כדי להמשיך מאותו מקום, יש להשאיר את החלון פתוח.' }
    Set-Phase 'stopped' 'השליחה מושהית' "$left $next"
    Set-Buttons 'המשך' $true
  } elseif ($s.Outcome -eq 'offline') {
    Set-Phase 'stopped' 'אין תשובה מהשרת' "$left כדאי לבדוק את החיבור לאינטרנט וללחוץ על המשך, או להפעיל את הקובץ שוב אחר כך."
    Set-Buttons 'המשך' $true
  } elseif ($s.Failed -gt 0) {
    $ui.Window.TaskbarItemInfo.ProgressState = 'Error'
    $next = if ($s.CanMark) { 'מה שכבר נשלח לא יישלח שוב.' } else { 'דיווח שכבר נשלח לא יירשם פעמיים.' }
    Set-Phase 'stopped' "נשלחו $($s.Sent) מתוך $($s.Items.Count)" "$left אפשר לנסות שוב עכשיו, או להפעיל את הקובץ שוב אחר כך. $next"
    Set-Buttons 'נסה שוב' $true
  } else {
    $ui.Window.TaskbarItemInfo.ProgressState = 'None'
    Close-ReportFile
    Set-Phase 'finished' 'כל הדיווחים נשלחו' 'תודה! אין עוד צורך בקובץ.'
    Set-Buttons 'סגור' $false
  }
}

function Update-Window {
  $message = $null
  while ($s.Events.TryDequeue([ref]$message)) {
    $ui.Rows[$message.Index] = New-Row $s.Items[$message.Index]
    if ($message.State -eq 'sending' -and -not $ui.Reports.IsMouseOver) {
      $ui.Reports.ScrollIntoView($ui.Rows[$message.Index])
    }
  }
  Set-Progress
  if ($null -eq $ui.Worker) { return }
  if ($ui.Worker.Handle.IsCompleted -and $s.Events.IsEmpty) { Complete-Sending; return }
  $now = $s.Clock.Elapsed.TotalSeconds
  if ($ui.Phase -eq 'running' -and $s.Current -ge 0) {
    if ($s.WaitUntil -gt 0) {
      $wait = [int][Math]::Max(1, [Math]::Ceiling($s.WaitUntil - $now))
      Set-Phase 'running' 'הפסקה קצרה' "השרת מקבל עד $($s.Limit) דיווחים בדקה מכל סוג. השליחה תמשיך מעצמה בעוד $wait שניות."
    } else {
      Set-Phase 'running' "שולח דיווח $($s.Current + 1) מתוך $($s.Items.Count)" $s.Items[$s.Current].Title
    }
    if ($s.FinishAt -le 0) {
      $ui.Estimate.Text = ''
      return
    }
    $remaining = [Math]::Max(0, $s.FinishAt - $now)
    $text = Format-Remaining $remaining
    if ($remaining -ge 50) { $text += " (סיום בערך ב-$([DateTime]::Now.AddSeconds($remaining).ToString('HH:mm')))" }
    $ui.Estimate.Text = $text
  }
}

function Set-WindowIcon {
  $visual = New-Object Windows.Media.DrawingVisual
  $context = $visual.RenderOpen()
  $context.DrawImage($ui.Window.FindResource('Logo'), (New-Object Windows.Rect(0, 0, 64, 64)))
  $context.Close()
  $bitmap = New-Object Windows.Media.Imaging.RenderTargetBitmap(64, 64, 96, 96, [Windows.Media.PixelFormats]::Pbgra32)
  $bitmap.Render($visual)
  $ui.Window.Icon = [Windows.Media.Imaging.BitmapFrame]::Create($bitmap)
}

function Request-Stop {
  $s.Stop = $true
  $ui.Primary.IsEnabled = $false
  $ui.Estimate.Text = ''
  $next = if ($ui.Closing) { ' החלון ייסגר מעצמו.' } else { '' }
  Set-Phase 'stopping' 'עוצרים' "מסיימים את הדיווח שכבר בדרך לשרת.$next"
}

$ui = @{ Phase = ''; Value = -1; Worker = $null; Closing = $false; Shown = $false }
try {
  Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
  # בלי זהות משלו החלון מופיע בשורת המשימות עם הסמל של PowerShell. המתודה של
  # WPF חוסכת הידור של C#, שמאט את הפתיחה.
  try {
    $native = [Windows.Window].Assembly.GetType('Standard.NativeMethods')
    [void]$native.GetMethod('SetCurrentProcessExplicitAppUserModelID', [Reflection.BindingFlags]'Static, NonPublic, Public').Invoke($null, @('Otzaria.ReportSender'))
  } catch {}
  $ui.Window = [Windows.Markup.XamlReader]::Parse($xaml)
  Set-WindowIcon
  foreach ($name in 'Minimize', 'CloseMark', 'Primary', 'Secondary', 'Footer', 'Percent', 'Headline', 'Subline', 'Progress', 'SentCount', 'LeftCount', 'FailedCount', 'Estimate', 'Reports') {
    $ui[$name] = $ui.Window.FindName($name)
  }
  $ui.Window.Height = [Math]::Min($ui.Window.Height, [Windows.SystemParameters]::WorkArea.Height)

  $ui.Rows = New-Object 'System.Collections.ObjectModel.ObservableCollection[object]'
  $ui.Reports.ItemsSource = $ui.Rows
  $ui.Timer = New-Object Windows.Threading.DispatcherTimer
  $ui.Timer.Interval = [TimeSpan]::FromMilliseconds(150)
  $ui.Timer.Add_Tick({ Update-Window })

  $ui.Minimize.Add_Click({ $ui.Window.WindowState = 'Minimized' })
  $ui.CloseMark.Add_Click({ $ui.Window.Close() })
  $ui.Secondary.Add_Click({ $ui.Window.Close() })
  $ui.Primary.Add_Click({
    if ($ui.Phase -eq 'running') { Request-Stop }
    elseif ($ui.Phase -eq 'stopped') { Start-WindowSending }
    elseif ($ui.Phase -eq 'finished') { $ui.Window.Close() }
  })
  # סגירה באמצע, גם חוזרת, ממתינה לסיום הדיווח הנוכחי.
  $ui.Window.Add_Closing({
    param($source, $closing)
    if ($null -ne $ui.Worker) {
      $closing.Cancel = $true
      $ui.Closing = $true
      Request-Stop
    }
  })
  $ui.Window.Add_ContentRendered({
    $ui.Shown = $true
    # התהליך מתחיל מוסתר, ולכן בלי זה החלון עלול להיפתח מאחורי חלונות אחרים.
    $ui.Window.Topmost = $true
    [void]$ui.Window.Activate()
    $ui.Window.Topmost = $false
    try {
      Open-ReportFile
      Read-ReportIndex
    } catch {
      Close-ReportFile
      Set-Phase 'finished' 'אי אפשר לקרוא את הקובץ' $_.Exception.GetBaseException().Message
      Set-Buttons 'סגור' $false
      return
    }
    foreach ($item in $s.Items) { $ui.Rows.Add((New-Row $item)) }
    Set-Progress
    if ($s.Sent -eq $s.Items.Count) {
      Close-ReportFile
      $ui.Progress.IsEnabled = $false
      if ($s.Sent) {
        Set-Phase 'finished' 'כל הדיווחים כבר נשלחו' 'הם נשלחו בהפעלה קודמת, ואין עוד צורך בקובץ.'
      } else {
        Set-Phase 'finished' 'אין דיווחים לשליחה' 'לא נמצאו דיווחים בקובץ הזה.'
      }
      Set-Buttons 'סגור' $false
      return
    }
    if ($s.Before) {
      $ui.Reports.ScrollIntoView(($ui.Rows | Where-Object { $_.State -eq 'pending' } | Select-Object -First 1))
    }
    Start-WindowSending
    $ui.Timer.Start()
  })
  [void]$ui.Window.ShowDialog()
} catch {
  # בלי WPF השליחה עוברת למסוף גלוי, ולא נעלמת עם החלון המוסתר.
  if (-not $ui.Shown) {
    $env:OTZARIA_REPORTS_MODE = 'console'
    $env:OTZARIA_REPORTS_HOLD = '1'
    $env:OTZARIA_REPORTS_STYLE = ''
    # הנתיב מגיע מהסביבה, כך שתווים מיוחדים בשם התיקייה לא נשברים.
    Start-Process -FilePath $env:ComSpec -ArgumentList '/d /v:off /c ""%OTZARIA_REPORTS_FILE%""'
  }
}
Close-ReportFile $ui.Worker
[Environment]::Exit([int]($s.Sent -lt $s.Items.Count))''';
