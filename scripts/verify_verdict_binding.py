#!/usr/bin/env python3
"""SHA-bound verdict (по мотивам Rex/Claude-Code review loop, №753).

Проблема, которую закрываем: агент пишет «VERDICT: SHIP» / «AEGIS-GREEN»,
но через минуту рецензируемый текст правится — и вердикт молча применяется
к другому содержимому. Тот же класс, что подмена метаданных в №672 и
«модульный тест ≠ интеграция» в №746.

Контракт:
  verdict.json:
    {
      "target_path": "reports/zed/plan.md",     # что рецензировалось
      "target_sha256": "<sha256 байт файла>",   # что именно видел рецензент
      "verdict": "SHIP" | "HOLD",
      "reviewer": "egida",
      "reason": "…"
    }

  python3 verdict_binding.py sign   --target <file> --verdict SHIP \
      --reviewer egida --out verdict.json
  python3 verdict_binding.py verify --verdict verdict.json [--target <file>]

verify возвращает 0 только если:
  • SHA-256 текущего target == target_sha256 из verdict;
  • verdict ∈ {SHIP, HOLD};
  • target_path существует и читаем.
Любое расхождение → rc=2, fail-closed (никакого «почти совпало»).
"""
from __future__ import annotations

import argparse
import hashlib
import json
import sys
from pathlib import Path

VALID_VERDICTS = {"SHIP", "HOLD"}


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def sign(args: argparse.Namespace) -> int:
    target = Path(args.target).resolve()
    if not target.is_file():
        print(f"ERR: target не найден: {target}", file=sys.stderr)
        return 2
    verdict = args.verdict.strip().upper()
    if verdict not in VALID_VERDICTS:
        print(f"ERR: verdict должен быть SHIP или HOLD, получено {verdict!r}", file=sys.stderr)
        return 2
    record = {
        "target_path": str(target),
        "target_sha256": sha256_file(target),
        "verdict": verdict,
        "reviewer": args.reviewer,
        "reason": args.reason,
    }
    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(record, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"OK: {out} → {verdict} @ {record['target_sha256'][:16]}…")
    return 0


def verify(args: argparse.Namespace) -> int:
    try:
        rec = json.loads(Path(args.verdict).read_text(encoding="utf-8"))
    except Exception as e:
        print(f"ERR: не читается verdict: {e}", file=sys.stderr)
        return 2

    verdict = str(rec.get("verdict", "")).upper()
    if verdict not in VALID_VERDICTS:
        print(f"ERR: неверный verdict {verdict!r}", file=sys.stderr)
        return 2

    expected = str(rec.get("target_sha256", ""))
    if len(expected) != 64 or any(c not in "0123456789abcdef" for c in expected):
        print("ERR: target_sha256 не похож на sha256", file=sys.stderr)
        return 2

    target = Path(args.target or rec.get("target_path", ""))
    if not target.is_file():
        print(f"ERR: target не найден: {target}", file=sys.stderr)
        return 2

    actual = sha256_file(target)
    if actual != expected:
        print(
            f"ERR: VERDICT_STALE — рецензировался {expected[:16]}…, "
            f"сейчас {actual[:16]}… ({target})",
            file=sys.stderr,
        )
        return 2

    print(f"OK: {verdict} @ {actual[:16]}… ({target}) — текст не изменился")
    return 0


def self_test() -> int:
    """Детерминированная самопроверка: sign → verify → подмена → VERDICT_STALE."""
    import tempfile

    with tempfile.TemporaryDirectory(prefix="verdict_selftest_") as d:
        target = Path(d) / "plan.md"
        verdict = Path(d) / "verdict.json"
        target.write_text("plan v1\n", encoding="utf-8")
        if sign(argparse.Namespace(target=str(target), verdict="SHIP", reviewer="self-test",
                                   reason="self-test", out=str(verdict))) != 0:
            return 2
        if verify(argparse.Namespace(verdict=str(verdict), target=None)) != 0:
            return 2
        target.write_text("plan v2 — подмена\n", encoding="utf-8")
        # verify должен вернуть 2; перехватываем stdout/stderr не мешая конвейеру.
        import contextlib
        import io

        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            rc = verify(argparse.Namespace(verdict=str(verdict), target=None))
        if rc != 2:
            print("SELFTEST_FAIL: подмена текста не обнаружена", file=sys.stderr)
            return 2
    print("VERDICT_BINDING_SELFTEST_OK")
    return 0


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="SHA-bound verdict (Rex-style review loop)")
    sub = ap.add_subparsers(dest="cmd", required=True)

    s = sub.add_parser("sign", help="подписать вердикт под конкретный текст")
    s.add_argument("--target", required=True)
    s.add_argument("--verdict", required=True)
    s.add_argument("--reviewer", default="unknown")
    s.add_argument("--reason", default="")
    s.add_argument("--out", required=True)

    v = sub.add_parser("verify", help="проверить, что текст не подменили")
    v.add_argument("--verdict", required=True)
    v.add_argument("--target", default=None)

    sub.add_parser("self-test", help="детерминированная самопроверка гейта")

    args = ap.parse_args(argv)
    if args.cmd == "sign":
        return sign(args)
    if args.cmd == "verify":
        return verify(args)
    return self_test()


if __name__ == "__main__":
    raise SystemExit(main())
