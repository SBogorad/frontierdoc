#!/usr/bin/env python3
"""Fail-closed RED->GREEN verifier for Wave 2.3 Live CRDT->Merkle and Log-to-Preset contracts.
Supports --require-lean for live Lean 4.9.0 compilation verification on Hermes/Zed.
"""

from __future__ import annotations

import argparse
import json
import re
import shutil
import subprocess
import sys
from pathlib import Path


def check_live_crdt_source(text: str) -> list[str]:
    errs: list[str] = []
    required_tokens = [
        "canonicalize_crdt_commit",
        "wal_entries_count: state.wal_entries_count,",
        "wal_delta: 1,",
        "pub fn apply_live_crdt_op",
        "pub fn apply_live_crdt_ops",
        "pub fn commit_live_session",
        "pub fn resolve_s16_collision",
        "human_override_preserved: True,",
        "diff_merge_available: True,",
        "NoPendingOpsToCommit",
    ]
    for tok in required_tokens:
        if tok not in text:
            errs.append(f"live_crdt_commit.gleam missing token: {tok}")
    return errs


def check_log_to_preset_source(text: str) -> list[str]:
    errs: list[str] = []
    required_tokens = [
        "pattern_hash: String",
        "frequency: Int",
        "avg_tokens: Int",
        "stability_bps: Int",
        "pii_leaks: Int",
        "trace.pii_leaks != 0",
        "PiiLeakDetected152Fz",
        "ForbiddenSignOperation63Fz",
        "ForbiddenDeleteOperation405",
        "futamura_projection: 1",
        "pub fn compile_trace_to_preset",
        "pub fn parse_preset_step_wire",
    ]
    for tok in required_tokens:
        if tok not in text:
            errs.append(f"log_to_preset.gleam missing token: {tok}")
    # Ensure sign/DELETE are never constructors of PresetStepKind
    m = re.search(r"pub type PresetStepKind\s*\{([^}]*)\}", text, re.S)
    if not m:
        errs.append("PresetStepKind ADT not found")
    else:
        adt_body = m.group(1).lower()
        if "sign" in adt_body or "delete" in adt_body:
            errs.append("PresetStepKind ADT must not contain sign or delete constructors")
    return errs


def check_contract_json(data: dict) -> list[str]:
    errs: list[str] = []
    if data.get("schema") != "frontierdoc_wave2_3_live_and_presets_contract_v1":
        errs.append("invalid contract schema")
    live = data.get("live_crdt_to_merkle", {})
    if live.get("wal_delta_on_live_edit") != 0:
        errs.append("wal_delta_on_live_edit must be 0")
    if live.get("wal_delta_on_explicit_commit") != 1:
        errs.append("wal_delta_on_explicit_commit must be 1")
    if live.get("canonicalization") != "RFC8785":
        errs.append("canonicalization must be RFC8785")
    s16 = live.get("s16_collision_policy", {})
    if s16.get("precedence") != "human_manual_override_unconditional":
        errs.append("s16 precedence must prioritize human manual override")
    if not s16.get("retain_both_states_for_diff_merge"):
        errs.append("s16 must retain both states for diff-merge")
    ltp = data.get("log_to_preset", {})
    if ltp.get("privacy_invariant_152fz", {}).get("pii_leaks_required") != 0:
        errs.append("pii_leaks_required must be 0")
    allowed = set(ltp.get("allowed_steps", []))
    forbidden = set(ltp.get("forbidden_operations", []))
    if allowed & forbidden:
        errs.append("overlap between allowed_steps and forbidden_operations")
    for op in ("sign", "delete"):
        if op not in forbidden:
            errs.append(f"forbidden_operations missing {op}")
    return errs


def check_lean_file(text: str) -> tuple[list[str], int]:
    errs: list[str] = []
    if re.search(r"\bsorry\b", text):
        errs.append("Lean file contains sorry")
    if re.search(r"\badmit\b", text):
        errs.append("Lean file contains admit")
    if re.search(r"\baxiom\b", text):
        errs.append("Lean file contains axiom")
    theorems = re.findall(r"^theorem\s+(w23_\d+_\w+)", text, re.M)
    if len(theorems) < 8:
        errs.append(f"expected >= 8 w23 theorems, found {len(theorems)}")
    return errs, len(theorems)


def run_red_green_controls(
    live_src: str, preset_src: str, contract_data: dict, lean_src: str
) -> tuple[int, int, list[str]]:
    controls = [
        (
            "RED-01: drop RFC 8785 canonicalize_crdt_commit call",
            lambda: check_live_crdt_source(
                live_src.replace("canonicalize_crdt_commit", "bypass_jcs")
            ),
        ),
        (
            "RED-02: break +0 WAL invariant on live edit",
            lambda: check_live_crdt_source(
                live_src.replace(
                    "wal_entries_count: state.wal_entries_count,",
                    "wal_entries_count: state.wal_entries_count + 1,",
                )
            ),
        ),
        (
            "RED-03: break +1 WAL delta on explicit commit",
            lambda: check_live_crdt_source(
                live_src.replace("wal_delta: 1,", "wal_delta: 2,")
            ),
        ),
        (
            "RED-04: drop S-16 human_override_preserved",
            lambda: check_live_crdt_source(
                live_src.replace(
                    "human_override_preserved: True,",
                    "human_override_preserved: False,",
                )
            ),
        ),
        (
            "RED-05: drop S-16 diff_merge_available",
            lambda: check_live_crdt_source(
                live_src.replace(
                    "diff_merge_available: True,", "diff_merge_available: False,"
                )
            ),
        ),
        (
            "RED-06: drop NoPendingOpsToCommit guard",
            lambda: check_live_crdt_source(
                live_src.replace("NoPendingOpsToCommit", "AllowEmptyCommit")
            ),
        ),
        (
            "RED-07: relax pii_leaks != 0 check",
            lambda: check_log_to_preset_source(
                preset_src.replace("trace.pii_leaks != 0", "trace.pii_leaks > 5")
            ),
        ),
        (
            "RED-08: inject sign constructor into PresetStepKind ADT",
            lambda: check_log_to_preset_source(
                preset_src.replace(
                    "RouteForHumanReview", "RouteForHumanReview\n  SignDocument"
                )
            ),
        ),
        (
            "RED-09: inject delete constructor into PresetStepKind ADT",
            lambda: check_log_to_preset_source(
                preset_src.replace(
                    "RouteForHumanReview", "RouteForHumanReview\n  DeleteDocument"
                )
            ),
        ),
        (
            "RED-10: remove ForbiddenSignOperation63Fz",
            lambda: check_log_to_preset_source(
                preset_src.replace("ForbiddenSignOperation63Fz", "AllowedSign")
            ),
        ),
        (
            "RED-11: remove ForbiddenDeleteOperation405",
            lambda: check_log_to_preset_source(
                preset_src.replace("ForbiddenDeleteOperation405", "AllowedDelete")
            ),
        ),
        (
            "RED-12: mutate contract wal_delta_on_live_edit to 1",
            lambda: check_contract_json(
                {
                    **contract_data,
                    "live_crdt_to_merkle": {
                        **contract_data["live_crdt_to_merkle"],
                        "wal_delta_on_live_edit": 1,
                    },
                }
            ),
        ),
        (
            "RED-13: mutate contract canonicalization off RFC8785",
            lambda: check_contract_json(
                {
                    **contract_data,
                    "live_crdt_to_merkle": {
                        **contract_data["live_crdt_to_merkle"],
                        "canonicalization": "raw_json",
                    },
                }
            ),
        ),
        (
            "RED-14: mutate contract pii_leaks_required to 1",
            lambda: check_contract_json(
                {
                    **contract_data,
                    "log_to_preset": {
                        **contract_data["log_to_preset"],
                        "privacy_invariant_152fz": {"pii_leaks_required": 1},
                    },
                }
            ),
        ),
        (
            "RED-15: inject sorry into Lean formal proof",
            lambda: check_lean_file(lean_src + "\n-- test\ntheorem bad : True := by sorry\n")[0],
        ),
        (
            "RED-16: inject axiom into Lean formal proof",
            lambda: check_lean_file(lean_src + "\naxiom cheat : False\n")[0],
        ),
    ]
    passed = 0
    failures: list[str] = []
    for name, fn in controls:
        res = fn()
        if res:
            passed += 1
        else:
            failures.append(f"RED control failed to catch mutation: {name}")
    return passed, len(controls), failures


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", default=".", help="Repository or staging root")
    parser.add_argument(
        "--require-lean",
        action="store_true",
        help="Fail closed if lean binary is missing or fails to compile the formal file",
    )
    args = parser.parse_args()
    root = Path(args.root).resolve()

    live_path = root / "packages/shared_contracts/src/frontierdoc_shared_contracts/live_crdt_commit.gleam"
    preset_path = root / "packages/shared_contracts/src/frontierdoc_shared_contracts/log_to_preset.gleam"
    live_test_path = root / "packages/shared_contracts/test/live_crdt_commit_test.gleam"
    preset_test_path = root / "packages/shared_contracts/test/log_to_preset_test.gleam"
    contract_path = root / "contracts/wave2_3_live_and_presets_contract_v1.json"
    lean_path = root / "formal/Wave23LiveCrdtAndPresetInvariants.lean"

    errors: list[str] = []
    for p in (live_path, preset_path, live_test_path, preset_test_path, contract_path, lean_path):
        if not p.is_file():
            errors.append(f"missing required file: {p.relative_to(root)}")
    if errors:
        for e in errors:
            print(f"ERROR: {e}", file=sys.stderr)
        return 1

    live_src = live_path.read_text(encoding="utf-8")
    preset_src = preset_path.read_text(encoding="utf-8")
    contract_data = json.loads(contract_path.read_text(encoding="utf-8"))
    lean_src = lean_path.read_text(encoding="utf-8")

    errors.extend(check_live_crdt_source(live_src))
    errors.extend(check_log_to_preset_source(preset_src))
    errors.extend(check_contract_json(contract_data))
    lean_errs, theorem_count = check_lean_file(lean_src)
    errors.extend(lean_errs)

    red_passed, red_total, red_failures = run_red_green_controls(
        live_src, preset_src, contract_data, lean_src
    )
    errors.extend(red_failures)

    lean_bin = shutil.which("lean")
    lean_status = "SKIPPED_NO_TOOL"
    if lean_bin:
        proc = subprocess.run(
            [lean_bin, str(lean_path)],
            capture_output=True,
            text=True,
            check=False,
        )
        if proc.returncode != 0:
            errors.append(f"lean compilation failed (rc={proc.returncode}): {proc.stderr.strip()}")
            lean_status = "FAILED"
        else:
            lean_status = "COMPILED"
    elif args.require_lean:
        errors.append("--require-lean specified but lean binary not found in PATH")
        lean_status = "MISSING_REQUIRED_TOOL"

    if errors:
        for e in errors:
            print(f"FAIL: {e}", file=sys.stderr)
        return 1

    print(
        f"W2_3_LIVE_CRDT_PRESETS_VERIFY_PASS "
        f"lean_theorems={theorem_count} "
        f"lean_status={lean_status} "
        f"red_controls={red_passed}/{red_total}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
