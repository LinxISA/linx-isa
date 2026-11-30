"""Keep engineering inputs in the checkout and out of the reader sites."""

from pathlib import Path


# These paths are consumed by local runners and release tooling.
ENGINEERING_DIRECTORIES = (
    "bringup/gates/evidence/",
    "bringup/gates/logs/",
)
ENGINEERING_FILES = {
    "check_documentation.py",
    "translation-manifest.json",
    "bringup/agent_runs/manifest.yaml",
    "bringup/agent_runs/2026-06-14-codex-repo-audit.md",
    "bringup/agent_runs/2026-07-16-fishtoucher-simt-recurrence.md",
    "bringup/agent_runs/checklists/architecture_docs.md",
    "bringup/agent_runs/checklists/emulator_qemu.md",
    "bringup/agent_runs/checklists/integration_release.md",
    "bringup/agent_runs/checklists/linxcore_rtl.md",
    "bringup/agent_runs/checklists/specint_qemu.md",
    "bringup/agent_runs/checklists/testbench_verif.md",
    "bringup/agent_runs/checklists/trace_linxtrace.md",
    "bringup/ai_workload_bringup_flow.json",
    "bringup/branch_cleanup_manifest.json",
    "bringup/component-lock.v0.58.json",
    "bringup/contracts/linxcore_perf_floor.json",
    "bringup/contracts/pyc_artifact_contract.md",
    "bringup/contracts/pyc_linxcore_interface_contract.json",
    "bringup/contracts/pyc_linxcore_interface_contract.md",
    "bringup/gate_registry.json",
    "bringup/gates/linxcore_perf_latest.json",
    "bringup/spec_linxcore_xcheck.md",
}


def engineering_only(path: str) -> bool:
    return path in ENGINEERING_FILES or path.startswith(ENGINEERING_DIRECTORIES)


def on_files(files, **kwargs):
    for file in list(files):
        if engineering_only(file.src_uri):
            files.remove(file)
        elif file.inclusion.is_included() and Path(file.src_uri).suffix in {".md", ".adoc", ".tex"}:
            if has_private_name(file.content_string):
                raise ValueError(f"Implementation repository name in reader source: {file.src_uri}")


def has_private_name(text: str) -> bool:
    # LinxCoreModel is a separately named functional model.
    text = text.lower().replace("linxcoremodel", "").replace("灵犀coremodel", "")
    return any(name in text for name in ("linxcore", "fishtoucher", "灵犀core", "乱序摸鱼"))


def on_post_build(config, **kwargs):
    site = Path(config.site_dir)
    suffixes = {".html", ".json", ".xml", ".svg", ".md", ".txt", ".tex", ".yaml", ".yml"}
    for path in site.rglob("*"):
        if not path.is_file():
            continue
        relative = path.relative_to(site).as_posix()
        if has_private_name(relative) or (
            path.suffix.lower() in suffixes and has_private_name(path.read_text(encoding="utf-8"))
        ):
            raise ValueError(f"Implementation repository name present in public output: {relative}")
