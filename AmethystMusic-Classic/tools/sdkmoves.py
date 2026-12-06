#!/usr/bin/env python3
"""Reads the stub SDK's $ld$add / $ld$hide markers, which record symbols that moved between
libraries over the years, so a binary linked for iOS 5.0 can be pointed back at where each symbol
lived on iPhone OS 2–4.

  sdkmoves.py gcc-tbd <sdk>          writes <sdk>/usr/lib/libgcc_s.1.tbd: the compiler-runtime
                                     symbols libSystem only exports from iOS 5 (before, libgcc_s)
  sdkmoves.py rebinds <sdk> <binary> prints --rebind SYMBOL=INSTALL_NAME for machofix.py, for
                                     every symbol the binary imports that was in another library
                                     on iPhone OS 2.0
"""
import os
import re
import subprocess
import sys

MARK = re.compile(r"\$ld\$(add|hide)\$os([0-9.]+)\$([^' ,\n]+)")


def tbds(sdk):
    for root, _, files in os.walk(sdk):
        for f in files:
            if f.endswith(".tbd"):
                text = open(os.path.join(root, f)).read()
                m = re.search(r"install-name:\s*'?([^'\n]+?)'?\s*$", text, re.M)
                if m:
                    yield m.group(1), text


def version(v):
    return tuple(int(x) for x in v.split("."))


def gcc_tbd(sdk):
    syms = set()
    for lib, text in tbds(sdk):
        if lib == "/usr/lib/libSystem.B.dylib":
            syms |= {m.group(3) for m in MARK.finditer(text) if m.group(1) == "hide"}
    out = os.path.join(sdk, "usr/lib/libgcc_s.1.tbd")
    with open(out, "w") as f:
        f.write("--- !tapi-tbd\ntbd-version: 4\ntargets: [ armv6-ios, armv7-ios ]\n"
                "install-name: '/usr/lib/libgcc_s.1.dylib'\ncurrent-version: 1\ncompatibility-version: 1\n"
                "exports:\n  - targets: [ armv6-ios, armv7-ios ]\n    symbols: [ "
                + ", ".join(f"'{s}'" for s in sorted(syms)) + " ]\n...\n")
    print(f"{out}: {len(syms)} symbols")


def rebinds(sdk, binary):
    imported = set(subprocess.run(["nm", "-u", binary], capture_output=True, text=True, check=True).stdout.split())
    oldest = {}  # symbol -> (lowest OS of an $ld$add marker, library)
    for lib, text in tbds(sdk):
        for m in MARK.finditer(text):
            kind, os_, sym = m.groups()
            if kind == "add" and sym in imported:
                v = version(os_)
                if sym not in oldest or v < oldest[sym][0]:
                    oldest[sym] = (v, lib)
    for sym, (v, lib) in sorted(oldest.items()):
        if v <= (2, 0):
            print(f"--rebind={sym}={lib}")


if __name__ == "__main__":
    if sys.argv[1] == "gcc-tbd":
        gcc_tbd(sys.argv[2])
    elif sys.argv[1] == "rebinds":
        rebinds(sys.argv[2], sys.argv[3])
    else:
        raise SystemExit(__doc__)
