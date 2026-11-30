#!/usr/bin/env python3
"""Emit raw instruction streams as PT_LOAD images for the LinxCore natural fetch bench."""

import argparse
from pathlib import Path
import struct


ENTRY = 0x1000
STD_FALL = 0x00001001
SYS_FALL = 0x00001081
STD_IND = 0x00005001
BSTOP = 0x00000001


def u16(word):
    return struct.pack("<H", word)


def code(*instructions):
    return b"".join(
        insn if isinstance(insn, bytes) else struct.pack("<I", insn)
        for insn in instructions
    )


def lui(rd, imm20):
    return 0x17 | rd << 7 | imm20 << 12


def addi(rd, src, imm12):
    return 0x15 | rd << 7 | src << 15 | imm12 << 20


def write_image(path, segments):
    # The bench reads the entry and little-endian ELF64 PT_LOAD bytes directly.
    ident = b"\x7fELF\x02\x01\x01"
    header = struct.pack(
        "<16sHHIQQQIHHHHHH",
        ident,
        2,
        233,
        1,
        ENTRY,
        64,
        0,
        0,
        64,
        56,
        len(segments),
        0,
        0,
        0,
    )
    headers, data = bytearray(), bytearray()
    start = len(header) + 56 * len(segments)
    for address, payload in segments:
        # The fetch bench reads entire lines, including past the final marker.
        payload = payload.ljust(4096, b"\0")
        size = len(payload)
        headers.extend(
            struct.pack(
                "<IIQQQQQQ", 1, 7, start + len(data), address, address, size, size, 1
            )
        )
        data.extend(payload)
    path.write_bytes(header + headers + data)


def build(output):
    output.mkdir(parents=True, exist_ok=True)
    for name, capture in (("target32", 0x0000C03B), ("target16", u16(0x005C))):
        # The pass path retires r7=0x251 at 0x2004; the wrong path writes 0xbad.
        write_image(
            output / f"{name}.elf",
            [
                (ENTRY, code(STD_FALL, STD_IND, lui(1, 2), capture, lui(1, 3), BSTOP)),
                (0x2000, code(STD_FALL, addi(7, 0, 0x251), BSTOP)),
                (0x3000, code(STD_FALL, addi(7, 0, 0xBAD), BSTOP)),
            ],
        )
    for name, barrier in (
        ("fenced", 0x0A50202B),
        ("fencei", 0x1000202B),
        ("control", b""),
    ):
        # LR.W [r2],->r4 and SC.W zero,[r2],->r3. Expect r3=1 with a fence,
        # zero in the control with identical block transitions and no fence.
        write_image(
            output / f"{name}.elf",
            [
                (
                    ENTRY,
                    code(
                        STD_FALL,
                        lui(2, 8),
                        0x1001020B,
                        SYS_FALL,
                        barrier,
                        STD_FALL,
                        0x1020118B,
                        BSTOP,
                    ),
                ),
                (0x8000, code(0)),
            ],
        )
    # LB0=2 at 0x1010. The duplicate at 0x1014 must fault before replacing it.
    write_image(
        output / "dimension.elf",
        [
            (
                ENTRY,
                code(
                    STD_FALL,
                    lui(1, 0x10),
                    addi(1, 1, 2),
                    STD_IND,
                    0x00008043,
                    u16(0x00FC),
                    BSTOP,
                ),
            ),
        ],
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    build(parser.parse_args().output)
