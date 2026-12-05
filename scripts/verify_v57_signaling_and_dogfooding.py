#!/usr/bin/env python3
"""Автономная проверка пакета Dogfooding + WebRTC Signaling (v57.0.0, агент «Лаплас»)."""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

def _adr008_expected(filename: str, base: int) -> int:
    manifest = ROOT / "contracts" / "adr008_deprecated_63_tautologies.json"
    if not manifest.is_file():
        return base
    try:
        data = json.loads(manifest.read_text(encoding="utf-8"))
    except Exception:
        return base
    items = data.get("violations") or data.get("items") or []
    return base - sum(1 for i in items if i.get("file") == filename)



def check_lean() -> dict:
    p = ROOT / "formal" / "SignalingAndDogfoodingInvariants.lean"
    text = p.read_text(encoding="utf-8")
    theorems = re.findall(r"^theorem\s+([a-zA-Z0-9_]+)", text, re.M)
    forbidden = re.findall(r"\b(sorry|axiom|native_decide|admit)\b", text)
    imports = re.findall(r"^import\s+", text, re.M)
    expected = _adr008_expected("SignalingAndDogfoodingInvariants.lean", 7)
    ok = len(theorems) == expected and len(forbidden) == 0 and len(imports) == 0
    return {
        "check": "lean_static_audit",
        "status": "PASS" if ok else "FAIL",
        "theorems": len(theorems),
        "forbidden": forbidden,
        "imports": len(imports),
    }


def check_v57_trust_guard_wiring() -> dict:
    hub = (ROOT / "lib" / "frontier_doc" / "dogfooding_hub.ex").read_text(encoding="utf-8")
    sig = (ROOT / "lib" / "frontier_doc" / "webrtc_signaling.ex").read_text(encoding="utf-8")
    checks = {
        "hub_uses_build_comment_record": "V57TrustGuard.build_comment_record(" in hub,
        "hub_uses_sanitize_diagnostics": "V57TrustGuard.sanitize_diagnostics(" in hub,
        "sig_uses_verify_sdp_envelope": "V57TrustGuard.verify_sdp_envelope(" in sig,
        "sig_uses_safety_code": "V57TrustGuard.safety_code(" in sig,
        "sig_uses_security_badge": "V57TrustGuard.transport_security_badge(" in sig,
    }
    return {
        "check": "v57_trust_guard_contract_wiring",
        "status": "PASS" if all(checks.values()) else "FAIL",
        "details": checks,
    }


def main() -> int:
    results = [check_lean(), check_v57_trust_guard_wiring()]
    failed = [r for r in results if r["status"] != "PASS"]
    out = {
        "status": "V57_LAPLACE_VERIFY_PASS" if not failed else "V57_LAPLACE_VERIFY_FAIL",
        "checks": results,
    }
    print(json.dumps(out, ensure_ascii=False, indent=2))
    return 0 if not failed else 1


if __name__ == "__main__":
    sys.exit(main())
