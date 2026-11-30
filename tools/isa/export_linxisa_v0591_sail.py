#!/usr/bin/env python3
"""Export a self-contained Sail package for the canonical LinxISA v0.59 profile."""

from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

try:
    from v0591_sail_hard_break import harden_decoder
    from v0591_sail_hard_break import validate_catalog
    from v0591_sail_hard_break import verify_hardened_tree
except ModuleNotFoundError:
    from tools.isa.v0591_sail_hard_break import harden_decoder
    from tools.isa.v0591_sail_hard_break import validate_catalog
    from tools.isa.v0591_sail_hard_break import verify_hardened_tree


ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "isa/sail"
SPEC = ROOT / "isa/v0.59/linxisa-v0.59.json"
PROFILE_SOURCE = ROOT / "isa/v0.59/sail"
ENTRY = "model/linxisa_v0591.sail"
MANIFEST = "linxisa-v0591-sail-package.json"

DIRECTED_TESTS = (
    "v0591_candidate_dispatch_tests.sail",
    "v0591_hard_break_tests.sail",
    "v0591_target_snapshot_tests.sail",
    "v0591_fence_effect_tests.sail",
    "v0591_dimension_tests.sail",
)

# Only model components actually included by the 0.59.1 entry belong in its package.
SHARED_FILES = (
    "toolchain.json",
    "model/lib/common.sail",
    "model/decode/scoped_scalar.sail",
    "model/execute/scoped_scalar.sail",
    "model/execute/scoped_scalar_agu.sail",
    "model/execute/scoped_scalar_atomic.sail",
    "model/execute/scoped_scalar_queues.sail",
    "model/execute/v0591_candidate_dispatch.sail",
    "model/state/hscb_dispatch.sail",
    "model/state/msgb_bse.sail",
    "model/state/msgb_receive.sail",
    "model/state/msgb_registers.sail",
    "model/state/msgb_transport.sail",
)


def package_sources() -> dict[str, Path]:
    sources = {name: SOURCE / name for name in SHARED_FILES}
    for name in (
        ENTRY,
        "model/state/state.sail",
        "model/execute/execute.sail",
        "README.md",
    ):
        sources[name] = PROFILE_SOURCE / name
    for name in DIRECTED_TESTS:
        sources["tests/" + name] = PROFILE_SOURCE / name
    return sources


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def canonical_sha256(value: object) -> str:
    return hashlib.sha256(
        json.dumps(value, sort_keys=True, separators=(",", ":")).encode("utf-8")
    ).hexdigest()


def package_files(root: Path) -> dict[str, str]:
    return {
        path.relative_to(root).as_posix(): sha256(path)
        for path in sorted(root.rglob("*"))
        if path.is_file() and path.name not in {MANIFEST, "SHA256SUMS"}
    }


def run_generator(output: Path) -> None:
    result = subprocess.run(
        [
            sys.executable,
            str(ROOT / "tools/isa/gen_sail_decode.py"),
            "--spec",
            str(SPEC),
            "--track-scalar-body",
            "--execute",
            str(output / "model/execute/execute.sail"),
            "--out",
            str(output / "model/decode/decode.sail"),
        ],
        cwd=ROOT,
        capture_output=True,
        text=True,
        check=False,
    )
    if result.returncode:
        raise ValueError(
            result.stderr or result.stdout or "Sail decoder generation failed"
        )


def export(output: Path) -> dict:
    if output.exists():
        raise ValueError(f"output already exists: {output}")
    spec = json.loads(SPEC.read_text(encoding="utf-8"))
    validate_catalog(spec)
    output.mkdir(parents=True)
    for name, source in package_sources().items():
        target = output / name
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, target)
    # The shared candidate dispatcher predates R1 header/body tracking. Bind
    # authorized scoped scalar attempts to the same phase change as raw scalars.
    dispatch = output / "model/execute/v0591_candidate_dispatch.sail"
    shared = dispatch.read_text(encoding="utf-8")
    prepare = "        let result = prepare_scoped_scalar("
    if shared.count(prepare) != 1:
        raise ValueError("R1 scoped scalar preparation entry changed")
    dispatch.write_text(
        shared.replace(prepare, "        if applicable then v0591_enter_scalar_body() else ();\n" + prepare),
        encoding="utf-8",
    )
    run_generator(output)
    decoder = output / "model/decode/decode.sail"
    decoder.write_text(
        harden_decoder(decoder.read_text(encoding="utf-8")), encoding="utf-8"
    )
    verify_hardened_tree(output)
    files = package_files(output)
    package = {
        "schema": "linxisa.sail-package.v1",
        "profile": "v0.59",
        "version": "0.59.1",
        "state": spec["release_status"]["state"],
        "hard_break": {
            "obsolete_forms_removed": 193,
            "reserved_encoding_records": 10,
            "legacy_vector_state_present": False,
        },
        "entry": "model/linxisa_v0591.sail",
        "catalog": {
            "path": "isa/v0.59/linxisa-v0.59.json",
            "sha256": sha256(SPEC),
            "instruction_count": spec["instruction_count"],
        },
        "toolchain": json.loads(
            (ROOT / "isa/sail/toolchain.json").read_text(encoding="utf-8")
        ),
        "files": files,
        "files_sha256": canonical_sha256(files),
    }
    (output / MANIFEST).write_text(
        json.dumps(package, indent=2, sort_keys=True) + "\n", encoding="utf-8"
    )
    (output / "SHA256SUMS").write_text(
        "\n".join(f"{digest}  {path}" for path, digest in files.items()) + "\n",
        encoding="utf-8",
    )
    return package


def check(output: Path) -> None:
    package_path = output / MANIFEST
    package = json.loads(package_path.read_text(encoding="utf-8"))
    if package.get("schema") != "linxisa.sail-package.v1":
        raise ValueError("Sail package has the wrong schema")
    if package.get("entry") != "model/linxisa_v0591.sail":
        raise ValueError("Sail package has the wrong canonical entry")
    if (output / package["entry"]).read_text(encoding="utf-8") != (
        PROFILE_SOURCE / ENTRY
    ).read_text(encoding="utf-8"):
        raise ValueError("Sail package entry is stale")
    verify_hardened_tree(output)
    files = package_files(output)
    if package.get("files") != files or package.get("files_sha256") != canonical_sha256(
        files
    ):
        raise ValueError("Sail package file hashes are stale")
    expected_sums = (
        "\n".join(f"{digest}  {path}" for path, digest in files.items()) + "\n"
    )
    if (output / "SHA256SUMS").read_text(encoding="utf-8") != expected_sums:
        raise ValueError("Sail package checksums are stale")
    with tempfile.TemporaryDirectory(
        prefix="linx-sail-v0591-export-check-"
    ) as directory:
        expected = Path(directory) / "sail"
        export(expected)
        expected_files = package_files(expected)
        expected_package = json.loads((expected / MANIFEST).read_text())
    if package != expected_package or files != expected_files:
        raise ValueError("Sail package differs from a fresh export")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--output", type=Path)
    mode.add_argument("--check", type=Path)
    args = parser.parse_args()
    try:
        if args.output is not None:
            package = export(args.output.resolve())
            print(
                json.dumps(
                    {"output": str(args.output.resolve()), **package}, sort_keys=True
                )
            )
        else:
            check(args.check.resolve())
            print(f"LinxISA v0.59.1 Sail package is current: {args.check.resolve()}")
    except (KeyError, OSError, ValueError, json.JSONDecodeError) as error:
        raise SystemExit(f"v0.59.1 Sail export failed: {error}") from error
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
