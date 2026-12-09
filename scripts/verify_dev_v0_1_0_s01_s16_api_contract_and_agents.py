#!/usr/bin/env python3
"""
Verifier & RED-mutation self-test for FrontierDoc dev/v0.1.0:
  - contracts/s01_s16_http_api_contract_v1.json (1-to-1 parity with s01_s16_tdd_r1 & Archimedes UI v1.0.1)
  - finalized AGENTS.md (60-100 lines, balanced fences, dev/v0.1.0 commands, ADR-010, 0 v66 refs)

Clean-Room MIT | Python 3 stdlib only | python3 -O safe.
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
CONTRACT_REL = "contracts/s01_s16_http_api_contract_v1.json"
AGENTS_REL = "AGENTS.md"

REQUIRED_S01_ERROR_CODES = {
    "SIGNED_DOCUMENT_IMMUTABLE": 409,
    "REVOKE_REASON_REQUIRED": 422,
    "REGISTRATION_REQUIRES_HUMAN_SIGNATURE": 422,
    "ONLY_EDITOR_CAN_DISCARD_BRANCH": 403,
    "DOCUMENT_NOT_FOUND": 404,
    "PHYSICAL_DELETE_FORBIDDEN": 405,
    "AGENT_PROCESSING_FORBIDDEN": 403,
    "IDEMPOTENCY_PAYLOAD_MISMATCH": 409,
    "IDEMPOTENCY_SCOPE_MISMATCH": 409,
    "VERSION_CONFLICT": 409,
    "COMMAND_IN_FLIGHT": 409,
}

REQUIRED_S16_ERROR_CODES = {
    "DOCUMENT_ACCESS_DENIED_OR_NOT_FOUND": 404,
    "DLP_RAW_PII_REJECTED": 422,
    "AGENT_PROCESSING_FORBIDDEN": 403,
    "INVALID_STAGE": 422,
}

REQUIRED_UI_CARD_FIELDS = [
    "doc_id",
    "version",
    "status",
    "agent_processing_allowed",
    "sections_tz37_s7",
    "branch_graph_b10",
    "route_and_resolutions",
    "read_log",
]


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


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


def verify_api_contract(root: Path, errors: list[str], summary: dict[str, Any]) -> None:
    cpath = root / CONTRACT_REL
    if not cpath.is_file():
        errors.append(f"API_CONTRACT_MISSING: {CONTRACT_REL}")
        return
    data = json.loads(cpath.read_text(encoding="utf-8"))

    if data.get("target_branch") != TARGET_BRANCH:
        errors.append(f"API_VERSION_BUMP_FORBIDDEN: {data.get('target_branch')!r}")
    if data.get("build_apk") != 0:
        errors.append("API_BUILD_APK_MUST_BE_ZERO")
    if data.get("layer1_src_frozen") is not True:
        errors.append("API_LAYER1_SRC_MUST_BE_FROZEN")

    s01 = data.get("s01_document_registry", {})
    s16 = data.get("s16_process_graph", {})

    # S-01 error codes & ACL 404 invariant
    s01_err_map = {e["code"]: e for e in s01.get("error_codes", []) if isinstance(e, dict)}
    for code, expected_status in REQUIRED_S01_ERROR_CODES.items():
        entry = s01_err_map.get(code)
        if not entry:
            errors.append(f"S01_ERROR_CODE_MISSING: {code}")
        elif entry.get("http_status") != expected_status:
            errors.append(f"S01_ERROR_STATUS_MISMATCH: {code} got={entry.get('http_status')} expected={expected_status}")
    not_found = s01_err_map.get("DOCUMENT_NOT_FOUND", {})
    if 403 not in not_found.get("forbidden_statuses", []):
        errors.append("S01_ACL_MUST_FORBID_403_ON_DOCUMENT_NOT_FOUND")

    # UI card projection parity with Archimedes v1.0.1
    ui_proj = s01.get("ui_card_projection", {})
    proj_fields = ui_proj.get("required_fields", [])
    missing_ui = [f for f in REQUIRED_UI_CARD_FIELDS if f not in proj_fields]
    if missing_ui:
        errors.append(f"S01_UI_PROJECTION_MISSING_FIELDS: {missing_ui}")
    if len(ui_proj.get("sections_tz37_s7_ids", [])) != 6:
        errors.append("S01_UI_PROJECTION_MUST_HAVE_6_SECTIONS")

    # S-01 endpoints count & DELETE 405
    s01_eps = s01.get("endpoints", [])
    if len(s01_eps) != 11:
        errors.append(f"S01_ENDPOINT_COUNT_MISMATCH: got {len(s01_eps)}, expected 11")
    del_ep = next((ep for ep in s01_eps if ep.get("method") == "DELETE"), None)
    if not del_ep or del_ep.get("success_status") is not None or "PHYSICAL_DELETE_FORBIDDEN" not in del_ep.get("error_codes", []):
        errors.append("S01_DELETE_MUST_BE_UNCONDITIONALLY_405")

    # S-16 invariants
    if s16.get("ui_in_v1") is not False:
        errors.append("S16_UI_IN_V1_MUST_BE_FALSE")
    if s16.get("result_states") != ["has_links", "no_links", "not_analyzed"]:
        errors.append(f"S16_RESULT_STATES_MISMATCH: {s16.get('result_states')}")
    s16_err_map = {e["code"]: e for e in s16.get("error_codes", []) if isinstance(e, dict)}
    for code, expected_status in REQUIRED_S16_ERROR_CODES.items():
        entry = s16_err_map.get(code)
        if not entry:
            errors.append(f"S16_ERROR_CODE_MISSING: {code}")
        elif entry.get("http_status") != expected_status:
            errors.append(f"S16_ERROR_STATUS_MISMATCH: {code} got={entry.get('http_status')} expected={expected_status}")

    s16_eps = s16.get("endpoints", [])
    if len(s16_eps) != 4:
        errors.append(f"S16_ENDPOINT_COUNT_MISMATCH: got {len(s16_eps)}, expected 4")
    analyze_ep = next((ep for ep in s16_eps if ep.get("path") == "/api/s16/analyze"), None)
    if not analyze_ep:
        errors.append("S16_ANALYZE_ENDPOINT_MISSING")
    else:
        fixed = analyze_ep.get("fixed_response_invariants", {})
        if fixed.get("snapshot_stored") is not False or fixed.get("events_emitted") != 0 or fixed.get("org_forecast_present") is not False:
            errors.append(f"S16_ANALYZE_FIXED_INVARIANTS_BROKEN: {fixed}")

    # Cross-check against sibling r1 TDD contracts if present in repo
    r1_s01 = root / "contracts/s01_document_registry_acceptance_v1.json"
    r1_s16 = root / "contracts/s16_process_graph_acceptance_v1.json"
    cross_checked = 0
    if r1_s01.is_file():
        r1_data = json.loads(r1_s01.read_text(encoding="utf-8"))
        for tc in r1_data.get("test_cases", []):
            for red in tc.get("red_cases", []):
                ec = red.get("expected_error_code")
                if ec and ec not in s01_err_map:
                    errors.append(f"CROSS_CHECK_S01_ERROR_MISSING: {ec}")
        cross_checked += 1
    if r1_s16.is_file():
        r1_data = json.loads(r1_s16.read_text(encoding="utf-8"))
        for tc in r1_data.get("test_cases", []):
            for red in tc.get("red_cases", []):
                ec = red.get("expected_error_code")
                if ec and ec not in s16_err_map:
                    errors.append(f"CROSS_CHECK_S16_ERROR_MISSING: {ec}")
        cross_checked += 1

    summary["api_contract"] = {
        "s01_endpoints": len(s01_eps),
        "s16_endpoints": len(s16_eps),
        "s01_error_codes": len(s01_err_map),
        "s16_error_codes": len(s16_err_map),
        "r1_cross_checked": cross_checked,
        "sha256": sha256_file(cpath)[:12],
    }


def verify_agents_md(root: Path, errors: list[str], summary: dict[str, Any]) -> None:
    apath = root / AGENTS_REL
    if not apath.is_file():
        errors.append(f"AGENTS_MD_MISSING: {AGENTS_REL}")
        return
    text = apath.read_text(encoding="utf-8")
    lines = text.splitlines()
    line_count = len(lines)

    if not (60 <= line_count <= 100):
        errors.append(f"AGENTS_MD_LINE_BUDGET: got {line_count}, required 60..100")

    if re.search(r"v66", text, re.IGNORECASE):
        errors.append("AGENTS_MD_V66_TAIL_FORBIDDEN: found v66 reference")

    # Triple backtick fence balance + closed before Section 5
    fence_lines = [i + 1 for i, ln in enumerate(lines) if ln.strip().startswith("```")]
    if len(fence_lines) == 0 or len(fence_lines) % 2 != 0:
        errors.append(f"AGENTS_MD_UNBALANCED_CODE_FENCE: fence_lines={fence_lines}")
    else:
        sec5_idx = next((i + 1 for i, ln in enumerate(lines) if ln.startswith("## 5.")), None)
        if sec5_idx is None:
            errors.append("AGENTS_MD_MISSING_SECTION_5")
        else:
            fences_before_5 = [ln for ln in fence_lines if ln < sec5_idx]
            if len(fences_before_5) % 2 != 0:
                errors.append(f"AGENTS_MD_UNCLOSED_FENCE_BEFORE_SECTION_5: fences={fences_before_5}, sec5={sec5_idx}")

    required_tokens = [
        ("mix compile --warnings-as-errors", "AGENTS_MD_MISSING_MIX_COMPILE_WAE"),
        ("node scripts/test_*.mjs", "AGENTS_MD_MISSING_NODE_TEST_MJS"),
        ("node --check priv/ui/*.js", "AGENTS_MD_MISSING_NODE_CHECK"),
        ("ADR-010", "AGENTS_MD_MISSING_ADR010"),
        ("FRONTIERDOC_HISTORICAL_1885", "AGENTS_MD_MISSING_ADR010_FLAG"),
        ("dev/v0.1.0", "AGENTS_MD_MISSING_DEV_V0_1_0"),
    ]
    for tok, err_code in required_tokens:
        if tok not in text:
            errors.append(f"{err_code}: missing '{tok}'")

    summary["agents_md"] = {
        "lines": line_count,
        "fences": len(fence_lines),
        "v66_refs": len(re.findall(r"v66", text, re.IGNORECASE)),
        "sha256": sha256_file(apath)[:12],
    }


def run_verification(root: Path, repo_mode: bool = False) -> tuple[bool, list[str], dict[str, Any]]:
    errors: list[str] = []
    summary: dict[str, Any] = {
        "target_branch": TARGET_BRANCH,
        "repo_mode": repo_mode,
    }
    verify_manifest(root, repo_mode, errors, summary)
    verify_api_contract(root, errors, summary)
    verify_agents_md(root, errors, summary)
    return (len(errors) == 0), errors, summary


def _copy_pack(src: Path, dst: Path) -> None:
    for rel in [CONTRACT_REL, AGENTS_REL, "manifest.json"]:
        sp = src / rel
        if sp.is_file():
            dp = dst / rel
            dp.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(sp, dp)


def run_self_test(root: Path, repo_mode: bool) -> tuple[bool, list[dict[str, Any]]]:
    ok_base, base_errs, _ = run_verification(root, repo_mode=repo_mode)
    if not ok_base:
        return False, [{"mutation": "BASELINE", "status": "FAIL", "errors": base_errs}]

    def mut_s01_acl_403(d: Path) -> None:
        p = d / CONTRACT_REL
        obj = json.loads(p.read_text(encoding="utf-8"))
        for e in obj["s01_document_registry"]["error_codes"]:
            if e["code"] == "DOCUMENT_NOT_FOUND":
                e["http_status"] = 403
        p.write_text(json.dumps(obj, indent=2), encoding="utf-8")

    def mut_s01_del_200(d: Path) -> None:
        p = d / CONTRACT_REL
        obj = json.loads(p.read_text(encoding="utf-8"))
        for ep in obj["s01_document_registry"]["endpoints"]:
            if ep["method"] == "DELETE":
                ep["success_status"] = 200
        p.write_text(json.dumps(obj, indent=2), encoding="utf-8")

    def mut_s16_ui_true(d: Path) -> None:
        p = d / CONTRACT_REL
        obj = json.loads(p.read_text(encoding="utf-8"))
        obj["s16_process_graph"]["ui_in_v1"] = True
        p.write_text(json.dumps(obj, indent=2), encoding="utf-8")

    def mut_s16_org_forecast_true(d: Path) -> None:
        p = d / CONTRACT_REL
        obj = json.loads(p.read_text(encoding="utf-8"))
        for ep in obj["s16_process_graph"]["endpoints"]:
            if ep["path"] == "/api/s16/analyze":
                ep["fixed_response_invariants"]["org_forecast_present"] = True
        p.write_text(json.dumps(obj, indent=2), encoding="utf-8")

    def mut_s16_drop_dlp(d: Path) -> None:
        p = d / CONTRACT_REL
        obj = json.loads(p.read_text(encoding="utf-8"))
        obj["s16_process_graph"]["error_codes"] = [
            e for e in obj["s16_process_graph"]["error_codes"] if e["code"] != "DLP_RAW_PII_REJECTED"
        ]
        p.write_text(json.dumps(obj, indent=2), encoding="utf-8")

    def mut_s01_ui_drift(d: Path) -> None:
        p = d / CONTRACT_REL
        obj = json.loads(p.read_text(encoding="utf-8"))
        obj["s01_document_registry"]["ui_card_projection"]["required_fields"].remove("branch_graph_b10")
        p.write_text(json.dumps(obj, indent=2), encoding="utf-8")

    def mut_agents_unclosed_fence(d: Path) -> None:
        p = d / AGENTS_REL
        txt = p.read_text(encoding="utf-8")
        p.write_text(txt.replace("\n```\n\n## 5.", "\n\n## 5."), encoding="utf-8")

    def mut_agents_drop_node_tests(d: Path) -> None:
        p = d / AGENTS_REL
        txt = p.read_text(encoding="utf-8")
        p.write_text(txt.replace("node scripts/test_*.mjs", "# removed"), encoding="utf-8")

    def mut_agents_drop_adr010(d: Path) -> None:
        p = d / AGENTS_REL
        txt = p.read_text(encoding="utf-8")
        p.write_text(txt.replace("ADR-010", "ADR-XXX"), encoding="utf-8")

    def mut_agents_v66_leak(d: Path) -> None:
        p = d / AGENTS_REL
        p.write_text(p.read_text(encoding="utf-8") + "\n- Legacy v66.5.1 note\n", encoding="utf-8")

    def mut_agents_too_long(d: Path) -> None:
        p = d / AGENTS_REL
        p.write_text(p.read_text(encoding="utf-8") + ("\n# pad" * 50) + "\n", encoding="utf-8")

    def mut_manifest_tamper(d: Path) -> None:
        p = d / "manifest.json"
        p.write_text(
            json.dumps(
                {
                    "target_branch": TARGET_BRANCH,
                    "zero_src_edits": True,
                    "build_apk": 0,
                    "files": {CONTRACT_REL: "0" * 64},
                }
            ),
            encoding="utf-8",
        )

    def mut_missing_manifest(d: Path) -> None:
        p = d / "manifest.json"
        if p.is_file():
            p.unlink()

    mutations: list[tuple[str, Any, bool]] = [
        ("M01_S01_ACL_403_LEAK", mut_s01_acl_403, True),
        ("M02_S01_DELETE_NOT_405", mut_s01_del_200, True),
        ("M03_S16_UI_V1_ENABLED", mut_s16_ui_true, True),
        ("M04_S16_ORG_FORECAST_TRUE", mut_s16_org_forecast_true, True),
        ("M05_S16_MISSING_DLP_422", mut_s16_drop_dlp, True),
        ("M06_S01_UI_CARD_FIELD_DRIFT", mut_s01_ui_drift, True),
        ("M07_AGENTS_UNCLOSED_FENCE", mut_agents_unclosed_fence, True),
        ("M08_AGENTS_MISSING_NODE_TESTS", mut_agents_drop_node_tests, True),
        ("M09_AGENTS_MISSING_ADR010", mut_agents_drop_adr010, True),
        ("M10_AGENTS_V66_TAIL_LEAK", mut_agents_v66_leak, True),
        ("M11_AGENTS_LINE_BUDGET_EXCEEDED", mut_agents_too_long, True),
        ("M12_MANIFEST_SHA_TAMPER", mut_manifest_tamper, False),
        ("M13_MISSING_MANIFEST_REJECTED", mut_missing_manifest, False),
    ]

    results: list[dict[str, Any]] = []
    all_caught = True
    for name, fn, use_repo_mode in mutations:
        with tempfile.TemporaryDirectory(prefix="api_agents_mut_") as td:
            td_path = Path(td)
            _copy_pack(root, td_path)
            fn(td_path)
            ok, errs, _ = run_verification(td_path, repo_mode=use_repo_mode)
            if ok:
                all_caught = False
                results.append({"mutation": name, "status": "MISSED_BUG", "errors": []})
            else:
                results.append({"mutation": name, "status": "RED_OK", "caught_by": errs[0]})
    return all_caught, results


def main() -> int:
    parser = argparse.ArgumentParser(description="Verify S-01/S-16 HTTP API Contract and finalized AGENTS.md")
    parser.add_argument("--repo-root", default=".", help="Pack or repository root directory")
    parser.add_argument("--repo-mode", action="store_true", help="Skip root manifest.json verification")
    parser.add_argument("--self-test", action="store_true", help="Run 13 RED mutations")
    parser.add_argument("--write-receipt", default="", help="Write JSON verification receipt")
    parser.add_argument("--json", action="store_true", help="Output JSON report")
    args = parser.parse_args()

    root = Path(args.repo_root).resolve()

    if args.self_test:
        ok, mut_results = run_self_test(root, repo_mode=args.repo_mode)
        caught = sum(1 for r in mut_results if r["status"] == "RED_OK")
        payload = {
            "status": "API_AGENTS_SELF_TEST_PASS" if ok else "API_AGENTS_SELF_TEST_FAIL",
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
    payload = {
        "status": "API_AGENTS_VERIFY_PASS" if ok else "API_AGENTS_VERIFY_FAIL",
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
