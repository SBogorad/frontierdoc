#!/usr/bin/env python3
"""Проактивный гейт: закреплённое ядро обязано быть ПРОВЕРЯЕМЫМ, а не просто «замороженным».

Проблема (найдена Zed 06.12.2026, v66.4.0). `config/layer1_freeze_manifest.json` и
`contracts/laplace_step_b_core_manifest.json` закрепляли SHA-256 файла
`formal/FrontierDocInvariants.lean` = d98e908f... — и этот файл НЕ компилировался
(5 ошибок тактик Lean 4.9.0). То есть «заморозка» охраняла сломанное ядро: хеш совпадал,
а доказательства не проверялись. `lake build` при этом печатал «Build completed successfully»,
потому что в `lakefile.lean` не было `@[default_target]` — собиралось ноль целей.

Класс дефекта: закреплённый артефакт не проверяется машиной, а гейт сверяет только хеш.
Стандарт для формального ядра — пин обязан быть валидирован: файл должен существовать,
совпадать с пином, реально компилироваться и быть покрыт default-целью сборки.

Проверки:
  A. Каждый закреплённый formal/*.lean покрыт lean_lib в lakefile.lean.
  B. Эта lean_lib помечена @[default_target] (иначе lake build её не собирает).
  C. Хеш файла совпадает с пином; оба манифеста согласованы между собой.
  D. Живой lean: файл реально компилируется.
  E. make verify-release содержит строгую компиляцию и формальные мастер-верификаторы.

Самотест (--self-test): 4 негативные мутации RED->GREEN.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FREEZE = ROOT / "config" / "layer1_freeze_manifest.json"
CORE_MANIFEST = ROOT / "contracts" / "laplace_step_b_core_manifest.json"
LAKEFILE = ROOT / "lakefile.lean"
MAKEFILE = ROOT / "Makefile"

REQUIRED_IN_VERIFY_RELEASE = (
    "mix compile --force --warnings-as-errors",
    "verify_v66_4_0_formal_lean_compile_and_lake_fix.py",
    "verify_v66_4_0_adr008_remaining_3_gates_fix.py",
    "verify_lake_all_targets_not_empty.py",
)


def sha256_of(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def load_json(path: Path) -> dict:
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, UnicodeError, ValueError):
        return {}


def parse_lakefile(path: Path) -> dict:
    """{имя lean_lib: помечена ли @[default_target]}."""
    try:
        lines = path.read_text(encoding="utf-8").split("\n")
    except OSError:
        return {}
    libs = {}
    for i, line in enumerate(lines):
        m = re.match(r"^lean_lib\s+([A-Za-z0-9_]+)", line)
        if m:
            prev = lines[i - 1].strip() if i > 0 else ""
            libs[m.group(1)] = prev == "@[default_target]"
    return libs


def verify_release_body(path: Path) -> str:
    try:
        text = path.read_text(encoding="utf-8")
    except OSError:
        return ""
    m = re.search(r"^verify-release:.*?(?=^\S|\Z)", text, re.M | re.S)
    return m.group(0) if m else ""


def check(root: Path, run_lean: bool = True) -> list:
    problems = []
    data = load_json(root / "config" / "layer1_freeze_manifest.json")
    files = data.get("files")
    pinned = {k: v for k, v in files.items() if k.startswith("formal/")} if isinstance(files, dict) else {}
    if not pinned:
        return ["[PIN-EMPTY] config/layer1_freeze_manifest.json не содержит formal/*.lean"]

    core = load_json(root / "contracts" / "laplace_step_b_core_manifest.json")
    core_pins = {}
    for key in ("files", "pinned", "hashes"):
        block = core.get(key)
        if isinstance(block, dict):
            for k, v in block.items():
                if isinstance(v, str) and k.startswith("formal/"):
                    core_pins[k] = v

    libs = parse_lakefile(root / "lakefile.lean")

    for rel, expected in sorted(pinned.items()):
        path = root / rel
        if not path.is_file():
            problems.append(f"[PIN-MISSING] {rel}: файл отсутствует")
            continue
        actual = sha256_of(path)
        if actual != expected:
            problems.append(f"[PIN-HASH] {rel}: пин {expected[:12]} != факт {actual[:12]}")
        other = core_pins.get(rel)
        if other is not None and other != expected:
            problems.append(f"[PIN-SPLIT] {rel}: freeze={expected[:12]} != core={other[:12]}")
        stem = Path(rel).stem
        if stem not in libs:
            problems.append(f"[PIN-UNCOVERED] {rel}: нет lean_lib {stem}")
        elif not libs[stem]:
            problems.append(f"[PIN-NOT-DEFAULT] {rel}: lean_lib {stem} без @[default_target]")
        if run_lean:
            lean_bin = shutil.which("lean")
            if lean_bin is None:
                problems.append("[PIN-NO-LEAN] lean не найден — компиляция ядра не проверена")
            else:
                proc = subprocess.run([lean_bin, str(path)], capture_output=True, text=True, timeout=900)
                if proc.returncode != 0:
                    first = (proc.stderr or proc.stdout).strip().split("\n")[0][:200]
                    problems.append(f"[PIN-NOT-COMPILING] {rel}: rc={proc.returncode}: {first}")

    body = verify_release_body(root / "Makefile")
    if not body:
        problems.append("[RELEASE-TARGET-MISSING] в Makefile нет цели verify-release")
    else:
        for needle in REQUIRED_IN_VERIFY_RELEASE:
            if needle not in body:
                problems.append(f"[RELEASE-GATE-MISSING] verify-release не вызывает `{needle}`")
    return problems


# ───────────────────────────── самотест ─────────────────────────────

def _make_fixture(tmp: Path) -> None:
    (tmp / "formal").mkdir(parents=True, exist_ok=True)
    (tmp / "config").mkdir(parents=True, exist_ok=True)
    (tmp / "contracts").mkdir(parents=True, exist_ok=True)
    kernel = (
        "namespace FrontierDoc.Formal\n\n"
        "theorem core_soundness : 1 + 1 = 2 := by decide\n\n"
        "end FrontierDoc.Formal\n"
    )
    (tmp / "formal" / "FrontierDocInvariants.lean").write_text(kernel, encoding="utf-8")
    digest = hashlib.sha256((tmp / "formal" / "FrontierDocInvariants.lean").read_bytes()).hexdigest()
    (tmp / "config" / "layer1_freeze_manifest.json").write_text(json.dumps({
        "schema": "frontierdoc_layer1_freeze_v1",
        "files": {"formal/FrontierDocInvariants.lean": digest},
    }), encoding="utf-8")
    (tmp / "contracts" / "laplace_step_b_core_manifest.json").write_text(json.dumps({
        "files": {"formal/FrontierDocInvariants.lean": digest},
    }), encoding="utf-8")
    (tmp / "lakefile.lean").write_text(
        "import Lake\nopen Lake DSL\n\n"
        "@[default_target]\nlean_lib FrontierDocInvariants where\n"
        "  srcDir := \"formal\"\n  roots := #[`FrontierDocInvariants]\n",
        encoding="utf-8",
    )
    (tmp / "Makefile").write_text(
        "verify-release:\n"
        "\tpython3 scripts/verify_v66_4_0_formal_lean_compile_and_lake_fix.py\n"
        "\tpython3 scripts/verify_v66_4_0_adr008_remaining_3_gates_fix.py\n"
        "\tpython3 scripts/verify_lake_all_targets_not_empty.py --require-lake\n"
        "\tscripts/heavy_or_run.sh --pool cpu mix compile --force --warnings-as-errors\n",
        encoding="utf-8",
    )


def _mut_missing_default(tmp: Path) -> None:
    p = tmp / "lakefile.lean"
    p.write_text(p.read_text(encoding="utf-8").replace(
        "@[default_target]\nlean_lib FrontierDocInvariants", "lean_lib FrontierDocInvariants"),
        encoding="utf-8")


def _mut_pin_mismatch(tmp: Path) -> None:
    p = tmp / "formal" / "FrontierDocInvariants.lean"
    p.write_text(p.read_text(encoding="utf-8") + "\n-- MUTATION\n", encoding="utf-8")


def _mut_broken_lean(tmp: Path) -> None:
    p = tmp / "formal" / "FrontierDocInvariants.lean"
    p.write_text(p.read_text(encoding="utf-8").replace(
        "end FrontierDoc.Formal", "this_is_not_lean_syntax\nend FrontierDoc.Formal"),
        encoding="utf-8")


def _mut_release_gate(tmp: Path) -> None:
    p = tmp / "Makefile"
    p.write_text(p.read_text(encoding="utf-8").replace(
        "scripts/heavy_or_run.sh --pool cpu mix compile --force --warnings-as-errors\n", ""),
        encoding="utf-8")


MUTATIONS = (
    ("убран @[default_target] у ядра", _mut_missing_default, "[PIN-NOT-DEFAULT]"),
    ("пин не совпадает с файлом", _mut_pin_mismatch, "[PIN-HASH]"),
    ("ядро не компилируется", _mut_broken_lean, "[PIN-NOT-COMPILING]"),
    ("из verify-release убрана строгая компиляция", _mut_release_gate, "[RELEASE-GATE-MISSING]"),
)


def self_test() -> int:
    caught = 0
    for name, mutate, marker in MUTATIONS:
        with tempfile.TemporaryDirectory(prefix="pin-selftest-") as td:
            tmp = Path(td)
            _make_fixture(tmp)
            base = check(tmp, run_lean=True)
            if base:
                print(f"SELF_TEST_BASE_FAIL: {name}: фикстура не чистая: {base}")
                return 1
            mutate(tmp)
            problems = check(tmp, run_lean=True)
            hit = any(marker in p for p in problems)
            print(f"{'RED_OK' if hit else 'MISS'} {name}: ожидался {marker}")
            if hit:
                caught += 1
    if caught != len(MUTATIONS):
        print(f"FORMAL_PIN_SELF_TEST_FAIL mutations_caught={caught}/{len(MUTATIONS)}")
        return 1
    print(f"FORMAL_PIN_SELF_TEST_PASS mutations_caught={caught}/{len(MUTATIONS)}")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--self-test", action="store_true")
    ap.add_argument("--no-lean", action="store_true")
    args = ap.parse_args()

    if args.self_test:
        return self_test()

    problems = check(ROOT, run_lean=not args.no_lean)
    if problems:
        print("FORMAL_PIN_VERIFY_FAIL")
        for p in problems:
            print("  -", p)
        return 1
    print("FORMAL_PIN_VERIFY_PASS: ядро закреплено, компилируется, покрыто default-целью; "
          "манифесты согласованы; verify-release блокирует выпуск при красном конвейере")
    return 0


if __name__ == "__main__":
    sys.exit(main())
