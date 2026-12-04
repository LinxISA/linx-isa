#!/usr/bin/env python3
"""Build the opt-in GQM func-encoded candidate without changing a release profile."""

from __future__ import annotations

import argparse
import copy
import hashlib
import importlib.util
import json
import shutil
import sys
import tempfile
from pathlib import Path
from typing import Any


ROOT = Path(__file__).resolve().parents[2]
BASE = ROOT / "isa/v0.58"
CANDIDATE = ROOT / "isa/candidates/gqm-func-v1"
DEFAULT_OUTPUT = ROOT / "out/gqm-func-v1/linxisa-gqm-func-v1.json"
SCOPES = {"private": (0, 0x081F), "intra": (1, 0x091F), "inter": (2, 0x0A1F)}
RETIRED = {"HL.QMT", "HL.QPUSH", "HL.QPOP"}


def load_module(name: str, path: Path):
    spec = importlib.util.spec_from_file_location(name, path)
    if spec is None or spec.loader is None:
        raise RuntimeError(f"cannot load {path}")
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    return module


def update_classification(root: Path) -> None:
    mapping = json.loads((CANDIDATE / "classification.json").read_text())
    directory = root / "uop_classification_v0.58/CMD"
    files = {path.stem: path for path in directory.glob("Q_*.json")}
    templates = {kind: copy.deepcopy(json.loads(path.read_text())["instructions"][0]) for kind, path in files.items()}
    existing = {
        row["mnemonic"]
        for path in files.values()
        for row in json.loads(path.read_text())["instructions"]
    }
    for mnemonic, kind in mapping.items():
        if mnemonic in existing:
            continue
        path = files[kind]
        document = json.loads(path.read_text())
        template = copy.deepcopy(templates[kind])
        template["mnemonic"] = mnemonic
        template["class"]["note"] = "general queue manager narrow memory access"
        document["instructions"].append(template)
        document["count"] = len(document["instructions"])
        path.write_text(json.dumps(document, indent=2) + "\n")


def update_field_definitions(root: Path) -> None:
    path = root / "encoding/fields.json"
    document = json.loads(path.read_text())
    candidate = json.loads((CANDIDATE / "fields.json").read_text())
    fields = document["fields"]
    for name, definition in candidate.items():
        if name in fields:
            raise ValueError(f"candidate field already exists: {name}")
        fields[name] = definition
    path.write_text(json.dumps(document, sort_keys=True, indent=2) + "\n")


def shift_piece(piece: dict[str, Any]) -> tuple[int, dict[str, Any]]:
    result = copy.deepcopy(piece)
    lsb = int(result["insn_lsb"])
    msb = int(result["insn_msb"])
    if msb < 16:
        result["insn_lsb"] = lsb + 16
        result["insn_msb"] = msb + 16
        return 0, result
    if lsb >= 16:
        result["insn_lsb"] = lsb - 16
        result["insn_msb"] = msb - 16
        return 1, result
    raise ValueError(f"candidate field crosses the carrier boundary: {piece}")


def scoped_asm(assembly: str, scope: str) -> str:
    words = assembly.split(" ", 1)
    mnemonic = words[0]
    rest = words[1] if len(words) == 2 else ""
    if "<" in mnemonic:
        stem, modifiers = mnemonic.split("<", 1)
        mnemonic = f"{stem}.{scope}<{modifiers}"
    else:
        mnemonic = f"{mnemonic}.{scope}"
    return f"{mnemonic} {rest}".rstrip()


def scoped_raw_parts(base: dict[str, Any], prefix: int) -> list[dict[str, Any]]:
    parts: list[list[dict[str, Any]]] = [[], []]
    for segment in base["parts"][0]["segments"]:
        original_lsb = int(segment["lsb"])
        original_msb = int(segment["msb"])
        for part, (first, last) in enumerate(((0, 15), (16, 47))):
            lsb = max(original_lsb, first)
            msb = min(original_msb, last)
            if lsb > msb:
                continue
            item = copy.deepcopy(segment)
            width = msb - lsb + 1
            item["lsb"] = lsb + 16 if part == 0 else lsb - 16
            item["msb"] = msb + 16 if part == 0 else msb - 16
            item["width"] = width
            if "const" in item:
                value = (int(segment["const"]["value"]) >> (lsb - original_lsb)) & ((1 << width) - 1)
                item["const"] = {"value": value, "width": width}
                item["token"] = f"{width}'h{value:x}"
            elif lsb != original_lsb or msb != original_msb:
                raise ValueError(f"variable segment crosses scoped carrier boundary: {segment}")
            parts[part].append(item)
    parts[0].append(
        {
            "lsb": 0,
            "msb": 15,
            "width": 16,
            "const": {"value": prefix, "width": 16},
            "token": f"16'h{prefix:04x}",
        }
    )
    for segments in parts:
        segments.sort(key=lambda item: int(item["msb"]), reverse=True)
    return [
        {"segments": parts[0], "width_bits": 32},
        {"segments": parts[1], "width_bits": 32},
    ]


def scoped_form(base: dict[str, Any], scope: str, code: int, prefix: int) -> dict[str, Any]:
    inner = base["encoding"]["parts"][0]
    inner_mask = int(inner["mask"], 0)
    inner_match = int(inner["match"], 0)
    fields: list[list[dict[str, Any]]] = [[], []]
    for field in inner.get("fields", []):
        by_part: list[list[dict[str, Any]]] = [[], []]
        for piece in field.get("pieces", []):
            part, shifted = shift_piece(piece)
            by_part[part].append(shifted)
        for part, pieces in enumerate(by_part):
            if pieces:
                item = copy.deepcopy(field)
                item["pieces"] = pieces
                fields[part].append(item)
    fields[0].extend(
        [
            {
                "name": "InnerLength",
                "pieces": [{"insn_lsb": 10, "insn_msb": 11, "value_lsb": 0, "value_msb": 1, "width": 2, "token": "InnerLength"}],
                "signed": False,
            },
            {
                "name": "Shareability",
                "pieces": [{"insn_lsb": 8, "insn_msb": 9, "value_lsb": 0, "value_msb": 1, "width": 2, "token": "Shareability"}],
                "signed": False,
            },
        ]
    )
    part0_mask = ((inner_mask & 0xFFFF) << 16) | 0xFFFF
    part0_match = ((inner_match & 0xFFFF) << 16) | prefix
    part1_mask = (inner_mask >> 16) & 0xFFFFFFFF
    part1_match = (inner_match >> 16) & 0xFFFFFFFF
    result = copy.deepcopy(base)
    result.update(
        {
            "id": f"{base['id']}_scoped_{scope}",
            "uid": hashlib.sha1(f"{base['id']}:{scope}".encode()).hexdigest()[:12],
            "asm": scoped_asm(base["asm"], scope),
            "length_bits": 64,
            "encoding_kind": "SCOPED64",
            "encoding": {
                "length_bits": 64,
                "parts": [
                    {"index": 0, "mask": f"0x{part0_mask:08x}", "match": f"0x{part0_match:08x}", "width_bits": 32, "fields": fields[0]},
                    {"index": 1, "mask": f"0x{part1_mask:08x}", "match": f"0x{part1_match:08x}", "width_bits": 32, "fields": fields[1]},
                ],
            },
            "parts": scoped_raw_parts(base, prefix) if base.get("parts") else [],
            "gqm_base_form_id": base["id"],
            "gqm_scope": scope,
            "gqm_scope_code": code,
            "source": {"file": "isa/candidates/gqm-func-v1/opcodes/lx_hl48.opc"},
        }
    )
    return result


def check_published_hashes(manifest: dict[str, Any]) -> None:
    for relative, expected in manifest["published_catalog_sha256"].items():
        digest = hashlib.sha256((ROOT / relative).read_bytes()).hexdigest()
        if digest != expected:
            raise ValueError(f"published catalog changed: {relative}: {digest} != {expected}")


def check_collisions(document: dict[str, Any], report) -> None:
    with tempfile.TemporaryDirectory() as directory:
        path = Path(directory) / "candidate.json"
        path.write_text(json.dumps(document, sort_keys=True))
        instructions = report._build_instructions(report._extract_patterns(path))
    conflicts = [
        (left.inst_id, right.inst_id)
        for pairs in report._conflicts_by_signature(instructions).values()
        for left, right in pairs
    ]
    single32 = [item for item in instructions if len(item.parts) == 1 and item.parts[0].width_bits == 32]
    prefixes = [item for item in instructions if len(item.parts) > 1 and item.parts[0].width_bits == 32]
    conflicts.extend(
        (multi.inst_id, single.inst_id)
        for multi in prefixes
        for single in single32
        if report._parts_overlap(multi.parts[0], single.parts[0])
    )
    if conflicts:
        raise ValueError(f"candidate encoding collisions: {conflicts[:5]}")


def check_wide_reservations(document: dict[str, Any], manifest: dict[str, Any]) -> None:
    rows = [row for row in document["instructions"] if row["length_bits"] == 48]
    for reservation in manifest["wide_reservations"]:
        reserved_mask = int(reservation["mask"], 0)
        reserved_match = int(reservation["match"], 0)
        for row in rows:
            for part in row["encoding"]["parts"]:
                if part["width_bits"] != 48:
                    continue
                mask = int(part["mask"], 0)
                match = int(part["match"], 0)
                common = mask & reserved_mask
                if ((match ^ reserved_match) & common) == 0:
                    raise ValueError(
                        f"reserved W=1 {reservation['family']} overlaps {row['id']}"
                    )


def reservation_row(reservation: dict[str, Any]) -> dict[str, Any]:
    return {
        "id": f"gqm_wide_reserved_{reservation['family'].lower()}",
        "mnemonic": f"{reservation['family']}.RESERVED",
        "asm": f"{reservation['family'].lower()}.reserved",
        "group": "General",
        "length_bits": 48,
        "encoding_kind": "HL48",
        "encoding": {
            "length_bits": 48,
            "parts": [
                {
                    "index": 0,
                    "width_bits": 48,
                    "mask": reservation["mask"],
                    "match": reservation["match"],
                    "fields": [],
                }
            ],
        },
        "parts": [],
    }


def check_external_catalogs(candidate: list[dict[str, Any]], manifest: dict[str, Any], report) -> None:
    wide = [reservation_row(item) for item in manifest["wide_reservations"]]
    wide_scoped = [
        scoped_form(row, scope, code, prefix)
        for row in wide
        for scope, (code, prefix) in SCOPES.items()
    ]
    for relative in ("isa/v0.59/linxisa-v0.59.json", "isa/v0.59.2/linxisa-v0.59.2.json"):
        published = json.loads((ROOT / relative).read_text())
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            published_path = base / "published.json"
            candidate_path = base / "candidate.json"
            published_path.write_text(json.dumps(published))
            candidate_path.write_text(json.dumps({"instructions": [*candidate, *wide, *wide_scoped]}))
            published_instructions = report._build_instructions(report._extract_patterns(published_path))
            candidate_instructions = report._build_instructions(report._extract_patterns(candidate_path))
        overlaps = set()
        for candidate_instruction in candidate_instructions:
            for published_instruction in published_instructions:
                if report._inst_overlap(candidate_instruction, published_instruction):
                    overlaps.add(published_instruction.mnemonic)
                elif len(candidate_instruction.parts) > 1 and len(published_instruction.parts) == 1:
                    if report._parts_overlap(candidate_instruction.parts[0], published_instruction.parts[0]):
                        overlaps.add(published_instruction.mnemonic)
        if not overlaps or not overlaps <= RETIRED:
            raise ValueError(f"candidate has unexpected published overlaps in {relative}: {sorted(overlaps)}")
        document = copy.deepcopy(published)
        document["instructions"] = [
            row for row in document["instructions"] if row["mnemonic"] not in RETIRED
        ]
        document["instructions"].extend([*candidate, *wide, *wide_scoped])
        document["instruction_count"] = len(document["instructions"])
        check_collisions(document, report)
    reservations = json.loads((ROOT / "isa/v0.59/state/extension_encoding_reservations.json").read_text())
    reservation_rows = []
    for index, item in enumerate(reservations["reservations"]):
        parts = [
            {
                "index": int(part["index"]),
                "width_bits": int(part["width_bits"]),
                "mask": part["mask"],
                "match": part["match"],
                "fields": [],
            }
            for part in item["encoding"]
        ]
        reservation_rows.append(
            {
                "id": f"pto_reservation_{index}",
                "mnemonic": item["mnemonic"],
                "length_bits": item["length_bits"],
                "encoding": {"parts": parts},
            }
        )
    with tempfile.TemporaryDirectory() as directory:
        base = Path(directory)
        reservation_path = base / "reservations.json"
        candidate_path = base / "candidate.json"
        reservation_path.write_text(json.dumps({"instructions": reservation_rows}))
        candidate_path.write_text(json.dumps({"instructions": [*candidate, *wide, *wide_scoped]}))
        reservation_instructions = report._build_instructions(report._extract_patterns(reservation_path))
        candidate_instructions = report._build_instructions(report._extract_patterns(candidate_path))
    conflicts = []
    for candidate_instruction in candidate_instructions:
        for reservation_instruction in reservation_instructions:
            if report._inst_overlap(candidate_instruction, reservation_instruction):
                conflicts.append((candidate_instruction.inst_id, reservation_instruction.inst_id))
            elif len(candidate_instruction.parts) > 1 and len(reservation_instruction.parts) == 1:
                if report._parts_overlap(candidate_instruction.parts[0], reservation_instruction.parts[0]):
                    conflicts.append((candidate_instruction.inst_id, reservation_instruction.inst_id))
            elif len(reservation_instruction.parts) > 1 and len(candidate_instruction.parts) == 1:
                if report._parts_overlap(reservation_instruction.parts[0], candidate_instruction.parts[0]):
                    conflicts.append((candidate_instruction.inst_id, reservation_instruction.inst_id))
    if conflicts:
        raise ValueError(f"candidate overlaps PTO reservation: {conflicts[:5]}")


def select_inherited_pto_commands(document: dict[str, Any]) -> None:
    # The published PTO import is input provenance. Only inherited command
    # forms belong in the effective candidate's active common-subset index.
    commands = document["state"]["pto_command_forms"]
    rows = [row for row in commands["forms"] if row["mnemonic"] not in RETIRED]
    fields = [field for row in rows for field in row["fields"]]
    commands.update(
        forms=rows, form_count=len(rows),
        form_constraint_count=sum(len(row["constraints"]) for row in rows),
        operand_field_count=len({field["name"] for field in fields}),
        operand_piece_count=sum(len(field["pieces"]) for field in fields),
        semantic_handler_count=len({row["semantic_handler"] for row in rows}),
        inherited_from="isa/v0.58/state/pto_command_forms.json",
    )


def build_candidate() -> dict[str, Any]:
    manifest = json.loads((CANDIDATE / "manifest.json").read_text())
    check_published_hashes(manifest)
    golden = load_module("linx_build_golden", ROOT / "tools/isa/build_golden.py")
    report = load_module("linx_report_encoding_space", ROOT / "tools/isa/report_encoding_space.py")
    with tempfile.TemporaryDirectory() as directory:
        source = Path(directory) / "v0.58"
        shutil.copytree(BASE, source)
        shutil.copy(CANDIDATE / "opcodes/lx_hl48.opc", source / "opcodes/gqm_func_v1.opc")
        update_classification(source)
        update_field_definitions(source)
        document = golden.build(source)
    document["instructions"] = [
        row for row in document["instructions"]
        if not (
            row["mnemonic"] in RETIRED
            and str(row.get("source", {}).get("file", "")).endswith("opcodes/lx_hl48.opc")
        )
    ]
    candidate_names = set(json.loads((CANDIDATE / "classification.json").read_text()))
    select_inherited_pto_commands(document)
    candidate = [row for row in document["instructions"] if row["mnemonic"] in candidate_names]
    if len(candidate) != 4:
        raise ValueError(f"expected four candidate forms, found {len(candidate)}")
    document["instructions"].extend(
        scoped_form(row, scope, code, prefix)
        for row in candidate
        for scope, (code, prefix) in SCOPES.items()
    )
    document["instructions"].sort(key=lambda row: (str(row["mnemonic"]), int(row["length_bits"]), str(row["id"])))
    document["instruction_count"] = len(document["instructions"])
    document["version"] = manifest["profile"]
    document["candidate"] = manifest
    check_collisions(document, report)
    check_wide_reservations(document, manifest)
    new_rows = [
        row for row in document["instructions"]
        if row["mnemonic"] in candidate_names and
        (row.get("gqm_scope") or str(row.get("source", {}).get("file", "")).endswith("gqm_func_v1.opc"))
    ]
    check_external_catalogs(new_rows, manifest, report)
    return document


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=DEFAULT_OUTPUT)
    parser.add_argument("--check", action="store_true", help="Build and validate without writing output")
    arguments = parser.parse_args()
    document = build_candidate()
    if not arguments.check:
        arguments.out.parent.mkdir(parents=True, exist_ok=True)
        arguments.out.write_text(json.dumps(document, sort_keys=True, indent=2) + "\n")
        print(arguments.out)
    print(f"OK: {document['instruction_count']} candidate forms including 12 scoped GQM carriers")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
