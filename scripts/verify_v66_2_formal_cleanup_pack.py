#!/usr/bin/env python3
"""Hermetic Verifier for FrontierDoc v66.2 formal/ Cleanup Pack v1."""
import hashlib, json, pathlib, subprocess, sys

ROOT = pathlib.Path(__file__).resolve().parent.parent

m = json.loads((ROOT / "manifest.json").read_text("utf-8"))
for item in m["files"]:
    assert not item["path"].startswith("src/")
    fp = ROOT / item["path"]
    assert hashlib.sha256(fp.read_bytes()).hexdigest() == item["sha256"]
print("PASS [1]: manifest_sha256_and_zero_layer1")

# Verify our replacement Lean file passes strict T1-T4 with 0 violations!
p = subprocess.run([sys.executable, str(ROOT / "scripts/audit_lean_nontriviality_v66.py"), str(ROOT), "--strict-verifies", "--json"], capture_output=True, text=True)
d = json.loads(p.stdout)
assert p.returncode == 0 and d["clean_theorems"] == 2 and d["violations_count"] == 0, d
print(f"PASS [2]: replacement_theorems_pass_strict_T1_T4 ({d['clean_theorems']}/2 clean, 0 violations)")

# Verify cleanup manifest captured all 3 Sergey Vitalyevich theorems
cm = json.loads((ROOT / "contracts/formal_tautology_cleanup_manifest_v1.json").read_text("utf-8"))
flagged = {v["theorem"] for v in cm["violations"]}
for req in ("monotonic_version_strict", "mailbox_backpressure_soundness", "unbriefed_crew_yavka_prohibition_soundness"):
    assert req in flagged, f"Missing {req}"
print(f"PASS [3]: cleanup_manifest_verified ({cm['violations_count']} flagged / {cm['total_theorems']} total, 3/3 SV examples)")
print("V66_2_FORMAL_CLEANUP_PACK_V1_VERIFY_PASS")
