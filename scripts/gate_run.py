#!/usr/bin/env python3
"""Evidence-раннер гейтов контура Hermes (ставка 1 плана развития).

Прогоняет фиксированный набор гейтов, снимает код возврата КАЖДОГО гейта
напрямую из процесса (без пайпов и `tail` — именно через пайп в прошлом
родилось ложное «format чисто»), и пишет evidence-запись:

    acceptance/gate_evidence/<id>.json

Окружение (по требованию владельца): все гейты идут через `mise exec`, то
есть версии инструментов берутся из `mise.toml` репозитория, а не из PATH
вызывающего шелла; CPU-тяжёлые (mix/gleam) дополнительно проходят через
машинный семафор `scripts/heavy_or_run.sh --pool cpu` (правило №627: всё
CPU-тяжёлое — в одном пуле). По умолчанию строгий режим `HEAVY_REQUIRE=1`:
«зелёный без семафора» обманчив.

Использование:
    python3 scripts/gate_run.py                      # все гейты, запись в acceptance/
    python3 scripts/gate_run.py --gates test,format  # подмножество (вердикт PARTIAL)
    python3 scripts/gate_run.py --allow-fail         # запись красного прогона (errata)
    python3 scripts/gate_run.py --no-write           # без записи на диск
    python3 scripts/gate_run.py --pool beam          # другой пул семафора
    python3 scripts/gate_run.py --no-require-heavy   # мягкий режим семафора
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import shutil
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT_DIR = ROOT / "acceptance" / "gate_evidence"
SCHEMA = "frontierdoc_gate_evidence_v1"
HEAVY_WRAPPER = "scripts/heavy_or_run.sh"

# (имя, argv, дополнительное окружение, описание, тяжёлый ли)
GATES: list[tuple[str, list[str], dict[str, str], str, bool]] = [
    ("compile", ["mix", "compile", "--warnings-as-errors"], {"MIX_ENV": "test"},
     "компиляция без предупреждений", True),
    ("test", ["mix", "test"], {}, "полный прогон тестов", True),
    ("credo", ["mix", "credo", "--strict"], {}, "статический анализ", True),
    ("format", ["mix", "format", "--check-formatted"], {}, "форматирование", True),
    ("sobelow", ["mix", "sobelow"], {}, "поиск уязвимостей", True),
    ("invariants", ["python3", "scripts/verify_security_invariants.py"], {},
     "инварианты безопасности ↔ негативные тесты", False),
]


def git(*args: str) -> str:
    proc = subprocess.run(["git", *args], cwd=ROOT, capture_output=True, text=True)
    return proc.stdout.strip() if proc.returncode == 0 else ""


def tool_version(argv: list[str]) -> str:
    try:
        proc = subprocess.run(argv, cwd=ROOT, capture_output=True, text=True, timeout=60)
    except Exception as exc:  # noqa: BLE001
        return f"unavailable ({type(exc).__name__})"
    out = (proc.stdout or proc.stderr or "").strip().splitlines()
    return out[-1].strip() if out else "unknown"


def repo_context() -> dict:
    dirty = subprocess.run(["git", "status", "--porcelain"], cwd=ROOT, capture_output=True, text=True)
    dirty_count = len([l for l in dirty.stdout.splitlines() if l.strip()])
    return {
        # Абсолютный путь машины в запись не попадает (clean-room DLP-гейт):
        # только имя рабочего каталога.
        "worktree": ROOT.name,
        "branch": git("branch", "--show-current"),
        "head": git("rev-parse", "HEAD"),
        "tree": git("rev-parse", "HEAD^{tree}"),
        "dirty_files": dirty_count,
    }


def toolchain() -> dict:
    return {
        "mise": tool_version(["mise", "--version"]),
        "elixir": tool_version(["mise", "exec", "--", "elixir", "--version"]),
        "mix": tool_version(["mise", "exec", "--", "mix", "--version"]),
        "otp": tool_version(["mise", "exec", "--", "erl", "-noshell", "-eval",
                             "io:format(\"~s\",[erlang:system_info(otp_release)]), halt()."]),
        "gleam": tool_version(["mise", "exec", "--", "gleam", "--version"]),
        "heavy": tool_version(["mise", "exec", "--", "heavy", "--version"]),
        "python": tool_version([sys.executable, "--version"]),
        "git": tool_version(["git", "--version"]),
    }


def gate_argv(argv: list[str], heavy: bool, pool: str) -> list[str]:
    if heavy:
        return ["mise", "exec", "--", HEAVY_WRAPPER, "--pool", pool, *argv]
    return ["mise", "exec", "--", *argv]


def printable_command(argv: list[str], extra_env: dict[str, str], heavy: bool, pool: str) -> str:
    shown = ["python3" if a == sys.executable else a for a in argv]
    prefix = f"mise exec -- {HEAVY_WRAPPER} --pool {pool} " if heavy else "mise exec -- "
    env_part = " ".join(f"{k}={v}" for k, v in sorted(extra_env.items()))
    return (env_part + " " if env_part else "") + prefix + " ".join(shown)


def run_gate(name: str, argv: list[str], extra_env: dict[str, str], description: str,
             heavy: bool, pool: str, require_heavy: bool) -> dict:
    env = dict(os.environ)
    env.update(extra_env)
    if heavy and require_heavy:
        env["HEAVY_REQUIRE"] = "1"
    exec_argv = gate_argv(argv, heavy, pool)
    command = printable_command(argv, extra_env, heavy, pool)
    started = time.monotonic()
    try:
        proc = subprocess.run(exec_argv, cwd=ROOT, capture_output=True, env=env)
        rc = proc.returncode
        output = (proc.stdout or b"") + (proc.stderr or b"")
        error = None
    except FileNotFoundError as exc:
        rc = 127
        output = str(exc).encode()
        error = "command_not_found"
    duration_ms = int((time.monotonic() - started) * 1000)
    text = output.decode("utf-8", errors="replace").strip()
    # Санитизация: локальные пути машины в уликах не хранятся.
    text = text.replace(str(ROOT), "<repo>").replace(str(Path.home()), "~")
    tail = text.splitlines()[-3:]
    return {
        "gate": name,
        "description": description,
        "command": command,
        "via": "mise+heavy" if heavy else "mise",
        "pool": pool if heavy else None,
        "rc": rc,
        "duration_ms": duration_ms,
        "output_sha256": hashlib.sha256(output).hexdigest(),
        "output_bytes": len(output),
        "output_tail": tail,
        "error": error,
    }


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--gates", default="", help="через запятую: подмножество гейтов")
    ap.add_argument("--id", default="", help="явный id записи")
    ap.add_argument("--out-dir", default=str(OUT_DIR))
    ap.add_argument("--pool", default="cpu", help="пул семафора heavy для тяжёлых гейтов")
    ap.add_argument("--no-require-heavy", action="store_true",
                    help="мягкий режим: не требовать наличия heavy")
    ap.add_argument("--no-write", action="store_true")
    ap.add_argument("--allow-fail", action="store_true",
                    help="не возвращать ненулевой код на красном прогоне (запись всё равно RED)")
    args = ap.parse_args()

    requested = [g.strip() for g in args.gates.split(",") if g.strip()]
    known = {name for name, *_ in GATES}
    unknown = [g for g in requested if g not in known]
    if unknown:
        print(f"GATE_RUN_FAIL unknown_gates={unknown} known={sorted(known)}", file=sys.stderr)
        return 2

    selected = [g for g in GATES if not requested or g[0] in requested]

    # Self-check «гейты подключены»: mise и обёртка семафора обязаны существовать.
    missing = []
    if shutil.which("mise") is None:
        missing.append("mise")
    if any(g[4] for g in selected) and not (ROOT / HEAVY_WRAPPER).is_file():
        missing.append(HEAVY_WRAPPER)
    if missing:
        print(f"GATE_RUN_FAIL environment_missing={missing}", file=sys.stderr)
        return 2

    created = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    ctx = repo_context()
    record_id = args.id or f"GE-{datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ')}-{ctx['head'][:7]}"

    results = [
        run_gate(name, argv, env, desc, heavy, args.pool, not args.no_require_heavy)
        for name, argv, env, desc, heavy in selected
    ]

    passed = sum(1 for r in results if r["rc"] == 0)
    failed = len(results) - passed
    full_set = len(results) == len(GATES)
    if failed:
        verdict = "RED"
    elif full_set:
        verdict = "GREEN"
    else:
        verdict = "PARTIAL"

    record = {
        "schema": SCHEMA,
        "id": record_id,
        "created_at_utc": created,
        "repo": ctx,
        "toolchain": toolchain(),
        "environment": {
            "tool_versions_source": "mise exec (mise.toml репозитория)",
            "semaphore": f"{HEAVY_WRAPPER} --pool {args.pool}",
            "heavy_required": not args.no_require_heavy,
        },
        "gates_requested": requested or [g[0] for g in GATES],
        "gates": results,
        "summary": {"total": len(results), "passed": passed, "failed": failed, "full_set": full_set},
        "verdict": verdict,
        "note": "Код возврата снят напрямую из процесса (без пайпов). Проверка: перезапустить гейты и сверить rc.",
    }

    if not args.no_write:
        out_dir = Path(args.out_dir)
        out_dir.mkdir(parents=True, exist_ok=True)
        path = out_dir / f"{record_id}.json"
        path.write_text(json.dumps(record, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        record_path = str(path.relative_to(ROOT))
    else:
        record_path = "(не записано)"

    print(
        f"GATE_RUN id={record_id} verdict={verdict} gates={passed}/{len(results)} "
        f"failed={failed} record={record_path}"
    )
    for r in results:
        if r["rc"] != 0:
            print(f"  FAIL gate={r['gate']} rc={r['rc']} tail={r['output_tail']}")

    if failed and not args.allow_fail:
        return 1
    if verdict == "PARTIAL" and not args.allow_fail:
        return 3
    return 0


if __name__ == "__main__":
    sys.exit(main())
