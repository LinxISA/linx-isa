#!/usr/bin/env python3
"""Encode and decode exact witnesses for the opt-in GQM func candidate."""

from __future__ import annotations

import argparse
import json


COMMANDS = {
    "HL.QPUSH": 1,
    "HL.QPOP": 2,
    "HL.QINIT": 4,
    "HL.QRMNCNT": 5,
}
BY_FUNC = {func: mnemonic for mnemonic, func in COMMANDS.items()}
SCOPES = {"unqualified": None, "private": 0x081F, "intra": 0x091F, "inter": 0x0A1F}
MASKS = {
    1: (0xF800707F07FF, 0x0000107D000E),
    2: (0xF800707F07FF, 0x0000207D000E),
    4: (0xF800707FFFFF, 0x0000407D000E),
    5: (0xF9F0707F07FF, 0x0000507D000E),
}


def reg5(value, role: str) -> int:
    if isinstance(value, int):
        parsed = value
    else:
        token = value.lower()
        aliases = {"zero": 0, "r0": 0}
        aliases.update({f"r{index}": index for index in range(1, 24)})
        if role == "source":
            aliases.update({f"t#{index}": 23 + index for index in range(1, 5)})
            aliases.update({f"u#{index}": 27 + index for index in range(1, 5)})
        else:
            aliases.update({"t": 31, "->t": 31, "u": 30, "->u": 30})
            aliases.update({f"discard{index}": index for index in range(24, 30)})
        try:
            parsed = aliases[token] if token in aliases else int(token, 0)
        except ValueError as error:
            raise ValueError(f"unknown {role} Reg5 selector {value!r}") from error
    if not 0 <= parsed <= 31:
        raise ValueError("Reg5 selector must be in 0..31")
    return parsed


def encode(arguments) -> int:
    func = COMMANDS[arguments.mnemonic]
    base = reg5(arguments.base, "source")
    status = reg5(arguments.status, "destination")
    low_role = "source" if func in {1, 4} else "destination"
    low = reg5(arguments.low, low_role)
    high_role = "source" if func == 1 else "destination"
    high = reg5(arguments.high, high_role)
    if func in {4, 5} and high != 0:
        raise ValueError("INIT and RMNCNT require the unused high selector to be zero")
    word = (
        0x007D000E
        | (func << 28)
        | (base << 31)
        | (status << 23)
        | (int(arguments.aq) << 42)
        | (int(arguments.rl) << 41)
    )
    if func == 1:
        word |= low << 36
        word |= high << 11
    elif func == 2:
        word |= high << 36
        word |= low << 11
    elif func == 4:
        word |= low << 36
    else:
        word |= low << 11
    prefix = SCOPES[arguments.scope]
    return word if prefix is None else (word << 16) | prefix


def decode(value: int) -> dict:
    if value < 0 or value >= (1 << 64):
        raise ValueError("candidate instruction word must fit 64 bits")
    scope = "unqualified"
    prefix = value & 0xFFFF
    matches = [name for name, candidate in SCOPES.items() if candidate == prefix]
    if matches:
        scope = matches[0]
        value >>= 16
    elif value >= (1 << 48):
        raise ValueError(f"unknown 64-bit shareability carrier 0x{prefix:04x}")
    if (value >> 43) & 1:
        raise ValueError("W=1 is reserved until the 64-byte register group is assigned")
    func = (value >> 28) & 7
    if func not in BY_FUNC:
        raise ValueError(f"unassigned GQM func {func}")
    mask, match = MASKS[func]
    if value & mask != match:
        raise ValueError(f"reserved field in GQM func {func}: 0x{value:012x}")
    mnemonic = BY_FUNC[func]
    result = {
        "mnemonic": mnemonic,
        "scope": scope,
        "aq": bool((value >> 42) & 1),
        "rl": bool((value >> 41) & 1),
        "base": (value >> 31) & 31,
        "status": (value >> 23) & 31,
        "word": f"0x{value:012x}",
    }
    if func == 1:
        result.update({"low_role": "source", "low": (value >> 36) & 31, "high_role": "source", "high": (value >> 11) & 31})
    elif func == 2:
        result.update({"low_role": "destination", "low": (value >> 11) & 31, "high_role": "destination", "high": (value >> 36) & 31})
    elif func == 4:
        result.update({"config_role": "source", "config": (value >> 36) & 31})
    else:
        result.update({"count_role": "destination", "count": (value >> 11) & 31})
    return result


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    subparsers = parser.add_subparsers(dest="action", required=True)
    encoder = subparsers.add_parser("encode")
    encoder.add_argument("mnemonic", choices=COMMANDS)
    encoder.add_argument("--base", required=True)
    encoder.add_argument("--low", default="zero")
    encoder.add_argument("--high", default="zero")
    encoder.add_argument("--status", required=True)
    encoder.add_argument("--aq", action="store_true")
    encoder.add_argument("--rl", action="store_true")
    encoder.add_argument("--scope", choices=SCOPES, default="unqualified")
    decoder = subparsers.add_parser("decode")
    decoder.add_argument("word", type=lambda value: int(value, 0))
    arguments = parser.parse_args()
    if arguments.action == "encode":
        word = encode(arguments)
        print(f"0x{word:016x}" if arguments.scope != "unqualified" else f"0x{word:012x}")
    else:
        print(json.dumps(decode(arguments.word), sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
