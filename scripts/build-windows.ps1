#requires -Version 5.1
<#
.SYNOPSIS
Build the local Windows sidecar and install it into plugin/assets.
.DESCRIPTION
Requires Windows Rust MSVC and Visual Studio C++ Build Tools with a Windows SDK.
Uses Cargo.lock without changing dependency resolution. No tools or binaries are downloaded
by this script; Cargo may fetch locked source dependencies unless -Offline is supplied.
.EXAMPLE
.\scripts\build-windows.ps1 -Offline
.EXAMPLE
.\scripts\build-windows.ps1 -CargoPath C:\Users\me\.cargo\bin\cargo.exe -Toolchain 1.88.0
#>
[CmdletBinding()]
param(
    [string]$CargoPath,
    [string]$Toolchain,
    [switch]$Offline
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
if ($env:OS -ne 'Windows_NT') { throw 'Run this script in Windows PowerShell or PowerShell on Windows.' }
$root = Split-Path -Parent $PSScriptRoot
$manifest = Join-Path $root 'overlay\Cargo.toml'
$lockfile = Join-Path $root 'overlay\Cargo.lock'
if (!(Test-Path -LiteralPath $manifest)) { throw "Missing sidecar manifest: $manifest" }
if (!(Test-Path -LiteralPath $lockfile)) { throw "Missing $lockfile. Generate and review the lockfile before a reproducible build." }
if (!$CargoPath) {
    $cargo = Get-Command cargo.exe -ErrorAction SilentlyContinue
    if ($cargo) { $CargoPath = $cargo.Source }
    else {
        $cargoHome = if ($env:CARGO_HOME) { $env:CARGO_HOME } else { Join-Path $env:USERPROFILE '.cargo' }
        $CargoPath = Join-Path $cargoHome 'bin\cargo.exe'
    }
}
if (!(Test-Path -LiteralPath $CargoPath)) { throw "Windows Cargo not found at '$CargoPath'. Install Rust with the x86_64-pc-windows-msvc host or pass -CargoPath." }
$CargoPath = (Resolve-Path -LiteralPath $CargoPath).ProviderPath

# Import MSVC/SDK environment when not already in a developer shell.
if (!$env:VCINSTALLDIR -or !$env:WindowsSdkDir) {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    $devcmd = $null
    if (Test-Path -LiteralPath $vswhere) {
        $installation = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
        if ($LASTEXITCODE -ne 0) { throw 'Visual Studio discovery failed.' }
        if ($installation) { $devcmd = Join-Path ($installation | Select-Object -First 1) 'Common7\Tools\VsDevCmd.bat' }
    }
    if (!$devcmd -or !(Test-Path -LiteralPath $devcmd)) {
        throw 'MSVC C++ Build Tools and Windows SDK were not found. Run from an x64 Native Tools developer shell or install the Desktop development with C++ workload.'
    }
    $environment = & $env:ComSpec /d /s /c "`"`"$devcmd`" -no_logo -arch=x64 -host_arch=x64 >nul && set`""
    if ($LASTEXITCODE -ne 0) { throw 'Could not initialize the Visual Studio x64 build environment.' }
    foreach ($line in $environment) {
        if ($line -match '^([^=]+)=(.*)$') { [Environment]::SetEnvironmentVariable($matches[1], $matches[2], 'Process') }
    }
}
$target = 'x86_64-pc-windows-msvc'
$targetDir = Join-Path $root 'target\windows-overlay'
$arguments = @()
if ($Toolchain) { $arguments += "+$Toolchain" }
& $CargoPath @arguments --version
if ($LASTEXITCODE -ne 0) { throw 'Could not query the selected Cargo toolchain.' }
Write-Host "Target: $target; lockfile SHA256: $((Get-FileHash -LiteralPath $lockfile -Algorithm SHA256).Hash)"
$arguments += @('build', '--manifest-path', $manifest, '--bin', 'tern-pets-overlay', '--target', $target, '--target-dir', $targetDir, '--release', '--locked')
if ($Offline) { $arguments += '--offline' }
& $CargoPath @arguments
if ($LASTEXITCODE -ne 0) { throw "Sidecar build failed (exit $LASTEXITCODE)." }
$artifact = Join-Path $targetDir "$target\release\tern-pets-overlay.exe"
$destination = Join-Path $root 'plugin\assets\tern-pets-overlay.exe'
if (!(Test-Path -LiteralPath $artifact)) { throw "Cargo did not produce $artifact" }
$mascotSource = Join-Path $root 'assets\mochi'
$mascotTarget = Join-Path $root 'plugin\assets\mochi'
$null = New-Item -ItemType Directory -Path $mascotTarget -Force
foreach ($asset in @('pet.json', 'spritesheet.webp')) {
    Copy-Item -LiteralPath (Join-Path $mascotSource $asset) -Destination (Join-Path $mascotTarget $asset) -Force
}
Copy-Item -LiteralPath $artifact -Destination $destination -Force
Get-Item -LiteralPath $destination | Select-Object FullName, Length
Get-FileHash -LiteralPath $destination -Algorithm SHA256
