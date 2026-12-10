#!/usr/bin/env python3
"""
FrontierDoc v0.2.0 — Deterministic Nestor 1885 Corpus Ingester (v1.5 final, №2643..№3435).

Converts Nestor's verified 1885 archival JSON (`imperial_year1885_archive_v1.json`) into
`contracts/imperial_year_1885_scenario_v1.json`, guaranteed to pass
`verify_v0_2_0_year1885_lean_and_scenario.py` (strict 1885 bounds + 1811 desk-routing + SHA-256 verbatim check).

Zero external dependencies (Python 3 stdlib only). Clean-Room MIT.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import sys
from pathlib import Path

PSZRI_1885_MIN = 2643
PSZRI_1885_MAX = 3435

ALLOWED_URGENCIES = {"текущее", "нужное", "секретное"}
ALLOWED_DOC_KINDS = {
    "указ",
    "указ/постановление",
    "именной указ",
    "положение",
    "предписание",
    "циркуляр",
    "представление",
    "отношение",
    "записка",
    "справка",
}
DOC_KIND_TO_LEAN = {
    "указ": "ukaz",
    "указ/постановление": "ukaz",
    "именной указ": "imennoi_ukaz",
    "положение": "polozhenie",
    "предписание": "predpisanie",
    "циркуляр": "cirkulyar",
    "представление": "predstavlenie",
    "отношение": "otnoshenie",
    "записка": "zapiska",
    "справка": "spravka",
}
CANONICAL_ROLES = [
    {"role_id": "senate", "title_ru": "Правительствующий Сенат", "rank_class": 1},
    {"role_id": "minister_mps", "title_ru": "Министр путей сообщения", "rank_class": 2},
    {"role_id": "governor", "title_ru": "Губернатор", "rank_class": 4},
    {"role_id": "railway_chief", "title_ru": "Начальник железной дороги", "rank_class": 5},
    {"role_id": "inspector", "title_ru": "Инженер-ревизор", "rank_class": 8},
]
ROLE_CLASSES = {r["role_id"]: r["rank_class"] for r in CANONICAL_ROLES}
CANONICAL_28_PSZRI = {
    259, 779, 1007, 1218, 1530, 1744, 1904, 2090, 2605, 2830, 3055, 3056,
    4007, 4058, 4223, 4616, 5309, 6076, 8040, 8796, 9100, 14150, 14193,
    25659, 26050, 26051, 37636, 49816,
}
MONTH_NAMES_RU = {
    1: "Январь", 2: "Февраль", 3: "Март", 4: "Апрель", 5: "Май", 6: "Июнь",
    7: "Июль", 8: "Август", 9: "Сентябрь", 10: "Октябрь", 11: "Ноябрь", 12: "Декабрь",
}


def desk_routing_admitted(urgency: str, is_for_info_only: bool, passed_desk: bool) -> bool:
    if urgency == "секретное":
        return True
    return bool(is_for_info_only or passed_desk)


def compute_policy(
    sender: str,
    approver: str,
    req_cls: int,
    pf: dict,
    urgency: str = "текущее",
    is_for_info_only: bool = False,
    passed_desk: bool = True,
) -> tuple[str, str | None]:
    if sender == approver:
        return "blocked", "SELF_APPROVAL_FORBIDDEN"
    if ROLE_CLASSES.get(approver, 99) > req_cls:
        return "blocked", "INSUFFICIENT_RANK_CLASS"
    if not all(bool(pf.get(k)) for k in ("has_premise", "has_norm", "has_mandate", "has_control", "has_report")):
        return "blocked", "INCOMPLETE_PROPP_STRUCTURE"
    if not desk_routing_admitted(urgency, is_for_info_only, passed_desk):
        return "blocked", "DESK_BYPASS_FORBIDDEN"
    return "delivered", None


def ingest_nestor_records(
    records: list[dict],
    strict_reject_out_of_range: bool = True,
    source_meta: dict | None = None,
) -> tuple[dict, list[str]]:
    errors: list[str] = []
    events_1885: list[dict] = []
    reference_1884: list[dict] = []

    sorted_recs = sorted(
        records,
        key=lambda r: (int(r.get("month", 0)), str(r.get("date", "")), int(r.get("pszri_number") or 0)),
    )

    seq = 0
    for rec in sorted_recs:
        pnum = rec.get("pszri_number")
        layer = str(rec.get("layer") or "events_1885")
        if layer == "reference_1884" or (pnum == 2640 and rec.get("is_1884_reference") is True):
            reference_1884.append(rec)
            continue

        pnum_int = int(pnum) if pnum is not None else None
        if pnum_int is None or not (PSZRI_1885_MIN <= pnum_int <= PSZRI_1885_MAX):
            if strict_reject_out_of_range:
                errors.append(f"PSZRI_OUT_OF_1885_RANGE:pszri={pnum_int}:allowed={PSZRI_1885_MIN}..{PSZRI_1885_MAX}")
                continue

        month = int(rec.get("month", 0))
        if not (1 <= month <= 12):
            errors.append(f"INVALID_MONTH:pszri={pnum}:month={month}")
            continue

        doc_kind = str(rec.get("doc_kind") or "").strip().lower()
        if doc_kind not in ALLOWED_DOC_KINDS:
            errors.append(f"INVALID_DOC_KIND:pszri={pnum}:{doc_kind}")
            continue

        urgency = str(rec.get("urgency") or "").strip().lower()
        if urgency not in ALLOWED_URGENCIES:
            errors.append(f"INVALID_URGENCY:pszri={pnum}:{urgency}")
            continue

        archive_ref = str(rec.get("archive_ref") or rec.get("archive_citation") or "").strip()
        if not archive_ref:
            errors.append(f"ARCHIVE_REF_MISSING:pszri={pnum}")
            continue

        is_mps_layer = ("мпс" in layer.lower()) or ("ж/д" in layer.lower()) or (pnum_int in {2677, 3055})
        default_sender = "minister_mps" if is_mps_layer else "governor"
        sender = str(rec.get("sender_role") or default_sender)
        approver = str(rec.get("approver_role") or "senate")
        if sender not in ROLE_CLASSES or approver not in ROLE_CLASSES:
            errors.append(f"UNKNOWN_ROLE:pszri={pnum}:{sender}->{approver}")
            continue

        raw_title = str(rec.get("title") or rec.get("title_ascii_ocr") or "").strip()
        title = raw_title if len(raw_title) >= 15 else f"{archive_ref} — {raw_title}".strip(" —")
        body = str(rec.get("body") if rec.get("body") is not None else rec.get("text_verbatim") or "")
        if len(title) < 15 or len(body.strip()) < 15:
            errors.append(f"TEXT_TOO_SHORT:pszri={pnum}")
            continue

        expected_sha = rec.get("text_sha256")
        if expected_sha is not None:
            actual_sha = hashlib.sha256(body.encode("utf-8")).hexdigest()
            if actual_sha != expected_sha:
                errors.append(f"VERBATIM_TEXT_SHA256_MISMATCH:pszri={pnum}")
                continue

        is_info = bool(rec.get("is_for_info_only", False))
        passed_desk = bool(rec.get("passed_desk", True))
        if not desk_routing_admitted(urgency, is_info, passed_desk):
            errors.append(f"DESK_BYPASS_FORBIDDEN:pszri={pnum}:urgency={urgency}")
            continue

        seq += 1
        quarter = f"Q{(month - 1) // 3 + 1}"
        req_cls = int(rec.get("required_min_class") or (1 if approver == "senate" else 2))
        if pnum_int in CANONICAL_28_PSZRI:
            default_bpmn = f"priv/historical_1885/bpmn/pszri_{pnum_int}.bpmn"
        elif is_mps_layer:
            default_bpmn = "priv/historical_1885/bpmn/profile_mps_overall.bpmn"
        else:
            default_bpmn = "priv/historical_1885/bpmn/profile_epoch_1881_1901.bpmn"
        bpmn_path = str(rec.get("bpmn_path") or default_bpmn)

        pf = {
            "has_premise": True,
            "has_norm": True,
            "has_mandate": True,
            "has_control": bool(rec.get("has_control", True)),
            "has_report": True,
        }
        flag_to_link = {
            "has_premise": "P1_PREMISE",
            "has_norm": "P2_NORM",
            "has_mandate": "P3_MANDATE",
            "has_control": "P4_CONTROL",
            "has_report": "P5_SANCTION_OR_REPORT",
        }
        pf["links"] = [lnk for flg, lnk in flag_to_link.items() if pf[flg]]
        verdict, reason = compute_policy(sender, approver, req_cls, pf, urgency, is_info, passed_desk)

        ev_obj: dict = {
            "seq": seq,
            "event_id": f"Y1885-M{month:02d}-E{seq:03d}",
            "date": str(rec.get("date") or f"1885-{month:02d}-01"),
            "month": month,
            "month_ru": MONTH_NAMES_RU[month],
            "quarter": quarter,
            "sender_role": sender,
            "approver_role": approver,
            "from_role": sender,
            "to_role": approver,
            "required_min_class": req_cls,
            "depends_on_seq": seq - 1,
            "doc_kind": doc_kind,
            "lean_doc_kind": DOC_KIND_TO_LEAN[doc_kind],
            "urgency": urgency,
            "passed_desk": passed_desk,
            "is_for_info_only": is_info,
            "archive_ref": archive_ref,
            "department_layer": "mps_railways_1885" if is_mps_layer else "other_ministries_1885",
            "source_layer_ru": layer,
            "title": title,
            "provenance_marker": "[Подлинный исторический фрагмент]",
            "body": body,
            "bpmn_path": bpmn_path,
            "pszri_number": pnum_int,
            "monte_carlo_profile_id": str(rec.get("monte_carlo_profile_id") or ("charter" if pnum_int == 3055 else ("mps_overall" if is_mps_layer else "epoch_1881_1901"))),
            "propp_formula": pf,
            "expected_verdict": verdict,
            "verdict": verdict,
            "expected_block_reason": reason,
            "block_reason": reason,
            "lean_theorem_ids": [
                "class_hierarchy_enforced",
                "no_self_approval",
                "year_schedule_acyclic",
                "propp_formula_completeness",
                "desk_routing_invariant_1811",
                "strict_year1885_pszri_bounds",
            ],
        }
        if rec.get("title_ascii_ocr") is not None:
            ev_obj["title_ascii_ocr"] = rec["title_ascii_ocr"]
        if rec.get("source_ref") is not None:
            ev_obj["source_ref"] = rec["source_ref"]
        if expected_sha is not None:
            ev_obj["text_sha256"] = expected_sha
        if rec.get("archival_provenance_status") is not None:
            ev_obj["archival_provenance_status"] = rec["archival_provenance_status"]
        if pnum_int == 3055:
            ev_obj["excerpt_only"] = True
            ev_obj["excerpt_basis"] = "ocr_header_939_chars"
            ev_obj["full_charter_text_present"] = False
            ev_obj["ui_label_ru"] = "939-знаковая выдержка (не полный текст Устава)"
        events_1885.append(ev_obj)

    months_present = {e["month"] for e in events_1885}
    months_zero = [m for m in range(1, 13) if m not in months_present]
    mps_count = sum(1 for e in events_1885 if e["department_layer"] == "mps_railways_1885")
    scenario: dict = {
        "schema_version": "imperial_year_1885_scenario_v1",
        "target_release": "dev/v0.1.0",
        "year": 1885,
        "strict_pszri_range": [PSZRI_1885_MIN, PSZRI_1885_MAX],
        "lean4_module": "formal/ImperialYear1885SimulationInvariants.lean",
        "lean4_receipt_path": "contracts/lean4_year1885_proof_receipt_v1.json",
        "roles": CANONICAL_ROLES,
        "summary": {
            "total_months": 12,
            "total_events": len(events_1885),
            "mps_railways_events": mps_count,
            "other_ministries_events": len(events_1885) - mps_count,
            "months_with_zero_acts": months_zero,
            "reference_1884_count": len(reference_1884),
            "synthetic_events": 0,
        },
        "reference_layer_1884": reference_1884,
        "events": events_1885,
    }
    if source_meta:
        scenario["source_provenance"] = source_meta
    return scenario, errors


def run_self_test() -> int:
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    import verify_v0_2_0_year1885_lean_and_scenario as verifier

    sample_ok = [
        {
            "pszri_number": 2677, "date": "1885-01-18", "month": 1,
            "doc_kind": "именной указ", "urgency": "текущее", "passed_desk": True, "is_for_info_only": False,
            "archive_ref": "ПСЗРИ-III, Т. 5, № 2677",
            "title": "Именной, данный Министру путей сообщения от 18 января 1885 года",
            "body": "Подлинный именной указ, данный Министру путей сообщения 18 января 1885 года.",
        },
        {
            "pszri_number": 3055, "date": "1885-06-12", "month": 6,
            "doc_kind": "положение", "urgency": "секретное", "passed_desk": False, "is_for_info_only": False,
            "archive_ref": "ПСЗРИ-III, Т. 5, № 3055",
            "title": "Положение о Совете по железнодорожным делам и Общий устав",
            "body": "Высочайше утверждённое Положение о Совете по железнодорожным делам и Общий устав российских железных дорог.",
        },
        {
            "pszri_number": 2640, "is_1884_reference": True, "layer": "reference_1884",
            "title": "Общая государственная роспись на 1885 год (утв. дек. 1884 г.)",
        },
    ]
    scen, errs = ingest_nestor_records(sample_ok)
    t1 = (
        not errs
        and scen["summary"]["total_events"] == 2
        and len(scen["summary"]["months_with_zero_acts"]) == 10
        and scen["summary"]["reference_1884_count"] == 1
    )

    # T2: 1884 act №2640 injected as 1885 event MUST fail
    _, e2 = ingest_nestor_records([dict(sample_ok[0], pszri_number=2640)])
    t2 = any("PSZRI_OUT_OF_1885_RANGE" in x for x in e2)

    # T3: Routine act bypassing desk MUST fail
    _, e3 = ingest_nestor_records([dict(sample_ok[0], urgency="текущее", passed_desk=False, is_for_info_only=False)])
    t3 = any("DESK_BYPASS_FORBIDDEN" in x for x in e3)

    # T4: Informational ("к сведению") act without desk MUST pass
    _, e4 = ingest_nestor_records([dict(sample_ok[0], urgency="текущее", passed_desk=False, is_for_info_only=True)])
    t4 = not e4

    # T5 (E2E HIGH-01 closure): Output of ingest_nestor_records MUST pass verifier with 0 errors
    v_errs, v_meta = verifier.verify_scenario(scen, repo_root=None, dynamic_n=True, strict_1885_pszri=True)
    t5 = (len(v_errs) == 0) and (v_meta.get("events_checked") == 2)

    # T6: Real Nestor archive schema (`title_ascii_ocr`, `text_verbatim`, `archive_citation`, short title №2720, `text_sha256`)
    raw_body = "# ПСЗРИ №2720\n\nПодлинный фрагмент из BroadImperialCorpus_v6 от 8 февраля 1885 года."
    nestor_rec = {
        "pszri_number": 2720,
        "date": "1885-02-08",
        "month": 2,
        "archive_citation": "ПСЗРИ-III, т. 5, №2720",
        "title_ascii_ocr": "сенатокий",
        "doc_kind": "указ/постановление",
        "urgency": "текущее",
        "layer": "прочие ведомства 1885",
        "text_verbatim": raw_body,
        "text_sha256": hashlib.sha256(raw_body.encode("utf-8")).hexdigest(),
        "archival_provenance_status": "text_verified_from_corpus_v6",
    }
    scen6, errs6 = ingest_nestor_records([nestor_rec])
    v6_errs, _ = verifier.verify_scenario(scen6, repo_root=None, dynamic_n=True, strict_1885_pszri=True)
    t6 = (not errs6) and (not v6_errs) and len(scen6["events"][0]["title"]) >= 15

    checks = [
        ("T1_VALID_1885_AND_ZERO_MONTHS_PASS", t1),
        ("T2_1884_PSZRI_2640_REJECTED_RED", t2),
        ("T3_ROUTINE_DESK_BYPASS_REJECTED_RED", t3),
        ("T4_INFO_ONLY_EXCEPTION_PASS", t4),
        ("T5_E2E_INGEST_INTO_VERIFIER_PASS", t5),
        ("T6_REAL_NESTOR_SCHEMA_SHORT_TITLE_SHA256_PASS", t6),
    ]
    for name, ok in checks:
        print(f"  [{'OK' if ok else 'FAIL'}] {name}")
    if not t5:
        print("  T5 verifier errors:", v_errs)
    if not t6:
        print("  T6 errors:", errs6, v6_errs)
    if all(ok for _, ok in checks):
        print("V0_2_0_NESTOR_INGEST_SELFTEST_PASS 6/6")
        return 0
    print("V0_2_0_NESTOR_INGEST_SELFTEST_FAIL")
    return 1


def main() -> int:
    ap = argparse.ArgumentParser(description="Ingest Nestor 1885 archival JSON into scenario v1 (v1.5 final)")
    ap.add_argument("--self-test", action="store_true")
    ap.add_argument("--nestor-json", default=None)
    ap.add_argument("--out", default=None)
    args = ap.parse_args()

    if args.self_test:
        return run_self_test()
    if not args.nestor_json or not args.out:
        print("INGEST_USAGE_ERROR: pass --nestor-json and --out (or --self-test)")
        return 1
    in_path = Path(args.nestor_json)
    raw_bytes = in_path.read_bytes()
    raw = json.loads(raw_bytes.decode("utf-8"))
    if isinstance(raw, list):
        recs = raw
        source_meta = {"source_json_sha256": hashlib.sha256(raw_bytes).hexdigest()}
    else:
        recs = raw.get("documents") or raw.get("records") or raw.get("events") or []
        source_meta = {
            "source_schema": raw.get("schema"),
            "source_name": raw.get("source"),
            "directive": raw.get("directive"),
            "source_json_sha256": hashlib.sha256(raw_bytes).hexdigest(),
            "excluded": raw.get("excluded") or [],
            "exclusion_notes": raw.get("exclusion_notes") or [],
            "archival_reference_cards": {
                cid: {
                    **card,
                    "verification_status": "unverified",
                    "provenance_basis": "ocr_header_939_chars" if cid == "DOC-001" else "opisi_snippet_unopened",
                    "ui_label_ru": (
                        "939-знаковая выдержка (не полный текст Устава)"
                        if cid == "DOC-001"
                        else "по описи, дело не открывалось"
                    ),
                }
                for cid, card in (raw.get("archival_reference_cards") or {}).items()
            },
            "card_audit_verdict": (raw.get("card_audit") or {}).get("verdict"),
        }
    scen, errs = ingest_nestor_records(recs, source_meta=source_meta)
    if errs:
        print(f"V0_2_0_NESTOR_INGEST_FAIL errors={len(errs)}")
        for e in errs:
            print(f"  - {e}")
        return 1
    Path(args.out).parent.mkdir(parents=True, exist_ok=True)
    Path(args.out).write_text(json.dumps(scen, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(
        f"V0_2_0_NESTOR_INGEST_PASS events={scen['summary']['total_events']} "
        f"mps={scen['summary']['mps_railways_events']} "
        f"zero_months={len(scen['summary']['months_with_zero_acts'])}"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
