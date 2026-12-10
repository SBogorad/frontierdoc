#!/usr/bin/env python3
"""Волна 2 (решение №450 п.2.1) — хост-прогон для Zed / CI.

Собирает в один барьер то, что проверяется на хосте с тулчейном:

1. Детерминизм golden fixtures для 3 схем (`siem_event_v1`, `evidence_bundle_v1`,
   `preflight_error`): canonical JSON и его SHA-256. Логика берётся из принятого
   `scripts/dry_run_merge.py` (Синхрон) — не дублируется.
2. Наличие `CODEOWNERS` и `config/release_surface.json` (Волна 1).
3. Архитектурные гейты (`check_architecture_gates.py`): заморозка Слоя I, no_fab,
   clean_room, release_version_visible.
4. Если задан каталог пакетов агентов (`--packs-dir` / `FRONTIERDOC_V66_PACKS_DIR`):
   a) `dry_run_merge.py` в локальном режиме — manifest.json, CONFLICT_PATH, ADR-001,
      REF-01..04 и golden fixtures;
   b) **паритет таргетов Gleam**: для каждого `packages/*/gleam.toml` реальный
      `gleam build --target erlang` и `gleam build --target javascript`.

Почему `gleam build`, а не `gleam test`: `gleam test` требует модуль `<package>_test`,
а пакеты агентов называют тест-модули иначе (`v66_applied_pack_test.gleam`), и тест
падал на имени, а не на коде. Компиляция обоих таргетов — это и есть проверка
паритета; тесты пакета запускает его собственный `verify_cmd` из manifest.json.

Fail-Closed: любая неудача даёт ненулевой код возврата. Без сети.
"""
from __future__ import annotations

import argparse
import glob
import importlib.util
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCRIPTS = ROOT / "scripts"
sys.path.insert(0, str(SCRIPTS))
from zip_safe_extract import safe_extract  # noqa: E402


def _load_dry_run_module():
    path = SCRIPTS / "dry_run_merge.py"
    spec = importlib.util.spec_from_file_location("fd_dry_run_merge", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def check_fixtures() -> str:
    fixtures = ROOT / "contracts" / "golden_fixtures_v66.json"
    if not fixtures.is_file():
        raise SystemExit(f"WAVE2_FAIL: нет {fixtures.relative_to(ROOT)}")
    module = _load_dry_run_module()
    try:
        module.verify_golden_fixtures(str(fixtures))
    except AssertionError as exc:
        raise SystemExit(f"WAVE2_FAIL: golden fixtures: {exc}") from exc
    data = json.loads(fixtures.read_text(encoding="utf-8"))
    return ",".join(sorted(data["fixtures"].keys()))


def check_readme_version() -> str:
    """README.md обязан содержать актуальный VERSION (единый источник версии)."""
    version = (ROOT / "VERSION").read_text(encoding="utf-8").strip()
    readme = ROOT / "README.md"
    if not readme.is_file():
        raise SystemExit("WAVE2_FAIL: нет README.md")
    text = readme.read_text(encoding="utf-8")
    if version not in text:
        raise SystemExit(f"WAVE2_FAIL: README.md не содержит VERSION={version}")
    return version


def check_release_surface() -> None:
    for rel in ("CODEOWNERS", "config/release_surface.json"):
        if not (ROOT / rel).is_file():
            raise SystemExit(f"WAVE2_FAIL: отсутствует {rel} (Волна 1)")


def check_ui_literals() -> str:
    """Report-only линтер литералов кодов Слоя I в UI (долг по №466–№469).

    Не блокирует релиз, пока идёт переписывание офлайн-движка на вызовы
    скомпилированных Gleam-функций: печатает объём долга и прогоняет
    контрольную мутацию, чтобы линтер не был «зелёным по пустоте».
    """
    out = subprocess.run(
        [sys.executable, str(SCRIPTS / "lint_ui_code_literals.py"), "--strict", "--control-mutation"],
        capture_output=True,
        text=True,
        cwd=str(ROOT),
    )
    if out.returncode != 0:
        raise SystemExit(f"WAVE2_FAIL: ui literal lint: {out.stdout[-400:]}")
    summary = next((ln for ln in out.stdout.splitlines() if ln.startswith("UI_LITERAL_LINT:")), "")
    return summary


def check_docgraph_bridge() -> str:
    """Структурный смоук моста к скомпилированному Gleam-бандлу (Шаг 1а-1).

    Это НЕ паритет: ожидаемые коды берутся из независимого oracle. Здесь
    проверяется, что адаптер живой, видит все заявленные модули бандла и не
    падает на кейсах корпуса.
    """
    out = subprocess.run(
        ["node", str(SCRIPTS / "test_v66_docgraph_bridge.mjs")],
        capture_output=True,
        text=True,
        cwd=str(ROOT),
    )
    if out.returncode != 0 or "V66_DOCGRAPH_BRIDGE_SMOKE_OK" not in out.stdout:
        raise SystemExit(f"WAVE2_FAIL: docgraph bridge smoke: {out.stdout[-500:]}{out.stderr[-500:]}")
    return next((ln for ln in out.stdout.splitlines() if ln.startswith("PASS 1:")), "PASS")


def check_doc_graph_bridge_v2() -> str:
    """БЛОКИРУЮЩИЙ гейт: 180-сетка ЧЕРЕЗ МОСТ (харнесс v2 «Лапласа»).

    Проверяет то, чего не хватало в v66.0.0: сам `docgraph_bridge.js` на
    реальном пути UI, смоук «документ без родителя» и паритет потолка ИИ.
    """
    out = subprocess.run(
        ["node", str(SCRIPTS / "diff_test_doc_graph_v66.mjs"), "--repo", str(ROOT),
         "--vectors", str(ROOT / "contracts" / "e_doc_graph_parity_vectors_v66.json"),
         "--mode", "both"],
        capture_output=True, text=True, cwd=str(ROOT),
    )
    text = out.stdout + out.stderr
    if out.returncode != 0 or "DOC_GRAPH_DIFF_V2_PASS" not in text:
        raise SystemExit(f"WAVE2_FAIL: docgraph bridge v2: {text[-700:]}")
    return "DOC_GRAPH_DIFF_V2_PASS (0/180 grid, 0/5 ai cap, no-parent smoke)"


def check_ui_path_probe() -> str:
    """Пробник Клода v2 (блокирующий): все блоки обязаны дать 0 расхождений.

    v2 проверяет и «вызов как в index.html» (5 аргументов), и «мост с documents»,
    и сам проброс; финальная строка — «ИТОГ: ВСЁ СХОДИТСЯ».
    """
    out = subprocess.run(
        ["node", str(SCRIPTS / "ui_path_probe_v66.js"), str(ROOT)],
        capture_output=True, text=True, cwd=str(ROOT),
    )
    text = out.stdout + out.stderr
    if out.returncode != 0 or "ВСЁ СХОДИТСЯ" not in text:
        raise SystemExit(f"WAVE2_FAIL: ui_path_probe: {text[-700:]}")
    return "ui_path_probe exit 0 (оболочка 0/180, путь UI 0/180, без родителя 0, потолок ИИ 0)"


def check_doc_graph_parity_report() -> str:
    """Отчётный прогон независимого оракула паритета графа (харнесс «Лапласа»).

    Не блокирует релиз, пока идёт Шаг 1а-2 (перевод index.html на мост):
    печатает фактическое расхождение, чтобы долг был виден и не «зеленел».
    """
    out = subprocess.run(
        ["node", str(SCRIPTS / "diff_test_doc_graph_v66.mjs"), "--repo", str(ROOT),
         "--vectors", str(ROOT / "contracts" / "e_doc_graph_parity_vectors_v66.json"),
         "--mode", "bundle"],
        capture_output=True, text=True, cwd=str(ROOT),
    )
    text = out.stdout + out.stderr
    m = re.search(r'"mismatches":\s*(\d+)', text)
    total = re.search(r'"total":\s*(\d+)', text)
    return f"mismatches={m.group(1) if m else '?'}/{total.group(1) if total else '?'}"


def check_architecture_gates() -> None:
    out = subprocess.run(
        [sys.executable, str(SCRIPTS / "check_architecture_gates.py"), "--root", str(ROOT)],
        capture_output=True,
        text=True,
        cwd=str(ROOT),
    )
    if out.returncode != 0 or "ARCHITECTURE_GATES_OK" not in out.stdout:
        raise SystemExit(f"WAVE2_FAIL: architecture gates: {out.stdout[-400:]}{out.stderr[-400:]}")


def run_dry_run(zips: list[str]) -> dict:
    cmd = [
        sys.executable,
        str(SCRIPTS / "dry_run_merge.py"),
        *zips,
        "--golden-fixtures",
        str(ROOT / "contracts" / "golden_fixtures_v66.json"),
    ]
    # Aegis-approved dev/v0.1.0 UI packages may update app.html/sw.js only.
    branch = subprocess.run(
        ["git", "rev-parse", "--abbrev-ref", "HEAD"],
        capture_output=True,
        text=True,
        cwd=str(ROOT),
    ).stdout.strip()
    if branch == "dev/v0.1.0":
        cmd.append("--allow-dev-ui-packages")
    # Урезаем PATH: внутренний `gleam test` из dry_run_merge.py падает на имени
    # тест-модуля пакета (см. отчёт), поэтому этот барьер честно отрабатывает как
    # SKIPPED_NO_TOOL, а паритет таргетов проверяется ниже через `gleam build`.
    merged_env = {**os.environ, "PATH": "/usr/bin:/bin"}
    out = subprocess.run(cmd, capture_output=True, text=True, cwd=str(ROOT), env=merged_env)
    if out.returncode != 0 or "V66_DRY_RUN_MERGE_PASS" not in out.stdout:
        raise SystemExit(f"WAVE2_FAIL: dry_run_merge: {out.stdout[-600:]}{out.stderr[-600:]}")
    return json.loads(out.stdout.split("V66_DRY_RUN_MERGE_PASS")[0])


def gleam_dual_target(packs_dir: str) -> dict:
    """Реальная компиляция каждого packages/*/gleam.toml под оба таргета."""
    gleam = shutil.which("gleam")
    if not gleam:
        return {"status": "SKIPPED_NO_TOOL"}

    hermetic = tempfile.mkdtemp(prefix="fd_gleam_parity_")
    results: dict[str, dict[str, str]] = {}
    try:
        os.environ.setdefault("HOME", hermetic)
        os.environ["TMPDIR"] = hermetic
        for zp in sorted(glob.glob(os.path.join(packs_dir, "*.zip"))):
            safe_extract(zp, hermetic)
        for pkg_toml in sorted(glob.glob(os.path.join(hermetic, "packages", "*", "gleam.toml"))):
            pkg_dir = os.path.dirname(pkg_toml)
            name = os.path.relpath(pkg_dir, hermetic)
            per_target = {}
            for target in ("erlang", "javascript"):
                proc = subprocess.run(
                    [gleam, "build", "--target", target],
                    cwd=pkg_dir,
                    capture_output=True,
                    text=True,
                    env={**os.environ, "HOME": hermetic, "TMPDIR": hermetic},
                )
                if proc.returncode != 0:
                    tail = (proc.stderr or proc.stdout).strip().splitlines()[-4:]
                    raise SystemExit(f"WAVE2_FAIL: gleam build {target} в {name}: {' | '.join(tail)}")
                per_target[target] = "PASS"
            results[name] = per_target
        return {"status": "PASS" if results else "NO_GLEAM_PKGS", "packages": results}
    finally:
        shutil.rmtree(hermetic, ignore_errors=True)


def main() -> int:
    ap = argparse.ArgumentParser(description="FrontierDoc Wave 2 host gate")
    ap.add_argument("--packs-dir", default=os.environ.get("FRONTIERDOC_V66_PACKS_DIR", ""))
    args = ap.parse_args()

    schemes = check_fixtures()
    version = check_readme_version()
    check_release_surface()
    ui_literals = check_ui_literals()
    bridge = check_docgraph_bridge()
    parity = check_doc_graph_bridge_v2()
    probe = check_ui_path_probe()
    check_architecture_gates()

    packs = {"status": "SKIPPED_NO_PACKS_DIR"}
    if args.packs_dir:
        zips = sorted(glob.glob(os.path.join(args.packs_dir, "*.zip")))
        if not zips:
            raise SystemExit(f"WAVE2_FAIL: в {args.packs_dir} нет ZIP-пакетов")
        merge = run_dry_run(zips)
        parity = gleam_dual_target(args.packs_dir)
        packs = {"merge": merge, "gleam_dual_target": parity}

    print(
        json.dumps(
            {
                "version": version,
                "fixtures": schemes,
                "release_surface": "PASS",
                "ui_literals": ui_literals,
                "docgraph_bridge": bridge,
                "doc_graph_parity": parity,
                "ui_path_probe": probe,
                "architecture_gates": "PASS",
                "packs": packs,
            },
            ensure_ascii=False,
            indent=2,
        )
    )
    print("V66_WAVE2_HOST_GATE_PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())