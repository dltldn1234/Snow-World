# Starts the app on a real Windows desktop, clicks through it and takes pictures.
param([string]$App, [string]$Out)
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force $Out | Out-Null
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class Desk {
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] public static extern void mouse_event(uint flags, int x, int y, uint data, UIntPtr extra);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindow(string type, string title);
    [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr window, int x, int y, int w, int h, bool paint);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr window, int how);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr window, uint message, IntPtr w, IntPtr l);
}
'@
[Desk]::SetProcessDPIAware() | Out-Null
$screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
Write-Host "Screen: $screen"

function Save-Picture($name) {
    $picture = New-Object System.Drawing.Bitmap $screen.Width, $screen.Height
    $graphics = [System.Drawing.Graphics]::FromImage($picture)
    $graphics.CopyFromScreen(0, 0, 0, 0, $picture.Size)
    $picture.Save((Join-Path $Out "$name.png"))
    $graphics.Dispose(); $picture.Dispose()
}
function Click($x, $y) {
    [Desk]::SetCursorPos($x, $y) | Out-Null
    Start-Sleep -Milliseconds 400
    [Desk]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 80
    [Desk]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero)
}

# A character, as if the user had added one.
$folder = Join-Path $env:APPDATA 'Snow World\Characters'
New-Item -ItemType Directory -Force $folder | Out-Null
$face = New-Object System.Drawing.Bitmap 160, 200
$graphics = [System.Drawing.Graphics]::FromImage($face)
$graphics.SmoothingMode = 'AntiAlias'
$graphics.FillEllipse([System.Drawing.Brushes]::Gold, 10, 20, 140, 175)
$graphics.FillEllipse([System.Drawing.Brushes]::Black, 50, 80, 14, 20)
$graphics.FillEllipse([System.Drawing.Brushes]::Black, 96, 80, 14, 20)
$graphics.FillPie([System.Drawing.Brushes]::Tomato, 55, 105, 50, 40, 0, 180)
$face.Save((Join-Path $folder 'test.png'))
'[{"id":"test","height":96}]' | Set-Content -Encoding ascii (Join-Path $folder 'characters.json')

(New-Object -ComObject Shell.Application).MinimizeAll()
Start-Process notepad
Start-Sleep 4
$notepad = (Get-Process notepad | Where-Object MainWindowHandle -ne 0 | Select-Object -First 1).MainWindowHandle
[Desk]::MoveWindow($notepad, [int]($screen.Width * 0.45), [int]($screen.Height * 0.4), [int]($screen.Width * 0.4), [int]($screen.Height * 0.35), $true) | Out-Null

$process = Start-Process $App -ArgumentList '--demo' -PassThru
Start-Sleep 5; Save-Picture '1-snow'
Start-Sleep 4; Save-Picture '2-santa'
$before = $process.TotalProcessorTime; Start-Sleep 5; $process.Refresh()
$seconds = ($process.TotalProcessorTime - $before).TotalSeconds
Write-Host ("Processor: {0:P0} of one core, memory: {1:N0} MB" -f ($seconds / 5), ($process.WorkingSet64 / 1MB))

Click 8 ([int]($screen.Height / 2))
Start-Sleep 1; Save-Picture '3-panel'
Click 100 ([int]($screen.Height / 2 - 95 + 78))
Start-Sleep 2; Save-Picture '4-characters'
$characters = [Desk]::FindWindow('SnowWorldCharacters', [NullString]::Value)
if ($characters -eq [IntPtr]::Zero) { throw 'The panel did not open the characters window.' }
[Desk]::PostMessage($characters, 0x10, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null

# Starting it again opens the settings of the one that runs.
$second = Start-Process $App -PassThru
if (-not $second.WaitForExit(5000)) { throw 'A second copy kept running.' }
Start-Sleep 2; Save-Picture '5-settings'
$settings = [Desk]::FindWindow('SnowWorldSettings', [NullString]::Value)
if ($settings -eq [IntPtr]::Zero) { throw 'The settings window did not open.' }
[Desk]::PostMessage($settings, 0x10, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null

[Desk]::ShowWindow($notepad, 6) | Out-Null
Start-Sleep -Milliseconds 150; Save-Picture '6-window-gone'
Start-Sleep 3; Save-Picture '7-landed'

$process.Refresh()
Get-Content (Join-Path $env:APPDATA 'Snow World\log.txt')
if ($process.HasExited) { throw "The app stopped with code $($process.ExitCode)." }
$tray = [Desk]::FindWindow('SnowWorldTray', [NullString]::Value)
[Desk]::PostMessage($tray, 0x10, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null
if (-not $process.WaitForExit(5000)) { throw 'The app did not quit.' }
