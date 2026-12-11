#!/usr/bin/env python3
"""Проверка Ed25519-подписи build_attestation.json (Контур C, задача 53.1).

Одновременно служит библиотекой для scripts/build_attestation.py и
scripts/attestation_negative_tests.py: канонизация payload, работа с ключами,
подпись и верификация через cryptography (если она уже установлена) с
обязательным fallback на BEAM (:crypto / :public_key через mise exec -- elixir).

Интерфейс:
    python3 scripts/verify_attestation.py \
        [--file PATH] [--keys PATH] [--expected-parent-sha256 SHA256]

Код возврата: 0 — подпись и все инварианты верны, 2 — ошибка верификации,
1 — неожиданная ошибка (например, отсутствие инструментов).
"""
from __future__ import annotations

import argparse
import base64
import binascii
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from source_tree_hash import source_tree_sha256  # noqa: E402
from zip_safe_extract import safe_extract  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_ATTESTATION = ROOT / "build_attestation.json"
DEFAULT_KEYS = ROOT / "config" / "agent_keys.json"
# ADR-011: legacy priv/ui/app.js retired; canonical Lustre bundle is authoritative.
BUNDLE_PATH = ROOT / "priv" / "ui" / "lustre" / "frontierdoc_ui.js"
# Функциональные маркеры актуального UI (Oma №544): размер и mtime подделываются
# одним `touch`/обрезкой, а содержимое — нет. Каждый маркер — конкретная
# возможность, которая была потеряна в регрессии v66.0.4.
# ADR-011: markers now describe the Lustre MVU app (type-safe virtual DOM).
BUNDLE_MARKERS = ("frontierdoc", "Bearer", "x-csrf-token", "api/auth")
# ADR-011: canonical Gleam/JS source of the Lustre bundle.
BUNDLE_SOURCE = ROOT / "packages" / "ui_lustre" / "src" / "frontierdoc_ui.gleam"
DEFAULT_SIGNING_KEY = Path.home() / ".config" / "frontier_doc" / "zed_ed25519.key"

SIGNER_ID = "zed"
SIGNATURE_ALG = "ed25519"
SIGNATURE_BYTES = 64
PUBLIC_KEY_BYTES = 32
HEX64 = re.compile(r"^[0-9a-f]{64}$")

# Из подписываемого payload исключаются как поле подписи, так и поля,
# которые заполняются/меняются уже после подписи сборщиком.
EXCLUDED_FROM_PAYLOAD = frozenset(
    {"signature_b64", "accepted_by_human_owner", "zip_sha256", "zip_name"}
)
# Эти поля больше не должны встречаться в attestation вообще.
FORBIDDEN_FIELDS = frozenset({"signature_hex", "zip_sha256", "zip_name"})


class AttestationError(Exception):
    """Ошибка сборки/проверки attestation (Fail-Closed)."""


# ---------------------------------------------------------------------------
# Канонизация и хеши
# ---------------------------------------------------------------------------

def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with Path(path).open("rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def canonical_payload(attestation: dict) -> bytes:
    """Канонический JSON без исключённых полей (до подписи).

    sort_keys + минимальные разделители + UTF-8 без экранирования.
    """
    payload = {k: v for k, v in attestation.items() if k not in EXCLUDED_FROM_PAYLOAD}
    return json.dumps(
        payload, sort_keys=True, separators=(",", ":"), ensure_ascii=False
    ).encode("utf-8")


def key_fingerprint(public_key: bytes) -> str:
    return hashlib.sha256(public_key).hexdigest()


def _exact_b64(value: object, expected_bytes: int, field: str) -> bytes:
    if not isinstance(value, str):
        raise AttestationError(f"{field}: ожидается строка Base64")
    try:
        raw = base64.b64decode(value, validate=True)
    except (binascii.Error, ValueError) as exc:
        raise AttestationError(f"{field}: некорректный Base64 ({exc})") from exc
    if len(raw) != expected_bytes:
        raise AttestationError(
            f"{field}: ожидается {expected_bytes} байт, получено {len(raw)}"
        )
    if base64.b64encode(raw).decode("ascii") != value:
        raise AttestationError(f"{field}: Base64 должен быть каноническим (без переносов)")
    return raw


# ---------------------------------------------------------------------------
# Криптобэкенды: cryptography (если уже стоит) -> BEAM (:crypto, :public_key)
# ---------------------------------------------------------------------------

def _cryptography_api():
    try:
        from cryptography.hazmat.primitives import serialization
        from cryptography.hazmat.primitives.asymmetric.ed25519 import (
            Ed25519PrivateKey,
            Ed25519PublicKey,
        )
    except Exception:
        return None
    return serialization, Ed25519PrivateKey, Ed25519PublicKey


def _beam(script: str, args: list[str]) -> str:
    """Выполняет Elixir-скрипт фиксированным тулчейном через mise."""
    if shutil.which("mise"):
        command = ["mise", "exec", "--", "elixir", "-e", script, "--", *args]
    elif shutil.which("elixir"):
        command = ["elixir", "-e", script, "--", *args]
    else:
        raise AttestationError("нет ни mise, ни elixir: нужен BEAM для Ed25519 (:crypto)")
    try:
        proc = subprocess.run(
            command, capture_output=True, text=True, timeout=120, cwd=ROOT
        )
    except OSError as exc:
        raise AttestationError(f"не удалось запустить BEAM: {exc}") from exc
    if proc.returncode != 0:
        detail = (proc.stderr or proc.stdout or "").strip()
        raise AttestationError(f"BEAM-бэкенд завершился с кодом {proc.returncode}: {detail}")
    return proc.stdout.strip()


# Общий фрагмент: достаёт 32-байтный seed из PKCS#8 Ed25519 PEM через
# :public_key.pem_decode/1. вызывающий код использует System.argv().
_BEAM_PEM_SEED = """
[{:PrivateKeyInfo, der, _}] = :public_key.pem_decode(File.read!(Enum.at(System.argv(), 0)))
seed = case der do
  <<48, 46, 2, 1, 0, 48, 5, 6, 3, 43, 101, 112, 4, 34, 4, 32, s::binary-size(32)>> -> s
  _ -> raise "expected PKCS8 Ed25519 private key"
end
"""

_BEAM_SIGN = _BEAM_PEM_SEED + """
msg = Base.decode16!(Enum.at(System.argv(), 1), case: :lower)
IO.puts(Base.encode64(:crypto.sign(:eddsa, :none, msg, [seed, :ed25519])))
"""

_BEAM_VERIFY = """
[pub_hex, msg_hex, sig_hex] = System.argv()
pub = Base.decode16!(pub_hex, case: :lower)
msg = Base.decode16!(msg_hex, case: :lower)
sig = Base.decode16!(sig_hex, case: :lower)
IO.puts(if :crypto.verify(:eddsa, :none, msg, sig, [pub, :ed25519]), do: "OK", else: "FAIL")
"""

_BEAM_PUBLIC = _BEAM_PEM_SEED + """
{pub, _} = :crypto.generate_key(:eddsa, :ed25519, seed)
IO.puts(Base.encode64(pub))
"""

_BEAM_GENERATE = """
{pub, priv} = :crypto.generate_key(:eddsa, :ed25519)
der = <<48, 46, 2, 1, 0, 48, 5, 6, 3, 43, 101, 112, 4, 34, 4, 32>> <> priv
pem = :public_key.pem_encode([{:PrivateKeyInfo, der, :not_encrypted}])
IO.puts(Base.encode64(pub))
IO.puts(Base.encode64(pem))
"""


def _read_private_pem(path: Path) -> bytes:
    try:
        return Path(path).expanduser().read_bytes()
    except OSError as exc:
        raise AttestationError(f"не удалось прочитать приватный ключ {path}: {exc}") from exc


def public_key_from_private(path: Path) -> bytes:
    """32 байта открытого Ed25519-ключа из PKCS#8 PEM."""
    api = _cryptography_api()
    if api is not None:
        serialization, _, _ = api
        try:
            key = serialization.load_pem_private_key(_read_private_pem(path), password=None)
            return key.public_key().public_bytes(
                encoding=serialization.Encoding.Raw,
                format=serialization.PublicFormat.Raw,
            )
        except Exception:
            pass  # fallback на BEAM
    out = _beam(_BEAM_PUBLIC, [str(Path(path).expanduser())])
    return _exact_b64(out.splitlines()[0], PUBLIC_KEY_BYTES, "public_key_b64")


def sign_message(message: bytes, key_path: Path) -> bytes:
    """Возвращает 64 байта подписи Ed25519."""
    pem = _read_private_pem(key_path)
    api = _cryptography_api()
    if api is not None:
        serialization, Ed25519PrivateKey, _ = api
        try:
            key = serialization.load_pem_private_key(pem, password=None)
            if not isinstance(key, Ed25519PrivateKey):
                raise AttestationError("приватный ключ должен быть Ed25519")
            return key.sign(message)
        except AttestationError:
            raise
        except Exception:
            pass  # fallback на BEAM
    out = _beam(_BEAM_SIGN, [str(Path(key_path).expanduser()), message.hex()])
    return _exact_b64(out.splitlines()[0], SIGNATURE_BYTES, "signature_b64")


def verify_signature(public_key: bytes, message: bytes, signature: bytes) -> bool:
    api = _cryptography_api()
    if api is not None:
        _, _, Ed25519PublicKey = api
        try:
            Ed25519PublicKey.from_public_bytes(public_key).verify(signature, message)
            return True
        except Exception:
            return False
    out = _beam(_BEAM_VERIFY, [public_key.hex(), message.hex(), signature.hex()])
    result = out.splitlines()[0].strip().upper() if out else ""
    if result not in {"OK", "FAIL"}:
        raise AttestationError(f"неожиданный ответ BEAM-верификатора: {out!r}")
    return result == "OK"


def ensure_signing_key(path: Path | str | None = None) -> tuple[Path, bytes, bool]:
    """Гарантирует наличие приватного PKCS#8 PEM с режимом 0600.

    Возвращает (путь, открытый ключ, создан_ли_файл). Приватный ключ никогда
    не попадает в репозиторий: путь по умолчанию вне рабочего дерева.
    """
    key_path = Path(path or os.environ.get("FRONTIER_SIGNING_KEY_PATH") or DEFAULT_SIGNING_KEY)
    key_path = key_path.expanduser()
    created = False
    if not key_path.exists():
        out = _beam(_BEAM_GENERATE, [])
        lines = out.splitlines()
        if len(lines) < 2:
            raise AttestationError("BEAM не вернул сгенерированную пару Ed25519-ключей")
        public_key = _exact_b64(lines[0], PUBLIC_KEY_BYTES, "public_key_b64")
        pem = base64.b64decode(lines[1], validate=True)
        if b"-----BEGIN PRIVATE KEY-----" not in pem:
            raise AttestationError("сгенерированный PEM не является PKCS#8 PrivateKeyInfo")
        key_path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
        try:
            fd = os.open(key_path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        except FileExistsError as exc:
            raise AttestationError(f"ключ появился concurrently: {key_path}") from exc
        with os.fdopen(fd, "wb") as fh:
            fh.write(pem)
        created = True
    else:
        if not key_path.is_file():
            raise AttestationError(f"путь ключа не является файлом: {key_path}")
        mode = key_path.stat().st_mode & 0o777
        if mode != 0o600:
            try:
                key_path.chmod(0o600)
            except OSError as exc:
                raise AttestationError(f"ключ {key_path} должен иметь режим 0600: {exc}") from exc
        public_key = public_key_from_private(key_path)
    return key_path, public_key, created


# ---------------------------------------------------------------------------
# Реестр публичных ключей
# ---------------------------------------------------------------------------

def _registry_entries(registry: object) -> list[dict]:
    if isinstance(registry, list):
        return [e for e in registry if isinstance(e, dict)]
    if isinstance(registry, dict):
        for field in ("agents", "keys", "signers"):
            value = registry.get(field)
            if isinstance(value, list):
                return [e for e in value if isinstance(e, dict)]
    raise AttestationError("config/agent_keys.json: ожидается список записей или объект с agents")


def load_registry(keys_path: Path) -> list[dict]:
    try:
        registry = json.loads(Path(keys_path).read_text(encoding="utf-8"))
    except OSError as exc:
        raise AttestationError(f"не удалось прочитать реестр ключей {keys_path}: {exc}") from exc
    except json.JSONDecodeError as exc:
        raise AttestationError(f"{keys_path}: некорректный JSON ({exc})") from exc
    entries = _registry_entries(registry)
    if not entries:
        raise AttestationError(f"{keys_path}: реестр публичных ключей пуст")
    return entries


def find_signer(registry_entries: list[dict], signer_id: str) -> dict:
    matches = [e for e in registry_entries if e.get("agent_id") == signer_id]
    if not matches:
        raise AttestationError(f"signer_id {signer_id!r} отсутствует в реестре ключей")
    if len(matches) > 1:
        raise AttestationError(f"signer_id {signer_id!r} дублируется в реестре ключей")
    entry = matches[0]
    status = entry.get("status")
    if status != "active":
        raise AttestationError(f"signer_id {signer_id!r} имеет status={status!r}, ожидается 'active'")
    return entry


def ensure_registry_signer(public_key: bytes, keys_path: Path | None = None) -> None:
    """Создаёт реестр с активным сборщиком или проверяет его запись."""
    keys_path = Path(keys_path or DEFAULT_KEYS)
    if not keys_path.exists():
        keys_path.parent.mkdir(parents=True, exist_ok=True)
        registry = {
            "agents": [
                {
                    "agent_id": SIGNER_ID,
                    "role": "builder",
                    "status": "active",
                    "public_key_b64": base64.b64encode(public_key).decode("ascii"),
                }
            ]
        }
        keys_path.write_text(json.dumps(registry, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        return
    entry = find_signer(load_registry(keys_path), SIGNER_ID)
    if entry.get("role") != "builder":
        raise AttestationError(f"роль {SIGNER_ID!r} в реестре должна быть 'builder'")
    registered = _exact_b64(entry.get("public_key_b64"), PUBLIC_KEY_BYTES, "public_key_b64")
    if registered != public_key:
        raise AttestationError(
            f"публичный ключ {SIGNER_ID!r} в {keys_path} не совпадает с FRONTIER_SIGNING_KEY_PATH "
            f"(реестр: {key_fingerprint(registered)}, ключ: {key_fingerprint(public_key)})"
        )


# ---------------------------------------------------------------------------
# Проверка attestation
# ---------------------------------------------------------------------------

def verify_bundle(attestation: dict, root: Path | None = None) -> None:
    """Гейт свежести и паритета Lustre-бандла (Oma №539, Orca №541).

    `BUNDLE_PATH` был объявлен и ни разу не использован — из-за этого зелёный акт
    прошёл при `app.js` 216 629 Б без «Журнала Меркла». Теперь аттестация
    сверяется с реально отгружаемым файлом, а сам файл — с отслеживаемым
    зеркалом, из которого он попадает в ZIP и APK.
    """
    base = root or ROOT
    bundle = base / "priv" / "ui" / "lustre" / "frontierdoc_ui.js"
    if not bundle.is_file():
        raise AttestationError(f"бандл не найден: {bundle} (гейт свежести Oma №539)")

    data = bundle.read_bytes()
    actual_size = len(data)
    declared_size = attestation.get("lustre_bundle_bytes")
    if isinstance(declared_size, int) and declared_size > 0 and actual_size != declared_size:
        raise AttestationError(
            f"lustre_bundle_bytes: в attestation {declared_size}, фактически {actual_size}"
        )

    actual_sha = hashlib.sha256(data).hexdigest()
    declared_sha = attestation.get("artifact_sha256")
    if isinstance(declared_sha, str) and HEX64.match(declared_sha) and actual_sha != declared_sha:
        raise AttestationError(
            f"artifact_sha256 не совпадает с priv/ui/lustre/frontierdoc_ui.js: {declared_sha} != {actual_sha}"
        )

    # ADR-011: BUILD_APK=0 — зеркала Lustre-бандла в deploy/ нет; при его
    # появлении паритет по-прежнему проверяется побайтово (Orca №541).
    mirror = base / "deploy" / "mobile" / "public" / "app" / "static" / "lustre" / "frontierdoc_ui.js"
    if mirror.is_file() and mirror.read_bytes() != data:
        raise AttestationError(
            "priv/ui/lustre/frontierdoc_ui.js и APK-зеркало расходятся — "
            "нарушен паритет «принятый артефакт == отгружаемый файл» (Orca №541)"
        )

    # Маркеры возможностей: mtime подделывается, содержимое — нет (Oma №544).
    text = data.decode("utf-8", errors="replace")
    missing = [m for m in BUNDLE_MARKERS if m not in text]
    if missing:
        raise AttestationError(
            "в бандле нет маркеров: " + ", ".join(missing) +
            " — бандл собран не из текущего источника (Oma №544)"
        )

    # Свежесть в рабочем дереве: dev-сборка ui/build не должна быть новее бандла.
    dev_bundle = base / "packages" / "ui_lustre" / "src" / "frontierdoc_ui.gleam"
    if dev_bundle.is_file():
        if dev_bundle.stat().st_mtime > bundle.stat().st_mtime + 2:
            raise AttestationError(
                "packages/ui_lustre/src/frontierdoc_ui.gleam новее бандла — пересоберите: "
                "sh scripts/build_lustre_ui.sh (ADR-011)"
            )


def verify_attestation(
    file_path: Path = DEFAULT_ATTESTATION,
    keys_path: Path = DEFAULT_KEYS,
    expected_parent: str | None = None,
    root: Path | None = None,
) -> dict:
    try:
        attestation = json.loads(Path(file_path).read_text(encoding="utf-8"))
    except OSError as exc:
        raise AttestationError(f"не удалось прочитать attestation {file_path}: {exc}") from exc
    except json.JSONDecodeError as exc:
        raise AttestationError(f"{file_path}: некорректный JSON ({exc})") from exc
    if not isinstance(attestation, dict):
        raise AttestationError("attestation должен быть объектом JSON")

    present_forbidden = sorted(FORBIDDEN_FIELDS.intersection(attestation))
    if present_forbidden:
        raise AttestationError(f"запрещённые поля в attestation: {', '.join(present_forbidden)}")

    signer_id = attestation.get("signer_id")
    if not isinstance(signer_id, str) or not signer_id:
        raise AttestationError("signer_id: отсутствует или пустой")
    if attestation.get("signature_alg") != SIGNATURE_ALG:
        raise AttestationError(
            f"signature_alg: ожидается {SIGNATURE_ALG!r}, получено {attestation.get('signature_alg')!r}"
        )
    accepted = attestation.get("accepted_by_human_owner", object())
    if accepted is not None and not isinstance(accepted, str):
        raise AttestationError("accepted_by_human_owner: ожидается null или строка")

    # Дополнительные поля APK необязательны, но если присутствуют — валидируем.
    apk_sha = attestation.get("apk_sha256")
    if apk_sha is not None and (not isinstance(apk_sha, str) or not HEX64.match(apk_sha)):
        raise AttestationError(f"apk_sha256: ожидается SHA-256 (64 hex), получено {apk_sha!r}")
    apk_bytes = attestation.get("apk_bytes")
    if apk_bytes is not None and (
        not isinstance(apk_bytes, int) or isinstance(apk_bytes, bool) or apk_bytes <= 0
    ):
        raise AttestationError(f"apk_bytes: ожидается положительное целое, получено {apk_bytes!r}")

    entry = find_signer(load_registry(Path(keys_path)), signer_id)
    public_key = _exact_b64(entry.get("public_key_b64"), PUBLIC_KEY_BYTES, "public_key_b64")
    signature = _exact_b64(attestation.get("signature_b64"), SIGNATURE_BYTES, "signature_b64")

    actual_tree = source_tree_sha256(root or ROOT)
    if attestation.get("tree_sha256") != actual_tree:
        raise AttestationError(
            f"tree_sha256 не совпадает с исходным деревом: "
            f"в attestation {attestation.get('tree_sha256')!r}, фактический {actual_tree}"
        )

    verify_bundle(attestation, root)

    parent = attestation.get("parent_artifact_sha256")
    if not isinstance(parent, str) or not HEX64.match(parent):
        raise AttestationError(f"parent_artifact_sha256: ожидается SHA-256 (64 hex), получено {parent!r}")
    if expected_parent is not None and parent != expected_parent.lower():
        raise AttestationError(
            f"parent_artifact_sha256 не совпадает с --expected-parent-sha256: "
            f"{parent} != {expected_parent}"
        )

    payload = canonical_payload(attestation)
    if not verify_signature(public_key, payload, signature):
        raise AttestationError(
            "подпись Ed25519 недействительна: payload изменён или ключ не принадлежит signer_id "
            f"{signer_id!r} (key_fp={key_fingerprint(public_key)})"
        )
    return {
        "signer_id": signer_id,
        "signer_key_fp": key_fingerprint(public_key),
        "tree_sha256": actual_tree,
        "parent_artifact_sha256": parent,
        "file": str(file_path),
        "keys": str(keys_path),
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Верификация Ed25519-подписи build_attestation.json")
    parser.add_argument("--file", type=Path, default=DEFAULT_ATTESTATION, help="путь к build_attestation.json")
    parser.add_argument("--keys", type=Path, default=DEFAULT_KEYS, help="путь к config/agent_keys.json")
    parser.add_argument("--expected-parent-sha256", default=None, help="ожидаемый SHA-256 родительского архива")
    parser.add_argument(
        "--zip", type=Path, default=None,
        help="проверить распакованный ZIP: аттестация и дерево берутся из архива, "
             "а не из рабочей папки (Oma №595)",
    )
    args = parser.parse_args(argv)
    expected = args.expected_parent_sha256
    if expected is not None:
        expected = expected.lower()
        if not HEX64.match(expected):
            print("ATTESTATION_FAIL: --expected-parent-sha256 должен быть SHA-256 (64 hex)", file=sys.stderr)
            return 2
    root = None
    file_path = args.file
    if args.zip is not None:
        import tempfile, zipfile
        tmp = tempfile.mkdtemp(prefix="att-")
        with zipfile.ZipFile(args.zip) as z:
            tops = {n.split("/")[0] for n in z.namelist() if "/" in n}
            if len(tops) != 1:
                print(f"ATTESTATION_FAIL: ожидался один корневой каталог в {args.zip.name}", file=sys.stderr)
                return 2
            safe_extract(args.zip, tmp)
        root = Path(tmp) / next(iter(tops))
        file_path = root / "build_attestation.json"

        # Сверка СОСТАВА архива с манифестом в обе стороны. Раньше отсутствующие
        # строки молча пропускались, лишние файлы не обходились: подмена
        # site/index.md и два посторонних файла внутри ZIP давали
        # ATTESTATION_OK (Oma №606).
        manifest_path = root / "TREE_MANIFEST.txt"
        if manifest_path.is_file():
            listed = {ln.strip() for ln in manifest_path.read_text(encoding="utf-8").splitlines() if ln.strip()}
            present = {
                str(p.relative_to(root))
                for p in root.rglob("*")
                if p.is_file() and p.name not in ("TREE_MANIFEST.txt", "build_attestation.json")
            }
            # site/ до v66.2 не входил в tree_sha256, но клался в ZIP отдельным
            # rglob-циклом. Поэтому в архивv v66.1.2 site/* легитимно есть, а в
            # манифесте их нет. Считаем такие файлы допустимыми, но требуем,
            # чтобы ВСЁ из манифеста присутствовало, и чтобы не было лишнего
            # вне известного исключения (Oma №606).
            # site/* освобождается от сверки ТОЛЬКО если его нет в манифесте.
            # С 10832b5 site входит в tree_sha256 и, значит, в манифесте есть —
            # тогда лишний файл там обязан ловиться. Безусловное исключение
            # делало дыру в новых архивах (Oma №608).
            site_in_manifest = any(x.startswith("site/") for x in listed)
            site_prefixes = () if site_in_manifest else ("site/",)
            extra = sorted(p for p in present - listed
                           if not p.startswith(site_prefixes))
            absent = sorted(listed - present)
            if extra or absent:
                print("ATTESTATION_FAIL: состав ZIP не совпадает с TREE_MANIFEST", file=sys.stderr)
                for x in extra[:5]:
                    print(f"  лишний в архиве: {x}", file=sys.stderr)
                for x in absent[:5]:
                    print(f"  отсутствует в архиве: {x}", file=sys.stderr)
                return 2
        # Без .git фильтр по индексу не работает, и в хеш попадают
        # сгенерированные Android-ассеты — старый архив даёт 629 файлов вместо
        # 628 и tree_sha256 не сходится. Для ZIP источник истины — манифест,
        # который кладёт упаковщик; без него честно отказываем, а не сравниваем
        # заведомо разные множества (Oma №595).
        if not (root / "TREE_MANIFEST.txt").is_file():
            print(
                f"ATTESTATION_FAIL: в {args.zip.name} нет TREE_MANIFEST.txt — "
                f"без него tree_sha256 из архива невоспроизводим (в архиве нет .git)",
                file=sys.stderr,
            )
            return 2
    try:
        result = verify_attestation(file_path, args.keys, expected, root)
    except AttestationError as exc:
        print(f"ATTESTATION_FAIL: {exc}", file=sys.stderr)
        return 2
    except Exception as exc:  # непредвиденные ошибки тоже Fail-Closed
        print(f"ATTESTATION_FAIL: {type(exc).__name__}: {exc}", file=sys.stderr)
        return 2
    print(
        "ATTESTATION_OK "
        f"signer={result['signer_id']} key_fp={result['signer_key_fp']} "
        f"tree_sha256={result['tree_sha256']} parent={result['parent_artifact_sha256']}"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
