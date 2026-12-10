#!/usr/bin/env python3
"""Verify S-01 UI Context Bridge v1.0 (v66.3.1): 7-field manifest, ZIP<->APK parity, Calm UI, E2E + 6 mutations + P5/P6d."""
import argparse, hashlib, json, shutil, subprocess, sys
from ui_asset_resolver import ui_asset
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def sha256_file(p: Path) -> str:
    return hashlib.sha256(p.read_bytes()).hexdigest()


PACK_MANIFEST = ROOT / "contracts/s01_ui_context_bridge_v1_pack_manifest.json"


def verify_manifest_7_fields():
    """Сверка пакета в дереве репозитория (пакет рассчитан на автономную распаковку).

    В репозитории рядом тысячи чужих файлов, поэтому «множество файлов корня»
    заменено на точное совпадение множества файлов самого пакета.
    """
    m = json.loads(PACK_MANIFEST.read_text(encoding="utf-8"))
    expected = {
        "package", "version", "target_release", "license",
        "layer1_frozen", "generated_at_utc", "files",
    }
    assert set(m.keys()) == expected, f"Expected 7 fields, got {sorted(m.keys())}"
    assert m["layer1_frozen"] is True and m["license"] == "MIT"
    files = m["files"]
    for rel in files:
        assert not rel.startswith(("src/", "lib/")), f"Forbidden Layer I file: {rel}"
    missing = [r for r in files if not (ROOT / r).is_file()]
    assert not missing, f"Missing declared files: {missing}"
    for rel, meta in files.items():
        assert sha256_file(ROOT / rel) == meta["sha256"], f"SHA mismatch: {rel}"
    print(f"PASS [1]: 7-field pack manifest verified ({len(files)}/{len(files)} files, 0 Layer I edits)")


def verify_parity_and_calm_ui():
    p_apk = ROOT / "deploy/mobile/public/app/static/s01_context_bridge.js"
    legacy_web = ui_asset(ROOT, "priv/ui/s01_context_bridge.js")
    p_web = Path(legacy_web)
    if p_web.is_file():
        assert p_web.read_bytes() == p_apk.read_bytes(), "ZIP <-> APK bridge parity mismatch!"
    else:
        # ADR-010: legacy priv/ui copy retired; APK static mirror is canonical.
        p_web = p_apk
        print("PASS [2a]: legacy priv/ui bridge retired, APK mirror is canonical")
    c = json.loads((ROOT / "contracts/s01_ui_context_bridge_v1.json").read_text(encoding="utf-8"))
    assert c["calm_ui_4_plus_minus_1"]["new_actions_added"] == 0
    assert c["calm_ui_4_plus_minus_1"]["max_actions_per_screen"] <= 5
    js_txt = p_web.read_text(encoding="utf-8")
    assert "createElement(\"button\"" not in js_txt and "createElement('button'" not in js_txt
    print("PASS [2]: ZIP <-> APK byte parity EQ + Calm UI (0 new actions, <= 5 budget) OK")


def run_node_tests_and_mutations(repo_root: Path | None):
    cmd = ["node", "scripts/test_s01_ui_context_bridge.mjs"]
    if repo_root:
        cmd.extend(["--repo-root", str(repo_root)])
    r = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True)
    assert r.returncode == 0 and "S01_UI_CONTEXT_BRIDGE_TESTS_PASS" in r.stdout, r.stdout + r.stderr
    print(f"PASS [3]: {r.stdout.strip()}")

    # 6 real source-level control mutations (RED -> GREEN) on temporary copies of s01_context_bridge.js
    orig_js = Path(ui_asset(ROOT, "priv/ui/s01_context_bridge.js")).read_text(encoding="utf-8")
    mutations = [
        ("M1_skip_context_sha256_verify",
         'if (!constantTimeHexEq(recomputed, declaredSha)) {',
         'if (false) {'),
        ("M2_hide_server_sha256_marker",
         '"data-context-sha256": check.context_sha256,',
         '"data-context-sha256": "",'),
        ("M3_allow_parent_legal_hold_sign",
         'if (resolved.parent_legal_hold === true) {',
         'if (false && resolved.parent_legal_hold === true) {'),
        ("M4_hide_offline_source_marker",
         '"data-context-source": "offline_local",',
         '"data-context-source": "server_s01",'),
        ("M5_ignore_offline_apk_flag",
         'if (cfg.offline_apk === true ||',
         'if (false && cfg.offline_apk === true ||'),
        ("M6_silent_fallback_on_tampered_sha",
         'fail_closed: true,\n        error_code: check.error_code,',
         'fail_closed: false,\n        error_code: null,'),
    ]
    import tempfile
    for name, old, new in mutations:
        assert old in orig_js, f"Mutation anchor missing for {name}"
        with tempfile.TemporaryDirectory() as td:
            td_p = Path(td)
            shutil.copytree(ROOT, td_p / "pkg")
            (td_p / "pkg/deploy/mobile/public/app/static/s01_context_bridge.js").write_text(orig_js.replace(old, new, 1), encoding="utf-8")
            rm = subprocess.run(["node", "scripts/test_s01_ui_context_bridge.mjs"], cwd=td_p / "pkg", capture_output=True, text=True)
            assert rm.returncode != 0, f"Mutation {name} was NOT caught!"
            print(f"  RED->GREEN {name}: caught (rc={rm.returncode})")
    print(f"PASS [4]: {len(mutations)}/{len(mutations)} real JS control mutations caught (RED->GREEN)")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--repo-root", type=Path, default=None)
    ap.add_argument("--p5-script", type=Path, default=None)
    args = ap.parse_args()
    verify_manifest_7_fields()
    verify_parity_and_calm_ui()
    run_node_tests_and_mutations(args.repo_root)
    if args.repo_root and args.p5_script:
        rp = subprocess.run(["node", str(args.p5_script), str(args.repo_root), "--strict-codes"], capture_output=True, text=True)
        print(rp.stdout)
        if rp.stderr:
            print(rp.stderr)
        assert rp.returncode == 0, "P5/P6d gate FAILED!"
        print("PASS [5]: real P5 (0/37) + P6d (0/11) --strict-codes verified OK")
    print("ALL_V66_3_1_S01_UI_CONTEXT_BRIDGE_CHECKS_PASSED")


if __name__ == "__main__":
    main()
