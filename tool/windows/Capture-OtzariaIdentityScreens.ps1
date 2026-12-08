<#
.SYNOPSIS
  Screenshots the Windows shell views of an Otzaria file: Properties > Details, Properties >
  Digital Signatures, and the Apps & features list.

.DESCRIPTION
  Best effort, for CI evidence next to the machine-checked report (Get-OtzariaFileProperties.ps1):
  the shell dialogs need an interactive desktop, so a failed capture is a warning, never an error.
  Also writes the uninstall-registry entry of the installed app as JSON, which is what Apps & features
  displays and is checked deterministically.
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string[]]$File,
  [Parameter(Mandatory)][string]$OutDir,
  [string]$UninstallNamePattern = 'Otzaria'
)
$ErrorActionPreference = 'Continue'
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

Add-Type -AssemblyName System.Drawing
Add-Type @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class OtzShell {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
  [DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern bool SHObjectProperties(IntPtr hwnd, uint type, string obj, string page);
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc p, IntPtr l);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  public static string Titles() { var r = new System.Collections.Generic.List<string>(); EnumWindows((h, l) => { if (IsWindowVisible(h)) { var c = new StringBuilder(64); GetClassName(h, c, 64); var t = new StringBuilder(256); GetWindowText(h, t, 256); if (t.Length > 0) r.Add(c + ":" + t); } return true; }, IntPtr.Zero); return string.Join(" / ", r); }
  public static IntPtr FindDialog(string needle) {
    IntPtr found = IntPtr.Zero;
    EnumWindows((h, l) => { if (IsWindowVisible(h)) { var c = new StringBuilder(64); GetClassName(h, c, 64); var t = new StringBuilder(512); GetWindowText(h, t, 512); if (c.ToString() == "#32770" && t.ToString().IndexOf(needle, StringComparison.OrdinalIgnoreCase) >= 0) { found = h; return false; } } return true; }, IntPtr.Zero);
    return found;
  }
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
}
'@

function Save-Region([int]$x, [int]$y, [int]$w, [int]$h, [string]$path) {
  $bmp = New-Object System.Drawing.Bitmap $w, $h
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.CopyFromScreen($x, $y, 0, 0, $bmp.Size)
  $g.Dispose(); $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
}

function Save-PropertiesPage([string]$file, [string]$page, [string]$out) {
  $name = [IO.Path]::GetFileName($file)
  $ok = [OtzShell]::SHObjectProperties([IntPtr]::Zero, 2, $file, $page)
  Write-Host "SHObjectProperties($name, $page) returned $ok"
  $hwnd = [IntPtr]::Zero
  for ($i = 0; $i -lt 60 -and $hwnd -eq [IntPtr]::Zero; $i++) {
    Start-Sleep -Milliseconds 500
    $hwnd = [OtzShell]::FindDialog($name)
  }
  if ($hwnd -eq [IntPtr]::Zero) {
    Write-Warning "No Properties window for $name ($page); visible windows: $([OtzShell]::Titles())"
    return
  }
  [void][OtzShell]::SetForegroundWindow($hwnd)
  Start-Sleep -Seconds 1
  $r = New-Object OtzShell+RECT
  [void][OtzShell]::GetWindowRect($hwnd, [ref]$r)
  Save-Region $r.Left $r.Top ($r.Right - $r.Left) ($r.Bottom - $r.Top) $out
  [void][OtzShell]::SendMessage($hwnd, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)
  Write-Host "Captured $out"
}

foreach ($f in $File) {
  try {
    $f = (Resolve-Path -LiteralPath $f).Path
    $base = [IO.Path]::GetFileNameWithoutExtension($f)
    Save-PropertiesPage $f 'Details' (Join-Path $OutDir "$base-details.png")
    Save-PropertiesPage $f 'Digital Signatures' (Join-Path $OutDir "$base-signatures.png")
  } catch { Write-Warning "Capture failed for ${f}: $($_.Exception.Message)" }
}

$keys = @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*')
$entries = Get-ItemProperty -Path $keys -ErrorAction SilentlyContinue |
  Where-Object { $_.DisplayName -match $UninstallNamePattern } |
  Select-Object PSChildName, DisplayName, DisplayVersion, Publisher, URLInfoAbout, HelpLink, InstallLocation, DisplayIcon, UninstallString
$json = $entries | ConvertTo-Json -Depth 3
Write-Host "Uninstall entry: $json"
$json | Set-Content -Path (Join-Path $OutDir 'installed-apps-entry.json') -Encoding UTF8

try {
  Start-Process 'ms-settings:appsfeatures'
  Start-Sleep -Seconds 6
  Add-Type -AssemblyName System.Windows.Forms
  $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  Save-Region $b.X $b.Y $b.Width $b.Height (Join-Path $OutDir 'apps-and-features.png')
  Get-Process SystemSettings -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
} catch { Write-Warning "Apps & features capture failed: $($_.Exception.Message)" }

try {
  Start-Process control.exe -ArgumentList 'appwiz.cpl'
  Start-Sleep -Seconds 6
  $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  Save-Region $b.X $b.Y $b.Width $b.Height (Join-Path $OutDir 'programs-and-features.png')
  Get-Process control, rundll32 -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
} catch { Write-Warning "Programs and Features capture failed: $($_.Exception.Message)" }
