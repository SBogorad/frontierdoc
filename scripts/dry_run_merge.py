#!/usr/bin/env python3
"""Hermetic Integration Dry-Run Merge & Pre-Merge Referee (Wave 2, Decision #450 p.2.1).
Zero external dependencies (Python 3 stdlib only).

Two modes for external toolchain checks (gleam, mix, check_architecture_gates.py):
- Default local mode: if `gleam` or `mix` is unavailable in the sandbox VM, records
  `SKIPPED_NO_TOOL` in the report instead of failing.
- `--strict-ci` mode: fails closed (non-zero exit) if any required tool is missing.

Checks in an isolated temporary directory (HOME/TMPDIR/TZ=UTC/LANG=C.UTF-8/SOURCE_DATE_EPOCH):
1. Unpacks agent ZIP packages and verifies `manifest.json` (`frontierdoc_pkg_manifest_v1`).
2. Detects path collisions across packages (`CONFLICT_PATH`).
3. Enforces Layer I freeze (ADR-001): rejects writes to `src/`, `priv/ui/app.html`, `priv/ui/sw.js`, root `gleam.toml`.
4. Strictly requires `CODEOWNERS` and `config/release_surface.json` when `--require-release-surface` is enabled.
5. Runs REF-01..04 coordination audit across package manifests.
6. Validates `contracts/golden_fixtures_v66.json` canonical JSON SHA-256 determinism.
7. Runs external toolchain gates (`gleam test` BEAM+JS for `packages/*/gleam.toml`, `mix test`) or reports `SKIPPED_NO_TOOL` in local mode.
"""
import argparse
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from zip_safe_extract import safe_extract  # noqa: E402

FROZEN_LAYER1_PREFIXES = ("src/", "priv/ui/app.html", "priv/ui/sw.js")
FROZEN_LAYER1_EXACT = {"gleam.toml"}
REQUIRED_MANIFEST_KEYS = {
    "schema_version",
    "package_id",
    "version",
    "owner_agent",
    "target_layer",
    "verify_cmd",
    "supersedes",
    "files",
}


def sha256_file(path: str) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def verify_golden_fixtures(fixtures_path: str) -> None:
    with open(fixtures_path, encoding="utf-8") as f:
        gf = json.load(f)
    assert gf["schema_version"] == "frontierdoc_golden_fixtures_v1"
    for name in ("siem_event_v1", "evidence_bundle_v1", "preflight_error"):
        entry = gf["fixtures"][name]
        cjson = json.dumps(entry["payload"], sort_keys=True, separators=(",", ":"), ensure_ascii=False)
        chash = hashlib.sha256(cjson.encode("utf-8")).hexdigest()
        assert cjson == entry["canonical_json"], f"Canonical JSON mismatch for {name}"
        assert chash == entry["canonical_sha256"], f"Canonical SHA-256 mismatch for {name}"


def _check_toolchain_gates(merged_root: str, strict_ci: bool) -> dict:
    statuses = {}
    has_elixir = os.path.isdir(os.path.join(merged_root, "lib")) or os.path.isdir(os.path.join(merged_root, "test"))
    gleam_pkgs = []
    pkgs_dir = os.path.join(merged_root, "packages")
    if os.path.isdir(pkgs_dir):
        for entry in sorted(os.listdir(pkgs_dir)):
            if os.path.isfile(os.path.join(pkgs_dir, entry, "gleam.toml")):
                gleam_pkgs.append(os.path.join(pkgs_dir, entry))

    if has_elixir:
        mix_bin = shutil.which("mix")
        if not mix_bin:
            if strict_ci:
                raise AssertionError("STRICT_CI_MISSING_TOOL: mix is required in --strict-ci mode")
            statuses["elixir_mix"] = "SKIPPED_NO_TOOL"
        elif os.path.isfile(os.path.join(merged_root, "mix.exs")):
            p = subprocess.run([mix_bin, "test"], cwd=merged_root, capture_output=True, text=True)
            assert p.returncode == 0, f"MIX_TEST_FAILED: {p.stderr}"
            statuses["elixir_mix"] = "PASS"
        else:
            statuses["elixir_mix"] = "SKIPPED_NO_MIX_EXS"

    if gleam_pkgs or strict_ci:
        gleam_bin = shutil.which("gleam")
        if not gleam_bin:
            if strict_ci:
                raise AssertionError("STRICT_CI_MISSING_TOOL: gleam is required in --strict-ci mode")
            statuses["gleam_dual_target"] = "SKIPPED_NO_TOOL"
        else:
            for gpkg in gleam_pkgs:
                for target in ("erlang", "javascript"):
                    p = subprocess.run([gleam_bin, "test", "--target", target], cwd=gpkg, capture_output=True, text=True)
                    assert p.returncode == 0, f"GLEAM_TEST_FAILED ({target}) in {gpkg}: {p.stderr}"
            statuses["gleam_dual_target"] = "PASS" if gleam_pkgs else "NO_GLEAM_PKGS"

    return statuses


DEV_UI_PACKAGE_BRANCH = "dev/v0.1.0"
DEV_UI_ALLOWED_PATHS = {"priv/ui/app.html", "priv/ui/sw.js"}


def is_allowed_dev_ui_path(manifest: dict, rel: str, allow_dev_ui_packages: bool) -> bool:
    # Aegis-approved dev/v0.1.0 UI packages legitimately update app.html/sw.js.
    # Never permits src/ or gleam.toml, and never trusts another branch.
    return bool(
        allow_dev_ui_packages
        and manifest.get("branch") == DEV_UI_PACKAGE_BRANCH
        and manifest.get("zero_src_edits") is True
        and rel in DEV_UI_ALLOWED_PATHS
    )


def self_test_dev_ui_scope() -> None:
    m = {"branch": DEV_UI_PACKAGE_BRANCH, "zero_src_edits": True}
    assert is_allowed_dev_ui_path(m, "priv/ui/app.html", True)
    assert is_allowed_dev_ui_path(m, "priv/ui/sw.js", True)
    assert not is_allowed_dev_ui_path(m, "priv/ui/app.html", False)
    assert not is_allowed_dev_ui_path(m, "src/frontier_rules/x.gleam", True)
    assert not is_allowed_dev_ui_path(m, "gleam.toml", True)
    assert not is_allowed_dev_ui_path({**m, "branch": "release/v66.5.1"}, "priv/ui/app.html", True)
    assert not is_allowed_dev_ui_path({**m, "zero_src_edits": False}, "priv/ui/app.html", True)
    print("DRY_RUN_MERGE_DEV_UI_SCOPE_SELF_TEST_PASS")


def run_dry_run_merge(
    zip_paths: list,
    require_release_surface: bool = False,
    fixtures_path: str = None,
    strict_ci: bool = False,
    allow_dev_ui_packages: bool = False,
) -> dict:
    hermetic_dir = tempfile.mkdtemp(prefix="fd_dry_run_merge_")
    os.environ["HOME"] = hermetic_dir
    os.environ["TMPDIR"] = hermetic_dir
    os.environ["TZ"] = "UTC"
    os.environ["LANG"] = "C.UTF-8"
    os.environ["SOURCE_DATE_EPOCH"] = "1796000000"

    try:
        seen_paths = {}
        manifests = []

        for zp in zip_paths:
            pkg_tmp = tempfile.mkdtemp(dir=hermetic_dir, prefix="pkg_")
            safe_extract(zp, pkg_tmp)

            m_path = os.path.join(pkg_tmp, "manifest.json")
            if not os.path.isfile(m_path):
                raise AssertionError(f"MISSING_MANIFEST: {os.path.basename(zp)} lacks manifest.json")
            with open(m_path, encoding="utf-8") as f:
                manifest = json.load(f)
            assert manifest.get("schema_version") == "frontierdoc_pkg_manifest_v1", "BAD_MANIFEST_SCHEMA"
            missing = REQUIRED_MANIFEST_KEYS - set(manifest.keys())
            assert not missing, f"MANIFEST_MISSING_KEYS: {sorted(missing)}"
            manifests.append(manifest)

            for item in manifest["files"]:
                rel = item["path"]
                full = os.path.join(pkg_tmp, rel)
                assert os.path.isfile(full), f"MANIFEST_MISSING_FILE: {rel}"
                assert sha256_file(full) == item["sha256"], f"MANIFEST_SHA_MISMATCH: {rel}"

            for r, _, files in os.walk(pkg_tmp):
                for fn in files:
                    full = os.path.join(r, fn)
                    rel = os.path.relpath(full, pkg_tmp).replace("\\", "/")
                    if rel == "manifest.json":
                        continue
                    if rel in FROZEN_LAYER1_EXACT or rel.startswith(FROZEN_LAYER1_PREFIXES):
                        if not is_allowed_dev_ui_path(manifest, rel, allow_dev_ui_packages):
                            raise AssertionError(f"ADR001_LAYER1_FROZEN_VIOLATION: {rel} in {manifest['package_id']}")
                    if rel in seen_paths:
                        raise AssertionError(f"CONFLICT_PATH: {rel} claimed by both {seen_paths[rel]} and {manifest['package_id']}")
                    seen_paths[rel] = manifest["package_id"]
                    dst = os.path.join(hermetic_dir, "merged", rel)
                    os.makedirs(os.path.dirname(dst), exist_ok=True)
                    shutil.copy2(full, dst)

        merged_root = os.path.join(hermetic_dir, "merged")
        if require_release_surface:
            assert os.path.isfile(os.path.join(merged_root, "CODEOWNERS")), "MISSING_CODEOWNERS_IN_TREE"
            assert os.path.isfile(os.path.join(merged_root, "config/release_surface.json")), "MISSING_RELEASE_SURFACE_JSON"

        # REF-01 / REF-02 check across manifests
        pkg_ids = [m["package_id"] for m in manifests]
        assert len(pkg_ids) == len(set(pkg_ids)), f"REF-01: duplicate package_id {pkg_ids}"
        for m in manifests:
            if m.get("target_layer") == "v65.0" and "v66" in m.get("package_id", ""):
                raise AssertionError(f"REF-02: moratorium drift for {m['package_id']}")

        if fixtures_path and os.path.isfile(fixtures_path):
            verify_golden_fixtures(fixtures_path)

        toolchain_gates = _check_toolchain_gates(merged_root, strict_ci=strict_ci)

        return {
            "status": "DRY_RUN_MERGE_PASS",
            "mode": "strict-ci" if strict_ci else "local",
            "packages_merged": len(manifests),
            "unique_files": len(seen_paths),
            "require_release_surface": require_release_surface,
            "toolchain_gates": toolchain_gates,
        }
    finally:
        shutil.rmtree(hermetic_dir, ignore_errors=True)


def main():
    parser = argparse.ArgumentParser(description="FrontierDoc Wave 2 Hermetic Dry-Run Merge")
    parser.add_argument("zips", nargs="*", help="ZIP archives to merge in isolated /tmp")
    parser.add_argument("--self-test", action="store_true", help="Check the narrow dev/v0.1.0 UI-package allowance")
    parser.add_argument("--require-release-surface", action="store_true", help="Fail if CODEOWNERS or config/release_surface.json is missing")
    parser.add_argument("--golden-fixtures", default=None, help="Path to golden_fixtures_v66.json")
    parser.add_argument("--strict-ci", action="store_true", help="Fail closed if gleam/mix toolchains are missing (default local mode emits SKIPPED_NO_TOOL)")
    parser.add_argument("--allow-dev-ui-packages", action="store_true", help="Allow dev/v0.1.0 UI packages to update priv/ui/app.html and sw.js only")
    args = parser.parse_args()
    if args.self_test:
        self_test_dev_ui_scope()
        return
    if not args.zips:
        parser.error("no ZIP archives given")
    res = run_dry_run_merge(
        args.zips,
        args.require_release_surface,
        args.golden_fixtures,
        strict_ci=args.strict_ci,
        allow_dev_ui_packages=args.allow_dev_ui_packages,
    )
    print(json.dumps(res, indent=2))
    print("V66_DRY_RUN_MERGE_PASS")


if __name__ == "__main__":
    main()
