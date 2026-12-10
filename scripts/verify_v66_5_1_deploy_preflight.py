#!/usr/bin/env python3
"""Pre-deploy config & PWA cache preflight gate for FrontierDoc (v66.5.1+, Clean-Room MIT).

Prevents production deploy surprises caught during v66.4.0 / v66.5.0 VPS rollouts:
  1. `owner_keys.json` contract (FrontierDoc.Security.OwnerSignature):
       - JSON object with non-empty `owners` list;
       - required fields: `owner_id`, `key_id`, `status`, `public_key_b64`, `expires_at`;
       - no duplicate `key_id`;
       - `status` must be explicitly `"active"` (fail-closed, at least one active key);
       - `public_key_b64` decodes to exactly 32 raw Ed25519 bytes;
       - `expires_at` mandatory (ISO-8601 UTC or unix-ms), strictly > now, and > now + min_ttl_days;
       - optional `--check-perms` enforces 0600 (no group/other bits);
       - optional `--agent-keys` enforces strict separation (no shared `key_id` or `public_key_b64`).
  2. PWA Service Worker (`priv/ui/sw.js`) & `VERSION` alignment:
       - `const CACHE = "frontierdoc-pwa-v<VERSION>"` matches repo `VERSION`;
       - every `/app/static/<rel>` entry in `PRECACHE` exists on disk under `priv/ui/<rel>`.
  3. Health endpoint contract:
       - `GET /healthz` is defined in `lib/frontier_doc/web/router.ex`.

Usage:
    python3 scripts/verify_v66_5_1_deploy_preflight.py --self-test
    python3 scripts/verify_v66_5_1_deploy_preflight.py --repo-root . --owner-keys /opt/frontierdoc/keys/owner_keys.json --check-perms
"""
from __future__ import annotations

import argparse
import base64
import datetime as dt
import json
import os
import re
import shutil
import stat
import sys
import tempfile
from pathlib import Path
from typing import Any

REQUIRED_OWNER_FIELDS = ("owner_id", "key_id", "status", "public_key_b64", "expires_at")


def _parse_expires_at_ms(value: Any) -> int | None:
    if isinstance(value, bool) or value is None:
        return None
    if isinstance(value, int):
        return value
    if isinstance(value, str):
        s = value.strip()
        if not s:
            return None
        if s.isdigit():
            return int(s)
        iso = s[:-1] + "+00:00" if s.endswith("Z") else s
        try:
            parsed = dt.datetime.fromisoformat(iso)
        except ValueError:
            return None
        if parsed.tzinfo is None:
            parsed = parsed.replace(tzinfo=dt.timezone.utc)
        return int(parsed.timestamp() * 1000)
    return None


def validate_owner_keys_file(
    owner_keys_path: Path,
    *,
    now_ms: int | None = None,
    min_ttl_days: int = 30,
    check_perms: bool = False,
    agent_keys_path: Path | None = None,
) -> list[str]:
    errors: list[str] = []
    if now_ms is None:
        now_ms = int(dt.datetime.now(dt.timezone.utc).timestamp() * 1000)

    if not owner_keys_path.is_file():
        return [f"OWNER_KEYS_MISSING:{owner_keys_path}"]

    if check_perms and os.name == "posix":
        mode = stat.S_IMODE(owner_keys_path.stat().st_mode)
        if mode & 0o077:
            errors.append(f"OWNER_KEYS_INSECURE_PERMS:mode={oct(mode)} expected<=0o600")

    try:
        data = json.loads(owner_keys_path.read_text(encoding="utf-8"))
    except Exception as exc:
        return [f"OWNER_KEYS_INVALID_JSON:{exc}"]

    if not isinstance(data, dict) or not isinstance(data.get("owners"), list):
        return ["OWNER_KEYS_BAD_SCHEMA:missing owners list"]

    owners = data["owners"]
    if not owners:
        return ["OWNER_KEYS_EMPTY:at least one active owner key required"]

    seen_key_ids: set[str] = set()
    owner_pubkeys: set[str] = set()
    active_valid_count = 0
    min_ttl_ms = min_ttl_days * 86_400 * 1000

    for idx, entry in enumerate(owners):
        if not isinstance(entry, dict):
            errors.append(f"OWNER_ENTRY_NOT_OBJECT:index={idx}")
            continue

        for field in REQUIRED_OWNER_FIELDS:
            if field not in entry or entry[field] in (None, ""):
                code = "OWNER_KEY_NO_EXPIRY" if field == "expires_at" else "OWNER_KEY_MISSING_FIELD"
                errors.append(f"{code}:index={idx} field={field}")

        key_id = str(entry.get("key_id", "")).strip()
        if key_id:
            if key_id in seen_key_ids:
                errors.append(f"OWNER_KEY_DUPLICATE_ID:{key_id}")
            seen_key_ids.add(key_id)

        status = entry.get("status")
        if status != "active":
            errors.append(f"OWNER_KEY_NOT_ACTIVE:key_id={key_id or idx} status={status!r}")

        pub_b64 = entry.get("public_key_b64")
        pub_ok = False
        if isinstance(pub_b64, str) and pub_b64.strip():
            try:
                raw_pub = base64.b64decode(pub_b64, validate=True)
                if len(raw_pub) != 32:
                    errors.append(f"OWNER_KEY_BAD_ED25519_LEN:key_id={key_id or idx} bytes={len(raw_pub)}")
                else:
                    pub_ok = True
                    owner_pubkeys.add(pub_b64.strip())
            except Exception:
                errors.append(f"OWNER_KEY_BAD_BASE64:key_id={key_id or idx}")

        exp_ok = False
        if "expires_at" in entry and entry["expires_at"] not in (None, ""):
            exp_ms = _parse_expires_at_ms(entry["expires_at"])
            if exp_ms is None:
                errors.append(f"OWNER_KEY_EXPIRY_INVALID:key_id={key_id or idx}")
            elif exp_ms <= now_ms:
                errors.append(f"OWNER_KEY_EXPIRED:key_id={key_id or idx}")
            elif min_ttl_days > 0 and (exp_ms - now_ms) < min_ttl_ms:
                errors.append(
                    f"OWNER_KEY_EXPIRING_SOON:key_id={key_id or idx} remaining_days={(exp_ms - now_ms) // 86_400_000}"
                )
            else:
                exp_ok = True

        if status == "active" and pub_ok and exp_ok and key_id:
            active_valid_count += 1

    if active_valid_count == 0 and not any("OWNER_KEYS_EMPTY" in e for e in errors):
        errors.append("OWNER_KEYS_NO_ACTIVE_VALID_KEY")

    if agent_keys_path is not None:
        if not agent_keys_path.is_file():
            errors.append(f"AGENT_KEYS_MISSING:{agent_keys_path}")
        else:
            try:
                adata = json.loads(agent_keys_path.read_text(encoding="utf-8"))
                agents = adata.get("agents", []) if isinstance(adata, dict) else []
                for a in agents:
                    if not isinstance(a, dict):
                        continue
                    akid = str(a.get("key_id", "")).strip()
                    apub = str(a.get("public_key_b64", "")).strip()
                    if akid and akid in seen_key_ids:
                        errors.append(f"OWNER_AGENT_KEY_ID_COLLISION:{akid}")
                    if apub and apub in owner_pubkeys:
                        errors.append(f"OWNER_AGENT_PUBKEY_COLLISION:{akid or 'unknown'}")
            except Exception as exc:
                errors.append(f"AGENT_KEYS_INVALID_JSON:{exc}")

    return errors


def validate_repo_preflight(repo_root: Path) -> tuple[list[str], dict[str, Any]]:
    errors: list[str] = []
    stats: dict[str, Any] = {}

    version_path = repo_root / "VERSION"
    sw_path = repo_root / "priv" / "ui" / "sw.js"
    router_path = repo_root / "lib" / "frontier_doc" / "web" / "router.ex"

    version = ""
    if not version_path.is_file():
        errors.append("REPO_VERSION_MISSING")
    else:
        version = version_path.read_text(encoding="utf-8").strip()
        stats["version"] = version

    if not sw_path.is_file():
        errors.append("SW_JS_MISSING:priv/ui/sw.js")
    else:
        sw_txt = sw_path.read_text(encoding="utf-8")
        m_cache = re.search(r'const\s+CACHE(?:_NAME)?\s*=\s*["\']([^"\']+)["\']', sw_txt)
        if not m_cache:
            errors.append("SW_CACHE_NAME_MISSING")
        else:
            cache_name = m_cache.group(1)
            stats["sw_cache"] = cache_name
            # Core-only r2.1 uses `v0-1-0` in CACHE_NAME; older releases used `v0.1.0` in CACHE.
            # Normalize separators only; a different version is still fail-closed.
            if version and f"v{version}".replace(".", "-") not in cache_name.replace(".", "-"):
                errors.append(f"SW_CACHE_VERSION_DRIFT:cache={cache_name} version={version}")

        m_precache = re.search(r"const\s+PRECACHE(?:_URLS)?\s*=\s*\[(.*?)\];", sw_txt, flags=re.DOTALL)
        if not m_precache:
            errors.append("SW_PRECACHE_MISSING")
        else:
            entries = re.findall(r'["\']([^"\']+)["\']', m_precache.group(1))
            stats["sw_precache_entries"] = len(entries)
            missing_assets: list[str] = []
            for item in entries:
                if item.startswith("/app/static/"):
                    rel = item[len("/app/static/") :]
                    if not (repo_root / "priv" / "ui" / rel).is_file():
                        missing_assets.append(rel)
            if missing_assets:
                for rel in sorted(missing_assets):
                    errors.append(f"SW_PRECACHE_ASSET_MISSING:priv/ui/{rel}")

    if not router_path.is_file():
        errors.append("ROUTER_EX_MISSING")
    else:
        r_txt = router_path.read_text(encoding="utf-8")
        if not re.search(r'get\s+"/healthz"\s+do', r_txt):
            errors.append("ROUTER_HEALTHZ_MISSING")
        else:
            stats["healthz_route"] = True

    return errors, stats


def _make_sample_fixture(base: Path) -> tuple[Path, Path]:
    repo = base / "repo"
    (repo / "priv" / "ui").mkdir(parents=True)
    (repo / "lib" / "frontier_doc" / "web").mkdir(parents=True)
    (repo / "VERSION").write_text("66.5.1\n", encoding="utf-8")
    (repo / "priv" / "ui" / "lustre").mkdir(parents=True, exist_ok=True)
    (repo / "priv" / "ui" / "lustre" / "frontierdoc_ui.js").write_text("console.log('ok');\n", encoding="utf-8")
    (repo / "priv" / "ui" / "sw.js").write_text(
        'const CACHE = "frontierdoc-pwa-v66.5.1";\n'
        'const PRECACHE = [\n  "/app",\n  "/app/static/lustre/frontierdoc_ui.js",\n];\n',
        encoding="utf-8",
    )
    (repo / "lib" / "frontier_doc" / "web" / "router.ex").write_text(
        'defmodule R do\n  get "/healthz" do\n    send_resp(conn, 200, "ok")\n  end\nend\n',
        encoding="utf-8",
    )
    pub_b64 = base64.b64encode(b"\x11" * 32).decode("ascii")
    owner_keys = base / "owner_keys.json"
    owner_keys.write_text(
        json.dumps(
            {
                "owners": [
                    {
                        "owner_id": "owner-human",
                        "key_id": "owner-ed25519-01",
                        "status": "active",
                        "public_key_b64": pub_b64,
                        "expires_at": "2027-12-31T23:59:59Z",
                    }
                ]
            },
            indent=2,
        ),
        encoding="utf-8",
    )
    return repo, owner_keys


def run_self_test() -> int:
    fixed_now_ms = int(dt.datetime(2026, 12, 7, 0, 0, tzinfo=dt.timezone.utc).timestamp() * 1000)
    tmp = Path(tempfile.mkdtemp(prefix="fd_preflight_selftest_"))
    try:
        repo, ok_keys = _make_sample_fixture(tmp / "clean")
        base_errs = validate_owner_keys_file(ok_keys, now_ms=fixed_now_ms, min_ttl_days=30)
        repo_errs, _ = validate_repo_preflight(repo)
        if base_errs or repo_errs:
            print(f"SELFTEST_CLEAN_FAIL owner={base_errs} repo={repo_errs}", file=sys.stderr)
            return 1

        mutations: list[tuple[str, str, Any]] = []

        # M1: missing expires_at
        d1 = tmp / "m1"
        r1, k1 = _make_sample_fixture(d1)
        j1 = json.loads(k1.read_text(encoding="utf-8"))
        del j1["owners"][0]["expires_at"]
        k1.write_text(json.dumps(j1), encoding="utf-8")
        mutations.append(("M1_missing_expires_at", "OWNER_KEY_NO_EXPIRY", validate_owner_keys_file(k1, now_ms=fixed_now_ms)))

        # M2: expired owner key
        d2 = tmp / "m2"
        r2, k2 = _make_sample_fixture(d2)
        j2 = json.loads(k2.read_text(encoding="utf-8"))
        j2["owners"][0]["expires_at"] = "2026-12-01T00:00:00Z"
        k2.write_text(json.dumps(j2), encoding="utf-8")
        mutations.append(("M2_expired_owner_key", "OWNER_KEY_EXPIRED", validate_owner_keys_file(k2, now_ms=fixed_now_ms)))

        # M3: bad Ed25519 key length (31 bytes)
        d3 = tmp / "m3"
        r3, k3 = _make_sample_fixture(d3)
        j3 = json.loads(k3.read_text(encoding="utf-8"))
        j3["owners"][0]["public_key_b64"] = base64.b64encode(b"\x22" * 31).decode("ascii")
        k3.write_text(json.dumps(j3), encoding="utf-8")
        mutations.append(("M3_bad_ed25519_key_len", "OWNER_KEY_BAD_ED25519_LEN", validate_owner_keys_file(k3, now_ms=fixed_now_ms)))

        # M4: revoked / inactive status
        d4 = tmp / "m4"
        r4, k4 = _make_sample_fixture(d4)
        j4 = json.loads(k4.read_text(encoding="utf-8"))
        j4["owners"][0]["status"] = "revoked"
        k4.write_text(json.dumps(j4), encoding="utf-8")
        mutations.append(("M4_inactive_status", "OWNER_KEY_NOT_ACTIVE", validate_owner_keys_file(k4, now_ms=fixed_now_ms)))

        # M5: sw.js CACHE version drift
        d5 = tmp / "m5"
        r5, _ = _make_sample_fixture(d5)
        sw5 = r5 / "priv" / "ui" / "sw.js"
        sw5.write_text(sw5.read_text(encoding="utf-8").replace("66.5.1", "66.4.0"), encoding="utf-8")
        e5, _ = validate_repo_preflight(r5)
        mutations.append(("M5_sw_version_drift", "SW_CACHE_VERSION_DRIFT", e5))

        # M6: sw.js PRECACHE dead asset
        d6 = tmp / "m6"
        r6, _ = _make_sample_fixture(d6)
        (r6 / "priv" / "ui" / "lustre" / "frontierdoc_ui.js").unlink()
        e6, _ = validate_repo_preflight(r6)
        mutations.append(("M6_sw_precache_missing_file", "SW_PRECACHE_ASSET_MISSING", e6))

        for name, expected_code, errs in mutations:
            if not any(expected_code in e for e in errs):
                print(f"SELFTEST_MUTATION_MISSED:{name} expected={expected_code} got={errs}", file=sys.stderr)
                return 1

        print(f"V66_5_1_DEPLOY_PREFLIGHT_SELFTEST_PASS mutations={len(mutations)}/{len(mutations)} RED_OK")
        return 0
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def main() -> int:
    parser = argparse.ArgumentParser(description="FrontierDoc v66.5.1+ Deploy Config & PWA Preflight Gate")
    parser.add_argument("--self-test", action="store_true", help="Run isolated RED->GREEN self-test (6 mutations)")
    parser.add_argument("--repo-root", type=Path, help="Path to FrontierDoc repository root")
    parser.add_argument("--owner-keys", type=Path, help="Path to owner_keys.json to validate")
    parser.add_argument("--agent-keys", type=Path, help="Optional agent_keys.json to check key separation")
    parser.add_argument("--min-ttl-days", type=int, default=30, help="Minimum remaining key TTL in days (default: 30)")
    parser.add_argument("--check-perms", action="store_true", help="Require <= 0600 permissions on owner_keys.json")
    args = parser.parse_args()

    if args.self_test:
        return run_self_test()

    if not args.repo_root and not args.owner_keys:
        parser.error("Provide --self-test, --repo-root, and/or --owner-keys")

    all_errors: list[str] = []
    summary: dict[str, Any] = {}

    if args.repo_root:
        r_errs, r_stats = validate_repo_preflight(args.repo_root)
        all_errors.extend(r_errs)
        summary.update(r_stats)

    if args.owner_keys:
        k_errs = validate_owner_keys_file(
            args.owner_keys,
            min_ttl_days=args.min_ttl_days,
            check_perms=args.check_perms,
            agent_keys_path=args.agent_keys,
        )
        all_errors.extend(k_errs)
        summary["owner_keys_checked"] = True

    if all_errors:
        print(f"V66_5_1_DEPLOY_PREFLIGHT_FAIL errors={len(all_errors)}", file=sys.stderr)
        for e in all_errors:
            print(f"  - {e}", file=sys.stderr)
        return 1

    kv = " ".join(f"{k}={v}" for k, v in sorted(summary.items()))
    print(f"V66_5_1_DEPLOY_PREFLIGHT_PASS {kv}".strip())
    return 0


if __name__ == "__main__":
    sys.exit(main())
