#!/usr/bin/env python3
"""Hermetic Verifier for ADR-008 Step A Pack (v66.2.1)."""
import hashlib, json, pathlib, subprocess, sys

ROOT = pathlib.Path(__file__).resolve().parent.parent

m = json.loads((ROOT / "manifest.json").read_text("utf-8"))
for item in m["files"]:
    assert not item["path"].startswith("src/"), f"ADR-001 violation: {item['path']}"
    assert hashlib.sha256((ROOT / item["path"]).read_bytes()).hexdigest() == item["sha256"]
print("PASS [1]: manifest_sha256_and_zero_layer1")

# Verify ALL new Lean files in formal/ and formal/applied/ pass strict T1-T4 CI-blocking auditor!
p = subprocess.run([sys.executable, str(ROOT / "scripts/audit_lean_nontriviality_v66.py"), str(ROOT), "--strict-verifies", "--json"], capture_output=True, text=True)
d = json.loads(p.stdout)
assert p.returncode == 0 and d["active_substantive_theorems"] == 11 and d["violations_count"] == 0 and d["sorry_count"] == 0, d
print(f"PASS [2]: all_new_lean_theorems_pass_strict_T1_T4 ({d['active_substantive_theorems']}/11 clean, 0 violations, 0 sorry)")
print("V66_2_1_ADR008_STEP_A_PACK_VERIFY_PASS")
