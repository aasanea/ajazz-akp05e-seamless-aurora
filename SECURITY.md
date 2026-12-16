# Security Policy

## Supported Versions

This project is distributed as source code only. "Versions" therefore means the
current state of the `main` branch and the most recent tagged release.

| Version | Supported |
| :--- | :---: |
| `main` (latest commit) | ✅ |
| Latest tagged release | ✅ |
| Older tags / forks | ❌ |

## What This Project Does (and Does Not Do)

Understanding the scope makes triage faster:

- **No vendor binaries are shipped.** The repository contains no DLL, EXE, object
  file, export table, or firmware image belonging to the device vendor. The
  proxy DLL is compiled on your machine against **your own** legally installed
  copy of the official application (`tools/gen_exports.py` reads the export
  table of your local `SDLibrary1.dll` and emits a local `exports.h`).
- **No flash writes.** The compositor only emits volatile RAM image transfers
  (`type=5 BAT`) and a commit marker (`type=13 STP`). It never emits `BGPIC`,
  `BGCLE`, or any other persistent-storage command, so it cannot overwrite the
  device's flash-resident artwork.
- **No network code, no telemetry, no auto-update.** Nothing in `src/`, `tools/`,
  or `scripts/` opens a socket or phones home. The proxy writes exactly two files
  at runtime, both inside its own `aurora\` directory: `trace.log` and, when a
  mode change is requested, `mode.txt`.
- **Isolated install.** `scripts/install.ps1` mirrors the official application
  into `%LOCALAPPDATA%\AJAZZ-Seamless` and never writes to
  `C:\Program Files (x86)\Stream Dock AJAZZ Global`.

## Reporting a Vulnerability

**Please do not open a public issue for a security problem.**

Use GitHub's private vulnerability reporting:

1. Open the repository on GitHub.
2. Go to **Security → Advisories → Report a vulnerability**
   (`/security/advisories/new`).
3. Describe the issue, the affected file(s), and a minimal reproduction.

You can expect an initial acknowledgement within a few days. If the report is
valid, a fix and a coordinated advisory will be prepared before details are made
public. Credit will be given unless you prefer otherwise.

## In Scope

- Memory-safety defects in `src/proxy.cpp` (out-of-bounds access, use-after-free,
  integer overflow in buffer sizing, unchecked lengths read from device packets).
- Handle/lifetime bugs in the DLL proxy: loader-lock violations in `DllMain`,
  deadlocks between the send path and the animation thread, or leaks of
  `QByteArray` allocations.
- Path handling flaws in `tools/*.py` or `scripts/*.ps1` that could cause writes
  outside the chosen install directory (for example path traversal via
  `-InstallDir` or an output flag).
- Anything that could cause an unintended **persistent** write to the device
  (that is, any path that reaches `BGPIC`/`BGCLE` or the flash command surface).

## Out of Scope

- Vulnerabilities in the official Stream Dock application, in the vendor DLL, in
  Qt, or in the device firmware itself. Report those to the respective vendor.
- Issues that require an attacker to already have local administrator rights or
  the ability to replace files in the install directory.
- The absence of a code-signing certificate. An unsigned, self-built DLL is
  expected; see [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md) for how to
  verify what you built.
- Denial of service caused by deleting or corrupting the generated
  `aurora\frames\` files on your own machine.

## Hardening Notes for Reviewers

- `DllMain` only records the module handle and raises a stop flag on detach; it
  never waits on a thread or takes a blocking lock (OS loader-lock rule).
- Every packet emission is serialized by a single mutex (`g_send_mu`); the
  compositor never calls back into the vendor DLL while holding `g_comp_mu`.
- All payload lengths read from device packets are validated before use, and
  every encoded JPEG is rejected if it reaches the 65,500-byte hard ceiling.
- Run `scripts\build.ps1` yourself to reproduce the binary from source, then
  compare the SHA-256 of your build with the one you are asked to trust.
