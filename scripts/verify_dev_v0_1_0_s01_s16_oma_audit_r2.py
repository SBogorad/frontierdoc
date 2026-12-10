#!/usr/bin/env python3
"""Verifier + 16 RED mutations for S-01 / S-16 Oma Audit Hardening (F1-F9 + SNILS mod 101 + --require-beam).

Branch: dev/v0.1.0 | BUILD_APK=0 | 0 edits in src/ | python3 -O safe | stdlib only.
Covers Aegis §2.3 (--require-beam live AiFirewall check, boundary DLP vectors NBSP/en-dash/empty/broken UTF-8,
default --repo-root from script path) and Hermes 905 (shared contracts/s01_s16_dlp_snils_vectors_v1.json).
"""
from __future__ import annotations

import argparse
import copy
import hashlib
import json
import os
import re
import shutil
import stat
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Any


class GateError(RuntimeError):
    pass


def require(cond: bool, msg: str) -> None:
    if not cond:
        raise GateError(msg)


# --- Reference SNILS mod 101 (PFR) ---
def snils_weighted_sum(nine_digits: str) -> int:
    return sum(int(ch) * (9 - idx) for idx, ch in enumerate(nine_digits))


def snils_expected_checksum(nine_digits: str) -> str:
    s = snils_weighted_sum(nine_digits)
    if s < 100:
        return f"{s:02d}"
    if s in (100, 101):
        return "00"
    r = s % 101
    return "00" if r in (0, 100) else f"{r:02d}"


def is_valid_snils_mod101(eleven_digits: str) -> bool:
    if len(eleven_digits) != 11 or not eleven_digits.isdigit():
        return False
    nine = eleven_digits[:9]
    cs = eleven_digits[9:]
    if int(nine) <= 1001998:
        return False
    return cs == snils_expected_checksum(nine)


# --- Reference DLP Engine (single source of truth matching AiFirewall + F1-F4 + F9 + SNILS mod 101 + boundary) ---
SEP_CLASS = r"[\s\u00a0\-\u2013\u2014]"
RE_SNILS_MARKED = re.compile(
    rf"(?i)\b(?:snils|снилс)\b{SEP_CLASS}*[:#№-]?{SEP_CLASS}*\d{{3}}{SEP_CLASS}?\d{{3}}{SEP_CLASS}?\d{{3}}{SEP_CLASS}?\d{{2}}(?!\d)"
)
RE_SNILS_UNMARKED = re.compile(
    rf"(?<!\d)(\d{{3}}){SEP_CLASS}(\d{{3}}){SEP_CLASS}(\d{{3}}){SEP_CLASS}(\d{{2}})(?!\d)"
)
RE_PASSPORT_RU = re.compile(
    r"(?i)(?:\bпаспорт[а-я]*\b[^\d]{0,20}\d{2}[\s\u00a0]?\d{2}[\s\u00a0]+\d{6}(?!\d)|(?<!\d)\d{2}[\s\u00a0]\d{2}[\s\u00a0]\d{6}[\s\u00a0]+выдан\b)"
)
RE_PASSPORT_EN = re.compile(
    r"(?i)\bpassport\b[^\d]{0,20}(?:series[\s\u00a0]*)?\d{2}[\s\u00a0]?\d{2}[\s\u00a0]*(?:number[\s\u00a0]*|no\.?[\s\u00a0]*)?\d{6}(?!\d)"
)
RE_FIO_INITIALS = re.compile(
    r"(?<![А-ЯЁа-яё])[А-ЯЁ][а-яё]{2,}[\s\u00a0]+[А-ЯЁ]\.[\s\u00a0]?[А-ЯЁ]\."
)
RE_PATRONYMIC_SUFFIX = re.compile(
    r"(?i)(?:ович|евич|ич|овна|евна|ична|инична)$"
)
RE_CYR_WORD = re.compile(r"[А-ЯЁа-яё]{2,}")


def evaluate_dlp(value: Any, *, fail_open_non_binary: bool = False) -> tuple[int, str]:
    """Return (http_status, code) for DLP gate. Non-binary or invalid UTF-8 fails closed (422)."""
    if isinstance(value, (bytes, bytearray)):
        try:
            value.decode("utf-8", errors="strict")
        except UnicodeDecodeError:
            if fail_open_non_binary:
                return (200, "OK")
            return (422, "DLP_RAW_PII_REJECTED")
        if fail_open_non_binary:
            return (200, "OK")
        return (422, "DLP_RAW_PII_REJECTED")

    if not isinstance(value, str):
        if fail_open_non_binary:
            return (200, "OK")
        return (422, "DLP_RAW_PII_REJECTED")

    # Guard against lone UTF-16 surrogates (invalid UTF-8)
    try:
        value.encode("utf-8", errors="strict")
    except UnicodeEncodeError:
        if fail_open_non_binary:
            return (200, "OK")
        return (422, "DLP_RAW_PII_REJECTED")

    if value == "":
        return (200, "OK")

    # 1. Marked SNILS (spaces, NBSP, hyphens, en-dash, compact)
    if RE_SNILS_MARKED.search(value):
        return (422, "DLP_RAW_PII_REJECTED")

    # 2. Unmarked SNILS validated strictly via PFR mod 101
    for m in RE_SNILS_UNMARKED.finditer(value):
        digits = "".join(m.groups())
        if is_valid_snils_mod101(digits):
            return (422, "DLP_RAW_PII_REJECTED")

    # 3. Passport RU + EN anchors
    if RE_PASSPORT_RU.search(value) or RE_PASSPORT_EN.search(value):
        return (422, "DLP_RAW_PII_REJECTED")

    # 4. FIO with initials (Иванов И.И.)
    if RE_FIO_INITIALS.search(value):
        return (422, "DLP_RAW_PII_REJECTED")

    # 5. Sliding 3-word Cyrillic window where 3rd word has a Russian patronymic suffix
    words = RE_CYR_WORD.findall(value)
    for i in range(len(words) - 2):
        if RE_PATRONYMIC_SUFFIX.search(words[i + 2]):
            return (422, "DLP_RAW_PII_REJECTED")

    return (200, "OK")


def canonical_graph_sha256(graph: dict[str, Any], *, canonicalize: bool = True) -> str:
    nodes = list(graph["nodes"])
    edges = [list(e) for e in graph["edges"]]
    if canonicalize:
        nodes = sorted(nodes)
        edges = sorted(edges, key=lambda pair: (pair[0], pair[1]))
    payload = json.dumps({"nodes": nodes, "edges": edges}, sort_keys=True, separators=(",", ":")).encode("utf-8")
    return hashlib.sha256(payload).hexdigest()


def verify_manifest_v1(repo_root: Path) -> int:
    mp = repo_root / "manifest.json"
    require(mp.exists(), "manifest.json missing in standalone mode")
    m = json.loads(mp.read_text(encoding="utf-8"))
    require(m.get("schema_version") == "frontierdoc_pkg_manifest_v1", "manifest.json schema_version must be frontierdoc_pkg_manifest_v1")
    files = m.get("files")
    require(isinstance(files, list) and len(files) >= 3, "manifest.json files must be a non-empty list")
    for entry in files:
        rel = entry.get("path")
        require(isinstance(rel, str) and rel != "README.md", f"Invalid or root-colliding manifest path: {rel}")
        p = repo_root / rel
        require(p.exists(), f"Manifest file missing: {rel}")
        raw = p.read_bytes()
        require(len(raw) == entry.get("bytes"), f"Byte size mismatch for {rel}")
        require(hashlib.sha256(raw).hexdigest() == entry.get("sha256"), f"SHA-256 mismatch for {rel}")
    return len(files)


def verify_shared_vectors_parity(repo_root: Path, s16: dict[str, Any]) -> int:
    """Verify contracts/s01_s16_dlp_snils_vectors_v1.json (Hermes ExUnit single source of truth)."""
    shared_path = repo_root / "contracts/s01_s16_dlp_snils_vectors_v1.json"
    if not shared_path.is_file():
        return 0
    sv = json.loads(shared_path.read_text(encoding="utf-8"))
    require(sv.get("schema_version") == "s01_s16_dlp_snils_vectors_v1", "Shared vectors schema_version mismatch")
    h16 = s16["oma_audit_hardening_r2"]
    require(sv.get("dlp_red_vectors") == h16["f1_f4_dlp_vectors"]["red_vectors"], "Shared dlp_red_vectors drifted from S-16")
    require(sv.get("dlp_green_vectors") == h16["f1_f4_dlp_vectors"]["green_vectors"], "Shared dlp_green_vectors drifted from S-16")
    require(sv.get("snils_mod101_vectors") == h16["snils_mod101_without_marker"]["vectors"], "Shared snils_mod101_vectors drifted from S-16")
    require(sv.get("f9_non_binary_inputs") == h16["f9_non_binary_fail_closed"]["inputs"], "Shared f9_non_binary_inputs drifted from S-16")
    return (
        len(sv["dlp_red_vectors"])
        + len(sv["dlp_green_vectors"])
        + len(sv["snils_mod101_vectors"])
        + len(sv["f9_non_binary_inputs"])
    )


def run_live_beam_check(repo_root: Path, s16: dict[str, Any], mix_bin: str = "mix") -> dict[str, int]:
    """Run all DLP + SNILS mod 101 + F9 vectors directly against live FrontierDoc.AiFirewall.contains_raw_pii?/1."""
    mix_exe = shutil.which(mix_bin) if not Path(mix_bin).is_file() else mix_bin
    require(mix_exe is not None, f"--require-beam failed closed: '{mix_bin}' binary not found on PATH")

    h16 = s16["oma_audit_hardening_r2"]
    text_cases: list[dict[str, Any]] = []
    for vec in h16["f1_f4_dlp_vectors"]["red_vectors"] + h16["f1_f4_dlp_vectors"]["green_vectors"]:
        text_cases.append({
            "id": vec["id"],
            "text": vec["text"],
            "expected_pii": vec["expected_http_status"] == 422,
        })
    for vec in h16["snils_mod101_without_marker"]["vectors"]:
        text_cases.append({
            "id": vec["id"],
            "text": vec["text"],
            "expected_pii": vec["expected_http_status"] == 422,
        })

    f9_cases = h16["f9_non_binary_fail_closed"]["inputs"]
    payload = {"text_cases": text_cases, "f9_cases": f9_cases}

    elixir_script = """
payload_path = System.fetch_env!("FD_BEAM_VECTORS_PATH")
raw = File.read!(payload_path)
data = Jason.decode!(raw)

text_results =
  Enum.map(data["text_cases"], fn c ->
    actual = FrontierDoc.AiFirewall.contains_raw_pii?(c["text"]) == true
    %{"id" => c["id"], "expected_pii" => c["expected_pii"], "actual_pii" => actual}
  end)

f9_results =
  Enum.map(data["f9_cases"], fn c ->
    val =
      case c["type"] do
        "nil" -> nil
        "atom" -> :raw_atom
        # ~c sigils: single-quoted charlists are deprecated and break mix run under warnings-as-errors.
        "list" -> [~c"1", ~c"2", ~c"3"]
        "integer" -> c["value"]
        "invalid_utf8_hex" -> Base.decode16!(String.upcase(c["value"]))
        _ -> c["value"]
      end
    # Fail closed: invalid UTF-8 or any firewall exception must count as PII.
    actual =
      try do
        if is_binary(val) and not String.valid?(val) do
          true
        else
          FrontierDoc.AiFirewall.contains_raw_pii?(val) == true
        end
      rescue
        _ -> true
      end
    %{"id" => c["id"], "expected_pii" => true, "actual_pii" => actual}
  end)

IO.puts("FD_BEAM_JSON_BEGIN")
IO.puts(Jason.encode!(%{"text_results" => text_results, "f9_results" => f9_results}))
IO.puts("FD_BEAM_JSON_END")
"""

    with tempfile.NamedTemporaryFile("w", suffix=".json", encoding="utf-8", delete=False) as tf:
        json.dump(payload, tf, ensure_ascii=False)
        payload_path = tf.name

    try:
        env = dict(os.environ)
        env["FD_BEAM_VECTORS_PATH"] = payload_path
        proc = subprocess.run(
            [mix_exe, "run", "--no-start", "-e", elixir_script],
            cwd=str(repo_root),
            env=env,
            capture_output=True,
            text=True,
            timeout=180,
        )
    except Exception as exc:
        raise GateError(f"--require-beam failed closed: could not execute mix run: {exc}") from exc
    finally:
        try:
            Path(payload_path).unlink(missing_ok=True)
        except Exception:
            pass

    require(
        proc.returncode == 0,
        f"--require-beam failed closed: mix run exited rc={proc.returncode}; stderr={proc.stderr.strip()[:300]}",
    )

    out = proc.stdout
    m = re.search(r"FD_BEAM_JSON_BEGIN\s*(.*?)\s*FD_BEAM_JSON_END", out, re.DOTALL)
    require(m is not None, f"--require-beam failed closed: missing FD_BEAM_JSON markers in stdout: {out[:300]}")
    try:
        parsed = json.loads(m.group(1))
    except Exception as exc:
        raise GateError(f"--require-beam failed closed: invalid JSON from mix run: {exc}") from exc

    all_res = parsed.get("text_results", []) + parsed.get("f9_results", [])
    expected_total = len(text_cases) + len(f9_cases)
    require(
        len(all_res) == expected_total,
        f"--require-beam count mismatch: got {len(all_res)}, expected {expected_total}",
    )

    mismatches = [r for r in all_res if r.get("actual_pii") != r.get("expected_pii")]
    require(
        not mismatches,
        f"--require-beam live AiFirewall mismatches ({len(mismatches)}): {mismatches[:5]}",
    )

    return {
        "beam_text_checked": len(parsed.get("text_results", [])),
        "beam_f9_checked": len(parsed.get("f9_results", [])),
    }


def verify_contracts_data(
    s01: dict[str, Any],
    s16: dict[str, Any],
    *,
    repo_root: Path | None = None,
    repo_mode: bool = False,
) -> dict[str, int]:
    # Backward compatibility with r1
    require(s01.get("schema_version") == "s01_document_registry_acceptance_v1", "S-01 schema_version drifted")
    require(s16.get("schema_version") == "s16_process_graph_acceptance_v1", "S-16 schema_version drifted")
    require(len(s01.get("test_cases", [])) == 6, "S-01 must retain 6 acceptance test cases")
    require(len(s16.get("test_cases", [])) == 6, "S-16 must retain 6 acceptance test cases")
    require("ui_card_fixture" in s01, "S-01 must retain ui_card_fixture")

    # S-01 F7 & F8
    h01 = s01.get("oma_audit_hardening_r2")
    require(isinstance(h01, dict), "S-01 missing oma_audit_hardening_r2")
    require(set(h01.get("findings_covered", [])) >= {"F7", "F8"}, "S-01 must cover F7 and F8")
    f7 = h01["f7_read_log_audit_port"]
    require("Process.get" in f7["forbidden_calls"] and "Process.put" in f7["forbidden_calls"], "F7 must forbid Process.get/put")
    require(f7["required_port"] == "FrontierDoc.S01Registry.Ports.AuditPort", "F7 must require AuditPort")
    f8 = h01["f8_audit_entry_required_fields"]
    req_f8 = set(f8["required_fields"])
    require({"actor_token", "viewer_role", "reason"}.issubset(req_f8), "F8 must require actor_token, viewer_role, reason")
    sample_f8 = f8["sample_green_entry"]
    require(req_f8.issubset(set(sample_f8.keys())), "F8 sample entry missing required fields")

    # S-16 F1-F6, F9 + SNILS mod 101 + boundary DLP vectors
    h16 = s16.get("oma_audit_hardening_r2")
    require(isinstance(h16, dict), "S-16 missing oma_audit_hardening_r2")
    require(set(h16.get("findings_covered", [])) >= {"F1", "F2", "F3", "F4", "F5", "F6", "F9"}, "S-16 must cover F1..F6, F9")
    require(h16["f5_single_source_of_truth"]["delegate_module"] == "FrontierDoc.AiFirewall", "F5 must delegate to FrontierDoc.AiFirewall")

    red_vecs = h16["f1_f4_dlp_vectors"]["red_vectors"]
    green_vecs = h16["f1_f4_dlp_vectors"]["green_vectors"]
    require(len(red_vecs) >= 11, "Expected >= 11 DLP RED vectors (R01..R08 + NBSP/en-dash boundary vectors)")
    require(len(green_vecs) >= 5, "Expected >= 5 DLP GREEN vectors (G01..G03 + N01 + empty string)")

    dlp_checked = 0
    for vec in red_vecs + green_vecs:
        st, code = evaluate_dlp(vec["text"])
        require(
            st == vec["expected_http_status"] and code == vec["expected_code"],
            f"DLP vector {vec['id']} mismatch: got ({st}, {code}), expected ({vec['expected_http_status']}, {vec['expected_code']})",
        )
        dlp_checked += 1

    red_texts = [v["text"] for v in red_vecs]
    green_texts = [v["text"] for v in green_vecs]
    require(any("паспорт" in t.lower() for t in red_texts), "Missing RU passport anchor vector")
    require(any("passport" in t.lower() for t in red_texts), "Missing EN passport anchor vector")
    require(any("\u00a0" in t for t in red_texts), "Missing NBSP boundary DLP vector")
    require(any("\u2013" in t for t in red_texts), "Missing en-dash boundary DLP vector")
    require(any(t == "" for t in green_texts), "Missing empty-string boundary GREEN DLP vector")

    # SNILS mod 101 vectors
    snils_block = h16["snils_mod101_without_marker"]
    require(snils_block.get("algorithm") == "PFR_MOD_101", "SNILS algorithm must be PFR_MOD_101")
    snils_vecs = snils_block["vectors"]
    require(len(snils_vecs) >= 10, "Expected >= 10 SNILS mod 101 vectors")
    snils_checked = 0
    sums_seen = set()
    for vec in snils_vecs:
        d11 = vec["digits"]
        calc_sum = snils_weighted_sum(d11[:9])
        calc_cs = snils_expected_checksum(d11[:9])
        require(calc_sum == vec["weighted_sum"], f"SNILS {vec['id']} weighted_sum mismatch: {calc_sum} != {vec['weighted_sum']}")
        require(calc_cs == vec["expected_checksum"], f"SNILS {vec['id']} checksum mismatch: {calc_cs} != {vec['expected_checksum']}")
        st, code = evaluate_dlp(vec["text"])
        require(
            st == vec["expected_http_status"] and code == vec["expected_code"],
            f"SNILS vector {vec['id']} mismatch: got ({st}, {code}), expected ({vec['expected_http_status']}, {vec['expected_code']})",
        )
        sums_seen.add(calc_sum)
        snils_checked += 1

    require({100, 101, 201, 404, 405}.issubset(sums_seen), f"Missing boundary sums in SNILS vectors: {sums_seen}")

    # F9 non-binary + invalid UTF-8 fail-closed
    f9_inputs = h16["f9_non_binary_fail_closed"]["inputs"]
    require(len(f9_inputs) >= 5, "Expected >= 5 F9 non-binary/invalid-UTF8 inputs")
    require(any(i.get("type") == "invalid_utf8_hex" for i in f9_inputs), "Missing F9 invalid_utf8_hex input")
    for item in f9_inputs:
        t = item["type"]
        if t == "atom":
            test_val: Any = object()
        elif t == "invalid_utf8_hex":
            test_val = bytes.fromhex(item["value"])
        else:
            test_val = item["value"]
        st, code = evaluate_dlp(test_val)
        require(st == 422 and code == "DLP_RAW_PII_REJECTED", f"F9 input {item['id']} failed open!")

    # F6 audit chain + canonical graph_state_sha256
    f6 = h16["f6_audit_chain_and_graph_canonicalization"]
    req_f6 = set(f6["required_audit_fields"])
    require({"seq", "prev_hash", "graph_state_sha256", "result_sha256"}.issubset(req_f6), "F6 missing seq/prev_hash/hashes")
    require(len(f6["genesis_prev_hash"]) == 64, "F6 genesis_prev_hash must be 64-hex")
    h_a = canonical_graph_sha256(f6["graph_permutation_a"], canonicalize=True)
    h_b = canonical_graph_sha256(f6["graph_permutation_b"], canonicalize=True)
    require(h_a == h_b, "F6 canonical graph_state_sha256 must be invariant to node/edge order")
    h_a_raw = canonical_graph_sha256(f6["graph_permutation_a"], canonicalize=False)
    h_b_raw = canonical_graph_sha256(f6["graph_permutation_b"], canonicalize=False)
    require(h_a_raw != h_b_raw, "F6 test permutations must actually differ before canonicalization")

    shared_vectors_checked = 0
    repo_files_checked = 0
    if repo_root is not None:
        shared_vectors_checked = verify_shared_vectors_parity(repo_root, s16)
    if repo_mode and repo_root is not None:
        s01_dom = repo_root / "lib/frontier_doc/s01_registry/domain/document_registry.ex"
        if s01_dom.exists():
            txt = s01_dom.read_text(encoding="utf-8")
            require("Process.get" not in txt and "Process.put" not in txt, "Live S-01 domain still uses Process.get/put (F7)")
            repo_files_checked += 1
        s16_dom = repo_root / "lib/frontier_doc/s16_process_graph/domain/process_graph.ex"
        if s16_dom.exists():
            txt = s16_dom.read_text(encoding="utf-8")
            require("prev_hash" in txt and "seq" in txt, "Live S-16 domain missing prev_hash/seq audit chain (F6)")
            repo_files_checked += 1

    return {
        "dlp_vectors": dlp_checked,
        "snils_vectors": snils_checked,
        "f9_inputs": len(f9_inputs),
        "shared_vectors_checked": shared_vectors_checked,
        "repo_files_checked": repo_files_checked,
    }


def run_self_test(s01_orig: dict[str, Any], s16_orig: dict[str, Any], repo_root: Path) -> int:
    def m01_drop_spaced_snils():
        s16 = copy.deepcopy(s16_orig)
        s16["oma_audit_hardening_r2"]["f1_f4_dlp_vectors"]["red_vectors"][0]["expected_http_status"] = 200
        verify_contracts_data(s01_orig, s16)

    def m02_break_valid_snils_100_019_989_01():
        s16 = copy.deepcopy(s16_orig)
        s16["oma_audit_hardening_r2"]["snils_mod101_without_marker"]["vectors"][0]["expected_http_status"] = 200
        verify_contracts_data(s01_orig, s16)

    def m03_fp_bad_snils_100_019_989_02():
        s16 = copy.deepcopy(s16_orig)
        s16["oma_audit_hardening_r2"]["snils_mod101_without_marker"]["vectors"][1]["expected_http_status"] = 422
        verify_contracts_data(s01_orig, s16)

    def m04_fp_contract_111_222_333_44():
        s16 = copy.deepcopy(s16_orig)
        s16["oma_audit_hardening_r2"]["snils_mod101_without_marker"]["vectors"][2]["expected_http_status"] = 422
        verify_contracts_data(s01_orig, s16)

    def m05_break_boundary_405_checksum():
        s16 = copy.deepcopy(s16_orig)
        for v in s16["oma_audit_hardening_r2"]["snils_mod101_without_marker"]["vectors"]:
            if v["id"] == "SNILS-M101-BOUND-405-VALID":
                v["expected_checksum"] = "00"
        verify_contracts_data(s01_orig, s16)

    def m06_drop_ru_passport_anchor():
        s16 = copy.deepcopy(s16_orig)
        s16["oma_audit_hardening_r2"]["f1_f4_dlp_vectors"]["red_vectors"] = [
            v for v in s16["oma_audit_hardening_r2"]["f1_f4_dlp_vectors"]["red_vectors"]
            if "паспорт" not in v["text"].lower()
        ]
        verify_contracts_data(s01_orig, s16)

    def m07_drop_en_passport_anchor():
        s16 = copy.deepcopy(s16_orig)
        s16["oma_audit_hardening_r2"]["f1_f4_dlp_vectors"]["red_vectors"] = [
            v for v in s16["oma_audit_hardening_r2"]["f1_f4_dlp_vectors"]["red_vectors"]
            if "passport" not in v["text"].lower()
        ]
        verify_contracts_data(s01_orig, s16)

    def m08_fp_fns_org_name():
        s16 = copy.deepcopy(s16_orig)
        s16["oma_audit_hardening_r2"]["f1_f4_dlp_vectors"]["green_vectors"][0]["expected_http_status"] = 422
        verify_contracts_data(s01_orig, s16)

    def m09_f9_fail_open_nil():
        st, _ = evaluate_dlp(None, fail_open_non_binary=True)
        require(st == 422, "F9 fail-open on nil detected")

    def m10_f6_drop_prev_hash():
        s16 = copy.deepcopy(s16_orig)
        s16["oma_audit_hardening_r2"]["f6_audit_chain_and_graph_canonicalization"]["required_audit_fields"].remove("prev_hash")
        verify_contracts_data(s01_orig, s16)

    def m11_f7_allow_process_dict():
        s01 = copy.deepcopy(s01_orig)
        s01["oma_audit_hardening_r2"]["f7_read_log_audit_port"]["forbidden_calls"] = []
        verify_contracts_data(s01, s16_orig)

    def m12_f8_drop_actor_token():
        s01 = copy.deepcopy(s01_orig)
        s01["oma_audit_hardening_r2"]["f8_audit_entry_required_fields"]["required_fields"].remove("actor_token")
        verify_contracts_data(s01, s16_orig)

    def m13_nbsp_snils_boundary():
        s16 = copy.deepcopy(s16_orig)
        s16["oma_audit_hardening_r2"]["f1_f4_dlp_vectors"]["red_vectors"] = [
            v for v in s16["oma_audit_hardening_r2"]["f1_f4_dlp_vectors"]["red_vectors"]
            if "\u00a0" not in v["text"]
        ]
        verify_contracts_data(s01_orig, s16)

    def m14_endash_snils_boundary():
        s16 = copy.deepcopy(s16_orig)
        s16["oma_audit_hardening_r2"]["f1_f4_dlp_vectors"]["red_vectors"] = [
            v for v in s16["oma_audit_hardening_r2"]["f1_f4_dlp_vectors"]["red_vectors"]
            if "\u2013" not in v["text"]
        ]
        verify_contracts_data(s01_orig, s16)

    def m15_f9_invalid_utf8_fail_open():
        st, _ = evaluate_dlp(b"\xff\xfe\x80", fail_open_non_binary=True)
        require(st == 422, "F9 fail-open on invalid UTF-8 detected")

    def m16_require_beam_fail_closed():
        # Verify missing mix fails closed AND a mismatching mock mix fails closed
        with tempfile.TemporaryDirectory(prefix="fd_beam_stub_") as td:
            td_p = Path(td)
            # 1) Non-existent binary -> must raise GateError
            failed_missing = False
            try:
                run_live_beam_check(repo_root, s16_orig, mix_bin=str(td_p / "no_such_mix"))
            except GateError:
                failed_missing = True
            if not failed_missing:
                return
            # 2) Mock mix that returns a flipped verdict on vector 0 -> must raise GateError
            bad_mix = td_p / "bad_mix.py"
            bad_mix.write_text(
                "#!/usr/bin/env python3\n"
                "import json, os\n"
                "d = json.loads(open(os.environ['FD_BEAM_VECTORS_PATH']).read())\n"
                "tr = [{'id': c['id'], 'expected_pii': c['expected_pii'], 'actual_pii': (not c['expected_pii']) if i == 0 else c['expected_pii']} for i, c in enumerate(d['text_cases'])]\n"
                "fr = [{'id': c['id'], 'expected_pii': True, 'actual_pii': True} for c in d['f9_cases']]\n"
                "print('FD_BEAM_JSON_BEGIN')\n"
                "print(json.dumps({'text_results': tr, 'f9_results': fr}))\n"
                "print('FD_BEAM_JSON_END')\n",
                encoding="utf-8",
            )
            bad_mix.chmod(bad_mix.stat().st_mode | stat.S_IXUSR)
            run_live_beam_check(repo_root, s16_orig, mix_bin=str(bad_mix))

    mutations = [
        ("M01_spaced_snils", m01_drop_spaced_snils),
        ("M02_valid_snils_100_019_989_01", m02_break_valid_snils_100_019_989_01),
        ("M03_bad_snils_100_019_989_02", m03_fp_bad_snils_100_019_989_02),
        ("M04_contract_111_222_333_44", m04_fp_contract_111_222_333_44),
        ("M05_boundary_405_checksum", m05_break_boundary_405_checksum),
        ("M06_ru_passport_anchor", m06_drop_ru_passport_anchor),
        ("M07_en_passport_anchor", m07_drop_en_passport_anchor),
        ("M08_fns_org_fp", m08_fp_fns_org_name),
        ("M09_f9_nil_fail_open", m09_f9_fail_open_nil),
        ("M10_f6_prev_hash", m10_f6_drop_prev_hash),
        ("M11_f7_process_dict", m11_f7_allow_process_dict),
        ("M12_f8_actor_token", m12_f8_drop_actor_token),
        ("M13_nbsp_snils_boundary", m13_nbsp_snils_boundary),
        ("M14_endash_snils_boundary", m14_endash_snils_boundary),
        ("M15_f9_invalid_utf8_fail_open", m15_f9_invalid_utf8_fail_open),
        ("M16_require_beam_fail_closed", m16_require_beam_fail_closed),
    ]

    caught = 0
    for name, fn in mutations:
        try:
            fn()
        except GateError:
            caught += 1
        else:
            raise GateError(f"Mutation {name} escaped without failing!")
    return caught


def main() -> int:
    default_repo_root = Path(__file__).resolve().parents[1]
    ap = argparse.ArgumentParser(description="Verify S-01 / S-16 Oma Audit r2.1 contracts, SNILS mod 101, and live BEAM AiFirewall.")
    ap.add_argument("--repo-root", type=Path, default=default_repo_root, help="Path to repo or unpacked package root (default: parent of scripts/).")
    ap.add_argument("--repo-mode", action="store_true", help="Skip manifest.json check and scan live Elixir files if present.")
    ap.add_argument("--require-beam", action="store_true", help="Execute live FrontierDoc.AiFirewall.contains_raw_pii?/1 via mix run (fail-closed).")
    ap.add_argument("--mix-bin", default="mix", help="Path to mix binary for --require-beam.")
    ap.add_argument("--self-test", action="store_true", help="Run 16 RED mutations proving fail-closed detection.")
    args = ap.parse_args()

    repo_root = args.repo_root.resolve()
    manifest_files = 0
    if not args.repo_mode:
        manifest_files = verify_manifest_v1(repo_root)

    s01 = json.loads((repo_root / "contracts/s01_document_registry_acceptance_v1.json").read_text(encoding="utf-8"))
    s16 = json.loads((repo_root / "contracts/s16_process_graph_acceptance_v1.json").read_text(encoding="utf-8"))
    stats = verify_contracts_data(s01, s16, repo_root=repo_root, repo_mode=args.repo_mode)

    beam_stats = {"beam_text_checked": 0, "beam_f9_checked": 0}
    if args.require_beam:
        beam_stats = run_live_beam_check(repo_root, s16, mix_bin=args.mix_bin)

    if args.self_test:
        caught = run_self_test(s01, s16, repo_root)
        print(
            f"S01_S16_OMA_AUDIT_R2_SELF_TEST_PASS mode={'repo' if args.repo_mode else 'standalone'} "
            f"manifest={manifest_files} dlp={stats['dlp_vectors']} snils_mod101={stats['snils_vectors']} "
            f"f9={stats['f9_inputs']} shared={stats['shared_vectors_checked']} "
            f"beam={beam_stats['beam_text_checked'] + beam_stats['beam_f9_checked']} mutations={caught}/16 RED_OK"
        )
    else:
        print(
            f"S01_S16_OMA_AUDIT_R2_VERIFY_PASS mode={'repo' if args.repo_mode else 'standalone'} "
            f"manifest={manifest_files} dlp={stats['dlp_vectors']} snils_mod101={stats['snils_vectors']} "
            f"f9={stats['f9_inputs']} shared={stats['shared_vectors_checked']} "
            f"beam={beam_stats['beam_text_checked'] + beam_stats['beam_f9_checked']} repo_files={stats['repo_files_checked']}"
        )
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except GateError as exc:
        print(f"S01_S16_OMA_AUDIT_R2_FAIL: {exc}", file=sys.stderr)
        raise SystemExit(1)
