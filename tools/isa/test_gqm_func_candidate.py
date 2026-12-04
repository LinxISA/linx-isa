#!/usr/bin/env python3
"""Focused source and generated-catalog checks for the GQM func candidate."""

import importlib.util
import sys
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
path = ROOT / "tools/isa/build_gqm_func_candidate.py"
spec = importlib.util.spec_from_file_location("build_gqm_func_candidate", path)
assert spec is not None and spec.loader is not None
builder = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = builder
spec.loader.exec_module(builder)
document = builder.build_candidate()
common_commands = document["state"]["pto_command_forms"]
assert common_commands["form_count"] == len(common_commands["forms"])
assert not any(row["mnemonic"] in builder.RETIRED for row in common_commands["forms"])

codec_path = ROOT / "tools/isa/gqm_func_codec.py"
codec_spec = importlib.util.spec_from_file_location("gqm_func_codec", codec_path)
assert codec_spec is not None and codec_spec.loader is not None
codec = importlib.util.module_from_spec(codec_spec)
sys.modules[codec_spec.name] = codec
codec_spec.loader.exec_module(codec)

candidate_names = set(document["candidate"]["retired_candidate_forms"]) | {"HL.QINIT", "HL.QRMNCNT"}
rows = [
    row for row in document["instructions"]
    if row["mnemonic"] in candidate_names and row["mnemonic"] != "HL.QMT"
]
base = {row["mnemonic"]: row for row in rows if row["length_bits"] == 48}
assert set(base) == {"HL.QPUSH", "HL.QPOP", "HL.QINIT", "HL.QRMNCNT"}
assert not any(row["mnemonic"] == "HL.QMT" for row in document["instructions"])
expected = {
    "HL.QPUSH": (0xF800707F07FF, 0x0000107D000E, 1),
    "HL.QPOP": (0xF800707F07FF, 0x0000207D000E, 2),
    "HL.QINIT": (0xF800707FFFFF, 0x0000407D000E, 4),
    "HL.QRMNCNT": (0xF9F0707F07FF, 0x0000507D000E, 5),
}
assert codec.MASKS == {func: (mask, match) for mask, match, func in expected.values()}
assert codec.COMMANDS == {
    "HL.QPUSH": 1,
    "HL.QPOP": 2,
    "HL.QINIT": 4,
    "HL.QRMNCNT": 5,
}
fields = document["candidate"]["fields"]
assert fields["width"]["bits"] == [43, 43]
assert fields["aq"]["bits"] == [42, 42]
assert fields["rl"]["bits"] == [41, 41]
assert fields["func"]["commands"] == {"1": "PUSH", "2": "POP", "4": "INIT", "5": "RMNCNT"}
for mnemonic, (mask, match, func) in expected.items():
    part = base[mnemonic]["encoding"]["parts"][0]
    assert int(part["mask"], 0) == mask, (mnemonic, part["mask"])
    assert int(part["match"], 0) == match, (mnemonic, part["match"])
    assert (match >> 28) & 7 == func
    fields = {field["name"]: field for field in part["fields"]}
    assert fields["aq"]["pieces"][0]["insn_lsb"] == 42
    assert fields["rl"]["pieces"][0]["insn_lsb"] == 41
    assert fields["SrcL"]["pieces"][0]["insn_lsb"] == 31
    assert (mask >> 43) & 1 == 1 and (match >> 43) & 1 == 0

scoped = [row for row in rows if row["length_bits"] == 64]
assert len(scoped) == 12
for row in scoped:
    first = row["encoding"]["parts"][0]
    assert int(first["match"], 0) & 0xFFFF in {0x081F, 0x091F, 0x0A1F}
    assert row["gqm_scope"] in builder.SCOPES

wide = document["candidate"]["wide_reservations"]
assert wide == [
    {"family": "GQM64B", "mask": "0xf800007f07ff", "match": "0x0800007d000e"}
]

class Arguments:
    mnemonic = "HL.QPUSH"
    base = 31
    low = 28
    high = 31
    status = 30
    aq = False
    rl = True
    scope = "inter"


encoded = codec.encode(Arguments())
decoded = codec.decode(encoded)
assert decoded == {
    "mnemonic": "HL.QPUSH",
    "scope": "inter",
    "aq": False,
    "rl": True,
    "base": 31,
    "status": 30,
    "low_role": "source",
    "low": 28,
    "high_role": "source",
    "high": 31,
    "word": "0x03cf9f7df80e",
}
for mnemonic, func in codec.COMMANDS.items():
    for scope in codec.SCOPES:
        for value in (0, 31):
            args = Arguments()
            args.mnemonic = mnemonic
            args.base = value
            args.low = value
            args.high = value if func in {1, 2} else 0
            args.status = value
            args.aq = value == 31
            args.rl = value == 31
            args.scope = scope
            result = codec.decode(codec.encode(args))
            assert result["mnemonic"] == mnemonic
            assert result["scope"] == scope
            assert result["base"] == value
            assert result["status"] == value
            if func in {1, 2}:
                assert result["low"] == value
                assert result["high"] == value
            elif func == 4:
                assert result["config"] == value
            else:
                assert result["count"] == value
try:
    codec.decode((1 << 64) | 0x081F)
    raise AssertionError("overflowing candidate word decoded")
except ValueError:
    pass
for reserved in (
    0x0000407D000E | (1 << 11),  # INIT high selector is fixed zero.
    0x0000507D000E | (1 << 36),  # RMNCNT high selector is fixed zero.
    0x0800007D000E | (7 << 28) | (31 << 36) | (31 << 11),
):
    try:
        codec.decode(reserved)
        raise AssertionError(f"reserved GQM encoding decoded: {reserved:#x}")
    except ValueError:
        pass
symbolic = Arguments()
symbolic.mnemonic = "HL.QPOP"
symbolic.base = "t#4"
symbolic.low = "u"
symbolic.high = "t"
symbolic.status = "t"
symbolic.aq = True
symbolic.rl = False
symbolic.scope = "private"
assert codec.decode(codec.encode(symbolic)) | {"word": "ignored"} == {
    "mnemonic": "HL.QPOP",
    "scope": "private",
    "aq": True,
    "rl": False,
    "base": 27,
    "status": 31,
    "low_role": "destination",
    "low": 30,
    "high_role": "destination",
    "high": 31,
    "word": "ignored",
}
print("OK")
