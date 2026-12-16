# Contributing

Thanks for wanting to improve **AJAZZ AKP05E — Seamless Aurora**. This document
covers the rules that keep the project publishable: no vendor binaries, no
personal data, and a build that anyone can reproduce from source.

## Ground Rules

1. **Never commit vendor binaries or derived artifacts.** `SDLibrary1.dll`,
   `SDLibrary1_orig.dll`, any `*.exe`, `Qt5*.dll`, `exports.h`, `*.obj`, `*.lib`,
   `*.exp`, `*.raw`, and generated `aurora/` folders must stay out of every commit.
   `.gitignore` already blocks them; do not force-add them.
2. **Never commit personal or machine-specific data.** No absolute user paths
   (a user-folder path under a drive letter), no project paths rooted at a drive
   letter, no IP addresses, no e-mail addresses, no account or plugin names, no
   `trace.log` captures, no tokens.
   Use the placeholders the docs already use:
   `<YOUR_INSTALL_DIR>`, `%LOCALAPPDATA%\AJAZZ-Seamless`,
   `%APPDATA%\HotSpot\StreamDock\`.
3. **Do not redistribute vendor assets.** Do not paste disassembly dumps,
   export tables, or extracted images from the official application. Describe the
   behaviour instead, and point at the tool that reproduces it locally.
4. **Stay in RAM.** Any change that emits a persistent command (`BGPIC`, `BGCLE`,
   or anything that writes flash) will be rejected. The zero-brick guarantee is
   the reason this project exists.
5. **Keep the install isolated.** Scripts must never write to
   `C:\Program Files (x86)\Stream Dock AJAZZ Global`. Everything the user owns
   lives under the chosen `-InstallDir` (default
   `%LOCALAPPDATA%\AJAZZ-Seamless`).

## Workflow

```bash
git clone https://github.com/<your-fork>/ajazz-akp05e-seamless-aurora.git
cd ajazz-akp05e-seamless-aurora
git switch -c fix/short-description
```

Work on one topic per branch. Keep the diff focused: a bug fix should not also
reformat an unrelated file.

```bash
# build locally (needs the official app installed, MSVC x64 Build Tools, Python 3.10+)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\build.ps1
```

Then open a pull request against `main` and describe:

- **What** changed and **why**.
- Which mode(s) you exercised (`ANIM_FULL`, `ANIM_STRIP`, `STATIC`, `BYPASS`).
- The relevant `[HEARTBEAT]` line from `aurora\trace.log` before and after, with
  paths scrubbed.

## Pre-Submit Checks

Run these before pushing; CI-style review is done by hand, so a clean local pass
saves a round trip.

```powershell
# 1. PowerShell scripts must parse with zero errors
Get-ChildItem scripts\*.ps1 | ForEach-Object {
    $e = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($_.FullName, [ref]$null, [ref]$e)
    if ($e.Count) { Write-Host "FAIL $($_.Name)"; $e | ForEach-Object { Write-Host $_ } }
    else { Write-Host "OK   $($_.Name)" }
}

# 2. Python tools must compile
python -m py_compile tools\gen_exports.py tools\generate_aurora.py tools\generate_showcase_media.py

# 3. C++ must build clean (0 warnings, 0 errors, 1,278 exports)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\build.ps1
```

Also grep your branch for leaked identifiers before you push: absolute drive
paths, private IP ranges, e-mail addresses, and account names. The expected
result is no matches. If a doc needs to show a path, use a placeholder such as
`<YOUR_INSTALL_DIR>` or `%LOCALAPPDATA%\AJAZZ-Seamless`.

## Style Guide

- **C++** (`src/proxy.cpp`): C++17, MSVC x64, `/W3` clean. Comment the *why*, not
  the *what*. Any new lock acquisition must state its order relative to
  `g_send_mu` and `g_comp_mu`.
- **Python** (`tools/*.py`): Python 3.10+, standard library plus `numpy` and
  `Pillow` only. Every tool must run with no arguments beyond the ones documented
  in the README, and must be deterministic (same inputs → byte-identical frames).
- **PowerShell** (`scripts/*.ps1`): PowerShell 5.1 compatible. Never use
  `&&`/`||`, ternary operators, or `??` — they are PowerShell 7+ only. Always
  quote paths (they contain spaces).
- **Markdown**: English docs in `README.md` and `docs/*.md`; the Arabic mirror is
  `README.ar.md`. Keep fenced code blocks, Mermaid diagrams, and wide tables
  outside `<div dir="rtl">` blocks so GitHub renders them without BiDi scrambling.
  Bilingual changes must update both files in the same pull request.

## Commit Messages

Use a short imperative subject, optionally scoped:

```
proxy: reset dirty keys on clear-all
docs: document STP settle window
tools: accept 560x224 upper backgrounds
```

## Reporting Bugs and Requesting Features

Use the issue templates in `.github/ISSUE_TEMPLATE/`. Include the heartbeat
line, the active mode, your Windows build, and the MSVC toolset version. Redact
anything machine-specific before posting.

## License

By contributing you agree that your changes are released under the MIT License
in [LICENSE](LICENSE), and that you have the right to submit them.
