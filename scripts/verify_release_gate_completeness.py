#!/usr/bin/env python3
"""Проактивный гейт: цель `verify-release` обязана блокировать выпуск на красном конвейере.

Проблема (найдена Zed 06.12.2026). Три релиза подряд ушли с красными гейтами конвейера,
потому что `make verify-release` их просто не вызывал:
  * v66.3.3 — ушёл с красным `mix compile --force --warnings-as-errors` (дубль @doc);
  * Calm UI (`e2e_playwright_ui_verify.py`) красный и на v66.3.3, и на v66.4.0 —
    гейт есть в конвейере, в `verify-release` его нет;
  * Tamper Guard вызывался без `--git-diff` и всегда возвращал SKIPPED_NOT_REQUESTED.

Класс дефекта: «красный гейт не влияет на выпуск». Лечится механикой: цель `verify-release`
обязана содержать критичные проверки. Этот гейт — регрессионный тест на наличие барьеров.

Самотест (`--self-test`): 6 мутаций RED->GREEN на синтетическом Makefile.
"""
from __future__ import annotations

import argparse
import re
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MAKEFILE = ROOT / "Makefile"

REQUIRED = {
    "A-STRICT-COMPILE": ("--warnings-as-errors", "[RELEASE-MISSING-STRICT-COMPILE]"),
    "B-FORMAL-PIN": ("verify_formal_pin_is_verified.py", "[RELEASE-MISSING-FORMAL-GATES]"),
    "B-FORMAL-COMPILE": ("verify_v66_4_0_formal_lean_compile_and_lake_fix.py",
                         "[RELEASE-MISSING-FORMAL-GATES]"),
    "B-LAKE-NOT-EMPTY": ("verify_lake_all_targets_not_empty.py", "[RELEASE-MISSING-FORMAL-GATES]"),
    "C-PACK-ZIP-SAFETY": ("verify_zip_intake_safety.py", "[RELEASE-MISSING-PACK-GATES]"),
    "C-PACK-SAFE-EXTRACT": ("zip_safe_extract.py", "[RELEASE-MISSING-PACK-GATES]"),
    "C-PACK-SIGNATURES": ("verify_pack_signatures.py", "[RELEASE-MISSING-PACK-GATES]"),
    "C-APK-KEYSTORE": ("verify_apk_keystore_permissions.py", "[RELEASE-MISSING-APK-GATES]"),
    "C-PACK-CLOSURE": ("verify_pack_manifest_closure.py", "[RELEASE-MISSING-PACK-GATES]"),
    "C-PACK-LEAN": ("verify_package_lean_compiles.py", "[RELEASE-MISSING-PACK-GATES]"),
    "D-MUTATIONS": ("mutation_verify.py", "[RELEASE-MISSING-MUTATIONS]"),
    "D-FUZZER": ("contract_fuzzer.py", "[RELEASE-MISSING-FUZZER]"),
    "D-GATES-WIRED": ("verify_gates_wired.py", "[RELEASE-MISSING-GATE-WIRING]"),
    "D-SIDECARS": ("verify_sidecars.py", "[RELEASE-MISSING-SIDECARS]"),
    "D-ATTESTATION": ("verify_attestation.py", "[RELEASE-MISSING-ATTESTATION]"),
    "E-E2E-UI": ("e2e_playwright_ui_verify.py", "[RELEASE-MISSING-E2E-UI]"),
    "E-UI-ATTR-DUP": ("verify_ui_attribute_duplicates.py", "[RELEASE-MISSING-E2E-UI]"),
    "E-UI-SECURITY": ("test_v66_4_1_security_ui_hardening.mjs", "[RELEASE-MISSING-E2E-UI]"),
    "E-DLP-SELFTEST": ("dlp_cleanroom_gate.py --self-test", "[RELEASE-MISSING-DLP]"),
}

WITH_GIT_DIFF = ("aegis_tamper_and_hygiene_gate.py",)


def release_body(path: Path) -> str:
    try:
        text = path.read_text(encoding="utf-8")
    except OSError:
        return ""
    m = re.search(r"^verify-release:.*?(?=^\S|\Z)", text, re.M | re.S)
    return m.group(0) if m else ""


def check(path: Path) -> list:
    body = release_body(path)
    if not body:
        return ["[RELEASE-MISSING-TARGET] в Makefile нет цели verify-release"]
    problems = []
    for name, (needle, code) in REQUIRED.items():
        if needle not in body:
            problems.append(f"{code} {name}: verify-release не вызывает `{needle}`")
    for script in WITH_GIT_DIFF:
        for line in body.splitlines():
            if script in line and "--git-diff" not in line and not line.rstrip().endswith("\\"):
                problems.append(
                    f"[RELEASE-TAMPER-NO-DIFF] {script}: вызов без --git-diff "
                    f"(Tamper Guard вернёт SKIPPED_NOT_REQUESTED)"
                )
    return problems


GOOD = """verify-release:
\tpython3 scripts/verify_formal_pin_is_verified.py
\tpython3 scripts/verify_v66_4_0_formal_lean_compile_and_lake_fix.py
\tpython3 scripts/verify_lake_all_targets_not_empty.py --require-lake
\tpython3 scripts/verify_zip_intake_safety.py --packs-dir "$(V66_PACKS_DIR)"
\tpython3 scripts/verify_pack_manifest_closure.py --packs-dir "$(V66_PACKS_DIR)"
\tpython3 scripts/verify_package_lean_compiles.py --packs-dir "$(V66_PACKS_DIR)"
\tpython3 scripts/zip_safe_extract.py --self-test
\tpython3 scripts/verify_pack_signatures.py --packs-dir "$(V66_PACKS_DIR)"
\tpython3 scripts/verify_apk_keystore_permissions.py
\tpython3 scripts/verify_ui_attribute_duplicates.py --root .
\tnode scripts/test_v66_4_1_security_ui_hardening.mjs --repo-root . --self-test
\tpython3 scripts/dlp_cleanroom_gate.py --self-test
\tscripts/heavy_or_run.sh --pool cpu mix compile --force --warnings-as-errors
\tpython3 scripts/verify_sidecars.py
\tpython3 scripts/verify_attestation.py
\tpython3 scripts/mutation_verify.py
\tpython3 scripts/contract_fuzzer.py
\tpython3 scripts/verify_gates_wired.py
\tpython3 scripts/e2e_playwright_ui_verify.py --self-test
\tpython3 scripts/aegis_tamper_and_hygiene_gate.py --root x --git-diff "$(B)..HEAD"
"""

MUTATIONS = (
    ("snята строгая компиляция",
     lambda t: t.replace(
         "\tscripts/heavy_or_run.sh --pool cpu mix compile --force --warnings-as-errors\n", ""),
     "[RELEASE-MISSING-STRICT-COMPILE]"),
    ("сняты формальные гейты",
     lambda t: re.sub(r".*verify_formal_pin_is_verified.*\n", "", t),
     "[RELEASE-MISSING-FORMAL-GATES]"),
    ("сняты гейты приёма пакетов",
     lambda t: re.sub(
         r".*verify_(zip_intake_safety|pack_manifest_closure|package_lean_compiles).*\n", "", t),
     "[RELEASE-MISSING-PACK-GATES]"),
    ("сняты гейты Контура 3",
     lambda t: re.sub(r".*verify_(pack_signatures|apk_keystore_permissions|ui_attribute_duplicates).*\n", "", t),
     "[RELEASE-MISSING-APK-GATES]"),
    ("сняты мутации",
     lambda t: t.replace("\tpython3 scripts/mutation_verify.py\n", ""),
     "[RELEASE-MISSING-MUTATIONS]"),
    ("убран --git-diff у tamper guard",
     lambda t: t.replace(' --git-diff "$(B)..HEAD"', ""),
     "[RELEASE-TAMPER-NO-DIFF]"),
    ("убран E2E/Calm UI",
     lambda t: t.replace("\tpython3 scripts/e2e_playwright_ui_verify.py --self-test\n", ""),
     "[RELEASE-MISSING-E2E-UI]"),
)


def self_test() -> int:
    caught = 0
    for name, mutate, marker in MUTATIONS:
        with tempfile.TemporaryDirectory(prefix="relgate-") as td:
            p = Path(td) / "Makefile"
            p.write_text(GOOD, encoding="utf-8")
            if check(p):
                print(f"SELF_TEST_BASE_FAIL: {name}: {check(p)}")
                return 1
            p.write_text(mutate(GOOD), encoding="utf-8")
            hit = any(marker in x for x in check(p))
            print(f"{'RED_OK' if hit else 'MISS'} {name}: ожидался {marker}")
            if hit:
                caught += 1
    if caught != len(MUTATIONS):
        print(f"RELEASE_GATE_COMPLETENESS_SELF_TEST_FAIL mutations_caught={caught}/{len(MUTATIONS)}")
        return 1
    print(f"RELEASE_GATE_COMPLETENESS_SELF_TEST_PASS mutations_caught={caught}/{len(MUTATIONS)}")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--self-test", action="store_true")
    args = ap.parse_args()
    if args.self_test:
        return self_test()
    problems = check(MAKEFILE)
    if problems:
        print("RELEASE_GATE_COMPLETENESS_FAIL")
        for p in problems:
            print("  -", p)
        return 1
    print(f"RELEASE_GATE_COMPLETENESS_PASS: verify-release содержит {len(REQUIRED)} "
          f"критичных барьеров и Tamper Guard с --git-diff")
    return 0


if __name__ == "__main__":
    sys.exit(main())
