#Requires -Version 5.1
<#
.SYNOPSIS
    Installs the seamless aurora proxy into an isolated per-user folder.

.DESCRIPTION
    Wizard-free, idempotent installer for the AJAZZ AKP05E seamless-aurora proxy.

      1. Validates the official application folder (-SourceDir) and the isolated
         target folder (-InstallDir). The target may never be Program Files, the
         source folder or a drive root.
      2. Stops 'Stream Dock AJAZZ' processes that run from -InstallDir only.
         Processes that run from anywhere else are never stopped; if one is
         running, the script stops with instructions instead of interfering.
      3. Mirrors -SourceDir into -InstallDir (robocopy /MIR; the target folder
         belongs to this tool).
      4. Renames the mirrored SDLibrary1.dll to SDLibrary1_orig.dll so the proxy
         has an unmodified library to forward to.
      5. Calls scripts\build.ps1 and copies the compiled proxy DLL into
         -InstallDir as SDLibrary1.dll.
      6. Generates the 48 synchronized aurora frames into
         -InstallDir\aurora\frames with tools\generate_aurora.py.
      7. Unless -NoLaunch: launches -InstallDir\Stream Dock AJAZZ.exe detached
         through explorer.exe, then verifies that the running process comes from
         -InstallDir and that -InstallDir\aurora\trace.log reports a fresh
         [HEARTBEAT] whose rendered_frames counter is advancing.

    Program Files is only READ (mirror source and export scan). It is never
    written to, so the official installation stays untouched and can be started
    again at any time.

.PARAMETER InstallDir
    Isolated target folder that receives the mirrored application, the proxy
    DLL, its original backup and the aurora runtime folder.
    Default: %LOCALAPPDATA%\AJAZZ-Seamless

.PARAMETER SourceDir
    Official application folder that is mirrored into -InstallDir.
    Default: C:\Program Files (x86)\Stream Dock AJAZZ Global

.PARAMETER NoLaunch
    Skip the final launch and heartbeat verification (files are installed only).

.EXAMPLE
    .\scripts\install.ps1

    Installs into %LOCALAPPDATA%\AJAZZ-Seamless and starts the isolated app.

.EXAMPLE
    .\scripts\install.ps1 -InstallDir 'C:\Scratch\AJAZZ-Seamless' -NoLaunch

    Installs into a custom folder without launching it.

.EXAMPLE
    .\scripts\install.ps1 -SourceDir 'C:\Scratch\OfficialSource'

    Mirrors from an alternate copy of the official application folder.

.NOTES
    Requires: Windows 10/11, PowerShell 5.1+, Python 3 with numpy and Pillow,
    MSVC x64 build tools (used by scripts\build.ps1).
    Rollback: run .\scripts\uninstall.ps1
#>
[CmdletBinding()]
param(
    [string]$InstallDir = '',

    [string]$SourceDir = 'C:\Program Files (x86)\Stream Dock AJAZZ Global',

    [switch]$NoLaunch
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$ProcessName = 'Stream Dock AJAZZ'
$ExeName = 'Stream Dock AJAZZ.exe'
$LibraryName = 'SDLibrary1.dll'
$OriginalLibraryName = 'SDLibrary1_orig.dll'
$StripFramesExpected = 48
$UpperFramesExpected = 48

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

function Assert-NoForeignInstances {
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [Parameter(Mandatory = $true)][string]$Hint
    )
    $foreign = @()
    foreach ($item in @(Get-StreamDockProcesses)) {
        if ($item.Path -and (Test-IsUnder -Path $item.Path -Root $Root)) { continue }
        $foreign += $item
    }
    if ($foreign.Count -eq 0) { return }
    $descriptions = @()
    foreach ($item in $foreign) {
        if ($item.Path) { $descriptions += ("{0} (PID {1})" -f $item.Path, $item.Id) }
        else { $descriptions += ("PID {0} (path unavailable)" -f $item.Id) }
    }
    throw ("Another '{0}' instance is running outside '{1}': {2}. Close it manually and re-run; this script only stops instances that run from its own isolated folder and never stops other installations.{3}{4}" -f $ProcessName, $Root, ($descriptions -join '; '), [Environment]::NewLine, $Hint)
}

function Resolve-Python {
    $candidates = @()
    foreach ($name in @('python', 'python3', 'py')) {
        $command = Get-Command $name -ErrorAction SilentlyContinue
        if ($null -eq $command) { continue }
        $prefix = @()
        if ($name -eq 'py') { $prefix = @('-3') }
        $candidates += [pscustomobject]@{ Exe = $command.Source; Prefix = $prefix }
    }
    foreach ($candidate in $candidates) {
        $probeArgs = @($candidate.Prefix) + @('--version')
        $previous = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            $null = & $candidate.Exe @probeArgs 2>&1
            $code = $LASTEXITCODE
        }
        finally {
            $ErrorActionPreference = $previous
        }
        if ($code -eq 0) { return $candidate }
    }
    return $null
}

function Invoke-PythonScript {
    param(
        [Parameter(Mandatory = $true)][object]$Python,
        [Parameter(Mandatory = $true)][string]$ScriptPath,
        [string[]]$ScriptArguments = @()
    )
    $allArgs = @($Python.Prefix) + @($ScriptPath) + @($ScriptArguments)
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output = & $Python.Exe @allArgs 2>&1
        $code = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previous
    }
    foreach ($line in @($output)) {
        if ($null -ne $line) {
            $text = $line.ToString()
            if ($text.Trim().Length -gt 0) { Write-Detail $text }
        }
    }
    return $code
}

function Read-TraceTextFrom {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [int64]$Offset = 0
    )
    if (-not (Test-Path -LiteralPath $Path)) { return '' }
    $stream = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    try {
        $length = $stream.Length
        if ($length -le 0) { return '' }
        $start = $Offset
        if ($start -lt 0 -or $start -gt $length) { $start = 0 }
        $null = $stream.Seek($start, [System.IO.SeekOrigin]::Begin)
        $count = [int]($length - $start)
        if ($count -le 0) { return '' }
        if ($count -gt 65536) { $count = 65536 }
        $buffer = New-Object byte[] $count
        $read = $stream.Read($buffer, 0, $count)
        return [System.Text.Encoding]::UTF8.GetString($buffer, 0, $read)
    }
    finally {
        $stream.Dispose()
    }
}

function Get-HeartbeatFromText {
    param([string]$Text)
    if (-not $Text) { return $null }
    $lines = @([regex]::Split($Text, '\r?\n') | Where-Object { $_ -match '\[HEARTBEAT\]' })
    if ($lines.Count -eq 0) { return $null }
    $last = $lines[$lines.Count - 1]
    $match = [regex]::Match($last, 'rendered_frames=(\d+)')
    if (-not $match.Success) { return $null }
    return [pscustomobject]@{
        RenderedFrames = [int64]$match.Groups[1].Value
        Line           = $last.Trim()
    }
}

function Wait-HeartbeatAdvance {
    param(
        [Parameter(Mandatory = $true)][string]$TracePath,
        [int64]$Offset = 0,
        [int]$TimeoutSeconds = 25
    )
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    $first = $null
    $second = $null
    while ((Get-Date) -lt $deadline) {
        $text = Read-TraceTextFrom -Path $TracePath -Offset $Offset
        $heartbeat = Get-HeartbeatFromText -Text $text
        if ($null -ne $heartbeat) {
            if ($null -eq $first) {
                $first = $heartbeat
            }
            elseif ($heartbeat.RenderedFrames -gt $first.RenderedFrames) {
                $second = $heartbeat
                break
            }
        }
        Start-Sleep -Milliseconds 500
    }
    if ($null -eq $first -or $null -eq $second) { return $null }
    return [pscustomobject]@{ First = $first; Second = $second }
}

function Get-TraceLength {
    param([Parameter(Mandatory = $true)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return [int64]0 }
    return [int64](Get-Item -LiteralPath $Path).Length
}

# ---------------------------------------------------------------------------
# Banner
# ---------------------------------------------------------------------------
$SourceDir = Get-NormalizedDir $SourceDir
$InstallDir = Get-NormalizedDir $InstallDir

Write-Host ''
Write-Host 'AJAZZ AKP05E - seamless aurora installer (isolated)' -ForegroundColor White
Write-Host ("  Source folder : {0}" -f $SourceDir)
Write-Host ("  Install folder: {0}" -f $InstallDir)
Write-Host '  Isolation     : the official folder in Program Files is only read, never modified.'

$rollbackHint = ("Rollback: run '{0}\uninstall.ps1' to stop the isolated instance and relaunch the official application." -f $PSScriptRoot)

# ---------------------------------------------------------------------------
# 1) Validate folders and safety rules
# ---------------------------------------------------------------------------
Write-StepLog -Step 1 -Total 7 -Message 'Validating folders and safety rules'

if (-not (Test-Path -LiteralPath $SourceDir)) {
    throw ("Official application folder not found: '{0}'. Install the official stream dock application or pass -SourceDir <folder>." -f $SourceDir)
}
$sourceExe = Join-Path $SourceDir $ExeName
if (-not (Test-Path -LiteralPath $sourceExe)) {
    throw ("'{0}' was not found in '{1}'. Point -SourceDir at the official application folder." -f $ExeName, $SourceDir)
}
$sourceDll = Join-Path $SourceDir $LibraryName
if (-not (Test-Path -LiteralPath $sourceDll)) {
    throw ("'{0}' was not found in '{1}'. Point -SourceDir at the official application folder." -f $LibraryName, $SourceDir)
}
Write-Detail ("Source OK: {0}" -f $SourceDir)

if ($InstallDir -match '^[A-Za-z]:\\?$') {
    throw ("Refusing to use a drive root as -InstallDir: '{0}'." -f $InstallDir)
}
if ($InstallDir -eq $SourceDir) {
    throw ("Refusing to use the official source folder as -InstallDir: '{0}'." -f $InstallDir)
}
if (Test-IsUnder -Path $InstallDir -Root $SourceDir) {
    throw ("Refusing to install inside the official application folder: '{0}'." -f $InstallDir)
}
if (Test-IsUnder -Path $SourceDir -Root $InstallDir) {
    throw ("Refusing to use a folder that contains the official application folder as -InstallDir: '{0}'." -f $InstallDir)
}
foreach ($key in @('ProgramFiles', 'ProgramFiles(x86)', 'ProgramW6432')) {
    $programRoot = [Environment]::GetEnvironmentVariable($key)
    if ($programRoot -and (Test-IsUnder -Path $InstallDir -Root $programRoot)) {
        throw ("Refusing to install into Program Files ('{0}'). Choose a folder such as '%LOCALAPPDATA%\AJAZZ-Seamless'." -f $InstallDir)
    }
}
$windowsDir = [Environment]::GetEnvironmentVariable('windir')
if ($windowsDir -and (Test-IsUnder -Path $InstallDir -Root $windowsDir)) {
    throw ("Refusing to install into the Windows folder: '{0}'." -f $InstallDir)
}
Write-Detail 'Safety rules passed (isolated target, Program Files excluded).'

# ---------------------------------------------------------------------------
# 2) Stop only our own isolated instance
# ---------------------------------------------------------------------------
Write-StepLog -Step 2 -Total 7 -Message 'Stopping isolated instances (isolated folder only)'
Stop-IsolatedInstances -Root $InstallDir
Assert-NoForeignInstances -Root $InstallDir -Hint $rollbackHint
Write-Detail 'No other instance is running.'

# ---------------------------------------------------------------------------
# 3) Mirror the official folder into the isolated folder
# ---------------------------------------------------------------------------
Write-StepLog -Step 3 -Total 7 -Message 'Mirroring the official folder into the isolated folder (robocopy /MIR)'

$robocopyArgs = @(
    $SourceDir,
    $InstallDir,
    '/MIR',
    '/R:2',
    '/W:1',
    '/NFL',
    '/NDL',
    '/NJH',
    '/NJS',
    '/NP'
)
$previous = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
try {
    $robocopyOutput = & robocopy.exe @robocopyArgs 2>&1
    $robocopyExit = $LASTEXITCODE
}
finally {
    $ErrorActionPreference = $previous
}
foreach ($line in @($robocopyOutput)) {
    if ($null -ne $line) {
        $text = $line.ToString()
        if ($text.Trim().Length -gt 0) { Write-Detail $text }
    }
}
if ($robocopyExit -ge 8) {
    throw ("robocopy failed with exit code {0} while mirroring '{1}' to '{2}'. Close anything that locks the files and re-run." -f $robocopyExit, $SourceDir, $InstallDir)
}
Write-Detail ("Mirror OK (robocopy exit code {0})." -f $robocopyExit)

# ---------------------------------------------------------------------------
# 4) Keep the original library next to the proxy
# ---------------------------------------------------------------------------
Write-StepLog -Step 4 -Total 7 -Message 'Renaming the mirrored library to SDLibrary1_orig.dll'

$mirroredDll = Join-Path $InstallDir $LibraryName
$origDll = Join-Path $InstallDir $OriginalLibraryName
if (-not (Test-Path -LiteralPath $mirroredDll)) {
    throw ("'{0}' is missing after the mirror; the official folder layout is unexpected." -f $mirroredDll)
}
Move-Item -LiteralPath $mirroredDll -Destination $origDll -Force
Write-Detail ("Renamed: {0} -> {1}" -f $LibraryName, $OriginalLibraryName)

# ---------------------------------------------------------------------------
# 5) Build and place the proxy DLL
# ---------------------------------------------------------------------------
Write-StepLog -Step 5 -Total 7 -Message 'Building the proxy DLL (scripts\build.ps1) and copying it into the isolated folder'

$buildScript = Join-Path $PSScriptRoot 'build.ps1'
if (-not (Test-Path -LiteralPath $buildScript)) {
    throw ("Build script not found: '{0}'.{1}{2}" -f $buildScript, [Environment]::NewLine, $rollbackHint)
}
& $buildScript -OrigDll $sourceDll

$builtDll = Join-Path $RepoRoot 'build\SDLibrary1.dll'
if (-not (Test-Path -LiteralPath $builtDll)) {
    throw ("build.ps1 finished but '{0}' is missing.{1}{2}" -f $builtDll, [Environment]::NewLine, $rollbackHint)
}
$targetDll = Join-Path $InstallDir $LibraryName
Copy-Item -LiteralPath $builtDll -Destination $targetDll -Force
Write-Detail ("Copied proxy DLL : {0}" -f $targetDll)
Write-Detail ("Original kept as : {0}" -f $origDll)

# ---------------------------------------------------------------------------
# 6) Generate the aurora frames
# ---------------------------------------------------------------------------
Write-StepLog -Step 6 -Total 7 -Message 'Generating the 48 synchronized aurora frames (tools\generate_aurora.py)'

$auroraDir = Join-Path $InstallDir 'aurora'
$framesDir = Join-Path $auroraDir 'frames'
foreach ($directory in @($auroraDir, $framesDir)) {
    if (-not (Test-Path -LiteralPath $directory)) {
        $null = New-Item -ItemType Directory -Path $directory -Force
    }
}

$generator = Join-Path $RepoRoot 'tools\generate_aurora.py'
if (-not (Test-Path -LiteralPath $generator)) {
    throw ("Aurora generator not found: '{0}'.{1}{2}" -f $generator, [Environment]::NewLine, $rollbackHint)
}
$python = Resolve-Python
if ($null -eq $python) {
    throw ("Python 3 was not found on PATH. Install Python 3 with the 'numpy' and 'Pillow' packages, then re-run.{0}{1}" -f [Environment]::NewLine, $rollbackHint)
}
$generatorExit = Invoke-PythonScript -Python $python -ScriptPath $generator -ScriptArguments @('--out', $framesDir)
if ($generatorExit -ne 0) {
    throw ("tools\generate_aurora.py failed with exit code {0}.{1}{2}" -f $generatorExit, [Environment]::NewLine, $rollbackHint)
}

$stripFrames = @(Get-ChildItem -LiteralPath $framesDir -Filter 'strip_*.raw' -File -ErrorAction SilentlyContinue)
$upperFrames = @(Get-ChildItem -LiteralPath $framesDir -Filter 'upper_*.raw' -File -ErrorAction SilentlyContinue)
$refStrip = Join-Path $framesDir 'ref_strip_800x112.raw'
$refUpper = Join-Path $framesDir 'ref_upper_560x224.raw'
if (($stripFrames.Count -ne $StripFramesExpected) -or ($upperFrames.Count -ne $UpperFramesExpected) -or (-not (Test-Path -LiteralPath $refStrip)) -or (-not (Test-Path -LiteralPath $refUpper))) {
    throw ("Aurora frame set is incomplete in '{0}' (strip frames: {1}/{2}, upper frames: {3}/{4}).{5}{6}" -f $framesDir, $stripFrames.Count, $StripFramesExpected, $upperFrames.Count, $UpperFramesExpected, [Environment]::NewLine, $rollbackHint)
}
Write-Detail ("Frames OK: {0} strip + {1} upper + reference frames in {2}" -f $stripFrames.Count, $upperFrames.Count, $framesDir)

# ---------------------------------------------------------------------------
# 7) Launch and verify (unless -NoLaunch)
# ---------------------------------------------------------------------------
$exePath = Join-Path $InstallDir $ExeName
$tracePath = Join-Path $auroraDir 'trace.log'

if ($NoLaunch) {
    Write-StepLog -Step 7 -Total 7 -Message 'Skipping launch (-NoLaunch)'
    Write-Detail 'Start the isolated application manually when ready:'
    Write-Detail ("`"{0}`"" -f $exePath)
}
else {
    Write-StepLog -Step 7 -Total 7 -Message 'Launching the isolated application and verifying the aurora heartbeat'

    $traceOffset = Get-TraceLength -Path $tracePath
    Start-Process -FilePath 'explorer.exe' -ArgumentList ('"{0}"' -f $exePath)

    Write-Detail 'Waiting 5 s for the process to start...'
    Start-Sleep -Seconds 5

    $isolated = @(Get-IsolatedProcesses -Root $InstallDir)
    if ($isolated.Count -eq 0) {
        $other = @(Get-StreamDockProcesses)
        if ($other.Count -gt 0) {
            $paths = @($other | ForEach-Object { if ($_.Path) { $_.Path } else { "(PID $($_.Id))" } })
            throw ("'{0}' did not start from '{1}'; another instance is running: {2}.{3}{4}" -f $ExeName, $InstallDir, ($paths -join '; '), [Environment]::NewLine, $rollbackHint)
        }
        throw ("'{0}' is not running 5 s after launch.{1}{2}" -f $ExeName, [Environment]::NewLine, $rollbackHint)
    }
    $launchedIds = @($isolated | ForEach-Object { $_.Id })
    Write-Detail ("Running from isolated folder: PID {0}" -f ($launchedIds -join ', '))

    Write-Detail 'Waiting up to 25 s for a fresh [HEARTBEAT] with advancing rendered_frames...'
    $heartbeat = Wait-HeartbeatAdvance -TracePath $tracePath -Offset $traceOffset -TimeoutSeconds 25
    if ($null -eq $heartbeat) {
        $alive = @(Get-IsolatedProcesses -Root $InstallDir)
        if ($alive.Count -eq 0) {
            throw ("'{0}' exited before the proxy reported a heartbeat.{1}{2}" -f $ProcessName, [Environment]::NewLine, $rollbackHint)
        }
        throw ("No advancing [HEARTBEAT] appeared in '{0}' within 25 s. The proxy DLL may not be loaded, or the frames are missing.{1}{2}" -f $tracePath, [Environment]::NewLine, $rollbackHint)
    }
    $alive = @(Get-IsolatedProcesses -Root $InstallDir)
    if ($alive.Count -eq 0) {
        throw ("'{0}' stopped while the heartbeat was being verified.{1}{2}" -f $ProcessName, [Environment]::NewLine, $rollbackHint)
    }
    Write-Detail ("Heartbeat OK: rendered_frames {0} -> {1}" -f $heartbeat.First.RenderedFrames, $heartbeat.Second.RenderedFrames)
    Write-Detail ("Last heartbeat: {0}" -f $heartbeat.Second.Line)
}

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
Write-Host ''
if ($NoLaunch) {
    Write-Host 'Installation completed (not launched).' -ForegroundColor Green
}
else {
    Write-Host 'Installation completed and verified.' -ForegroundColor Green
}
Write-Host ("  Isolated folder : {0}" -f $InstallDir)
Write-Host ("  Proxy DLL       : {0}" -f (Join-Path $InstallDir $LibraryName))
Write-Host ("  Original DLL    : {0}" -f (Join-Path $InstallDir $OriginalLibraryName))
Write-Host ("  Aurora frames   : {0}" -f $framesDir)
Write-Host ("  Runtime config  : {0}\aurora\mode.txt (optional, see scripts\switch-mode.ps1)" -f $InstallDir)
Write-Host ''
Write-Host 'Isolation guarantee: the official folder in Program Files is untouched.' -ForegroundColor Green
Write-Host ("  Source folder   : {0} (read-only for this installer)" -f $SourceDir)
Write-Host ("  Rollback        : .\scripts\uninstall.ps1  restores the official application instantly.")
