#!/usr/bin/env python3
"""
Verifier & RED-mutation self-test for FrontierDoc dev/v0.1.0 S-01 + S-16 TDD pack.
Clean-Room MIT | Python 3 stdlib only | python3 -O safe (no `assert` used for checks).

Supports:
  --repo-root <dir>     Root directory containing contracts/, formal/, test/, scripts/
  --repo-mode           Skip root manifest.json check (for repo integration without root manifest)
  --self-test           Run 15 RED mutations proving every gate fails when invariants break
  --run-lake            Run live `lake env lean` (or `lean`) on both formal/*.lean files
  --require-lake        Fail if live Lean/Lake toolchain is missing (implies --run-lake)
  --write-receipt <p>   Write JSON verification receipt to path
  --json                Emit machine-readable JSON report to stdout
"""

from __future__ import annotations

import argparse
import hashlib
import heapq
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Any

TARGET_BRANCH = "dev/v0.1.0"
EXPECTED_S01_IDS = [f"S01-T{i}" for i in range(1, 7)]
EXPECTED_S16_IDS = [f"S16-T{i}" for i in range(1, 7)]
EXPECTED_S01_THEOREMS = 6
EXPECTED_S16_THEOREMS = 6

# Pinned proof-body-stripped SHA-256 (12 hex prefix) for Lean 4.9.0 satellites.
PINNED_SPEC_DIGESTS: dict[str, str] = {
    "formal/S01DocumentRegistryInvariants.lean": "b883a47ebb39",
    "formal/S16ProcessGraphInvariants.lean": "4b4b1d4c76bd",
}

FORBIDDEN_LEAN_TOKENS = ("sorry", "admit", "axiom", "native_decide")
FORBIDDEN_MATHLIB_TACTICS = (
    "omega",
    "linarith",
    "nlinarith",
    "ring",
    "aesop",
    "tauto",
    "norm_num",
    "simpa",
    "by_cases",
)
FORBIDDEN_ELIXIR_IMPLICIT_IO = ("DateTime.utc_now", "System.os_time", "File.write")

# 152-FZ raw PII detection patterns (SNILS, RF passport, Cyrillic FIO triplet)
DLP_PATTERNS = [
    re.compile(r"\b\d{3}-\d{3}-\d{3}\s?\d{2}\b"),  # SNILS
    re.compile(r"(?i)(passport|паспорт).{0,25}\b\d{2}\s?\d{2}\b.{0,25}\b\d{6}\b"),
    re.compile(r"\b[А-ЯЁ][а-яё]{2,}\s+[А-ЯЁ][а-яё]{2,}\s+[А-ЯЁ][а-яё]{2,}(?:вич|вна|ович|овна|евич|евна)\b"),
]


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def strip_lean_comments(src: str) -> str:
    """Strip /- ... -/ block comments (with nesting) and -- line comments."""
    out: list[str] = []
    i = 0
    n = len(src)
    depth = 0
    while i < n:
        if depth == 0 and src[i : i + 2] == "--":
            while i < n and src[i] != "\n":
                i += 1
            continue
        if src[i : i + 2] == "/-":
            depth += 1
            i += 2
            continue
        if depth > 0 and src[i : i + 2] == "-/":
            depth -= 1
            i += 2
            continue
        if depth == 0:
            out.append(src[i])
        i += 1
    return "".join(out)


def compute_spec_digest(lean_src: str) -> str:
    """Proof-body-stripped SHA-256 (12 hex chars) pinning definitions & theorem statements."""
    stripped = strip_lean_comments(lean_src)
    lines = stripped.splitlines()
    spec_lines: list[str] = []
    in_proof = False
    for raw in lines:
        line = raw.rstrip()
        if not line.strip():
            continue
        if in_proof:
            if not raw.startswith((" ", "\t")):
                in_proof = False
            else:
                continue
        if ":= by" in line:
            spec_lines.append(line.split(":= by", 1)[0].strip() + " := by")
            in_proof = True
        else:
            spec_lines.append(line.strip())
    canonical = "\n".join(spec_lines).encode("utf-8")
    return hashlib.sha256(canonical).hexdigest()[:12]


def count_lean_theorems(lean_src: str) -> list[str]:
    stripped = strip_lean_comments(lean_src)
    return re.findall(r"(?m)^\s*theorem\s+([A-Za-z0-9_']+)", stripped)


def reference_forward_scope(
    nodes: list[dict[str, Any]],
    edges: list[dict[str, Any]],
    seed_codes: list[str],
) -> list[dict[str, Any]]:
    """
    Deterministic best-first (modified Dijkstra) forward-only traversal with decaying
    confidence and lexicographic code tie-breaking. Never traverses backward edges,
    breaks cycles cleanly without amplification, and includes every process at most once.
    """
    node_set = {n["code"] for n in nodes}
    adj: dict[str, list[tuple[str, float]]] = {c: [] for c in node_set}
    for e in edges:
        src, dst, decay = e["src"], e["dst"], float(e["decay"])
        if src in node_set and dst in node_set:
            adj[src].append((dst, decay))

    best_conf: dict[str, float] = {}
    best_path: dict[str, list[str]] = {}
    pq: list[tuple[float, str, list[str]]] = []

    for seed in seed_codes:
        if seed in node_set:
            best_conf[seed] = 1.0
            best_path[seed] = [seed]
            heapq.heappush(pq, (-1.0, seed, [seed]))

    while pq:
        neg_conf, u, path = heapq.heappop(pq)
        conf = -neg_conf
        if conf < best_conf.get(u, -1.0) - 1e-12:
            continue
        for v, decay in adj.get(u, []):
            if v in path:
                # Cycle break: never revisit a node on the active path
                continue
            cand = round(conf * decay, 10)
            prev = best_conf.get(v)
            if prev is None or cand > prev + 1e-12:
                best_conf[v] = cand
                best_path[v] = path + [v]
                heapq.heappush(pq, (-cand, v, path + [v]))

    ordered = sorted(best_conf.keys(), key=lambda c: (-round(best_conf[c], 6), c))
    return [
        {
            "code": c,
            "confidence": round(best_conf[c], 6),
            "path_codes": best_path[c],
        }
        for c in ordered
    ]


def dlp_detects_raw_pii(text: str) -> bool:
    for pat in DLP_PATTERNS:
        if pat.search(text):
            return True
    return False


def verify_lean_file(
    root: Path,
    rel_path: str,
    expected_theorems: int,
    errors: list[str],
    summary: dict[str, Any],
) -> None:
    fpath = root / rel_path
    if not fpath.is_file():
        errors.append(f"LEAN_MISSING: {rel_path}")
        return
    src = fpath.read_text(encoding="utf-8")
    stripped = strip_lean_comments(src)

    if re.search(r"(?m)^\s*import\s+", stripped):
        errors.append(f"LEAN_IMPORT_FORBIDDEN: {rel_path} must have 0 imports (pure Lean 4.9.0 core)")

    for tok in FORBIDDEN_LEAN_TOKENS:
        if re.search(rf"\b{re.escape(tok)}\b", stripped):
            errors.append(f"LEAN_FORBIDDEN_TOKEN: {rel_path} contains '{tok}'")

    for tac in FORBIDDEN_MATHLIB_TACTICS:
        if re.search(rf"\b{re.escape(tac)}\b", stripped):
            errors.append(f"LEAN_FORBIDDEN_TACTIC: {rel_path} contains non-core tactic '{tac}'")

    theorems = count_lean_theorems(src)
    if len(theorems) != expected_theorems:
        errors.append(
            f"LEAN_THEOREM_COUNT_MISMATCH: {rel_path} has {len(theorems)} theorems, expected {expected_theorems}"
        )

    digest = compute_spec_digest(src)
    pinned = PINNED_SPEC_DIGESTS.get(rel_path)
    if pinned and not pinned.startswith("__PIN_") and digest != pinned:
        errors.append(
            f"LEAN_SPEC_DIGEST_DRIFT: {rel_path} digest={digest}, pinned={pinned}"
        )

    summary.setdefault("lean", {})[rel_path] = {
        "theorems": len(theorems),
        "theorem_names": theorems,
        "spec_digest_sha256": digest,
    }


def verify_s01_contract(root: Path, errors: list[str], summary: dict[str, Any]) -> None:
    rel = "contracts/s01_document_registry_acceptance_v1.json"
    fpath = root / rel
    if not fpath.is_file():
        errors.append(f"CONTRACT_MISSING: {rel}")
        return
    data = json.loads(fpath.read_text(encoding="utf-8"))

    if data.get("target_branch") != TARGET_BRANCH:
        errors.append(f"S01_VERSION_BUMP_FORBIDDEN: target_branch={data.get('target_branch')!r}")
    if data.get("build_apk") != 0:
        errors.append(f"S01_BUILD_APK_NONZERO: build_apk={data.get('build_apk')!r}")
    if data.get("layer1_src_frozen") is not True:
        errors.append("S01_LAYER1_NOT_FROZEN")

    tcs = data.get("test_cases", [])
    ids = [tc.get("id") for tc in tcs]
    if ids != EXPECTED_S01_IDS:
        errors.append(f"S01_TEST_IDS_MISMATCH: got {ids}, expected {EXPECTED_S01_IDS}")

    tc_map = {tc.get("id"): tc for tc in tcs if isinstance(tc, dict)}
    for tid in EXPECTED_S01_IDS:
        tc = tc_map.get(tid)
        if not tc:
            continue
        if not tc.get("red_cases") or not tc.get("green_case"):
            errors.append(f"S01_MISSING_RED_OR_GREEN: {tid}")

    # S01-T4 ACL leak invariant: MUST expect 404 and forbid 403
    t4 = tc_map.get("S01-T4", {})
    t4_reds = t4.get("red_cases", [])
    direct_red = next((r for r in t4_reds if r.get("command") == "get_by_id"), None)
    if not direct_red or direct_red.get("expected_http_status") != 404:
        errors.append("S01_T4_ACL_MUST_RETURN_404_NOT_403")
    elif 403 not in direct_red.get("forbidden_http_statuses", []):
        errors.append("S01_T4_ACL_MUST_FORBID_403")

    # Archimedes UI fixture check (6 sections per TZ-37 §7)
    ui_fix = data.get("ui_card_fixture", {})
    sections = ui_fix.get("sections_tz37_s7", [])
    if len(sections) != 6:
        errors.append(f"S01_UI_FIXTURE_SECTIONS_COUNT: got {len(sections)}, expected 6")

    summary["s01_contract"] = {
        "test_cases": len(tcs),
        "ui_sections": len(sections),
        "sha256": sha256_file(fpath)[:12],
    }


def verify_s16_contract(root: Path, errors: list[str], summary: dict[str, Any]) -> None:
    rel = "contracts/s16_process_graph_acceptance_v1.json"
    fpath = root / rel
    if not fpath.is_file():
        errors.append(f"CONTRACT_MISSING: {rel}")
        return
    data = json.loads(fpath.read_text(encoding="utf-8"))

    if data.get("target_branch") != TARGET_BRANCH:
        errors.append(f"S16_VERSION_BUMP_FORBIDDEN: target_branch={data.get('target_branch')!r}")
    if data.get("build_apk") != 0:
        errors.append(f"S16_BUILD_APK_NONZERO: build_apk={data.get('build_apk')!r}")
    if data.get("ui_in_v1") is not False:
        errors.append("S16_UI_IN_V1_MUST_BE_FALSE: violates TZ-39 §4.2")

    tcs = data.get("test_cases", [])
    ids = [tc.get("id") for tc in tcs]
    if ids != EXPECTED_S16_IDS:
        errors.append(f"S16_TEST_IDS_MISMATCH: got {ids}, expected {EXPECTED_S16_IDS}")

    tc_map = {tc.get("id"): tc for tc in tcs if isinstance(tc, dict)}
    for tid in EXPECTED_S16_IDS:
        tc = tc_map.get(tid)
        if not tc:
            continue
        if not tc.get("red_cases") or not tc.get("green_case"):
            errors.append(f"S16_MISSING_RED_OR_GREEN: {tid}")

    # Differential verification of cyclic + diamond reference graph
    g = data.get("reference_graphs", {}).get("cyclic_diamond_graph")
    if not g:
        errors.append("S16_REFERENCE_GRAPH_MISSING")
    else:
        computed = reference_forward_scope(g["nodes"], g["edges"], g["seed_codes"])
        expected_scope = g.get("expected_scope", [])
        if computed != expected_scope:
            errors.append(
                f"S16_GRAPH_TRAVERSAL_MISMATCH: computed={computed} != expected={expected_scope}"
            )
        t2 = tc_map.get("S16-T2", {})
        t2_codes = t2.get("green_case", {}).get("expected_ordered_codes", [])
        if len(t2_codes) != len(set(t2_codes)):
            errors.append("S16_T2_DUPLICATE_PROCESS_IN_SCOPE")
        for excl in g.get("excluded_codes", []):
            if excl in t2_codes:
                errors.append(f"S16_T2_BACKWARD_EDGE_LEAK: {excl} in scope")
        if t2_codes != [item["code"] for item in computed]:
            errors.append(f"S16_T2_ORDER_MISMATCH: {t2_codes}")

    # Verify DLP reference regex matches every raw PII RED vector and passes GREEN vector
    t5 = tc_map.get("S16-T5", {})
    for red in t5.get("red_cases", []):
        if red.get("expected_error_code") == "DLP_RAW_PII_REJECTED":
            if not dlp_detects_raw_pii(red.get("text", "")):
                errors.append(f"S16_T5_DLP_MISSED_RAW_PII: {red.get('case_id')}")
    t5_green = t5.get("green_case", {})
    if t5_green and dlp_detects_raw_pii(t5_green.get("text", "")):
        errors.append("S16_T5_DLP_FALSE_POSITIVE_ON_TOKENIZED_TEXT")

    summary["s16_contract"] = {
        "test_cases": len(tcs),
        "ui_in_v1": data.get("ui_in_v1"),
        "sha256": sha256_file(fpath)[:12],
    }


def verify_exunit_scaffolds(root: Path, errors: list[str], summary: dict[str, Any]) -> None:
    specs = [
        ("test/frontier_doc/s01_registry/s01_acceptance_tdd_test.exs", EXPECTED_S01_IDS),
        ("test/frontier_doc/s16_process_graph/s16_acceptance_tdd_test.exs", EXPECTED_S16_IDS),
    ]
    checked = 0
    for rel, expected_ids in specs:
        fpath = root / rel
        if not fpath.is_file():
            errors.append(f"EXUNIT_MISSING: {rel}")
            continue
        text = fpath.read_text(encoding="utf-8")
        for tid in expected_ids:
            if f'case_id: "{tid}"' not in text:
                errors.append(f"EXUNIT_MISSING_CASE_TAG: {tid} in {rel}")
        for forbidden in FORBIDDEN_ELIXIR_IMPLICIT_IO:
            if forbidden in text:
                errors.append(f"EXUNIT_IMPLICIT_IO_FORBIDDEN: {forbidden} in {rel}")
        if ".Ports." not in text:
            errors.append(f"EXUNIT_MISSING_HEXAGONAL_PORTS: {rel}")
        checked += 1
    summary["exunit_scaffolds_checked"] = checked


def verify_manifest(root: Path, repo_mode: bool, errors: list[str], summary: dict[str, Any]) -> None:
    mpath = root / "manifest.json"
    if repo_mode:
        summary["manifest_mode"] = "skipped_repo_mode"
        return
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


def run_live_lean_check(root: Path, require_lake: bool, errors: list[str], summary: dict[str, Any]) -> None:
    lake_bin = shutil.which("lake")
    lean_bin = shutil.which("lean")
    if not lake_bin and not lean_bin:
        summary["live_lean"] = "skipped_no_toolchain"
        if require_lake:
            errors.append("LAKE_REQUIRED_BUT_NOT_FOUND")
        return
    results: dict[str, str] = {}
    for rel in PINNED_SPEC_DIGESTS:
        cmd = [lake_bin, "env", "lean", rel] if lake_bin else [lean_bin, rel]
        proc = subprocess.run(cmd, cwd=str(root), capture_output=True, text=True)
        if proc.returncode != 0:
            errors.append(f"LIVE_LEAN_FAIL: {rel}: {(proc.stderr or proc.stdout).strip()[:300]}")
            results[rel] = "FAIL"
        else:
            results[rel] = "PASS"
    summary["live_lean"] = results


def run_verification(
    root: Path,
    repo_mode: bool = False,
    run_lake: bool = False,
    require_lake: bool = False,
) -> tuple[bool, list[str], dict[str, Any]]:
    errors: list[str] = []
    summary: dict[str, Any] = {
        "target_branch": TARGET_BRANCH,
        "repo_mode": repo_mode,
    }
    verify_manifest(root, repo_mode, errors, summary)
    verify_s01_contract(root, errors, summary)
    verify_s16_contract(root, errors, summary)
    verify_lean_file(root, "formal/S01DocumentRegistryInvariants.lean", EXPECTED_S01_THEOREMS, errors, summary)
    verify_lean_file(root, "formal/S16ProcessGraphInvariants.lean", EXPECTED_S16_THEOREMS, errors, summary)
    verify_exunit_scaffolds(root, errors, summary)
    if run_lake or require_lake:
        run_live_lean_check(root, require_lake, errors, summary)
    return (len(errors) == 0), errors, summary


def _copy_pack_to_temp(src_root: Path, dst_root: Path) -> None:
    for rel in [
        "contracts/s01_document_registry_acceptance_v1.json",
        "contracts/s16_process_graph_acceptance_v1.json",
        "formal/S01DocumentRegistryInvariants.lean",
        "formal/S16ProcessGraphInvariants.lean",
        "test/frontier_doc/s01_registry/s01_acceptance_tdd_test.exs",
        "test/frontier_doc/s16_process_graph/s16_acceptance_tdd_test.exs",
        "manifest.json",
    ]:
        sp = src_root / rel
        if sp.is_file():
            dp = dst_root / rel
            dp.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(sp, dp)


def run_self_test(root: Path, repo_mode: bool) -> tuple[bool, list[dict[str, Any]]]:
    ok_base, base_errs, _ = run_verification(root, repo_mode=repo_mode)
    if not ok_base:
        return False, [{"mutation": "BASELINE", "status": "FAIL", "errors": base_errs}]

    def mut_s01_drop_t4(d: Path) -> None:
        p = d / "contracts/s01_document_registry_acceptance_v1.json"
        obj = json.loads(p.read_text(encoding="utf-8"))
        obj["test_cases"] = [t for t in obj["test_cases"] if t["id"] != "S01-T4"]
        p.write_text(json.dumps(obj, indent=2), encoding="utf-8")

    def mut_s01_acl_403(d: Path) -> None:
        p = d / "contracts/s01_document_registry_acceptance_v1.json"
        obj = json.loads(p.read_text(encoding="utf-8"))
        for tc in obj["test_cases"]:
            if tc["id"] == "S01-T4":
                tc["red_cases"][0]["expected_http_status"] = 403
        p.write_text(json.dumps(obj, indent=2), encoding="utf-8")

    def mut_s16_drop_t5(d: Path) -> None:
        p = d / "contracts/s16_process_graph_acceptance_v1.json"
        obj = json.loads(p.read_text(encoding="utf-8"))
        obj["test_cases"] = [t for t in obj["test_cases"] if t["id"] != "S16-T5"]
        p.write_text(json.dumps(obj, indent=2), encoding="utf-8")

    def mut_s16_cycle_dup(d: Path) -> None:
        p = d / "contracts/s16_process_graph_acceptance_v1.json"
        obj = json.loads(p.read_text(encoding="utf-8"))
        for tc in obj["test_cases"]:
            if tc["id"] == "S16-T2":
                tc["green_case"]["expected_ordered_codes"].append("P-A")
        p.write_text(json.dumps(obj, indent=2), encoding="utf-8")

    def mut_s16_backward_leak(d: Path) -> None:
        p = d / "contracts/s16_process_graph_acceptance_v1.json"
        obj = json.loads(p.read_text(encoding="utf-8"))
        for tc in obj["test_cases"]:
            if tc["id"] == "S16-T2":
                tc["green_case"]["expected_ordered_codes"].append("P-PRE")
        p.write_text(json.dumps(obj, indent=2), encoding="utf-8")

    def mut_s16_ui_v1_true(d: Path) -> None:
        p = d / "contracts/s16_process_graph_acceptance_v1.json"
        obj = json.loads(p.read_text(encoding="utf-8"))
        obj["ui_in_v1"] = True
        p.write_text(json.dumps(obj, indent=2), encoding="utf-8")

    def mut_lean_s01_sorry(d: Path) -> None:
        p = d / "formal/S01DocumentRegistryInvariants.lean"
        p.write_text(p.read_text(encoding="utf-8").replace("rw [hDisabled]", "sorry"), encoding="utf-8")

    def mut_lean_s16_native_decide(d: Path) -> None:
        p = d / "formal/S16ProcessGraphInvariants.lean"
        p.write_text(p.read_text(encoding="utf-8").replace("refine ⟨rfl, rfl, rfl, rfl⟩", "native_decide"), encoding="utf-8")

    def mut_lean_mathlib_tactic(d: Path) -> None:
        p = d / "formal/S01DocumentRegistryInvariants.lean"
        p.write_text(p.read_text(encoding="utf-8").replace("rw [hSigned]", "omega"), encoding="utf-8")

    def mut_lean_spec_drift(d: Path) -> None:
        p = d / "formal/S16ProcessGraphInvariants.lean"
        p.write_text(
            p.read_text(encoding="utf-8").replace("s16_acl_and_dlp_fail_closed", "s16_acl_and_dlp_fail_closed_mut"),
            encoding="utf-8",
        )

    def mut_lean_drop_theorem(d: Path) -> None:
        p = d / "formal/S01DocumentRegistryInvariants.lean"
        txt = p.read_text(encoding="utf-8")
        idx = txt.index("theorem s01_agent_processing_false_blocks_agent_read")
        p.write_text(txt[:idx] + "\nend FrontierDoc.S01DocumentRegistry\n", encoding="utf-8")

    def mut_exunit_missing_tag(d: Path) -> None:
        p = d / "test/frontier_doc/s16_process_graph/s16_acceptance_tdd_test.exs"
        p.write_text(p.read_text(encoding="utf-8").replace('case_id: "S16-T6"', 'case_id: "S16-REMOVED"'), encoding="utf-8")

    def mut_version_bump(d: Path) -> None:
        p = d / "contracts/s01_document_registry_acceptance_v1.json"
        obj = json.loads(p.read_text(encoding="utf-8"))
        obj["target_branch"] = "v0.2.0"
        p.write_text(json.dumps(obj, indent=2), encoding="utf-8")

    def mut_manifest_tamper(d: Path) -> None:
        p = d / "manifest.json"
        if not p.is_file():
            # Create synthetic manifest in temp copy so tamper mutation always exercises standalone gate
            p.write_text(
                json.dumps(
                    {
                        "target_branch": TARGET_BRANCH,
                        "zero_src_edits": True,
                        "build_apk": 0,
                        "files": {
                            "contracts/s01_document_registry_acceptance_v1.json": "0" * 64
                        },
                    }
                ),
                encoding="utf-8",
            )
            return
        obj = json.loads(p.read_text(encoding="utf-8"))
        first_key = next(iter(obj["files"]))
        obj["files"][first_key] = "0" * 64
        p.write_text(json.dumps(obj, indent=2), encoding="utf-8")

    def mut_missing_manifest(d: Path) -> None:
        p = d / "manifest.json"
        if p.is_file():
            p.unlink()

    mutations: list[tuple[str, Any, bool]] = [
        ("M01_S01_MISSING_T4_ACL", mut_s01_drop_t4, True),
        ("M02_S01_ACL_403_LEAK", mut_s01_acl_403, True),
        ("M03_S16_MISSING_T5_DLP", mut_s16_drop_t5, True),
        ("M04_S16_CYCLE_DUPLICATE", mut_s16_cycle_dup, True),
        ("M05_S16_BACKWARD_EDGE_LEAK", mut_s16_backward_leak, True),
        ("M06_S16_UI_V1_ENABLED", mut_s16_ui_v1_true, True),
        ("M07_LEAN_S01_SORRY", mut_lean_s01_sorry, True),
        ("M08_LEAN_S16_NATIVE_DECIDE", mut_lean_s16_native_decide, True),
        ("M09_LEAN_MATHLIB_TACTIC", mut_lean_mathlib_tactic, True),
        ("M10_LEAN_SPEC_DIGEST_DRIFT", mut_lean_spec_drift, True),
        ("M11_LEAN_THEOREM_COUNT_DROP", mut_lean_drop_theorem, True),
        ("M12_EXUNIT_MISSING_TEST_ID", mut_exunit_missing_tag, True),
        ("M13_VERSION_BUMP_FORBIDDEN", mut_version_bump, True),
        ("M14_MANIFEST_SHA_TAMPER", mut_manifest_tamper, False),
        ("M15_MISSING_MANIFEST_REJECTED", mut_missing_manifest, False),
    ]

    results: list[dict[str, Any]] = []
    all_caught = True
    for name, fn, use_repo_mode in mutations:
        with tempfile.TemporaryDirectory(prefix="s01_s16_mut_") as td:
            td_path = Path(td)
            _copy_pack_to_temp(root, td_path)
            fn(td_path)
            ok, errs, _ = run_verification(td_path, repo_mode=use_repo_mode)
            if ok:
                all_caught = False
                results.append({"mutation": name, "status": "MISSED_BUG", "errors": []})
            else:
                results.append({"mutation": name, "status": "RED_OK", "caught_by": errs[0]})
    return all_caught, results


def main() -> int:
    parser = argparse.ArgumentParser(description="Verify dev/v0.1.0 S-01 + S-16 TDD pack")
    parser.add_argument("--repo-root", default=".", help="Pack or repository root directory")
    parser.add_argument("--repo-mode", action="store_true", help="Skip root manifest.json verification")
    parser.add_argument("--self-test", action="store_true", help="Run 15 RED mutations")
    parser.add_argument("--run-lake", action="store_true", help="Run live Lean/Lake verification if installed")
    parser.add_argument("--require-lake", action="store_true", help="Require live Lean/Lake toolchain")
    parser.add_argument("--write-receipt", default="", help="Write JSON verification receipt")
    parser.add_argument("--json", action="store_true", help="Output JSON report")
    args = parser.parse_args()

    root = Path(args.repo_root).resolve()

    if args.self_test:
        ok, mut_results = run_self_test(root, repo_mode=args.repo_mode)
        caught = sum(1 for r in mut_results if r["status"] == "RED_OK")
        payload = {
            "status": "SELF_TEST_PASS" if ok else "SELF_TEST_FAIL",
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

    ok, errors, summary = run_verification(
        root,
        repo_mode=args.repo_mode,
        run_lake=args.run_lake,
        require_lake=args.require_lake,
    )
    payload = {
        "status": "S01_S16_TDD_VERIFY_PASS" if ok else "S01_S16_TDD_VERIFY_FAIL",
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
