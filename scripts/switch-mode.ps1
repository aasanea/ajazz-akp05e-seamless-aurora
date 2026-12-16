#Requires -Version 5.1
<#
.SYNOPSIS
    Switches the runtime mode of the isolated seamless-aurora proxy.

.DESCRIPTION
    Writes -InstallDir\aurora\mode.txt as UTF-8 without BOM with exactly three
    lines:

        <MODE>
        FPS=<n>
        UPPER_PER_TICK=<n>

    and then (unless -NoRestart) restarts the isolated 'Stream Dock AJAZZ'
    instance from -InstallDir and verifies that the new mode is live:

      ANIM_FULL  (default) FPS=10, UPPER_PER_TICK=10 : full-device animation
      ANIM_STRIP (default) FPS=12, UPPER_PER_TICK=0  : strip animated, upper keys static
      STATIC                                 : single seamless static frame
      BYPASS                                 : untouched passthrough to SDLibrary1_orig.dll

    STATIC and BYPASS always write FPS=0 and UPPER_PER_TICK=0 because the proxy
    forces those values for non-animated modes.

    Restart verification:
      * ANIM_FULL / ANIM_STRIP : a fresh [HEARTBEAT] line appears in
        -InstallDir\aurora\trace.log and rendered_frames advances.
      * STATIC / BYPASS        : the proxy logs no heartbeats in these modes, so
        the script verifies that a fresh initialization block was appended to
        trace.log after the restart instead.

    Only processes that run from -InstallDir are stopped. Other installations
    (for example the official copy in Program Files) are never touched. If such
    an instance is running, the script stops with instructions.

    mode.txt is written UTF-8 without BOM and read back and compared before the
    restart, so a partial write can never reach the proxy.

.PARAMETER Mode
    Runtime mode: ANIM_FULL, ANIM_STRIP, STATIC or BYPASS. Default: ANIM_FULL

.PARAMETER Fps
    Target frames per second for the animated modes, 1..15.
    Default: 10 (ANIM_FULL) / 12 (ANIM_STRIP). Ignored by STATIC and BYPASS.

.PARAMETER UpperPerTick
    Upper-key frames sent per tick, 0..10.
    Default: 10 (ANIM_FULL) / 0 (ANIM_STRIP). Ignored by STATIC and BYPASS.

.PARAMETER InstallDir
    Isolated installation folder written by scripts\install.ps1.
    Default: %LOCALAPPDATA%\AJAZZ-Seamless

.PARAMETER NoRestart
    Write and verify mode.txt only; do not restart the isolated application.

.EXAMPLE
    .\scripts\switch-mode.ps1 -Mode ANIM_FULL

    Restores the default full-device animation (10 FPS, 10 upper keys per tick).

.EXAMPLE
    .\scripts\switch-mode.ps1 -Mode ANIM_STRIP -Fps 12

    Animates the 800x112 strip only and leaves the upper keys static.

.EXAMPLE
    .\scripts\switch-mode.ps1 -Mode STATIC -NoRestart

    Writes FPS=0 / UPPER_PER_TICK=0 for a static seamless frame without restarting.

.EXAMPLE
    .\scripts\switch-mode.ps1 -Mode BYPASS

    Disables the compositor (untouched passthrough) and restarts the isolated app.

.NOTES
    Requires: Windows 10/11, PowerShell 5.1+.
    This script RESTARTS the isolated application; the deck display is
    interrupted for a few seconds.
#>
[CmdletBinding()]
param(
    [ValidateSet('ANIM_FULL', 'ANIM_STRIP', 'STATIC', 'BYPASS')]
    [string]$Mode = 'ANIM_FULL',

    [ValidateRange(1, 15)]
    [int]$Fps = 10,

    [ValidateRange(0, 10)]
    [int]$UpperPerTick = 10,

    [string]$InstallDir = '',

    [switch]$NoRestart
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$ProcessName = 'Stream Dock AJAZZ'
$ExeName = 'Stream Dock AJAZZ.exe'
$HeartbeatTimeoutSeconds = 25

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
    param([Parameter(Mandatory = $true)][string]$Root)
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
    throw ("Another '{0}' instance is running outside '{1}': {2}. Close it manually and re-run; this script only restarts the isolated instance from '{1}'." -f $ProcessName, $Root, ($descriptions -join '; '))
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

function Get-TraceLength {
    param([Parameter(Mandatory = $true)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return [int64]0 }
    return [int64](Get-Item -LiteralPath $Path).Length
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

function Wait-NewTraceText {
    param(
        [Parameter(Mandatory = $true)][string]$TracePath,
        [int64]$Offset = 0,
        [int]$TimeoutSeconds = 25
    )
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        $text = Read-TraceTextFrom -Path $TracePath -Offset $Offset
        if ($text.Trim().Length -gt 0) { return $text }
        Start-Sleep -Milliseconds 500
    }
    return $null
}

# ---------------------------------------------------------------------------
# Resolve the effective mode values
# ---------------------------------------------------------------------------
$fpsExplicit = $PSBoundParameters.ContainsKey('Fps')
$upperExplicit = $PSBoundParameters.ContainsKey('UpperPerTick')
$effectiveFps = $Fps
$effectiveUpper = $UpperPerTick

switch ($Mode) {
    'ANIM_FULL' {
        if (-not $fpsExplicit) { $effectiveFps = 10 }
        if (-not $upperExplicit) { $effectiveUpper = 10 }
    }
    'ANIM_STRIP' {
        if (-not $fpsExplicit) { $effectiveFps = 12 }
        if (-not $upperExplicit) { $effectiveUpper = 0 }
    }
    default {
        if ($fpsExplicit -or $upperExplicit) {
            Write-Warning ("Mode '{0}' runs without animation; -Fps/-UpperPerTick are ignored and FPS=0, UPPER_PER_TICK=0 are written." -f $Mode)
        }
        $effectiveFps = 0
        $effectiveUpper = 0
    }
}

if ($effectiveFps -lt 0) { $effectiveFps = 0 }
if ($effectiveUpper -lt 0) { $effectiveUpper = 0 }

$InstallDir = Get-NormalizedDir $InstallDir
$auroraDir = Join-Path $InstallDir 'aurora'
$modePath = Join-Path $auroraDir 'mode.txt'
$tracePath = Join-Path $auroraDir 'trace.log'
$exePath = Join-Path $InstallDir $ExeName

$rollbackHint = ("Restore the previous mode by re-running this script with the old -Mode value. To leave the isolated installation entirely, run '{0}\uninstall.ps1'." -f $PSScriptRoot)

# ---------------------------------------------------------------------------
# Banner
# ---------------------------------------------------------------------------
Write-Host ''
Write-Host 'AJAZZ AKP05E - seamless aurora mode switch' -ForegroundColor White
Write-Host ("  Install folder : {0}" -f $InstallDir)
Write-Host ("  Mode           : {0}" -f $Mode)
Write-Host ("  FPS            : {0}" -f $effectiveFps)
Write-Host ("  UPPER_PER_TICK : {0}" -f $effectiveUpper)
Write-Host ("  Restart        : {0}" -f (-not $NoRestart))

# ---------------------------------------------------------------------------
# 1) Validate the isolated installation
# ---------------------------------------------------------------------------
Write-StepLog -Step 1 -Total 4 -Message 'Checking the isolated installation'

if (-not (Test-Path -LiteralPath $InstallDir)) {
    throw ("Isolated installation folder not found: '{0}'. Run scripts\install.ps1 first." -f $InstallDir)
}
if (-not (Test-Path -LiteralPath $exePath)) {
    throw ("'{0}' was not found in '{1}'. Run scripts\install.ps1 first." -f $ExeName, $InstallDir)
}
if (-not (Test-Path -LiteralPath $auroraDir)) {
    $null = New-Item -ItemType Directory -Path $auroraDir -Force
    Write-Detail ("Created: {0}" -f $auroraDir)
}
Write-Detail 'Isolated installation found.'

# ---------------------------------------------------------------------------
# 2) Write and verify mode.txt (UTF-8 without BOM)
# ---------------------------------------------------------------------------
Write-StepLog -Step 2 -Total 4 -Message 'Writing aurora\mode.txt (UTF-8 without BOM)'

if ($NoRestart) {
    Write-Warning ("Mode '{0}' will be written to '{1}'. -NoRestart was given, so the running application is NOT restarted and keeps its current mode until the next start." -f $Mode, $modePath)
}
else {
    Write-Warning ("RESTART: the isolated '{0}' instance from '{1}' will be stopped and relaunched. The deck display is interrupted for a few seconds." -f $ProcessName, $InstallDir)
}

$modeLines = @(
    $Mode
    ('FPS={0}' -f $effectiveFps)
    ('UPPER_PER_TICK={0}' -f $effectiveUpper)
)
$modeText = ($modeLines -join "`n") + "`n"
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($modePath, $modeText, $utf8NoBom)

# Read back: exact text, no BOM.
$bytes = [System.IO.File]::ReadAllBytes($modePath)
if (($bytes.Length -ge 3) -and ($bytes[0] -eq 0xEF) -and ($bytes[1] -eq 0xBB) -and ($bytes[2] -eq 0xBF)) {
    throw ("'{0}' was written with a UTF-8 BOM. Aborting before the restart." -f $modePath)
}
$readBack = [System.IO.File]::ReadAllText($modePath, $utf8NoBom)
if ($readBack -ne $modeText) {
    throw ("Read-back mismatch for '{0}'. Aborting before the restart." -f $modePath)
}
Write-Detail ("Wrote {0} ({1} bytes, UTF-8 without BOM)" -f $modePath, $bytes.Length)
foreach ($line in $modeLines) { Write-Detail $line }

# ---------------------------------------------------------------------------
# 3) Restart the isolated instance (unless -NoRestart)
# ---------------------------------------------------------------------------
if ($NoRestart) {
    Write-StepLog -Step 3 -Total 4 -Message 'Skipping the restart (-NoRestart)'
    Write-Detail 'The new mode takes effect the next time the isolated application starts.'
    $skippedRestart = $true
}
else {
    $skippedRestart = $false
    Write-StepLog -Step 3 -Total 4 -Message 'Restarting the isolated application'
    Stop-IsolatedInstances -Root $InstallDir
    Assert-NoForeignInstances -Root $InstallDir
    Write-Detail 'No other instance is running.'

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
        throw ("'{0}' is not running 5 s after the restart.{1}{2}" -f $ExeName, [Environment]::NewLine, $rollbackHint)
    }
    $launchedIds = @($isolated | ForEach-Object { $_.Id })
    Write-Detail ("Running from isolated folder: PID {0}" -f ($launchedIds -join ', '))

    # -----------------------------------------------------------------------
    # 4) Verify that the requested mode is live
    # -----------------------------------------------------------------------
    $animated = ($Mode -eq 'ANIM_FULL') -or ($Mode -eq 'ANIM_STRIP')
    if ($animated) {
        Write-StepLog -Step 4 -Total 4 -Message 'Verifying the fresh [HEARTBEAT] and advancing rendered_frames (up to 25 s)'
        $heartbeat = Wait-HeartbeatAdvance -TracePath $tracePath -Offset $traceOffset -TimeoutSeconds $HeartbeatTimeoutSeconds
        if ($null -eq $heartbeat) {
            $alive = @(Get-IsolatedProcesses -Root $InstallDir)
            if ($alive.Count -eq 0) {
                throw ("'{0}' exited before the proxy reported a heartbeat.{1}{2}" -f $ProcessName, [Environment]::NewLine, $rollbackHint)
            }
            throw ("No advancing [HEARTBEAT] appeared in '{0}' within {1} s after the restart. Check that the aurora frames exist and that -Mode '{2}' matches the installation.{3}{4}" -f $tracePath, $HeartbeatTimeoutSeconds, $Mode, [Environment]::NewLine, $rollbackHint)
        }
        $alive = @(Get-IsolatedProcesses -Root $InstallDir)
        if ($alive.Count -eq 0) {
            throw ("'{0}' stopped while the heartbeat was being verified.{1}{2}" -f $ProcessName, [Environment]::NewLine, $rollbackHint)
        }
        Write-Detail ("Heartbeat OK: rendered_frames {0} -> {1}" -f $heartbeat.First.RenderedFrames, $heartbeat.Second.RenderedFrames)
        Write-Detail ("Last heartbeat: {0}" -f $heartbeat.Second.Line)
    }
    else {
        Write-StepLog -Step 4 -Total 4 -Message 'Verifying the fresh proxy initialization in trace.log (up to 25 s)'
        $newText = Wait-NewTraceText -TracePath $tracePath -Offset $traceOffset -TimeoutSeconds $HeartbeatTimeoutSeconds
        if ($null -eq $newText) {
            $alive = @(Get-IsolatedProcesses -Root $InstallDir)
            if ($alive.Count -eq 0) {
                throw ("'{0}' exited before the proxy wrote to '{1}'.{2}{3}" -f $ProcessName, $tracePath, [Environment]::NewLine, $rollbackHint)
            }
            throw ("No fresh proxy log output appeared in '{0}' within {1} s after the restart. Check that the proxy DLL is the loaded library.{2}{3}" -f $tracePath, $HeartbeatTimeoutSeconds, [Environment]::NewLine, $rollbackHint)
        }
        $alive = @(Get-IsolatedProcesses -Root $InstallDir)
        if ($alive.Count -eq 0) {
            throw ("'{0}' stopped while the restart was being verified.{1}{2}" -f $ProcessName, [Environment]::NewLine, $rollbackHint)
        }
        if ($newText -match ('mode\s*=\s*' + [regex]::Escape($Mode))) {
            Write-Detail ("Proxy initialization reports mode={0}." -f $Mode)
        }
        else {
            Write-Detail ("Proxy log updated; mode '{0}' produces no [HEARTBEAT] lines (animation thread idle)." -f $Mode)
        }
        Write-Detail 'Restart verified (fresh trace.log output after the relaunch).'
    }
}

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
Write-Host ''
if ($skippedRestart) {
    Write-Host ("Mode '{0}' written (restart skipped)." -f $Mode) -ForegroundColor Green
}
else {
    Write-Host ("Mode '{0}' is active on the isolated instance." -f $Mode) -ForegroundColor Green
}
Write-Host ("  Config file : {0} ({1} bytes, UTF-8 without BOM)" -f $modePath, $bytes.Length)
Write-Host ("  Values      : {0} | FPS={1} | UPPER_PER_TICK={2}" -f $Mode, $effectiveFps, $effectiveUpper)
Write-Host ("  Install     : {0}" -f $InstallDir)
Write-Host '  Program Files was not modified.'
