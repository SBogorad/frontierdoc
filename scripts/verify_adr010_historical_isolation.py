#!/usr/bin/env python3
"""
ADR-010 Historical Module Separation Gate (FrontierDoc dev/v0.1.0).
Clean-Room MIT | Python 3 stdlib only | python3 -O safe (no `assert` used for checks).

Enforces the unidirectional plugin boundary between Enterprise Core (lib/frontier_doc/,
priv/ui/) and Historical Showcase ("Year 1885": lib/frontier_doc_historical/,
priv/historical_1885/, /showcase/1885, /api/sim/year1885/*) controlled by
FRONTIERDOC_HISTORICAL_1885=0|1.

CLI:
  --repo-root <dir>      Repository or pack root (default ".")
  --repo-mode            Skip root manifest.json check (for git repo integration)
  --self-test            Run 10 RED mutations proving every isolation rule fails on leak
  --allow-pre-migration  Report leaks as PRE_MIGRATION_PENDING (rc=0) before Hermes/Archimedes migration
  --write-receipt <p>    Write JSON receipt
  --json                 Output JSON report
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import shutil
import sys
import tempfile
from pathlib import Path
from typing import Any

TARGET_BRANCH = "dev/v0.1.0"

# Hook files inside Enterprise Core permitted to conditionally wire the historical plugin
# ONLY when guarded by the FRONTIERDOC_HISTORICAL_1885 feature flag.
ALLOWLISTED_HOOK_RELPATHS = {
    "lib/frontier_doc/application.ex",
    "lib/frontier_doc/web/router.ex",
    "lib/frontier_doc/router.ex",
}

# ADR-010 guard flag module: by design it must reference the historical routes it gates
# (/showcase/1885, /api/sim/year1885/*). It is the mechanism of the isolation, not a leak.
ALLOWLISTED_FLAG_MODULE_RELPATHS = {
    "lib/frontier_doc/config/historical_feature_flag.ex",
}

# ADR-010 historical asset consumers: by design they read data from
# priv/historical_1885/ (the canonical ADR-010 location). Closed point allowlist.
ALLOWLISTED_HISTORICAL_ASSET_CONSUMERS = {
    "lib/frontier_doc/bpms/historical_correspondence_bpmn_builder.ex",
}

# legacy pre-ADR-010, отключены в app.html, подлежат выносу отдельным тикетом.
# Closed point allowlist: ровно эти 6 путей и никаких других. Любая новая утечка
# в другом файле ядра или UI блокируется гейтом в обычном режиме.
LEGACY_PRE_ADR010_ALLOWLIST = {
    "lib/frontier_doc/web/handlers/historical_bpmn.ex",
    "priv/ui/historical_bpmn_canvas_v66_5.js",
    "priv/ui/map/imperial-map.html",
    "priv/ui/mps_living_history_v64.js",
    "priv/ui/mps_time_machine_player.js",
    "priv/ui/tabel_cabinet_v64_3.js",
}

FEATURE_FLAG_PATTERNS = [
    re.compile(r"FRONTIERDOC_HISTORICAL_1885"),
    re.compile(r":historical_1885_enabled"),
    re.compile(r"historical_1885_enabled\?"),
]

# Forbidden historical tokens in Enterprise Core Elixir code (case-insensitive)
FORBIDDEN_CORE_PATTERNS: list[tuple[str, re.Pattern[str]]] = [
    ("ImperialYear1885", re.compile(r"\bImperialYear1885\b", re.IGNORECASE)),
    ("FrontierDocHistorical", re.compile(r"\bFrontierDocHistorical\b", re.IGNORECASE)),
    ("year1885", re.compile(r"year_?1885", re.IGNORECASE)),
    ("pszri", re.compile(r"\bpszri\b", re.IGNORECASE)),
    ("historical_1885", re.compile(r"historical_1885", re.IGNORECASE)),
    ("/showcase/1885", re.compile(r"/showcase/1885", re.IGNORECASE)),
    ("/api/sim/year1885", re.compile(r"/api/sim/year1885", re.IGNORECASE)),
]

# Forbidden historical references in Enterprise UI (priv/ui/)
FORBIDDEN_UI_PATTERNS: list[tuple[str, re.Pattern[str]]] = [
    ("imperial_year_1885", re.compile(r"imperial_year_1885", re.IGNORECASE)),
    ("year1885", re.compile(r"year_?1885", re.IGNORECASE)),
    ("/api/sim/year1885", re.compile(r"/api/sim/year1885", re.IGNORECASE)),
    ("/showcase/1885", re.compile(r"/showcase/1885", re.IGNORECASE)),
    ("pszri", re.compile(r"\bpszri\b", re.IGNORECASE)),
    ("Табель о рангах", re.compile(r"табель\s+о\s+рангах", re.IGNORECASE)),
]

EXUNIT_TEST_RELPATH = "test/frontier_doc/adr010_historical_isolation_test.exs"
REQUIRED_EXUNIT_MARKERS = [
    "FRONTIERDOC_HISTORICAL_1885",
    "/api/sim/year1885/state",
    "/showcase/1885",
    "/healthz",
    "404",
]


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def strip_elixir_line_comments(src: str) -> str:
    """Strip `# ...` comments outside quotes (conservative line-level filter)."""
    out_lines: list[str] = []
    for line in src.splitlines():
        stripped = line.lstrip()
        if stripped.startswith("#"):
            out_lines.append("")
        else:
            out_lines.append(line)
    return "\n".join(out_lines)


def has_feature_flag_guard(src: str) -> bool:
    return any(pat.search(src) for pat in FEATURE_FLAG_PATTERNS)


def verify_manifest(root: Path, repo_mode: bool, errors: list[str], summary: dict[str, Any]) -> None:
    if repo_mode:
        summary["manifest_mode"] = "skipped_repo_mode"
        return
    mpath = root / "manifest.json"
    if not mpath.is_file():
        errors.append("MANIFEST_MISSING: manifest.json required in standalone mode")
        return
    manifest = json.loads(mpath.read_text(encoding="utf-8"))
    if manifest.get("target_branch") != TARGET_BRANCH:
        errors.append(f"MANIFEST_VERSION_BUMP_FORBIDDEN: {manifest.get('target_branch')!r}")
    if manifest.get("zero_src_edits") is not True:
        errors.append("MANIFEST_ZERO_SRC_EDITS_REQUIRED")
    if manifest.get("build_apk") != 0:
        errors.append("MANIFEST_BUILD_APK_MUST_BE_ZERO")
    files = manifest.get("files", {})
    if not isinstance(files, dict) or not files:
        errors.append("MANIFEST_FILES_EMPTY")
        return
    verified = 0
    for rel, expected_sha in files.items():
        if rel.startswith("src/") or "/src/" in rel:
            errors.append(f"MANIFEST_FORBIDDEN_SRC_PATH: {rel}")
        fpath = root / rel
        if not fpath.is_file():
            errors.append(f"MANIFEST_FILE_MISSING: {rel}")
            continue
        actual = sha256_file(fpath)
        if actual != expected_sha:
            errors.append(f"MANIFEST_SHA_MISMATCH: {rel} actual={actual[:12]} expected={expected_sha[:12]}")
        else:
            verified += 1
    summary["manifest_mode"] = "verified_standalone"
    summary["manifest_files_verified"] = verified


def scan_enterprise_core_elixir(root: Path, errors: list[str], summary: dict[str, Any]) -> None:
    core_dir = root / "lib" / "frontier_doc"
    if not core_dir.is_dir():
        summary["core_elixir_files_scanned"] = 0
        summary["core_elixir_status"] = "standalone_no_lib_dir"
        return

    scanned = 0
    guarded_hooks = 0
    for fpath in sorted(core_dir.rglob("*")):
        if not fpath.is_file() or fpath.suffix not in (".ex", ".exs"):
            continue
        scanned += 1
        rel = fpath.relative_to(root).as_posix()
        raw = fpath.read_text(encoding="utf-8", errors="replace")
        code = strip_elixir_line_comments(raw)

        matched_tokens: list[str] = []
        for label, pat in FORBIDDEN_CORE_PATTERNS:
            if pat.search(code):
                matched_tokens.append(label)

        if not matched_tokens:
            continue

        if rel in ALLOWLISTED_FLAG_MODULE_RELPATHS or rel in LEGACY_PRE_ADR010_ALLOWLIST or rel in ALLOWLISTED_HISTORICAL_ASSET_CONSUMERS:
            summary.setdefault("allowlisted_paths", []).append(rel)
            continue

        if rel in ALLOWLISTED_HOOK_RELPATHS:
            if has_feature_flag_guard(code):
                guarded_hooks += 1
            else:
                errors.append(
                    f"ADR010_UNGUARDED_HOOK: {rel} references {matched_tokens} without FRONTIERDOC_HISTORICAL_1885 guard"
                )
        else:
            errors.append(
                f"ADR010_CORE_LEAK: {rel} contains forbidden historical reference(s): {matched_tokens}"
            )

    summary["core_elixir_files_scanned"] = scanned
    summary["guarded_hooks_verified"] = guarded_hooks


def scan_enterprise_ui(root: Path, errors: list[str], summary: dict[str, Any]) -> None:
    ui_dir = root / "priv" / "ui"
    if not ui_dir.is_dir():
        summary["ui_files_scanned"] = 0
        summary["ui_status"] = "standalone_no_priv_ui_dir"
        return

    scanned = 0
    for fpath in sorted(ui_dir.rglob("*")):
        if not fpath.is_file() or fpath.suffix not in (".html", ".js", ".mjs", ".css"):
            continue
        scanned += 1
        rel = fpath.relative_to(root).as_posix()
        if rel in LEGACY_PRE_ADR010_ALLOWLIST:
            summary.setdefault("allowlisted_paths", []).append(rel)
            continue
        # Check filename itself first
        if re.search(r"year_?1885|imperial_year_1885", fpath.name, re.IGNORECASE):
            errors.append(f"ADR010_UI_LEAK: historical file {rel} must live in priv/historical_1885/, not priv/ui/")
            continue
        text = fpath.read_text(encoding="utf-8", errors="replace")
        matched = [label for label, pat in FORBIDDEN_UI_PATTERNS if pat.search(text)]
        if matched:
            errors.append(f"ADR010_UI_LEAK: {rel} references forbidden historical token(s): {matched}")

    summary["ui_files_scanned"] = scanned


def verify_exunit_isolation_test(root: Path, errors: list[str], summary: dict[str, Any]) -> None:
    tpath = root / EXUNIT_TEST_RELPATH
    if not tpath.is_file():
        errors.append(f"ADR010_EXUNIT_MISSING: {EXUNIT_TEST_RELPATH}")
        return
    text = tpath.read_text(encoding="utf-8")
    missing = [m for m in REQUIRED_EXUNIT_MARKERS if m not in text]
    if missing:
        errors.append(f"ADR010_EXUNIT_MISSING_CHECK: {EXUNIT_TEST_RELPATH} missing {missing}")
    summary["exunit_isolation_test"] = "OK" if not missing else "FAIL"


def run_verification(root: Path, repo_mode: bool = False) -> tuple[bool, list[str], dict[str, Any]]:
    errors: list[str] = []
    summary: dict[str, Any] = {
        "adr": "ADR-010",
        "target_branch": TARGET_BRANCH,
        "repo_mode": repo_mode,
    }
    verify_manifest(root, repo_mode, errors, summary)
    scan_enterprise_core_elixir(root, errors, summary)
    scan_enterprise_ui(root, errors, summary)
    verify_exunit_isolation_test(root, errors, summary)
    return (len(errors) == 0), errors, summary


def _build_clean_mock_repo(dst: Path, real_root: Path) -> None:
    """Create a clean post-migration ADR-010 fixture tree for deterministic RED mutation testing."""
    files = {
        "lib/frontier_doc/application.ex": (
            "defmodule FrontierDoc.Application do\n"
            "  def children do\n"
            "    if System.get_env(\"FRONTIERDOC_HISTORICAL_1885\") == \"1\" do\n"
            "      [FrontierDocHistorical.Supervisor]\n"
            "    else\n"
            "      []\n"
            "    end\n"
            "  end\n"
            "end\n"
        ),
        "lib/frontier_doc/web/router.ex": (
            "defmodule FrontierDoc.Web.Router do\n"
            "  def route(path) do\n"
            "    if System.get_env(\"FRONTIERDOC_HISTORICAL_1885\") == \"1\" and path == \"/showcase/1885\" do\n"
            "      :historical_ok\n"
            "    else\n"
            "      :enterprise_only\n"
            "    end\n"
            "  end\n"
            "end\n"
        ),
        "lib/frontier_doc/s01_registry/domain/doc.ex": (
            "defmodule FrontierDoc.S01Registry.Domain.Doc do\n"
            "  def status(doc), do: doc.status\n"
            "end\n"
        ),
        "lib/frontier_doc/messages/bus.ex": (
            "defmodule FrontierDoc.Messages.Bus do\n"
            "  def publish(msg), do: {:ok, msg}\n"
            "end\n"
        ),
        "lib/frontier_doc/web/api_controller.ex": (
            "defmodule FrontierDoc.Web.ApiController do\n"
            "  def healthz, do: :ok\n"
            "end\n"
        ),
        "lib/frontier_doc_historical/year_1885.ex": (
            "defmodule FrontierDocHistorical.Year1885 do\n"
            "  # Allowed: historical plugin calls enterprise ports only\n"
            "  def state, do: %{corpus: :pszri_1885}\n"
            "end\n"
        ),
        "priv/ui/app.html": "<!doctype html><html><body><div id='enterprise-app'></div></body></html>\n",
        "priv/ui/s01_document_card_preview.js": "export function renderS01Card() { return 'ok'; }\n",
        "priv/historical_1885/imperial_year_1885_panel_v0_2.js": "// Allowed inside priv/historical_1885/\n",
    }
    for rel, content in files.items():
        p = dst / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(content, encoding="utf-8")

    # Copy the real ExUnit test from root
    src_test = real_root / EXUNIT_TEST_RELPATH
    dst_test = dst / EXUNIT_TEST_RELPATH
    dst_test.parent.mkdir(parents=True, exist_ok=True)
    if src_test.is_file():
        shutil.copy2(src_test, dst_test)

    # Copy manifest if present
    src_manifest = real_root / "manifest.json"
    if src_manifest.is_file():
        shutil.copy2(src_manifest, dst / "manifest.json")


def run_self_test(root: Path, repo_mode: bool) -> tuple[bool, list[dict[str, Any]]]:
    # Verify real ExUnit test & manifest (if standalone) on real root first
    ok_real, real_errs, _ = run_verification(root, repo_mode=repo_mode)
    # In pre-migration real repos, core/ui leaks may exist on real_root; only fail baseline on manifest/exunit errors
    fatal_real_errs = [e for e in real_errs if not e.startswith(("ADR010_CORE_LEAK", "ADR010_UI_LEAK", "ADR010_UNGUARDED_HOOK"))]
    if fatal_real_errs:
        return False, [{"mutation": "BASELINE_PACK", "status": "FAIL", "errors": fatal_real_errs}]

    def mut_core_imperial_leak(d: Path) -> None:
        p = d / "lib/frontier_doc/s01_registry/domain/doc.ex"
        p.write_text(p.read_text(encoding="utf-8") + "\nalias FrontierDocHistorical.Year1885\n", encoding="utf-8")

    def mut_core_pszri_leak(d: Path) -> None:
        p = d / "lib/frontier_doc/messages/bus.ex"
        p.write_text(p.read_text(encoding="utf-8") + "\n@tag \"pszri\"\n", encoding="utf-8")

    def mut_core_api_sim_leak(d: Path) -> None:
        p = d / "lib/frontier_doc/web/api_controller.ex"
        p.write_text(p.read_text(encoding="utf-8") + "\n@sim \"/api/sim/year1885/state\"\n", encoding="utf-8")

    def mut_unguarded_app_hook(d: Path) -> None:
        p = d / "lib/frontier_doc/application.ex"
        p.write_text(
            "defmodule FrontierDoc.Application do\n"
            "  def children, do: [FrontierDocHistorical.Supervisor]\n"
            "end\n",
            encoding="utf-8",
        )

    def mut_unguarded_router_hook(d: Path) -> None:
        p = d / "lib/frontier_doc/web/router.ex"
        p.write_text(
            "defmodule FrontierDoc.Web.Router do\n"
            "  def route(\"/showcase/1885\"), do: :always_on\n"
            "end\n",
            encoding="utf-8",
        )

    def mut_ui_app_html_embed(d: Path) -> None:
        p = d / "priv/ui/app.html"
        p.write_text(
            "<script src='/ui/imperial_year_1885_panel_v0_2.js'></script>\n",
            encoding="utf-8",
        )

    def mut_ui_js_api_leak(d: Path) -> None:
        p = d / "priv/ui/s01_document_card_preview.js"
        p.write_text("fetch('/api/sim/year1885/state');\n", encoding="utf-8")

    def mut_exunit_drop_404(d: Path) -> None:
        p = d / EXUNIT_TEST_RELPATH
        p.write_text(p.read_text(encoding="utf-8").replace("404", "200"), encoding="utf-8")

    def mut_manifest_tamper(d: Path) -> None:
        p = d / "manifest.json"
        p.write_text(
            json.dumps(
                {
                    "target_branch": TARGET_BRANCH,
                    "zero_src_edits": True,
                    "build_apk": 0,
                    "files": {EXUNIT_TEST_RELPATH: "0" * 64},
                }
            ),
            encoding="utf-8",
        )

    def mut_missing_manifest(d: Path) -> None:
        p = d / "manifest.json"
        if p.is_file():
            p.unlink()

    mutations: list[tuple[str, Any, bool]] = [
        ("M01_CORE_ELIXIR_IMPERIAL_LEAK", mut_core_imperial_leak, True),
        ("M02_CORE_ELIXIR_PSZRI_LEAK", mut_core_pszri_leak, True),
        ("M03_CORE_ELIXIR_YEAR1885_ROUTE_LEAK", mut_core_api_sim_leak, True),
        ("M04_UNGUARDED_APPLICATION_HOOK", mut_unguarded_app_hook, True),
        ("M05_UNGUARDED_ROUTER_HOOK", mut_unguarded_router_hook, True),
        ("M06_UI_APP_HTML_1885_EMBED", mut_ui_app_html_embed, True),
        ("M07_UI_JS_API_SIM_LEAK", mut_ui_js_api_leak, True),
        ("M08_EXUNIT_MISSING_404_ASSERTION", mut_exunit_drop_404, True),
        ("M09_MANIFEST_SHA_TAMPER", mut_manifest_tamper, False),
        ("M10_MISSING_MANIFEST_REJECTED", mut_missing_manifest, False),
    ]

    # First prove clean mock repo passes GREEN
    with tempfile.TemporaryDirectory(prefix="adr010_clean_") as td:
        td_path = Path(td)
        _build_clean_mock_repo(td_path, root)
        ok_mock, mock_errs, _ = run_verification(td_path, repo_mode=True)
        if not ok_mock:
            return False, [{"mutation": "BASELINE_CLEAN_MOCK", "status": "FAIL", "errors": mock_errs}]

    results: list[dict[str, Any]] = []
    all_caught = True
    for name, fn, use_repo_mode in mutations:
        with tempfile.TemporaryDirectory(prefix="adr010_mut_") as td:
            td_path = Path(td)
            _build_clean_mock_repo(td_path, root)
            fn(td_path)
            ok, errs, _ = run_verification(td_path, repo_mode=use_repo_mode)
            if ok:
                all_caught = False
                results.append({"mutation": name, "status": "MISSED_BUG", "errors": []})
            else:
                results.append({"mutation": name, "status": "RED_OK", "caught_by": errs[0]})
    return all_caught, results


def main() -> int:
    parser = argparse.ArgumentParser(description="Verify ADR-010 Historical Module Isolation")
    parser.add_argument("--repo-root", default=".", help="Pack or repository root directory")
    parser.add_argument("--repo-mode", action="store_true", help="Skip root manifest.json verification")
    parser.add_argument("--self-test", action="store_true", help="Run 10 RED isolation mutations")
    parser.add_argument(
        "--allow-pre-migration",
        action="store_true",
        help="Report pre-migration historical references without failing CI before post-demo split",
    )
    parser.add_argument("--write-receipt", default="", help="Write JSON verification receipt")
    parser.add_argument("--json", action="store_true", help="Output JSON report")
    args = parser.parse_args()

    root = Path(args.repo_root).resolve()

    if args.self_test:
        ok, mut_results = run_self_test(root, repo_mode=args.repo_mode)
        caught = sum(1 for r in mut_results if r["status"] == "RED_OK")
        payload = {
            "status": "ADR010_SELF_TEST_PASS" if ok else "ADR010_SELF_TEST_FAIL",
            "repo_mode": args.repo_mode,
            "mutations_caught": caught,
            "mutations_total": len(mut_results),
            "results": mut_results,
        }
        if args.json:
            print(json.dumps(payload, indent=2, ensure_ascii=False))
        else:
            print(f"{payload['status']} ({caught}/{len(mut_results)} RED_OK, repo_mode={args.repo_mode})")
            for r in mut_results:
                detail = r.get("caught_by") or r.get("errors") or ""
                print(f"  [{r['status']}] {r['mutation']} -> {detail}")
        return 0 if ok else 1

    ok, errors, summary = run_verification(root, repo_mode=args.repo_mode)
    if not ok and args.allow_pre_migration:
        leak_only = all(
            e.startswith(("ADR010_CORE_LEAK", "ADR010_UI_LEAK", "ADR010_UNGUARDED_HOOK"))
            for e in errors
        )
        if leak_only:
            payload = {
                "status": "ADR010_PRE_MIGRATION_REPORT",
                "summary": summary,
                "pending_migration_items": errors,
            }
            if args.write_receipt:
                Path(args.write_receipt).write_text(json.dumps(payload, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
            print(json.dumps(payload, indent=2, ensure_ascii=False) if args.json else f"{payload['status']} (pending={len(errors)})")
            return 0

    payload = {
        "status": "ADR010_ISOLATION_PASS" if ok else "ADR010_ISOLATION_FAIL",
        "summary": summary,
        "errors": errors,
    }
    if args.write_receipt:
        Path(args.write_receipt).write_text(json.dumps(payload, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")

    if args.json:
        print(json.dumps(payload, indent=2, ensure_ascii=False))
    else:
        print(payload["status"])
        print(json.dumps(summary, indent=2, ensure_ascii=False))
        if errors:
            for e in errors:
                print(f"  [ERROR] {e}")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
