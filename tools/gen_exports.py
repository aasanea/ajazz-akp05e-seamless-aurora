#!/usr/bin/env python3
"""Generate ``exports.h`` for the seamless-aurora proxy DLL.

The proxy DLL replaces the vendor's ``SDLibrary1.dll`` next to an isolated copy
of the original library (renamed ``SDLibrary1_orig.dll``).  To stay ABI
compatible it must export *exactly* the same symbol table as the original, so
this tool reads the original DLL's PE32+ export directory in pure Python (no
``dumpbin``, no MSVC toolchain required) and emits one MSVC linker pragma per
export:

    #pragma comment(linker, "/export:<symbol>=SDLibrary1_orig.<symbol>,@<ord>")

Three symbols are not forwarded but redirected to the compositor's own hooks
(see ``src/proxy.cpp``)::

    ?appendSendData@SDDevice@@QEAAHAEBUImageStruct@@_N@Z          -> hook_appendSendData_single
    ?appendSendData@SDDevice@@QEAAHAEBV?$QList@UImageStruct@@@@_N@Z -> hook_appendSendData_list
    ?addClearAllCommand@SDDevice@@QEAAXXZ                         -> hook_addClearAllCommand

Usage::

    python tools/gen_exports.py
    python tools/gen_exports.py --dll "C:/Program Files (x86)/Stream Dock AJAZZ Global/SDLibrary1.dll" --out build/exports.h

The generated header is a build artifact: it is written to ``build/`` by
default and must never be committed to source control.
"""
from __future__ import annotations

import argparse
import struct
import sys
from pathlib import Path
from typing import NamedTuple

#: Default vendor library installed by the device software.
DEFAULT_DLL = Path(r"C:\Program Files (x86)\Stream Dock AJAZZ Global\SDLibrary1.dll")

#: Repository root (tools/ lives directly below it).
REPO_ROOT = Path(__file__).resolve().parent.parent

#: Build directory holding the generated header (consumed via ``/I build``).
DEFAULT_OUT = REPO_ROOT / "build" / "exports.h"

#: Name of the renamed original library the exports are forwarded to.
ORIG_MODULE = "SDLibrary1_orig.dll"
ORIG_BASENAME = "SDLibrary1_orig"

#: Mangled symbols that are intercepted by src/proxy.cpp instead of forwarded.
HOOKS: dict[str, str] = {
    "?appendSendData@SDDevice@@QEAAHAEBUImageStruct@@_N@Z": "hook_appendSendData_single",
    "?appendSendData@SDDevice@@QEAAHAEBV?$QList@UImageStruct@@@@_N@Z": "hook_appendSendData_list",
    "?addClearAllCommand@SDDevice@@QEAAXXZ": "hook_addClearAllCommand",
}

IMAGE_FILE_MACHINE_AMD64 = 0x8664
PE32PLUS_MAGIC = 0x20B
EXPORT_DIRECTORY_INDEX = 0


class ExportTableError(RuntimeError):
    """Raised when the input is not a readable PE32+ image with exports."""


class Section(NamedTuple):
    """One PE section header mapped for RVA translation."""

    name: str
    virtual_address: int
    virtual_size: int
    raw_pointer: int
    raw_size: int


class PeImage:
    """Minimal read-only PE32+ image view used for export-table parsing."""

    def __init__(self, data: bytes) -> None:
        self.data = data
        if len(data) < 0x40 or data[:2] != b"MZ":
            raise ExportTableError("not an MZ/PE image")
        pe_offset = self._u32(0x3C)
        if data[pe_offset:pe_offset + 4] != b"PE\x00\x00":
            raise ExportTableError("missing PE signature")
        machine = self._u16(pe_offset + 4)
        if machine != IMAGE_FILE_MACHINE_AMD64:
            raise ExportTableError(f"unsupported machine 0x{machine:04X} (expected x64)")
        num_sections = self._u16(pe_offset + 6)
        opt_size = self._u16(pe_offset + 20)
        opt_off = pe_offset + 24
        magic = self._u16(opt_off)
        if magic != PE32PLUS_MAGIC:
            raise ExportTableError(f"unsupported optional-header magic 0x{magic:04X} (expected PE32+)")
        self.sections: list[Section] = []
        sec_off = opt_off + opt_size
        for i in range(num_sections):
            o = sec_off + i * 40
            raw_name = data[o:o + 8].split(b"\x00", 1)[0].decode("ascii", "replace")
            vsize, vaddr, rsize, rptr = struct.unpack_from("<IIII", data, o + 8)
            self.sections.append(Section(raw_name, vaddr, vsize, rptr, rsize))
        # DataDirectory[0] (export table) sits at optional-header offset 112.
        self.export_rva = self._u32(opt_off + 112)
        self.export_size = self._u32(opt_off + 116)

    def _u16(self, offset: int) -> int:
        return struct.unpack_from("<H", self.data, offset)[0]

    def _u32(self, offset: int) -> int:
        return struct.unpack_from("<I", self.data, offset)[0]

    def rva_to_offset(self, rva: int) -> int:
        """Translate a relative virtual address to a file offset."""
        for sec in self.sections:
            span = max(sec.virtual_size, sec.raw_size)
            if sec.virtual_address <= rva < sec.virtual_address + span:
                delta = rva - sec.virtual_address
                if delta >= sec.raw_size:
                    raise ExportTableError(f"RVA 0x{rva:X} points outside the raw data of {sec.name!r}")
                return sec.raw_pointer + delta
        raise ExportTableError(f"unmapped RVA 0x{rva:X}")

    def read_c_string(self, rva: int) -> str:
        """Read a NUL-terminated ASCII string located at ``rva``."""
        off = self.rva_to_offset(rva)
        end = self.data.find(b"\x00", off)
        if end < 0:
            raise ExportTableError(f"unterminated string at RVA 0x{rva:X}")
        return self.data[off:end].decode("ascii", "strict")

    def named_exports(self) -> list[tuple[int, str]]:
        """Return ``(ordinal, symbol)`` pairs for every named export."""
        if self.export_rva == 0:
            raise ExportTableError("image has no export directory")
        eo = self.rva_to_offset(self.export_rva)
        base_ordinal, num_funcs, num_names, funcs_rva, names_rva, ords_rva = struct.unpack_from(
            "<IIIIII", self.data, eo + 16
        )
        if num_names == 0:
            raise ExportTableError("export directory contains no named exports")
        if num_funcs != num_names:
            raise ExportTableError(
                f"{num_funcs - num_names} ordinal-only export(s) cannot be forwarded by name"
            )
        names_off = self.rva_to_offset(names_rva)
        ords_off = self.rva_to_offset(ords_rva)
        out: list[tuple[int, str]] = []
        seen: set[int] = set()
        for i in range(num_names):
            name_rva = self._u32(names_off + i * 4)
            ord_index = self._u16(ords_off + i * 2)
            ordinal = base_ordinal + ord_index
            if ordinal in seen:
                raise ExportTableError(f"duplicate ordinal {ordinal}")
            seen.add(ordinal)
            symbol = self.read_c_string(name_rva)
            if not symbol or any(c in symbol for c in '"\\\r\n'):
                raise ExportTableError(f"unsafe export symbol at ordinal {ordinal}: {symbol!r}")
            out.append((ordinal, symbol))
        return out


def build_pragmas(exports: list[tuple[int, str]]) -> tuple[list[str], set[str]]:
    """Return the pragma lines (ordinal-sorted) and the set of hooked symbols found."""
    matched: set[str] = set()
    entries: list[tuple[int, str]] = []
    for ordinal, symbol in exports:
        if symbol in HOOKS:
            matched.add(symbol)
            target = HOOKS[symbol]
            line = f'#pragma comment(linker, "/export:{symbol}={target},@{ordinal}")'
        else:
            line = f'#pragma comment(linker, "/export:{symbol}={ORIG_BASENAME}.{symbol},@{ordinal}")'
        entries.append((ordinal, line))
    entries.sort(key=lambda item: item[0])
    return [line for _, line in entries], matched


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Generate exports.h (MSVC /export forwarding pragmas) from SDLibrary1.dll",
    )
    parser.add_argument("--dll", type=Path, default=DEFAULT_DLL,
                        help=f"path to the vendor SDLibrary1.dll (default: {DEFAULT_DLL})")
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT,
                        help=f"output header path (default: {DEFAULT_OUT})")
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    dll_path: Path = args.dll
    out_path: Path = args.out

    if not dll_path.is_file():
        print(f"ERROR: DLL not found: {dll_path}", file=sys.stderr)
        return 1

    try:
        image = PeImage(dll_path.read_bytes())
        exports = image.named_exports()
        lines, matched = build_pragmas(exports)
    except (ExportTableError, OSError, UnicodeDecodeError, struct.error) as exc:
        print(f"ERROR: failed to parse exports from {dll_path}: {exc}", file=sys.stderr)
        return 1

    missing = set(HOOKS) - matched
    if missing:
        print("ERROR: hook symbol(s) not found in export table:", file=sys.stderr)
        for sym in sorted(missing):
            print(f"  - {sym}", file=sys.stderr)
        return 1

    if len(lines) != len(exports):
        print(f"ERROR: emitted {len(lines)} pragmas for {len(exports)} exports", file=sys.stderr)
        return 1

    try:
        out_path.parent.mkdir(parents=True, exist_ok=True)
        # CRLF keeps the generated file consistent with Windows toolchains.
        out_path.write_text("\r\n".join(lines) + "\r\n", encoding="ascii", newline="")
    except OSError as exc:
        print(f"ERROR: cannot write {out_path}: {exc}", file=sys.stderr)
        return 1

    print(f"Parsed {len(exports)} named exports from {dll_path}")
    for sym, target in HOOKS.items():
        print(f"  hook: {sym} -> {target}")
    print(f"Hooks validated: {len(matched)}/{len(HOOKS)}")
    print(f"Wrote {out_path} ({len(lines)} /export pragmas)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
