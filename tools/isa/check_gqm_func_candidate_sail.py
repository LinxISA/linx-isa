#!/usr/bin/env python3
"""Validate the opt-in function-encoded GQM Sail candidate."""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import shutil
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[2]
TOOLCHAIN = ROOT / "isa/sail/toolchain.json"
CANDIDATE = ROOT / "isa/candidates/gqm-func-v1/sail"


def replace_once(path: Path, old: str, new: str) -> None:
    text = path.read_text(encoding="utf-8")
    if text.count(old) != 1:
        raise ValueError(f"candidate Sail injection anchor changed: {path}: {old!r}")
    path.write_text(text.replace(old, new), encoding="utf-8")


def compose_candidate(destination: Path) -> None:
    shutil.copytree(ROOT / "isa/sail", destination)
    for source in sorted(CANDIDATE.rglob("*")):
        if source.is_file():
            target = destination / source.relative_to(CANDIDATE)
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(source, target)
    replace_once(
        destination / "model/state/state.sail",
        "register gpr31 : bits(64) = 0x0000_0000_0000_0000\n",
        "register gpr31 : bits(64) = 0x0000_0000_0000_0000\n\n"
        "// Candidate-only owner for the shared scalar issue slot.\n"
        "register scalar_extension_pending : bool = false\n",
    )
    replace_once(
        destination / "model/execute/scoped_scalar.sail",
        "  if not_bool(is_none(scoped_scalar_pending)) then return ScopedBusy;\n",
        "  if scalar_extension_pending | not_bool(is_none(scoped_scalar_pending)) "
        "then return ScopedBusy;\n",
    )
    replace_once(
        destination / "model/execute/scoped_scalar_queues.sail",
        "  if not_bool(is_none(scoped_scalar_pending)) then return false;\n",
        "  if scalar_extension_pending | not_bool(is_none(scoped_scalar_pending)) "
        "then return false;\n",
    )
    replace_once(
        destination / "model/decode/decode.sail",
        "function decode_execute48(inst : bits(48)) -> unit = {",
        "function decode_execute48_legacy(inst : bits(48)) -> unit = {",
    )
    replace_once(
        destination / "model/decode/decode.sail",
        "function decode_execute64(inst : bits(64)) -> unit = {",
        "function decode_execute64_legacy(inst : bits(64)) -> unit = {",
    )


def run(command: list[str], *, input_text: str | None = None) -> str:
    result = subprocess.run(
        command,
        cwd=ROOT,
        input=input_text,
        text=True,
        capture_output=True,
        check=False,
    )
    output = (result.stdout or "") + (result.stderr or "")
    if result.returncode:
        raise RuntimeError(f"{' '.join(command)} failed:\n{output}")
    return output


def validate_candidate(sail: str, sail_tree: Path, output: Path) -> None:
    entry = sail_tree / "model/linxisa_gqm_candidate.sail"
    directed_tests = (
        sail_tree / "tests/gqm_candidate_tests.sail",
        sail_tree / "tests/gqm_addressed_memory_tests.sail",
    )
    memo = output / "z3-memo"
    run([sail, "--memo-z3-path", str(memo), "--just-check", str(entry)])
    run(
        [
            sail,
            "--memo-z3-path",
            str(memo),
            "-c",
            "-o",
            str(output / "linxisa_gqm_candidate"),
            str(entry),
        ]
    )
    for test in directed_tests:
        directed = run(
            [
                sail,
                "--memo-z3-path",
                str(memo),
                "--no-color",
                "--no-warn",
                "-i",
                str(test),
            ],
            input_text="main()\n:run\n",
        )
        if "Result = ()" not in directed:
            raise RuntimeError(
                f"GQM candidate directed execution did not complete: {test}"
            )


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--export",
        type=Path,
        help="compose the candidate into this fresh directory and retain it",
    )
    arguments = parser.parse_args(argv)
    expected = str(json.loads(TOOLCHAIN.read_text(encoding="utf-8"))["sail_version"])
    sail = shutil.which("sail")
    if sail is None:
        raise SystemExit("GQM Sail check failed: sail binary not found")
    version = run([sail, "--version"])
    if f"Sail {expected}" not in version:
        raise SystemExit(
            f"GQM Sail check failed: expected Sail {expected}, got {version.strip()!r}"
        )
    if arguments.export is not None:
        sail_tree = arguments.export.resolve()
        compose_candidate(sail_tree)
        with tempfile.TemporaryDirectory(prefix="linx-gqm-sail-build-") as directory:
            validate_candidate(sail, sail_tree, Path(directory))
        print(f"Retained composed candidate at {sail_tree}")
    else:
        with tempfile.TemporaryDirectory(prefix="linx-gqm-sail-") as directory:
            output = Path(directory)
            sail_tree = output / "sail"
            compose_candidate(sail_tree)
            validate_candidate(sail, sail_tree, output)
    print(
        "OK: function-encoded GQM candidate passed Sail parser, C backend, "
        "and directed request/completion plus addressed-memory execution"
    )
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, RuntimeError, ValueError) as error:
        raise SystemExit(f"GQM Sail check failed: {error}") from error
