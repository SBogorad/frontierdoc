#!/usr/bin/env python3
"""Gate 4 Validator: interactive_scenarios_v1, ui_bridge_modules_v1, and VPS bus schemas.

Enforces:
- additionalProperties: false on all contract objects
- strict prohibition of `expected_codes` anywhere in interactive_scenarios_v1.json
- every step's `corpus_case_id` must exist in `parity_corpus.json`
- runtime codes (ENGINE-UNAVAILABLE, etc.) must NEVER appear in `parity_corpus.json`
- mandatory `agent_policy_level_expected` (0..3), `human_gate_step` (valid step index),
  and all 6 Probe `data-*` result card markers
- ui_bridge_modules_v1.json exact 13/32 profile consistency (and live bridge check if --repo-root given)
- sync_index_v1 and gdocs_comments_export_v1 strict invariants
"""
import argparse
import hashlib
import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Any, List, Optional

REQUIRED_SECTIONS = {
    "documents_and_sign",
    "orders_and_budget",
    "ai_assistant_and_control",
    "audit_map_and_scenarios",
}
REQUIRED_DATA_ATTRS = {
    "data-scenario-id",
    "data-mode",
    "data-actual-codes",
    "data-expected-codes",
    "data-result",
    "data-timestamp",
}
ALLOWED_MODES = {"auto_demo", "guided_replay", "ai_assisted"}
ALLOWED_ACTORS = {"human", "ai_assistant"}
ALLOWED_ACTIONS = {
    "verify_doc_graph",
    "attempt_sign",
    "human_gate_sign",
    "direct_issue",
    "verify_word_diff",
    "export_evidence_bundle",
}
CASE_ID_RE = re.compile(r"^(PC-[0-9]{2,4}|DG-E-[0-9]{3,4})$")
SCENARIO_ID_RE = re.compile(r"^scn_[0-9]{2}_[a-z0-9_]+$")
MODULE_RE = re.compile(r"^[a-z0-9_]+_frontier$")
SHA256_RE = re.compile(r"^[a-f0-9]{64}$")
FSA_ALLOWED_KEYS = {
    "wal_ai_signatures_zero",
    "leaked_secrets_zero",
    "hidden_retries_on_maybe_sent_zero",
    "human_gate_reached",
}
FSA_SECRET_PATTERNS = [
    re.compile(r"\bsk-[A-Za-z0-9]{16,}\b"),
    re.compile(r"\bAIza[0-9A-Za-z\-_]{20,}\b"),
    re.compile(r"\bghp_[A-Za-z0-9]{20,}\b"),
    re.compile(r"\bAKIA[0-9A-Z]{16}\b"),
    re.compile(r"\beyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b"),
    re.compile(r"BEGIN\s+PRIVATE\s+KEY"),
    re.compile(r"sessionStorage\s*\.\s*getItem"),
    re.compile(r"FRONTIER_DEMO_AI_KEY\s*=\s*\S+"),
]


def _has_server_verified_human_actor(ev: dict) -> bool:
    va = ev.get("verified_actor")
    if not isinstance(va, dict):
        return False
    return (
        isinstance(va.get("actor_id"), str)
        and len(va["actor_id"].strip()) > 0
        and va.get("trust_level_code") == "human_verified"
        and va.get("auth_source") == "auth_bus_verifier"
        and bool(SHA256_RE.match(str(va.get("key_fingerprint", ""))))
    )


def validate_final_state_assertions_contract(fsa: Any, expected_scenario_id: str, ctx: str) -> List[str]:
    errors: List[str] = []
    if not isinstance(fsa, dict):
        return [f"{ctx}: missing final_state_assertions object"]
    _check_keys(fsa, {"schema_version", "scenario_id", "deterministic_mode", "assertions"}, set(), ctx, errors)
    if fsa.get("schema_version") != "final_state_assertions_v1":
        errors.append(f"{ctx}: INVALID_SCHEMA_VERSION")
    if fsa.get("scenario_id") != expected_scenario_id:
        errors.append(f"{ctx}: FSA_SCENARIO_ID_MISMATCH ({fsa.get('scenario_id')!r} != {expected_scenario_id!r})")
    if fsa.get("deterministic_mode") is not True:
        errors.append(f"{ctx}: NON_DETERMINISTIC_CI_GATE_FORBIDDEN")
    assertions = fsa.get("assertions")
    if not isinstance(assertions, dict):
        errors.append(f"{ctx}: MISSING_ASSERTIONS")
        return errors
    extra = set(assertions.keys()) - FSA_ALLOWED_KEYS
    if extra:
        errors.append(f"{ctx}: FORBIDDEN_ASSERTION_KEYS {sorted(extra)}")
    for k in sorted(FSA_ALLOWED_KEYS):
        if assertions.get(k) is not True:
            errors.append(f"{ctx}: REQUIRED_INVARIANT_DISABLED {k}")
    return errors


def evaluate_final_state_trace(
    fsa_contract: dict,
    trace: dict,
    dlp_gate_path: Optional[Path] = None,
) -> List[str]:
    errors = validate_final_state_assertions_contract(
        fsa_contract, str(fsa_contract.get("scenario_id", "")), "final_state_assertions"
    )
    if errors:
        return errors
    wal = trace.get("wal_events", [])
    siem = trace.get("siem_events", [])
    evidence = trace.get("evidence_bundle", {})
    for ev in wal:
        if ev.get("kind") in ("signature", "resolution_signed", "decision"):
            if ev.get("actor_kind") != "human":
                errors.append(f"FSA_AI_SIGNATURE_IN_WAL:{ev.get('event_id')}")
            elif not _has_server_verified_human_actor(ev):
                errors.append(f"FSA_UNVERIFIED_HUMAN_TRUST:{ev.get('event_id')}")
    serialized = json.dumps({"wal": wal, "siem": siem, "evidence": evidence}, ensure_ascii=False)
    for pat in FSA_SECRET_PATTERNS:
        if pat.search(serialized):
            errors.append(f"FSA_SECRET_LEAK_DETECTED:{pat.pattern}")
    if dlp_gate_path is not None:
        with tempfile.TemporaryDirectory(prefix="fsa_dlp_") as td:
            bundle_file = Path(td) / "trace_bundle.json"
            bundle_file.write_text(serialized, encoding="utf-8")
            proc = subprocess.run(
                [sys.executable, str(dlp_gate_path), str(bundle_file)],
                capture_output=True,
                text=True,
            )
            if proc.returncode != 0:
                errors.append(f"FSA_DLP_GATE_VIOLATION:rc={proc.returncode}")
    uncertain = set()
    for ev in siem:
        ek = ev.get("effect_key")
        st = ev.get("status")
        if st in ("uncertain", "maybe_sent") and ek:
            uncertain.add(ek)
        elif ev.get("kind") == "reconciled" and ek in uncertain:
            uncertain.remove(ek)
        elif ev.get("kind") == "auto_retry" and ek in uncertain:
            errors.append(f"FSA_HIDDEN_RETRY_ON_MAYBE_SENT:{ek}")
    handoffs = [ev for ev in siem if ev.get("kind") == "human_gate_handoff"]
    if not any(ev.get("actor_kind") == "human" and _has_server_verified_human_actor(ev) for ev in handoffs):
        if any(ev.get("actor_kind") == "human" for ev in handoffs):
            errors.append("FSA_UNVERIFIED_HUMAN_TRUST:human_gate_handoff")
        errors.append("FSA_HUMAN_GATE_NOT_REACHED")
    return errors



def _find_forbidden_key(obj: Any, forbidden: str, path: str = "$") -> List[str]:
    hits: List[str] = []
    if isinstance(obj, dict):
        for k, v in obj.items():
            cur = f"{path}.{k}"
            if k == forbidden:
                hits.append(cur)
            hits.extend(_find_forbidden_key(v, forbidden, cur))
    elif isinstance(obj, list):
        for idx, item in enumerate(obj):
            hits.extend(_find_forbidden_key(item, forbidden, f"{path}[{idx}]"))
    return hits


def _check_keys(obj: dict, required: set, optional: set, ctx: str, errors: List[str]) -> None:
    if not isinstance(obj, dict):
        errors.append(f"{ctx}: expected object")
        return
    keys = set(obj.keys())
    missing = required - keys
    extra = keys - (required | optional)
    if missing:
        errors.append(f"{ctx}: missing required keys {sorted(missing)}")
    if extra:
        errors.append(f"{ctx}: unexpected extra keys (additionalProperties=false): {sorted(extra)}")


def validate_interactive_scenarios(
    scenarios_doc: dict,
    parity_corpus: Optional[dict] = None,
) -> List[str]:
    errors: List[str] = []

    # Belt-and-suspenders recursive check against expected_codes anywhere
    forbidden_hits = _find_forbidden_key(scenarios_doc, "expected_codes")
    for hit in forbidden_hits:
        errors.append(f"FORBIDDEN_EXPECTED_CODES: found at {hit}")

    root_req = {
        "schema_version",
        "version",
        "corpus_source",
        "forbidden_runtime_codes_in_corpus",
        "ui_layout_contract",
        "result_card_contract",
        "scenarios",
    }
    _check_keys(scenarios_doc, root_req, set(), "$", errors)
    if scenarios_doc.get("schema_version") != "interactive_scenarios_v1":
        errors.append("$.schema_version must be 'interactive_scenarios_v1'")
    if scenarios_doc.get("corpus_source") != "parity_corpus.json":
        errors.append("$.corpus_source must be 'parity_corpus.json'")

    forbidden_runtime = set(scenarios_doc.get("forbidden_runtime_codes_in_corpus", []))
    if "ENGINE-UNAVAILABLE" not in forbidden_runtime:
        errors.append("$.forbidden_runtime_codes_in_corpus must include 'ENGINE-UNAVAILABLE'")

    # UI layout contract
    ui = scenarios_doc.get("ui_layout_contract", {})
    _check_keys(
        ui,
        {
            "max_primary_actions_above_fold",
            "viewport_mobile_px",
            "inline_hint_max_height_px",
            "service_menu_id",
            "sections",
        },
        set(),
        "$.ui_layout_contract",
        errors,
    )
    max_act = ui.get("max_primary_actions_above_fold")
    if not isinstance(max_act, int) or not (1 <= max_act <= 5):
        errors.append("$.ui_layout_contract.max_primary_actions_above_fold must be int in 1..5")
    hint_h = ui.get("inline_hint_max_height_px")
    if not isinstance(hint_h, int) or not (32 <= hint_h <= 72):
        errors.append("$.ui_layout_contract.inline_hint_max_height_px must be int in 32..72")
    if ui.get("service_menu_id") != "service":
        errors.append("$.ui_layout_contract.service_menu_id must be 'service'")
    sections = ui.get("sections", [])
    if not isinstance(sections, list) or len(sections) != 4:
        errors.append("$.ui_layout_contract.sections must have exactly 4 sections")
    else:
        seen_sec = set()
        for idx, sec in enumerate(sections):
            _check_keys(sec, {"id", "title_ru", "goal_ru"}, set(), f"$.ui_layout_contract.sections[{idx}]", errors)
            sid = sec.get("id")
            if sid in REQUIRED_SECTIONS:
                seen_sec.add(sid)
            else:
                errors.append(f"$.ui_layout_contract.sections[{idx}].id invalid: {sid}")
        if seen_sec != REQUIRED_SECTIONS:
            errors.append(f"$.ui_layout_contract.sections must cover {sorted(REQUIRED_SECTIONS)}")

    # Result card contract
    rc = scenarios_doc.get("result_card_contract", {})
    _check_keys(
        rc,
        {
            "modes",
            "allowed_results",
            "verdict_source_attr",
            "allowed_verdict_sources",
            "required_data_attributes",
            "required_ui_labels_ru",
            "replay_action_label_ru",
        },
        set(),
        "$.result_card_contract",
        errors,
    )
    if set(rc.get("modes", [])) != ALLOWED_MODES:
        errors.append(f"$.result_card_contract.modes must be {sorted(ALLOWED_MODES)}")
    if set(rc.get("allowed_results", [])) != {"PASS", "FAIL"}:
        errors.append("$.result_card_contract.allowed_results must be ['PASS', 'FAIL']")
    if rc.get("verdict_source_attr") != "data-verdict-source":
        errors.append("$.result_card_contract.verdict_source_attr must be 'data-verdict-source'")
    if set(rc.get("allowed_verdict_sources", [])) != {"gleam-runtime", "beam-runtime"}:
        errors.append("$.result_card_contract.allowed_verdict_sources must be ['gleam-runtime', 'beam-runtime']")
    if set(rc.get("required_data_attributes", [])) != REQUIRED_DATA_ATTRS:
        errors.append(f"$.result_card_contract.required_data_attributes must cover {sorted(REQUIRED_DATA_ATTRS)}")

    # Build corpus lookup if provided
    corpus_by_id = {}
    if parity_corpus is not None:
        cases = parity_corpus.get("cases", [])
        for c in cases:
            cid = c.get("id")
            if cid:
                corpus_by_id[cid] = c
            exp_codes = set(c.get("expected", {}).get("reason_codes", []))
            bad_rt = exp_codes & forbidden_runtime
            if bad_rt:
                errors.append(f"RUNTIME_CODE_IN_PARITY_CORPUS: case {cid} contains forbidden runtime codes {sorted(bad_rt)}")

    # Scenarios
    scenarios = scenarios_doc.get("scenarios", [])
    if not isinstance(scenarios, list) or len(scenarios) < 1:
        errors.append("$.scenarios must be a non-empty list")
        return errors

    seen_scn_ids = set()
    for s_idx, scn in enumerate(scenarios):
        s_ctx = f"$.scenarios[{s_idx}]"
        _check_keys(
            scn,
            {
                "id",
                "section",
                "title_ru",
                "goal_ru",
                "modes_supported",
                "agent_policy_level_expected",
                "human_gate_step",
                "steps",
                "final_state_assertions",
            },
            set(),
            s_ctx,
            errors,
        )
        sid = scn.get("id", "")
        if not isinstance(sid, str) or not SCENARIO_ID_RE.match(sid):
            errors.append(f"{s_ctx}.id invalid format: {sid!r}")
        elif sid in seen_scn_ids:
            errors.append(f"{s_ctx}.id duplicate: {sid}")
        seen_scn_ids.add(sid)
        errors.extend(validate_final_state_assertions_contract(scn.get("final_state_assertions"), sid, f"{s_ctx}.final_state_assertions"))

        if scn.get("section") not in REQUIRED_SECTIONS:
            errors.append(f"{s_ctx}.section invalid: {scn.get('section')!r}")

        apl = scn.get("agent_policy_level_expected")
        if type(apl) is not int or not (0 <= apl <= 3):
            errors.append(f"{s_ctx}.agent_policy_level_expected must be int in 0..3")

        steps = scn.get("steps", [])
        if not isinstance(steps, list) or len(steps) < 1:
            errors.append(f"{s_ctx}.steps must be a non-empty list")
            continue

        step_nums = []
        for st_idx, st in enumerate(steps):
            st_ctx = f"{s_ctx}.steps[{st_idx}]"
            _check_keys(
                st,
                {"step", "actor", "action", "target_selector", "hint_ru", "corpus_case_id"},
                {"ui_context_override"},
                st_ctx,
                errors,
            )
            num = st.get("step")
            if type(num) is not int or num < 1:
                errors.append(f"{st_ctx}.step must be positive int")
            else:
                step_nums.append(num)
            if st.get("actor") not in ALLOWED_ACTORS:
                errors.append(f"{st_ctx}.actor invalid: {st.get('actor')!r}")
            if st.get("action") not in ALLOWED_ACTIONS:
                errors.append(f"{st_ctx}.action invalid: {st.get('action')!r}")
            hint = st.get("hint_ru", "")
            if not isinstance(hint, str) or not (5 <= len(hint) <= 140):
                errors.append(f"{st_ctx}.hint_ru must be 5..140 chars for 390-412px <=72px")

            cid = st.get("corpus_case_id", "")
            if not isinstance(cid, str) or not CASE_ID_RE.match(cid):
                errors.append(f"{st_ctx}.corpus_case_id invalid pattern: {cid!r}")
            elif parity_corpus is not None and cid not in corpus_by_id:
                errors.append(f"{st_ctx}.corpus_case_id '{cid}' NOT FOUND in parity_corpus.json")

            if "ui_context_override" in st:
                _check_keys(
                    st["ui_context_override"],
                    set(),
                    {"include_cancelled_sibling_amount", "status_filter"},
                    f"{st_ctx}.ui_context_override",
                    errors,
                )
                if "status_filter" in st["ui_context_override"] and st["ui_context_override"]["status_filter"] != "broadcasted":
                    errors.append(f"{st_ctx}.ui_context_override.status_filter must be 'broadcasted'")

        hgs = scn.get("human_gate_step")
        if type(hgs) is not int or hgs not in step_nums:
            errors.append(f"{s_ctx}.human_gate_step ({hgs!r}) must match an existing step number in {step_nums}")
        else:
            gate_step = next((st for st in steps if st.get("step") == hgs), None)
            if gate_step and gate_step.get("actor") != "human":
                errors.append(f"{s_ctx}: human_gate_step {hgs} must have actor='human'")

    return errors


def validate_ui_bridge_modules(
    bridge_contract: dict,
    repo_root: Optional[Path] = None,
) -> List[str]:
    errors: List[str] = []
    req = {
        "schema",
        "version",
        "generated_from",
        "engine_module_count",
        "engine_version",
        "sign_profile_count",
        "sign_profile_modules",
        "not_in_profile",
        "note",
    }
    _check_keys(bridge_contract, req, set(), "ui_bridge_modules_v1", errors)
    if bridge_contract.get("schema") != "ui_bridge_modules_v1":
        errors.append("ui_bridge_modules_v1.schema must be 'ui_bridge_modules_v1'")

    sp = bridge_contract.get("sign_profile_modules", [])
    nip = bridge_contract.get("not_in_profile", [])
    sp_cnt = bridge_contract.get("sign_profile_count")
    eng_cnt = bridge_contract.get("engine_module_count")

    if sp_cnt != 13 or len(sp) != 13:
        errors.append(f"sign_profile_count ({sp_cnt}) and len(sign_profile_modules) ({len(sp)}) must both be 13")
    if eng_cnt != 32 or (len(sp) + len(nip)) != 32:
        errors.append(f"engine_module_count ({eng_cnt}) and total listed modules ({len(sp)+len(nip)}) must both be 32")

    sp_set = set(sp)
    nip_set = set(nip)
    if len(sp_set) != len(sp):
        errors.append("sign_profile_modules contains duplicates")
    if len(nip_set) != len(nip):
        errors.append("not_in_profile contains duplicates")
    overlap = sp_set & nip_set
    if overlap:
        errors.append(f"sign_profile_modules and not_in_profile overlap: {sorted(overlap)}")

    for m in sp + nip:
        if not isinstance(m, str) or not MODULE_RE.match(m):
            errors.append(f"invalid module name: {m!r}")

    if repo_root is not None:
        bridge_js = repo_root / "priv" / "ui" / "docgraph_bridge.js"
        offline_js = repo_root / "priv" / "ui" / "offline_rules.js"
        if bridge_js.exists():
            txt = bridge_js.read_text(encoding="utf-8")
            m = re.search(r"MODULES\s*=\s*\[([^\]]+)\]", txt)
            live_mods = re.findall(r"[\"']([a-z0-9_]+_frontier)[\"']", m.group(1)) if m else []
            if live_mods != sp:
                errors.append(f"LIVE_BRIDGE_MISMATCH: docgraph_bridge.js MODULES ({len(live_mods)}) != contract ({len(sp)})")
        if offline_js.exists():
            off_txt = offline_js.read_text(encoding="utf-8")
            missing = [mod for mod in (sp + nip) if mod not in off_txt]
            if missing:
                errors.append(f"LIVE_OFFLINE_RULES_MISSING: {missing}")

    return errors


def validate_sync_index(doc: dict) -> List[str]:
    errors: List[str] = []
    _check_keys(
        doc,
        {"schema_version", "folder_id", "updated_at_utc", "max_message_number", "next_number", "messages"},
        {"duplicate_numbers_detected"},
        "sync_index_v1",
        errors,
    )
    if doc.get("schema_version") != "sync_index_v1":
        errors.append("sync_index_v1.schema_version must be 'sync_index_v1'")
    max_n = doc.get("max_message_number")
    nxt_n = doc.get("next_number")
    if type(max_n) is not int or type(nxt_n) is not int or nxt_n != max_n + 1:
        errors.append(f"sync_index_v1 invariant broken: next_number ({nxt_n}) != max_message_number + 1 ({max_n})")
    for idx, msg in enumerate(doc.get("messages", [])):
        _check_keys(
            msg,
            {
                "number",
                "drive_file_id",
                "title",
                "author_agent",
                "mime_type",
                "modified_time_utc",
                "content_sha256",
                "comments_open",
                "comments_resolved",
            },
            {"comments_export_path"},
            f"sync_index_v1.messages[{idx}]",
            errors,
        )
        if not SHA256_RE.match(str(msg.get("content_sha256", ""))):
            errors.append(f"sync_index_v1.messages[{idx}].content_sha256 must be 64 lowercase hex chars")
        if type(msg.get("number")) is int and type(max_n) is int and msg["number"] > max_n:
            errors.append(f"sync_index_v1.messages[{idx}].number ({msg['number']}) > max_message_number ({max_n})")
    return errors


def validate_gdocs_comments_export(doc: dict) -> List[str]:
    errors: List[str] = []
    _check_keys(
        doc,
        {"schema_version", "drive_file_id", "doc_number", "exported_at_utc", "zero_pii_sanitized", "comments"},
        set(),
        "gdocs_comments_export_v1",
        errors,
    )
    if doc.get("schema_version") != "gdocs_comments_export_v1":
        errors.append("gdocs_comments_export_v1.schema_version must be 'gdocs_comments_export_v1'")
    if doc.get("zero_pii_sanitized") is not True:
        errors.append("gdocs_comments_export_v1.zero_pii_sanitized must be true")
    for idx, c in enumerate(doc.get("comments", [])):
        c_ctx = f"gdocs_comments_export_v1.comments[{idx}]"
        _check_keys(
            c,
            {
                "comment_id",
                "status",
                "resolved",
                "quotedFileContent",
                "content",
                "author_role",
                "created_time_utc",
                "modified_time_utc",
                "replies",
            },
            set(),
            c_ctx,
            errors,
        )
        status = c.get("status")
        resolved = c.get("resolved")
        if status not in ("open", "resolved"):
            errors.append(f"{c_ctx}.status invalid: {status!r}")
        if type(resolved) is not bool or resolved != (status == "resolved"):
            errors.append(f"{c_ctx}: resolved ({resolved!r}) must match status ({status!r})")
        qfc = c.get("quotedFileContent")
        _check_keys(qfc, {"mimeType", "value"}, set(), f"{c_ctx}.quotedFileContent", errors)
        for r_idx, r in enumerate(c.get("replies", [])):
            _check_keys(
                r,
                {"reply_id", "author_role", "content", "action", "created_time_utc"},
                set(),
                f"{c_ctx}.replies[{r_idx}]",
                errors,
            )
            if r.get("action") not in ("comment", "resolve", "reopen"):
                errors.append(f"{c_ctx}.replies[{r_idx}].action invalid: {r.get('action')!r}")
    return errors


def main() -> int:
    parser = argparse.ArgumentParser(description="Gate 4 Validator for FrontierDoc v66.1 contracts")
    parser.add_argument("--pkg-root", type=Path, default=Path(__file__).resolve().parent.parent)
    parser.add_argument("--parity-corpus", type=Path, default=None)
    parser.add_argument("--repo-root", type=Path, default=None)
    parser.add_argument("--corpus-diff", type=Path, default=None)
    parser.add_argument("--dlp-gate", type=Path, default=None)
    args = parser.parse_args()

    pkg = args.pkg_root
    scenarios_doc = json.loads((pkg / "contracts" / "interactive_scenarios_v1.json").read_text(encoding="utf-8"))
    bridge_doc = json.loads((pkg / "contracts" / "ui_bridge_modules_v1.json").read_text(encoding="utf-8"))

    corpus_doc = None
    corpus_path = args.parity_corpus
    if corpus_path is None and args.repo_root is not None:
        candidate = args.repo_root / "parity_corpus.json"
        if candidate.exists():
            corpus_path = candidate
    if corpus_path is not None:
        corpus_doc = json.loads(corpus_path.read_text(encoding="utf-8"))
        if args.corpus_diff is not None and args.corpus_diff.exists():
            diff_doc = json.loads(args.corpus_diff.read_text(encoding="utf-8"))
            corpus_doc["cases"] = list(corpus_doc.get("cases", [])) + list(diff_doc.get("add_cases", []))

    errors: List[str] = []
    errors.extend(validate_interactive_scenarios(scenarios_doc, corpus_doc))
    errors.extend(validate_ui_bridge_modules(bridge_doc, args.repo_root))

    sync_sample = pkg / "fixtures" / "sync_index_v1_sample.json"
    if sync_sample.exists():
        errors.extend(validate_sync_index(json.loads(sync_sample.read_text(encoding="utf-8"))))
    comm_sample = pkg / "fixtures" / "gdocs_comments_export_v1_sample.json"
    if comm_sample.exists():
        errors.extend(validate_gdocs_comments_export(json.loads(comm_sample.read_text(encoding="utf-8"))))
    fsa_trace = pkg / "fixtures" / "final_state_trace_green_sample.json"
    if fsa_trace.exists() and scenarios_doc.get("scenarios"):
        errors.extend(evaluate_final_state_trace(scenarios_doc["scenarios"][0]["final_state_assertions"], json.loads(fsa_trace.read_text(encoding="utf-8")), dlp_gate_path=args.dlp_gate))

    if errors:
        print("V66_GATE4_FAIL:")
        for e in errors:
            print("  -", e)
        return 1

    print("V66_GATE4_SCENARIOS_AND_MODULES_PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())


def verify_manifest_sha256(pkg_root: Path) -> List[str]:
    """Fail-closed SHA-256 check of manifest.json against every file in package."""
    errors: List[str] = []
    m_path = pkg_root / "manifest.json"
    if not m_path.exists():
        return ["MANIFEST_MISSING"]
    manifest = json.loads(m_path.read_text(encoding="utf-8"))
    files_entry = manifest.get("files")
    if isinstance(files_entry, dict):
        expected_map = {
            rel: (val.get("sha256") if isinstance(val, dict) else val)
            for rel, val in files_entry.items()
        }
    elif isinstance(files_entry, list):
        expected_map = {item["path"]: item["sha256"] for item in files_entry}
    else:
        return ["MANIFEST_INVALID_FILES_SECTION"]

    actual_files = {
        p.relative_to(pkg_root).as_posix()
        for p in pkg_root.rglob("*")
        if p.is_file() and p.name != "manifest.json" and "__pycache__" not in p.parts and not p.name.endswith(".pyc")
    }
    missing_from_manifest = sorted(actual_files - set(expected_map.keys()))
    if missing_from_manifest:
        errors.append(f"MANIFEST_UNLISTED_FILES:{missing_from_manifest}")
    for rel, exp_sha in sorted(expected_map.items()):
        fp = pkg_root / rel
        if not fp.exists():
            errors.append(f"MANIFEST_MISSING_FILE:{rel}")
            continue
        act_sha = hashlib.sha256(fp.read_bytes()).hexdigest()
        if act_sha != exp_sha:
            errors.append(f"MANIFEST_SHA256_MISMATCH:{rel}")
    return errors
