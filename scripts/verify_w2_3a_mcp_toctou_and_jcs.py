#!/usr/bin/env python3
"""Fail-closed verifier for Wave 2.3a MCP Gateway, TOCTOU Signoff & RFC 8785 JCS (Laplace).
Aegis Directive 2026-12-11 Section 2. Safe under python3 -O.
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
    "packages/shared_contracts/src/frontierdoc_shared_contracts/external_agent.gleam",
    "packages/shared_contracts/src/frontierdoc_shared_contracts/canonical_jcs.gleam",
    "packages/shared_contracts/test/external_agent_test.gleam",
    "packages/shared_contracts/test/canonical_jcs_test.gleam",
    "formal/ExternalAgentMcpToctouAndJcsInvariants.lean",
    "contracts/mcp_tools_manifest_v1.json",
    "scripts/verify_w2_3a_mcp_toctou_and_jcs.py",
    "docs/LAPLACE_W2_3A_MCP_TOCTOU_JCS_R1_HANDOFF.md",
]

EXPECTED_THEOREMS = [
    "mcp01_epoch_mismatch_or_revoked_invalidates_token",
    "mcp02_external_agent_never_signs_or_deletes",
    "mcp03_external_agent_requires_strict_tokenized_dlp_and_delegation",
    "mcp04_human_signoff_handoff_requires_one_time_and_bounded_ttl",
    "mcp05_toctou_diff_or_revision_mismatch_rejects_signoff",
    "mcp06_jcs_canonical_pair_swap_invariant",
    "mcp07_crdt_merkle_commit_requires_canonical_jcs_and_dlp",
]

FORBIDDEN_LEAN_TOKENS = ["sorry", "admit", "axiom "]


def strip_lean_comments(src: str) -> str:
    src = re.sub(r"/-.*?-/", "", src, flags=re.S)
    src = re.sub(r"--[^\n]*", "", src)
    return src


def check_external_agent_gleam(src: str) -> list[str]:
    errs: list[str] = []
    for sym in (
        "pub type ExternalAgentScope",
        "StrictTokenized152Fz",
        "membership_epoch",
        "delegated_by",
        "human_signoff_url",
        "diff_sha256",
        "revision_sha256",
        "pub fn verify_signoff_toctou",
        "ToctouDiffMismatch",
        "ToctouRevisionMismatch",
        "IndirectPromptInjectionDetected",
    ):
        if sym not in src:
            errs.append(f"missing_ext_symbol:{sym}")
    for bad in ("SignDocument", "PhysicalDelete", "BypassDlp", "RawPiiMode"):
        if re.search(rf"\b{bad}\b", src):
            errs.append(f"forbidden_ext_symbol:{bad}")
    return errs


def check_jcs_gleam(src: str) -> list[str]:
    errs: list[str] = []
    for sym in (
        "pub type JcsValue",
        "pub type CrdtMerkleCommitEnvelope",
        "pub fn canonicalize_jcs",
        "pub fn canonicalize_crdt_commit",
        "DuplicateObjectKey",
        "list.sort",
        "string.compare",
    ):
        if sym not in src:
            errs.append(f"missing_jcs_symbol:{sym}")
    return errs


def check_lean(src: str) -> list[str]:
    errs: list[str] = []
    clean = strip_lean_comments(src)
    for tok in FORBIDDEN_LEAN_TOKENS:
        if tok in clean:
            errs.append(f"forbidden_lean_token:{tok.strip()}")
    for thm in EXPECTED_THEOREMS:
        if f"theorem {thm}" not in clean:
            errs.append(f"missing_theorem:{thm}")
    return errs


def check_manifest(m: dict) -> list[str]:
    errs: list[str] = []
    sec = m.get("security_model", {})
    if sec.get("dlp_mode") != "strict_tokenized":
        errs.append("dlp_mode_not_strict_tokenized")
    if not sec.get("bound_to_membership_epoch"):
        errs.append("missing_membership_epoch_binding")
    toctou = set(sec.get("human_signoff_handoff", {}).get("toctou_required_digests", []))
    if not {"diff_sha256", "revision_sha256"}.issubset(toctou):
        errs.append("missing_toctou_digests")
    jcs = sec.get("crdt_merkle_canonicalization", {})
    if "8785" not in str(jcs.get("standard", "")):
        errs.append("missing_rfc8785_standard")
    tools = m.get("tools", [])
    scopes = {t.get("scope") for t in tools}
    for req in ("read", "draft", "preview_diff", "s16_impact"):
        if req not in scopes:
            errs.append(f"missing_tool_scope:{req}")
    for bad_scope in ("sign", "delete", "admin_override"):
        if bad_scope in scopes:
            errs.append(f"forbidden_tool_scope:{bad_scope}")
    return errs


def run_red_controls(ext_src: str, jcs_src: str, lean_src: str, manifest: dict) -> tuple[int, int]:
    checks = [
        ("N01_SIGN_SCOPE", bool(check_external_agent_gleam(ext_src + "\n  SignDocument\n"))),
        ("N02_DELETE_SCOPE", bool(check_external_agent_gleam(ext_src + "\n  PhysicalDelete\n"))),
        ("N03_RAW_PII_MODE", bool(check_external_agent_gleam(ext_src + "\n  RawPiiMode\n"))),
        ("N04_DROP_EPOCH", bool(check_external_agent_gleam(ext_src.replace("membership_epoch", "x")))),
        ("N05_DROP_DIFF_SHA256", bool(check_external_agent_gleam(ext_src.replace("diff_sha256", "x")))),
        ("N06_DROP_REV_SHA256", bool(check_external_agent_gleam(ext_src.replace("revision_sha256", "x")))),
        ("N07_DROP_TOCTOU_FN", bool(check_external_agent_gleam(ext_src.replace("verify_signoff_toctou", "noop")))),
        ("N08_DROP_INJECTION_ERR", bool(check_external_agent_gleam(ext_src.replace("IndirectPromptInjectionDetected", "Other")))),
        ("N09_DROP_JCS_SORT", bool(check_jcs_gleam(jcs_src.replace("list.sort", "list.reverse")))),
        ("N10_DROP_JCS_DUP_GUARD", bool(check_jcs_gleam(jcs_src.replace("DuplicateObjectKey", "OkKey")))),
        ("N11_LEAN_SORRY", bool(check_lean(lean_src + "\nby sorry\n"))),
        ("N12_LEAN_AXIOM", bool(check_lean(lean_src + "\naxiom x : False\n"))),
        ("N13_LEAN_DROP_MCP05_TOCTOU", bool(check_lean(lean_src.replace("mcp05_toctou_diff_or_revision_mismatch_rejects_signoff", "x")))),
        ("N14_MANIFEST_DLP_RAW", bool(check_manifest({**manifest, "security_model": {**manifest["security_model"], "dlp_mode": "raw"}}))),
        ("N15_MANIFEST_DROP_TOCTOU", bool(check_manifest({**manifest, "security_model": {**manifest["security_model"], "human_signoff_handoff": {"toctou_required_digests": []}}}))),
        ("N16_MANIFEST_SIGN_TOOL", bool(check_manifest({**manifest, "tools": manifest["tools"] + [{"name": "x", "scope": "sign"}]}))),
    ]
    return sum(1 for _, ok in checks if ok), len(checks)


def run_lean_compiler(repo: pathlib.Path, require_lean: bool) -> tuple[str, int]:
    lean_file = repo / "formal/ExternalAgentMcpToctouAndJcsInvariants.lean"
    lake_bin = shutil.which("lake")
    lean_bin = shutil.which("lean")
    cmd = None
    if lake_bin and (repo / "lakefile.lean").exists():
        cmd = [lake_bin, "env", "lean", str(lean_file)]
    elif lean_bin:
        cmd = [lean_bin, str(lean_file)]
    if cmd is None:
        return ("MISSING_TOOL", 1) if require_lean else ("SKIPPED_NO_TOOL", 0)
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
        print(f"W2_3A_MCP_TOCTOU_JCS_FAIL missing={missing}", file=sys.stderr)
        return 1

    ext_src = (repo / "packages/shared_contracts/src/frontierdoc_shared_contracts/external_agent.gleam").read_text(encoding="utf-8")
    jcs_src = (repo / "packages/shared_contracts/src/frontierdoc_shared_contracts/canonical_jcs.gleam").read_text(encoding="utf-8")
    lean_src = (repo / "formal/ExternalAgentMcpToctouAndJcsInvariants.lean").read_text(encoding="utf-8")
    manifest = json.loads((repo / "contracts/mcp_tools_manifest_v1.json").read_text(encoding="utf-8"))

    errs = (
        check_external_agent_gleam(ext_src)
        + check_jcs_gleam(jcs_src)
        + check_lean(lean_src)
        + check_manifest(manifest)
    )
    if errs:
        print(f"W2_3A_MCP_TOCTOU_JCS_FAIL errs={errs}", file=sys.stderr)
        return 1

    red_ok, red_total = run_red_controls(ext_src, jcs_src, lean_src, manifest)
    if red_ok != red_total:
        print(f"W2_3A_MCP_TOCTOU_JCS_FAIL red_controls={red_ok}/{red_total}", file=sys.stderr)
        return 1

    lean_status, lean_rc = run_lean_compiler(repo, args.require_lean)
    if lean_rc != 0:
        print(f"W2_3A_MCP_TOCTOU_JCS_FAIL lean_status={lean_status}", file=sys.stderr)
        return 1

    print(
        f"W2_3A_MCP_TOCTOU_JCS_VERIFY_PASS "
        f"lean_theorems={len(EXPECTED_THEOREMS)} lean_status={lean_status} "
        f"mcp_tools={len(manifest['tools'])} red_controls={red_ok}/{red_total}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
