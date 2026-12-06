#!/usr/bin/env python3
"""Makes a 32-bit ARM executable linked by a current ld loadable on iPhone OS 2.0 – 3.0.

Today's ld will not link below iOS 5.0, and from iOS 3.1 on dyld reads binding information from
LC_DYLD_INFO ("compressed" opcodes). The dyld of iPhone OS 2.x/3.0 predates that: it ignores the
command, binds symbol pointers through the indirect symbol table and everything else through
external relocations. This tool, run on each thin slice right after linking:

  * turns LC_DYLD_INFO_ONLY into LC_DYLD_INFO, so newer dyld keeps using the opcodes while older
    dyld (which refuses unknown *required* load commands) skips it;
  * writes an external relocation for every bind that is not a symbol pointer, and marks weak
    imports N_WEAK_REF in the symbol table;
  * checks that there is nothing the old dyld can't do (lazy pointers, LC_MAIN, chained fixups);
  * sets the minimum OS in LC_VERSION_MIN_IPHONEOS, and optionally relabels the CPU subtype
    (armv6 code is linked as armv7 because ld refuses armv6 now).

Usage: machofix.py <binary> --min-os 2.0 [--subtype armv6]
"""
import argparse
import struct
import sys

MH_MAGIC = 0xFEEDFACE
LC_REQ_DYLD = 0x80000000
LC_SEGMENT = 0x1
LC_SYMTAB = 0x2
LC_UNIXTHREAD = 0x5
LC_DYSYMTAB = 0xB
LC_DYLD_INFO = 0x22
LC_DYLD_INFO_ONLY = 0x22 | LC_REQ_DYLD
LC_VERSION_MIN_IPHONEOS = 0x25
LC_MAIN = 0x28 | LC_REQ_DYLD
LC_CODE_SIGNATURE = 0x1D
LC_DYLD_CHAINED_FIXUPS = 0x34 | LC_REQ_DYLD
LC_DYLD_EXPORTS_TRIE = 0x33 | LC_REQ_DYLD

S_NON_LAZY_SYMBOL_POINTERS = 0x6
S_LAZY_SYMBOL_POINTERS = 0x7
S_SYMBOL_STUBS = 0x8
SECTION_TYPE = 0xFF

MH_BINDATLOAD = 0x8
N_WEAK_REF = 0x40
N_TYPE = 0x0E
N_UNDF = 0x0
N_EXT = 0x01

CPU_SUBTYPES = {"armv6": 6, "armv7": 9}

BIND_OPCODE_MASK = 0xF0
BIND_IMMEDIATE_MASK = 0x0F
BIND_SYMBOL_FLAGS_WEAK_IMPORT = 0x1


def uleb(data, i):
    result, shift = 0, 0
    while True:
        b = data[i]
        i += 1
        result |= (b & 0x7F) << shift
        shift += 7
        if not b & 0x80:
            return result, i


def sleb(data, i):
    result, shift = 0, 0
    while True:
        b = data[i]
        i += 1
        result |= (b & 0x7F) << shift
        shift += 7
        if not b & 0x80:
            if b & 0x40:
                result -= 1 << shift
            return result, i


class Bind:
    def __init__(self, addr, sym, addend, weak, btype, ordinal, seg, off, flags):
        self.addr, self.sym, self.addend, self.weak, self.btype = addr, sym, addend, weak, btype
        self.ordinal, self.seg, self.off, self.flags = ordinal, seg, off, flags

    def __iter__(self):  # (address, symbol, addend, weak, bind_type), as the checks below use it
        return iter((self.addr, self.sym, self.addend, self.weak, self.btype))


def enc_uleb(v):
    out = bytearray()
    while True:
        b = v & 0x7F
        v >>= 7
        out.append(b | (0x80 if v else 0))
        if not v:
            return bytes(out)


def enc_sleb(v):
    out = bytearray()
    while True:
        b = v & 0x7F
        v >>= 7
        done = (v == 0 and not b & 0x40) or (v == -1 and b & 0x40)
        out.append(b | (0 if done else 0x80))
        if done:
            return bytes(out)


def encode_binds(binds):
    """Re-encodes binds plainly: one fully specified DO_BIND each."""
    out = bytearray()
    for b in binds:
        if b.ordinal <= 0:
            out.append(0x30 | (b.ordinal & 0xF))
        else:
            out += bytes([0x20]) + enc_uleb(b.ordinal)
        out.append(0x40 | b.flags)
        out += b.sym.encode() + b"\0"
        out.append(0x50 | b.btype)
        out += bytes([0x60]) + enc_sleb(b.addend)
        out += bytes([0x70 | b.seg]) + enc_uleb(b.off)
        out.append(0x90)
    out.append(0x00)
    return bytes(out)


def parse_binds(data, segments, lazy=False):
    """Decodes a bind opcode stream into Bind records."""
    out = []
    ordinal = 0
    i = 0
    seg = off = 0
    sym = ""
    flags = 0
    addend = 0
    btype = 1
    while i < len(data):
        b = data[i]
        i += 1
        op, imm = b & BIND_OPCODE_MASK, b & BIND_IMMEDIATE_MASK
        if op == 0x00:  # DONE
            if not lazy:
                break
            continue
        elif op == 0x10:  # SET_DYLIB_ORDINAL_IMM
            ordinal = imm
        elif op == 0x20:  # SET_DYLIB_ORDINAL_ULEB
            ordinal, i = uleb(data, i)
        elif op == 0x30:  # SET_DYLIB_SPECIAL_IMM
            ordinal = (imm | 0xF0) - 0x100 if imm else 0
        elif op == 0x40:  # SET_SYMBOL_TRAILING_FLAGS_IMM
            end = data.index(0, i)
            sym = data[i:end].decode()
            i = end + 1
            flags = imm
        elif op == 0x50:  # SET_TYPE_IMM
            btype = imm
        elif op == 0x60:  # SET_ADDEND_SLEB
            addend, i = sleb(data, i)
        elif op == 0x70:  # SET_SEGMENT_AND_OFFSET_ULEB
            seg = imm
            off, i = uleb(data, i)
        elif op == 0x80:  # ADD_ADDR_ULEB
            v, i = uleb(data, i)
            off = (off + v) & 0xFFFFFFFF
        elif op == 0x90:  # DO_BIND
            out.append(Bind(segments[seg]["vmaddr"] + off, sym, addend, bool(flags & BIND_SYMBOL_FLAGS_WEAK_IMPORT), btype, ordinal, seg, off, flags))
            off += 4
        elif op == 0xA0:  # DO_BIND_ADD_ADDR_ULEB
            out.append(Bind(segments[seg]["vmaddr"] + off, sym, addend, bool(flags & BIND_SYMBOL_FLAGS_WEAK_IMPORT), btype, ordinal, seg, off, flags))
            v, i = uleb(data, i)
            off = (off + 4 + v) & 0xFFFFFFFF
        elif op == 0xB0:  # DO_BIND_ADD_ADDR_IMM_SCALED
            out.append(Bind(segments[seg]["vmaddr"] + off, sym, addend, bool(flags & BIND_SYMBOL_FLAGS_WEAK_IMPORT), btype, ordinal, seg, off, flags))
            off += 4 + imm * 4
        elif op == 0xC0:  # DO_BIND_ULEB_TIMES_SKIPPING_ULEB
            count, i = uleb(data, i)
            skip, i = uleb(data, i)
            for _ in range(count):
                out.append(Bind(segments[seg]["vmaddr"] + off, sym, addend, bool(flags & BIND_SYMBOL_FLAGS_WEAK_IMPORT), btype, ordinal, seg, off, flags))
                off += 4 + skip
        else:
            raise SystemExit(f"unknown bind opcode 0x{b:02x}")
    return out


def fix(path, min_os, subtype, rebind=None):
    rebind = rebind or {}
    blob = bytearray(open(path, "rb").read())
    magic, cputype, cpusub, ftype, ncmds, sizeofcmds, flags = struct.unpack_from("<7I", blob, 0)
    if magic != MH_MAGIC:
        raise SystemExit(f"{path}: not a thin 32-bit Mach-O (fat files: run per slice)")
    if cputype != 12:
        raise SystemExit(f"{path}: not ARM")

    segments, sections, cmds = [], [], []
    symtab = dysymtab = dyld_info = vmin = None
    off = 28
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<2I", blob, off)
        cmds.append((off, cmd, size))
        if cmd == LC_SEGMENT:
            name = blob[off + 8:off + 24].rstrip(b"\0").decode()
            vmaddr, vmsize, fileoff, filesize, _, _, nsects, _ = struct.unpack_from("<8I", blob, off + 24)
            segments.append({"off": off, "name": name, "vmaddr": vmaddr, "vmsize": vmsize, "fileoff": fileoff, "filesize": filesize})
            s = off + 56
            for _ in range(nsects):
                sect = blob[s:s + 16].rstrip(b"\0").decode()
                addr, ssize, _, _, _, _, sflags, reserved1, _ = struct.unpack_from("<9I", blob, s + 32)
                sections.append({"name": sect, "seg": name, "addr": addr, "size": ssize, "type": sflags & SECTION_TYPE, "reserved1": reserved1})
                s += 68
        elif cmd == LC_SYMTAB:
            symtab = off
        elif cmd == LC_DYSYMTAB:
            dysymtab = off
        elif cmd in (LC_DYLD_INFO, LC_DYLD_INFO_ONLY):
            dyld_info = off
        elif cmd == LC_VERSION_MIN_IPHONEOS:
            vmin = off
        elif cmd in (LC_MAIN, LC_DYLD_CHAINED_FIXUPS, LC_DYLD_EXPORTS_TRIE):
            raise SystemExit(f"{path}: load command 0x{cmd:x} needs a newer dyld (link for iOS 5.0 with -e start)")
        elif cmd == LC_CODE_SIGNATURE:
            raise SystemExit(f"{path}: already signed; link with -Wl,-no_adhoc_codesign and sign after this step")
        off += size

    if any(s["type"] == S_LAZY_SYMBOL_POINTERS for s in sections):
        raise SystemExit(f"{path}: has lazy symbol pointers, which the old dyld binds through crt1's helper")
    if dyld_info is None or symtab is None or dysymtab is None:
        raise SystemExit(f"{path}: missing LC_DYLD_INFO/LC_SYMTAB/LC_DYSYMTAB")

    (_, _, rebase_off, rebase_size, bind_off, bind_size, weak_off, weak_size,
     lazy_off, lazy_size, export_off, export_size) = struct.unpack_from("<12I", blob, dyld_info)
    if weak_size:
        raise SystemExit(f"{path}: weak definitions (C++ inline/templates) are not supported by the old dyld")
    binds = parse_binds(blob[bind_off:bind_off + bind_size], segments)
    if lazy_size:
        binds += parse_binds(blob[lazy_off:lazy_off + lazy_size], segments, lazy=True)

    # Addresses the indirect symbol table already covers.
    covered = set()
    for s in sections:
        if s["type"] == S_NON_LAZY_SYMBOL_POINTERS:
            covered.update(range(s["addr"], s["addr"] + s["size"], 4))

    symoff, nsyms, stroff, strsize = struct.unpack_from("<4I", blob, symtab + 8)
    def sym_name(i):
        strx = struct.unpack_from("<I", blob, symoff + i * 12)[0]
        end = blob.index(0, stroff + strx)
        return blob[stroff + strx:end].decode()

    (ilocal, nlocal, iextdef, nextdef, iundef, nundef, tocoff, ntoc, modtaboff, nmodtab,
     extrefsymoff, nextrefsyms, indirectsymoff, nindirectsyms, extreloff, nextrel,
     locreloff, nlocrel) = struct.unpack_from("<18I", blob, dysymtab + 8)
    if nextrel:
        raise SystemExit(f"{path}: already has external relocations")
    undefined = {sym_name(i): i for i in range(iundef, iundef + nundef)}

    # Indirect table: every non-lazy pointer must name its symbol (or be local/absolute).
    for s in sections:
        if s["type"] == S_NON_LAZY_SYMBOL_POINTERS:
            for k in range(s["size"] // 4):
                idx = struct.unpack_from("<I", blob, indirectsymoff + (s["reserved1"] + k) * 4)[0]
                if idx & 0xC0000000:
                    continue  # INDIRECT_SYMBOL_LOCAL / ABS: nothing to bind
                if idx < iundef or idx >= iundef + nundef:
                    raise SystemExit(f"{path}: non-lazy pointer at 0x{s['addr'] + 4 * k:x} names a defined symbol")

    # Rebinding: point symbols at the library that held them on older iOS (which still provides
    # them on newer iOS, for the apps built back then).
    dylibs = []  # install names, in ordinal order
    for coff, cmd, _ in cmds:
        if cmd in (0xC, 0x18 | LC_REQ_DYLD, 0x1F | LC_REQ_DYLD, 0x20, 0x23 | LC_REQ_DYLD):
            noff = struct.unpack_from("<I", blob, coff + 8)[0]
            dylibs.append(blob[coff + noff:blob.index(0, coff + noff)].decode())
    rebound = 0
    for name, lib in rebind.items():
        if name not in undefined:
            continue
        if lib not in dylibs:
            raise SystemExit(f"{path}: cannot rebind {name}: {lib} is not loaded")
        ordinal = dylibs.index(lib) + 1
        n_desc_off = symoff + undefined[name] * 12 + 6
        desc = struct.unpack_from("<H", blob, n_desc_off)[0]
        struct.pack_into("<H", blob, n_desc_off, (desc & 0x00FF) | (ordinal << 8))
        for b in binds:
            if b.sym == name:
                b.ordinal = ordinal
        rebound += 1
    new_binds = encode_binds(binds) if rebound else None
    if rebound and lazy_size:
        raise SystemExit(f"{path}: rebinding with lazy bind info is not supported")

    def file_offset(addr):
        for seg in segments:
            if seg["vmaddr"] <= addr < seg["vmaddr"] + seg["filesize"]:
                return seg["fileoff"] + addr - seg["vmaddr"]
        raise SystemExit(f"{path}: bind address 0x{addr:x} outside file data")

    relocs = bytearray()
    weak_syms = set()
    n_ext = 0
    for addr, name, addend, weak, btype in binds:
        if name not in undefined:
            raise SystemExit(f"{path}: bound symbol {name} is not an undefined symbol")
        if weak:
            weak_syms.add(name)
        if btype != 1:
            raise SystemExit(f"{path}: bind type {btype} at 0x{addr:x} is not a plain pointer")
        if addr in covered:
            continue
        # r_address is relative to the first segment (__PAGEZERO at 0) for 32-bit ARM.
        r_address = addr - segments[0]["vmaddr"]
        r_info = undefined[name] | (0 << 24) | (2 << 25) | (1 << 27) | (0 << 28)  # extern, 4 bytes, ARM_RELOC_VANILLA
        relocs += struct.pack("<iI", r_address, r_info)
        struct.pack_into("<i", blob, file_offset(addr), addend)  # classic dyld adds the symbol to this
        n_ext += 1

    for name in weak_syms:
        i = undefined[name]
        n_desc_off = symoff + i * 12 + 6
        desc = struct.unpack_from("<H", blob, n_desc_off)[0]
        struct.pack_into("<H", blob, n_desc_off, desc | N_WEAK_REF)

    # Append the relocations at the end of __LINKEDIT.
    linkedit = next(s for s in segments if s["name"] == "__LINKEDIT")
    end = linkedit["fileoff"] + linkedit["filesize"]
    if end != len(blob):
        raise SystemExit(f"{path}: __LINKEDIT is not at the end of the file")
    pad = (-len(blob)) % 8
    blob += b"\0" * pad
    new_extreloff = len(blob)
    blob += relocs
    if new_binds:
        blob += b"\0" * ((-len(blob)) % 8)
        struct.pack_into("<2I", blob, dyld_info + 16, len(blob), len(new_binds))
        blob += new_binds
    # Signing tools expect the string table to end the file: move a copy after the relocations.
    blob += b"\0" * ((-len(blob)) % 8)
    new_stroff = len(blob)
    blob += blob[stroff:stroff + strsize]
    blob += b"\0" * ((-len(blob)) % 16)
    struct.pack_into("<I", blob, symtab + 16, new_stroff)
    new_filesize = len(blob) - linkedit["fileoff"]
    new_vmsize = (new_filesize + 0x3FFF) & ~0x3FFF
    struct.pack_into("<2I", blob, linkedit["off"] + 24 + 4, max(new_vmsize, linkedit["vmsize"]), linkedit["fileoff"])
    struct.pack_into("<I", blob, linkedit["off"] + 24 + 12, new_filesize)
    struct.pack_into("<2I", blob, dysymtab + 8 + 14 * 4, new_extreloff if n_ext else 0, n_ext)

    # The SDK stubs record today's library versions; iPhone OS 2's dyld refuses a library whose
    # compatibility version is lower than the recorded one. Ask for 1.0.0 everywhere.
    for coff, cmd, _ in cmds:
        if cmd in (0xC, 0x18 | LC_REQ_DYLD):  # LC_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB
            struct.pack_into("<I", blob, coff + 20, 0x10000)
        elif cmd & LC_REQ_DYLD and cmd not in (LC_DYLD_INFO_ONLY,):
            raise SystemExit(f"{path}: required load command 0x{cmd:x} is unknown to iPhone OS 2's dyld")

    struct.pack_into("<I", blob, dyld_info, LC_DYLD_INFO)
    flags |= MH_BINDATLOAD
    if subtype:
        cpusub = CPU_SUBTYPES[subtype]
    struct.pack_into("<7I", blob, 0, magic, cputype, cpusub, ftype, ncmds, sizeofcmds, flags)
    if vmin is not None:
        major, minor = (int(x) for x in min_os.split("."))
        struct.pack_into("<I", blob, vmin + 8, (major << 16) | (minor << 8))

    open(path, "wb").write(blob)
    print(f"{path}: {len(binds)} binds, {n_ext} external relocations, {len(weak_syms)} weak imports, "
          f"{rebound} rebound, min OS {min_os}{', subtype ' + subtype if subtype else ''}")


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("binary")
    ap.add_argument("--min-os", default="2.0")
    ap.add_argument("--subtype", choices=sorted(CPU_SUBTYPES))
    ap.add_argument("--rebind", action="append", default=[], metavar="SYMBOL=INSTALL_NAME",
                    help="bind SYMBOL to this (already loaded) library instead, e.g. where it lived on older iOS")
    a = ap.parse_args()
    fix(a.binary, a.min_os, a.subtype, dict(r.split("=", 1) for r in a.rebind))
