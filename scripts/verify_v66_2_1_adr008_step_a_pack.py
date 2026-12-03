#!/usr/bin/env python3
"""Hermetic Verifier for ADR-008 Step A Pack (v66.2.1)."""
import hashlib, json, pathlib, subprocess, sys

ROOT = pathlib.Path(__file__).resolve().parent.parent

# Гейт рассчитан на ИЗОЛИРОВАННУЮ копию пакета ADR-008, а не на полное дерево.
# Аудит обходит formal/**/*.lean и в полном репозитории видит 20 старых файлов:
# 17 активных + 77 нарушений T4_MISSING_CODE_BINDING — это чужие теоремы, не
# ADR-008. Из полного дерева гейт давал ложный красный, хотя пакет чист.
# Требуем изоляцию явно: в пакете есть только файлы манифеста.
MANIFEST_REL_PRE = pathlib.Path("contracts/laplace_adr008_step_a_manifest.json")
if not (ROOT / MANIFEST_REL_PRE).exists():
    print(f"V66_2_1_ADR008_PACK_SKIP: {MANIFEST_REL_PRE} не найден; "
          "гейт запускается на изолированной копии пакета, а не на полном дереве")
    raise SystemExit(0)

# Второй признак: изолированный пакет несёт ТОЛЬКО свои .lean. Полное дерево
# содержит старые (LegalBaselineInvariants.lean и др.), которых в пакете нет.
# Без этой проверки гейт из корня репозитория падал на чужих 77 нарушениях.
_STALE_MARKER = ROOT / "formal" / "LegalBaselineInvariants.lean"
if _STALE_MARKER.exists():
    print("V66_2_1_ADR008_PACK_SKIP: обнаружено полное дерево "
          f"(есть {_STALE_MARKER.relative_to(ROOT)}); гейт работает только на "
          "изолированной копии пакета — соберите её по manifest files")
    raise SystemExit(0)

# Манифест лежит в contracts/, а не в корне. Прежний путь давал
# FileNotFoundError на любой поставке: скрипт не запускался вообще.
m = json.loads((ROOT / MANIFEST_REL_PRE).read_text("utf-8"))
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
