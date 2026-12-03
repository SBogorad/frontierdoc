#!/usr/bin/env python3
"""Каждый рабочий гейт обязан быть подключён — иначе он декорация.

За ночь 2–3 декабря это повторилось четыре раза: гейт sidecar, гейт версии,
финализатор и verify_attestation существовали, но не вызывались ни из
конвейера, ни из CI. Каждый раз работа была сделана, и каждый раз она не
защищала ничего.

Правило: если скрипт `scripts/verify_*.py` / `test_*.mjs` возвращает 0 на
текущем дереве, он обязан упоминаться в deepseek_flash_build_verify.sh или
.github/workflows/ci.yml. Скрипты, требующие окружения (APK, ключи, ZIP),
перечисляются в ALLOW_UNWIRED с причиной.

Запуск:
    python3 scripts/verify_gates_wired.py           # проверка
    python3 scripts/verify_gates_wired.py --list    # только показать
"""
from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCRIPTS = ROOT / "scripts"
PIPELINE = SCRIPTS / "deepseek_flash_build_verify.sh"
CI = ROOT / ".github" / "workflows" / "ci.yml"

# Гейты, которым нужны артефакты или ключи вне дерева. Причина обязательна.
ALLOW_UNWIRED = {
    "verify_attestation.py": "нужна аттестация свежего дерева; вызывается финализатором",
    "verify_v66_1_archimedes_pack.py": "проверяет изолированный пакет, не дерево продукта",
    "verify_v66_1_bus_invariants_pack.py": "проверяет изолированный пакет, не дерево продукта",
    "verify_v66_2_formal_cleanup_pack.py": "проверяет изолированный пакет (запуск — verify_v66_2_packs_in_tree.sh)",
    "verify_v66_2_supply_chain_deny_pack.py": "проверяет изолированный пакет (запуск — verify_v66_2_packs_in_tree.sh)",
    "verify_v66_2_1_adr008_step_a_pack.py": "проверяет изолированный пакет ADR-008 (manifest в contracts/, запуск на копии пакета)",
    "verify_v66_2_2_adr008_step_b_core_pack.py": "проверяет изолированный пакет замен ядра ADR-008 Шаг B",
    "verify_release_version.py": "требует релизную ветку; вызывается финализатором",
    "verify_gates_wired.py": "этот скрипт",
}

NAME_RE = re.compile(r"^(verify_.*\.py|test_.*\.mjs)$")


def wired_names() -> set[str]:
    text = ""
    for path in (PIPELINE, CI):
        if path.is_file():
            text += path.read_text(encoding="utf-8")
    return {m.group(0) for m in re.finditer(r"[\w./-]+\.(?:py|mjs)", text)}


def gate_names() -> list[str]:
    return sorted(p.name for p in SCRIPTS.iterdir() if p.is_file() and NAME_RE.match(p.name))


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--list", action="store_true", help="только показать список")
    args = ap.parse_args()

    wired = {Path(w).name for w in wired_names()}
    gates = gate_names()
    unwired = [g for g in gates if g not in wired]

    if args.list:
        for g in gates:
            mark = "OK  " if g in wired else ("SKIP" if g in ALLOW_UNWIRED else "MISS")
            print(f"  {mark} {g}")
        return 0

    unexplained = [g for g in unwired if g not in ALLOW_UNWIRED]
    if unexplained:
        print("GATES_NOT_WIRED: рабочие гейты не вызываются ни из конвейера, ни из CI:")
        for g in unexplained:
            print(f"  - {g}")
        print("Подключите их или внесите в ALLOW_UNWIRED с причиной.")
        return 1

    print(f"GATES_WIRED_OK: {len(gates) - len(unwired)} подключено, "
          f"{len(unwired)} с объяснённой причиной")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
