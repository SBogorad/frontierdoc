#!/usr/bin/env python3
"""Проактивный гейт приёмки пакетов: хеши манифеста мало, нужен живой Lean.

История бага: пакет Laplace v66.4.0 formal_lean_compile_and_lake_fix v1.0
проходил сверку SHA-256 и статические счётчики теорем, но содержал
некомпилирующийся фрагмент "exact ⟨h, h⟩" вместо "exact h". То есть цепочка
хешей удостоверяет неизменность байтов, но не доказывает корректность
формальных доказательств. Этот гейт закрывает дыру на приёмке: каждый ZIP
распаковывается во временный каталог вне репозитория, сверяется по схеме
frontierdoc_pkg_manifest_v1 и SHA-256 каждого файла, после чего все
formal/*.lean компилируются настоящим компилятором lean (rc обязан быть 0).

Если компилятор не найден, гейт не делает вид, что проверка прошла:
возвращается LEAN_NOT_FOUND_FAIL_CLOSED. Пути src/ в пакете запрещены
(ADR-001) и фиксируются отдельным нарушением.

Запуск:
    python3 scripts/verify_package_lean_compiles.py --self-test
    python3 scripts/verify_package_lean_compiles.py --packs-dir "$V66_PACKS_DIR"
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path, PurePosixPath
from typing import Mapping

sys.path.insert(0, str(Path(__file__).resolve().parent))
from zip_safe_extract import SafeExtractError, safe_extract  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
SCHEMA = "frontierdoc_pkg_manifest_v1"
LEAN_TIMEOUT_SEC = 120
PROBE_TIMEOUT_SEC = 20
# Мутация из найденного бага; в самотесте её отвергает заглушка компилятора.
BROKEN_TOKEN = "exact \u27e8h, h\u27e9"
PROBE_SOURCE = "namespace Probe\n\ntheorem probe : True := by trivial\n\nend Probe\n"
# Только файлы пакета под formal/: глобальный запрет сломал бы scripts/parity_corpus_verify.py.
EXEC_COMMAND_RE = re.compile(r"(?<![\w])#eval\b|\brun_cmd\b")

# Заглушка lean для самотеста: проверяет только, что гейт действительно
# запускает компиляцию и реагирует на rc!=0. Живой компилятор проверяется
# отдельно прогоном на реальных пакетах v66.4.0.
LEAN_STUB = '''#!/usr/bin/env python3
import os
import pathlib
import sys

marker = os.environ.get("FAKE_LEAN_INVOKED")
if marker:
    with open(marker, "a", encoding="utf-8") as f:
        f.write(sys.argv[1] + chr(10))
source = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
if "exact \\u27e8h, h\\u27e9" in source:
    print("error: invalid exact (mutation)", file=sys.stderr)
    raise SystemExit(1)
print("ok")
'''


def sha256_file(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def sha256_text(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def _is_safe_rel(rel: str) -> bool:
    """Относительный путь без выхода из каталога распаковки."""
    if not rel or rel.endswith("/") or "\\" in rel:
        return False
    pure = PurePosixPath(rel)
    return not pure.is_absolute() and ".." not in pure.parts


def read_manifest(pkg: Path) -> tuple[list[dict], list[str]]:
    """Проверить схему манифеста и вернуть список файловых записей."""
    manifest = pkg / "manifest.json"
    if not manifest.is_file():
        return [], ["MANIFEST_MISSING"]
    try:
        data = json.loads(manifest.read_text(encoding="utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError):
        return [], ["MANIFEST_BAD_JSON"]
    if not isinstance(data, dict) or data.get("schema_version") != SCHEMA:
        return [], ["BAD_SCHEMA"]
    files = data.get("files")
    if not isinstance(files, list) or not files:
        return [], ["BAD_SCHEMA:files"]

    entries: list[dict] = []
    problems: list[str] = []
    for index, entry in enumerate(files):
        if not isinstance(entry, dict):
            problems.append(f"BAD_SCHEMA:files[{index}]")
            continue
        rel = entry.get("path")
        digest = entry.get("sha256")
        if (not isinstance(rel, str) or not isinstance(digest, str)
                or not re.fullmatch(r"[0-9a-fA-F]{64}", digest)):
            problems.append(f"BAD_SCHEMA:files[{index}]")
            continue
        if not _is_safe_rel(rel):
            problems.append(f"UNSAFE_PATH:{rel}")
            continue
        entries.append(entry)
    return entries, problems


def _probe_lean(lean: str, env: Mapping[str, str]) -> bool:
    """Пробная компиляция: отсечь missing toolchain у shim'ов elan."""
    with tempfile.TemporaryDirectory(prefix="pkglean_probe_") as tmp:
        source = Path(tmp) / "Probe.lean"
        source.write_text(PROBE_SOURCE, encoding="utf-8")
        try:
            proc = subprocess.run(
                [lean, str(source)], cwd=tmp, capture_output=True, text=True,
                timeout=PROBE_TIMEOUT_SEC, env=dict(env),
            )
        except (OSError, subprocess.TimeoutExpired):
            return False
        return proc.returncode == 0


def resolve_lean(explicit: str | None = None, env: Mapping[str, str] | None = None) -> str | None:
    """Найти рабочий lean: явный путь, LEAN_BIN, PATH, затем toolchains elan.

    ~/.elan/bin/lean может быть shim'ом без настроенного toolchain по умолчанию:
    он отвечает на --version, но не компилирует файлы. Поэтому каждый кандидат
    проходит пробную компиляцию, и только рабочий бинарник попадает в гейт.
    """
    environ = os.environ if env is None else env
    candidates: list[str] = []

    def add(candidate: str | None) -> None:
        if candidate and candidate not in candidates:
            candidates.append(candidate)

    add(explicit)
    add(environ.get("LEAN_BIN"))
    add(shutil.which("lean", path=environ.get("PATH")))

    home = environ.get("HOME")
    if home:
        toolchains = Path(home) / ".elan" / "toolchains"
        # Сначала toolchain, закреплённый в lean-toolchain корня проекта.
        pin = (ROOT / "lean-toolchain").read_text(encoding="utf-8").strip() if (ROOT / "lean-toolchain").is_file() else ""
        pin_dir = pin.replace("/", "--").replace(":", "---")
        found = sorted(
            toolchains.glob("*/bin/lean"),
            key=lambda p: (p.parent.parent.name != pin_dir, str(p)),
        )
        for binary in found:
            add(str(binary))

    for candidate in candidates:
        if _probe_lean(candidate, environ):
            return candidate
    return None


def _src_violations(pkg: Path, rels: set[str]) -> list[str]:
    """ADR-001: пакет Слоя II не имеет права нести пути src/."""
    from_manifest = {rel for rel in rels if PurePosixPath(rel).parts[0] == "src"}
    from_disk = {
        path.relative_to(pkg).as_posix()
        for path in pkg.rglob("*")
        if path.is_file() and path.relative_to(pkg).parts[0] == "src"
    }
    return [f"ADR001_SRC_PATH_FORBIDDEN:{rel}" for rel in sorted(from_manifest | from_disk)]


def verify_package(pkg: Path, lean: str | None, timeout: int = LEAN_TIMEOUT_SEC) -> list[str]:
    """Сверить манифест, хеши и живую компиляцию; вернуть список нарушений."""
    entries, problems = read_manifest(pkg)
    rels = {entry["path"] for entry in entries}
    problems.extend(_src_violations(pkg, rels))

    bad_hash: set[str] = set()
    for entry in entries:
        rel = entry["path"]
        path = pkg / rel
        if not path.is_file():
            problems.append(f"MANIFEST_MISSING_FILE:{rel}")
            bad_hash.add(rel)
        elif sha256_file(path) != entry["sha256"]:
            # Не компилируем файл с не совпавшим хешем: это чужой код.
            problems.append(f"SHA_MISMATCH:{rel}")
            bad_hash.add(rel)

    lean_rels = {rel for rel in rels if rel.startswith("formal/") and rel.endswith(".lean")}
    for path in sorted((pkg / "formal").glob("*.lean")):
        rel = path.relative_to(pkg).as_posix()
        if rel not in lean_rels:
            problems.append(f"LEAN_FILE_NOT_IN_MANIFEST:{rel}")
        lean_rels.add(rel)

    # M6: исполняющие команды запрещены в formal/*.lean пакета, причём
    # проверка идёт по файлам на диске, а не только по манифесту. Такой файл
    # НЕ передаётся компилятору (Fail-Closed до запуска lean).
    forbidden: set[str] = set()
    for path in sorted(pkg.rglob("*.lean")):
        rel = path.relative_to(pkg).as_posix()
        if not (rel.startswith("formal/") or "/formal/" in rel):
            continue
        text = path.read_text(encoding="utf-8", errors="replace")
        match = EXEC_COMMAND_RE.search(text)
        if match:
            forbidden.add(rel)
            problems.append(
                f"LEAN_EXEC_COMMAND_FORBIDDEN:{rel}:{match.group(0)}"
            )

    if lean is None:
        problems.append("LEAN_NOT_FOUND_FAIL_CLOSED")
        return list(dict.fromkeys(problems))

    for rel in sorted(lean_rels - bad_hash - forbidden):
        path = pkg / rel
        if not path.is_file() or rel in forbidden:
            continue
        try:
            proc = subprocess.run(
                [lean, str(path)], cwd=str(pkg), capture_output=True, text=True,
                timeout=timeout, env=dict(os.environ),
            )
        except subprocess.TimeoutExpired:
            problems.append(f"LEAN_COMPILE_TIMEOUT:{rel}")
            continue
        except OSError as exc:
            problems.append(f"LEAN_COMPILE_EXEC_FAIL:{rel}:{exc}")
            continue
        if proc.returncode != 0:
            lines = (proc.stderr or proc.stdout).strip().splitlines()
            detail = lines[-1][:180] if lines else "no diagnostics"
            problems.append(f"LEAN_COMPILE_FAIL:{rel}:{detail}")
    return list(dict.fromkeys(problems))


def verify_zip(archive: Path, lean: str | None, timeout: int = LEAN_TIMEOUT_SEC) -> list[str]:
    """Распаковать ZIP во временный каталог и прогнать проверку пакета."""
    with tempfile.TemporaryDirectory(prefix="pkglean_zip_") as tmp:
        pkg = Path(tmp) / "pkg"
        pkg.mkdir()
        problems: list[str] = []
        try:
            with zipfile.ZipFile(archive) as zf:
                for name in zf.namelist():
                    if name.endswith("/"):
                        continue
                    if not _is_safe_rel(name):
                        problems.append(f"UNSAFE_PATH:{name}")
                    elif PurePosixPath(name).parts[0] == "src":
                        problems.append(f"ADR001_SRC_PATH_FORBIDDEN:{name}")
            safe_extract(archive, pkg)
        except SafeExtractError as exc:
            problems.append(f"ZIP_SAFE_EXTRACT_FAIL:{exc}")
        except (zipfile.BadZipFile, OSError) as exc:
            return [f"ZIP_READ_FAIL:{exc}"]
        problems.extend(verify_package(pkg, lean, timeout))
        return list(dict.fromkeys(problems))


def _write_test_package(pkg: Path, source: str, extra: dict[str, str] | None = None) -> None:
    """Собрать тестовый пакет с корректным манифестом во временном каталоге."""
    if pkg.exists():
        shutil.rmtree(pkg)
    files = {"formal/TestInvariants.lean": source}
    if extra:
        files.update(extra)
    for rel, text in files.items():
        path = pkg / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")
    entries = [
        {"path": rel, "sha256": sha256_text(text)}
        for rel, text in sorted(files.items())
    ]
    manifest = {
        "schema_version": SCHEMA,
        "package_id": "package-lean-compile-self-test",
        "files": entries,
    }
    (pkg / "manifest.json").write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf-8"
    )


def _zip_package(pkg: Path, archive: Path) -> None:
    with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as zf:
        for path in sorted(pkg.rglob("*")):
            if path.is_file():
                zf.write(path, path.relative_to(pkg).as_posix())


def self_test() -> int:
    """Шесть мутаций RED->GREEN: гейт обязан ловить каждую поломку."""
    results: list[tuple[str, bool, str]] = []
    with tempfile.TemporaryDirectory(prefix="pkglean_selftest_") as tmp:
        root = Path(tmp)
        work = root / "work"
        packs = root / "packs"
        packs.mkdir()
        stub = root / "fake_lean"
        stub.write_text(LEAN_STUB, encoding="utf-8")
        stub.chmod(0o700)

        good = "namespace SelfTest\n\ntheorem t : True := by trivial\n\nend SelfTest\n"
        bad = f"namespace SelfTest\n\ntheorem t : True := by {BROKEN_TOKEN}\n\nend SelfTest\n"

        # M1: эталонный пакет проходит гейт.
        _write_test_package(work, good)
        valid = packs / "valid.zip"
        _zip_package(work, valid)
        results.append(("M1 валидный пакет -> GREEN", verify_zip(valid, str(stub)) == [], "GREEN"))

        # M2: сломанное доказательство с обновлённым SHA-256 (баг v1.0).
        _write_test_package(work, bad)
        broken = packs / "broken_proof.zip"
        _zip_package(work, broken)
        problems = verify_zip(broken, str(stub))
        results.append((
            "M2 сломанный proof + актуальный SHA -> LEAN_COMPILE_FAIL",
            any(p.startswith("LEAN_COMPILE_FAIL") for p in problems), "LEAN_COMPILE_FAIL",
        ))

        # M3: содержимое изменено, хеш в манифесте не обновлён.
        _write_test_package(work, good)
        (work / "formal" / "TestInvariants.lean").write_text(bad, encoding="utf-8")
        tampered = packs / "tampered_hash.zip"
        _zip_package(work, tampered)
        problems = verify_zip(tampered, str(stub))
        results.append((
            "M3 контент без обновления хеша -> SHA_MISMATCH",
            any(p.startswith("SHA_MISMATCH") for p in problems), "SHA_MISMATCH",
        ))

        # M4: компилятор недоступен — fail-closed, а не зелёный результат.
        _write_test_package(work, good)
        missing = packs / "no_lean.zip"
        _zip_package(work, missing)
        empty_env = {"PATH": str(root / "empty-bin"), "HOME": str(root / "empty-home")}
        resolved = resolve_lean(env=empty_env)
        problems = verify_zip(missing, resolved)
        results.append((
            "M4 отсутствие lean -> LEAN_NOT_FOUND_FAIL_CLOSED",
            resolved is None and "LEAN_NOT_FOUND_FAIL_CLOSED" in problems,
            "LEAN_NOT_FOUND_FAIL_CLOSED",
        ))

        # M5: пакет несёт src/ — нарушение ADR-001.
        _write_test_package(work, good, {"src/leak.py": "secret = 1\n"})
        src_pack = packs / "src_path.zip"
        _zip_package(work, src_pack)
        problems = verify_zip(src_pack, str(stub))
        results.append((
            "M5 путь src/ в пакете -> ADR001_SRC_PATH_FORBIDDEN",
            any(p.startswith("ADR001_SRC_PATH_FORBIDDEN") for p in problems),
            "ADR001_SRC_PATH_FORBIDDEN",
        ))

        # M6: #eval внутри formal/*.lean пакета блокируется ДО запуска lean.
        _write_test_package(work, good, {"formal/EvalProbe.lean": "#eval 1 + 1\n"})
        m6_pack = packs / "eval_command.zip"
        _zip_package(work, m6_pack)
        marker = root / "fake_lean_invoked.txt"
        os.environ["FAKE_LEAN_INVOKED"] = str(marker)
        try:
            problems = verify_zip(m6_pack, str(stub))
        finally:
            os.environ.pop("FAKE_LEAN_INVOKED", None)
        invoked = marker.read_text(encoding="utf-8") if marker.exists() else ""
        m6_ok = (
            "LEAN_EXEC_COMMAND_FORBIDDEN:formal/EvalProbe.lean:#eval" in problems
            and not any(p.startswith("LEAN_COMPILE_FAIL") for p in problems)
            and "EvalProbe.lean" not in invoked
        )
        results.append((
            "M6 #eval в formal/*.lean -> LEAN_EXEC_COMMAND_FORBIDDEN без запуска lean",
            m6_ok, "LEAN_EXEC_COMMAND_FORBIDDEN",
        ))

    failed = [name for name, ok, _ in results if not ok]
    for name, ok, _ in results:
        print(f"  {'OK  ' if ok else 'FAIL'} {name}")
    if failed:
        print(f"PACKAGE_LEAN_COMPILE_SELF_TEST_FAIL mutations_caught={len(results) - len(failed)}/{len(results)}")
        for name in failed:
            print(f"  не поймано: {name}")
        return 1
    print(f"PACKAGE_LEAN_COMPILE_SELF_TEST_PASS mutations_caught={len(results)}/{len(results)}")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--packs-dir", default=os.environ.get("V66_PACKS_DIR"),
                    help="каталог ZIP-пакетов (по умолчанию V66_PACKS_DIR)")
    ap.add_argument("--lean", default=None, help="явный путь к компилятору lean")
    ap.add_argument("--timeout", type=int, default=LEAN_TIMEOUT_SEC,
                    help="таймаут компиляции одного файла, сек")
    ap.add_argument("--self-test", action="store_true", help="мутации RED->GREEN")
    args = ap.parse_args()

    if args.self_test:
        return self_test()

    if not args.packs_dir:
        print("PACKAGE_LEAN_COMPILE_FAIL")
        print("  - NO_PACKS_DIR_FAIL_CLOSED: задайте --packs-dir или V66_PACKS_DIR")
        return 1
    packs = Path(args.packs_dir)
    if not packs.is_dir():
        print("PACKAGE_LEAN_COMPILE_FAIL")
        print(f"  - PACKS_DIR_NOT_FOUND:{packs}")
        return 1
    archives = sorted(packs.glob("*.zip"))
    if not archives:
        print("PACKAGE_LEAN_COMPILE_FAIL")
        print(f"  - NO_PACKS_FOUND_FAIL_CLOSED:{packs}")
        return 1

    lean = resolve_lean(args.lean)
    if lean is None:
        print("PACKAGE_LEAN_COMPILE_FAIL")
        print("  - LEAN_NOT_FOUND_FAIL_CLOSED: рабочий lean не найден")
        return 1

    failed: list[str] = []
    compiled = 0
    for archive in archives:
        problems = verify_zip(archive, lean, args.timeout)
        if problems:
            failed.append(archive.name)
            print(f"FAIL {archive.name}")
            for problem in problems:
                print(f"  - {problem}")
        else:
            # Счётчик файлов нужен только для отчёта, проверка идёт внутри гейта.
            compiled += 1
            print(f"PASS {archive.name}")

    if failed:
        print(f"PACKAGE_LEAN_COMPILE_FAIL packages_failed={len(failed)}/{len(archives)}")
        return 1
    print(f"PACKAGE_LEAN_COMPILE_PASS packages={compiled} lean={lean}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
