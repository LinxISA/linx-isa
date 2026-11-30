#!/usr/bin/env python3
"""
Validate LinxCore architecture contract docs and navigation wiring.
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
from pathlib import Path


REQUIRED_TOPLEVEL_DOCS = [
    "docs/architecture/README.md",
    "docs/architecture/v0.58-architecture-contract.md",
]

CANONICAL_ARCH_DOCS = [
    "rtl/LinxCore/docs/architecture/overview.md",
    "rtl/LinxCore/docs/architecture/microarchitecture.md",
    "rtl/LinxCore/docs/architecture/interfaces.md",
    "rtl/LinxCore/docs/architecture/verification-matrix.md",
    "rtl/LinxCore/docs/architecture/module-catalog.md",
    "rtl/LinxCore/docs/architecture/pipeline-stage-catalog.md",
]

MICROARCH_CONTRACT = (
    "rtl/LinxCore/docs/architecture/microarchitecture-contract.json"
)

REQUIRED_MATRIX_GATE_NAMES = [
    "LinxCore::microarchitecture contract harness",
    "Architecture::LinxCore architecture contract lint",
    "Architecture::mkdocs architecture nav/docs",
    "LinxCore::stage/connectivity lint",
    "LinxCore::opcode parity",
    "LinxCore::runner protocol",
    "LinxCore::trace schema and memory smoke",
    "LinxCore::cosim smoke",
    "Testbench::ROB bookkeeping",
    "Testbench::block struct pyc flow smoke",
    "pyCircuit::CPU C++ smoke",
    "pyCircuit::QEMU vs pyCircuit trace diff",
    "pyCircuit::interface contract gate",
    "LinxTrace::contract sync lint",
    "LinxTrace::sample trace lint",
    "LinxTrace::semver compatibility gate",
]

REQUIRED_CONTRACT_IDS = [
    "LC-ARCH-DOC-001",
    "LC-MA-PIPE-001",
    "LC-MA-HAZ-001",
    "LC-MA-BLK-001",
    "LC-MA-PRV-001",
    "LC-MA-MMU-001",
    "LC-MA-IRQ-001",
    "LC-MA-MEM-001",
    "LC-MA-FWD-001",
    "LC-IF-PYC-001",
    "LC-IF-PYC-002",
    "LC-IF-TRACE-001",
    "LC-IF-TRACE-002",
    "LC-IF-SYNC-001",
]


def _load_text(path: Path) -> str:
    return path.read_text(encoding="utf-8", errors="replace")


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description="Validate LinxCore architecture contract docs")
    ap.add_argument("--root", default=".", help="Repository root")
    ap.add_argument("--strict", action="store_true", help="Enable strict content checks")
    ap.add_argument("--require-mkdocs", action="store_true", help="Require mkdocs nav wiring")
    ap.add_argument("--out", default="", help="Optional JSON report output path")
    args = ap.parse_args(argv)

    root = Path(args.root).resolve()
    errors: list[str] = []
    required_docs = REQUIRED_TOPLEVEL_DOCS + CANONICAL_ARCH_DOCS + [MICROARCH_CONTRACT]
    for rel in required_docs:
        path = root / rel
        if not path.is_file():
            errors.append(f"missing required architecture doc: {rel}")

    if errors:
        for err in errors:
            print(f"error: {err}", file=sys.stderr)
        return 1

    if args.require_mkdocs:
        for config in ("mkdocs.yml", "mkdocs.zh.yml"):
            nav = _load_text(root / config)
            if "architecture/v0.58-architecture-contract.md" not in nav:
                errors.append(f"{config} is missing the ISA architecture contract")
            if "architecture/linxcore/" in nav:
                errors.append(f"{config} links to retired implementation pages")

    if args.strict:
        heading_requirements = {
            "rtl/LinxCore/docs/architecture/overview.md": [
                "# LinxCore v0.58.1 Superscalar Bring-up Overview",
                "## Scope",
                "## Normative links",
            ],
            "rtl/LinxCore/docs/architecture/microarchitecture.md": [
                "# LinxCore v0.58.1 Microarchitecture Contract",
                "## Baseline superscalar contract",
                "## Pipeline contract (LC-MA-PIPE-001)",
                "## Hazard and replay contract (LC-MA-HAZ-001)",
                "## Privilege/trap contract (LC-MA-PRV-001)",
                "## MMU contract (LC-MA-MMU-001)",
                "## Interrupt contract (LC-MA-IRQ-001)",
                "## Memory-ordering contract (LC-MA-MEM-001)",
            ],
            "rtl/LinxCore/docs/architecture/interfaces.md": [
                "# LinxCore External Interface Contracts",
                "## pyCircuit-LinxCore interface contract (LC-IF-PYC-001)",
                "## Required commit payload contract (LC-IF-PYC-002)",
                "## LinxTrace schema contract (LC-IF-TRACE-001)",
                "## Trace compatibility contract (LC-IF-TRACE-002)",
                "## Cross-tool synchronization contract (LC-IF-SYNC-001)",
            ],
            "rtl/LinxCore/docs/architecture/verification-matrix.md": [
                "# LinxCore v0.58.1 Verification Matrix",
                "## G1 contract rows (normative)",
                "## Gate-to-contract traceability (required PR gates)",
                "## PR mandatory matrix",
            ],
        }
        for rel, tokens in heading_requirements.items():
            text = _load_text(root / rel)
            for token in tokens:
                if token not in text:
                    errors.append(f"{rel} missing required token: {token}")

        matrix_text = _load_text(root / "rtl/LinxCore/docs/architecture/verification-matrix.md")
        for gate_key in REQUIRED_MATRIX_GATE_NAMES:
            if gate_key not in matrix_text:
                errors.append(f"verification matrix missing gate key: {gate_key}")
        for contract_id in REQUIRED_CONTRACT_IDS:
            if contract_id not in matrix_text:
                errors.append(f"verification matrix missing contract id: {contract_id}")

        microarch_checker = (
            root
            / "rtl/LinxCore/tools/architecture/check_microarchitecture_contract.py"
        )
        if not microarch_checker.is_file():
            errors.append("missing LinxCore microarchitecture contract checker")
        else:
            result = subprocess.run(
                [
                    sys.executable,
                    str(microarch_checker),
                    "--root",
                    str(root / "rtl/LinxCore"),
                    "--strict",
                ],
                check=False,
                capture_output=True,
                text=True,
            )
            if result.returncode != 0:
                details = (result.stderr or result.stdout).strip()
                errors.append(
                    "LinxCore microarchitecture contract checker failed"
                    + (f": {details}" if details else "")
                )

    report = {
        "ok": len(errors) == 0,
        "errors": errors,
        "warnings": [],
        "checked_docs": required_docs,
    }

    if args.out:
        out_path = (root / args.out).resolve()
        out_path.parent.mkdir(parents=True, exist_ok=True)
        out_path.write_text(json.dumps(report, indent=2, sort_keys=True) + "\n", encoding="utf-8")

    if errors:
        for err in errors:
            print(f"error: {err}", file=sys.stderr)
        return 1

    print("ok: LinxCore architecture contract checks passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
