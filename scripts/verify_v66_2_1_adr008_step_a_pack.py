#!/usr/bin/env python3
"""Hermetic Verifier for ADR-008 Step A Pack (v66.2.1).

Проверяет ПАКЕТ, а не репозиторий: берёт список файлов из манифеста, копирует
только их во временную область и гоняет аудит именно там. Так гейт работает
и на полном дереве, и из распакованного ZIP, и не видит чужих теорем.

Почему это переделано: прежняя версия обходила formal/**/*.lean по всему
дереву и в полном репозитории показывала 77 нарушений T4_MISSING_CODE_BINDING
в файлах, к пакету ADR-008 не относящихся (LegalBaselineInvariants,
OlapBalanceInvariants и др.). Гейт «проверки пакета» проверял репозиторий —
тот же класс дефекта, что манифест, сверяемый с архивом, собранным тем же
обходом.
"""
import hashlib, json, pathlib, shutil, subprocess, sys, tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent

# Манифест лежит в contracts/, а не в корне. Прежний путь давал
# FileNotFoundError на любой поставке: скрипт не запускался вообще.
MANIFEST_REL = pathlib.Path("contracts/laplace_adr008_step_a_manifest.json")
manifest_path = ROOT / MANIFEST_REL
if not manifest_path.exists():
    print(f"V66_2_1_ADR008_PACK_FAIL: нет {MANIFEST_REL} — поставка неполная")
    raise SystemExit(2)

m = json.loads(manifest_path.read_text("utf-8"))

# [1] Состав пакета: хеши сходятся, Слой I не затронут.
for item in m["files"]:
    assert not item["path"].startswith("src/"), f"ADR-001 violation: {item['path']}"
    actual = hashlib.sha256((ROOT / item["path"]).read_bytes()).hexdigest()
    assert actual == item["sha256"], (
        f"PACK_FILE_MISMATCH: {item['path']}\n"
        f"  манифест: {item['sha256']}\n  факт:     {actual}")
print("PASS [1]: manifest_sha256_and_zero_layer1")

# [2] Аудит ТОЛЬКО на файлах пакета. Собираем изолированную область из
# манифеста — тогда обход formal/**/*.lean видит ровно то, что проверяем.
with tempfile.TemporaryDirectory(prefix="adr008_pack_") as tmp:
    tmp_root = pathlib.Path(tmp)
    for item in m["files"]:
        dst = tmp_root / item["path"]
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(ROOT / item["path"], dst)

    auditor = tmp_root / "scripts" / "audit_lean_nontriviality_v66.py"
    auditor.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(ROOT / "scripts" / "audit_lean_nontriviality_v66.py", auditor)

    p = subprocess.run(
        [sys.executable, str(auditor), str(tmp_root), "--strict-verifies", "--json"],
        capture_output=True, text=True)
    try:
        d = json.loads(p.stdout)
    except json.JSONDecodeError:
        print("V66_2_1_ADR008_PACK_FAIL: аудит вернул не JSON")
        print(p.stdout[-500:], p.stderr[-500:])
        raise SystemExit(2)

    ok = (p.returncode == 0 and d.get("active_substantive_theorems") == 11
          and d.get("violations_count") == 0 and d.get("sorry_count") == 0)
    if not ok:
        print("V66_2_1_ADR008_PACK_FAIL: аудит пакета не прошёл")
        print(json.dumps({k: d.get(k) for k in
                          ("status", "files_checked", "active_substantive_theorems",
                           "violations_count", "sorry_count", "deprecated_tautologies")},
                         ensure_ascii=False))
        for v in (d.get("violations") or [])[:5]:
            print(f"  {v.get('file')}: {v.get('theorem')} — {v.get('rule')}")
        raise SystemExit(2)

print(f"PASS [2]: all_new_lean_theorems_pass_strict_T1_T4 "
      f"({d['active_substantive_theorems']}/11 clean, 0 violations, 0 sorry)")
print("V66_2_1_ADR008_STEP_A_PACK_VERIFY_PASS")
