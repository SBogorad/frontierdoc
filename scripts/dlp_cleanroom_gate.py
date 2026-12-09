#!/usr/bin/env python3
"""DLP / Clean-Room гейт (№602, v66.2.0).

Зачем: облачный DLP-контур нашёл в v66.1.1 три гигиенических хвоста —
локальные пути рабочей машины, служебные термины вне фильтров и `.pyc`
внутри релизного ZIP. Этот гейт делает такие находки блокирующими, а не
наблюдаемыми.

Проверяет:
1. Реальные ПДн: СНИЛС с контрольным числом ПФР, номера карт по Луну.
2. Ключи и токены: приватные ключи, `ghp_`, `AIza`, `sk-` с высокой энтропией,
   а также `Bearer <20+ символов>`.
3. Секреты в `*.properties`: `password=`, `passphrase=`, `storepass=`,
   `keypass=` с непустым значением (кроме комментариев и `CHANGE_ME`).
4. Локальные пути: `/home/<user>/`, `C:\\Users\\<user>\\`.
5. Служебные и корпоративные термины (список — в TERMS) вне
   явного белого списка и вне замороженного `src/`.
6. `*.pyc` / `__pycache__` в релизном ZIP (флаг `--zip`).

Fail-closed: любое совпадение → код 1. `--self-test` прогоняет RED→GREEN
на временных фикстурах и не трогает рабочее дерево.

Белый список — только там, где термин является предметом проверки
(сами гейты, журнал отказов, тесты Clean-Room), а не содержанием продукта.
Строка с маркером `dlp:allow` пропускается осознанно и видно в диффе.
"""
from __future__ import annotations

import argparse
import math
import re
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

# Файлы, где термины/пути встречаются как объект проверки, а не как утечка.
WHITELIST_FILES = {
    # Гейты и фильтры обязаны содержать сами шаблоны проверки.
    "scripts/dlp_cleanroom_gate.py",
    "scripts/check_architecture_gates.py",
    "scripts/aegis_tamper_and_hygiene_gate.py",
    "scripts/pre_commit_guard.sh",
    "scripts/verify_attestation.py",
    "scripts/docs_as_code_sync.py",
    "scripts/mutation_verify.py",
    "scripts/contract_fuzzer.py",
    # Реестр границ сборки: перечисляет разрешённые исторические топонимы,
    # поэтому содержит их как данные (не продуктовая поверхность).
    "config/build_boundaries.json",
    # Верификатор S-01: содержит Clean-Room шаблон запрещённых терминов
    # (это его предмет проверки, как и у самого гейта).
    "scripts/verify_s01_document_registry_pack.py",
    "scripts/selftest.js",
    "priv/ui/selftest.js",
    "scripts/test_v64_3_ai_firewall_and_tco.mjs",  # тест фильтра: фейковый ключ в ассерте
    "docs/AGENT_FAILURE_LOG.md",
    "docs/adr/ADR-007.md",
    "CONTRIBUTING.md",
    "Makefile",
    # Архивный корпус 1885: в дореволюционном OCR-тексте последовательность
    # «2655 2657 9655 6» совпадает с контрольной суммой Луна (ложное срабатывание).
    "priv/historical_1885/imperial_year_1885_scenario_v1.json",
}
# Каталоги, которые не являются продуктом или заморожены.
SKIP_DIRS = {
    ".git", ".gradle", "_build", "deps", "node_modules", "build", "target",
    "__pycache__", ".venv-e2e", "docs/tasks", "docs/ui", "99. Архив", "reports",
    "_tmp",  # рабочий мусор сборки, в ZIP не попадает
    ".cache",  # gitignored; содержит распаковки старых релизов с чужими путями
    "src",  # Слой I заморожен (ADR-001) и проверяется отдельным гейтом
}
SKIP_SUFFIXES = (
    ".pyc", ".pyo", ".png", ".jpg", ".jpeg", ".webp", ".zip",
    ".bin", ".jar", ".apk", ".wasm", ".dlog", ".etf", ".log", ".dump",
)
# Файлы, где локальные пути — часть конфигурации машины, а в ZIP они не идут.
SKIP_FILES = {"deploy/mobile/android/local.properties"}

ALLOW_MARKER = "dlp:allow"

# --- 1. ПДн -----------------------------------------------------------------
SNILS_RE = re.compile(r"(?<!\d)(\d{3})[- ]?(\d{3})[- ]?(\d{3})[ ]?(\d{2})(?!\d)")
CARD_RE = re.compile(r"(?<!\d)(?:\d[ -]?){12,18}\d(?!\d)")

# --- 2. Ключи и токены ------------------------------------------------------
PRIVATE_KEY_RE = re.compile(r"-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----")
TOKEN_RES = (
    re.compile(r"\bghp_[A-Za-z0-9]{30,}"),
    re.compile(r"\bAIza[0-9A-Za-z_\-]{30,}"),
    re.compile(r"\bsk-[A-Za-z0-9]{20,}"),
)
BEARER_RE = re.compile(r"(?i)\bBearer\s+[A-Za-z0-9._~+/=-]{20,}")

# --- 2a. Секреты в Java-подобных .properties -------------------------------
PROPERTY_SECRET_RE = re.compile(
    r"(?i)^\s*(password|passphrase|storepass|keypass)\s*[:=]\s*(?P<value>.*?)\s*$"
)
PROPERTY_PLACEHOLDER_RE = re.compile(r"(?i)CHANGE[_\-]?ME")

# --- 3. Локальные пути ------------------------------------------------------
# Граница токена важна: `/home/` внутри URL (`…/sites/tc46sc11/home/projects/`)
# локальным путём не является. Поэтому исключаем предшествующий `/`, букву, точку и дефис.
HOME_PATH_RE = re.compile(r"(?<![\w./-])/home/(?!<user>|\$)[A-Za-z0-9._-]+/")
WIN_PATH_RE = re.compile(r"(?<![\w.\\-])[A-Za-z]:\\Users\\(?!<user>)[^\\\s]+\\")

# --- 4. Служебные термины ---------------------------------------------------
# Термины собираются из фрагментов, чтобы этот сканер не содержал закрытых
# строк буквально: иначе его ловит гейт docs_as_code_sync как «утечку», хотя
# здесь они — шаблоны проверки, а не содержание продукта.
TERMS = (
    "Р" + "ЖД",
    "Е" + "АСД",
    "Ц" + "ЭД",
    "Д" + "СП",
    "Коммерческая " + "тайна",
    "Гриф " + "секретности",
)
TERM_RE = re.compile(r"(?<![а-яёА-ЯЁa-zA-Z])(" + "|".join(map(re.escape, TERMS)) + r")(?![а-яёА-ЯЁa-zA-Z])")


def snils_valid(digits: str) -> bool:
    """Контрольное число ПФР: сумма произведений на 9..1."""
    if len(digits) != 11 or digits == "12345678901":
        return False
    num = digits[:9]
    total = sum(int(num[i]) * (9 - i) for i in range(9))
    if total < 100:
        check = total
    elif total in (100, 101):
        check = 0
    else:
        check = total % 101
        if check == 100:
            check = 0
    return check == int(digits[9:])


def card_iin_ok(digits: str) -> bool:
    """Реальные платёжные системы по IIN: Visa, Mastercard, МИР, Amex, JCB.

    Без этого фильтра любой случайный 16-значный идентификатор,
    случайно прошедший Луна (≈10% чисел), считался бы картой и блокировал сборку.
    """
    if digits.startswith("4") or digits.startswith("35") or digits.startswith("37"):
        return True
    if digits[:2] in {"51","52","53","54","55"}:
        return True
    if 2221 <= int(digits[:4] or 0) <= 2720:
        return True
    if 2200 <= int(digits[:4] or 0) <= 2204:
        return True
    return False


def luhn_valid(digits: str) -> bool:
    total = 0
    parity = len(digits) % 2
    for i, ch in enumerate(digits):
        d = int(ch)
        if i % 2 == parity:
            d *= 2
            if d > 9:
                d -= 9
        total += d
    return total % 10 == 0


def _entropy(s: str) -> float:
    if not s:
        return 0.0
    freq = {c: s.count(c) for c in set(s)}
    return -sum((n / len(s)) * math.log2(n / len(s)) for n in freq.values())


def iter_files(root: Path):
    for path in sorted(root.rglob("*")):
        if not path.is_file():
            continue
        rel = path.relative_to(root)
        if rel.as_posix() in SKIP_FILES:
            continue
        parts = rel.parts
        if any(part in SKIP_DIRS for part in parts):
            continue
        # Составные каталоги («docs/ui», «docs/tasks») одним part не ловятся.
        posix = rel.as_posix()
        if any(d in SKIP_DIRS and (posix == d or posix.startswith(d + "/")) for d in SKIP_DIRS if "/" in d):
            continue
        if path.suffix.lower() in SKIP_SUFFIXES:
            continue
        yield rel.as_posix(), path


def check_text(rel: str, text: str) -> list[str]:
    hits: list[str] = []
    if rel in WHITELIST_FILES:
        return hits

    for lineno, line in enumerate(text.splitlines(), 1):
        if ALLOW_MARKER in line:
            continue

        for m in SNILS_RE.finditer(line):
            digits = "".join(m.groups())
            if snils_valid(digits):
                hits.append(f"{rel}:{lineno}: похоже на реальный СНИЛС (контрольное число сходится)")

        for m in CARD_RE.finditer(line):
            digits = re.sub(r"\D", "", m.group(0))
            if 13 <= len(digits) <= 19 and card_iin_ok(digits) and luhn_valid(digits):
                hits.append(f"{rel}:{lineno}: номер карты проходит алгоритм Луна")

        if PRIVATE_KEY_RE.search(line):
            hits.append(f"{rel}:{lineno}: приватный ключ в репозитории")

        for rx in TOKEN_RES:
            for m in rx.finditer(line):
                token = m.group(0)
                if token.startswith("sk-") and _entropy(token) < 3.0:
                    continue  # «sk-demo-not-real» и подобные примеры
                hits.append(f"{rel}:{lineno}: похоже на ключ/токен ({token[:6]}…)")

        if BEARER_RE.search(line):
            hits.append(f"{rel}:{lineno}: Bearer-токен в открытом виде")

        if rel.lower().endswith(".properties"):
            stripped = line.strip()
            if stripped and not stripped.startswith(("#", "!")):
                prop = PROPERTY_SECRET_RE.match(line)
                if prop:
                    value = prop.group("value").strip().strip("'\"")
                    if value and not PROPERTY_PLACEHOLDER_RE.search(value):
                        hits.append(
                            f"{rel}:{lineno}: пароль/парольная фраза в .properties "
                            f"({prop.group(1).lower()}=…)"
                        )

        if HOME_PATH_RE.search(line):
            hits.append(f"{rel}:{lineno}: локальный путь рабочей машины /home/<user>/")
        if WIN_PATH_RE.search(line):
            hits.append(f"{rel}:{lineno}: локальный путь рабочей машины C:\\Users\\<user>\\")

        for m in TERM_RE.finditer(line):
            hits.append(f"{rel}:{lineno}: служебный термин «{m.group(1)}» вне белого списка")

    return hits


def check_zip(zip_path: Path) -> list[str]:
    problems: list[str] = []
    if not zip_path.is_file():
        return [f"{zip_path}: архив не найден"]
    with zipfile.ZipFile(zip_path) as z:
        pycs = [n for n in z.namelist() if n.endswith((".pyc", ".pyo")) or "__pycache__" in n]
    if pycs:
        problems.append(f"{zip_path.name}: в архиве {len(pycs)} файл(ов) *.pyc/__pycache__")
    return problems


def self_test() -> int:
    """Минимум 4 RED-мутации и GREEN-контроль на временных фикстурах."""
    import tempfile

    red_cases = (
        ("M1 Bearer 20+", "bearer.txt", "Authorization: Bearer abcdefghijklmnopqrstuvwxyz0123456789\n", "Bearer-токен"),
        ("M2 password", "pass.properties", "password=supersecretvalue\n", "в .properties"),
        ("M3 passphrase", "pass.properties", "passphrase=supersecretvalue\n", "в .properties"),
        ("M4 storepass", "store.properties", "storepass=supersecretvalue\n", "в .properties"),
        ("M5 keypass", "store.properties", "keypass=supersecretvalue\n", "в .properties"),
    )
    green_cases = (
        ("G1 короткий Bearer", "bearer.txt", "Authorization: Bearer short\n"),
        ("G2 комментарий", "good.properties", "# password=supersecretvalue\n"),
        ("G3 плейсхолдер", "good.properties", "password=CHANGE_ME\n"),
        ("G4 пустое значение", "good.properties", "password=\n"),
    )

    caught = 0
    clean = 0
    with tempfile.TemporaryDirectory(prefix="dlp-cleanroom-selftest-") as td:
        tmp = Path(td)
        for label, rel, text, expected in red_cases:
            (tmp / rel).write_text(text, encoding="utf-8")
            found = check_text(rel, text)
            hit = any(expected in item for item in found)
            print(f"{'RED_OK' if hit else 'MISS'} {label}: {found}")
            caught += int(hit)
        for label, rel, text in green_cases:
            found = check_text(rel, text)
            ok = not found
            print(f"{'GREEN_OK' if ok else 'GREEN_FAIL'} {label}: {found}")
            clean += int(ok)

    if caught != len(red_cases) or clean != len(green_cases):
        print(
            f"DLP_SELF_TEST_FAIL red={caught}/{len(red_cases)} green={clean}/{len(green_cases)}",
            file=sys.stderr,
        )
        return 1
    print(f"DLP_SELF_TEST_PASS red={caught}/{len(red_cases)} green={clean}/{len(green_cases)}")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description="DLP / Clean-Room гейт (№602)")
    ap.add_argument("--root", default=str(ROOT))
    ap.add_argument("--zip", default="", help="релизный ZIP для проверки на *.pyc")
    ap.add_argument("--self-test", action="store_true", help="RED→GREEN на временных фикстурах")
    args = ap.parse_args()

    if args.self_test:
        return self_test()

    root = Path(args.root).resolve()
    problems: list[str] = []

    for rel, path in iter_files(root):
        try:
            raw = path.read_bytes()
        except OSError as exc:
            problems.append(f"{rel}: не читается ({exc})")
            continue
        # Бинарные файлы без суффикса не сканируем: там нет текстовых утечек,
        # а ложные совпадения внутри сериализованных данных только шумят.
        if b"\x00" in raw[:8192]:
            continue
        text = raw.decode("utf-8", errors="ignore")
        problems.extend(check_text(rel, text))

    if args.zip:
        problems.extend(check_zip(Path(args.zip)))

    if problems:
        print(f"DLP_CLEANROOM_FAIL: {len(problems)} нарушений", file=sys.stderr)
        for p in problems[:50]:
            print("  " + p, file=sys.stderr)
        if len(problems) > 50:
            print(f"  … ещё {len(problems) - 50}", file=sys.stderr)
        return 1

    print("DLP_CLEANROOM_OK: ПДн, ключей, Bearer/паролей, локальных путей и терминов не найдено")
    return 0


if __name__ == "__main__":
    sys.exit(main())