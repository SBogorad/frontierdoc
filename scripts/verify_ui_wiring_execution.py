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
import json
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


# ─── UI Degradation Gate (Oma ui_screens_v1 + R-2 fixes per Aegis Directive v3) ───
# Встроено в существующий verify_ui_wiring_execution.py без добавления нового гейта
# в contracts/gates_registry_v1.json (лимит 78 гейтов в ded1299).


def load_ui_screens_contract(path: Path) -> dict:
    return json.loads(path.read_text(encoding="utf-8"))


def check_ui_screen(
    screen: dict,
    actual: dict,
    global_forbid: list[str],
    thresholds: dict,
) -> tuple[list[str], list[str]]:
    errors: list[str] = []
    warnings: list[str] = []
    sid = screen["id"]
    text = actual.get("text", "") or ""
    text_low = text.lower()

    # 1. Запрещённый текст (заглушки).
    for phrase in global_forbid + screen.get("forbid_text", []):
        if phrase.lower() in text_low:
            errors.append(f"[{sid}] FORBID_TEXT: найдена заглушка '{phrase}'")

    # 2. Обязательные визуальные примитивы (OR — must_render_any; AND — must_render).
    must_render_any = screen.get("must_render_any", [])
    if must_render_any:
        counts = {tag: int(actual.get(tag, 0) or 0) for tag in must_render_any}
        if not any(v > 0 for v in counts.values()):
            errors.append(
                f"[{sid}] MUST_RENDER_ANY: ожидался хотя бы один из {must_render_any}, фактически={counts}"
            )

    for tag in screen.get("must_render", []):
        if int(actual.get(tag, 0) or 0) <= 0:
            errors.append(f"[{sid}] MUST_RENDER: ожидался <{tag}> > 0, фактически=0")

    # 3. Минимум узлов графа (S-16).
    min_graph = screen.get("min_graph_nodes")
    if min_graph:
        got = int(actual.get("graph_nodes", 0) or 0)
        if got < min_graph:
            errors.append(
                f"[{sid}] MIN_GRAPH_NODES: ожидалось >= {min_graph}, фактически={got}"
            )

    # 4. Минимум контролов.
    min_ctrl = screen.get("min_controls", 0)
    got_ctrl = int(actual.get("controls", 0) or 0)
    if got_ctrl < min_ctrl:
        errors.append(
            f"[{sid}] MIN_CONTROLS: ожидалось >= {min_ctrl}, фактически={got_ctrl}"
        )

    # 5. Обязательные вызовы API (R-2c: must_call_api реально подключён).
    must_call_api = screen.get("must_call_api", [])
    if must_call_api:
        called_apis = [str(u) for u in (actual.get("called_apis") or [])]
        for api_prefix in must_call_api:
            if not any(api_prefix in url for url in called_apis):
                errors.append(
                    f"[{sid}] MUST_CALL_API: ожидался вызов API '{api_prefix}', фактически={called_apis}"
                )

    # 6. Падение контролов / текста относительно здорового baseline.
    base = screen.get("baseline_2026_12_11") or {}
    if screen.get("baseline_state") == "healthy":
        b_ctrl = int(base.get("controls", 0) or 0)
        if b_ctrl > 0:
            drop_pct = (b_ctrl - got_ctrl) * 100.0 / b_ctrl
            if drop_pct > thresholds.get("controls_drop_red_pct", 30):
                errors.append(
                    f"[{sid}] CONTROLS_DROP: было {b_ctrl}, стало {got_ctrl} "
                    f"(-{drop_pct:.0f}% > {thresholds.get('controls_drop_red_pct', 30)}%)"
                )
        b_text = int(base.get("text_len", 0) or 0)
        got_text = len(text)
        if b_text > 0:
            tdrop = (b_text - got_text) * 100.0 / b_text
            if tdrop > thresholds.get("text_drop_warn_pct", 50):
                warnings.append(
                    f"[{sid}] TEXT_DROP: было {b_text}, стало {got_text} (-{tdrop:.0f}%)"
                )

    return errors, warnings


def evaluate_snapshot(contract: dict, snapshot: dict) -> tuple[list[str], list[str]]:
    errors: list[str] = []
    warnings: list[str] = []
    rules = contract.get("rules", {})
    global_forbid = rules.get("forbid_text_global", [])
    thresholds = rules.get("degradation_thresholds", {})

    gi = contract.get("global_invariants", {})
    got_tablists = snapshot.get("visible_tablist_count")
    if got_tablists is not None and got_tablists != gi.get("visible_tablist_count", 1):
        errors.append(
            f"[global] TABLIST_COUNT: ожидался {gi.get('visible_tablist_count', 1)}, "
            f"фактически={got_tablists}"
        )

    got_legacy = snapshot.get("legacy_shell_visible_when_lustre_mounted")
    if got_legacy is not None and got_legacy != gi.get("legacy_shell_visible_when_lustre_mounted", 0):
        errors.append(
            f"[global] LEGACY_SHELL_VISIBLE: ожидалось 0, фактически={got_legacy}"
        )

    by_id = {s["id"]: s for s in snapshot.get("screens", [])}
    for screen in contract.get("screens", []):
        sid = screen["id"]
        if sid not in by_id:
            errors.append(f"[{sid}] SCREEN_MISSING: экран отсутствует в снимке")
            continue
        e, w = check_ui_screen(screen, by_id[sid], global_forbid, thresholds)
        errors.extend(e)
        warnings.extend(w)

    return errors, warnings


def self_test_ui_degradation(contract_path: Path) -> int:
    contract = load_ui_screens_contract(contract_path)

    healthy_snapshot = {
        "visible_tablist_count": 1,
        "legacy_shell_visible_when_lustre_mounted": 0,
        "screens": [
            {
                "id": "auth",
                "controls": 16,
                "text": "Вход и доступ. Форма входа, пароль, режим агента Bearer." + " " * 390,
                "svg": 0,
                "canvas": 0,
                "called_apis": [],
            },
            {
                "id": "groups",
                "controls": 26,
                "text": "Группы и ИИ-админ. Создать группу, участники, права." + " " * 690,
                "svg": 0,
                "canvas": 0,
                "called_apis": ["/api/cms/groups"],
            },
            {
                "id": "s01",
                "controls": 16,
                "text": "Редактор S-01. Создать и открыть документ, архив." + " " * 740,
                "svg": 0,
                "canvas": 0,
                "called_apis": ["/api/s01/documents"],
            },
            {
                "id": "messages",
                "controls": 6,
                "text": "Сообщения. Входящие, отправить сообщение, журнал.",
                "svg": 0,
                "canvas": 0,
                "called_apis": ["/api/messages/inbox", "/api/messages/send"],
            },
            {
                "id": "s16",
                "controls": 4,
                "text": "Схема процесса S-16. Интерактивный граф процессов на чистом Lustre SVG.",
                "svg": 1,
                "canvas": 0,
                "graph_nodes": 24,
                "called_apis": ["/api/s16/graph"],
            },
        ],
    }

    errs, _ = evaluate_snapshot(contract, healthy_snapshot)
    assert not errs, f"Healthy snapshot (incl. pure Lustre SVG s16) must be GREEN, got: {errs}"

    def _clone() -> dict:
        return json.loads(json.dumps(healthy_snapshot))

    # M1: s16 превращён в заглушку ded1299 -> RED (FORBID_TEXT)
    m1 = _clone()
    m1["screens"][4] = {
        "id": "s16",
        "controls": 6,
        "text": "Схема процесса. Полная интерактивная карта процесса запланирована на Этап 2.",
        "svg": 0,
        "canvas": 0,
        "graph_nodes": 0,
        "called_apis": ["/api/s16/graph"],
    }
    e1, _ = evaluate_snapshot(contract, m1)
    assert any("FORBID_TEXT" in x for x in e1), f"M1 must fail with FORBID_TEXT, got: {e1}"

    # M2: s16 без svg И без canvas -> RED (MUST_RENDER_ANY + MIN_GRAPH_NODES)
    m2 = _clone()
    m2["screens"][4]["svg"] = 0
    m2["screens"][4]["canvas"] = 0
    m2["screens"][4]["graph_nodes"] = 0
    e2, _ = evaluate_snapshot(contract, m2)
    assert any("MUST_RENDER_ANY" in x for x in e2), f"M2 must fail with MUST_RENDER_ANY, got: {e2}"
    assert any("MIN_GRAPH_NODES" in x for x in e2), f"M2 must fail with MIN_GRAPH_NODES, got: {e2}"

    # M3 (R-2a): падение контролов на ЗДОРОВОМ экране auth (16 -> 10, -37.5% > 30%) -> RED (CONTROLS_DROP)
    m3 = _clone()
    m3["screens"][0]["controls"] = 10
    e3, _ = evaluate_snapshot(contract, m3)
    assert any("CONTROLS_DROP" in x for x in e3), f"M3 must fail with CONTROLS_DROP on healthy auth, got: {e3}"

    # M4: двойное меню (visible_tablist_count=2) -> RED (TABLIST_COUNT)
    m4 = _clone()
    m4["visible_tablist_count"] = 2
    e4, _ = evaluate_snapshot(contract, m4)
    assert any("TABLIST_COUNT" in x for x in e4), f"M4 must fail with TABLIST_COUNT, got: {e4}"

    # M5: messages заменено заглушкой -> RED (FORBID_TEXT)
    m5 = _clone()
    m5["screens"][3]["text"] = "Сообщения и задачи. Раздел подключится к живым потокам на следующем шаге."
    e5, _ = evaluate_snapshot(contract, m5)
    assert any("FORBID_TEXT" in x for x in e5), f"M5 must fail with FORBID_TEXT, got: {e5}"

    # M6 (R-2c): экран не вызвал обязательный API (s01 без /api/s01) -> RED (MUST_CALL_API)
    m6 = _clone()
    m6["screens"][2]["called_apis"] = []
    e6, _ = evaluate_snapshot(contract, m6)
    assert any("MUST_CALL_API" in x for x in e6), f"M6 must fail with MUST_CALL_API, got: {e6}"

    print(
        f"UI_SCREEN_SNAPSHOT_SELF_TEST_OK (contract={contract_path.name}, "
        "1 healthy incl. SVG-only s16 + 6 RED mutations M1..M6 incl. CONTROLS_DROP & MUST_CALL_API)"
    )
    return 0


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--render-check", metavar="URL", help="проверить живой DOM")
    ap.add_argument(
        "--expect",
        default='data-context-source="',
        help="подстрока, которая обязана быть в DOM",
    )
    ap.add_argument(
        "--contract",
        type=Path,
        default=ROOT / "contracts" / "ui_screens_v1.json",
        help="путь к контракту экранов ui_screens_v1.json",
    )
    ap.add_argument(
        "--snapshot-json",
        type=Path,
        help="проверить снимок экранов /app против контракта ui_screens_v1.json",
    )
    ap.add_argument(
        "--self-test",
        action="store_true",
        help="прогнать встроенный RED->GREEN self-test контракта экранов (--contract)",
    )
    args = ap.parse_args()

    if args.self_test:
        return self_test_ui_degradation(args.contract)

    if args.snapshot_json:
        contract = load_ui_screens_contract(args.contract)
        snapshot = json.loads(args.snapshot_json.read_text(encoding="utf-8"))
        snap_errors, snap_warnings = evaluate_snapshot(contract, snapshot)
        for w in snap_warnings:
            print(f"WARN: {w}")
        for e in snap_errors:
            print(f"FAIL: {e}")
        if snap_errors:
            print(f"UI_SCREEN_SNAPSHOT_RED ({len(snap_errors)} errors, {len(snap_warnings)} warnings)")
            return 1
        print(f"UI_SCREEN_SNAPSHOT_GREEN (0 errors, {len(snap_warnings)} warnings)")
        return 0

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
