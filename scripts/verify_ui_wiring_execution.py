#!/usr/bin/env python3
"""UI Wiring Execution Gate — проверяет ПОРЯДОК ИСПОЛНЕНИЯ, а не наличие файла.

Зачем этот гейт существует
--------------------------
Три версии подряд одна и та же функция S-01 UI Context Bridge проходила
приёмку зелёной, потому что каждый контур проверял предыдущий уровень:

  v66.3.1 — «модуль существует»      → файл есть, но не подключён в app.html
  v66.3.2 — «<script src> в разметке» → подключён, но defer-порядок ломал запуск
  v66.3.3 — исправлено; нужен контур, проверяющий исполнение

Каждый шаг был разумным. Недоставало одного: проверки, что код,
подключённый с `defer`, действительно доступен к моменту, когда его
читает inline-скрипт.

Что проверяет
-------------
1. Порядок: если inline `<script>` читает `window.X` на верхнем уровне
   (не внутри обработчика), а `X` определяется в скрипте с `defer`,
   который стоит ПОЗЖЕ — это дефект «подключён, но не исполняется».
2. Обратное тоже ловится: inline читает `window.X`, а скрипт, который
   его определяет, вообще не подключён — дефект «мёртвый вызов».
3. `fail-closed` без диагностики: если inline делает `return` при
   отсутствии зависимости и не пишет в консоль — предупреждение, потому
   что причина сбоя будет невидима.

Чего НЕ проверяет
-----------------
Не заменяет живую проверку в браузере. Это статический гейт: он ловит
класс ошибки на этапе сборки, но окончательное доказательство — DOM
после загрузки (`--render-check` делает это, когда есть сеть).

Запуск:
    python3 scripts/verify_ui_wiring_execution.py
    python3 scripts/verify_ui_wiring_execution.py --render-check URL
"""
from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

# Файлы разметки, которые отгружаются пользователю.
UI_HTML = [
    "priv/ui/app.html",
    "priv/ui/index.html",
    # зеркала для APK/PWA собираются из priv/ui, но проверяем и их,
    # если они лежат в дереве (после sync_zero_server_assets.py)
    "deploy/mobile/public/app/index.html",
    "deploy/mobile/public/index.html",
]

SCRIPT_TAG_RE = re.compile(
    r"<script\b(?P<attrs>[^>]*)>(?P<body>.*?)</script>",
    re.IGNORECASE | re.DOTALL,
)
SRC_RE = re.compile(r'src\s*=\s*["\']([^"\']+)["\']', re.IGNORECASE)
DEFER_RE = re.compile(r"\bdefer\b", re.IGNORECASE)

# Что считаем «чтением глобала моста» на верхнем уровне inline-скрипта.
GLOBAL_READ_RE = re.compile(
    r"window\.(?P<name>[A-Za-z_$][\w$]*)\s*(?:[;,)\]]|&&|\|\||\.)"
)

# Обёртки, внутри которых чтение происходит ПОЗЖЕ и потому безопасно.
ASYNC_WRAPPERS = (
    "DOMContentLoaded",
    "addEventListener(\"load\"",
    "addEventListener('load'",
    "window.onload",
    "setTimeout",
    "requestAnimationFrame",
)

# Немедленно вызываемые обёртки: их тело исполняется СРАЗУ, поэтому
# чтение внутри IIFE — это тот же верхний уровень, а не «безопасно».
IIFE_OPEN_RE = re.compile(
    r"\(\s*(?:async\s+)?function\b[^)]*\)\s*\{|\(\s*(?:async\s*)?\([^)]*\)\s*=>\s*\{"
)


def _strip_comments(js: str) -> str:
    """Убирает // и /* */ комментарии, не ломая строковые литералы."""
    out = []
    i = 0
    n = len(js)
    while i < n:
        ch = js[i]
        if ch in "\"'`":
            quote = ch
            out.append(ch)
            i += 1
            while i < n:
                if js[i] == "\\":
                    out.append(js[i : i + 2])
                    i += 2
                    continue
                out.append(js[i])
                if js[i] == quote:
                    i += 1
                    break
                i += 1
            continue
        if ch == "/" and i + 1 < n and js[i + 1] == "/":
            while i < n and js[i] != "\n":
                i += 1
            continue
        if ch == "/" and i + 1 < n and js[i + 1] == "*":
            i += 2
            while i + 1 < n and not (js[i] == "*" and js[i + 1] == "/"):
                i += 1
            i += 2
            continue
        out.append(ch)
        i += 1
    return "".join(out)


def _top_level_reads(js: str) -> set[str]:
    """Глобалы, читаемые на верхнем уровне inline-скрипта.

    Верхний уровень — вне функций и вне асинхронных обёрток.
    Тело немедленно вызываемой функции (IIFE) — тоже верхний уровень,
    потому что исполняется до defer-скриптов наравне с ним.
    """
    clean = _strip_comments(js)

    # Позиции `{`, открывающих тело IIFE — они «прозрачные».
    transparent: set[int] = set()
    for m in IIFE_OPEN_RE.finditer(clean):
        transparent.add(m.end() - 1)  # индекс символа '{'

    # Позиции асинхронных обёрток: чтение внутри них безопасно.
    async_at = [clean.find(w) for w in ASYNC_WRAPPERS]
    async_at = [p for p in async_at if p >= 0]
    async_open = min(async_at) if async_at else None

    reads: set[str] = set()
    depth = 0
    stack: list[bool] = []  # True = прозрачная (не увеличивает логическую глубину)
    i = 0
    n = len(clean)
    while i < n:
        ch = clean[i]
        if ch == "{":
            is_transparent = i in transparent
            stack.append(is_transparent)
            if not is_transparent:
                depth += 1
        elif ch == "}":
            if stack:
                if not stack.pop():
                    depth = max(0, depth - 1)
        elif depth == 0:
            # внутри асинхронной обёртки — не считаем
            if async_open is None or i < async_open:
                m = GLOBAL_READ_RE.match(clean, i)
                if m:
                    reads.add(m.group("name"))
        i += 1
    return reads


def scan_file(path: Path) -> list[str]:
    if not path.is_file():
        return []
    html = path.read_text(encoding="utf-8", errors="ignore")
    rel = path.relative_to(ROOT).as_posix()

    # Порядок скриптов: (индекс, is_defer, src|None, body)
    blocks = []
    for idx, m in enumerate(SCRIPT_TAG_RE.finditer(html)):
        attrs = m.group("attrs") or ""
        body = m.group("body") or ""
        src_m = SRC_RE.search(attrs)
        blocks.append(
            {
                "idx": idx,
                "defer": bool(DEFER_RE.search(attrs)),
                "src": src_m.group(1) if src_m else None,
                "body": body,
            }
        )

    # Какие глобалы определяет каждый src-скрипт: смотрим только имя файла,
    # потому что содержимое static-файлов может отсутствовать в дереве.
    defined_by_src: dict[str, list[int]] = {}
    for b in blocks:
        if not b["src"]:
            continue
        stem = Path(b["src"]).stem  # s01_context_bridge
        defined_by_src.setdefault(stem, []).append(b["idx"])

    # Файлы, которые физически лежат в priv/ui — чтобы отличить «модуля нет»
    # от «модуль есть, но не подключён» (случай v66.3.1, №746/№747).
    present_in_tree: dict[str, str] = {}
    ui_dir = ROOT / "priv" / "ui"
    if ui_dir.is_dir():
        for js in ui_dir.glob("*.js"):
            present_in_tree[js.stem] = js.name

    errors: list[str] = []
    warnings: list[str] = []

    # Проверка 3 (дефект v66.3.1): файл лежит в priv/ui, имя упоминается
    # в inline-коде как window.<Global>, но <script src> для него нет.
    # Это «мёртвый модуль»: код написан, отгружается, но не исполняется.
    all_inline = " ".join(b["body"] for b in blocks if not b["src"])
    for stem, fname in present_in_tree.items():
        # точное совпадение редкое; ищем по «сплющенному» имени
        flat_stem = stem.replace("_", "")
        for gname in set(re.findall(r"window\.([A-Za-z_$][\w$]*)", all_inline)):
            snake = re.sub(r"(?<!^)(?=[A-Z])", "_", gname).lower().replace("_", "")
            if flat_stem in snake and stem not in defined_by_src:
                errors.append(
                    f"{rel}: priv/ui/{fname} есть в дереве и читается как "
                    f"window.{gname}, но НЕ ПОДКЛЮЧЁН ни одним <script src>. "
                    f"Модуль отгружается мёртвым (дефект класса v66.3.1)."
                )

    for b in blocks:
        if b["src"] or not b["body"].strip():
            continue
        reads = _top_level_reads(b["body"])
        for name in sorted(reads):
            # имя глобала вида FrontierS01ContextBridge → файл s01_context_bridge
            snake = re.sub(r"(?<!^)(?=[A-Z])", "_", name).lower()
            candidate = None
            for stem in defined_by_src:
                if stem.replace("_", "") in snake.replace("_", "") or snake.startswith(stem):
                    candidate = stem
                    break
            if candidate is None:
                # Ни один подключённый скрипт не определяет этот глобал.
                # Проверяем, есть ли подходящий файл в дереве: если есть —
                # это «мёртвый вызов» (модуль существует, но не подключён).
                for stem in present_in_tree:
                    if stem.replace("_", "") in snake.replace("_", ""):
                        errors.append(
                            f"{rel}: inline-скрипт #{b['idx']} читает "
                            f"window.{name}, файл priv/ui/{present_in_tree[stem]} "
                            f"в дереве есть, но НЕ ПОДКЛЮЧЁН в разметке."
                        )
                        break
                continue
            positions = defined_by_src[candidate]
            # ВАЖНО: defer-скрипт выполняется ПОСЛЕ разбора всего документа,
            # то есть позже ЛЮБОГО inline-скрипта — независимо от того, где
            # он стоит в разметке. Сравнивать позиции недостаточно.
            deferred = [p for p in positions if blocks[p]["defer"]]
            if deferred:
                errors.append(
                    f"{rel}: inline-скрипт #{b['idx']} читает window.{name} "
                    f"на верхнем уровне, а скрипт с defer, который его "
                    f"определяет (#{deferred[0]}), выполнится ПОСЛЕ разбора "
                    f"документа. Результат: ранний выход, функция не работает."
                )
            elif not positions:
                errors.append(
                    f"{rel}: inline-скрипт #{b['idx']} читает window.{name}, "
                    f"но скрипт, который его определяет, не подключён вовсе."
                )

        # fail-closed без диагностики
        if re.search(r"return\s*;", b["body"]) and "console." not in b["body"]:
            if reads:
                warnings.append(
                    f"{rel}: inline-скрипт #{b['idx']} делает ранний return "
                    f"без console.warn — причина сбоя будет невидима."
                )

    return errors + [f"WARN: {w}" for w in warnings]


def render_check(url: str, expect: str) -> list[str]:
    """Живая проверка: маркер должен присутствовать в DOM после загрузки."""
    try:
        proc = subprocess.run(
            [
                "chromium",
                "--headless",
                "--disable-gpu",
                "--no-sandbox",
                "--virtual-time-budget=7000",
                "--dump-dom",
                url,
            ],
            capture_output=True,
            text=True,
            timeout=120,
        )
    except FileNotFoundError:
        return ["WARN: chromium не найден — живая проверка пропущена"]
    except subprocess.TimeoutExpired:
        return [f"FAIL: {url} не ответил за 120 с"]

    dom = proc.stdout
    if expect not in dom:
        return [
            f"FAIL: {url} — в живом DOM нет '{expect}'. "
            f"Код подключён, но не исполняется."
        ]
    return []


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--render-check", metavar="URL", help="проверить живой DOM")
    ap.add_argument(
        "--expect",
        default='data-context-source="',
        help="подстрока, которая обязана быть в DOM",
    )
    args = ap.parse_args()

    problems: list[str] = []
    for rel in UI_HTML:
        problems.extend(scan_file(ROOT / rel))

    if args.render_check:
        problems.extend(render_check(args.render_check, args.expect))

    errors = [p for p in problems if not p.startswith("WARN")]
    warnings = [p for p in problems if p.startswith("WARN")]

    for w in warnings:
        print(f"⚠️  {w}")
    for e in errors:
        print(f"❌ {e}")

    if errors:
        print("UI_WIRING_EXECUTION_FAIL")
        return 1

    print("UI_WIRING_EXECUTION_OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
