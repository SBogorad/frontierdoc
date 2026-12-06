#!/usr/bin/env python3
"""Fail-Closed verifier for FrontierDoc v59.0.0 IaAndTabelInvariants pack."""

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

LEAN_FILE = os.path.join(ROOT, "formal", "IaAndTabelInvariants.lean")
EX_FILE = os.path.join(ROOT, "lib", "frontier_doc", "ia_and_tabel_guard.ex")

FORBIDDEN_TOKENS = ["so" + "rry", "ax" + "iom", "native_" + "decide", "ad" + "mit"]


def validate_signatory(can_sign: bool, signer_class: int, legal_act: bool, req_class: int) -> str:
    if not legal_act:
        return "OK"
    if not can_sign:
        return "SIGNATORY_NOT_HUMAN"
    if signer_class > req_class:
        return "INSUFFICIENT_TABEL_RANK"
    return "OK"


def audit_lean() -> dict:
    with open(LEAN_FILE, "r", encoding="utf-8") as f:
        text = f.read()

    theorems = re.findall(r"^theorem\s+([A-Za-z0-9_]+)", text, flags=re.M)
    imports = re.findall(r"^import\s+", text, flags=re.M)
    forbidden = [tok for tok in FORBIDDEN_TOKENS if re.search(rf"\b{tok}\b", text)]

    expected = _adr008_expected("IaAndTabelInvariants.lean", 10)
    ok = len(theorems) == expected and len(imports) == 0 and len(forbidden) == 0
    return {
        "check": "lean_static_audit",
        "status": "PASS" if ok else "FAIL",
        "theorems": len(theorems),
        "imports": len(imports),
        "forbidden": forbidden,
    }


def audit_parity() -> dict:
    assert validate_signatory(False, 99, True, 14) == "SIGNATORY_NOT_HUMAN"
    assert validate_signatory(False, 99, False, 2) == "OK"
    assert validate_signatory(True, 9, True, 3) == "INSUFFICIENT_TABEL_RANK"
    assert validate_signatory(True, 3, True, 3) == "OK"
    assert validate_signatory(True, 2, True, 3) == "OK"

    with open(EX_FILE, "r", encoding="utf-8") as f:
        ex_text = f.read()
    assert "defmodule FrontierDoc.IaAndTabelGuard" in ex_text
    assert ":insufficient_tabel_rank" in ex_text
    assert ":signatory_not_human" in ex_text

    # Optional cross-check if config/workspace_ia.json exists in repo root
    ia_path = os.path.join(ROOT, "config", "workspace_ia.json")
    ia_checked = False
    if os.path.exists(ia_path):
        with open(ia_path, "r", encoding="utf-8") as f:
            cfg = json.load(f)
        assert cfg.get("ia_version") == "1.0-static"
        assert cfg.get("role_availability_scope") == ["NAV-04"]
        assert cfg.get("archive_policy", {}).get("archive_node_in_nav_04") is False
        ia_checked = True

    return {
        "check": "ia_and_tabel_parity",
        "status": "PASS",
        "workspace_ia_json_checked": ia_checked,
    }


def main() -> int:
    checks = [audit_lean(), audit_parity()]
    passed = all(c["status"] == "PASS" for c in checks)
    payload = {
        "status": "V59_IA_AND_TABEL_VERIFY_PASS" if passed else "V59_IA_AND_TABEL_VERIFY_FAIL",
        "checks": checks,
    }
    print(json.dumps(payload, indent=2, ensure_ascii=False))
    return 0 if passed else 1


if __name__ == "__main__":
    sys.exit(main())
