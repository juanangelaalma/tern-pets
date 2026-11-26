#requires -Version 5.1
<#
.SYNOPSIS
Exercise the real Windows sidecar over NDJSON and inspect its native window.
.DESCRIPTION
Runs only the locally built binary. Requires an interactive Windows desktop; does not
build or install anything. Writes protocol, CPU, memory and screenshot evidence to
-OutDirectory. CPU percentages are relative to ONE logical core, not machine capacity.
A screenshot is evidence for manual visual review, not proof of correct alpha blending.
.EXAMPLE
.\scripts\test-windows-overlay.ps1
#>
[CmdletBinding()]
param(
    [string]$Executable,
    [string]$PetDirectory,
    [string]$OutDirectory,
    [ValidateRange(1, 10)][int]$SampleSeconds = 2,
    [ValidateRange(0.01, 1000)][double]$MaxVisibleCpuPercent = 15,
    [ValidateRange(0.01, 1000)][double]$MaxHiddenCpuPercent = 3,
    [ValidateRange(1, 4096)][double]$MaxWorkingSetMB = 128
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
if ($env:OS -ne 'Windows_NT' -or ![Environment]::UserInteractive) { throw 'An interactive Windows desktop is required; headless execution is not GUI validation.' }
$root = Split-Path -Parent $PSScriptRoot
if (!$Executable) { $Executable = Join-Path $root 'plugin\assets\tern-pets-overlay.exe' }
if (!$PetDirectory) { $PetDirectory = Join-Path $root 'assets\mochi' }
if (!$OutDirectory) { $OutDirectory = Join-Path $root ('target\windows-smoke\' + (Get-Date -Format 'yyyyMMdd-HHmmss-fff')) }
$Executable = (Resolve-Path -LiteralPath $Executable).ProviderPath
$PetDirectory = (Resolve-Path -LiteralPath $PetDirectory).ProviderPath
$null = New-Item -ItemType Directory -Path $OutDirectory -Force
$OutDirectory = (Resolve-Path -LiteralPath $OutDirectory).ProviderPath
$dataRoot = Join-Path $OutDirectory 'data'
$null = New-Item -ItemType Directory -Path $dataRoot -Force
Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public static class PetSmokeWindow {
    public delegate bool Callback(IntPtr hwnd, IntPtr parameter);
    [StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential)] struct Point { public int X, Y; }
    [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(Point point);
    public static IntPtr Hit(int x, int y) { return WindowFromPoint(new Point { X = x, Y = y }); }
    [DllImport("user32.dll")] static extern bool EnumWindows(Callback callback, IntPtr parameter);
    [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr parent, Callback callback, IntPtr parameter);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr hwnd, int index);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hwnd, out Rect rect);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    public static IntPtr Find(uint pid) {
        IntPtr found = IntPtr.Zero;
        Callback inspect = delegate(IntPtr hwnd, IntPtr unused) {
            uint owner; GetWindowThreadProcessId(hwnd, out owner);
            if (owner == pid && (GetWindowLong(hwnd, -20) & 0x80000) != 0) found = hwnd;
            return true;
        };
        EnumWindows(delegate(IntPtr hwnd, IntPtr unused) {
            inspect(hwnd, IntPtr.Zero); EnumChildWindows(hwnd, inspect, IntPtr.Zero); return true;
        }, IntPtr.Zero);
        return found;
    }
}
'@
$events = New-Object 'System.Collections.Generic.List[object]'
$measurements = New-Object 'System.Collections.Generic.List[object]'
$process = New-Object System.Diagnostics.Process
$process.StartInfo.FileName = $Executable
# Windows path components cannot contain quotes; quote both paths for spaces/UNC roots.
$builtinRoot = Join-Path $root 'plugin\assets'
$process.StartInfo.Arguments = '--builtin-root "' + $builtinRoot.TrimEnd('\') + '" --data-root "' + $dataRoot.TrimEnd('\') + '"'
$process.StartInfo.UseShellExecute = $false
$process.StartInfo.CreateNoWindow = $true
$process.StartInfo.RedirectStandardInput = $true
$process.StartInfo.RedirectStandardOutput = $true
$process.StartInfo.RedirectStandardError = $true
$script:pendingLine = $null
function Send-Command([hashtable]$Command) {
    $process.StandardInput.WriteLine(($Command | ConvertTo-Json -Depth 8 -Compress))
    $process.StandardInput.Flush()
}
function Wait-Event([string]$Type) {
    $deadline = [DateTime]::UtcNow.AddSeconds(10)
    while ([DateTime]::UtcNow -lt $deadline) {
        if ($null -eq $script:pendingLine) { $script:pendingLine = $process.StandardOutput.ReadLineAsync() }
        if (!$script:pendingLine.Wait(20)) { continue }
        $line = $script:pendingLine.GetAwaiter().GetResult()
        $script:pendingLine = $null
        if ($null -eq $line) { throw "Sidecar stdout closed while waiting for '$Type'." }
        $message = $line | ConvertFrom-Json
        $events.Add($message)
        if ($message.type -eq 'error') { throw "Sidecar error: $line" }
        if ($message.type -eq $Type) { return $message }
    }
    throw "Timed out waiting for '$Type'."
}
function Wait-Window([scriptblock]$Predicate, [string]$Description) {
    $deadline = [DateTime]::UtcNow.AddSeconds(5)
    while ([DateTime]::UtcNow -lt $deadline) {
        $hwnd = [PetSmokeWindow]::Find([uint32]$process.Id)
        if ($hwnd -ne [IntPtr]::Zero -and (& $Predicate $hwnd)) { return $hwnd }
        if ($process.HasExited) { throw "Sidecar exited while waiting for $Description." }
        Start-Sleep -Milliseconds 25
    }
    throw "Native window did not reach $Description."
}
function Set-Preferences([bool]$ClickThrough, [bool]$Animations = $true) {
    Send-Command @{ type = 'set_preferences'; preferences = @{
        size = 160; always_on_top = $true; click_through = $ClickThrough
        position_locked = $false; remember_position = $true
        hide_when_inactive = $false; animations = $Animations; frame_stretch = 1
    } }
}
function Measure-Sidecar([string]$State, [double]$CpuLimit) {
    $process.Refresh()
    $before = $process.TotalProcessorTime.TotalMilliseconds
    $watch = [Diagnostics.Stopwatch]::StartNew()
    Start-Sleep -Seconds $SampleSeconds
    $process.Refresh()
    $watch.Stop()
    if ($process.HasExited) { throw "Sidecar exited during $State sample." }
    $cpu = 100 * ($process.TotalProcessorTime.TotalMilliseconds - $before) / $watch.Elapsed.TotalMilliseconds
    $memory = $process.WorkingSet64 / 1MB
    $sample = [pscustomobject]@{ state = $State; seconds = $watch.Elapsed.TotalSeconds; cpu_one_core_percent = $cpu; working_set_mb = $memory; cpu_limit_percent = $CpuLimit; working_set_limit_mb = $MaxWorkingSetMB }
    $measurements.Add($sample)
    if ($cpu -gt $CpuLimit) { throw "$State CPU $cpu% exceeds $CpuLimit% of one core." }
    if ($memory -gt $MaxWorkingSetMB) { throw "$State working set $memory MB exceeds $MaxWorkingSetMB MB." }
}
$started = $false
$stderrTask = $null
$passed = $false
try {
    $foreground = [PetSmokeWindow]::GetForegroundWindow()
    $startup = [Diagnostics.Stopwatch]::StartNew()
    $started = $process.Start()
    if (!$started) { throw 'Could not start the sidecar.' }
    $stderrTask = $process.StandardError.ReadToEndAsync()
    Send-Command @{ type = 'hello'; version = 1 }
    $ready = Wait-Event 'ready'
    if ($ready.version -ne 1) { throw 'Unexpected protocol version.' }
    Send-Command @{ type = 'set_pet'; source = @{ kind = 'codex'; directory = $PetDirectory } }
    $null = Wait-Event 'pet_changed'
    Set-Preferences $false
    Send-Command @{ type = 'set_display_mode'; mode = 'desktop' }
    $mode = Wait-Event 'display_mode_changed'
    if ($mode.mode -ne 'desktop') { throw 'Desktop mode was not acknowledged.' }
    Send-Command @{ type = 'set_visible'; visible = $true }
    $hwnd = Wait-Window { param($h) [PetSmokeWindow]::IsWindowVisible($h) } 'visible layered pet window'
    $startup.Stop()
    $startupMs = $startup.Elapsed.TotalMilliseconds
    $styles = [PetSmokeWindow]::GetWindowLong($hwnd, -20)
    foreach ($required in @(0x80000, 0x80, 0x08000000)) {
        if (($styles -band $required) -eq 0) { throw ('Missing layered/toolwindow/noactivate native style 0x{0:X}.' -f $required) }
    }
    if ([PetSmokeWindow]::GetForegroundWindow() -ne $foreground) { throw 'Showing the pet changed the foreground window (or another application took focus during the smoke run).' }
    $null = Wait-Window { param($h) ([PetSmokeWindow]::GetWindowLong($h, -20) -band 0x20) -eq 0 } 'interactive hit testing'
    Send-Command @{ type = 'set_animation'; state = 'working' }
    Measure-Sidecar 'animated' $MaxVisibleCpuPercent
    $rect = New-Object PetSmokeWindow+Rect
    if (![PetSmokeWindow]::GetWindowRect($hwnd, [ref]$rect)) { throw 'Could not read the visible pet rectangle.' }
    $width = $rect.Right - $rect.Left
    $height = $rect.Bottom - $rect.Top
    if ($width -le 0 -or $height -le 0) { throw 'Pet window has an empty rectangle.' }
    if ([PetSmokeWindow]::Hit($rect.Left + 1, $rect.Top + 1) -eq $hwnd) {
        throw 'The fully transparent upper-left corner intercepted input.'
    }
    $hit = $null
    for ($y = 8; !$hit -and $y -lt $height; $y += 8) {
        for ($x = 8; $x -lt $width; $x += 8) {
            if ([PetSmokeWindow]::Hit($rect.Left + $x, $rect.Top + $y) -eq $hwnd) {
                $hit = @(($rect.Left + $x), ($rect.Top + $y))
                break
            }
        }
    }
    if (!$hit) { throw 'No visible pixels received input.' }
    $bitmap = New-Object Drawing.Bitmap($width, $height)
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    try {
        $graphics.CopyFromScreen($rect.Left, $rect.Top, 0, 0, $bitmap.Size)
        $bitmap.Save((Join-Path $OutDirectory 'visible-desktop-crop.png'), [Drawing.Imaging.ImageFormat]::Png)
    } finally { $graphics.Dispose(); $bitmap.Dispose() }
    Set-Preferences $true
    $null = Wait-Window { param($h) ([PetSmokeWindow]::GetWindowLong($h, -20) -band 0x20) -ne 0 } 'click-through hit testing'
    if ([PetSmokeWindow]::Hit($hit[0], $hit[1]) -eq $hwnd) { throw 'Full click-through still intercepts input.' }
    Set-Preferences $false
    $null = Wait-Window { param($h) ([PetSmokeWindow]::GetWindowLong($h, -20) -band 0x20) -eq 0 } 'restored interactive hit testing'
    Send-Command @{ type = 'set_animation'; state = 'idle' }
    Set-Preferences $false $false
    Measure-Sidecar 'idle_static' $MaxHiddenCpuPercent
    Send-Command @{ type = 'set_visible'; visible = $false }
    $null = Wait-Window { param($h) ![PetSmokeWindow]::IsWindowVisible($h) } 'hidden window'
    Measure-Sidecar 'hidden' $MaxHiddenCpuPercent
    Send-Command @{ type = 'set_visible'; visible = $true }
    $null = Wait-Window { param($h) [PetSmokeWindow]::IsWindowVisible($h) } 'reshown window'
    Send-Command @{ type = 'shutdown' }
    $null = Wait-Event 'shutdown'
    if (!$process.WaitForExit(5000)) { throw 'Sidecar did not exit after shutdown.' }
    if ($process.ExitCode -ne 0) { throw "Sidecar exited with $($process.ExitCode)." }
    $passed = $true
} finally {
    if ($started) {
        if (!$process.HasExited) { $process.Kill(); $process.WaitForExit() }
        if ($stderrTask) { [IO.File]::WriteAllText((Join-Path $OutDirectory 'stderr.log'), $stderrTask.GetAwaiter().GetResult()) }
    }
    $report = [pscustomobject]@{
        passed = $passed; executable = $Executable
        sha256 = (Get-FileHash -LiteralPath $Executable -Algorithm SHA256).Hash
        executable_bytes = (Get-Item -LiteralPath $Executable).Length
        startup_to_visible_ms = $(if (Test-Path variable:startupMs) { $startupMs } else { $null })
        events = @($events.ToArray()); measurements = @($measurements.ToArray())
        note = 'Screenshot requires human review. Input dragging, context menus, multi-monitor DPI and display topology still require manual validation.'
    }
    $report | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath (Join-Path $OutDirectory 'report.json') -Encoding UTF8
    $process.Dispose()
    Write-Host "Evidence: $OutDirectory"
}
Write-Host 'PASS: native protocol, window styles, visibility, click-through, desktop mode, shutdown and short CPU/memory samples.'
