#Requires -Version 5.1
<#
.SYNOPSIS
    Builds the SDLibrary1.dll proxy that renders the seamless 800x112 aurora compositor.

.DESCRIPTION
    Turnkey build pipeline for the AJAZZ AKP05E seamless-aurora proxy:

      1. Checks the repository layout and the original SDLibrary1.dll (-OrigDll).
         The original DLL is only READ, never modified.
      2. Locates the MSVC x64 build tools (vswhere.exe first, then the usual
         Build Tools / Visual Studio installation folders).
      3. Runs tools\gen_exports.py to emit build\exports.h, a forwarding export
         table that re-exports every symbol of the original DLL through
         SDLibrary1_orig.dll except the three hooked entry points.
      4. Compiles src\proxy.cpp with MSVC x64:
             cl /nologo /LD /O2 /EHsc /W3 /D_CRT_SECURE_NO_WARNINGS /I <BuildDir>
                src\proxy.cpp /Fe:<OutDll> /link /NOLOGO gdiplus.lib ole32.lib
      5. Runs dumpbin /EXPORTS on the result and verifies that the DLL exports
         the expected 1,278 entry points (unless -SkipExportCheck is given).

    Nothing is ever written to Program Files; every build artifact lands in
    -BuildDir. The script is idempotent: re-running it rebuilds from scratch and
    overwrites the previous outputs.

.PARAMETER OrigDll
    Path to the original, legally installed SDLibrary1.dll that the proxy wraps.
    Default: C:\Program Files (x86)\Stream Dock AJAZZ Global\SDLibrary1.dll

.PARAMETER BuildDir
    Folder for exports.h, proxy.obj and the compiled DLL. Created when missing.
    Default: <repository root>\build

.PARAMETER OutDll
    Path of the compiled proxy DLL. Default: <BuildDir>\SDLibrary1.dll

.PARAMETER SkipExportCheck
    Skip the dumpbin export-count verification (useful while iterating on the
    proxy sources or when dumpbin is unavailable).

.EXAMPLE
    .\scripts\build.ps1

    Builds .\build\SDLibrary1.dll from the default original DLL.

.EXAMPLE
    .\scripts\build.ps1 -OrigDll 'C:\Scratch\SDLibrary1.dll' -BuildDir 'C:\Scratch\proxy-build'

    Builds into an alternate folder without touching the repository build folder.

.EXAMPLE
    .\scripts\build.ps1 -SkipExportCheck

    Compiles and skips the dumpbin export-count check.

.NOTES
    Requires: Windows 10/11, PowerShell 5.1+, MSVC x64 build tools, Python 3.
    This script only reads -OrigDll and writes inside -BuildDir.
#>
[CmdletBinding()]
param(
    [string]$OrigDll = 'C:\Program Files (x86)\Stream Dock AJAZZ Global\SDLibrary1.dll',

    [string]$BuildDir = '',

    [string]$OutDll = '',

    [switch]$SkipExportCheck
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$ExpectedExports = 1278
$BuildToolsUrl = 'https://visualstudio.microsoft.com/visual-cpp-build-tools/'

$RepoRoot = Split-Path -Parent $PSScriptRoot
if (-not $BuildDir) { $BuildDir = Join-Path $RepoRoot 'build' }
if (-not $OutDll) { $OutDll = Join-Path $BuildDir 'SDLibrary1.dll' }
$BuildDir = [System.IO.Path]::GetFullPath($BuildDir)
$OutDll = [System.IO.Path]::GetFullPath($OutDll)

$ProxySource = Join-Path $RepoRoot 'src\proxy.cpp'
$GenExports = Join-Path $RepoRoot 'tools\gen_exports.py'
$ExportsHeader = Join-Path $BuildDir 'exports.h'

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

function Invoke-BatchFile {
    param([Parameter(Mandatory = $true)][string]$BatchPath)
    $shell = $env:ComSpec
    if (-not $shell) { $shell = 'cmd.exe' }
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & $shell /d /c $BatchPath
        $code = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previous
    }
    return $code
}

function Get-VsWhereExe {
    $candidates = @()
    $pf86 = [Environment]::GetEnvironmentVariable('ProgramFiles(x86)')
    if (-not $pf86) { $pf86 = 'C:\Program Files (x86)' }
    $candidates += (Join-Path $pf86 'Microsoft Visual Studio\Installer\vswhere.exe')
    $pf = [Environment]::GetEnvironmentVariable('ProgramFiles')
    if ($pf) { $candidates += (Join-Path $pf 'Microsoft Visual Studio\Installer\vswhere.exe') }
    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate) { return $candidate }
    }
    return $null
}

function Resolve-MsvcInstallPath {
    # 1) Ask vswhere for an installation that carries the x64 C++ toolset.
    $vswhere = Get-VsWhereExe
    if ($vswhere) {
        Write-Detail ("vswhere: {0}" -f $vswhere)
        $vswhereArgs = @(
            '-latest',
            '-products', '*',
            '-requires', 'Microsoft.VisualStudio.Component.VC.Tools.x86.x64',
            '-property', 'installationPath'
        )
        $previous = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            $instances = & $vswhere @vswhereArgs
            $exitCode = $LASTEXITCODE
        }
        finally {
            $ErrorActionPreference = $previous
        }
        if ($exitCode -eq 0) {
            foreach ($line in @($instances)) {
                $candidate = ("{0}" -f $line).Trim()
                if (-not $candidate) { continue }
                $vcvars = Join-Path $candidate 'VC\Auxiliary\Build\vcvars64.bat'
                if (Test-Path -LiteralPath $vcvars) { return $candidate }
            }
        }
    }
    else {
        Write-Detail 'vswhere.exe was not found; scanning the usual installation folders.'
    }

    # 2) Fall back to the well-known Build Tools / Visual Studio folders.
    $bases = @()
    foreach ($key in @('ProgramFiles(x86)', 'ProgramFiles')) {
        $value = [Environment]::GetEnvironmentVariable($key)
        if ($value -and (Test-Path -LiteralPath $value)) {
            $bases += (Join-Path $value 'Microsoft Visual Studio')
        }
    }
    $editions = @(
        '18\BuildTools', '18\Community', '18\Professional', '18\Enterprise',
        '2022\BuildTools', '2022\Community', '2022\Professional', '2022\Enterprise',
        '2019\BuildTools', '2019\Community', '2019\Professional', '2019\Enterprise',
        '2017\BuildTools'
    )
    foreach ($base in $bases) {
        foreach ($edition in $editions) {
            $candidate = Join-Path $base $edition
            if (Test-Path -LiteralPath (Join-Path $candidate 'VC\Auxiliary\Build\vcvars64.bat')) {
                return $candidate
            }
        }
    }
    return $null
}

function Get-ExportCount {
    param([Parameter(Mandatory = $true)][string]$Text)
    $lines = @([regex]::Split($Text, '\r?\n'))
    $inTable = $false
    $count = 0
    foreach ($line in $lines) {
        if (-not $inTable) {
            if ($line -match 'ordinal\s+hint\s+RVA\s+name') { $inTable = $true }
            continue
        }
        if ($line -match '^\s*Summary\s*$') { break }
        if ($line -match '^\s*\d+\s+[0-9A-Fa-f]+\s+(?:[0-9A-Fa-f]+\s+)?\S+') { $count++ }
    }
    if ($count -eq 0) {
        $match = [regex]::Match($Text, '(\d+)\s+number of names')
        if ($match.Success) { $count = [int]$match.Groups[1].Value }
    }
    return $count
}

# ---------------------------------------------------------------------------
# Banner
# ---------------------------------------------------------------------------
Write-Host ''
Write-Host 'AJAZZ AKP05E - seamless aurora proxy build' -ForegroundColor White
Write-Host ("  Repository   : {0}" -f $RepoRoot)
Write-Host ("  Original DLL : {0}" -f $OrigDll)
Write-Host ("  Build folder : {0}" -f $BuildDir)
Write-Host ("  Output DLL   : {0}" -f $OutDll)

# ---------------------------------------------------------------------------
# 1) Inputs
# ---------------------------------------------------------------------------
Write-StepLog -Step 1 -Total 5 -Message 'Checking inputs'

if (-not (Test-Path -LiteralPath $ProxySource)) {
    throw "Source file not found: '$ProxySource'. Run this script from a full copy of the repository."
}
Write-Detail ("Source       : {0}" -f $ProxySource)

if (-not (Test-Path -LiteralPath $GenExports)) {
    throw "Export generator not found: '$GenExports'. Run this script from a full copy of the repository."
}
Write-Detail ("Export tool  : {0}" -f $GenExports)

if (-not (Test-Path -LiteralPath $OrigDll)) {
    throw ("Original SDLibrary1.dll not found: '{0}'.{1}  Install the official stream dock application, or pass -OrigDll <path to SDLibrary1.dll>." -f $OrigDll, [Environment]::NewLine)
}
$OrigDll = (Resolve-Path -LiteralPath $OrigDll).Path
Write-Detail 'Original DLL found (read-only input).'

if (-not (Test-Path -LiteralPath $BuildDir)) {
    $null = New-Item -ItemType Directory -Path $BuildDir -Force
}
Write-Detail ("Build folder ready: {0}" -f $BuildDir)

$python = Resolve-Python
if ($null -eq $python) {
    throw "Python 3 was not found on PATH. tools\gen_exports.py is pure standard-library Python and needs a Python 3 interpreter."
}
$pythonDesc = $python.Exe
if (@($python.Prefix).Count -gt 0) { $pythonDesc = ("{0} {1}" -f $python.Exe, (@($python.Prefix) -join ' ')) }
Write-Detail ("Python       : {0}" -f $pythonDesc)

# ---------------------------------------------------------------------------
# 2) MSVC x64 build tools
# ---------------------------------------------------------------------------
Write-StepLog -Step 2 -Total 5 -Message 'Locating the MSVC x64 build tools'

$msvcPath = Resolve-MsvcInstallPath
if (-not $msvcPath) {
    throw ("MSVC x64 build tools were not found.{0}  Install 'Build Tools for Visual Studio' with the 'Desktop development with C++' workload{0}  (component: Microsoft.VisualStudio.Component.VC.Tools.x86.x64), then re-run this script.{0}  Download: {1}" -f [Environment]::NewLine, [Environment]::NewLine, [Environment]::NewLine, $BuildToolsUrl)
}
$vcvars = Join-Path $msvcPath 'VC\Auxiliary\Build\vcvars64.bat'
if (-not (Test-Path -LiteralPath $vcvars)) {
    throw ("vcvars64.bat was not found in the detected installation '{0}'.{1}  Install the 'Desktop development with C++' workload instead: {2}" -f $msvcPath, [Environment]::NewLine, $BuildToolsUrl)
}
Write-Detail ("MSVC install : {0}" -f $msvcPath)
Write-Detail ("Environment  : {0}" -f $vcvars)

# ---------------------------------------------------------------------------
# 3) Export table (exports.h)
# ---------------------------------------------------------------------------
Write-StepLog -Step 3 -Total 5 -Message 'Generating the forwarding export table (tools\gen_exports.py)'

if (Test-Path -LiteralPath $ExportsHeader) {
    Remove-Item -LiteralPath $ExportsHeader -Force
}
$genExit = Invoke-PythonScript -Python $python -ScriptPath $GenExports -ScriptArguments @('--dll', $OrigDll, '--out', $ExportsHeader)
if ($genExit -ne 0) {
    throw ("tools\gen_exports.py failed with exit code {0}. The original DLL may not be a valid SDLibrary1.dll export image." -f $genExit)
}
if (-not (Test-Path -LiteralPath $ExportsHeader)) {
    throw ("tools\gen_exports.py reported success but '{0}' was not created." -f $ExportsHeader)
}
Write-Detail ("Export header: {0}" -f $ExportsHeader)

# ---------------------------------------------------------------------------
# 4) Compile
# ---------------------------------------------------------------------------
Write-StepLog -Step 4 -Total 5 -Message 'Compiling src\proxy.cpp with MSVC x64 (cl /LD /O2 /EHsc /W3)'

if (Test-Path -LiteralPath $OutDll) {
    Remove-Item -LiteralPath $OutDll -Force
}

$compileBat = Join-Path $BuildDir '_compile.bat'
$compileLog = Join-Path $BuildDir '_compile.log'
$compileLines = @(
    '@echo off',
    'setlocal EnableExtensions',
    ('call "{0}" >nul 2>&1' -f $vcvars),
    'if errorlevel 1 exit /b 9001',
    ('cd /d "{0}"' -f $BuildDir),
    ('cl /nologo /LD /O2 /EHsc /W3 /D_CRT_SECURE_NO_WARNINGS /I "{0}" "{1}" /Fe:"{2}" /link /NOLOGO gdiplus.lib ole32.lib > "{3}" 2>&1' -f $BuildDir, $ProxySource, $OutDll, $compileLog),
    'exit /b %ERRORLEVEL%'
)
[System.IO.File]::WriteAllText($compileBat, (($compileLines -join "`r`n") + "`r`n"), [System.Text.Encoding]::ASCII)

$compileExit = -1
try {
    $compileExit = Invoke-BatchFile -BatchPath $compileBat
}
finally {
    if (Test-Path -LiteralPath $compileBat) {
        Remove-Item -LiteralPath $compileBat -Force -ErrorAction SilentlyContinue
    }
}

$compileText = ''
if (Test-Path -LiteralPath $compileLog) {
    $compileText = [System.IO.File]::ReadAllText($compileLog)
    Remove-Item -LiteralPath $compileLog -Force -ErrorAction SilentlyContinue
}
if ($compileText.Trim().Length -gt 0) {
    Write-Host ''
    Write-Host $compileText.TrimEnd()
    Write-Host ''
}

if ($compileExit -eq 9001) {
    throw ("Failed to initialize the MSVC x64 environment with '{0}'. Reinstall the 'Desktop development with C++' workload: {1}" -f $vcvars, $BuildToolsUrl)
}
if ($compileExit -ne 0) {
    throw ("MSVC compilation failed with exit code {0}. See the compiler output above." -f $compileExit)
}
if (-not (Test-Path -LiteralPath $OutDll)) {
    throw ("Compilation reported success but '{0}' was not created." -f $OutDll)
}

# ---------------------------------------------------------------------------
# 5) Export verification
# ---------------------------------------------------------------------------
$exportCount = -1
if ($SkipExportCheck) {
    Write-StepLog -Step 5 -Total 5 -Message 'Skipping the dumpbin export verification (-SkipExportCheck)'
    Write-Detail 'Export count was not verified.'
}
else {
    Write-StepLog -Step 5 -Total 5 -Message 'Verifying the export table with dumpbin /EXPORTS'

    $dumpBat = Join-Path $BuildDir '_dumpbin.bat'
    $dumpLog = Join-Path $BuildDir '_dumpbin.log'
    $dumpLines = @(
        '@echo off',
        'setlocal EnableExtensions',
        ('call "{0}" >nul 2>&1' -f $vcvars),
        'if errorlevel 1 exit /b 9001',
        ('dumpbin /EXPORTS "{0}" > "{1}" 2>&1' -f $OutDll, $dumpLog),
        'exit /b %ERRORLEVEL%'
    )
    [System.IO.File]::WriteAllText($dumpBat, (($dumpLines -join "`r`n") + "`r`n"), [System.Text.Encoding]::ASCII)

    $dumpExit = -1
    try {
        $dumpExit = Invoke-BatchFile -BatchPath $dumpBat
    }
    finally {
        if (Test-Path -LiteralPath $dumpBat) {
            Remove-Item -LiteralPath $dumpBat -Force -ErrorAction SilentlyContinue
        }
    }

    $dumpText = ''
    if (Test-Path -LiteralPath $dumpLog) {
        $dumpText = [System.IO.File]::ReadAllText($dumpLog)
        Remove-Item -LiteralPath $dumpLog -Force -ErrorAction SilentlyContinue
    }
    if ($dumpExit -ne 0) {
        if ($dumpText.Trim().Length -gt 0) { Write-Host $dumpText.TrimEnd() }
        throw ("dumpbin /EXPORTS failed with exit code {0}." -f $dumpExit)
    }

    $exportCount = Get-ExportCount -Text $dumpText
    Write-Detail ("Exports found : {0}" -f $exportCount)
    Write-Detail ("Exports wanted: {0}" -f $ExpectedExports)

    if ($exportCount -ne $ExpectedExports) {
        throw ("Export count mismatch: the compiled DLL exports {0} symbols but {1} were expected. Verify that -OrigDll points at the original SDLibrary1.dll, or re-run with -SkipExportCheck to ignore this check." -f $exportCount, $ExpectedExports)
    }
}

# ---------------------------------------------------------------------------
# Result summary
# ---------------------------------------------------------------------------
$dllItem = Get-Item -LiteralPath $OutDll
Write-Host ''
Write-Host 'Build completed successfully.' -ForegroundColor Green
Write-Host ("  Source        : {0}" -f $ProxySource)
Write-Host ("  Original DLL  : {0}" -f $OrigDll)
Write-Host ("  Export header : {0}" -f $ExportsHeader)
Write-Host ("  Output DLL    : {0}" -f $OutDll)
Write-Host ("  Output size   : {0:N0} bytes" -f $dllItem.Length)
if ($exportCount -ge 0) {
    Write-Host ("  Exports       : {0} (verified)" -f $exportCount)
}
else {
    Write-Host '  Exports       : not verified (-SkipExportCheck)'
}
Write-Host ''
Write-Host ("Next step: .\scripts\install.ps1  (installs the proxy into '%LOCALAPPDATA%\AJAZZ-Seamless' without touching Program Files)")
