#!/usr/bin/env python3
"""RED self-test for the release finalizer's attestation gate.

The historical bug (Oma №593) was a fail-open wrapper:

    if python3 scripts/build_attestation.py --help >/dev/null 2>&1; then
        python3 scripts/verify_attestation.py
    fi

A broken helper silently skipped verification before signing a ZIP. This test
checks that scripts/release_artifact_finalize.sh calls verify_attestation.py
unconditionally, before the ZIP build, without `|| true` / stderr suppression,
and that the release profile requires an expected parent hash. It then runs
four RED mutations through the same detector to prove it is not vacuous.

    python3 scripts/test_release_attestation_gate.py
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RELEASE = ROOT / "scripts" / "release_artifact_finalize.sh"

CALL_RE = re.compile(r"^[ \t]*(?:exec[ \t]+)?python3(?:[ \t]+-O)?[ \t]+scripts/verify_attestation\.py\b", re.M)
SUPPRESSIONS = ("|| true", "|| :", "2>/dev/null", ">/dev/null 2>&1")
CONDITION_PREFIXES = ("if ", "while ", "until ", "elif ")


def gate_is_unconditional(text: str) -> bool:
    """True only for a plain, early, non-suppressed verify_attestation call."""
    if "if python3 scripts/build_attestation.py --help" in text:
        return False
    build_at = text.find("python3 scripts/build_release_zip.py")
    if build_at < 0:
        build_at = text.find("python3 -O scripts/build_release_zip.py")
    if build_at < 0:
        return False
    lines = text.splitlines()
    for i, line in enumerate(lines):
        if not CALL_RE.search(line):
            continue
        if any(token in line for token in SUPPRESSIONS):
            continue
        prev = next((x.strip() for x in reversed(lines[:i]) if x.strip()), "")
        if prev.startswith(CONDITION_PREFIXES) or prev.endswith("&&") or prev.endswith("||"):
            continue
        if text.find(line) > build_at:
            continue
        return True
    return False


def parent_is_fail_closed(text: str) -> bool:
    return (
        "FRONTIERDOC_RELEASE_PROFILE" in text
        and "FRONTIERDOC_EXPECTED_PARENT_SHA256" in text
        and "--expected-parent-sha256" in text
    )


def self_test() -> int:
    if not RELEASE.is_file():
        print(f"RELEASE_ATT_GATE_FAIL: no such file: {RELEASE}")
        return 1
    original = RELEASE.read_text(encoding="utf-8")

    call_lines = [ln for ln in original.splitlines() if CALL_RE.search(ln)]
    if not call_lines:
        print("RELEASE_ATT_GATE_FAIL: verify_attestation.py is never called")
        return 1
    gate_line = next(ln for ln in call_lines if "scripts/build_release_zip.py" not in ln)

    checks: list[tuple[str, bool]] = [
        ("G0_UNCONDITIONAL_GATE", gate_is_unconditional(original)),
        ("G1_PARENT_HASH_FAIL_CLOSED", parent_is_fail_closed(original)),
        ("G2_ZIP_ATTESTATION_PRESENT", "--zip \"$OUT\"" in original and "scripts/verify_attestation.py --zip" in original),
    ]

    # RED mutations of the exact historical fail-open pattern.
    m_no_call = original.replace(gate_line, "# gate removed")
    checks.append(("R1_REMOVED_GATE_IS_RED", not gate_is_unconditional(m_no_call)))

    m_conditional = original.replace(
        gate_line,
        "if python3 scripts/build_attestation.py --help >/dev/null 2>&1; then\n"
        "  python3 scripts/verify_attestation.py\n"
        "fi",
    )
    checks.append(("R2_OPTIONAL_GATE_IS_RED", not gate_is_unconditional(m_conditional)))

    m_true = original.replace(gate_line, gate_line + " || true")
    checks.append(("R3_OR_TRUE_GATE_IS_RED", not gate_is_unconditional(m_true)))

    m_late = original.replace(gate_line + "\n", "", 1)
    build_line = "python3 -O scripts/build_release_zip.py \"${ARGS[@]}\""
    late = m_late.replace(build_line, build_line + "\n" + gate_line, 1)
    checks.append(("R4_GATE_AFTER_ZIP_IS_RED", not gate_is_unconditional(late)))

    ok = sum(1 for _, good in checks if good)
    for name, good in checks:
        print(f"  [{'OK' if good else 'FAIL'}] {name}")
    if ok == len(checks):
        print(f"RELEASE_ATT_GATE_SELFTEST_PASS {ok}/{len(checks)}")
        return 0
    print(f"RELEASE_ATT_GATE_SELFTEST_FAIL {ok}/{len(checks)}")
    return 1


if __name__ == "__main__":
    sys.exit(self_test())
