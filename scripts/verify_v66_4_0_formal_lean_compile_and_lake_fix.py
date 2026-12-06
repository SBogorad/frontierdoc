#!/usr/bin/env python3
"""Master verifier for frontierdoc_laplace_v66_4_0_formal_lean_compile_and_lake_fix (v1.0.0)."""
from __future__ import annotations

import hashlib
import json
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FORBIDDEN = [r"(?m)^\s*import\s+", r"\bsorry\b", r"\baxiom\b", r"\bnative_decide\b", r"\badmit\b"]


def strip_comments(src: str) -> str:
    return re.sub(r"--[^\n]*", "", re.sub(r"/-.*?-/", "", src, flags=re.DOTALL))


def check_manifest() -> int:
    mpath = ROOT / "manifest.json"
    if not mpath.is_file():
        return 0
    m = json.loads(mpath.read_text(encoding="utf-8"))
    assert m["schema_version"] == "frontierdoc_pkg_manifest_v1"
    for entry in m["files"]:
        rel = entry["path"]
        assert not rel.startswith("src/"), f"ADR-001 violation: {rel}"
        p = ROOT / rel
        assert p.is_file(), f"Missing file: {rel}"
        assert hashlib.sha256(p.read_bytes()).hexdigest() == entry["sha256"], f"SHA mismatch: {rel}"
    return len(m["files"])


def audit_lean_file(rel: str, expected_count: int) -> int:
    p = ROOT / rel
    raw = p.read_text(encoding="utf-8")
    code = strip_comments(raw)
    for pat in FORBIDDEN:
        assert not re.search(pat, code), f"Forbidden construct {pat} in {rel}"
    theorems = re.findall(r"(?m)^theorem\s+([A-Za-z0-9_]+)\b", code)
    assert len(theorems) == expected_count, f"{rel}: expected {expected_count} theorems, found {len(theorems)}"
    return len(theorems)


def main() -> int:
    n_manifest = check_manifest()
    n_core = audit_lean_file("formal/FrontierDocInvariants.lean", 33)
    n_agent = audit_lean_file("formal/AgentSafetyAndFallbackInvariants.lean", 5)

    # Run proactive anti-false-green gate self-test + repo check
    gate = ROOT / "scripts/verify_lake_all_targets_not_empty.py"
    subprocess.run([sys.executable, str(gate), "--self-test"], check=True)
    subprocess.run([sys.executable, str(gate)], check=True)

    # If `lean` is available on host, directly compile both fixed files!
    lean_bin = shutil.which("lean")
    live_lean = False
    if lean_bin:
        for rel in ("formal/FrontierDocInvariants.lean", "formal/AgentSafetyAndFallbackInvariants.lean"):
            proc = subprocess.run([lean_bin, str(ROOT / rel)], capture_output=True, text=True)
            if proc.returncode != 0:
                print(f"LIVE LEAN FAIL ({rel}):\n{proc.stdout}\n{proc.stderr}", file=sys.stderr)
                return 1
        live_lean = True

    print(
        f"V66_4_0_FORMAL_LEAN_COMPILE_AND_LAKE_FIX_PASS manifest_files={n_manifest} "
        f"core_theorems={n_core}/33 agent_theorems={n_agent}/5 live_lean={live_lean}"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
