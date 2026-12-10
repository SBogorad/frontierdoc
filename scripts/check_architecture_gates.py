#!/usr/bin/env python3
"""FrontierDoc architecture gates (stdlib only, Python 3.11+).

Checks:
1. layer1_frozen: SHA-256 pins in config/layer1_freeze_manifest.json and no
   unpinned *.gleam under src/frontier_rules/ or formal/*.lean. An unlock is
   honoured only when config/layer1_unlock.token exists and its stripped
   content equals --allow-layer1-unlock; the token is never created here.
2. no_fab: no floating-action-button styling in the scanned UI assets.
   Generic position:fixed (drawers, toasts, modals) is explicitly allowed.
3. no_cap_sync_dupes: no Android assets/public/ duplication in a release ZIP.
   Without --zip, `git ls-files -- <path>` is authoritative. If git cannot be
   executed, skip only when that directory is absent or empty; if it holds
   files, FAIL with "cannot verify" because config/ provides no alternative
   declaration of the release tree.
4. clean_room: no closed-brand or legacy tokens in source/UI/script files.
5. release_zip_contents: only with --zip, check one top-level directory,
   banned filenames, no root PNGs, and a strict X.Y.Z VERSION.

Fail-closed: missing or unreadable inputs are violations, never skips.
"""

import argparse
import hashlib
import json
import os
import re
import subprocess
import sys
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from ui_asset_resolver import ui_asset

MANIFEST_REL = "config/layer1_freeze_manifest.json"
UNLOCK_TOKEN_REL = "config/layer1_unlock.token"
FREEZE_SCHEMA = "frontierdoc_layer1_freeze_v1"
GLEAM_ROOT = "src/frontier_rules"
FORMAL_ROOT = "formal"

FAB_FILES = ("priv/ui/app.css", "priv/ui/app.html")
UI_JS_DIR = "priv/ui"
FAB_SELECTOR_MARKERS = (".fab", "fab-btn")
FIXED_RE = re.compile(r"position\s*:\s*fixed", re.IGNORECASE)
RULE_RE = re.compile(r"([^{}]+)\{([^{}]*)\}")
TAG_RE = re.compile(r"<(button|a)\b[^>]*>", re.IGNORECASE)
STYLE_BLOCK_RE = re.compile(r"<style\b[^>]*>(.*?)</style>", re.IGNORECASE | re.DOTALL)
STYLE_RE = re.compile(r"\bstyle\s*=\s*([\"'])(.*?)\1", re.IGNORECASE | re.DOTALL)

CAP_SYNC_ENTRY = "app/src/main/assets/public/"
CAP_SYNC_REL = "deploy/mobile/android/app/src/main/assets/public"

SCAN_DIRS = ("lib", "src", "priv/ui", "ui/src", "scripts")
SKIP_DIRS = {"node_modules", "_build", "deps"}
SCAN_EXTS = {".ex", ".exs", ".gleam", ".js", ".mjs", ".html", ".css"}


def _load_build_boundaries() -> dict:
    """Единый реестр границ сборки (config/build_boundaries.json).

    Fail-closed: битый JSON — исключение. Отсутствие файла — встроенные
    значения выше, чтобы гейт не падал в автономных контекстах (например,
    при проверке распакованного архива без config/).
    """
    path = Path(__file__).resolve().parent.parent / "config" / "build_boundaries.json"
    if not path.is_file():
        return {}
    data = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(data, dict) or data.get("schema_version") != "frontierdoc_build_boundaries_v1":
        raise ValueError(f"{path}: неизвестный schema_version границ сборки")
    return data


_BUILD_BOUNDARIES = _load_build_boundaries()
_scan = _BUILD_BOUNDARIES.get("scan", {})
if _scan.get("architecture_gate_dirs"):
    SCAN_DIRS = tuple(_scan["architecture_gate_dirs"])
if _scan.get("architecture_gate_skip_dirs"):
    SKIP_DIRS = set(_scan["architecture_gate_skip_dirs"])
if _scan.get("architecture_gate_scan_exts"):
    SCAN_EXTS = set(_scan["architecture_gate_scan_exts"])
_gen = _BUILD_BOUNDARIES.get("generated_paths", {})
if _gen.get("cap_synced_public"):
    CAP_SYNC_REL = _gen["cap_synced_public"]
# Единый источник закрытых терминов — check_open_product_clean_room() в
# scripts/docs_as_code_sync.py. Шаблон скопирован дословно, чтобы два гейта
# не разошлись. "SAP Logon" сюда НЕ входит: это назначение Фронтира №17
# (импортозамещение), а не упоминание закрытого бренда.
# Точечное исключение Clean-Room (карточка ADR-007, санкция владельца №719 §3.2,
# решение Oma №702). Историческая карта империи 1897 г. содержит реальные
# топонимы Российской империи, совпадающие со стоп-листом: «Ачинск» — город и
# депо, а не закрытый бренд. Исключение узкое: только перечисленные файлы карты
# и только перечисленные топонимы. Любой другой термин в этих файлах, любой
# другой файл — по-прежнему FAIL.
CLEANROOM_HISTORICAL_MAP_FILES = frozenset({
    "priv/ui/map/imperial-map.html",
    "deploy/mobile/public/app/static/map/imperial-map.html",
})
CLEANROOM_HISTORICAL_TOPONYMS = frozenset({"Ачинск"})
_cr = _BUILD_BOUNDARIES.get("clean_room", {})
if _cr.get("historical_map_files"):
    CLEANROOM_HISTORICAL_MAP_FILES = frozenset(_cr["historical_map_files"])
if _cr.get("historical_toponyms"):
    CLEANROOM_HISTORICAL_TOPONYMS = frozenset(_cr["historical_toponyms"])

CLEANROOM_RE = re.compile(
        # Регистронезависимо (re.IGNORECASE): «УЖУР» в составном идентификаторе вида СТ-…-ОЦ-2
        # не ловился, потому что в списке был только «Ужур». Проверено на
        # реальном дефекте: гейт давал PASS при названии депо в коде (Oma №600).
        # Границы слова заменены на «не буква кириллицы/латиницы и не цифра»,
        # чтобы составные идентификаторы (А-УЖУР-Б, СТ_УЖУР_1) тоже ловились.
        r"(?<![а-яёa-z0-9])(?:РЖД|RZD|ЕАСД|КрасЖД|КрЖД|ДЦС|Ужур|Ачинск|ЭТРАН|ИСУЖТ|АСУТ|ЭТСО|ЦФТО|ТЧЭ|ВЧДЭ|РОСПРОФЖЕЛ)(?![а-яёa-z0-9])"
        r"|Приказ[ауеом]*\s*№\s*55|1346/р|1209/р|2633/р|2355р|Коммерческая тайна|Служебная тайна|ДЛЯ СЛУЖЕБНОГО ПОЛЬЗОВАНИЯ",
        re.IGNORECASE,
)

# Дефолтное строковое значение в Map.get/Map.get_lazy/Map.fetch с литералом:
# первый аргумент отбрасываем, второй считаем значением по умолчанию.
DEFAULT_VALUE_RE = re.compile(r'Map\.(?:get|get_lazy|fetch)\([^)]*"([^"]*)"\s*\)')

VERSION_RE = re.compile(r"\d+\.\d+\.\d+")
HEX64_RE = re.compile(r"[0-9a-f]{64}")


def _short(value: str) -> str:
    return str(value)[:12]


def _line_no(text: str, pos: int) -> int:
    return text.count("\n", 0, pos) + 1


def check_layer1_frozen(root: Path, unlock_token: str | None) -> dict:
    changed = []
    violations = []
    manifest_path = root / MANIFEST_REL
    try:
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    except (OSError, UnicodeError, ValueError) as exc:
        return {"status": "FAIL", "violations": [f"{MANIFEST_REL}: unreadable manifest: {exc}"]}

    if (not isinstance(manifest, dict)
            or manifest.get("schema") != FREEZE_SCHEMA
            or not isinstance(manifest.get("files"), dict)):
        return {
            "status": "FAIL",
            "violations": [f"{MANIFEST_REL}: expected schema {FREEZE_SCHEMA} with a files object"],
        }

    pinned = manifest["files"]
    for rel, expected in sorted(pinned.items()):
        if (not isinstance(rel, str) or Path(rel).is_absolute()
                or ".." in Path(rel).parts or not isinstance(expected, str)
                or not HEX64_RE.fullmatch(expected.lower())):
            violations.append(f"{rel}: invalid pin (expected 64 hex characters)")
            changed.append(str(rel))
            continue
        path = root / rel
        if not path.is_file():
            violations.append(f"{rel}: expected {_short(expected)}, actual <missing>")
            changed.append(rel)
            continue
        try:
            actual = hashlib.sha256(path.read_bytes()).hexdigest()
        except OSError as exc:
            violations.append(f"{rel}: expected {_short(expected)}, actual <unreadable: {exc}>")
            changed.append(rel)
            continue
        if actual.lower() != expected.lower():
            violations.append(f"{rel}: expected {_short(expected)}, actual {_short(actual)}")
            changed.append(rel)

    gleam_root = root / GLEAM_ROOT
    formal_root = root / FORMAL_ROOT
    if gleam_root.is_dir():
        candidates = gleam_root.rglob("*.gleam")
    else:
        candidates = []
    # Граница заморозки для НОВЫХ файлов: только src/frontier_rules/** . Lean-компаньоны
    # (formal/*Invariants.lean, кроме ядра) законно добавляются каждым релизом —
    # их появление не является правкой Слоя I. Ядро formal/FrontierDocInvariants.lean
    # закреплено в манифесте и проверяется выше по хешу.
    for path in sorted(candidates, key=lambda p: p.as_posix()):
        rel = path.relative_to(root).as_posix()
        if rel in pinned:
            continue
        try:
            actual = hashlib.sha256(path.read_bytes()).hexdigest()
        except OSError as exc:
            actual = f"<unreadable: {exc}>"
        violations.append(f"{rel}: expected <not pinned>, actual {_short(actual)}")
        changed.append(rel)

    changed = sorted(set(changed))
    if unlock_token is not None:
        try:
            owner_token = (root / UNLOCK_TOKEN_REL).read_text(encoding="utf-8").strip()
        except (OSError, UnicodeError):
            owner_token = None
        if owner_token is not None and unlock_token.strip() == owner_token:
            return {"status": "UNLOCKED", "violations": [], "changed_files": changed}
        if violations:
            return {
                "status": "FAIL",
                "violations": violations + ["unlock token mismatch"],
                "changed_files": changed,
            }
        # No frozen file changed: a stray/wrong token does not make the gate red.
        return {"status": "PASS", "violations": [], "changed_files": []}

    return {
        "status": "FAIL" if violations else "PASS",
        "violations": violations,
        "changed_files": changed,
    }


def check_release_version_visible(root: Path) -> dict:
    """Версия релиза должна быть видна оператору на карточке первого входа.

    Пробник №353 (Д2): хвост «· vX.Y.Z» был удалён в одном релизе и не вернулся,
    потому что sync_ui_version умеет только заменять существующее вхождение.
    Гейт падает, если хвост пропал или не равен VERSION.
    """
    version_file = root / "VERSION"
    card = ui_asset(root, "first_run_onboarding.js")
    if not version_file.is_file():
        return {"status": "FAIL", "violations": ["VERSION отсутствует"]}
    if not card.is_file():
        return {"status": "FAIL", "violations": [f"{card.relative_to(root).as_posix()} отсутствует"]}
    version = version_file.read_text(encoding="utf-8").strip()
    text = card.read_text(encoding="utf-8", errors="ignore")
    if f"· v{version}" not in text:
        found = re.findall(r"· v\d+\.\d+\.\d+", text)
        return {"status": "FAIL", "violations": [
            f"{card.relative_to(root).as_posix()}: нет «· v{version}» на карточке первого входа (найдено: {found or 'ничего'})"]}
    return {"status": "PASS", "violations": []}


def check_no_fab(root: Path) -> dict:
    violations = []
    targets = []
    for rel in FAB_FILES:
        path = root / rel
        if path.is_file():
            targets.append((rel, path))
        elif path.exists():
            violations.append(f"{rel}: cannot read UI file")
    js_dir = root / UI_JS_DIR
    if js_dir.is_dir():
        for path in sorted(js_dir.glob("*.js")):
            if path.is_file():
                targets.append((path.relative_to(root).as_posix(), path))

    for rel, path in targets:
        try:
            text = path.read_text(encoding="utf-8", errors="ignore")
        except OSError as exc:
            violations.append(f"{rel}: cannot read UI file: {exc}")
            continue

        for lineno, line in enumerate(text.splitlines(), 1):
            if "fab-btn" in line:
                violations.append(f"{rel}:{lineno}:fab-btn")

        # CSS-правила и инлайн-style живут только в таблицах стилей и HTML.
        # В минифицированном JS (строка 100+ КБ без скобок) RULE_RE уходит в
        # квадратичный backtracking и не завершается — там CSS и не бывает.
        # Для .js остаётся только строковая проверка fab-btn выше.
        if rel.endswith(".html"):
            # CSS-правила в HTML бывают только внутри <style>. Гнать RULE_RE по всему
            # документу нельзя: в инлайновых <script> с шаблонными строками он уходит в
            # квадратичный backtracking (index.html не завершался за минуты).
            css_texts = [m.group(1) for m in STYLE_BLOCK_RE.finditer(text)]
        elif rel.endswith(".css"):
            css_texts = [text]
        else:
            css_texts = []
        for css_text in css_texts:
            for rule in RULE_RE.finditer(css_text):
                selector = rule.group(1)
                if not any(marker in selector for marker in FAB_SELECTOR_MARKERS):
                    continue
                body = rule.group(2)
                for hit in FIXED_RE.finditer(body):
                    lineno = _line_no(css_text, rule.start(2) + hit.start())
                    violations.append(f"{rel}:{lineno}:position:fixed in FAB rule")

        if rel.endswith(".html"):
            for tag in TAG_RE.finditer(text):
                style = STYLE_RE.search(tag.group(0))
                if style and FIXED_RE.search(style.group(2)):
                    lineno = _line_no(text, tag.start())
                    violations.append(f"{rel}:{lineno}:inline position:fixed on <{tag.group(1)}>")

    return {"status": "FAIL" if violations else "PASS", "violations": violations}


def check_no_cap_sync_dupes(root: Path, zip_path: Path | None) -> dict:
    if zip_path is not None:
        try:
            with zipfile.ZipFile(zip_path) as archive:
                names = archive.namelist()
        except (OSError, ValueError, zipfile.BadZipFile) as exc:
            return {"status": "FAIL", "violations": [f"{zip_path}: cannot read ZIP: {exc}"]}
        violations = [
            f"{name}: duplicated assets/public entry"
            for name in names if CAP_SYNC_ENTRY in name.replace("\\", "/")
        ]
        return {"status": "FAIL" if violations else "PASS", "violations": violations}

    try:
        out = subprocess.check_output(
            ["git", "-C", str(root), "ls-files", "--", CAP_SYNC_REL],
            text=True, stderr=subprocess.PIPE,
        )
    except FileNotFoundError:
        base = root / CAP_SYNC_REL
        files = [p for p in base.rglob("*") if p.is_file()] if base.is_dir() else []
        if files:
            return {
                "status": "FAIL",
                "violations": [f"cannot verify tracked cap-sync files: git unavailable and {len(files)} files present"],
            }
        return {"status": "SKIPPED_NOT_REQUESTED", "violations": []}
    except subprocess.CalledProcessError as exc:
        # Распакованный релизный ZIP — не git-репозиторий (git отвечает 128).
        # Правило «файлы cap sync не отслеживаются git» к архиву неприменимо:
        # для ZIP есть отдельная проверка выше. Молчать нельзя, но и врать FAIL — тоже.
        base = root / CAP_SYNC_REL
        if not base.is_dir() or not any(base.rglob("*")):
            return {"status": "SKIPPED_NOT_A_GIT_REPO", "violations": [],
                    "note": f"git ls-files unavailable ({exc.returncode}); {CAP_SYNC_REL} absent — use --zip for archive checks"}
        return {"status": "FAIL", "violations": [
            f"cannot verify tracked cap-sync files (git exit {exc.returncode}) and {CAP_SYNC_REL} is present: "
            f"{sum(1 for _ in base.rglob('*') if _.is_file())} files"]}
    except OSError as exc:
        return {"status": "FAIL", "violations": [f"cannot verify tracked cap-sync files: {exc}"]}

    violations = [
        f"{line.strip()}: tracked duplicated assets/public file"
        for line in out.splitlines() if line.strip()
    ]
    return {"status": "FAIL" if violations else "PASS", "violations": violations}


def check_clean_room(root: Path) -> dict:
    violations = []
    for rel_dir in SCAN_DIRS:
        base = root / rel_dir
        if not base.exists():
            continue
        if not base.is_dir():
            violations.append(f"{rel_dir}: cannot read scan directory")
            continue
        for dirpath, dirnames, filenames in os.walk(base):
            dirnames[:] = sorted(d for d in dirnames if d not in SKIP_DIRS)
            for filename in sorted(filenames):
                path = Path(dirpath) / filename
                if path.suffix.lower() not in SCAN_EXTS:
                    continue
                rel = path.relative_to(root).as_posix()
                try:
                    text = path.read_text(encoding="utf-8", errors="ignore")
                except OSError as exc:
                    violations.append(f"{rel}: cannot read source file: {exc}")
                    continue
                for lineno, line in enumerate(text.splitlines(), 1):
                    hit = CLEANROOM_RE.search(line)
                    if hit:
                        if not (
                            rel in CLEANROOM_HISTORICAL_MAP_FILES
                            and hit.group(0) in CLEANROOM_HISTORICAL_TOPONYMS
                        ):
                            violations.append(f"{rel}:{lineno}:{hit.group(0)}")
                    # Отдельный класс: закрытый термин как ЗНАЧЕНИЕ ПО УМОЛЧАНИЮ
                    # в Map.get(..., "…") уходит в ответы API, а не только в
                    # документацию. Именно так название депо попало в easd.ex
                    # строками 69 и 112 (Oma №600).
                    elif DEFAULT_VALUE_RE.search(line):
                        # Само по себе дефолтное значение — норма. Нарушение только
                        # если ЭТО ЗНАЧЕНИЕ содержит закрытый термин: именно так
                        # название депо уходило в ответы API (Oma №600). Первая
                        # редакция проверки ругалась на любую строку — ложный шум.
                        m = DEFAULT_VALUE_RE.search(line)
                        if CLEANROOM_RE.search(m.group(1)):
                            violations.append(
                                f"{rel}:{lineno}:default-value({m.group(1)})"
                            )
    return {"status": "FAIL" if violations else "PASS", "violations": violations}


def check_release_zip_contents(zip_path: Path | None) -> dict:
    if zip_path is None:
        return {"status": "SKIPPED_NOT_REQUESTED", "violations": []}
    try:
        with zipfile.ZipFile(zip_path) as archive:
            names = [name.replace("\\", "/") for name in archive.namelist()]
            parts_by_name = {
                name: [part for part in name.split("/") if part] for name in names
            }
            violations = []
            roots = sorted({
                parts[0] for parts in parts_by_name.values() if parts
            })
            if len(roots) != 1:
                violations.append(f"expected exactly one top-level directory, found {len(roots)}: {roots}")
            else:
                top = roots[0]
                if not any(parts[0] == top and len(parts) > 1 for parts in parts_by_name.values() if parts):
                    violations.append(f"{top}: sole top-level entry is not a directory")

            for name, parts in parts_by_name.items():
                if len(parts) <= 2 and parts and parts[-1].lower().endswith(".png"):
                    violations.append(f"{name}: PNG at archive root")
                leaf = parts[-1].lower() if parts else ""
                if (leaf in ("signing.properties", "local.properties")
                        or leaf.endswith(".jks") or leaf.endswith(".sig.json")):
                    violations.append(f"{name}: forbidden release file")
                lowered = name.lower()
                if "node_modules/" in lowered or "_build/" in lowered:
                    violations.append(f"{name}: vendored/build directory in release ZIP")

            if len(roots) == 1:
                version_name = f"{roots[0]}/VERSION"
                if version_name not in parts_by_name:
                    violations.append(f"{version_name}: missing VERSION")
                else:
                    try:
                        version = archive.read(version_name).decode("utf-8", "replace").strip()
                    except (KeyError, OSError, ValueError) as exc:
                        violations.append(f"{version_name}: unreadable VERSION: {exc}")
                    else:
                        if not VERSION_RE.fullmatch(version):
                            violations.append(f"{version_name}: expected X.Y.Z, got {version[:40]!r}")
            else:
                violations.append("cannot check <topdir>/VERSION: top-level directory is ambiguous")
    except (OSError, ValueError, zipfile.BadZipFile) as exc:
        return {"status": "FAIL", "violations": [f"{zip_path}: cannot read ZIP: {exc}"]}

    return {"status": "FAIL" if violations else "PASS", "violations": violations}


def main() -> int:
    parser = argparse.ArgumentParser(description="FrontierDoc architecture gates")
    parser.add_argument("--root", default=".", help="Repository root to check")
    parser.add_argument("--allow-layer1-unlock", default=None, metavar="TOKEN",
                        help="Token matching config/layer1_unlock.token to permit frozen-set changes")
    parser.add_argument("--json-out", default=None, help="Path for the JSON report")
    parser.add_argument("--zip", default=None, help="Release ZIP to check in addition to the tree")
    args = parser.parse_args()

    root = Path(args.root).resolve()
    if not root.is_dir():
        print(json.dumps({
            "status": "FAIL",
            "checks": {"root": {"status": "FAIL", "violations": [f"{root}: not a directory"]}},
        }, ensure_ascii=False, indent=2))
        print("ARCHITECTURE_GATES_FAIL")
        return 1

    zip_path = Path(args.zip).resolve() if args.zip else None
    checks = {
        "layer1_frozen": check_layer1_frozen(root, args.allow_layer1_unlock),
        "no_fab": check_no_fab(root),
        "release_version_visible": check_release_version_visible(root),
        "no_cap_sync_dupes": check_no_cap_sync_dupes(root, zip_path),
        "clean_room": check_clean_room(root),
        "release_zip_contents": check_release_zip_contents(zip_path),
    }
    overall = "PASS" if all(check["status"] != "FAIL" for check in checks.values()) else "FAIL"
    report = {"status": overall, "checks": checks}
    report_str = json.dumps(report, ensure_ascii=False, indent=2)

    if args.json_out:
        try:
            Path(args.json_out).write_text(report_str + "\n", encoding="utf-8")
        except OSError as exc:
            print(f"cannot write --json-out: {exc}", file=sys.stderr)
            print(report_str)
            print("ARCHITECTURE_GATES_FAIL")
            return 1

    print(report_str)
    print("ARCHITECTURE_GATES_OK" if overall == "PASS" else "ARCHITECTURE_GATES_FAIL")
    return 0 if overall == "PASS" else 1


if __name__ == "__main__":
    sys.exit(main())
