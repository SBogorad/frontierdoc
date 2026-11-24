#!/usr/bin/env python3
"""
Negative Red-to-Green verification suite for aegis_tamper_and_hygiene_gate.py.
Proves that the gate actually FAILS on all 6 forbidden violations and PASSES on a clean tree.
"""

import json
import subprocess
import sys
import tempfile
from pathlib import Path

GATE = Path(__file__).resolve().parent / "aegis_tamper_and_hygiene_gate.py"


def make_clean_tree(base: Path) -> None:
    (base / "VERSION").write_text("54.3.0\n", encoding="utf-8")
    (base / "scripts").mkdir(parents=True, exist_ok=True)
    (base / "scripts" / "release_gate.py").write_text("print('ok')\n", encoding="utf-8")
    (base / "ui" / "src").mkdir(parents=True, exist_ok=True)
    (base / "ui" / "src" / "app.gleam").write_text('pub const label = "Согласовать в ₽"\n', encoding="utf-8")
    (base / "priv" / "ui" / "board-core").mkdir(parents=True, exist_ok=True)
    (base / "priv" / "ui" / "board-core" / "board_core_bg.wasm").write_bytes(b"\x00asm")
    (base / "site").mkdir(parents=True, exist_ok=True)
    (base / "site" / "index.md").write_text("# FrontierDoc v54.3.0\n", encoding="utf-8")
    (base / "site" / "releases.md").write_text("| v54.3.0 | deadbeef1234 |\n", encoding="utf-8")


def run_gate(root: Path, extra_args: list[str] | None = None) -> tuple[int, dict]:
    cmd = [sys.executable, str(GATE), "--root", str(root)] + (extra_args or [])
    proc = subprocess.run(cmd, capture_output=True, text=True)
    return proc.returncode, json.loads(proc.stdout)


def main() -> int:
    results = []

    # 1. Positive clean baseline
    with tempfile.TemporaryDirectory() as td:
        root = Path(td)
        make_clean_tree(root)
        rc, rep = run_gate(root, ["--expected-zip-sha256", "deadbeef1234567890", "--fail-on-wasm-dupes"])
        assert rc == 0 and rep["overall"] == "PASS", f"Clean tree failed: {rep}"
        results.append("PASS: clean_baseline")

    # 2. Negative: Clean-Room violation ("нитка графика" / "€")
    with tempfile.TemporaryDirectory() as td:
        root = Path(td)
        make_clean_tree(root)
        (root / "ui" / "src" / "app.gleam").write_text('pub const x = "Приказ о выделении нитки графика 100 €"\n', encoding="utf-8")
        rc, rep = run_gate(root)
        assert rc != 0 and rep["checks"]["cleanroom_ui"]["status"] == "FAIL"
        results.append("PASS: caught_cleanroom_and_euro")

    # 3. Negative: Forbidden `|| echo` in release script
    with tempfile.TemporaryDirectory() as td:
        root = Path(td)
        make_clean_tree(root)
        (root / "scripts" / "deepseek_flash_build_verify.sh").write_text("mix test || echo skipped\n", encoding="utf-8")
        rc, rep = run_gate(root)
        assert rc != 0 and rep["checks"]["no_skip_pass"]["status"] == "FAIL"
        results.append("PASS: caught_skip_equals_pass")

    # 4. Negative: Forbidden `.gradle` directory & `.key` leak
    with tempfile.TemporaryDirectory() as td:
        root = Path(td)
        make_clean_tree(root)
        (root / ".gradle").mkdir()
        (root / "secret.key").write_text("PRIVATE", encoding="utf-8")
        rc, rep = run_gate(root)
        assert rc != 0 and rep["checks"]["tree_hygiene"]["status"] == "FAIL"
        results.append("PASS: caught_gradle_and_key_leak")

    # 5. Negative: Stale site/releases.md version/SHA mismatch
    with tempfile.TemporaryDirectory() as td:
        root = Path(td)
        make_clean_tree(root)
        (root / "site" / "releases.md").write_text("| v53.2.2 | 000000000000 |\n", encoding="utf-8")
        rc, rep = run_gate(root, ["--expected-zip-sha256", "deadbeef1234567890"])
        assert rc != 0 and rep["checks"]["site_parity"]["status"] == "FAIL"
        results.append("PASS: caught_stale_site_parity")

    # 6. Negative: ADR-007 Tamper Guard (simultaneous edit to app code + protected gate in git diff)
    with tempfile.TemporaryDirectory() as td:
        root = Path(td)
        make_clean_tree(root)
        subprocess.run(["git", "-C", str(root), "init", "-q"], check=True)
        subprocess.run(["git", "-C", str(root), "config", "user.email", "test@local"], check=True)
        subprocess.run(["git", "-C", str(root), "config", "user.name", "Test"], check=True)
        subprocess.run(["git", "-C", str(root), "add", "."], check=True)
        subprocess.run(["git", "-C", str(root), "commit", "-q", "-m", "init"], check=True)
        # Tamper both app code and release_gate.py in one commit
        (root / "ui" / "src" / "app.gleam").write_text('pub const label = "Новое"\n', encoding="utf-8")
        (root / "scripts" / "release_gate.py").write_text("print('weakened')\n", encoding="utf-8")
        subprocess.run(["git", "-C", str(root), "add", "."], check=True)
        subprocess.run(["git", "-C", str(root), "commit", "-q", "-m", "tamper"], check=True)
        rc, rep = run_gate(root, ["--git-diff", "HEAD~1..HEAD"])
        assert rc != 0 and rep["checks"]["tamper_guard"]["status"] == "FAIL"
        results.append("PASS: caught_adr007_tamper_guard")

    # 7. Negative: Duplicate board_core_bg.wasm
    with tempfile.TemporaryDirectory() as td:
        root = Path(td)
        make_clean_tree(root)
        (root / "deploy" / "mobile").mkdir(parents=True)
        (root / "deploy" / "mobile" / "board_core_bg.wasm").write_bytes(b"\x00asm")
        rc, rep = run_gate(root, ["--fail-on-wasm-dupes"])
        assert rc != 0 and rep["checks"]["tree_hygiene"]["status"] == "FAIL"
        results.append("PASS: caught_wasm_duplication")

    print("\n".join(results))
    print(f"AEGIS_NEGATIVE_SUITE_OK ({len(results)}/7)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
