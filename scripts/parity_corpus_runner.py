#!/usr/bin/env python3
"""Автономный раннер эталонного корпуса parity_corpus.json (FrontierDoc v54.4.0 / v55.0.0).

Назначение:
- проверяет целостность и Clean-Room схему parity_corpus.json (24 кейса);
- в режиме --mode self проверяет референсную реализацию предикатов LegalBaseline (PC-13..PC-24);
- в режиме --mode offline прогоняет кейсы A (PC-01..PC-08) через Node на priv/ui/offline_rules.js;
- в режиме --mode api прогоняет кейсы через HTTP API сервера (с поддержкой --token);
- строгий Fail-Closed (exit 0 только при 100% PASS, exit 1 при любом расхождении, без || echo).

Внешних зависимостей нет (только стандартная библиотека Python 3.11+ и опционально Node.js).
"""
from __future__ import annotations

import argparse
import json
import subprocess
import sys
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any


ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(Path(__file__).resolve().parent))
from ui_asset_resolver import ui_asset  # noqa: E402

DEFAULT_CORPUS_CANDIDATES = (
    ROOT / "parity_corpus.json",
)
DEFAULT_OFFLINE_RULES = ui_asset(ROOT, "priv/ui/offline_rules.js")


# ---------------------------------------------------------------------------
# Референсный вычислитель предикатов LegalBaselineInvariants (1-в-1 с Lean 4)
# ---------------------------------------------------------------------------

def eval_mchd_evidence(ev: dict[str, Any]) -> tuple[bool, str | None]:
    ev_type = ev.get("type")
    if ev_type == "unverifiedClaim":
        return False, "MCHD_EVIDENCE_UNVERIFIED"
    if ev_type == "cprrVerified":
        ttl = ev.get("ttl_sec", 0)
        sig_ok = ev.get("sig_ok", False)
        if isinstance(ttl, int) and not isinstance(ttl, bool) and ttl > 0 and sig_ok is True:
            return True, None
        return False, "MCHD_EVIDENCE_INVALID"
    return False, "MCHD_EVIDENCE_INVALID"


def eval_signature_allowed(inp: dict[str, Any]) -> tuple[bool, list[str]]:
    if inp.get("actor") != "human":
        return False, ["SIGNATORY_NOT_HUMAN"]
    if inp.get("mchd_revoked") is True:
        return False, ["ATK-06-KILL-SWITCH-CIRCUIT-BREAKER"]
    ok, code = eval_mchd_evidence(inp.get("mchd_evidence") or {})
    if not ok:
        return False, [code or "MCHD_EVIDENCE_INVALID"]
    return True, []


def eval_legal_baseline_case(case: dict[str, Any]) -> dict[str, Any]:
    pred = case.get("predicate")
    inp = case["input"]

    if pred == "SignatureAllowed":
        allowed, codes = eval_signature_allowed(inp)
        return {"allowed": allowed, "legal_effect": allowed and inp.get("event_kind") == "resolutionSigned", "reason_codes": codes}

    if pred == "AiMayEmit":
        allowed = inp.get("actor") == "aiAgent" and inp.get("event_kind") == "recommendationDrafted"
        return {
            "allowed": allowed,
            "legal_effect": False,
            "reason_codes": [] if allowed else ["AI_FORBIDDEN_RESOLUTION_EVENT"],
        }

    if pred == "ClosureAllowed":
        # Закрытие резолюции всегда проходит через человеческий гейт (E-LB-3):
        # корпус (PC-26) фиксирует это полем human_gate_required, а раннер его не
        # отдавал — кейс считался провальным при фактически верном вердикте.
        sig_ok, sig_codes = eval_signature_allowed(inp)
        if not sig_ok:
            return {"allowed": False, "human_gate_required": True, "reason_codes": sig_codes}
        if inp.get("event_kind") != "resolutionClosed":
            return {"allowed": False, "human_gate_required": True,
                    "reason_codes": ["INVALID_CLOSURE_EVENT"]}
        acc = inp.get("human_owner_acceptance") or {}
        if acc.get("type") == "signedByHumanOwner" and acc.get("owner_sig_present") is True and acc.get("detached_attestation_ok") is True:
            return {"allowed": True, "human_gate_required": True, "reason_codes": []}
        return {"allowed": False, "human_gate_required": True,
                "reason_codes": ["HUMAN_OWNER_ACCEPTANCE_MISSING"]}

    if pred == "PiiContourValid":
        raw_pii = inp.get("raw_pii_in_merkle", True)
        token_used = inp.get("pii_token_used", False)
        if raw_pii is not False or token_used is not True:
            return {"allowed": False, "reason_codes": ["ATK-08-FZ152-DATA-CONTOUR-MODEL-ROUTING"]}
        if inp.get("action") == "shred_pii_vault":
            epoch_before = int(inp.get("vault_epoch_id_before", 0))
            return {
                "allowed": True,
                "merkle_root_preserved": True,
                "active_pii_records_after": 0,
                "vault_epoch_id_after": epoch_before + 1,
                "reason_codes": [],
            }
        return {"allowed": True, "reason_codes": []}

    raise ValueError(f"Неизвестный предикат LegalBaseline: {pred!r}")


# ---------------------------------------------------------------------------
# Прогон офлайн-бандла priv/ui/offline_rules.js через Node.js (PC-01..PC-05)
# ---------------------------------------------------------------------------

def run_offline_js_cases(cases: list[dict[str, Any]], rules_path: Path) -> list[dict[str, Any]]:
    if not rules_path.is_file():
        return [{"id": "OFFLINE_JS_INIT", "status": "FAIL", "detail": f"Не найден файл {rules_path}"}]

    dispatch_cases = [
        c for c in cases
        if "js_offline" in c.get("targets", [])
        and "title" in c.get("input", {})
        and "amount_rub" in c.get("input", {})
    ]
    node_script = r"""
const fs = require('fs');
const vm = require('vm');
const [rulesPath, payloadJson] = process.argv.slice(1);
const cases = JSON.parse(payloadJson);
const sandbox = { window: {}, globalThis: {}, console };
sandbox.window = sandbox;
sandbox.globalThis = sandbox;
vm.createContext(sandbox);
vm.runInContext(fs.readFileSync(rulesPath, 'utf8'), sandbox, { filename: rulesPath });
const rules = sandbox.__frontierOfflineRules;
if (!rules || typeof rules.verify !== 'function') {
  console.error('__frontierOfflineRules.verify not found');
  process.exit(2);
}
const out = cases.map((c) => {
  const inp = c.input;
  const verdict = rules.verify({
    title: inp.title,
    body_text: inp.body_text || '',
    amount_sesterces: inp.amount_rub,
    role_id: inp.role_id,
    role_limit: inp.role_limit_rub
  });
  return { id: c.id, allowed: Boolean(verdict.allowed), reason_codes: verdict.reason_codes || [] };
});
console.log(JSON.stringify(out));
"""
    proc = subprocess.run(
        ["node", "-e", node_script, str(rules_path), json.dumps(dispatch_cases, ensure_ascii=False)],
        capture_output=True,
        text=True,
        timeout=30,
    )
    if proc.returncode != 0:
        return [{"id": "OFFLINE_JS_EXEC", "status": "FAIL", "detail": (proc.stderr or proc.stdout).strip()}]

    actual_by_id = {item["id"]: item for item in json.loads(proc.stdout)}
    results = []
    for c in dispatch_cases:
        exp = c["expected"]
        act = actual_by_id[c["id"]]
        codes_ok = all(code in act["reason_codes"] for code in exp.get("reason_codes", []))
        ok = act["allowed"] == exp["allowed"] and (exp["allowed"] or codes_ok)
        results.append({
            "id": c["id"],
            "target": "js_offline",
            "status": "PASS" if ok else "FAIL",
            "expected": exp,
            "actual": act,
        })
    return results


# ---------------------------------------------------------------------------
# Прогон против живого HTTP API (опционально --mode api|all)
# ---------------------------------------------------------------------------

def run_api_cases(cases: list[dict[str, Any]], base_url: str, token: str | None) -> list[dict[str, Any]]:
    dispatch_cases = [
        c for c in cases
        if "elixir_api" in c.get("targets", [])
        and "title" in c.get("input", {})
        and "amount_rub" in c.get("input", {})
    ]
    results = []
    for c in dispatch_cases:
        inp = c["input"]
        body = json.dumps({
            "title": inp["title"],
            "body_text": inp.get("body_text", ""),
            "amount_sesterces": inp["amount_rub"],
            "role_id": inp.get("role_id"),
            "actor_kind": inp.get("actor_kind", "human"),
        }).encode("utf-8")
        headers = {"Content-Type": "application/json"}
        if token:
            headers["Authorization"] = f"Bearer {token}"
        req = urllib.request.Request(f"{base_url.rstrip('/')}/api/dispatch", data=body, headers=headers, method="POST")
        try:
            with urllib.request.urlopen(req, timeout=10) as resp:
                payload = json.loads(resp.read().decode("utf-8"))
        except urllib.error.HTTPError as exc:
            raw = exc.read().decode("utf-8", errors="replace")
            try:
                payload = json.loads(raw)
            except Exception:
                payload = {"allowed": False, "http_status": exc.code, "reason_codes": [f"HTTP_{exc.code}"]}
        except Exception as exc:
            results.append({"id": c["id"], "target": "elixir_api", "status": "FAIL", "detail": str(exc)})
            continue

        exp = c["expected"]
        act_allowed = bool(payload.get("allowed", False))
        act_codes = payload.get("reason_codes", [])
        codes_ok = all(code in act_codes for code in exp.get("reason_codes", []))
        ok = act_allowed == exp["allowed"] and (exp["allowed"] or codes_ok)
        results.append({
            "id": c["id"],
            "target": "elixir_api",
            "status": "PASS" if ok else "FAIL",
            "expected": exp,
            "actual": {"allowed": act_allowed, "reason_codes": act_codes},
        })
    return results


# ---------------------------------------------------------------------------
# Валидация схемы корпуса и самопроверка LegalBaseline
# ---------------------------------------------------------------------------

def validate_corpus_schema(data: dict[str, Any]) -> list[dict[str, Any]]:
    cases = data.get("cases") or []
    ids = [c.get("id") for c in cases]
    summary = data.get("summary") or {}
    pos = sum(1 for c in cases if c.get("polarity") == "positive")
    neg = sum(1 for c in cases if c.get("polarity") == "negative")
    predicates = sorted({c.get("predicate") for c in cases if c.get("predicate")})

    checks = [
        ("SCHEMA_UNIQUE_IDS", len(ids) == len(set(ids)) and len(ids) >= 20, f"cases={len(ids)}"),
        ("SCHEMA_SUMMARY_MATCH", summary.get("total_cases") == len(cases) and summary.get("positive_cases") == pos and summary.get("negative_cases") == neg, f"pos={pos}, neg={neg}"),
        ("SCHEMA_CLEAN_ROOM", data.get("clean_room") is True, f"clean_room={data.get('clean_room')}"),
        ("SCHEMA_LB_PREDICATES", predicates == ["AiMayEmit", "ClosureAllowed", "PiiContourValid", "SignatureAllowed"], f"predicates={predicates}"),
    ]
    return [
        {"id": cid, "target": "schema", "status": "PASS" if ok else "FAIL", "detail": detail}
        for cid, ok, detail in checks
    ]


def run_legal_baseline_self_checks(cases: list[dict[str, Any]]) -> list[dict[str, Any]]:
    results = []
    for c in cases:
        if not c.get("predicate"):
            continue
        actual = eval_legal_baseline_case(c)
        expected = c["expected"]
        ok = all(actual.get(k) == v for k, v in expected.items())
        results.append({
            "id": c["id"],
            "target": "legal_baseline_ref",
            "predicate": c["predicate"],
            "status": "PASS" if ok else "FAIL",
            "expected": expected,
            "actual": actual,
        })
    return results


def resolve_corpus(path_arg: str | None) -> Path:
    if path_arg:
        return Path(path_arg)
    for cand in DEFAULT_CORPUS_CANDIDATES:
        if cand.is_file():
            return cand
    return DEFAULT_CORPUS_CANDIDATES[0]


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Раннер эталонного корпуса parity_corpus.json (FrontierDoc)")
    parser.add_argument("--corpus", default=None, help="Путь к parity_corpus.json")
    parser.add_argument("--mode", choices=["self", "offline", "api", "all"], default="self", help="Режим проверки")
    parser.add_argument("--offline-rules", default=str(DEFAULT_OFFLINE_RULES), help="Путь к priv/ui/offline_rules.js")
    parser.add_argument("--base-url", default="http://localhost:4000", help="URL сервера для --mode api|all")
    parser.add_argument("--token", default=None, help="Bearer-токен для --mode api|all")
    args = parser.parse_args(argv)

    corpus_path = resolve_corpus(args.corpus)
    if not corpus_path.is_file():
        print(json.dumps({"status": "PARITY_CORPUS_FAIL", "error": f"Корпус не найден: {corpus_path}"}, ensure_ascii=False))
        return 1

    data = json.loads(corpus_path.read_text(encoding="utf-8"))
    cases = data.get("cases", [])

    results: list[dict[str, Any]] = []
    results.extend(validate_corpus_schema(data))
    if args.mode in ("self", "all"):
        results.extend(run_legal_baseline_self_checks(cases))
    if args.mode in ("offline", "all"):
        results.extend(run_offline_js_cases(cases, Path(args.offline_rules)))
    if args.mode in ("api", "all"):
        results.extend(run_api_cases(cases, args.base_url, args.token))

    failed = [r for r in results if r["status"] != "PASS"]
    report = {
        "status": "PARITY_CORPUS_PASS" if not failed else "PARITY_CORPUS_FAIL",
        "mode": args.mode,
        "corpus": str(corpus_path),
        "total_checks": len(results),
        "passed": len(results) - len(failed),
        "failed": len(failed),
        "failures": failed,
    }
    print(json.dumps(report, ensure_ascii=False, indent=2))
    return 0 if not failed else 1


if __name__ == "__main__":
    sys.exit(main())
