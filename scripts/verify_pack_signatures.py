#!/usr/bin/env python3
"""Проактивный гейт подписей релизных ZIP-пакетов (Контур 3, v66.4.1).

Для каждого ``*.zip`` в каталоге требует соседний ``<zip>.sig.json``,
проверяет его через ``sign_zip_detached`` (schema frontierdoc-detached-zip-sig-v1)
и реестр ``config/agent_keys.json``. Дополнительно отвергает ситуацию, когда
один и тот же ``key_fingerprint`` заявлен разными ``signer_id`` — угроза из
``docs/SECURITY_THREAT_MODEL.md`` (п. 1.4: один агент подписывает за двоих).

Запуск:

    python3 scripts/verify_pack_signatures.py --packs-dir /tmp/packs
    python3 scripts/verify_pack_signatures.py            # V66_PACKS_DIR или SKIP
    python3 scripts/verify_pack_signatures.py --self-test

Пустой/незаданный каталог — явный SKIP с кодом 0. Любая находка — Fail-Closed,
код 1. Самотест создаёт ключи и подписи только во временном каталоге.
"""
from __future__ import annotations

import argparse
import base64
import contextlib
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCRIPTS = Path(__file__).resolve().parent
sys.path.insert(0, str(SCRIPTS))

IMPORT_ERROR = ""
try:
    import sign_zip_detached as szd
    from verify_attestation import (
        ensure_signing_key,
        key_fingerprint,
        public_key_from_private,
    )
except Exception as exc:  # pragma: no cover - диагностический путь
    szd = None
    IMPORT_ERROR = str(exc)

DEFAULT_KEYS = ROOT / "config" / "agent_keys.json"
MIN_TRUSTED_SIGNERS = 1


def _verify_signature(zip_path: Path, sig_path: Path, keys_path: Path) -> tuple[bool, str] | None:
    """Вернуть результат verify_detached или None, если нужен CLI-фолбэк."""
    if szd is None or not hasattr(szd, "verify_detached"):
        return None
    return szd.verify_detached(zip_path, sig_path, keys_path, min_signers=MIN_TRUSTED_SIGNERS)


def _verify_via_cli(zip_path: Path, sig_path: Path, keys_path: Path) -> tuple[bool, str]:
    proc = subprocess.run(
        [
            sys.executable,
            str(SCRIPTS / "sign_zip_detached.py"),
            "verify",
            "--zip", str(zip_path),
            "--sig", str(sig_path),
            "--keys", str(keys_path),
            "--min-signers", str(MIN_TRUSTED_SIGNERS),
        ],
        capture_output=True,
        text=True,
    )
    detail = (proc.stdout or proc.stderr or "").strip()
    return proc.returncode == 0, detail or f"CLI verify rc={proc.returncode}"


def check_pack(pack: Path, keys_path: Path) -> list[str]:
    """Проверить один ZIP и его подпись. Возвращает список проблем (пустой = OK)."""
    sig_path = Path(str(pack) + ".sig.json")
    problems: list[str] = []
    if not sig_path.is_file():
        return [f"{pack.name}: подпись отсутствует ({sig_path.name})"]

    try:
        envelope = json.loads(sig_path.read_text(encoding="utf-8"))
    except Exception as exc:
        return [f"{pack.name}: нечитаемый конверт подписи: {exc}"]
    if not isinstance(envelope, dict):
        return [f"{pack.name}: конверт подписи должен быть объектом JSON"]

    # Явно используем канонизацию sign_zip_detached: она же лежит в основе
    # verify_detached, и тут мы ловим урезанный/битый конверт до проверки.
    if szd is not None and hasattr(szd, "canonical_envelope_payload"):
        try:
            szd.canonical_envelope_payload(envelope)
        except Exception as exc:
            problems.append(f"{pack.name}: неканонический конверт подписи: {exc}")

    fingerprints: dict[str, str] = {}
    signers: dict[str, str] = {}
    entries = envelope.get("signatures")
    if not isinstance(entries, list):
        entries = []
        problems.append(f"{pack.name}: отсутствует список signatures")
    for entry in entries:
        if not isinstance(entry, dict):
            problems.append(f"{pack.name}: некорректная запись подписи")
            continue
        signer_id = str(entry.get("signer_id") or "")
        fingerprint = str(entry.get("key_fingerprint") or "")
        if not signer_id or not fingerprint:
            problems.append(f"{pack.name}: пустой signer_id/key_fingerprint")
            continue
        previous = fingerprints.get(fingerprint)
        if previous is not None and previous != signer_id:
            problems.append(
                f"{pack.name}: key_fingerprint {fingerprint[:12]}…используется "
                f"разными signer_id: {previous}, {signer_id}"
            )
        fingerprints[fingerprint] = signer_id
        previous_fp = signers.get(signer_id)
        if previous_fp is not None and previous_fp != fingerprint:
            problems.append(
                f"{pack.name}: signer_id {signer_id} заявлен с разными отпечатками ключа"
            )
        signers[signer_id] = fingerprint

    verdict = _verify_signature(pack, sig_path, keys_path)
    ok, msg = verdict if verdict is not None else _verify_via_cli(pack, sig_path, keys_path)
    if not ok:
        problems.append(f"{pack.name}: {msg}")
    return problems


def check_packs(packs_dir: Path, keys_path: Path) -> tuple[list[Path], list[str]]:
    packs = sorted(packs_dir.glob("*.zip"))
    problems: list[str] = []
    for pack in packs:
        problems.extend(check_pack(pack, keys_path))
    return packs, problems


# ───────────────────────────── самотест ─────────────────────────────

def _make_pack(path: Path) -> None:
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as zf:
        zf.writestr("manifest.json", '{"selftest": true}\n')


def _make_key(path: Path) -> Path:
    ensure_signing_key(path)
    return path


def _registry_entry(signer_id: str, key_path: Path) -> dict:
    pub = public_key_from_private(key_path)
    return {
        "agent_id": signer_id,
        "role": "builder",
        "status": "active",
        "public_key_b64": base64.b64encode(pub).decode("ascii"),
    }


def _write_registry(path: Path, entries: list[dict]) -> Path:
    path.write_text(
        json.dumps({"agents": entries}, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    return path


def _sign(pack: Path, signer: str, key: Path, out: Path | None = None) -> None:
    argv = [
        "sign", "--zip", str(pack), "--version", "v66.4.1-selftest",
        "--signer", signer, "--key", str(key),
    ]
    if out is not None:
        argv += ["--out", str(out)]
    with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
        rc = szd.main(argv)
    if rc != 0:
        raise RuntimeError(f"не удалось подписать фикстуру {pack.name}: rc={rc}")


def _cosign(pack: Path, sig: Path, signer: str, key: Path) -> None:
    argv = [
        "co-sign", "--zip", str(pack), "--sig", str(sig),
        "--signer", signer, "--key", str(key),
    ]
    with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
        rc = szd.main(argv)
    if rc != 0:
        raise RuntimeError(f"не удалось доподписать фикстуру {pack.name}: rc={rc}")


def self_test() -> int:
    if szd is None:
        print(f"PACK_SIG_SELF_TEST_FAIL: sign_zip_detached недоступен: {IMPORT_ERROR}", file=sys.stderr)
        return 1

    expected = (
        ("G1 доверенный подписант", "нет проблем", "green"),
        ("M1 отсутствует подпись", "подпись отсутствует", "red"),
        ("M2 подменённый ZIP", "mismatch", "red"),
        ("M3 недоверенный ключ", "untrusted signer", "red"),
        ("M4 одинаковый отпечаток у разных подписантов", "key_fingerprint", "red"),
    )
    passed = 0
    with tempfile.TemporaryDirectory(prefix="pack-sig-selftest-") as td:
        tmp = Path(td)
        key_zed = _make_key(tmp / "zed_ed25519.pem")
        key_rogue = _make_key(tmp / "rogue_ed25519.pem")
        keys_ok = _write_registry(tmp / "keys_ok.json", [_registry_entry("zed", key_zed)])
        keys_dup = _write_registry(
            tmp / "keys_dup.json",
            [_registry_entry("zed", key_zed), _registry_entry("droid", key_zed)],
        )

        base = tmp / "base"
        missing = tmp / "missing"
        tampered = tmp / "tampered"
        untrusted = tmp / "untrusted"
        dupfp = tmp / "dupfp"
        for directory in (base, missing, tampered, untrusted, dupfp):
            directory.mkdir()

        good = base / "good.zip"
        _make_pack(good)
        _sign(good, "zed", key_zed)

        # G1: корректная подпись доверенным сборщиком проходит.
        _, problems = check_packs(base, keys_ok)
        ok = not problems
        print(f"{'GREEN_OK' if ok else 'GREEN_FAIL'} G1 доверенный подписант: {problems}")
        passed += int(ok)

        # M1: копия архива без соседнего .sig.json.
        shutil.copy2(good, missing / "missing.zip")
        _, problems = check_packs(missing, keys_ok)
        hit = any("подпись отсутствует" in item for item in problems)
        print(f"{'RED_OK' if hit else 'MISS'} M1 отсутствует подпись: {problems}")
        passed += int(hit)

        # M2: подпись действительна, но байты архива изменены после подписания.
        shutil.copy2(good, tampered / "tampered.zip")
        shutil.copy2(base / "good.zip.sig.json", tampered / "tampered.zip.sig.json")
        with (tampered / "tampered.zip").open("ab") as fh:
            fh.write(b"tampered")
        _, problems = check_packs(tampered, keys_ok)
        hit = any("mismatch" in item for item in problems)
        print(f"{'RED_OK' if hit else 'MISS'} M2 подменённый ZIP: {problems}")
        passed += int(hit)

        # M3: подпись реальная, но signer_id отсутствует в реестре доверия.
        rogue_pack = untrusted / "rogue.zip"
        _make_pack(rogue_pack)
        _sign(rogue_pack, "rogue", key_rogue)
        _, problems = check_packs(untrusted, keys_ok)
        hit = any("untrusted signer" in item for item in problems)
        print(f"{'RED_OK' if hit else 'MISS'} M3 недоверенный ключ: {problems}")
        passed += int(hit)

        # M4: реестр доверяет двум агентам с одним ключом; verify_detached зелёный,
        # а гейт обязан отвернуть повтор отпечатка.
        dup_pack = dupfp / "dupfp.zip"
        _make_pack(dup_pack)
        _sign(dup_pack, "zed", key_zed)
        _cosign(dup_pack, dupfp / "dupfp.zip.sig.json", "droid", key_zed)
        _, problems = check_packs(dupfp, keys_dup)
        hit = any("key_fingerprint" in item for item in problems)
        print(f"{'RED_OK' if hit else 'MISS'} M4 одинаковый отпечаток: {problems}")
        passed += int(hit)

    if passed != len(expected):
        print(f"PACK_SIG_SELF_TEST_FAIL passed={passed}/{len(expected)}", file=sys.stderr)
        return 1
    print(f"PACK_SIG_SELF_TEST_PASS passed={passed}/{len(expected)}")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description="Гейт подписей релизных ZIP (v66.4.1)")
    ap.add_argument("--packs-dir", type=Path, default=None, help="каталог с *.zip и *.zip.sig.json")
    ap.add_argument("--keys", type=Path, default=DEFAULT_KEYS, help="реестр публичных ключей")
    ap.add_argument("--self-test", action="store_true", help="RED→GREEN на временных ключах и ZIP")
    args = ap.parse_args()

    if args.self_test:
        return self_test()

    packs_dir = args.packs_dir
    if packs_dir is None:
        env_dir = os.environ.get("V66_PACKS_DIR", "").strip()
        packs_dir = Path(env_dir) if env_dir else None
    if packs_dir is None:
        print("PACK_SIGNATURES_SKIP reason=каталог не задан (--packs-dir или V66_PACKS_DIR)")
        return 0
    if not packs_dir.is_dir():
        print(f"PACK_SIGNATURES_SKIP reason=каталог {packs_dir} отсутствует")
        return 0

    packs, problems = check_packs(packs_dir, args.keys.resolve())
    if not packs:
        print(f"PACK_SIGNATURES_SKIP reason=в каталоге {packs_dir} нет *.zip")
        return 0
    if problems:
        print(f"PACK_SIGNATURES_FAIL packages={len(packs)} problems={len(problems)}")
        for item in problems:
            print("  -", item)
        return 1
    print(f"PACK_SIGNATURES_PASS packages={len(packs)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
