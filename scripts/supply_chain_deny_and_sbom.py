#!/usr/bin/env python3
"""
FrontierDoc Supply-Chain Deny & CycloneDX 1.5 SBOM Generator (BEAM + Gleam + Rust + npm).
Zero external dependencies (Python 3 stdlib only). Analog of Rust cargo-deny for hybrid BEAM repos.
"""
import argparse, hashlib, json, pathlib, re, shutil, subprocess, sys


def sha256_file(p: pathlib.Path) -> str:
    return hashlib.sha256(p.read_bytes()).hexdigest()


def ver_tuple(v: str) -> tuple[int, ...]:
    nums = re.findall(r"\d+", v)
    return tuple(int(x) for x in nums) if nums else (0,)


def parse_mix_lock(path: pathlib.Path, known_lics: dict, repo_root: pathlib.Path) -> list[dict]:
    txt = path.read_text("utf-8")
    out = []
    for name, _hex_name, ver, checksum in re.findall(
        r'"([a-z0-9_]+)":\s*\{:hex,\s*:([a-z0-9_]+),\s*"([^"]+)",\s*"([0-9a-f]+)"', txt
    ):
        lic = known_lics.get(name, "UNKNOWN")
        # If deps/<name>/hex_metadata.config exists locally, prefer live metadata
        meta = repo_root / "deps" / name / "hex_metadata.config"
        if meta.is_file():
            m = re.search(r'<<"licenses">>,\s*\[<<"([^"]+)">>', meta.read_text("utf-8", errors="replace"))
            if m:
                lic = m.group(1)
        out.append({"ecosystem": "hex", "name": name, "version": ver, "license": lic, "sha256": checksum, "source": "mix.lock"})
    return out


def parse_gleam_manifest(path: pathlib.Path, known_lics: dict) -> list[dict]:
    txt = path.read_text("utf-8")
    out = []
    for m in re.finditer(r'\{\s*name\s*=\s*"([^"]+)",\s*version\s*=\s*"([^"]+)".*?outer_checksum\s*=\s*"([0-9A-Fa-f]+)"', txt):
        name, ver, csum = m.group(1), m.group(2), m.group(3).lower()
        out.append({"ecosystem": "gleam", "name": name, "version": ver, "license": known_lics.get(name, "UNKNOWN"), "sha256": csum, "source": path.name})
    return out


def parse_cargo_lock(path: pathlib.Path) -> list[dict]:
    txt = path.read_text("utf-8")
    out = []
    blocks = txt.split("[[package]]")[1:]
    for b in blocks:
        mn = re.search(r'name\s*=\s*"([^"]+)"', b)
        mv = re.search(r'version\s*=\s*"([^"]+)"', b)
        mc = re.search(r'checksum\s*=\s*"([0-9a-f]+)"', b)
        if not mn or not mv or not mc:
            continue
        out.append({"ecosystem": "cargo", "name": mn.group(1), "version": mv.group(1), "license": "MIT", "sha256": mc.group(1), "source": "wasm/board-core/Cargo.lock"})
    return out


def parse_npm_lock(path: pathlib.Path) -> list[dict]:
    data = json.loads(path.read_text("utf-8"))
    out = []
    for k, v in data.get("packages", {}).items():
        if k == "":
            continue
        name = k.split("node_modules/")[-1]
        out.append({
            "ecosystem": "npm",
            "name": name,
            "version": str(v.get("version", "0.0.0")),
            "license": str(v.get("license", "UNKNOWN")),
            "sha256": str(v.get("integrity", "")),
            "source": "deploy/mobile/package-lock.json",
        })
    return out


def license_allowed(lic: str, allow: set[str], deny_prefixes: list[str], reject_unknown: bool) -> tuple[bool, str]:
    if not lic or lic == "UNKNOWN":
        return (False, "UNKNOWN_LICENSE") if reject_unknown else (True, "ok")
    parts = [p.strip("() ") for p in re.split(r"\s+OR\s+|\s+AND\s+", lic)]
    for p in parts:
        for dp in deny_prefixes:
            if p.upper().startswith(dp.upper()):
                return False, f"DENIED_COPYLEFT:{p}"
    # For OR expressions, at least one allowed; for single/AND, all allowed
    if " OR " in lic:
        if any(p in allow for p in parts):
            return True, "ok"
        return False, f"NOT_IN_ALLOWLIST:{lic}"
    for p in parts:
        if p not in allow:
            return False, f"NOT_IN_ALLOWLIST:{p}"
    return True, "ok"


def run_audit(repo: pathlib.Path, cfg: dict, expected_lock_hashes: dict | None = None) -> tuple[dict, dict]:
    violations = []
    warnings = []
    lock_hashes = {}
    for rel in cfg["required_lockfiles"]:
        fp = repo / rel
        if not fp.is_file():
            violations.append({"code": "LOCKFILE_MISSING", "path": rel})
        else:
            h = sha256_file(fp)
            lock_hashes[rel] = h
            if expected_lock_hashes and rel in expected_lock_hashes and expected_lock_hashes[rel] != h:
                violations.append({"code": "LOCKFILE_HASH_MISMATCH", "path": rel, "expected": expected_lock_hashes[rel], "actual": h})

    for rel in cfg.get("recommended_lockfiles", []):
        if not (repo / rel).is_file():
            warnings.append({"code": "RECOMMENDED_LOCKFILE_MISSING", "path": rel})

    known_lics = cfg.get("known_hex_licenses", {})
    components = []
    if (repo / "mix.lock").is_file():
        components.extend(parse_mix_lock(repo / "mix.lock", known_lics, repo))
    if (repo / "manifest.toml").is_file():
        components.extend(parse_gleam_manifest(repo / "manifest.toml", known_lics))
    # ADR-011: canonical UI source is packages/ui_lustre/ (old ui/ retired).
    if (repo / "packages/ui_lustre/manifest.toml").is_file():
        components.extend(parse_gleam_manifest(repo / "packages/ui_lustre/manifest.toml", known_lics))
    if (repo / "wasm/board-core/Cargo.lock").is_file():
        components.extend(parse_cargo_lock(repo / "wasm/board-core/Cargo.lock"))
    if (repo / "deploy/mobile/package-lock.json").is_file():
        components.extend(parse_npm_lock(repo / "deploy/mobile/package-lock.json"))

    allow = set(cfg["licenses"]["allow"])
    deny_prefixes = cfg["licenses"]["deny_prefixes"]
    reject_unknown = bool(cfg["licenses"].get("reject_unknown", True))
    bans = cfg.get("bans", [])

    for c in components:
        ok, reason = license_allowed(c["license"], allow, deny_prefixes, reject_unknown)
        if not ok:
            violations.append({"code": "LICENSE_DENY", "component": f"{c['ecosystem']}:{c['name']}@{c['version']}", "reason": reason})
        for b in bans:
            if b["ecosystem"] == c["ecosystem"] and b["name"] == c["name"]:
                if "version_lt" not in b or ver_tuple(c["version"]) < ver_tuple(b["version_lt"]):
                    violations.append({"code": "BANNED_COMPONENT", "component": f"{c['ecosystem']}:{c['name']}@{c['version']}", "reason": b["reason"]})

    # Orca №689: в SBOM должен попадать не только состав зависимостей, но и
    # бинарник семафора heavy, которым управляется сборка. Иначе «чем собирали»
    # невоспроизводимо: версия в mise.toml есть, а байтов — нет.
    toolchain = {}
    heavy_bin = shutil.which("heavy")
    if heavy_bin:
        toolchain["heavy"] = {
            "version": heavy_version(heavy_bin),
            "path": heavy_bin,
            "sha256": hashlib.sha256(pathlib.Path(heavy_bin).read_bytes()).hexdigest(),
        }
    else:
        toolchain["heavy"] = {"version": None, "path": None, "sha256": None,
                              "note": "heavy не найден в PATH при сборке SBOM"}

    sbom = {
        "bomFormat": "CycloneDX",
        "specVersion": "1.5",
        "version": 1,
        "metadata": {
            "component": {"type": "application", "name": "frontierdoc-open-enterprise"},
            "tools": {
                "components": [
                    {
                        "type": "application",
                        "name": "heavy",
                        "version": toolchain["heavy"]["version"] or "unknown",
                        "hashes": ([{"alg": "SHA-256", "content": toolchain["heavy"]["sha256"]}]
                                   if toolchain["heavy"]["sha256"] else []),
                    }
                ]
            },
        },
        "components": [
            {
                "type": "library",
                "name": c["name"],
                "version": c["version"],
                "purl": f"pkg:{c['ecosystem']}/{c['name']}@{c['version']}",
                "licenses": [{"license": {"id": c["license"]}}],
                "hashes": [{"alg": "SHA-256", "content": c["sha256"]}] if len(c["sha256"]) == 64 else [],
            }
            for c in sorted(components, key=lambda x: (x["ecosystem"], x["name"], x["version"]))
        ],
    }

    report = {
        "schema_version": "supply_chain_deny_report_v1",
        "status": "PASS" if not violations else "FAIL",
        "components_total": len(components),
        "by_ecosystem": {
            eco: sum(1 for c in components if c["ecosystem"] == eco)
            for eco in ("hex", "gleam", "cargo", "npm")
        },
        "lockfile_hashes": lock_hashes,
        "toolchain": toolchain,
        "violations_count": len(violations),
        "violations": violations,
        "warnings": warnings,
    }
    return report, sbom


def heavy_version(binary: str) -> str | None:
    """Версия heavy для SBOM (Orca №689): строка вида `heavy 0.1.2`."""
    try:
        out = subprocess.check_output([binary, "--version"], text=True, stderr=subprocess.STDOUT, timeout=10)
    except (OSError, subprocess.SubprocessError):
        return None
    first = out.strip().splitlines()[0].strip() if out.strip() else ""
    return first or None


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("repo", help="Path to FrontierDoc repository root")
    ap.add_argument("--config", required=True, help="Path to supply_chain_deny.json")
    ap.add_argument("--sbom-out", help="Optional path to write CycloneDX 1.5 SBOM JSON")
    ap.add_argument("--attest-locks", help="Optional JSON file with expected lockfile SHA-256 hashes")
    args = ap.parse_args()

    cfg = json.loads(pathlib.Path(args.config).read_text("utf-8"))
    exp_locks = json.loads(pathlib.Path(args.attest_locks).read_text("utf-8")) if args.attest_locks else None
    report, sbom = run_audit(pathlib.Path(args.repo), cfg, exp_locks)
    if args.sbom_out:
        pathlib.Path(args.sbom_out).write_text(json.dumps(sbom, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(report, indent=2, ensure_ascii=False))
    return 0 if report["status"] == "PASS" else 1


if __name__ == "__main__":
    sys.exit(main())
