#Requires -Version 5.1
<#
.SYNOPSIS
    Rolls back the isolated seamless-aurora installation and relaunches the official application.

.DESCRIPTION
    Clean, instant rollback for the AJAZZ AKP05E seamless-aurora proxy.

      1. Stops 'Stream Dock AJAZZ' processes that run from -InstallDir only. Any
         other instance (for example the official copy in Program Files) is
         never stopped.
      2. With -RemoveFiles: deletes -InstallDir recursively after confirmation
         (use -Force to skip the prompt). Without -RemoveFiles the mirrored
         files stay on disk and only the running process is stopped.
      3. Relaunches the untouched official application from Program Files
         detached through explorer.exe when it is present and not running yet.
      4. Prints a rollback confirmation.

    Program Files is only started from, never modified, so the official
    application is immediately usable again. The script is idempotent: running
    it when nothing is installed still relaunches the official application and
    reports success.

.PARAMETER InstallDir
    Isolated installation folder written by scripts\install.ps1.
    Default: %LOCALAPPDATA%\AJAZZ-Seamless

.PARAMETER RemoveFiles
    Also delete -InstallDir recursively. Without this switch the installed
    files are kept and only the isolated process is stopped.

.PARAMETER Force
    Skip the confirmation prompt for -RemoveFiles.

.PARAMETER SourceDir
    Official application folder that holds the untouched application.
    Default: C:\Program Files (x86)\Stream Dock AJAZZ Global

.EXAMPLE
    .\scripts\uninstall.ps1

    Stops the isolated instance and relaunches the official application; the
    isolated folder is kept.

.EXAMPLE
    .\scripts\uninstall.ps1 -RemoveFiles

    Stops the isolated instance, asks for confirmation, deletes the isolated
    folder and relaunches the official application.

.EXAMPLE
    .\scripts\uninstall.ps1 -RemoveFiles -Force

    Same as above without the confirmation prompt.

.NOTES
    Requires: Windows 10/11, PowerShell 5.1+.
    This script never writes to Program Files.
#>
[CmdletBinding()]
param(
    [string]$InstallDir = '',

    [switch]$RemoveFiles,

    [switch]$Force,

    [string]$SourceDir = 'C:\Program Files (x86)\Stream Dock AJAZZ Global'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$ProcessName = 'Stream Dock AJAZZ'
$ExeName = 'Stream Dock AJAZZ.exe'
$RepoRoot = Split-Path -Parent $PSScriptRoot

if (-not $InstallDir) {
    $localAppData = [Environment]::GetEnvironmentVariable('LOCALAPPDATA')
    if (-not $localAppData) {
        throw 'The LOCALAPPDATA environment variable is not defined. Pass -InstallDir explicitly.'
    }
    $InstallDir = Join-Path $localAppData 'AJAZZ-Seamless'
}

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
function Write-StepLog {
    param(
        [Parameter(Mandatory = $true)][int]$Step,
        [Parameter(Mandatory = $true)][int]$Total,
        [Parameter(Mandatory = $true)][string]$Message
    )
    Write-Host ''
    Write-Host ("[{0}/{1}] {2}" -f $Step, $Total, $Message) -ForegroundColor Cyan
}

function Write-Detail {
    param([Parameter(Mandatory = $true)][string]$Message)
    Write-Host ("      {0}" -f $Message)
}

function Get-NormalizedDir {
    param([Parameter(Mandatory = $true)][string]$Path)
    $full = [System.IO.Path]::GetFullPath($Path)
    if ($full.Length -gt 3) { $full = $full.TrimEnd('\') }
    return $full
}

function Test-IsUnder {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Root
    )
    $fullPath = [System.IO.Path]::GetFullPath($Path)
    if ($fullPath.Length -gt 3) { $fullPath = $fullPath.TrimEnd('\') }
    $fullRoot = [System.IO.Path]::GetFullPath($Root)
    if (-not $fullRoot.EndsWith('\')) { $fullRoot = $fullRoot + '\' }
    return $fullPath.StartsWith($fullRoot, [System.StringComparison]::OrdinalIgnoreCase)
}

function Get-StreamDockProcesses {
    $result = @()
    foreach ($process in @(Get-Process -Name $ProcessName -ErrorAction SilentlyContinue)) {
        $path = $null
        try { $path = $process.Path } catch { $path = $null }
        $result += [pscustomobject]@{ Id = $process.Id; Path = $path }
    }
    return $result
}

function Get-IsolatedProcesses {
    param([Parameter(Mandatory = $true)][string]$Root)
    $result = @()
    foreach ($item in @(Get-StreamDockProcesses)) {
        if ($item.Path -and (Test-IsUnder -Path $item.Path -Root $Root)) { $result += $item }
    }
    return $result
}

function Stop-IsolatedInstances {
    param([Parameter(Mandatory = $true)][string]$Root)
    $targets = @(Get-IsolatedProcesses -Root $Root)
    if ($targets.Count -eq 0) {
        Write-Detail 'No isolated instance is running.'
        return
    }
    $ids = @($targets | ForEach-Object { $_.Id })
    Write-Detail ("Stopping {0} isolated process(es): PID {1}" -f $ids.Count, ($ids -join ', '))
    foreach ($processId in $ids) {
        Stop-Process -Id $processId -Force -ErrorAction SilentlyContinue
    }
    $deadline = (Get-Date).AddSeconds(10)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 250
        if (@(Get-IsolatedProcesses -Root $Root).Count -eq 0) { return }
    }
    $still = @(Get-IsolatedProcesses -Root $Root)
    if ($still.Count -gt 0) {
        $stillIds = @($still | ForEach-Object { $_.Id })
        throw ("Could not stop the isolated '{0}' process(es) (PID {1}). Close the app manually and re-run." -f $ProcessName, ($stillIds -join ', '))
    }
}

# ---------------------------------------------------------------------------
# Banner
# ---------------------------------------------------------------------------
$InstallDir = Get-NormalizedDir $InstallDir
$SourceDir = Get-NormalizedDir $SourceDir
$officialExe = Join-Path $SourceDir $ExeName

Write-Host ''
Write-Host 'AJAZZ AKP05E - seamless aurora uninstall (rollback)' -ForegroundColor White
Write-Host ("  Install folder : {0}" -f $InstallDir)
Write-Host ("  Official folder: {0}" -f $SourceDir)
Write-Host ("  Remove files   : {0}" -f (-not (-not $RemoveFiles)))

# ---------------------------------------------------------------------------
# 1) Safety checks for the removal target
# ---------------------------------------------------------------------------
Write-StepLog -Step 1 -Total 4 -Message 'Checking the isolated installation'

$installExists = Test-Path -LiteralPath $InstallDir
if ($installExists) {
    Write-Detail 'Isolated folder found.'
}
else {
    Write-Detail 'Isolated folder does not exist (nothing to remove).'
}

if ($RemoveFiles -and $installExists) {
    if ($InstallDir -match '^[A-Za-z]:\\?$') {
        throw ("Refusing to remove a drive root: '{0}'." -f $InstallDir)
    }
    foreach ($key in @('ProgramFiles', 'ProgramFiles(x86)', 'ProgramW6432')) {
        $programRoot = [Environment]::GetEnvironmentVariable($key)
        if ($programRoot -and (Test-IsUnder -Path $InstallDir -Root $programRoot)) {
            throw ("Refusing to remove a folder inside Program Files: '{0}'. The official application is never modified by this tool." -f $InstallDir)
        }
    }
    $windowsDir = [Environment]::GetEnvironmentVariable('windir')
    if ($windowsDir -and (Test-IsUnder -Path $InstallDir -Root $windowsDir)) {
        throw ("Refusing to remove a folder inside the Windows folder: '{0}'." -f $InstallDir)
    }
    if ($InstallDir -eq $SourceDir) {
        throw ("Refusing to remove the official application folder: '{0}'." -f $InstallDir)
    }
    if (Test-IsUnder -Path $SourceDir -Root $InstallDir) {
        throw ("Refusing to remove '{0}' because it contains the official application folder." -f $InstallDir)
    }
    if (Test-IsUnder -Path $RepoRoot -Root $InstallDir) {
        throw ("Refusing to remove '{0}' because it contains the repository folder '{1}'." -f $InstallDir, $RepoRoot)
    }
    $profileDir = [Environment]::GetEnvironmentVariable('USERPROFILE')
    if ($profileDir -and ((Test-IsUnder -Path $profileDir -Root $InstallDir) -or ($InstallDir -eq (Get-NormalizedDir $profileDir)))) {
        throw ("Refusing to remove '{0}' because it contains your user profile." -f $InstallDir)
    }
    Write-Detail 'Removal safety checks passed.'
}

# ---------------------------------------------------------------------------
# 2) Stop the isolated instance only
# ---------------------------------------------------------------------------
Write-StepLog -Step 2 -Total 4 -Message 'Stopping the isolated instance (isolated folder only)'
Stop-IsolatedInstances -Root $InstallDir

$foreign = @()
foreach ($item in @(Get-StreamDockProcesses)) {
    if ($item.Path -and (Test-IsUnder -Path $item.Path -Root $InstallDir)) { continue }
    $foreign += $item
}
if ($foreign.Count -gt 0) {
    $paths = @()
    foreach ($item in $foreign) {
        if ($item.Path) { $paths += ("{0} (PID {1})" -f $item.Path, $item.Id) }
        else { $paths += ("PID {0} (path unavailable)" -f $item.Id) }
    }
    Write-Detail ("Other instance(s) left untouched: {0}" -f ($paths -join '; '))
}

# ---------------------------------------------------------------------------
# 3) Remove the isolated folder when requested
# ---------------------------------------------------------------------------
if (-not $RemoveFiles) {
    Write-StepLog -Step 3 -Total 4 -Message 'Keeping the isolated folder (no -RemoveFiles)'
    if ($installExists) {
        Write-Detail ("Files kept in: {0}" -f $InstallDir)
        Write-Detail 'Re-run with -RemoveFiles to delete them.'
    }
    else {
        Write-Detail 'Nothing to keep.'
    }
}
elseif (-not $installExists) {
    Write-StepLog -Step 3 -Total 4 -Message 'Nothing to remove'
}
else {
    Write-StepLog -Step 3 -Total 4 -Message 'Removing the isolated folder recursively'

    $confirmed = $false
    if ($Force) {
        $confirmed = $true
    }
    else {
        try {
            $confirmed = $PSCmdlet.ShouldContinue(("Permanently delete '{0}' and everything inside it?" -f $InstallDir), 'Remove isolated installation')
        }
        catch {
            throw ("Cannot ask for confirmation in this session. Re-run with -Force to remove '{0}'." -f $InstallDir)
        }
    }

    if (-not $confirmed) {
        Write-Detail 'Removal cancelled; the isolated files were kept.'
    }
    else {
        try {
            Remove-Item -LiteralPath $InstallDir -Recurse -Force -ErrorAction Stop
        }
        catch {
            throw ("Failed to remove '{0}': {1}. Close anything that uses the folder and re-run." -f $InstallDir, $_.Exception.Message)
        }
        if (Test-Path -LiteralPath $InstallDir) {
            throw ("'{0}' still exists after the removal attempt." -f $InstallDir)
        }
        Write-Detail ("Removed: {0}" -f $InstallDir)
    }
}

# ---------------------------------------------------------------------------
# 4) Relaunch the untouched official application
# ---------------------------------------------------------------------------
Write-StepLog -Step 4 -Total 4 -Message 'Relaunching the official application from Program Files'

$officialRunning = @()
foreach ($item in @(Get-StreamDockProcesses)) {
    if ($item.Path -and (Test-IsUnder -Path $item.Path -Root $SourceDir)) { $officialRunning += $item }
}

if (-not (Test-Path -LiteralPath $officialExe)) {
    Write-Detail ("Official executable not found: {0}" -f $officialExe)
    Write-Detail 'Start the official application from the Start menu when needed.'
}
elseif ($officialRunning.Count -gt 0) {
    $ids = @($officialRunning | ForEach-Object { $_.Id })
    Write-Detail ("Official application already running: PID {0}" -f ($ids -join ', '))
}
else {
    Start-Process -FilePath 'explorer.exe' -ArgumentList ('"{0}"' -f $officialExe)
    Write-Detail ("Launched: {0}" -f $officialExe)
    Start-Sleep -Seconds 5
    $started = @()
    foreach ($item in @(Get-StreamDockProcesses)) {
        if ($item.Path -and (Test-IsUnder -Path $item.Path -Root $SourceDir)) { $started += $item }
    }
    if ($started.Count -gt 0) {
        $ids = @($started | ForEach-Object { $_.Id })
        Write-Detail ("Official application running: PID {0}" -f ($ids -join ', '))
    }
    else {
        Write-Warning ("The official application has not reported a process within 5 s. Start '{0}' from the Start menu if needed." -f $officialExe)
    }
}

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
Write-Host ''
Write-Host 'Rollback complete.' -ForegroundColor Green
Write-Host ("  Isolated folder : {0} ({1})" -f $InstallDir, $(if (Test-Path -LiteralPath $InstallDir) { 'kept on disk' } else { 'not present' }))
Write-Host ("  Official app    : {0}" -f $officialExe)
Write-Host '  Program Files was not modified; the official application is the one running again.' -ForegroundColor Green
