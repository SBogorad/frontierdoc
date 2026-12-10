#!/usr/bin/env python3
"""
FrontierDoc v0.2.0 Wave 1 (v1.5 final) — Verifier for Imperial Year 1885 Lean 4 module,
authentic 241-act 1885 scenario JSON (PSZRI-III Vol. 5 №2643..№3435, 0% synthetic),
35-BPMN catalog links, verbatim SHA-256 integrity, manifest integrity,
and Lean 4 proof receipt (`contracts/lean4_year1885_proof_receipt_v1.json`).

Zero external dependencies (Python 3 stdlib only). Clean-Room MIT.
"""

from __future__ import annotations

import argparse
import copy
import hashlib
import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path

REQUIRED_THEOREMS = [
    "class_hierarchy_enforced",
    "no_self_approval",
    "year_schedule_acyclic",
    "propp_formula_completeness",
    "negative_cases_blocked_fail_closed",
    "merkle_year_chain_continuity",
    "desk_routing_invariant_1811",
    "strict_year1885_pszri_bounds",
]

FORBIDDEN_LEAN_TOKENS = [
    "sorry", "admit", "axiom", "native_decide", "unsafe",
    "opaque", "partial", "implemented_by", "extern",
]

FORBIDDEN_MATHLIB_TACTICS = [
    "rcases", "obtain", "rintro", "linarith", "nlinarith", "ring",
    "aesop", "tauto", "norm_num", "field_simp", "push_neg", "by_cases",
    "use", "positivity", "rename_i", "simp_all?",
]

CANONICAL_28_PSZRI = {
    259, 779, 1007, 1218, 1530, 1744, 1904, 2090, 2605, 2830, 3055, 3056,
    4007, 4058, 4223, 4616, 5309, 6076, 8040, 8796, 9100, 14150, 14193,
    25659, 26050, 26051, 37636, 49816,
}

CANONICAL_7_PROFILES = {
    "charter",
    "epoch_1881_1901",
    "epoch_1902_1913",
    "land_expropriation",
    "mps_overall",
    "staffing",
    "tariffs",
}

CANONICAL_35_BPMN = (
    {f"priv/historical_1885/bpmn/pszri_{n}.bpmn" for n in CANONICAL_28_PSZRI}
    | {f"priv/historical_1885/bpmn/profile_{p}.bpmn" for p in CANONICAL_7_PROFILES}
)

AUTHENTIC_PROVENANCE = "[Подлинный исторический фрагмент]"
ALLOWED_PROVENANCE = {
    AUTHENTIC_PROVENANCE,
    "[Модельная реконструкция переписки 1885 г.]",
}

OCR_NOISE_PATTERNS = [
    re.compile(r"мнфнте|мнън|высочаай|утвержаен|сенатскти|положене\b|устлвъ|дъламъ|перваго", re.IGNORECASE),
    re.compile(r"[А-Яа-яЁё]\s*\|\s*[А-Яа-яЁё]"),
    re.compile(r"  +"),
    re.compile(r"\b\d+\.—|\b\d+\. —"),
]

FLAG_TO_LINK = {
    "has_premise": "P1_PREMISE",
    "has_norm": "P2_NORM",
    "has_mandate": "P3_MANDATE",
    "has_control": "P4_CONTROL",
    "has_report": "P5_SANCTION_OR_REPORT",
}


def strip_lean_comments(text: str) -> str:
    no_block = re.sub(r"(?s)/-.*?-/", "", text)
    return re.sub(r"--[^\n]*", "", no_block)


def compute_spec_digest(lean_text: str) -> str:
    """Compute SHA-256 over proof-body-stripped Lean declarations (definitions + theorem signatures)."""
    cleaned = strip_lean_comments(lean_text)
    sig_lines = []
    in_proof = False
    for raw in cleaned.splitlines():
        stripped = raw.strip()
        if not stripped:
            continue
        if stripped.startswith(("inductive ", "structure ", "def ", "theorem ", "namespace ", "end ")):
            in_proof = False
        if in_proof:
            continue
        if stripped == "by" or stripped.endswith(" by"):
            sig_lines.append(stripped.split(":=")[0].strip())
            in_proof = True
            continue
        sig_lines.append(stripped)
    return hashlib.sha256("\n".join(sig_lines).encode("utf-8")).hexdigest()


def verify_lean_module(lean_path: Path) -> tuple[list[str], dict]:
    errors: list[str] = []
    if not lean_path.exists():
        return [f"LEAN_MODULE_MISSING:{lean_path}"], {}
    raw = lean_path.read_text(encoding="utf-8")
    stripped = strip_lean_comments(raw)

    for tok in FORBIDDEN_LEAN_TOKENS:
        if re.search(rf"\b{re.escape(tok)}\b", stripped):
            errors.append(f"LEAN_FORBIDDEN_TOKEN:{tok}")

    if re.search(r"(?m)^\s*import\s+", stripped):
        errors.append("LEAN_NONZERO_IMPORTS")

    for tac in FORBIDDEN_MATHLIB_TACTICS:
        if re.search(rf"\b{re.escape(tac)}\b", stripped):
            errors.append(f"LEAN_MATHLIB_TACTIC_FORBIDDEN_IN_CORE:{tac}")

    found_theorems = re.findall(r"(?m)^\s*theorem\s+([A-Za-z0-9_]+)\b", stripped)
    for th in REQUIRED_THEOREMS:
        if th not in found_theorems:
            errors.append(f"LEAN_THEOREM_MISSING:{th}")

    meta = {
        "lean_module_sha256": hashlib.sha256(raw.encode("utf-8")).hexdigest(),
        "spec_digest_sha256": compute_spec_digest(raw),
        "theorem_count": len(found_theorems),
        "required_theorems_found": sum(1 for th in REQUIRED_THEOREMS if th in found_theorems),
        "sorry_count": len(re.findall(r"\bsorry\b", stripped)),
    }
    return errors, meta


def desk_routing_admitted(urgency: str, is_for_info_only: bool, passed_desk: bool) -> bool:
    if urgency == "секретное":
        return True
    return bool(is_for_info_only or passed_desk)


def evaluate_event_policy(ev: dict, role_class_map: dict[str, int]) -> tuple[str, str | None]:
    sender = ev.get("sender_role")
    approver = ev.get("approver_role")
    if sender == approver:
        return "blocked", "SELF_APPROVAL_FORBIDDEN"
    if role_class_map.get(approver, 99) > int(ev.get("required_min_class", 0)):
        return "blocked", "INSUFFICIENT_RANK_CLASS"
    pf = ev.get("propp_formula") or {}
    complete = all(bool(pf.get(k)) for k in FLAG_TO_LINK)
    if not complete:
        return "blocked", "INCOMPLETE_PROPP_STRUCTURE"
    urg = str(ev.get("urgency") or "текущее").lower()
    is_info = bool(ev.get("is_for_info_only", False))
    passed_desk = bool(ev.get("passed_desk", True))
    if not desk_routing_admitted(urg, is_info, passed_desk):
        return "blocked", "DESK_BYPASS_FORBIDDEN"
    return "delivered", None


def verify_scenario(
    scenario: dict,
    repo_root: Path | None = None,
    require_bpmn: bool = False,
    dynamic_n: bool = True,
    strict_1885_pszri: bool = True,
) -> tuple[list[str], dict]:
    errors: list[str] = []
    if scenario.get("schema_version") != "imperial_year_1885_scenario_v1":
        errors.append(f"BAD_SCHEMA_VERSION:{scenario.get('schema_version')}")

    roles = scenario.get("roles") or []
    role_class_map: dict[str, int] = {}
    for r in roles:
        role_class_map[r["role_id"]] = int(r["rank_class"])
    expected_roles = {"senate": 1, "minister_mps": 2, "governor": 4, "railway_chief": 5, "inspector": 8}
    if role_class_map != expected_roles:
        errors.append(f"ROLES_MISMATCH:actual={role_class_map}")

    events = scenario.get("events") or []
    if not dynamic_n and len(events) != 24:
        errors.append(f"EVENT_COUNT_MISMATCH:expected=24:actual={len(events)}")
    if dynamic_n and len(events) == 0:
        errors.append("EVENT_COUNT_EMPTY")

    bpmn_dir_present = bool(repo_root is not None and (repo_root / "priv" / "historical_1885" / "bpmn").is_dir())
    if require_bpmn and not bpmn_dir_present:
        errors.append("BPMN_DIR_MISSING_ON_DISK:priv/historical_1885/bpmn")

    months_seen = set()
    prev_seq = 0
    prev_month = 1
    delivered_count = 0
    blocked_count = 0
    bpmn_catalog_ok = 0
    bpmn_checked_disk = 0
    verbatim_sha_verified = 0

    for ev in events:
        seq = int(ev.get("seq", -1))
        month = int(ev.get("month", -1))
        dep = int(ev.get("depends_on_seq", -1))
        if seq != prev_seq + 1:
            errors.append(f"SEQ_NOT_CONTIGUOUS:seq={seq}:prev={prev_seq}")
        if not (1 <= month <= 12) or month < prev_month:
            errors.append(f"MONTH_NOT_MONOTONE:seq={seq}:month={month}:prev={prev_month}")
        if dep < 0 or dep >= seq:
            errors.append(f"SCHEDULE_CYCLE_OR_BAD_DEP:seq={seq}:dep={dep}")
        prev_seq = seq
        prev_month = month
        months_seen.add(month)

        if ev.get("sender_role") not in role_class_map or ev.get("approver_role") not in role_class_map:
            errors.append(f"UNKNOWN_ROLE:seq={seq}")

        # Propp flags <-> links strict parity (so Lean flag model == JSON data)
        pf = ev.get("propp_formula") or {}
        links = set(pf.get("links") or [])
        implied = {v for k, v in FLAG_TO_LINK.items() if pf.get(k)}
        if links != implied:
            errors.append(f"PROPP_LINKS_FLAGS_DIVERGENCE:seq={seq}")

        calc_verdict, calc_reason = evaluate_event_policy(ev, role_class_map)
        if ev.get("expected_verdict") != calc_verdict or ev.get("expected_block_reason") != calc_reason:
            errors.append(
                f"POLICY_VERDICT_MISMATCH:seq={seq}:expected={ev.get('expected_verdict')}/{ev.get('expected_block_reason')}"
                f":computed={calc_verdict}/{calc_reason}"
            )
        if calc_verdict == "delivered":
            delivered_count += 1
        else:
            blocked_count += 1

        prov = ev.get("provenance_marker")
        if prov not in ALLOWED_PROVENANCE:
            errors.append(f"BAD_PROVENANCE_MARKER:seq={seq}")
        elif strict_1885_pszri and prov != AUTHENTIC_PROVENANCE:
            errors.append(f"SYNTHETIC_PROVENANCE_FORBIDDEN_IN_STRICT_1885:seq={seq}")

        title_txt = str(ev.get("title") or "")
        body_txt = str(ev.get("body") or "")
        if len(title_txt.strip()) < 15:
            errors.append(f"TEXT_TOO_SHORT:seq={seq}:title")
        if len(body_txt.strip()) < 15:
            errors.append(f"TEXT_TOO_SHORT:seq={seq}:body")

        expected_sha = ev.get("text_sha256")
        if expected_sha is not None:
            actual_sha = hashlib.sha256(body_txt.encode("utf-8")).hexdigest()
            if actual_sha != expected_sha:
                errors.append(f"VERBATIM_TEXT_SHA256_MISMATCH:seq={seq}")
            else:
                verbatim_sha_verified += 1
        else:
            for field, txt in (("title", title_txt), ("body", body_txt)):
                for pat in OCR_NOISE_PATTERNS:
                    if pat.search(txt):
                        errors.append(f"OCR_NOISE_DETECTED:seq={seq}:{field}")
                        break

        bpath = str(ev.get("bpmn_path") or "")
        if bpath not in CANONICAL_35_BPMN:
            errors.append(f"BPMN_PATH_NOT_IN_35_CATALOG:seq={seq}:{bpath}")
        else:
            bpmn_catalog_ok += 1
            if bpmn_dir_present and repo_root is not None:
                if not (repo_root / bpath).exists():
                    errors.append(f"BPMN_FILE_MISSING_ON_DISK:seq={seq}:{bpath}")
                else:
                    bpmn_checked_disk += 1

        tids = ev.get("lean_theorem_ids") or []
        if not tids or any(t not in REQUIRED_THEOREMS for t in tids):
            errors.append(f"INVALID_LEAN_THEOREM_REF:seq={seq}:{tids}")

        if strict_1885_pszri:
            pnum = ev.get("pszri_number")
            if pnum is None or not (2643 <= int(pnum) <= 3435):
                errors.append(f"PSZRI_OUT_OF_1885_RANGE:seq={seq}:pszri={pnum}")
            urg = str(ev.get("urgency") or "текущее").lower()
            is_info = bool(ev.get("is_for_info_only", False))
            passed_desk = bool(ev.get("passed_desk", True))
            if not desk_routing_admitted(urg, is_info, passed_desk):
                errors.append(f"DESK_BYPASS_FORBIDDEN:seq={seq}:urgency={urg}")

    if not dynamic_n:
        if months_seen != set(range(1, 13)):
            errors.append(f"MONTHS_INCOMPLETE:{sorted(months_seen)}")
        if delivered_count != 22 or blocked_count != 2:
            errors.append(f"VERDICT_DISTRIBUTION_MISMATCH:delivered={delivered_count}:blocked={blocked_count}")

    return errors, {
        "events_checked": len(events),
        "delivered": delivered_count,
        "blocked": blocked_count,
        "months_covered": len(months_seen),
        "bpmn_catalog_ok": bpmn_catalog_ok,
        "bpmn_checked_disk": bpmn_checked_disk,
        "verbatim_sha_verified": verbatim_sha_verified,
    }


def verify_manifest(root: Path, allow_missing: bool = False) -> list[str]:
    mpath = root / "manifest.json"
    if not mpath.exists():
        return [] if allow_missing else ["MANIFEST_MISSING:manifest.json"]
    errors: list[str] = []
    try:
        m = json.loads(mpath.read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        return [f"MANIFEST_INVALID_JSON:{exc}"]
    for k in ("schema_version", "package_id", "version", "owner_agent", "target_layer", "verify_cmd", "supersedes", "files"):
        if k not in m:
            errors.append(f"MANIFEST_MISSING_KEY:{k}")
    if m.get("schema_version") != "frontierdoc_pkg_manifest_v1":
        errors.append(f"MANIFEST_BAD_SCHEMA:{m.get('schema_version')}")
    if m.get("zero_src_edits") is not True:
        errors.append("MANIFEST_SRC_EDITS_DECLARED")
    for entry in m.get("files") or []:
        rel = entry.get("path", "")
        if rel.startswith("src/"):
            errors.append(f"MANIFEST_LAYER1_VIOLATION:{rel}")
        p = root / rel
        if not p.is_file():
            errors.append(f"MANIFEST_FILE_MISSING:{rel}")
            continue
        raw = p.read_bytes()
        if len(raw) != entry.get("bytes"):
            errors.append(f"MANIFEST_SIZE_MISMATCH:{rel}")
        if hashlib.sha256(raw).hexdigest() != entry.get("sha256"):
            errors.append(f"MANIFEST_SHA256_MISMATCH:{rel}")
    return errors


def build_receipt_dict(lean_meta: dict, lean_version: str, lake_exit: int | None) -> dict:
    return {
        "schema_version": "lean4_year1885_proof_receipt_v1",
        "module": "formal/ImperialYear1885SimulationInvariants.lean",
        "lean_version": lean_version,
        "lake_build_executed": lake_exit is not None,
        "lake_build_exit": lake_exit,
        "theorem_count": lean_meta["theorem_count"],
        "required_theorems": REQUIRED_THEOREMS,
        "sorry_count": lean_meta["sorry_count"],
        "lean_module_sha256": lean_meta["lean_module_sha256"],
        "spec_digest_sha256": lean_meta["spec_digest_sha256"],
    }


def build_lake_command(repo_root: Path) -> list[str]:
    """Return valid Lake/Lean command (never passes a file path to `lake build`, Zed #888)."""
    lakefile = repo_root / "lakefile.lean"
    if lakefile.is_file() and "ImperialYear1885SimulationInvariants" in strip_lean_comments(lakefile.read_text(encoding="utf-8", errors="ignore")):
        return ["lake", "build", "ImperialYear1885SimulationInvariants"]
    return ["lake", "env", "lean", "formal/ImperialYear1885SimulationInvariants.lean"]


def verify_receipt(receipt_path: Path, lean_meta: dict) -> list[str]:
    errors: list[str] = []
    if not receipt_path.exists():
        return [f"RECEIPT_MISSING:{receipt_path}"]
    try:
        rec = json.loads(receipt_path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        return [f"RECEIPT_INVALID_JSON:{exc}"]
    if rec.get("schema_version") != "lean4_year1885_proof_receipt_v1":
        errors.append(f"RECEIPT_BAD_SCHEMA:{rec.get('schema_version')}")
    if rec.get("lake_build_executed") is not True or rec.get("lake_build_exit") != 0:
        errors.append(f"RECEIPT_LAKE_BUILD_NOT_EXECUTED_OR_FAILED:{rec.get('lake_build_executed')}/{rec.get('lake_build_exit')}")
    if rec.get("lean_module_sha256") != lean_meta.get("lean_module_sha256"):
        errors.append("RECEIPT_LEAN_SHA256_MISMATCH")
    if rec.get("spec_digest_sha256") != lean_meta.get("spec_digest_sha256"):
        errors.append("RECEIPT_SPEC_DIGEST_MISMATCH")
    if rec.get("theorem_count") != len(REQUIRED_THEOREMS) or rec.get("sorry_count") != 0:
        errors.append(f"RECEIPT_THEOREM_OR_SORRY_FAIL:{rec.get('theorem_count')}/{rec.get('sorry_count')}")
    return errors


def run_self_test(repo_root: Path, repo_mode: bool = False) -> int:
    lean_path = repo_root / "formal" / "ImperialYear1885SimulationInvariants.lean"
    scen_path = repo_root / "contracts" / "imperial_year_1885_scenario_v1.json"

    lean_errs, lean_meta = verify_lean_module(lean_path)
    if lean_errs:
        print(f"BASELINE_LEAN_FAIL: {lean_errs}")
        return 1
    base_scenario = json.loads(scen_path.read_text(encoding="utf-8"))
    scen_errs, scen_meta = verify_scenario(base_scenario, repo_root=None, dynamic_n=True, strict_1885_pszri=True)
    if scen_errs:
        print(f"BASELINE_SCENARIO_FAIL: {scen_errs[:5]}")
        return 1
    man_errs = verify_manifest(repo_root, allow_missing=repo_mode)
    if man_errs:
        print(f"BASELINE_MANIFEST_FAIL: {man_errs}")
        return 1

    mutations = []
    with tempfile.TemporaryDirectory(prefix="y1885_selftest_") as td:
        tdir = Path(td)

        # M1: Rank bypass (inspector class 8 approves class-1 act while marked delivered)
        m1 = copy.deepcopy(base_scenario)
        m1["events"][0]["approver_role"] = "inspector"
        m1["events"][0]["expected_verdict"] = "delivered"
        m1["events"][0]["expected_block_reason"] = None
        e1, _ = verify_scenario(m1)
        mutations.append(("M1_RANK_BYPASS", any("POLICY_VERDICT_MISMATCH:seq=1" in x for x in e1), e1))

        # M2: Schedule cycle
        m2 = copy.deepcopy(base_scenario)
        m2["events"][3]["depends_on_seq"] = 5
        e2, _ = verify_scenario(m2)
        mutations.append(("M2_SCHEDULE_CYCLE", any("SCHEDULE_CYCLE_OR_BAD_DEP:seq=4" in x for x in e2), e2))

        # M3: Incomplete Propp formula marked delivered
        m3 = copy.deepcopy(base_scenario)
        m3["events"][0]["propp_formula"]["has_control"] = False
        m3["events"][0]["propp_formula"]["links"] = ["P1_PREMISE", "P2_NORM", "P3_MANDATE", "P5_SANCTION_OR_REPORT"]
        e3, _ = verify_scenario(m3)
        mutations.append(("M3_PROPP_INCOMPLETE_DELIVERED", any("POLICY_VERDICT_MISMATCH:seq=1" in x for x in e3), e3))

        # M4: Broken BPMN path outside 35 catalog
        m4 = copy.deepcopy(base_scenario)
        m4["events"][2]["bpmn_path"] = "priv/ui/bpmn/pszri_999999.bpmn"
        e4, _ = verify_scenario(m4)
        mutations.append(("M4_BROKEN_BPMN_PATH", any("BPMN_PATH_NOT_IN_35_CATALOG:seq=3" in x for x in e4), e4))

        # M5: Verbatim text tampering + non-verbatim OCR noise rejection
        m5a = copy.deepcopy(base_scenario)
        m5a["events"][0]["body"] += " tampered"
        e5a, _ = verify_scenario(m5a)
        m5b = copy.deepcopy(base_scenario)
        m5b["events"] = [copy.deepcopy(base_scenario["events"][0])]
        m5b["events"][0].pop("text_sha256", None)
        m5b["events"][0]["body"] = "Модельный текст высочаайшше утвержденное мнфнте."
        e5b, _ = verify_scenario(m5b)
        m5_ok = ("VERBATIM_TEXT_SHA256_MISMATCH:seq=1" in e5a) and ("OCR_NOISE_DETECTED:seq=1:body" in e5b)
        mutations.append(("M5_VERBATIM_SHA_AND_OCR_NOISE", m5_ok, [e5a[:1], e5b[:1]]))

        # M6: Tampered Lean receipt hash
        rec_file = tdir / "lean4_year1885_proof_receipt_v1.json"
        good_rec = build_receipt_dict(lean_meta, lean_version="4.9.0", lake_exit=0)
        bad_rec = dict(good_rec)
        bad_rec["lean_module_sha256"] = "0" * 64
        rec_file.write_text(json.dumps(bad_rec), encoding="utf-8")
        e6 = verify_receipt(rec_file, lean_meta)
        mutations.append(("M6_INVALID_RECEIPT_HASH", "RECEIPT_LEAN_SHA256_MISMATCH" in e6, e6))

        # M7: Mathlib tactic in 0-import Lean core
        bad_lean = tdir / "BadMathlibTactic.lean"
        bad_lean.write_text(lean_path.read_text(encoding="utf-8") + "\ntheorem dummy : True := by obtain _ := trivial\n", encoding="utf-8")
        e7, _ = verify_lean_module(bad_lean)
        mutations.append(("M7_MATHLIB_TACTIC_IN_ZERO_IMPORT_LEAN", "LEAN_MATHLIB_TACTIC_FORBIDDEN_IN_CORE:obtain" in e7, e7))

        # M8: Self-approval bypass
        m8 = copy.deepcopy(base_scenario)
        m8["events"][1]["approver_role"] = m8["events"][1]["sender_role"]
        e8, _ = verify_scenario(m8)
        mutations.append(("M8_SELF_APPROVAL_BYPASS", any("POLICY_VERDICT_MISMATCH:seq=2" in x for x in e8), e8))

        # M9: Counter mutation — dropping 1 theorem decrements required_theorems_found 8 -> 7
        dropped_lean = tdir / "DroppedTheorem.lean"
        dropped_lean.write_text(lean_path.read_text(encoding="utf-8").replace("theorem no_self_approval", "def _dropped_no_self_approval"), encoding="utf-8")
        e9, m9_meta = verify_lean_module(dropped_lean)
        mutations.append(("M9_THEOREM_COUNTER_DECREMENTS", m9_meta.get("required_theorems_found") == len(REQUIRED_THEOREMS) - 1 and "LEAN_THEOREM_MISSING:no_self_approval" in e9, [m9_meta.get("required_theorems_found"), e9]))

        # M10: spec_digest MUST be invariant to proof-body refactor AND sensitive to signature change
        orig_lean = lean_path.read_text(encoding="utf-8")
        refactored_proof = orig_lean.replace(
            "  simp [evaluateFrontierGate, hDistinct, hTooLow]",
            "  simp only [evaluateFrontierGate, hDistinct, hTooLow]\n  rfl",
        )
        if refactored_proof == orig_lean:
            print("M10_MUTATION_NOT_APPLIED: proof-body replace did not match")
            return 1
        mutated_sig = orig_lean.replace("roleClass e.approver > e.requiredMinClass", "roleClass e.approver >= e.requiredMinClass", 1)
        d_orig = compute_spec_digest(orig_lean)
        d_ref = compute_spec_digest(refactored_proof)
        d_sig = compute_spec_digest(mutated_sig)
        mutations.append(("M10_SPEC_DIGEST_PROOF_STRIPPED", (d_orig == d_ref) and (d_orig != d_sig), [d_orig[:12], d_ref[:12], d_sig[:12]]))

        # M11: Unexecuted receipt (lake_build_executed=False) MUST be rejected
        unexec_rec = build_receipt_dict(lean_meta, lean_version="4.9.0", lake_exit=None)
        rec_file.write_text(json.dumps(unexec_rec), encoding="utf-8")
        e11 = verify_receipt(rec_file, lean_meta)
        mutations.append(("M11_UNEXECUTED_RECEIPT_REJECTED", any("RECEIPT_LAKE_BUILD_NOT_EXECUTED_OR_FAILED" in x for x in e11), e11))

        # M12: Propp flags vs links divergence MUST be rejected
        m12 = copy.deepcopy(base_scenario)
        m12["events"][0]["propp_formula"]["links"] = ["P1_PREMISE", "P2_NORM", "P3_MANDATE", "P5_SANCTION_OR_REPORT"]
        e12, _ = verify_scenario(m12)
        mutations.append(("M12_PROPP_LINKS_FLAGS_DIVERGENCE", "PROPP_LINKS_FLAGS_DIVERGENCE:seq=1" in e12, e12))

        # M13: Missing manifest.json MUST fail closed
        empty_dir = tdir / "no_manifest"
        empty_dir.mkdir()
        e13 = verify_manifest(empty_dir, allow_missing=False)
        mutations.append(("M13_MISSING_MANIFEST_REJECTED", "MANIFEST_MISSING:manifest.json" in e13, e13))

        # M14 (Reactive Zed #888): `build_lake_command` must NEVER pass a `.lean` path to `lake build`
        cmd_no_lakefile = build_lake_command(empty_dir)
        lf_dir = tdir / "with_lakefile"
        lf_dir.mkdir()
        (lf_dir / "lakefile.lean").write_text("lean_lib ImperialYear1885SimulationInvariants where\n", encoding="utf-8")
        cmd_with_lakefile = build_lake_command(lf_dir)
        m14_ok = (
            cmd_no_lakefile == ["lake", "env", "lean", "formal/ImperialYear1885SimulationInvariants.lean"]
            and cmd_with_lakefile == ["lake", "build", "ImperialYear1885SimulationInvariants"]
        )
        mutations.append(("M14_LAKE_CMD_ZED_888_REGRESSION", m14_ok, [cmd_no_lakefile, cmd_with_lakefile]))

        # M15: 1884 act №2640 MUST fail under strict 1885 PSZRI bounds
        m15 = copy.deepcopy(base_scenario)
        m15["events"][0]["pszri_number"] = 2640
        e15, _ = verify_scenario(m15, dynamic_n=True, strict_1885_pszri=True)
        mutations.append(("M15_OUT_OF_1885_PSZRI_RANGE", any("PSZRI_OUT_OF_1885_RANGE:seq=1:pszri=2640" in x for x in e15), e15))

        # M16: Routine doc bypassing desk MUST fail
        m16 = copy.deepcopy(base_scenario)
        m16["events"][0]["urgency"] = "текущее"
        m16["events"][0]["is_for_info_only"] = False
        m16["events"][0]["passed_desk"] = False
        e16, _ = verify_scenario(m16, dynamic_n=True, strict_1885_pszri=True)
        mutations.append(("M16_DESK_BYPASS_ROUTINE_REJECTED", any("DESK_BYPASS_FORBIDDEN:seq=1" in x for x in e16), e16))

        # M17: 1811 legal exceptions (secret fast-track & к сведению) bypass desk cleanly using authentic 1885 acts №2677 & №3055
        m17 = copy.deepcopy(base_scenario)
        m17["events"] = copy.deepcopy(base_scenario["events"][:2])
        m17["events"][0]["pszri_number"] = 2677
        m17["events"][0]["urgency"] = "секретное"
        m17["events"][0]["passed_desk"] = False
        m17["events"][1]["pszri_number"] = 3055
        m17["events"][1]["urgency"] = "текущее"
        m17["events"][1]["is_for_info_only"] = True
        m17["events"][1]["passed_desk"] = False
        e17, _ = verify_scenario(m17, dynamic_n=True, strict_1885_pszri=True)
        mutations.append(("M17_1811_EXCEPTIONS_AND_DYNAMIC_N_PASS", len(e17) == 0, e17))

        # M18: Synthetic provenance marker MUST fail in strict 1885 mode
        m18 = copy.deepcopy(base_scenario)
        m18["events"][0]["provenance_marker"] = "[Модельная реконструкция переписки 1885 г.]"
        e18, _ = verify_scenario(m18, dynamic_n=True, strict_1885_pszri=True)
        mutations.append(("M18_SYNTHETIC_PROVENANCE_REJECTED", "SYNTHETIC_PROVENANCE_FORBIDDEN_IN_STRICT_1885:seq=1" in e18, e18))

        # Valid receipt passes cleanly
        rec_file.write_text(json.dumps(good_rec), encoding="utf-8")
        good_rec_errs = verify_receipt(rec_file, lean_meta)

    red_ok = sum(1 for _, ok, _ in mutations if ok)
    for name, ok, det in mutations:
        print(f"  [{'RED_OK' if ok else 'RED_FAIL'}] {name} -> {det[:2]}")

    if red_ok == len(mutations) and not good_rec_errs:
        print(
            f"V0_2_0_YEAR1885_SELFTEST_PASS theorems={lean_meta['required_theorems_found']}/{len(REQUIRED_THEOREMS)} "
            f"events={scen_meta['events_checked']} delivered={scen_meta['delivered']} "
            f"blocked={scen_meta['blocked']} verbatim_sha={scen_meta['verbatim_sha_verified']}/{scen_meta['events_checked']} "
            f"mutations={red_ok}/{len(mutations)}(RED_OK)"
        )
        return 0
    print(f"V0_2_0_YEAR1885_SELFTEST_FAIL mutations={red_ok}/{len(mutations)} receipt_errs={good_rec_errs}")
    return 1


def main() -> int:
    ap = argparse.ArgumentParser(description="FrontierDoc v0.2.0 Year 1885 Lean 4 + Authentic 241-Act Scenario Verifier (v1.5 final)")
    ap.add_argument("--self-test", action="store_true", help="Run baseline + 18/18 RED mutation suite")
    ap.add_argument("--repo-root", default=".", help="Repository or unpacked package root")
    ap.add_argument("--require-bpmn", action="store_true", help="Fail if priv/ui/bpmn directory or referenced BPMN files are absent on disk")
    ap.add_argument("--legacy-24", action="store_true", help="Verify legacy 24-event catalog scenario instead of strict 1885 Nestor corpus")
    ap.add_argument("--dynamic-n", action="store_true", default=True, help="Allow arbitrary N authentic 1885 events (default in v1.5)")
    ap.add_argument("--strict-1885-pszri", action="store_true", default=True, help="Enforce PSZRI-III Vol. 5 bounds 2643..3435, 0% synthetic, and 1811 desk-routing (default in v1.5)")
    ap.add_argument("--receipt", default=None, help="Optional path to lean4_year1885_proof_receipt_v1.json")
    ap.add_argument("--write-receipt", default=None, help="Write proof receipt JSON (requires --run-lake or --lake-exit)")
    ap.add_argument("--lake-exit", type=int, default=None, help="Actual exit code returned by `lake build` (or use --run-lake)")
    ap.add_argument("--run-lake", action="store_true", help="Execute real `lake build ImperialYear1885SimulationInvariants` (if in lakefile.lean) or `lake env lean formal/ImperialYear1885SimulationInvariants.lean`")
    ap.add_argument("--repo-mode", action="store_true", help="Merged repository mode where standalone package manifest.json is absent")
    ap.add_argument("--lean-version", default="4.9.0", help="Lean version string when writing receipt")
    args = ap.parse_args()

    repo_root = Path(args.repo_root).resolve()
    if args.self_test:
        return run_self_test(repo_root, repo_mode=args.repo_mode)

    dynamic_n = not args.legacy_24
    strict_1885 = not args.legacy_24

    lean_errs, lean_meta = verify_lean_module(repo_root / "formal" / "ImperialYear1885SimulationInvariants.lean")
    scen_path = repo_root / "contracts" / "imperial_year_1885_scenario_v1.json"
    scen_errs = []
    scen_meta = {}
    if not scen_path.exists():
        scen_errs.append(f"SCENARIO_MISSING:{scen_path}")
    else:
        scen_errs, scen_meta = verify_scenario(
            json.loads(scen_path.read_text(encoding="utf-8")),
            repo_root=repo_root,
            require_bpmn=args.require_bpmn,
            dynamic_n=dynamic_n,
            strict_1885_pszri=strict_1885,
        )
    man_errs = verify_manifest(repo_root, allow_missing=args.repo_mode)

    rec_errs = []
    lake_rc = args.lake_exit
    if args.run_lake:
        try:
            lake_cmd = build_lake_command(repo_root)
            proc = subprocess.run(
                lake_cmd,
                cwd=str(repo_root),
                capture_output=True,
                text=True,
            )
            lake_rc = proc.returncode
            if lake_rc != 0:
                detail = (proc.stderr or proc.stdout or "").strip().splitlines()[-1:]
                lean_errs.append(f"LAKE_BUILD_FAILED:rc={lake_rc}:{detail[0] if detail else ''}")
        except FileNotFoundError:
            print("LAKE_NOT_INSTALLED: real `lake` binary not found in PATH")
            return 1

    if args.write_receipt:
        if lean_errs:
            print(f"RECEIPT_REFUSED: static/live lean check failed: {lean_errs}")
            return 1
        if lake_rc is None:
            print("RECEIPT_REFUSED: pass --run-lake or explicit --lake-exit from real `lake build`")
            return 1
        rec_dict = build_receipt_dict(lean_meta, lean_version=args.lean_version, lake_exit=lake_rc)
        Path(args.write_receipt).write_text(json.dumps(rec_dict, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    if args.receipt:
        rec_errs = verify_receipt(Path(args.receipt), lean_meta)

    all_errs = lean_errs + scen_errs + man_errs + rec_errs
    if all_errs:
        print(f"V0_2_0_YEAR1885_VERIFY_FAIL errors={len(all_errs)}")
        for e in all_errs[:20]:
            print(f"  - {e}")
        return 1

    n_ev = scen_meta.get("events_checked", 0)
    print(
        f"V0_2_0_YEAR1885_VERIFY_PASS theorems={lean_meta['required_theorems_found']}/{len(REQUIRED_THEOREMS)} "
        f"sorry={lean_meta['sorry_count']} events={n_ev}/{n_ev if dynamic_n else 24} "
        f"delivered={scen_meta.get('delivered')} blocked={scen_meta.get('blocked')} "
        f"months={scen_meta.get('months_covered')}/12 "
        f"verbatim_sha={scen_meta.get('verbatim_sha_verified')}/{n_ev} "
        f"bpmn_catalog={scen_meta.get('bpmn_catalog_ok')}/{n_ev} "
        f"bpmn_on_disk={scen_meta.get('bpmn_checked_disk')}/{n_ev} "
        f"spec_digest={lean_meta['spec_digest_sha256'][:12]}"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
