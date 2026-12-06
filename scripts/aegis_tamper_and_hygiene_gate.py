#!/usr/bin/env python3
"""
FrontierDoc — Aegis Tamper Guard, Clean-Room & Site Parity Gate (ADR-007 / v54.3.0)
Zero external dependencies (Python 3 stdlib only).

Checks enforced:
1. Tamper Guard (ADR-007 §1): blocks simultaneous edits to app code and protected
   verification scripts in the same git diff unless --allow-gate-change is passed.
2. No skip=pass: detects `|| echo` bypasses in release verification scripts.
3. Clean-Room & Currency hygiene: blocks proprietary names, legacy railway/antiquity
   remnants ("нитки графика", "турникет"), and Euro signs (€) in UI/site files.
4. Archive / Tree hygiene: blocks `.gradle`, `target`, `_build`, `node_modules`,
   `*.key`, `*.pem`, and flags duplicated `board_core_bg.wasm` copies.
5. Site-Artifact Parity (Invariant I-1): checks that `site/index.md` and
   `site/releases.md` mention the exact `VERSION` (and optional `.sha256` hash).
"""

import argparse
import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

PROTECTED_GATE_FILES = {
    "scripts/release_gate.py",
    "scripts/release_gate_negative_tests.py",
    "scripts/mutation_verify.py",
    "scripts/e2e_playwright_ui_verify.py",
    "scripts/contract_fuzzer.py",
    "scripts/docs_as_code_sync.py",
    "scripts/verify_attestation.py",
    "scripts/aegis_tamper_and_hygiene_gate.py",
    # ADR-007 карточка акта №350: новый страж границ защищён от ослабления вместе с кодом.
    "scripts/check_architecture_gates.py",
    "priv/ui/selftest.js",
}

RELEASE_SCRIPTS = [
    "scripts/deepseek_flash_build_verify.sh",
    "scripts/pre_commit_guard.sh",
    "scripts/release_gate.py",
]

FORBIDDEN_DIRS = {".gradle", "target", "_build", "node_modules"}
FORBIDDEN_KEY_EXTS = {".key", ".pem"}

CLEANROOM_PATTERNS = [
    (re.compile(r"нитки\s+графика|нитка\s+графика", re.I), "Устаревшая формулировка «нитка графика» (нарушение Clean-Room)"),
    (re.compile(r"\bтурникет\w*", re.I), "Устаревшее слово «турникет» в интерфейсе"),
    (re.compile(r"€"), "Символ евро (€) вместо рубля (₽)"),
    (re.compile(r"\b(?:ОАО\s+)?РЖД\b|\bЕАСД\b|\bАСУ\s+ЕСПП\b", re.I), "Упоминание сторонней корпоративной системы в открытом MIT-репозитории"),
]

UI_AND_SITE_SCAN_DIRS = ["ui/src", "priv/ui", "site"]
SCAN_EXTS = {".gleam", ".js", ".mjs", ".html", ".md", ".json", ".webmanifest"}


def check_tamper_guard(root: Path, diff_range: str | None, allow_gate_change: bool,
                       git_root: Path | None = None) -> dict:
    if not diff_range:
        return {"status": "SKIPPED_NOT_REQUESTED", "violations": []}
    # История живёт в исходном checkout, а не в распакованном ZIP: гейт проверяет
    # артефакт, но диапазон diff обязан вычисляться по настоящему git-дереву.
    history_root = git_root or root
    try:
        out = subprocess.check_output(
            ["git", "-C", str(history_root), "diff", "--name-only", diff_range],
            text=True,
            stderr=subprocess.STDOUT,
        )
    except Exception as exc:
        return {"status": "FAIL", "violations": [f"git diff failed for {diff_range}: {exc}"]}

    changed = [line.strip() for line in out.splitlines() if line.strip()]
    touched_gates = [f for f in changed if f in PROTECTED_GATE_FILES]
    touched_app = [f for f in changed if f not in PROTECTED_GATE_FILES and not f.startswith("docs/")]

    if touched_gates and touched_app and not allow_gate_change:
        return {
            "status": "FAIL",
            "violations": [
                f"ADR-007 Tamper Guard: одновременное изменение прикладного кода ({len(touched_app)} ф.) "
                f"и защищённых проверок ({', '.join(touched_gates)}) в одном диапазоне {diff_range}."
            ],
        }
    return {"status": "PASS", "violations": [], "touched_gates": touched_gates}


def check_no_skip_pass(root: Path) -> dict:
    violations = []
    for rel in RELEASE_SCRIPTS:
        p = root / rel
        if not p.exists():
            continue
        text = p.read_text(encoding="utf-8", errors="ignore")
        for idx, line in enumerate(text.splitlines(), 1):
            stripped = line.strip()
            if stripped.startswith("#"):
                continue
            if "|| echo" in stripped:
                violations.append(f"{rel}:{idx}: запрещённый обход «|| echo» в релизном скрипте")
    return {"status": "FAIL" if violations else "PASS", "violations": violations}


def check_cleanroom_and_ui(root: Path) -> dict:
    violations = []
    for rel_dir in UI_AND_SITE_SCAN_DIRS:
        base = root / rel_dir
        if not base.exists():
            continue
        for p in sorted(base.rglob("*")):
            if not p.is_file() or p.suffix.lower() not in SCAN_EXTS:
                continue
            rel = p.relative_to(root).as_posix()
            # Skip vendored compiled bundles where third-party comments may exist, except app.js & manifest
            if "board-core/board_core" in rel or rel.endswith(".min.js"):
                continue
            text = p.read_text(encoding="utf-8", errors="ignore")
            for pattern, reason in CLEANROOM_PATTERNS:
                if pattern.search(text):
                    violations.append(f"{rel}: {reason}")
    return {"status": "FAIL" if violations else "PASS", "violations": violations}


def check_tree_hygiene(root: Path, fail_on_wasm_dupes: bool) -> dict:
    violations = []
    warnings = []
    wasm_copies = []

    for dirpath, dirnames, filenames in os.walk(root):
        rel_dir = Path(dirpath).relative_to(root)
        # Do not descend into .git
        if ".git" in dirnames:
            dirnames.remove(".git")
        for d in list(dirnames):
            if d in FORBIDDEN_DIRS:
                violations.append(f"Запрещённый каталог в дереве/архиве: {(rel_dir / d).as_posix()}")
                dirnames.remove(d)
        for fn in filenames:
            p = Path(dirpath) / fn
            rel = p.relative_to(root).as_posix()
            if p.suffix.lower() in FORBIDDEN_KEY_EXTS:
                violations.append(f"Возможная утечка ключа: {rel}")
            if fn == "board_core_bg.wasm":
                wasm_copies.append(rel)

    if len(wasm_copies) > 1:
        msg = f"Обнаружено {len(wasm_copies)} копий board_core_bg.wasm: {', '.join(wasm_copies)}"
        if fail_on_wasm_dupes:
            violations.append(msg)
        else:
            warnings.append(msg)

    return {
        "status": "FAIL" if violations else "PASS",
        "violations": violations,
        "warnings": warnings,
        "wasm_copies": wasm_copies,
    }


def check_site_parity(root: Path, expected_sha256: str | None) -> dict:
    version_file = root / "VERSION"
    if not version_file.exists():
        return {"status": "FAIL", "violations": ["Отсутствует файл VERSION"]}
    version = version_file.read_text(encoding="utf-8").strip()
    violations = []

    for rel in ["site/index.md", "site/releases.md"]:
        p = root / rel
        if not p.exists():
            violations.append(f"Отсутствует файл витрины {rel}")
            continue
        text = p.read_text(encoding="utf-8", errors="ignore")
        if version not in text:
            violations.append(f"{rel}: не найдена актуальная версия {version} из VERSION")
        if rel == "site/releases.md" and expected_sha256:
            short_sha = expected_sha256.strip()[:12]
            if short_sha and short_sha not in text:
                violations.append(f"{rel}: не найден SHA-256 архива ({short_sha}…)")

    return {"status": "FAIL" if violations else "PASS", "version": version, "violations": violations}


def self_test() -> int:
    """Проверяет механику diff: ZIP без истории, двойная правка, явный доступ, app-only."""
    with tempfile.TemporaryDirectory(prefix="aegis-tamper-") as td:
        repo = Path(td) / "repo"
        repo.mkdir()
        subprocess.run(["git", "init", "-q", str(repo)], check=True)
        subprocess.run(["git", "-C", str(repo), "config", "user.email", "selftest@frontierdoc.local"], check=True)
        subprocess.run(["git", "-C", str(repo), "config", "user.name", "selftest"], check=True)
        (repo / "scripts").mkdir()
        gate = repo / "scripts" / "aegis_tamper_and_hygiene_gate.py"
        app = repo / "app.ex"
        gate.write_text("base\n", encoding="utf-8")
        app.write_text("base\n", encoding="utf-8")
        subprocess.run(["git", "-C", str(repo), "add", "."], check=True)
        subprocess.run(["git", "-C", str(repo), "commit", "-qm", "base"], check=True)
        artifact = Path(td) / "artifact"
        artifact.mkdir()
        (artifact / "VERSION").write_text("66.4.0\n", encoding="utf-8")
        cases = []
        r = check_tamper_guard(artifact, "HEAD~1..HEAD", False)
        cases.append(("zip без истории заблокирован", r["status"] == "FAIL" and "git diff failed" in r["violations"][0]))
        gate.write_text("changed\n", encoding="utf-8")
        app.write_text("changed\n", encoding="utf-8")
        subprocess.run(["git", "-C", str(repo), "add", "."], check=True)
        subprocess.run(["git", "-C", str(repo), "commit", "-qm", "gate+app"], check=True)
        r = check_tamper_guard(artifact, "HEAD~1..HEAD", False, git_root=repo)
        cases.append(("гейт+код без карточки заблокированы", r["status"] == "FAIL" and "ADR-007 Tamper Guard" in r["violations"][0]))
        r = check_tamper_guard(artifact, "HEAD~1..HEAD", True, git_root=repo)
        cases.append(("явное разрешение работает", r["status"] == "PASS"))
        app.write_text("app only\n", encoding="utf-8")
        subprocess.run(["git", "-C", str(repo), "add", "."], check=True)
        subprocess.run(["git", "-C", str(repo), "commit", "-qm", "app"], check=True)
        r = check_tamper_guard(artifact, "HEAD~1..HEAD", False, git_root=repo)
        cases.append(("только код разрешён", r["status"] == "PASS"))
    passed = 0
    for name, ok in cases:
        print(("OK   " if ok else "FAIL ") + name)
        passed += int(ok)
    if passed != len(cases):
        print(f"TAMPER_GIT_ROOT_SELF_TEST_FAIL cases={passed}/{len(cases)}")
        return 1
    print(f"TAMPER_GIT_ROOT_SELF_TEST_PASS cases={passed}/{len(cases)}")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Aegis Tamper Guard, Clean-Room & Site Parity Gate (ADR-007)")
    parser.add_argument("--root", default=".", help="Корень проверяемого репозитория или распакованного ZIP")
    parser.add_argument("--git-diff", default=None, help="Диапазон git diff для Tamper Guard (например, HEAD~1..HEAD)")
    parser.add_argument("--git-root", default=None, help="Checkout с историей git (по умолчанию --root); обязателен при проверке распакованного ZIP")
    parser.add_argument("--self-test", action="store_true", help="Негативные мутации механики Tamper Guard (RED->GREEN)")
    parser.add_argument("--allow-gate-change", action="store_true", help="Явное разрешение на правку защищённых скриптов по отдельной карточке")
    parser.add_argument("--expected-zip-sha256", default=None, help="Ожидаемый SHA-256 релизного ZIP для сверки с site/releases.md")
    parser.add_argument("--fail-on-wasm-dupes", action="store_true", help="Считать дубликаты board_core_bg.wasm ошибкой FAIL")
    parser.add_argument("--json-out", default=None, help="Путь для сохранения JSON-отчёта")
    args = parser.parse_args()

    if args.self_test:
        sys.exit(self_test())
    root = Path(args.root).resolve()
    checks = {
        "tamper_guard": check_tamper_guard(
            root, args.git_diff, args.allow_gate_change,
            Path(args.git_root).resolve() if args.git_root else None,
        ),
        "no_skip_pass": check_no_skip_pass(root),
        "cleanroom_ui": check_cleanroom_and_ui(root),
        "tree_hygiene": check_tree_hygiene(root, args.fail_on_wasm_dupes),
        "site_parity": check_site_parity(root, args.expected_zip_sha256),
    }

    overall = "PASS" if all(c["status"] != "FAIL" for c in checks.values()) else "FAIL"
    report = {"gate": "aegis_tamper_and_hygiene_gate", "adr": "ADR-007", "overall": overall, "checks": checks}

    out_str = json.dumps(report, ensure_ascii=False, indent=2)
    if args.json_out:
        Path(args.json_out).write_text(out_str + "\n", encoding="utf-8")
    print(out_str)
    return 0 if overall == "PASS" else 2


if __name__ == "__main__":
    sys.exit(main())
