#!/usr/bin/env python3
"""AC-03: интеграционный тест PostgresAdapter на живом PostgreSQL 16.

Поднимает postgres:16-alpine в Docker, применяет миграции, затем прогоняет
Elixir-скрипт с FRONTIER_STORAGE=postgres и DATABASE_URL, проверяя:
  1. Запись двухтемпорального узла — сохраняется и читается.
  2. Данные живы после перезапуска процесса (второй вызов mix run).
  3. DELETE ПДн возвращает 0 строк в vault.
  4. Fail-Closed: без DATABASE_URL -> {:error, :postgres_unavailable}.

Без Docker тест мягко пропускается.
"""
from __future__ import annotations

import os
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CONTAINER = "frontier_pg_adapter"
PORT = "55434"
DB_URL = f"postgres://postgres:test@127.0.0.1:{PORT}/postgres"
MIGRATIONS = sorted((ROOT / "priv" / "repo" / "migrations").glob("*.sql"))


def run(cmd, env=None, **kw):
    return subprocess.run(cmd, capture_output=True, text=True, env=env, **kw)


def docker_ok() -> bool:
    return run(["docker", "info"]).returncode == 0


def elixir_eval(code: str) -> subprocess.CompletedProcess:
    env = dict(os.environ)
    env["FRONTIER_STORAGE"] = "postgres"
    env["DATABASE_URL"] = DB_URL
    return run(
        ["mise", "exec", "--", "mix", "run", "-e", code],
        cwd=ROOT, env=env,
    )


def main() -> int:
    if not docker_ok():
        print("⚠️  POSTGRES-ADAPTER: Docker недоступен — пропуск")
        return 0

    run(["docker", "rm", "-f", CONTAINER])
    start = run([
        "docker", "run", "-d", "--rm", "--name", CONTAINER,
        "-e", "POSTGRES_PASSWORD=test", "-p", f"{PORT}:5432", "postgres:16-alpine",
    ])
    if start.returncode != 0:
        print("⚠️  POSTGRES-ADAPTER: контейнер не запустился — пропуск")
        return 0

    errors = []
    try:
        for _ in range(40):
            if run(["docker", "exec", CONTAINER, "pg_isready", "-U", "postgres"]).returncode == 0:
                break
            time.sleep(1)
        # v64.0.0: pg_isready внутри контейнера возвращает 0 уже на этапе init
        # (Postgres временно поднимается, потом перезапускается), поэтому цикл выше
        # выходит раньше времени и миграции падают с "the database system is starting up".
        # Готовность подтверждается реальным запросом; по таймауту — явный провал.
        ready = False
        for _ in range(60):
            if run(["docker", "exec", "-i", CONTAINER, "psql", "-U", "postgres", "-v", "ON_ERROR_STOP=1"], input="SELECT 1;").returncode == 0:
                ready = True
                break
            time.sleep(1)
        if not ready:
            raise RuntimeError("PostgreSQL не ответил на SELECT 1 за 60 с после запуска контейнера")

        for mig in MIGRATIONS:
            res = run(
                ["docker", "exec", "-i", CONTAINER, "psql", "-U", "postgres", "-v", "ON_ERROR_STOP=1"],
                input=mig.read_text(encoding="utf-8"),
            )
            if res.returncode != 0:
                errors.append(f"{mig.name}: {res.stderr.strip()[:160]}")

        if errors:
            print("❌ POSTGRES-ADAPTER: миграции не применились")
            for e in errors:
                print("  -", e)
            return 1

        # 1. Запись + чтение
        write = elixir_eval("""
alias FrontierDoc.Storage.Adapter
record = %{revision: 7, payload: %{"k" => "v"}, owner_role: "registrar", status: "ACTIVE"}
IO.inspect(Adapter.put("PAD-DOC-1", record), label: "PUT")
IO.inspect(Adapter.get("PAD-DOC-1"), label: "GET")
""")
        if ":ok" not in write.stdout:
            errors.append(f"put не вернул :ok: {write.stdout[-300:]}{write.stderr[-300:]}")
        if "PAD-DOC-1" not in write.stdout:
            errors.append("get не вернул записанный документ")

        # 2. Данные живы после перезапуска процесса (новый mix run)
        reread = elixir_eval("""
IO.inspect(FrontierDoc.Storage.Adapter.get("PAD-DOC-1"), label: "REREAD")
""")
        if "PAD-DOC-1" not in reread.stdout:
            errors.append("данные не сохранились после перезапуска процесса")

        # 3. PII: запись -> удаление -> 0 строк
        pii = elixir_eval("""
alias FrontierDoc.Storage.Adapter.PostgresAdapter, as: PG
IO.inspect(PG.put_pii("PII-T-1", <<1,2,3>>, "key-1"), label: "PUT_PII")
IO.inspect(PG.delete_pii("PII-T-1"), label: "DEL_PII")
IO.inspect(PG.count_pii(), label: "COUNT")
""")
        if "{:ok, 1}" not in pii.stdout or "{:ok, 0}" not in pii.stdout:
            errors.append(f"PII delete не сработал: {pii.stdout[-300:]}")

        # 4. Fail-Closed без DATABASE_URL
        env = dict(os.environ)
        env["FRONTIER_STORAGE"] = "postgres"
        env.pop("DATABASE_URL", None)
        closed = run(["mise", "exec", "--", "mix", "run", "-e",
                      'IO.inspect(FrontierDoc.Storage.Adapter.health(), label: "HEALTH")'],
                     cwd=ROOT, env=env)
        if ":postgres_unavailable" not in closed.stdout:
            errors.append(f"Fail-Closed не сработал: {closed.stdout[-200:]}")

        if errors:
            print("❌ POSTGRES-ADAPTER: проблемы")
            for e in errors:
                print("  -", e)
            return 1

        print("✅ POSTGRES-ADAPTER OK: запись/чтение через Postgrex, данные живы после "
              "перезапуска, DELETE ПДн -> 0 строк, Fail-Closed без DATABASE_URL")
        return 0
    finally:
        run(["docker", "rm", "-f", CONTAINER])


if __name__ == "__main__":
    sys.exit(main())
