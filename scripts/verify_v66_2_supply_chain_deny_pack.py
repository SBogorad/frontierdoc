#!/usr/bin/env python3
"""Standalone Hermetic Verifier for FrontierDoc v66.2 Supply-Chain Deny + SBOM + Lean 4 Pack."""
import hashlib, json, pathlib, re, shutil, subprocess, sys, tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent


def sha256_file(p: pathlib.Path) -> str:
    return hashlib.sha256(p.read_bytes()).hexdigest()


def test_manifest_and_layer1() -> None:
    m = json.loads((ROOT / "manifest.json").read_text("utf-8"))
    assert m["schema_version"] == "frontierdoc_pkg_manifest_v1"
    assert m["owner_agent"] == "laplace"
    for item in m["files"]:
        assert not item["path"].startswith("src/"), f"Layer I violation: {item['path']}"
        fp = ROOT / item["path"]
        assert fp.is_file(), f"Missing {item['path']}"
        assert sha256_file(fp) == item["sha256"], f"SHA mismatch {item['path']}"
    print("PASS [1]: manifest_sha256_and_zero_layer1")


def test_lean_theorems_nontrivial() -> None:
    src = (ROOT / "formal/SupplyChainAndAgentSafetyInvariants.lean").read_text("utf-8")
    assert "sorry" not in src, "Found sorry in Lean file"
    assert ":= trivial" not in src, "Found trivial proof"
    thms = re.findall(r"theorem\s+([a-zA-Z0-9_]+)", src)
    assert len(thms) == 4, f"Expected 4 theorems, got {thms}"
    print(f"PASS [2]: lean4_nontrivial_theorems ({len(thms)}/4: {', '.join(thms)}, 0 sorry)")


def test_6_control_mutations_red_to_green() -> None:
    tmp = pathlib.Path(tempfile.mkdtemp(prefix="sc_deny_mut_"))
    try:
        (tmp / "wasm/board-core").mkdir(parents=True)
        (tmp / "deploy/mobile").mkdir(parents=True)

        def write_clean():
            (tmp / "mix.lock").write_text(
                '%{\n  "jason": {:hex, :jason, "1.4.5", "' + "a" * 64 + '", [:mix], [], "hexpm", "' + "b" * 64 + '"},\n'
                '  "db_connection": {:hex, :db_connection, "2.10.3", "' + "c" * 64 + '", [:mix], [], "hexpm", "' + "d" * 64 + '"},\n}\n',
                encoding="utf-8",
            )
            (tmp / "manifest.toml").write_text(
                'packages = [\n  { name = "gleam_stdlib", version = "1.1.0", outer_checksum = "' + "e" * 64 + '" },\n]\n',
                encoding="utf-8",
            )
            (tmp / "wasm/board-core/Cargo.lock").write_text(
                '[[package]]\nname = "serde"\nversion = "1.0.229"\nchecksum = "' + "f" * 64 + '"\n',
                encoding="utf-8",
            )
            (tmp / "deploy/mobile/package-lock.json").write_text(
                json.dumps({"packages": {"": {}, "node_modules/cap": {"version": "8.6.2", "license": "BlueOak-1.0.0", "integrity": "sha512-x"}}}),
                encoding="utf-8",
            )

        cfg_path = ROOT / "config/supply_chain_deny.json"
        script = ROOT / "scripts/supply_chain_deny_and_sbom.py"

        # GREEN run
        write_clean()
        sbom_path = tmp / "sbom.cdx.json"
        g = subprocess.run([sys.executable, str(script), str(tmp), "--config", str(cfg_path), "--sbom-out", str(sbom_path)], capture_output=True, text=True)
        assert g.returncode == 0, f"Clean run failed: {g.stdout}\n{g.stderr}"
        rep = json.loads(g.stdout)
        assert rep["components_total"] == 5
        sbom = json.loads(sbom_path.read_text("utf-8"))
        assert sbom["bomFormat"] == "CycloneDX" and len(sbom["components"]) == 5

        # M1: LGPL-v3 anubis_mcp injected -> RED
        write_clean()
        (tmp / "mix.lock").write_text(
            '%{\n  "anubis_mcp": {:hex, :anubis_mcp, "2.2.0", "' + "1" * 64 + '", [:mix], [], "hexpm", "' + "2" * 64 + '"},\n}\n',
            encoding="utf-8",
        )
        r1 = subprocess.run([sys.executable, str(script), str(tmp), "--config", str(cfg_path)], capture_output=True, text=True)
        assert r1.returncode == 1 and "BANNED_COMPONENT" in r1.stdout

        # M2: ash_ai 0.9.0 (CVE cluster) -> RED
        write_clean()
        (tmp / "mix.lock").write_text(
            '%{\n  "ash_ai": {:hex, :ash_ai, "0.9.0", "' + "1" * 64 + '", [:mix], [], "hexpm", "' + "2" * 64 + '"},\n}\n',
            encoding="utf-8",
        )
        r2 = subprocess.run([sys.executable, str(script), str(tmp), "--config", str(cfg_path)], capture_output=True, text=True)
        assert r2.returncode == 1 and "BANNED_COMPONENT" in r2.stdout

        # M3: UNKNOWN / GPL-3.0 npm license -> RED
        write_clean()
        (tmp / "deploy/mobile/package-lock.json").write_text(
            json.dumps({"packages": {"": {}, "node_modules/bad": {"version": "1.0.0", "license": "LGPL-3.0-only"}}}),
            encoding="utf-8",
        )
        r3 = subprocess.run([sys.executable, str(script), str(tmp), "--config", str(cfg_path)], capture_output=True, text=True)
        assert r3.returncode == 1 and "DENIED_COPYLEFT" in r3.stdout

        # M4: Tampered mix.lock against attested hash -> RED
        write_clean()
        att = tmp / "locks.json"
        att.write_text(json.dumps({"mix.lock": "0" * 64}), encoding="utf-8")
        r4 = subprocess.run([sys.executable, str(script), str(tmp), "--config", str(cfg_path), "--attest-locks", str(att)], capture_output=True, text=True)
        assert r4.returncode == 1 and "LOCKFILE_HASH_MISMATCH" in r4.stdout

        # M5: Missing required lockfile -> RED
        write_clean()
        (tmp / "manifest.toml").unlink()
        r5 = subprocess.run([sys.executable, str(script), str(tmp), "--config", str(cfg_path)], capture_output=True, text=True)
        assert r5.returncode == 1 and "LOCKFILE_MISSING" in r5.stdout

        # M6: db_connection 2.10.2 (EEF-CVE-2026-133555) -> RED
        write_clean()
        (tmp / "mix.lock").write_text(
            '%{\n  "db_connection": {:hex, :db_connection, "2.10.2", "' + "1" * 64 + '", [:mix], [], "hexpm", "' + "2" * 64 + '"},\n}\n',
            encoding="utf-8",
        )
        r6 = subprocess.run([sys.executable, str(script), str(tmp), "--config", str(cfg_path)], capture_output=True, text=True)
        assert r6.returncode == 1 and "BANNED_COMPONENT" in r6.stdout

        print("PASS [3]: supply_chain_deny_and_sbom (GREEN 5/5 + 6/6 RED mutations caught)")
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    test_manifest_and_layer1()
    test_lean_theorems_nontrivial()
    test_6_control_mutations_red_to_green()
    print("V66_2_SUPPLY_CHAIN_DENY_SBOM_AND_LEAN_V2_VERIFY_PASS")
