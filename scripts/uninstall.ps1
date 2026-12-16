#Requires -Version 5.1
<#
.SYNOPSIS
    Stops the isolated seamless-aurora instance and restores the official Stream Dock AJAZZ app.

.DESCRIPTION
    Safe, reversible rollback script for ajazz-akp05e-seamless-aurora:
      1. Validates -InstallDir (refuses Program Files, drive roots, or -OfficialDir).
      2. Stops 'Stream Dock AJAZZ' processes running strictly from -InstallDir.
      3. Optionally deletes the isolated -InstallDir when -RemoveFiles is passed
         (kept by default so you can re-enable later without rebuilding).
      4. Unless -NoLaunch: launches the untouched official installation in
         C:\Program Files (x86)\Stream Dock AJAZZ Global\Stream Dock AJAZZ.exe
         detached through explorer.exe.

.PARAMETER InstallDir
    Isolated installation folder created by scripts\install.ps1.
    Default: %LOCALAPPDATA%\AJAZZ-Seamless

.PARAMETER OfficialDir
    Official Stream Dock AJAZZ installation folder. Never modified.
    Default: C:\Program Files (x86)\Stream Dock AJAZZ Global

.PARAMETER RemoveFiles
    Delete the isolated -InstallDir folder after stopping its process.

.PARAMETER NoLaunch
    Do not launch the official Stream Dock AJAZZ application after rollback.

.EXAMPLE
    .\scripts\uninstall.ps1

    Stops the isolated seamless instance and launches the official Program Files app.

.EXAMPLE
    .\scripts\uninstall.ps1 -RemoveFiles

    Stops the isolated instance, deletes %LOCALAPPDATA%\AJAZZ-Seamless, and starts the official app.
#>

[CmdletBinding()]
param(
    [string]$InstallDir  = (Join-Path $env:LOCALAPPDATA 'AJAZZ-Seamless'),
    [string]$OfficialDir = 'C:\Program Files (x86)\Stream Dock AJAZZ Global',
    [switch]$RemoveFiles,
    [switch]$NoLaunch
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Resolve-NormalizedPath([string]$PathValue) {
    return [System.IO.Path]::GetFullPath($PathValue).TrimEnd('\')
}

$normInstall  = Resolve-NormalizedPath $InstallDir
$normOfficial = Resolve-NormalizedPath $OfficialDir
$progFiles86  = Resolve-NormalizedPath ${env:ProgramFiles(x86)}
$progFiles64  = Resolve-NormalizedPath $env:ProgramFiles

if ($normInstall -eq $normOfficial -or
    $normInstall -eq $progFiles86 -or
    $normInstall -eq $progFiles64 -or
    $normInstall.StartsWith($progFiles86 + '\', [System.StringComparison]::OrdinalIgnoreCase) -or
    $normInstall.StartsWith($progFiles64 + '\', [System.StringComparison]::OrdinalIgnoreCase) -or
    $normInstall.Length -le 3) {
    throw "Refusing unsafe -InstallDir: '$normInstall'. Official Program Files folders and drive roots are never modified."
}

Write-Host "[1/3] Checking running Stream Dock AJAZZ processes..." -ForegroundColor Cyan
$procs = @(Get-Process -Name 'Stream Dock AJAZZ' -ErrorAction SilentlyContinue)
foreach ($p in $procs) {
    $procPath = $null
    try { $procPath = $p.MainModule.FileName } catch { $procPath = $null }
    if ($procPath -and $procPath.StartsWith($normInstall + '\', [System.StringComparison]::OrdinalIgnoreCase)) {
        Write-Host "  Stopping isolated instance PID $($p.Id) ($procPath)..." -ForegroundColor Yellow
        Stop-Process -Id $p.Id -Force
    }
}
Start-Sleep -Milliseconds 1200

if ($RemoveFiles) {
    if (Test-Path -LiteralPath $normInstall) {
        Write-Host "[2/3] Removing isolated folder '$normInstall'..." -ForegroundColor Yellow
        Remove-Item -LiteralPath $normInstall -Recurse -Force
        Write-Host "  Removed '$normInstall'." -ForegroundColor Green
    } else {
        Write-Host "[2/3] Isolated folder '$normInstall' already absent." -ForegroundColor DarkGray
    }
} else {
    Write-Host "[2/3] Preserving isolated folder '$normInstall' (pass -RemoveFiles to delete)." -ForegroundColor DarkGray
}

if (-not $NoLaunch) {
    $officialExe = Join-Path $normOfficial 'Stream Dock AJAZZ.exe'
    if (-not (Test-Path -LiteralPath $officialExe)) {
        throw "Official executable not found: '$officialExe'."
    }
    Write-Host "[3/3] Launching untouched official app: $officialExe" -ForegroundColor Cyan
    Start-Process -FilePath 'explorer.exe' -ArgumentList ('"' + $officialExe + '"')
    Start-Sleep -Seconds 4
    $running = @(Get-Process -Name 'Stream Dock AJAZZ' -ErrorAction SilentlyContinue)
    if ($running.Count -gt 0) {
        Write-Host "Rollback complete. Official Stream Dock AJAZZ is running (PID $($running[0].Id))." -ForegroundColor Green
    } else {
        Write-Warning "Launched '$officialExe' via explorer.exe; verify the system tray icon."
    }
} else {
    Write-Host "[3/3] Skipped launching official app (-NoLaunch)." -ForegroundColor DarkGray
}
