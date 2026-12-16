---
name: Bug report
about: Report something that is broken, glitched, or slower than the benchmarks
title: "[Bug] "
labels: bug
assignees: ''
---

## Summary

One or two sentences describing what went wrong.

## Environment

| Item | Value |
| :--- | :--- |
| Windows version | (for example `Windows 11 23H2 x64`) |
| Official Stream Dock app version | |
| Install directory | `%LOCALAPPDATA%\AJAZZ-Seamless` (change if different) |
| MSVC Build Tools version | (output of `cl` banner or Visual Studio installer) |
| Python version | (output of `python --version`) |
| Active mode | `ANIM_FULL` / `ANIM_STRIP` / `STATIC` / `BYPASS` |
| `mode.txt` contents | (paste it, or write "absent") |

## Steps to Reproduce

1.
2.
3.

## Expected Behaviour

What you expected to see.

## Actual Behaviour

What you saw instead. Attach a screenshot or short clip if the strip or the upper
keys look wrong. For a garbled strip, a photo of the panel is more useful than a
screen capture.

## Diagnostics

Paste the most recent `[HEARTBEAT]` lines from
`<YOUR_INSTALL_DIR>\aurora\trace.log` (usually two or three lines are enough),
plus any `[ERROR]` or `[BACKPRESSURE]` lines. This is a plain-text log; open it in
any editor and copy the last twenty lines.

```text
[HEARTBEAT] rendered_frames=... frame=... target_fps=... real_fps=... upper_per_tick=... strip_jpg=... upper_bytes=... upper_sent=... avg_build_ms=... avg_drain_ms=... backpressure=...
```

Also state which items in this checklist you already confirmed:

- [ ] `powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\build.ps1` completes with 0 warnings and 0 errors.
- [ ] `aurora\frames\strip_00.raw` exists and is `268800` bytes.
- [ ] `aurora\frames\upper_00.raw` exists and is `376320` bytes.
- [ ] The reports above came from a clean relaunch of the isolated copy, not the stock app.
- [ ] I have checked that `C:\Program Files (x86)\Stream Dock AJAZZ Global` was not modified.

## Anything Else

Other context, or what you already tried.
