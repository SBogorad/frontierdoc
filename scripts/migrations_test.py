#!/usr/bin/env python3
"""Проверка SQL-миграций Tier 3 на живом PostgreSQL (если доступен Docker).

Если Docker недоступен, тест мягко пропускается (CI без Docker не падает).

Проверяет три вещи, которые нельзя проверить чтением файла:
  1. Миграции применяются без ошибок (ON_ERROR_STOP).
  2. Ограничение EXCLUDE реально блокирует пересечение (doc_id, revision, valid_period).
  3. ПДн можно физически удалить из edms_pii_vault (ст. 21 152-ФЗ).
"""
from __future__ import annotations

import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MIGRATIONS = sorted((ROOT / "priv" / "repo" / "migrations").glob("*.sql"))
CONTAINER = "frontier_pg_test"
PORT = "55433"


def run(cmd, **kw):
    return subprocess.run(cmd, capture_output=True, text=True, **kw)


def docker_available() -> bool:
    return run(["docker", "info"]).returncode == 0


def psql(sql: str) -> subprocess.CompletedProcess:
    return run(
        ["docker", "exec", "-i", CONTAINER, "psql", "-U", "postgres", "-v", "ON_ERROR_STOP=1"],
        input=sql,
    )


def main() -> int:
    if not MIGRATIONS:
        print("❌ Не найдено SQL-миграций в priv/repo/migrations")
        return 1

    if not docker_available():
        print("⚠️  TIER3-MIGRATIONS: Docker недоступен — проверка пропущена")
        return 0

    run(["docker", "rm", "-f", CONTAINER])
    start = run([
        "docker", "run", "-d", "--rm", "--name", CONTAINER,
        "-e", "POSTGRES_PASSWORD=test", "-p", f"{PORT}:5432", "postgres:16-alpine",
    ])
    if start.returncode != 0:
        print("⚠️  TIER3-MIGRATIONS: не удалось запустить контейнер — пропуск")
        return 0

    try:
        # ждём готовности
        for _ in range(30):
            if run(["docker", "exec", CONTAINER, "pg_isready", "-U", "postgres"]).returncode == 0:
                break
            time.sleep(1)
        # v64.0.0: pg_isready внутри контейнера возвращает 0 уже на этапе init
        # (Postgres временно поднимается, потом перезапускается), поэтому цикл выше
        # выходит раньше времени и миграции падают с "the database system is starting up".
        # Готовность подтверждается реальным запросом; по таймауту — явный провал.
        ready = False
        for _ in range(60):
            if psql("SELECT 1;").returncode == 0:
                ready = True
                break
            time.sleep(1)
        if not ready:
            raise RuntimeError("PostgreSQL не ответил на SELECT 1 за 60 с после запуска контейнера")

        errors = []

        for mig in MIGRATIONS:
            res = psql(mig.read_text(encoding="utf-8"))
            if res.returncode != 0:
                errors.append(f"{mig.name}: {res.stderr.strip()[:200]}")

        if not errors:
            # EXCLUDE должен отклонить пересечение
            res = psql("""
INSERT INTO edms_bitemporal_ast_nodes (doc_id, revision, ast_payload, valid_period, source_observed_at, owner_role)
VALUES ('DOC-1', 1, '{}', daterange('2026-01-01','2026-06-01'), now(), 'registrar');
INSERT INTO edms_bitemporal_ast_nodes (doc_id, revision, ast_payload, valid_period, source_observed_at, owner_role)
VALUES ('DOC-1', 1, '{}', daterange('2026-03-01','2026-09-01'), now(), 'registrar');
""")
            if res.returncode == 0:
                errors.append("EXCLUDE не сработал: пересечение (doc_id, revision, valid_period) было принято")

            # PII можно физически удалить
            res = psql("""
INSERT INTO edms_pii_vault (pii_token, ciphertext, key_id) VALUES ('T-1', '\\x00'::bytea, 'k1');
DELETE FROM edms_pii_vault WHERE pii_token = 'T-1';
SELECT count(*) FROM edms_pii_vault;
""")
            if res.returncode != 0:
                errors.append(f"PII-vault DELETE не работает: {res.stderr.strip()[:150]}")

        if errors:
            print("❌ TIER3-MIGRATIONS: проблемы")
            for e in errors:
                print("  -", e)
            return 1

        print(f"✅ TIER3-MIGRATIONS OK: {len(MIGRATIONS)} миграции применены, "
              "EXCLUDE блокирует пересечения, ПДн удаляются физически")
        return 0
    finally:
        run(["docker", "rm", "-f", CONTAINER])


if __name__ == "__main__":
    sys.exit(main())
