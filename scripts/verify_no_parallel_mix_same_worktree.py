#!/usr/bin/env python3
"""Проактивный гейт: параллельные mix-команды не должны делить один worktree.

Проблема (найдена 06.12.2026 в v66.4.0): 25 падений `mix test` возникли не от
кода, а от гонки двух процессов в ОДНОМ worktree — `mix compile --force` (dev)
и `mix test` (test) писали в общий `_build/`. `scripts/heavy_or_run.sh`
сериализует слоты machine-wide, но не знает про worktree, а в офлайн-режиме
(degraded mode) вообще запускает команду напрямую. Гейта на этот класс
дефектов не было.

Гейт работает в двух режимах:

1. Статический (по умолчанию, `--check-wiring [файлы...]`): каждая строка с
   `mix compile` / `mix test` / `mix deps.get` в `Makefile` и
   `scripts/deepseek_flash_build_verify.sh` обязана быть обёрнута либо этим
   скриптом (per-worktree flock), либо `heavy_or_run.sh`. Явная пометка
   worktree (`--acquire`, `--worktree`, `--root`, `# worktree`) отличает
   per-worktree-safe обёртку от machine-wide наследия. Голая команда ->
   `UNGUARDED_MIX` и ненулевой код.

2. Динамический (`--acquire <worktree> [-- команда]`): неблокирующий flock по
   хешу абсолютного пути worktree (то есть по реальному `_build/`). Второй
   параллельный запуск печатает `MIX_WORKTREE_BUSY` и уходит с кодом 75,
   не дожидаясь завершения первого. Замок освобождается в `finally` и ОС
   при выходе процесса. Разные worktree не блокируют друг друга.

Самотест (`--self-test`): 3 негативные мутации RED->GREEN (вторая mix-команда
в том же worktree; незавёрнутая строка `mix compile`; снятый маркер guard с
обёрнутой строки) + позитивный контроль изоляции разных worktree.
Фикстуры живут в /tmp; реальные файлы дерева самотест не трогает.
"""
from __future__ import annotations

import argparse
import fcntl
import hashlib
import os
import re
import select
import signal
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PIPELINE = ROOT / "scripts" / "deepseek_flash_build_verify.sh"
MAKEFILE = ROOT / "Makefile"
DEFAULT_WIRING_FILES = (MAKEFILE, PIPELINE)

GUARD_MARKER = "verify_no_parallel_mix_same_worktree.py"
HEAVY_WRAPPER = "heavy_or_run.sh"
WORKTREE_MARKER_RE = re.compile(r"--acquire\b|--worktree\b|--root\b|#\s*worktree", re.I)
MIX_CMD_RE = re.compile(r"(?<![\w-])mix\s+(?:compile|test|deps\.get)\b")
BUSY_EXIT = 75  # os.EX_TEMPFAIL: «ресурс занят, повторите позже»
READY_TIMEOUT_SEC = 10.0


class WorktreeBusy(RuntimeError):
    """Другой процесс уже держит _build этого worktree."""


def lock_path(root: Path) -> Path:
    """Имя lock-файла по каноническому пути worktree."""
    key = hashlib.sha256(str(root.resolve()).encode("utf-8")).hexdigest()[:24]
    base = Path(os.environ.get("TMPDIR", "/tmp"))
    return base / f"frontierdoc_mix_{key}.lock"


def acquire(root: Path) -> int:
    """Взять неблокирующий per-worktree flock; вернуть fd, который надо нести."""
    path = lock_path(root)
    path.parent.mkdir(parents=True, exist_ok=True)
    fd = os.open(path, os.O_CREAT | os.O_RDWR, 0o600)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError as exc:
        os.close(fd)
        raise WorktreeBusy(
            f"другой mix-процесс уже владеет worktree {root.resolve()} "
            f"(_build/ общий); lock={path}"
        ) from exc
    return fd


def release(fd: int) -> None:
    """Явное освобождение; при аварийном выходе fd закроет ОС."""
    os.close(fd)


def wrapper_kind(line: str) -> str:
    """Тип обёртки mix-команды: guard / heavy-worktree / heavy-legacy / none."""
    if GUARD_MARKER in line:
        return "guard"
    if HEAVY_WRAPPER in line:
        return "heavy-worktree" if WORKTREE_MARKER_RE.search(line) else "heavy-legacy"
    return "none"


def check_wiring(text: str, source: str = "<fixture>") -> list[str]:
    """Статическая проверка: все mix-команды обязаны иметь обёртку."""
    problems: list[str] = []
    for lineno, line in enumerate(text.splitlines(), 1):
        stripped = line.lstrip()
        if not stripped or stripped.startswith("#") or not MIX_CMD_RE.search(line):
            continue
        if wrapper_kind(line) == "none":
            problems.append(
                f"[UNGUARDED_MIX] {source}:{lineno}: {stripped[:120]}"
            )
    return problems


def check_files(files: list[Path]) -> tuple[list[str], list[str]]:
    """Проверить реальные файлы; вернуть (ошибки, информативные предупреждения)."""
    problems: list[str] = []
    warnings: list[str] = []
    for path in files:
        if not path.is_file():
            problems.append(f"[UNGUARDED_MIX] {path}: файл отсутствует")
            continue
        text = path.read_text(encoding="utf-8")
        label = path.name
        problems.extend(check_wiring(text, label))
        legacy = [
            i for i, line in enumerate(text.splitlines(), 1)
            if MIX_CMD_RE.search(line) and wrapper_kind(line) == "heavy-legacy"
        ]
        if legacy:
            warnings.append(
                f"[HEAVY_NO_WORKTREE_MARKER] {label}: строки {legacy}: "
                "machine-wide семафор без привязки к worktree "
                "(файл вне зоны правки гейта — миграция за владельцем)"
            )
    return problems, warnings


def run_locked(root: Path, command: list[str], print_ready: bool = False) -> int:
    """Выполнить команду под per-worktree замком; busy -> 75."""
    try:
        fd = acquire(root)
    except WorktreeBusy as exc:
        print(f"MIX_WORKTREE_BUSY: {exc}", flush=True)
        return BUSY_EXIT
    try:
        if print_ready:
            print(f"MIX_WORKTREE_LOCKED root={root.resolve()} lock={lock_path(root)}", flush=True)
        return subprocess.run(command, cwd=str(root)).returncode
    finally:
        release(fd)


# ───────────────────────────── самотест ─────────────────────────────

def _cli(script: Path, root: Path, command: tuple[str, ...], ready: bool = False) -> subprocess.CompletedProcess:
    flags = [sys.executable, str(script), "--acquire", str(root)]
    if ready:
        flags.append("--print-locked")
    return subprocess.run(
        flags + ["--", *command], capture_output=True, text=True, timeout=30
    )


def _spawn_holder(script: Path, root: Path) -> subprocess.Popen:
    """Держать замок в отдельном процессе, дождавшись строки 'MIX_WORKTREE_LOCKED'."""
    proc = subprocess.Popen(
        [sys.executable, str(script), "--acquire", str(root), "--print-locked",
         "--", sys.executable, "-c", "import time; time.sleep(30)"],
        stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
        bufsize=1, start_new_session=True,
    )
    ready, _, _ = select.select([proc.stdout], [], [], READY_TIMEOUT_SEC)
    if not ready or "MIX_WORKTREE_LOCKED" not in proc.stdout.readline():
        proc.kill()
        proc.wait()
        raise RuntimeError("владелец замка не подтвердил захват")
    return proc


def _stop_holder(proc: subprocess.Popen) -> None:
    try:
        os.killpg(proc.pid, signal.SIGTERM)
    except ProcessLookupError:
        pass
    try:
        proc.wait(timeout=5)
    except subprocess.TimeoutExpired:
        os.killpg(proc.pid, signal.SIGKILL)
        proc.wait(timeout=5)


def self_test() -> int:
    script = Path(__file__).resolve()
    caught = 0
    with tempfile.TemporaryDirectory(prefix="mix-worktree-selftest-") as td:
        base = Path(td)
        root_a = base / "worktree_a"
        (root_a / "_build").mkdir(parents=True)
        root_b = base / "worktree_b"
        (root_b / "_build").mkdir(parents=True)

        # Базовый контроль: замок снимается после нормального выхода команды.
        baseline = _cli(script, root_a, ("true",))
        if baseline.returncode != 0:
            print(f"SELF_TEST_BASE_FAIL: повторный захват после освобождения: rc={baseline.returncode}")
            return 1

        holder = _spawn_holder(script, root_a)
        try:
            # M1 (RED): вторая mix-команда в ТОМ ЖЕ worktree обязана быть отклонена.
            second = _cli(script, root_a, ("true",))
            if second.returncode == BUSY_EXIT and "MIX_WORKTREE_BUSY" in second.stdout:
                caught += 1
                print("RED_OK M1: второй запуск в том же worktree -> MIX_WORKTREE_BUSY")
            else:
                print(f"MISS M1: второй запуск не отклонён: rc={second.returncode} out={second.stdout!r}")
                return 1

            # Позитивный контроль: другой worktree не должен блокироваться.
            other = _cli(script, root_b, ("true",))
            if other.returncode != 0:
                print(f"MISS POSITIVE: другой worktree заблокирован: rc={other.returncode} out={other.stdout!r}")
                return 1
            print("POSITIVE_OK: разные worktree не блокируют друг друга")
        finally:
            _stop_holder(holder)

        # Освобождение: после гибели владельца замок доступен снова.
        after_release = _cli(script, root_a, ("true",))
        if after_release.returncode != 0:
            print(f"MISS RELEASE: замок не снят: rc={after_release.returncode}")
            return 1

        # M2 (RED): незавёрнутая строка `mix compile` -> UNGUARDED_MIX.
        unwrapped = "verify:\n\tmix compile --force --warnings-as-errors\n"
        m2 = check_wiring(unwrapped, "fixture")
        if any("[UNGUARDED_MIX]" in p for p in m2):
            caught += 1
            print("RED_OK M2: незавёрнутая mix-команда -> UNGUARDED_MIX")
        else:
            print("MISS M2: незавёрнутая mix-команда не найдена")
            return 1

        # M3 (RED): снятие маркера guard с обёрнутой строки -> UNGUARDED_MIX.
        wrapped = f"verify:\n\tpython3 scripts/{GUARD_MARKER} --root . -- mix test\n"
        mutated = wrapped.replace(GUARD_MARKER, "bypass_guard")
        if not check_wiring(wrapped, "fixture") and any(
            "[UNGUARDED_MIX]" in p for p in check_wiring(mutated, "fixture")
        ):
            caught += 1
            print("RED_OK M3: удаление маркера guard -> UNGUARDED_MIX")
        else:
            print("MISS M3: мутация маркера guard не поймана")
            return 1

    if caught != 3:
        print(f"MIX_PARALLEL_GUARD_SELF_TEST_FAIL mutations_caught={caught}/3")
        return 1
    print(f"MIX_PARALLEL_GUARD_SELF_TEST_PASS mutations_caught={caught}/3 positive=OK")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--self-test", action="store_true", help="негативные мутации RED->GREEN")
    ap.add_argument("--check-wiring", nargs="*", metavar="FILE",
                    help="статическая проверка; без аргументов — Makefile и конвейер")
    ap.add_argument("--acquire", type=Path, metavar="WORKTREE",
                    help="взять per-worktree замок и выполнить команду после --")
    ap.add_argument("--root", type=Path, default=None,
                    help="псевдоним --acquire (используется в конвейере)")
    ap.add_argument("--print-locked", action="store_true", help=argparse.SUPPRESS)
    ap.add_argument("command", nargs=argparse.REMAINDER)
    args = ap.parse_args()

    if args.self_test:
        return self_test()

    command = list(args.command)
    while command and command[0] == "--":
        command.pop(0)

    dynamic = bool(args.acquire or args.root or command)
    if args.check_wiring is not None or not dynamic:
        files = [Path(f) for f in args.check_wiring] if args.check_wiring else list(DEFAULT_WIRING_FILES)
        problems, warnings = check_files(files)
        for warning in warnings:
            print(warning)
        if problems:
            print("UNGUARDED_MIX_FOUND")
            for problem in problems:
                print("  -", problem)
            return 1
        print("MIX_WORKTREE_WIRING_OK: mix-команды в Makefile и конвейере обёрнуты")
        return 0

    root = args.acquire or args.root or Path.cwd()
    if not command:
        # Чистый захват: демонстрация и явное освобождение в одном процессе.
        try:
            fd = acquire(root)
        except WorktreeBusy as exc:
            print(f"MIX_WORKTREE_BUSY: {exc}", flush=True)
            return BUSY_EXIT
        if args.print_locked:
            print(f"MIX_WORKTREE_LOCKED root={root.resolve()} lock={lock_path(root)}", flush=True)
        release(fd)
        print("MIX_WORKTREE_RELEASED", flush=True)
        return 0
    return run_locked(root, command, args.print_locked)


if __name__ == "__main__":
    raise SystemExit(main())
