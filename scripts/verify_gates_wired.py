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
    # Исторические скрипты v54: на текущем дереве возвращают rc=1 (устарели),
    # в конвейер не входят и не должны входить. Техдолг: удалить или починить
    # в отдельной задаче — не молча (находка Zed №758).
    "v54_2_sync_verify.py": "исторический скрипт v54, на текущем дереве rc=1, не в конвейере",
    "v54_route_verify.py": "исторический скрипт v54, на текущем дереве rc=1, не в конвейере",
}

# Имена гейтов. Раньше сюда попадали только verify_*.py и test_*.mjs, из-за чего
# новые гейты с другими именами (например verdict_binding.py, *_gate.py) не
# проверялись вовсе — то есть могли быть декорацией (находка Zed №758).
NAME_RE = re.compile(
    r"^(verify_.*\.py|test_.*\.mjs|.*_gate\.py|.*_verify\.py|verdict_.*\.py)$"
)


def is_gate_name(name: str) -> bool:
    return bool(NAME_RE.match(name))


def self_test() -> int:
    """Негативный самотест детектора: гейт без подключения обязан быть найден."""
    must_detect = [
        "verify_attestation.py", "test_v66_assistant_gate_panel.mjs",
        "verify_v66_3_2_ui_apk_wiring_gate.py", "verdict_binding.py",
        "release_transition_gate.py", "aegis_tamper_and_hygiene_gate.py",
    ]
    # Не гейты: сборщики/утилиты. mutation_verify.py — гейт по смыслу и подключён,
    # поэтому в must_ignore не входит.
    must_ignore = ["build_attestation.py", "source_tree_hash.py", "heavy_or_run.sh",
                   "normalize_agent_pack.py", "sign_zip_detached.py"]
    bad = [n for n in must_detect if not is_gate_name(n)]
    wrongly = [n for n in must_ignore if is_gate_name(n)]
    if bad or wrongly:
        print("GATES_WIRED_SELF_TEST_FAIL")
        for n in bad:
            print(f"  не распознан как гейт: {n}")
        for n in wrongly:
            print(f"  ошибочно распознан как гейт: {n}")
        return 1
    print(f"GATES_WIRED_SELF_TEST_PASS detected={len(must_detect)}/{len(must_detect)} ignored={len(must_ignore)}/{len(must_ignore)}")
    return 0


MAKEFILE = ROOT / "Makefile"


def wired_names() -> set[str]:
    text = ""
    # Makefile тоже место подключения: verify-release вызывает часть гейтов
    # напрямую (dlp_cleanroom_gate.py, verify-wiring и др.). Без него гейт
    # связности давал ложные срабатывания (находка Zed №758).
    for path in (PIPELINE, CI, MAKEFILE):
        if path.is_file():
            text += path.read_text(encoding="utf-8")
    return {m.group(0) for m in re.finditer(r"[\w./-]+\.(?:py|mjs)", text)}


def gate_names() -> list[str]:
    return sorted(p.name for p in SCRIPTS.iterdir() if p.is_file() and NAME_RE.match(p.name))


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--self-test", action="store_true", help="негативный самотест детектора имён гейтов")
    ap.add_argument("--list", action="store_true", help="только показать список")
    args = ap.parse_args()
    if args.self_test:
        return self_test()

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
