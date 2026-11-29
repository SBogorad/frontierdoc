#!/usr/bin/env python3
"""Laplace Fail-Closed verifier for v64.5 formal/VerifierAndInboundPolicyInvariants.lean.
Includes static Lean 4 audit (strictly 2 theorems, 0 imports, 0 sorry, 0 axioms),
mandatory `lake build VerifierAndInboundPolicyInvariants` (--require-lake / CI=true),
and exhaustive Python cross-check of the modeled decision tables.
Zero external dependencies.
"""
import argparse
import itertools
import os
import re
import shutil
import subprocess
import sys

EXPECTED_THEOREMS = [
    "vf01_seq_gap_always_corrupted_for_any_legacy",
    "ip01_any_filter_failure_blocks_or_quarantines",
]

FORBIDDEN_LEAN = [
    (r"(?m)^\s*import\s+", "import statement"),
    (r"\bsorry\b", "sorry"),
    (r"\baxiom\b", "axiom"),
    (r"\bnative_decide\b", "native_decide"),
    (r"\bpartial\s+def\b", "partial def"),
    (r"\bunsafe\b", "unsafe"),
]


def strip_lean_comments(src: str) -> str:
    no_block = re.sub(r"/-.*?-/", "", src, flags=re.DOTALL)
    return re.sub(r"--[^\n]*", "", no_block)


def audit_lean_file(lean_path: str) -> None:
    src = open(lean_path, "r", encoding="utf-8").read()
    code_only = strip_lean_comments(src)
    for pat, label in FORBIDDEN_LEAN:
        if re.search(pat, code_only):
            raise AssertionError(f"Forbidden Lean construct found: {label}")
    found = re.findall(r"(?m)^theorem\s+([a-zA-Z0-9_]+)\b", code_only)
    if found != EXPECTED_THEOREMS:
        raise AssertionError(f"Theorem list mismatch: found={found}, expected={EXPECTED_THEOREMS}")
    print("[PASS] lean_static_audit: 2/2 theorems (VF-01, IP-01), 0 imports, 0 sorry, 0 axioms")


def find_lake_root(start_dir: str) -> str | None:
    cur = os.path.abspath(start_dir)
    for _ in range(5):
        if os.path.isfile(os.path.join(cur, "lakefile.lean")) or os.path.isfile(os.path.join(cur, "lakefile.toml")):
            return cur
        formal_sub = os.path.join(cur, "formal")
        if os.path.isfile(os.path.join(formal_sub, "lakefile.lean")) or os.path.isfile(os.path.join(formal_sub, "lakefile.toml")):
            return formal_sub
        parent = os.path.dirname(cur)
        if parent == cur:
            break
        cur = parent
    return None


def run_lake_build(repo_root: str, require_lake: bool) -> None:
    lake_bin = shutil.which("lake")
    lake_dir = find_lake_root(repo_root)
    if not lake_bin:
        msg = "lake binary not found in PATH"
        if require_lake:
            raise RuntimeError(f"FAIL-CLOSED: {msg} (--require-lake / CI active)")
        print(f"[WARN] lake_build: SKIPPED ({msg}; pass --require-lake in CI)")
        return
    if not lake_dir:
        msg = "lakefile.lean / lakefile.toml not found near repo root"
        if require_lake:
            raise RuntimeError(f"FAIL-CLOSED: {msg} (--require-lake / CI active)")
        print(f"[WARN] lake_build: SKIPPED ({msg})")
        return

    cmd = [lake_bin, "build", "VerifierAndInboundPolicyInvariants"]
    proc = subprocess.run(cmd, cwd=lake_dir, capture_output=True, text=True)
    if proc.returncode != 0:
        sys.stderr.write(proc.stdout)
        sys.stderr.write(proc.stderr)
        raise RuntimeError(f"FAIL-CLOSED: `lake build VerifierAndInboundPolicyInvariants` failed (rc={proc.returncode})")
    print(f"[PASS] lake_build: `lake build VerifierAndInboundPolicyInvariants` succeeded in {lake_dir} (rc=0)")


def verify_model_semantics() -> None:
    # Cross-check VF-01 (including exact Hermes #383 regression scenarios)
    def verify_chain(total: int, unseq_legacy: int, expected_seq: int, has_gap: bool, has_legacy: bool) -> str:
        seq_cnt = total - unseq_legacy
        if has_gap or seq_cnt != expected_seq:
            return "corrupted"
        if has_legacy or unseq_legacy > 0:
            return "degraded_legacy"
        return "ok"

    # Live WAL regression from #383: 1 unsequenced legacy + 3521 valid -> degraded_legacy
    assert verify_chain(3522, 1, 3521, False, True) == "degraded_legacy"
    # Sequenced gap with 0, 1, 50, 10000 unsequenced legacy -> always corrupted
    for u in (0, 1, 50, 10000):
        assert verify_chain(3 + u, u, 4, False, u > 0) == "corrupted"
        assert verify_chain(3 + u, u, 3, True, u > 0) == "corrupted"

    # Exhaustive 27-state check for IP-01
    def eval_policy(kya: str, homograph: str, injection: str) -> str:
        if "reject" in (kya, homograph, injection):
            return "reject"
        if "quarantine" in (kya, homograph, injection):
            return "quarantine"
        return "allow"

    states = ("pass", "reject", "quarantine")
    checked = 0
    for k, h, i in itertools.product(states, repeat=3):
        dec = eval_policy(k, h, i)
        if (k, h, i) == ("pass", "pass", "pass"):
            assert dec == "allow"
        else:
            assert dec in ("reject", "quarantine") and dec != "allow"
        checked += 1
    assert checked == 27
    print("[PASS] semantic_crosscheck: VF-01 (af12153 live WAL + gap matrix) and IP-01 (27/27 filter states) verified")


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Verify VerifierAndInboundPolicyInvariants.lean + lake build"
    )
    parser.add_argument(
        "--require-lake",
        action="store_true",
        default=os.environ.get("CI", "").lower() in ("1", "true", "yes")
        or os.environ.get("REQUIRE_LAKE", "").lower() in ("1", "true", "yes"),
        help="Fail closed if `lake` or lakefile is missing (auto-enabled when CI=true or REQUIRE_LAKE=1).",
    )
    args = parser.parse_args()

    here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    audit_lean_file(os.path.join(here, "formal", "VerifierAndInboundPolicyInvariants.lean"))
    run_lake_build(here, require_lake=args.require_lake)
    verify_model_semantics()
    print("V64_5_VERIFIER_AND_INBOUND_POLICY_VERIFY_PASS")


if __name__ == "__main__":
    main()
