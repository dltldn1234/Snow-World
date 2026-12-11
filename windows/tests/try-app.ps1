# Starts the app on a real Windows desktop, clicks through it and takes pictures.
param([string]$App, [string]$Out)
$ErrorActionPreference = 'Stop'
trap { Get-Content (Join-Path $env:APPDATA 'Snow World\log.txt') -ErrorAction Continue; break }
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
    [DllImport("user32.dll")] public static extern bool IsWindowEnabled(IntPtr window);
    [DllImport("user32.dll")] public static extern IntPtr GetDlgItem(IntPtr window, int id);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr window, int[] sides);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr window, uint message, IntPtr w, IntPtr l);
}
'@
[Desk]::SetProcessDPIAware() | Out-Null
# Updates are tried at the end, from files; until then the app must not look for them.
$env:SNOW_WORLD_UPDATE_DELAY = '100000'
$screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
Write-Host "Screen: $screen"

function Save-Picture($name) {
    $picture = New-Object System.Drawing.Bitmap $screen.Width, $screen.Height
    $graphics = [System.Drawing.Graphics]::FromImage($picture)
    $graphics.CopyFromScreen(0, 0, 0, 0, $picture.Size)
    $picture.Save((Join-Path $Out "$name.png"))
    $graphics.Dispose(); $picture.Dispose()
}
function Show-Load($process, $what) {
    $process.Refresh(); $before = $process.TotalProcessorTime; Start-Sleep 5; $process.Refresh()
    $seconds = ($process.TotalProcessorTime - $before).TotalSeconds
    Write-Host ("{0}: {1:P0} of one core, {2:N0} MB in use, {3:N0} MB private" -f $what, ($seconds / 5), ($process.WorkingSet64 / 1MB), ($process.PrivateMemorySize64 / 1MB))
    Show-Graphics $process
}
# What the process holds on the graphics card, or in shared memory on a laptop without one.
function Show-Graphics($process) {
    try {
        $samples = (Get-Counter "\GPU Process Memory(pid_$($process.Id)_*)\*" -ErrorAction Stop).CounterSamples
        foreach ($kind in 'dedicated usage', 'shared usage') {
            $sum = ($samples | Where-Object Path -like "*\$kind" | Measure-Object CookedValue -Sum).Sum
            Write-Host ("  graphics, {0}: {1:N0} MB" -f $kind, ($sum / 1MB))
        }
    } catch { Write-Host "  graphics memory unknown: $_" }
}
function Click($x, $y) {
    [Desk]::SetCursorPos($x, $y) | Out-Null
    Start-Sleep -Milliseconds 400
    [Desk]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 80
    [Desk]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero)
}
function Press($window, $id) {
    $sides = New-Object int[] 4
    if (-not [Desk]::GetWindowRect([Desk]::GetDlgItem($window, $id), $sides)) { throw "There is no control $id." }
    Click ([int](($sides[0] + $sides[2]) / 2)) ([int](($sides[1] + $sides[3]) / 2))
    Start-Sleep 2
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
$saved = '[{"id":"test","height":96,"name":"Momo","tone":"cool","lines":["Ura!"]}]'
$saved | Set-Content -Encoding ascii (Join-Path $folder 'characters.json')

# A notice of the build machine itself.
$notice = [Desk]::FindWindow([NullString]::Value, 'System Properties')
if ($notice -ne [IntPtr]::Zero) { [Desk]::PostMessage($notice, 0x10, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null }
(New-Object -ComObject Shell.Application).MinimizeAll()
Start-Process notepad
Start-Sleep 4
$notepad = (Get-Process notepad | Where-Object MainWindowHandle -ne 0 | Select-Object -First 1).MainWindowHandle
[Desk]::MoveWindow($notepad, [int]($screen.Width * 0.45), [int]($screen.Height * 0.4), [int]($screen.Width * 0.4), [int]($screen.Height * 0.35), $true) | Out-Null

$process = Start-Process $App -ArgumentList '--demo' -PassThru
Start-Sleep 5; Save-Picture '1-snow'
Start-Sleep 4; Save-Picture '2-santa'
Show-Load $process 'With Santa'
Show-Load $process 'Snowing'

Click 8 ([int]($screen.Height / 2))
Start-Sleep 1; Save-Picture '3-panel'
Click 100 ([int]($screen.Height / 2 - 95 + 78))
Start-Sleep 2; Save-Picture '4-characters'
$characters = [Desk]::FindWindow('SnowWorldCharacters', [NullString]::Value)
if ($characters -eq [IntPtr]::Zero) { throw 'The panel did not open the characters window.' }

# A photo with scenery behind the subject, chosen in the file dialog.
$photo = New-Object System.Drawing.Bitmap 480, 400
$graphics = [System.Drawing.Graphics]::FromImage($photo)
$area = New-Object System.Drawing.Rectangle 0, 0, 480, 400
$graphics.FillRectangle((New-Object System.Drawing.Drawing2D.LinearGradientBrush $area, 'SkyBlue', 'DarkGreen', 70), $area)
$graphics.DrawImage($face, 150, 80, 200, 250)
# Not in the temporary folder: a ~ in the path would be typed as Return.
$file = Join-Path $env:PUBLIC 'photo.png'
$photo.Save($file)
Press $characters 15
# Typing before the dialog is up would go nowhere.
foreach ($try in 1..40) { if ([Desk]::FindWindow('#32770', [NullString]::Value) -ne [IntPtr]::Zero) { break }; Start-Sleep -Milliseconds 250 }
Start-Sleep -Milliseconds 500
[System.Windows.Forms.SendKeys]::SendWait("$file{ENTER}")
$list = Join-Path $folder 'characters.json'
foreach ($try in 1..40) { if ((Get-Content -Raw $list | ConvertFrom-Json).Count -eq 2) { break }; Start-Sleep -Milliseconds 500 }
Start-Sleep 1; Save-Picture '4b-photo'
$added = (Get-Content -Raw $list | ConvertFrom-Json)[1].id
if (-not $added) { throw 'The photo was not added.' }
$cutout = [System.Drawing.Image]::FromFile((Join-Path $folder "$added.png"))
Write-Host "Cutout: $($cutout.Width) x $($cutout.Height)"
if ($cutout.Width -gt 220 -or $cutout.GetPixel(1, 1).A -ne 0) { throw 'The scenery was not removed.' }
$cutout.Dispose()
[Desk]::PostMessage($characters, 0x10, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null

# Starting it again opens the settings of the one that runs.
$second = Start-Process $App -PassThru
if (-not $second.WaitForExit(5000)) { throw 'A second copy kept running.' }
Start-Sleep 2; Save-Picture '5-settings'
$settings = [Desk]::FindWindow('SnowWorldSettings', [NullString]::Value)
if ($settings -eq [IntPtr]::Zero) { throw 'The settings window did not open.' }

# The winter wallpaper and back, pressing the buttons twice as an impatient user would.
function Get-Wallpaper { (Get-ItemProperty 'HKCU:\Control Panel\Desktop').WallPaper }
$before = Get-Wallpaper
$wallpapers = Join-Path $env:APPDATA 'Snow World\wallpaper.json'
Press $settings 12; Press $settings 12; Save-Picture '5b-winter'
Write-Host "Wallpaper: '$before' -> '$(Get-Wallpaper)'"
if ((Get-Wallpaper) -notlike '*winter-night.jpg') { throw 'The winter wallpaper was not applied.' }
Press $settings 13; Save-Picture '5c-restored'
if ((Get-Wallpaper) -ne $before) { throw "The old wallpaper did not come back: '$(Get-Wallpaper)'" }
# With only the copy of Windows itself to go back to, which the winter picture has replaced by then.
Press $settings 12; Save-Picture '5d-again'
if (-not [Desk]::IsWindowEnabled([Desk]::GetDlgItem($settings, 13))) { throw 'There is no way back after one click.' }
$saved = Get-Content -Raw -Encoding UTF8 $wallpapers | ConvertFrom-Json
$saved.screens[0].picture = Join-Path $env:APPDATA 'Microsoft\Windows\Themes\TranscodedWallpaper'
[IO.File]::WriteAllText($wallpapers, ($saved | ConvertTo-Json -Depth 5))
Press $settings 13; Save-Picture '5e-restored'
if ((Get-Wallpaper) -notlike '*previous-wallpaper-0.jpg') { throw "Went back to '$(Get-Wallpaper)'" }
Write-Host 'Wallpaper: came back both ways'

# Hidden, as under a full-screen app, and back.
Press $settings 104
Start-Sleep 2; Show-Load $process 'Hidden'
Press $settings 104
Start-Sleep 2; Save-Picture '5f-shown-again'
Show-Load $process 'Shown again'
[Desk]::PostMessage($settings, 0x10, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null

# The first present lies at a tenth of the width, on the taskbar.
$floor = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea.Bottom
Click ([int]($screen.Width * 0.1)) ($floor - 25)
Start-Sleep -Milliseconds 700; Save-Picture '6-present'
# Sweeping the snow rolls a ball.
$y = $floor - 10
[Desk]::SetCursorPos([int]($screen.Width * 0.5), $y) | Out-Null
Start-Sleep -Milliseconds 400
[Desk]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero)
foreach ($step in 0..60) {
    [Desk]::SetCursorPos([int]($screen.Width * (0.5 + 0.2 * $step / 60)), $y) | Out-Null
    Start-Sleep -Milliseconds 16
}
Save-Picture '7-ball'
[Desk]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero)
Start-Sleep 1

[Desk]::ShowWindow($notepad, 6) | Out-Null
Start-Sleep -Milliseconds 150; Save-Picture '8-window-gone'
Start-Sleep 3; Save-Picture '9-landed'

# Seven quick clicks on a snowman on the taskbar make it a giant for a while.
[Desk]::SetCursorPos([int]($screen.Width * 0.32), $floor - 40) | Out-Null
Start-Sleep -Milliseconds 400
foreach ($tap in 1..7) {
    [Desk]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 40
    [Desk]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 110
}
[Desk]::SetCursorPos(5, 5) | Out-Null
Start-Sleep -Milliseconds 250; Save-Picture '10a-giant-quake'
Start-Sleep 2; Save-Picture '10b-giant'
Show-Load $process 'With a giant'

$process.Refresh()
Get-Content (Join-Path $env:APPDATA 'Snow World\log.txt')
if ($process.HasExited) { throw "The app stopped with code $($process.ExitCode)." }
$tray = [Desk]::FindWindow('SnowWorldTray', [NullString]::Value)
[Desk]::PostMessage($tray, 0x10, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null
if (-not $process.WaitForExit(5000)) { throw 'The app did not quit.' }

# What remains without the drawing.
'{"desktopOverlayEnabled":false}' | Set-Content -Encoding ascii (Join-Path $env:APPDATA 'Snow World\settings.json')
$quiet = Start-Process $App -PassThru
Start-Sleep 3; Show-Load $quiet 'Snow turned off'
if ($quiet.HasExited) { throw 'The app stopped with the snow turned off.' }
$quiet.Kill()

# An update: a newer release, offered from files, takes the place of the app and starts again.
$feed = Join-Path $env:PUBLIC 'feed'
$installed = Join-Path $feed 'installed\SnowWorld.exe'
New-Item -ItemType Directory -Force (Split-Path $installed) | Out-Null
Copy-Item $App $installed
$offered = Join-Path $feed 'SnowWorld.exe'
Copy-Item $App $offered
$release = @{
    tag_name = 'v99.0.0'
    assets = @(@{
        name = 'SnowWorld.exe'; browser_download_url = ([Uri]$offered).AbsoluteUri; size = (Get-Item $offered).Length
        digest = 'sha256:' + (Get-FileHash $offered -Algorithm SHA256).Hash.ToLower()
    })
}
$release | ConvertTo-Json -Depth 4 | Set-Content -Encoding ascii (Join-Path $feed 'latest.json')
Remove-Item (Join-Path $env:APPDATA 'Snow World\update') -Recurse -Force -ErrorAction SilentlyContinue
$env:SNOW_WORLD_UPDATE_FEED = ([Uri](Join-Path $feed 'latest.json')).AbsoluteUri
$env:SNOW_WORLD_UPDATE_DELAY = '2'
$first = Start-Process $installed -PassThru
foreach ($try in 1..60) { if ($first.HasExited) { break }; Start-Sleep 1 }
if (-not $first.HasExited) { throw 'The app did not hand over to the update.' }
Start-Sleep 4
$next = Get-Process SnowWorld -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $installed }
Save-Picture '11-updated'
Get-Content (Join-Path $env:APPDATA 'Snow World\log.txt')
if (-not $next) { throw 'The updated app did not start.' }
if (-not (Select-String -Quiet 'started by an update' (Join-Path $env:APPDATA 'Snow World\log.txt'))) { throw 'The new copy does not know it was updated.' }
if (Test-Path (Join-Path (Split-Path $installed) 'SnowWorld-old.exe')) { throw 'The replaced copy was left behind.' }
Write-Host 'Update: replaced, started again and cleaned up'
$next | Stop-Process
