#!/usr/bin/env python3
"""Evidence-раннер гейтов (ставка 1 плана развития контура Hermes).

Прогоняет фиксированный набор гейтов, снимает код возврата КАЖДОГО гейта
напрямую из процесса (без пайпов и `tail` — именно через пайп в прошлом
родилось ложное «format чисто»), и пишет evidence-запись:

    acceptance/gate_evidence/<id>.json

Запись содержит: команду, rc, длительность, sha256 и размер вывода каждого
гейта, git-контекст (ветка, HEAD, tree, число грязных файлов), версии
инструментов и вердикт. Отчёт в «Беседе» ссылается на id записи — проверяющий
может перезапустить гейты и сверить.

Использование:
    python3 scripts/gate_run.py                      # все гейты, запись в acceptance/
    python3 scripts/gate_run.py --gates test,format  # подмножество (вердикт PARTIAL)
    python3 scripts/gate_run.py --allow-fail        # запись красного прогона (errata)
    python3 scripts/gate_run.py --no-write           # без записи на диск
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

# (имя, argv, дополнительное окружение, описание)
GATES: list[tuple[str, list[str], dict[str, str], str]] = [
    ("compile", ["mix", "compile", "--warnings-as-errors"], {"MIX_ENV": "test"},
     "компиляция без предупреждений"),
    ("test", ["mix", "test"], {}, "полный прогон тестов"),
    ("credo", ["mix", "credo", "--strict"], {}, "статический анализ"),
    ("format", ["mix", "format", "--check-formatted"], {}, "форматирование"),
    ("sobelow", ["mix", "sobelow"], {}, "поиск уязвимостей"),
    ("invariants", [sys.executable, "scripts/verify_security_invariants.py"], {},
     "инварианты безопасности ↔ негативные тесты"),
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
        "elixir": tool_version(["elixir", "--version"]),
        "mix": tool_version(["mix", "--version"]),
        "otp": tool_version(["erl", "-noshell", "-eval", "io:format(\"~s\",[erlang:system_info(otp_release)]), halt()."]),
        "python": tool_version([sys.executable, "--version"]),
        "git": tool_version(["git", "--version"]),
    }


def run_gate(name: str, argv: list[str], extra_env: dict[str, str], description: str) -> dict:
    env = dict(os.environ)
    env.update(extra_env)
    printable = ["python3" if a == sys.executable else a for a in argv]
    command = " ".join([f"{k}={v}" for k, v in sorted(extra_env.items())] + printable)
    started = time.monotonic()
    try:
        proc = subprocess.run(argv, cwd=ROOT, capture_output=True, env=env)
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

    # Self-check «гейты подключены»: команда каждого гейта обязана существовать.
    missing_bins = sorted({g[1][0] for g in selected if shutil.which(g[1][0]) is None})
    if missing_bins:
        print(f"GATE_RUN_FAIL gate_binaries_missing={missing_bins}", file=sys.stderr)
        return 2

    created = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    ctx = repo_context()
    record_id = args.id or f"GE-{datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ')}-{ctx['head'][:7]}"

    results = [run_gate(name, argv, env, desc) for name, argv, env, desc in selected]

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
