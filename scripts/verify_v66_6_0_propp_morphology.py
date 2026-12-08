#!/usr/bin/env python3
"""Propp Administrative Decree Morphology Validator for FrontierDoc (v66.6.0, Clean-Room MIT).

Validates `contracts/propp_decree_morphology_v1.json` against the canonical 28-decree
historical registry (`priv/ui/correspondence_by_rank_v64_3.json`):
  1. Finite management-function alphabet (P1_PREMISE -> P2_NORM -> P3_MANDATE -> P4_CONTROL -> P5_SANCTION_OR_REPORT,
     plus optional P3B_EXCEPTION and P4B_ESCALATION).
  2. Exact 1-to-1 parity with all 28 historical decrees (pszri_number, source_ref URN, required_min_class).
  3. Syntagmatic Propp order invariant: strict monotonic ordering of function slots on every decree,
     all 5 mandatory functions present (completeness_score == 1.0), valid rank_catalog roles,
     non-empty evidence_field per link.
  4. Deterministic `corpus_sha256` integrity check.
  5. `--self-test` with 6 isolated RED->GREEN negative mutations.

Usage:
    python3 scripts/verify_v66_6_0_propp_morphology.py --self-test
    python3 scripts/verify_v66_6_0_propp_morphology.py --contract contracts/propp_decree_morphology_v1.json --repo-root .
"""
from __future__ import annotations

import argparse
import copy
import hashlib
import json
import sys
from pathlib import Path
from typing import Any

MANDATORY_FUNCTIONS = (
    "P1_PREMISE",
    "P2_NORM",
    "P3_MANDATE",
    "P4_CONTROL",
    "P5_SANCTION_OR_REPORT",
)


def compute_corpus_sha256(decrees: list[dict[str, Any]]) -> str:
    canonical = json.dumps(decrees, sort_keys=True, separators=(",", ":"), ensure_ascii=False)
    return hashlib.sha256(canonical.encode("utf-8")).hexdigest()


def validate_propp_contract(
    contract: dict[str, Any],
    correspondence: dict[str, Any] | None = None,
) -> tuple[list[str], dict[str, Any]]:
    errors: list[str] = []

    if contract.get("schema_version") != "propp_decree_morphology_v1":
        errors.append(f"PROPP_BAD_SCHEMA:{contract.get('schema_version')}")

    alphabet = contract.get("alphabet")
    if not isinstance(alphabet, list) or not alphabet:
        return errors + ["PROPP_ALPHABET_MISSING"], {}

    fn_order: dict[str, int] = {}
    for entry in alphabet:
        if not isinstance(entry, dict) or not entry.get("code") or not isinstance(entry.get("slot"), int):
            errors.append("PROPP_ALPHABET_BAD_ENTRY")
            continue
        fn_order[entry["code"]] = entry["slot"]

    for mf in MANDATORY_FUNCTIONS:
        if mf not in fn_order:
            errors.append(f"PROPP_ALPHABET_MISSING_MANDATORY:{mf}")

    decrees = contract.get("decrees")
    if not isinstance(decrees, list) or not decrees:
        return errors + ["PROPP_DECREES_EMPTY"], {}

    # Cross-check against canonical 28-decree registry if supplied
    valid_roles: set[str] | None = None
    if correspondence is not None:
        raw_ranks = correspondence.get("rank_catalog") or []
        if isinstance(raw_ranks, list):
            valid_roles = {str(r["role_id"]) for r in raw_ranks if isinstance(r, dict) and r.get("role_id")}
        elif isinstance(raw_ranks, dict):
            valid_roles = set(raw_ranks.keys())

        expected_docs = {
            int(d["pszri_number"]): d
            for d in (correspondence.get("documents") or [])
            if isinstance(d, dict) and d.get("pszri_number") is not None
        }
        actual_nums = [int(d["pszri_number"]) for d in decrees if isinstance(d, dict) and d.get("pszri_number") is not None]
        if len(actual_nums) != len(expected_docs) or set(actual_nums) != set(expected_docs):
            errors.append(
                f"PROPP_CORPUS_COUNT_MISMATCH:expected={len(expected_docs)} actual={len(set(actual_nums))}"
            )
        else:
            for d in decrees:
                num = int(d["pszri_number"])
                ref_doc = expected_docs[num]
                if d.get("source_ref") != ref_doc.get("source_ref"):
                    errors.append(f"PROPP_SOURCE_REF_MISMATCH:pszri={num}")
                if d.get("required_min_class") != ref_doc.get("required_min_class"):
                    errors.append(f"PROPP_CLASS_MISMATCH:pszri={num}")

    total_links = 0
    full_cycle_count = 0
    for d in decrees:
        num = d.get("pszri_number")
        vec = d.get("propp_vector")
        if not isinstance(vec, list) or not vec:
            errors.append(f"PROPP_EMPTY_VECTOR:pszri={num}")
            continue

        seen_codes: list[str] = []
        last_slot = -1
        for step in vec:
            total_links += 1
            code = step.get("function") if isinstance(step, dict) else None
            if code not in fn_order:
                errors.append(f"PROPP_UNKNOWN_FUNCTION:pszri={num} code={code}")
                continue
            slot = fn_order[code]
            if slot <= last_slot:
                errors.append(f"PROPP_ORDER_VIOLATION:pszri={num} code={code} slot={slot} prev_slot={last_slot}")
            last_slot = slot
            seen_codes.append(code)

            if not str(step.get("evidence_field", "")).strip():
                errors.append(f"PROPP_MISSING_EVIDENCE:pszri={num} code={code}")
            role_id = step.get("actor_role_id")
            if not role_id:
                errors.append(f"PROPP_MISSING_ACTOR_ROLE:pszri={num} code={code}")
            elif valid_roles is not None and role_id not in valid_roles and role_id != "governing_senate_pszri":
                errors.append(f"PROPP_UNKNOWN_ACTOR_ROLE:pszri={num} code={code} role={role_id}")

        missing_req = [mf for mf in MANDATORY_FUNCTIONS if mf not in seen_codes]
        if missing_req:
            errors.append(f"PROPP_MISSING_MANDATORY_FUNCTION:pszri={num} missing={','.join(missing_req)}")
        else:
            full_cycle_count += 1

    metrics = contract.get("corpus_metrics") or {}
    expected_sha = metrics.get("corpus_sha256")
    actual_sha = compute_corpus_sha256(decrees)
    if expected_sha != actual_sha:
        errors.append(f"PROPP_CORPUS_SHA256_MISMATCH:expected={expected_sha} actual={actual_sha}")

    stats = {
        "decrees": len(decrees),
        "full_5_stage_cycles": full_cycle_count,
        "total_links": total_links,
        "alphabet_size": len(fn_order),
        "corpus_sha256": actual_sha[:16],
    }
    return errors, stats


def _build_selftest_fixture() -> tuple[dict[str, Any], dict[str, Any]]:
    alphabet = [
        {"code": "P1_PREMISE", "slot": 1, "mandatory": True, "label_ru": "Повод / Основание"},
        {"code": "P2_NORM", "slot": 2, "mandatory": True, "label_ru": "Норма / Запрет"},
        {"code": "P3_MANDATE", "slot": 3, "mandatory": True, "label_ru": "Поручение"},
        {"code": "P3B_EXCEPTION", "slot": 4, "mandatory": False, "label_ru": "Льгота / Изъятие"},
        {"code": "P4_CONTROL", "slot": 5, "mandatory": True, "label_ru": "Контроль / Визирование"},
        {"code": "P4B_ESCALATION", "slot": 6, "mandatory": False, "label_ru": "Эскалация по классу"},
        {"code": "P5_SANCTION_OR_REPORT", "slot": 7, "mandatory": True, "label_ru": "Санкция / Отчёт / Публикация"},
    ]
    decrees = [
        {
            "pszri_number": 3055,
            "source_ref": "urn:pszri:pszri3:1885:3055#sha256:4e370d63fe52a5dd",
            "required_min_class": 2,
            "monte_carlo_profile_id": "charter",
            "completeness_score": 1.0,
            "propp_vector": [
                {"function": "P1_PREMISE", "actor_role_id": "minister_mps", "evidence_field": "approval_date"},
                {"function": "P2_NORM", "actor_role_id": "minister_mps", "evidence_field": "title"},
                {"function": "P3_MANDATE", "actor_role_id": "railway_chief", "evidence_field": "recipient_role_ids"},
                {"function": "P4_CONTROL", "actor_role_id": "minister_mps", "evidence_field": "required_min_class"},
                {"function": "P5_SANCTION_OR_REPORT", "actor_role_id": "governing_senate_pszri", "evidence_field": "publication_date"},
            ],
        }
    ]
    contract = {
        "schema_version": "propp_decree_morphology_v1",
        "alphabet": alphabet,
        "decrees": decrees,
        "corpus_metrics": {
            "decree_count": 1,
            "full_5_stage_cycles": 1,
            "corpus_sha256": compute_corpus_sha256(decrees),
        },
    }
    corr = {
        "rank_catalog": [{"role_id": "minister_mps"}, {"role_id": "railway_chief"}],
        "documents": [
            {
                "pszri_number": 3055,
                "source_ref": "urn:pszri:pszri3:1885:3055#sha256:4e370d63fe52a5dd",
                "required_min_class": 2,
            }
        ],
    }
    return contract, corr


def run_self_test() -> int:
    clean_c, clean_corr = _build_selftest_fixture()
    errs, _ = validate_propp_contract(clean_c, clean_corr)
    if errs:
        print(f"SELFTEST_CLEAN_FAIL:{errs}", file=sys.stderr)
        return 1

    mutations: list[tuple[str, str, dict[str, Any]]] = []

    # M1: missing mandatory P4_CONTROL
    m1 = copy.deepcopy(clean_c)
    m1["decrees"][0]["propp_vector"] = [s for s in m1["decrees"][0]["propp_vector"] if s["function"] != "P4_CONTROL"]
    m1["corpus_metrics"]["corpus_sha256"] = compute_corpus_sha256(m1["decrees"])
    mutations.append(("M1_missing_mandatory_function", "PROPP_MISSING_MANDATORY_FUNCTION", m1))

    # M2: broken Propp syntagmatic order (swap P2_NORM and P3_MANDATE)
    m2 = copy.deepcopy(clean_c)
    v2 = m2["decrees"][0]["propp_vector"]
    v2[1], v2[2] = v2[2], v2[1]
    m2["corpus_metrics"]["corpus_sha256"] = compute_corpus_sha256(m2["decrees"])
    mutations.append(("M2_broken_propp_order", "PROPP_ORDER_VIOLATION", m2))

    # M3: unknown function code P9_MAGIC
    m3 = copy.deepcopy(clean_c)
    m3["decrees"][0]["propp_vector"].append({"function": "P9_MAGIC", "actor_role_id": "minister_mps", "evidence_field": "x"})
    m3["corpus_metrics"]["corpus_sha256"] = compute_corpus_sha256(m3["decrees"])
    mutations.append(("M3_unknown_function_code", "PROPP_UNKNOWN_FUNCTION", m3))

    # M4: missing decree from corpus
    m4 = copy.deepcopy(clean_c)
    m4["decrees"] = []
    mutations.append(("M4_missing_decree", "PROPP_DECREES_EMPTY", m4))

    # M5: tampered source_ref URN
    m5 = copy.deepcopy(clean_c)
    m5["decrees"][0]["source_ref"] = "urn:pszri:forged:9999"
    m5["corpus_metrics"]["corpus_sha256"] = compute_corpus_sha256(m5["decrees"])
    mutations.append(("M5_tampered_source_ref_urn", "PROPP_SOURCE_REF_MISMATCH", m5))

    # M6: tampered corpus_sha256
    m6 = copy.deepcopy(clean_c)
    m6["corpus_metrics"]["corpus_sha256"] = "0" * 64
    mutations.append(("M6_tampered_corpus_sha256", "PROPP_CORPUS_SHA256_MISMATCH", m6))

    for name, expected, mutated in mutations:
        m_errs, _ = validate_propp_contract(mutated, clean_corr)
        if not any(expected in e for e in m_errs):
            print(f"SELFTEST_MUTATION_MISSED:{name} expected={expected} got={m_errs}", file=sys.stderr)
            return 1

    print(f"V66_6_0_PROPP_MORPHOLOGY_SELFTEST_PASS mutations={len(mutations)}/{len(mutations)} RED_OK")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="FrontierDoc v66.6.0 Propp Decree Morphology Validator")
    parser.add_argument("--self-test", action="store_true", help="Run isolated RED->GREEN self-test (6 mutations)")
    parser.add_argument("--contract", type=Path, help="Path to contracts/propp_decree_morphology_v1.json")
    parser.add_argument("--repo-root", type=Path, help="Optional FrontierDoc repo root to cross-check 28 decrees")
    args = parser.parse_args()

    if args.self_test:
        return run_self_test()

    if not args.contract:
        parser.error("--contract is required unless --self-test is used")

    contract = json.loads(args.contract.read_text(encoding="utf-8"))
    correspondence = None
    if args.repo_root:
        corr_path = args.repo_root / "priv" / "ui" / "correspondence_by_rank_v64_3.json"
        correspondence = json.loads(corr_path.read_text(encoding="utf-8"))

    errors, stats = validate_propp_contract(contract, correspondence)
    if errors:
        print(f"V66_6_0_PROPP_MORPHOLOGY_FAIL errors={len(errors)}", file=sys.stderr)
        for e in errors:
            print(f"  - {e}", file=sys.stderr)
        return 1

    kv = " ".join(f"{k}={v}" for k, v in sorted(stats.items()))
    print(f"V66_6_0_PROPP_MORPHOLOGY_PASS {kv}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
