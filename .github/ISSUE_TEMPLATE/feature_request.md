---
name: Feature request
about: Suggest a new mode, a visual option, or a tooling improvement
title: "[Feature] "
labels: enhancement
assignees: ''
---

## Problem

What are you trying to do that the project does not do today? Describe the
situation rather than the implementation.

## Proposed Solution

What you would like to happen. If it maps to an existing file, name it
(`src/proxy.cpp`, `tools/generate_aurora.py`, `scripts/switch-mode.ps1`, or a
doc in `docs/`).

## Alternatives Considered

Other approaches you thought about, including doing nothing.

## Scope Check

Please tick the constraints this request respects. A request that cannot tick
every box will need a redesign before it can be merged.

- [ ] **RAM only.** The change does not emit `BGPIC`, `BGCLE`, or any other persistent flash command.
- [ ] **Isolated install.** The change does not write to `C:\Program Files (x86)\Stream Dock AJAZZ Global`.
- [ ] **No vendor binaries.** The change does not require committing a DLL, an EXE, an export table, or extracted artwork.
- [ ] **No personal data.** Any example paths, names, or logs in the request or the docs use generic placeholders.
- [ ] **Portable.** Any new file path is resolved relative to the DLL's own directory, not hardcoded.
- [ ] **Deterministic.** Any generator change still produces byte-identical output for the same inputs.

## Extra Detail

Sketches, mock-ups, the mode or frame you would want it in, and how you would
verify it. If you are willing to implement it yourself, say so here.
