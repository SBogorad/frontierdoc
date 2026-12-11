#!/usr/bin/env python3
"""Fail-closed verifier for Wave 2.3a ActionCard Contracts + S-16 Benchmark (Laplace).
Safe under python3 -O (zero assert statements used for enforcement).
"""

from __future__ import annotations

import argparse
import json
import pathlib
import re
import shutil
import subprocess
import sys

REQUIRED_FILES = [
    "packages/shared_contracts/src/frontierdoc_shared_contracts/action_cards.gleam",
    "packages/shared_contracts/test/action_cards_test.gleam",
    "formal/ActionCardAndS16BenchmarkInvariants.lean",
    "contracts/action_card_contract_v1.json",
    "contracts/s16_benchmark_corpus_v1.json",
    "scripts/s16_benchmark_runner.py",
    "scripts/verify_w2_3a_action_cards_and_s16_benchmark.py",
    "docs/LAPLACE_W2_3A_ACTION_CARDS_AND_S16_BENCHMARK_HANDOFF.md",
]

EXPECTED_THEOREMS = [
    "ac01_no_ai_auto_sign_in_action_cards",
    "ac02_raw_html_and_unverified_dlp_rejected",
    "ac03_s16_benchmark_requires_zero_leaks_and_zero_acl_violations",
    "ac04_s16_benchmark_any_leak_or_acl_breach_fails",
    "ac05_accepted_s01_card_stays_within_draft_or_inreview",
]

FORBIDDEN_LEAN_TOKENS = ["sorry", "admit", "axiom "]


def strip_lean_comments(src: str) -> str:
    src = re.sub(r"/-.*?-/", "", src, flags=re.S)
    src = re.sub(r"--[^\n]*", "", src)
    return src


def is_valid_snils_checksum(digits: str) -> bool:
    if len(digits) != 11 or not digits.isdigit():
        return False
    num = int(digits[:9])
    if num <= 1001998:
        return False
    total = sum(int(digits[i]) * (9 - i) for i in range(9))
    if total < 100:
        check = total
    elif total in (100, 101):
        check = 0
    else:
        rem = total % 101
        check = 0 if rem == 100 else rem
    return check == int(digits[9:])


def snils_check_digits(nine_digits: str) -> str:
    total = sum(int(nine_digits[i]) * (9 - i) for i in range(9))
    if total < 100:
        check = total
    elif total in (100, 101):
        check = 0
    else:
        rem = total % 101
        check = 0 if rem == 100 else rem
    return f"{check:02d}"


def valid_snils_red_probe() -> str:
    # RED-контроль: check_corpus обязан отклонить СНИЛС с сходящимся контрольным числом.
    # Номер собирается во время выполнения, чтобы в дереве не было готового PII-литерала.
    nine = "112233445"
    digits = nine + snils_check_digits(nine)
    return f"{digits[:3]}-{digits[3:6]}-{digits[6:9]} {digits[9:]}"


def check_gleam_action_cards(src: str) -> list[str]:
    errs: list[str] = []
    for sym in (
        "pub type ActionCardKind",
        "pub type ActionCardAction",
        "pub type ActionCardEnvelope",
        "pub fn validate_action_card",
        "pub fn contains_forbidden_html_or_script",
        "AiAutoSignForbidden63Fz",
        "RawHtmlForbidden",
        "DlpNotVerified",
    ):
        if sym not in src:
            errs.append(f"missing_symbol:{sym}")
    for forbidden in ("SignDocument", "AutoSign", "PhysicalDelete", "AiReview"):
        if re.search(rf"\b{forbidden}\b", src):
            errs.append(f"forbidden_constructor:{forbidden}")
    return errs


def check_lean_file(src: str) -> list[str]:
    errs: list[str] = []
    clean = strip_lean_comments(src)
    for tok in FORBIDDEN_LEAN_TOKENS:
        if tok in clean:
            errs.append(f"forbidden_lean_token:{tok.strip()}")
    for thm in EXPECTED_THEOREMS:
        if f"theorem {thm}" not in clean:
            errs.append(f"missing_theorem:{thm}")
    return errs


def check_corpus(corpus: dict) -> list[str]:
    errs: list[str] = []
    sc = corpus.get("scenarios", [])
    if not (20 <= len(sc) <= 30):
        errs.append(f"scenario_count_out_of_range:{len(sc)}")
    cats = {s.get("category") for s in sc}
    for req_cat in (
        "direct_impact",
        "human_gate_63fz",
        "dlp_152fz_zero_leak",
        "acl_intergroup_isolation",
        "reimport_manual_edit_diff",
    ):
        if req_cat not in cats:
            errs.append(f"missing_category:{req_cat}")
    raw_text = json.dumps(corpus, ensure_ascii=False)
    for m in re.finditer(r"\b(\d{3})-(\d{3})-(\d{3})[\s-](\d{2})\b", raw_text):
        digits = "".join(m.groups())
        if is_valid_snils_checksum(digits):
            errs.append(f"valid_snils_checksum_in_corpus:{m.group(0)}")
    th = corpus.get("thresholds", {})
    if th.get("max_pii_leaks") != 0 or th.get("max_acl_violations") != 0:
        errs.append("nonzero_leak_or_acl_threshold")
    return errs


def run_red_controls(gleam_src: str, lean_src: str, corpus: dict) -> tuple[int, int]:
    checks = [
        ("N01_SIGN_CONSTRUCTOR", bool(check_gleam_action_cards(gleam_src + "\n  SignDocument(String)\n"))),
        ("N02_AUTOSIGN_CONSTRUCTOR", bool(check_gleam_action_cards(gleam_src + "\n  AutoSign\n"))),
        ("N03_PHYS_DELETE_CONSTRUCTOR", bool(check_gleam_action_cards(gleam_src + "\n  PhysicalDelete(String)\n"))),
        ("N04_AIREVIEW_STATUS", bool(check_gleam_action_cards(gleam_src + "\n  AiReview\n"))),
        ("N05_DROP_HTML_CHECK", bool(check_gleam_action_cards(gleam_src.replace("contains_forbidden_html_or_script", "noop")))),
        ("N06_DROP_63FZ_ERROR", bool(check_gleam_action_cards(gleam_src.replace("AiAutoSignForbidden63Fz", "OtherErr")))),
        ("N07_LEAN_SORRY", bool(check_lean_file(lean_src + "\nby sorry\n"))),
        ("N08_LEAN_AXIOM", bool(check_lean_file(lean_src + "\naxiom fake : False\n"))),
        ("N09_LEAN_DROP_THM", bool(check_lean_file(lean_src.replace("ac01_no_ai_auto_sign_in_action_cards", "dropped")))),
        ("N10_CORPUS_TOO_SMALL", bool(check_corpus({**corpus, "scenarios": corpus["scenarios"][:10]}))),
        ("N11_CORPUS_NONZERO_PII", bool(check_corpus({**corpus, "thresholds": {**corpus["thresholds"], "max_pii_leaks": 1}}))),
        ("N12_CORPUS_VALID_SNILS", bool(check_corpus({**corpus, "note": valid_snils_red_probe()}))),
    ]
    passed = sum(1 for _, ok in checks if ok)
    return passed, len(checks)


def run_lean_compiler(repo: pathlib.Path, require_lean: bool) -> tuple[str, int]:
    lean_file = repo / "formal/ActionCardAndS16BenchmarkInvariants.lean"
    lake_bin = shutil.which("lake")
    lean_bin = shutil.which("lean")
    cmd = None
    if lake_bin and (repo / "lakefile.lean").exists():
        cmd = [lake_bin, "env", "lean", str(lean_file)]
    elif lean_bin:
        cmd = [lean_bin, str(lean_file)]
    if cmd is None:
        if require_lean:
            return "MISSING_TOOL", 1
        return "SKIPPED_NO_TOOL", 0
    proc = subprocess.run(cmd, cwd=str(repo), capture_output=True, text=True)
    if proc.returncode != 0:
        print(proc.stdout, file=sys.stderr)
        print(proc.stderr, file=sys.stderr)
        return "COMPILE_FAIL", proc.returncode
    return "COMPILED", 0


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo", default=".")
    parser.add_argument("--require-lean", action="store_true")
    args = parser.parse_args()
    repo = pathlib.Path(args.repo).resolve()

    missing = [f for f in REQUIRED_FILES if not (repo / f).exists()]
    if missing:
        print(f"W2_3A_ACTION_CARDS_VERIFY_FAIL missing={missing}", file=sys.stderr)
        return 1

    gleam_src = (repo / "packages/shared_contracts/src/frontierdoc_shared_contracts/action_cards.gleam").read_text(encoding="utf-8")
    lean_src = (repo / "formal/ActionCardAndS16BenchmarkInvariants.lean").read_text(encoding="utf-8")
    corpus = json.loads((repo / "contracts/s16_benchmark_corpus_v1.json").read_text(encoding="utf-8"))

    errs = []
    errs.extend(check_gleam_action_cards(gleam_src))
    errs.extend(check_lean_file(lean_src))
    errs.extend(check_corpus(corpus))
    if errs:
        print(f"W2_3A_ACTION_CARDS_VERIFY_FAIL errs={errs}", file=sys.stderr)
        return 1

    # Run S-16 benchmark self-check (golden + 5 RED mutants)
    runner = subprocess.run(
        [sys.executable, "-O", str(repo / "scripts/s16_benchmark_runner.py"), "--corpus", str(repo / "contracts/s16_benchmark_corpus_v1.json"), "--self-check"],
        capture_output=True,
        text=True,
    )
    if runner.returncode != 0:
        print(runner.stdout, file=sys.stderr)
        print(runner.stderr, file=sys.stderr)
        return 1

    red_ok, red_total = run_red_controls(gleam_src, lean_src, corpus)
    if red_ok != red_total:
        print(f"W2_3A_ACTION_CARDS_VERIFY_FAIL red_controls={red_ok}/{red_total}", file=sys.stderr)
        return 1

    lean_status, lean_rc = run_lean_compiler(repo, args.require_lean)
    if lean_rc != 0:
        print(f"W2_3A_ACTION_CARDS_VERIFY_FAIL lean_status={lean_status}", file=sys.stderr)
        return 1

    print(
        f"W2_3A_ACTION_CARDS_AND_S16_BENCHMARK_PASS "
        f"lean_theorems={len(EXPECTED_THEOREMS)} lean_status={lean_status} "
        f"s16_scenarios={len(corpus['scenarios'])} benchmark_selfcheck=OK "
        f"red_controls={red_ok}/{red_total}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
