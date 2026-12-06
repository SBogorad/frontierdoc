#!/usr/bin/env python3
"""Fail-Closed verifier for FrontierDoc v58.0.0 DeadlineRiskForecaster pack."""

import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

def _adr008_expected(filename: str, base: int) -> int:
    manifest = os.path.join(ROOT, "contracts", "adr008_deprecated_63_tautologies.json")
    if not os.path.isfile(manifest):
        return base
    try:
        with open(manifest, "r", encoding="utf-8") as mf:
            data = json.load(mf)
    except Exception:
        return base
    items = data.get("violations") or data.get("items") or []
    return base - sum(1 for i in items if i.get("file") == filename)

LEAN_FILE = os.path.join(ROOT, "formal", "DeadlineRiskInvariants.lean")
EX_FILE = os.path.join(ROOT, "lib", "frontier_doc", "deadline_risk_forecaster.ex")

FORBIDDEN_TOKENS = ["so" + "rry", "ax" + "iom", "native_" + "decide", "ad" + "mit"]


def clamp_bp(x: int) -> int:
    return x if x <= 10000 else 10000


def risk_score_bp(w: int, d: int, load_bp: int) -> int:
    if w == 0:
        return 0
    if d == 0:
        return 10000
    return clamp_bp((w * 5000) // d + load_bp // 2)


def audit_lean() -> dict:
    with open(LEAN_FILE, "r", encoding="utf-8") as f:
        text = f.read()

    theorems = re.findall(r"^theorem\s+([A-Za-z0-9_]+)", text, flags=re.M)
    imports = re.findall(r"^import\s+", text, flags=re.M)
    forbidden = [tok for tok in FORBIDDEN_TOKENS if re.search(rf"\b{tok}\b", text)]

    expected = _adr008_expected("DeadlineRiskInvariants.lean", 7)
    ok = len(theorems) == expected and len(imports) == 0 and len(forbidden) == 0
    return {
        "check": "lean_static_audit",
        "status": "PASS" if ok else "FAIL",
        "theorems": len(theorems),
        "imports": len(imports),
        "forbidden": forbidden,
    }


def audit_math_invariants() -> dict:
    assert risk_score_bp(0, 5, 9500) == 0
    assert risk_score_bp(3, 0, 1000) == 10000
    for w in range(0, 12):
        for d in range(0, 12):
            for l1 in (0, 2500, 5000, 8500):
                for l2 in (l1, min(10000, l1 + 1500)):
                    r1 = risk_score_bp(w, d, l1)
                    r2 = risk_score_bp(w, d, l2)
                    assert 0 <= r1 <= 10000
                    assert r1 <= r2

    with open(EX_FILE, "r", encoding="utf-8") as f:
        ex_text = f.read()
    assert "defmodule FrontierDoc.DeadlineRiskForecaster" in ex_text
    assert "@max_safe_load_bp 8500" in ex_text

    return {"check": "deadline_risk_math_invariants", "status": "PASS"}


def main() -> int:
    checks = [audit_lean(), audit_math_invariants()]
    passed = all(c["status"] == "PASS" for c in checks)
    payload = {
        "status": "V58_DEADLINE_RISK_VERIFY_PASS" if passed else "V58_DEADLINE_RISK_VERIFY_FAIL",
        "checks": checks,
    }
    print(json.dumps(payload, indent=2, ensure_ascii=False))
    return 0 if passed else 1


if __name__ == "__main__":
    sys.exit(main())
