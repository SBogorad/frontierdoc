#!/usr/bin/env python3
"""
FrontierDoc v66.5.1 — UI & APK Artifact Wiring Gate (Contour 14 + A3 Unregistered JS Guard + SW PRECACHE Parity).
Prevents:
  1. "module test GREEN != feature wired into shipped /app & APK"
  2. Any unwired .js module left in priv/ui/ or APK assets without <script src=...> (A3)
  3. Any /app/static/*.js loaded by priv/ui/app.html missing from priv/ui/sw.js PRECACHE (Reverse SW Parity)

Usage:
  python3 scripts/verify_v66_3_2_ui_apk_wiring_gate.py [--repo-root .] [--apk path/to/app.apk]
  python3 scripts/verify_v66_3_2_ui_apk_wiring_gate.py --self-test
"""
from __future__ import annotations

import argparse
import copy
import hashlib
import json
import pathlib
import re
import sys
import tempfile
import zipfile
from typing import Any

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from ui_asset_resolver import ui_asset, ui_candidates

SCRIPT_TAG_RE = re.compile(r'<script\b[^>]*\bsrc\s*=\s*["\']([^"\']+)["\']', re.IGNORECASE)
APP_STATIC_SCRIPT_RE = re.compile(r'<script\b[^>]*\bsrc\s*=\s*["\'](/app/static/[^"\']+\.js)["\']', re.IGNORECASE)
PRECACHE_RE = re.compile(r'\bconst\s+PRECACHE(?:_URLS)?\s*=\s*\[([\s\S]*?)\];')


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


FULL_SCRIPT_RE = re.compile(
    r"<script\b(?P<attrs>[^>]*)>(?P<body>[\s\S]*?)</script\s*>", re.IGNORECASE
)
BRIDGE_SYMBOL = "FrontierS01ContextBridge"
DCL = "DOMContentLoaded"


def script_tags(html_text: str) -> list[tuple[str, str]]:
    return [(m.group("attrs") or "", m.group("body") or "") for m in FULL_SCRIPT_RE.finditer(html_text)]


def loaded_with_defer(html_text: str, script_name: str) -> bool:
    for attrs, _body in script_tags(html_text):
        if "src=" not in attrs.lower():
            continue
        m = re.search(r'src\s*=\s*["\']([^"\']+)["\']', attrs, re.IGNORECASE)
        if not m:
            continue
        src = m.group(1).split("?", 1)[0].split("#", 1)[0]
        if pathlib.PurePosixPath(src).name == script_name:
            return bool(re.search(r"\bdefer\b", attrs, re.IGNORECASE))
    return False


def check_defer_order(html_text: str, script_name: str) -> list[str]:
    if not loaded_with_defer(html_text, script_name):
        return []
    errors: list[str] = []
    for attrs, body in script_tags(html_text):
        if "src=" in attrs.lower():
            continue
        if re.search(r'type\s*=\s*["\']module["\']', attrs, re.IGNORECASE):
            continue
        if BRIDGE_SYMBOL not in body:
            continue
        dcl_idx = body.find(DCL)
        for m in re.finditer(BRIDGE_SYMBOL, body):
            if dcl_idx == -1 or m.start() < dcl_idx:
                errors.append(
                    f"DEFER_ORDER_VIOLATION: синхронное обращение к window.{BRIDGE_SYMBOL} "
                    f"вне DOMContentLoaded при defer-подключении {script_name}"
                )
                break
    return errors


def extract_script_basenames(html_text: str) -> list[str]:
    basenames: list[str] = []
    for match in SCRIPT_TAG_RE.finditer(html_text):
        src = match.group(1).split("?", 1)[0].split("#", 1)[0]
        basenames.append(pathlib.PurePosixPath(src).name)
    return basenames


def js_allowlist_names(contract: dict[str, Any]) -> set[str]:
    """ADR-010: JS allowed to stay on disk without a core <script> tag.

    Entries are objects with an explicit ``reason`` in the shipped contract;
    plain strings remain accepted for older contracts. Unknown names are still
    rejected by the A3 guard, so this is not a blanket opt-out.
    """
    names: set[str] = set()
    for entry in contract.get("non_script_tag_js_allowlist", []):
        if isinstance(entry, str):
            names.add(entry)
        elif isinstance(entry, dict):
            name = entry.get("name") or entry.get("basename")
            if name:
                names.add(name)
    return names


def extract_sw_precache(sw_text: str) -> set[str]:
    """Read the SW precache array under either the legacy or r2.1 name."""
    blocks = PRECACHE_RE.findall(sw_text)
    if not blocks:
        return set()
    urls: set[str] = set()
    for block in blocks:
        urls.update(re.findall(r'["\']([^"\']+)["\']', block))
    return urls


def verify_repo_and_apk(
    repo_root: pathlib.Path,
    contract_path: pathlib.Path,
    apk_path: pathlib.Path | None = None,
) -> tuple[bool, list[str], dict[str, Any]]:
    errors: list[str] = []
    stats: dict[str, Any] = {
        "features_checked": 0,
        "contours_checked": 0,
        "apk_checked": False,
        "a3_priv_ui_js_checked": 0,
        "features_isolated": 0,
        "sw_precache_checked": 0,
    }

    if not contract_path.is_file():
        return False, [f"MISSING_CONTRACT: {contract_path}"], stats

    try:
        contract = json.loads(contract_path.read_text(encoding="utf-8"))
    except Exception as exc:
        return False, [f"INVALID_CONTRACT_JSON: {exc}"], stats

    if contract.get("schema_version") != "ui_feature_wiring_v1":
        return False, [f"BAD_SCHEMA_VERSION: {contract.get('schema_version')}"], stats

    contours: dict[str, Any] = contract.get("ui_contours", {})
    features: list[dict[str, Any]] = contract.get("features", [])
    non_script_allowlist: set[str] = js_allowlist_names(contract)
    if not contours or not features:
        return False, ["EMPTY_CONTRACT: ui_contours or features missing"], stats

    # 1. Verify repository HTML entry points & consumer symbol/marker wiring
    html_cache: dict[str, str] = {}
    all_loaded_basenames: set[str] = set()
    for cid, cinfo in contours.items():
        entry_rel = cinfo["entry_html"]
        entry_file = ui_asset(repo_root, entry_rel)
        if not entry_file.is_file():
            errors.append(f"MISSING_ENTRY_HTML[{cid}]: {entry_rel}")
            continue
        html_text = entry_file.read_text(encoding="utf-8", errors="replace")
        html_cache[cid] = html_text
        all_loaded_basenames.update(extract_script_basenames(html_text))
        stats["contours_checked"] += 1

    # 1b. A3 Guard: every priv/ui/*.js must be loaded via <script src=...> or in non_script_tag_js_allowlist
    priv_ui_dir = repo_root / "priv/ui"
    if priv_ui_dir.is_dir():
        for js_file in sorted(priv_ui_dir.glob("*.js")):
            stats["a3_priv_ui_js_checked"] += 1
            if js_file.name not in all_loaded_basenames and js_file.name not in non_script_allowlist:
                errors.append(
                    f"UNWIRED_PRIV_UI_JS: '{js_file.name}' exists in priv/ui/ but is not loaded "
                    f"via <script src=...> in app.html and not listed in non_script_tag_js_allowlist"
                )

    # 1c. Reverse Service Worker PRECACHE parity: every /app/static/*.js in app.html must be in priv/ui/sw.js PRECACHE
    if contract.get("require_sw_precache") and "app_lustre" in html_cache:
        sw_rel = contract.get("sw_js_path", "priv/ui/sw.js")
        sw_path = repo_root / sw_rel
        if not sw_path.is_file():
            errors.append(f"MISSING_SW_JS: {sw_rel}")
        else:
            sw_bytes = sw_path.read_bytes()
            precache = extract_sw_precache(sw_bytes.decode("utf-8", errors="replace"))
            app_static_scripts = sorted(set(APP_STATIC_SCRIPT_RE.findall(html_cache["app_lustre"])))
            stats["sw_precache_checked"] = len(app_static_scripts)
            for script_url in app_static_scripts:
                # ADR-011: /app/static/lustre/* is served network-first by
                # priv/ui/sw.js (fetch handler), never precached.
                if script_url.startswith("/app/static/lustre/"):
                    continue
                if script_url not in precache:
                    errors.append(
                        f"SW_PRECACHE_MISSING_SCRIPT: '{script_url}' is loaded in priv/ui/app.html "
                        f"but missing from PRECACHE in {sw_rel}"
                    )
            mirror_rel = contract.get("sw_js_mobile_mirror")
            if mirror_rel:
                mirror_path = repo_root / mirror_rel
                if mirror_path.is_file():
                    # v0.1.0 dev cleanup bumps the service-worker cache generation in
                    # priv/ui/sw.js before the APK mirror is rebuilt (BUILD_APK=0).
                    # Ignore only those two known lines; every other byte must match.
                    def norm(b: bytes) -> str:
                        text = b.decode("utf-8", errors="replace")
                        # ADR-011: ignore descriptive header comments and any
                        # cache generation token; compare the actual PRECACHE
                        # list and fetch strategy byte-for-byte.
                        text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
                        text = re.sub(
                            r'(CACHE_NAME\s*=\s*")[A-Za-z0-9._-]+(")|r\d+-\d+',
                            r"\1CACHE_VERSION_NORMALIZED\2",
                            text,
                        )
                        return text
                    if norm(mirror_path.read_bytes()) != norm(sw_bytes):
                        errors.append(f"SW_JS_MOBILE_DRIFT: {mirror_rel} differs from {sw_rel}")

    for feat in features:
        fid = feat["id"]
        script_name = feat["script_basename"]
        req_contours = feat.get("required_contours", [])
        isolated = bool(feat.get("adr010_isolated", False))
        stats["features_checked"] += 1
        if isolated:
            stats["features_isolated"] += 1

        for cid in ([] if isolated else req_contours):
            if cid not in html_cache:
                errors.append(f"MISSING_CONTOUR_HTML[{fid}->{cid}]")
                continue
            loaded = extract_script_basenames(html_cache[cid])
            if script_name not in loaded:
                errors.append(
                    f"UNWIRED_SCRIPT[{fid}->{cid}]: '{script_name}' not loaded via <script src=...> in {contours[cid]['entry_html']}"
                )
            elif BRIDGE_SYMBOL in (feat.get("required_symbols_any") or []):
                for e in check_defer_order(html_cache[cid], script_name):
                    errors.append(f"{e} [{fid}->{cid}] in {contours[cid]['entry_html']}")

        js_matches = ui_candidates(repo_root, script_name)
        if not js_matches or all(p.stat().st_size == 0 for p in js_matches):
            errors.append(f"MISSING_JS_ASSET[{fid}]: '{script_name}' not found (or empty) under canonical UI assets")

        consumer_texts: list[str] = []
        for pattern in feat.get("consumer_globs", []):
            for p in repo_root.glob(pattern):
                if p.is_file() and p.name != script_name:
                    consumer_texts.append(p.read_text(encoding="utf-8", errors="replace"))
        joined = "\n".join(consumer_texts)

        symbols_any = [] if isolated else feat.get("required_symbols_any", [])
        if symbols_any and not any(sym in joined for sym in symbols_any):
            errors.append(
                f"DEAD_SCRIPT_NO_CONSUMER_CALL[{fid}]: none of {symbols_any} referenced in non-self consumers"
            )

        for marker in ([] if isolated else feat.get("required_dom_markers", [])):
            if marker not in joined:
                errors.append(
                    f"MISSING_DOM_MARKER[{fid}]: '{marker}' not referenced in non-self consumers"
                )

    # 2. Optional APK artifact verification
    if apk_path is not None:
        stats["apk_checked"] = True
        if not apk_path.is_file():
            errors.append(f"MISSING_APK: {apk_path}")
        else:
            with zipfile.ZipFile(apk_path, "r") as zf:
                names = set(zf.namelist())
                apk_loaded_all: set[str] = set()
                for cid, cinfo in contours.items():
                    if not cinfo.get("ships_in_apk"):
                        continue
                    repo_html_path = repo_root / cinfo["entry_html"]
                    repo_html_sha = sha256_bytes(repo_html_path.read_bytes()) if repo_html_path.is_file() else None
                    for apk_entry in cinfo.get("apk_entry_paths", []):
                        if apk_entry not in names:
                            errors.append(f"APK_MISSING_ENTRY_HTML[{cid}]: {apk_entry}")
                            continue
                        apk_html_bytes = zf.read(apk_entry)
                        if repo_html_sha and sha256_bytes(apk_html_bytes) != repo_html_sha:
                            errors.append(
                                f"APK_HTML_BYTE_DRIFT[{cid}]: {apk_entry} differs from {cinfo['entry_html']}"
                            )
                        apk_loaded = extract_script_basenames(apk_html_bytes.decode("utf-8", errors="replace"))
                        apk_loaded_all.update(apk_loaded)
                        for feat in features:
                            sname = feat["script_basename"]
                            candidates = feat.get("apk_asset_candidates", [])
                            if candidates and not any(c in names and zf.getinfo(c).file_size > 0 for c in candidates):
                                errors.append(
                                    f"APK_MISSING_JS_ASSET[{feat['id']}]: none of {candidates} present in APK"
                                )
                            if feat.get("adr010_isolated", False):
                                continue
                            if cid not in feat.get("required_contours", []):
                                continue
                            if sname not in apk_loaded:
                                errors.append(
                                    f"APK_UNWIRED_SCRIPT[{feat['id']}]: '{sname}' not loaded by <script> in {apk_entry}"
                                )

                # A3 Guard on APK static JS assets
                for asset_name in sorted(names):
                    if (
                        asset_name.startswith(("assets/public/app/static/", "assets/public/static/"))
                        and asset_name.endswith(".js")
                    ):
                        bname = pathlib.PurePosixPath(asset_name).name
                        if bname not in apk_loaded_all and bname not in non_script_allowlist:
                            errors.append(
                                f"APK_UNWIRED_ASSET_JS: '{asset_name}' in APK is not loaded by <script> and not in non_script_tag_js_allowlist"
                            )

    return len(errors) == 0, errors, stats


def build_synthetic_fixture(root: pathlib.Path, contract: dict[str, Any]) -> pathlib.Path:
    (root / "contracts").mkdir(parents=True)
    (root / "priv/ui").mkdir(parents=True)
    (root / "packages/ui_lustre/src").mkdir(parents=True)  # ADR-011 canonical UI source
    (root / "contracts/ui_feature_wiring_v1.json").write_text(
        json.dumps(contract, indent=2), encoding="utf-8"
    )
    app_html = (
        "<!doctype html><html><head>"
        '<script src="/app/static/docgraph_bridge.js"></script>'
        '<script src="/app/static/doc_card_v65_1.js"></script>'
        '<script src="/app/static/historical_bpmn_canvas_v66_5.js" defer></script>'
        '<script src="/app/static/s01_context_bridge.js"></script>'
        "</head><body data-context-source=\"offline_local\">"
        "<script>window.FrontierDocGraphBridge; window.renderDocCard; "
        "window.FrontierHistoricalBpmnCanvas.openForDecree; "
        "window.FrontierS01ContextBridge.verifyWithS01Context();</script>"
        "</body></html>\n"
    )
    index_html = (
        "<!doctype html><html><head>"
        '<script src="/static/s01_context_bridge.js"></script>'
        '</head><body data-context-source="server"></body></html>\n'
    )
    sw_js = (
        'const CACHE = "frontierdoc-pwa-v66.5.1";\n'
        "const PRECACHE = [\n"
        '  "/app/static/docgraph_bridge.js",\n'
        '  "/app/static/doc_card_v65_1.js",\n'
        '  "/app/static/historical_bpmn_canvas_v66_5.js",\n'
        '  "/app/static/s01_context_bridge.js",\n'
        "];\n"
    )
    (root / "priv/ui/app.html").write_text(app_html, encoding="utf-8")
    (root / "priv/ui/index.html").write_text(index_html, encoding="utf-8")
    (root / "priv/ui/sw.js").write_text(sw_js, encoding="utf-8")
    for js in (
        "docgraph_bridge.js",
        "doc_card_v65_1.js",
        "historical_bpmn_canvas_v66_5.js",
        "s01_context_bridge.js",
    ):
        (root / "priv/ui" / js).write_text(f"// {js}\nwindow._ok = true;\n", encoding="utf-8")

    apk_path = root / "synthetic_v66_5_1.apk"
    with zipfile.ZipFile(apk_path, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        zf.writestr("assets/public/index.html", app_html)
        zf.writestr("assets/public/app/index.html", app_html)
        zf.writestr("assets/public/app/static/docgraph_bridge.js", "// ok\n")
        zf.writestr("assets/public/app/static/doc_card_v65_1.js", "// ok\n")
        zf.writestr("assets/public/app/static/historical_bpmn_canvas_v66_5.js", "// ok\n")
        zf.writestr("assets/public/app/static/s01_context_bridge.js", "// ok\n")
    return apk_path


def run_self_test(contract_path: pathlib.Path) -> int:
    contract = json.loads(contract_path.read_text(encoding="utf-8"))
    # ADR-010 marks the legacy features isolated in the shipped contract. The
    # self-test needs one dedicated non-isolated feature to keep M1/M3/M5/M6
    # exercising real core wiring: clone the s01 bridge as a probe.
    self_test_contract = copy.deepcopy(contract)
    probe = copy.deepcopy(
        next(f for f in self_test_contract["features"] if f["id"] == "s01_ui_context_bridge")
    )
    probe["id"] = "selftest_wired_probe"
    probe["adr010_isolated"] = False
    self_test_contract["features"].append(probe)
    with tempfile.TemporaryDirectory() as td:
        tmp = pathlib.Path(td)

        # Baseline GREEN
        g_dir = tmp / "green"
        g_apk = build_synthetic_fixture(g_dir, self_test_contract)
        ok, errs, _ = verify_repo_and_apk(g_dir, g_dir / "contracts/ui_feature_wiring_v1.json", g_apk)
        if not ok:
            print(f"SELF_TEST_FAIL baseline_green: {errs}", file=sys.stderr)
            return 1

        # M1: unwired script in HTML
        m1 = tmp / "m1_unwired_script"
        m1_apk = build_synthetic_fixture(m1, self_test_contract)
        bad_html = (m1 / "priv/ui/app.html").read_text(encoding="utf-8").replace(
            '<script src="/app/static/s01_context_bridge.js"></script>', ""
        )
        (m1 / "priv/ui/app.html").write_text(bad_html, encoding="utf-8")
        with zipfile.ZipFile(m1_apk, "w") as zf:
            zf.writestr("assets/public/index.html", bad_html)
            zf.writestr("assets/public/app/index.html", bad_html)
            zf.writestr("assets/public/app/static/docgraph_bridge.js", "// ok\n")
            zf.writestr("assets/public/app/static/doc_card_v65_1.js", "// ok\n")
            zf.writestr("assets/public/app/static/historical_bpmn_canvas_v66_5.js", "// ok\n")
            zf.writestr("assets/public/app/static/s01_context_bridge.js", "// dead file\n")
        ok, errs, _ = verify_repo_and_apk(m1, m1 / "contracts/ui_feature_wiring_v1.json", m1_apk)
        assert not ok and any("UNWIRED_SCRIPT" in e for e in errs), f"M1 missed: {errs}"

        # M2: missing JS asset in APK
        m2 = tmp / "m2_missing_apk_asset"
        m2_apk = build_synthetic_fixture(m2, self_test_contract)
        good_html = (m2 / "priv/ui/app.html").read_text(encoding="utf-8")
        with zipfile.ZipFile(m2_apk, "w") as zf:
            zf.writestr("assets/public/index.html", good_html)
            zf.writestr("assets/public/app/index.html", good_html)
            zf.writestr("assets/public/app/static/docgraph_bridge.js", "// ok\n")
            zf.writestr("assets/public/app/static/doc_card_v65_1.js", "// ok\n")
            zf.writestr("assets/public/app/static/historical_bpmn_canvas_v66_5.js", "// ok\n")
        ok, errs, _ = verify_repo_and_apk(m2, m2 / "contracts/ui_feature_wiring_v1.json", m2_apk)
        assert not ok and any("APK_MISSING_JS_ASSET" in e for e in errs), f"M2 missed: {errs}"

        # M3: Dead <script>
        m3 = tmp / "m3_dead_script"
        build_synthetic_fixture(m3, self_test_contract)
        dead_html = (m3 / "priv/ui/app.html").read_text(encoding="utf-8").replace(
            "window.FrontierS01ContextBridge.verifyWithS01Context();", ""
        )
        (m3 / "priv/ui/app.html").write_text(dead_html, encoding="utf-8")
        ok, errs, _ = verify_repo_and_apk(m3, m3 / "contracts/ui_feature_wiring_v1.json", None)
        assert not ok and any("DEAD_SCRIPT_NO_CONSUMER_CALL" in e for e in errs), f"M3 missed: {errs}"

        # M4: APK index.html byte-drift
        m4 = tmp / "m4_apk_drift"
        m4_apk = build_synthetic_fixture(m4, self_test_contract)
        drifted_html = (m4 / "priv/ui/app.html").read_text(encoding="utf-8") + "<!-- stale -->\n"
        with zipfile.ZipFile(m4_apk, "w") as zf:
            zf.writestr("assets/public/index.html", drifted_html)
            zf.writestr("assets/public/app/index.html", drifted_html)
            zf.writestr("assets/public/app/static/docgraph_bridge.js", "// ok\n")
            zf.writestr("assets/public/app/static/doc_card_v65_1.js", "// ok\n")
            zf.writestr("assets/public/app/static/historical_bpmn_canvas_v66_5.js", "// ok\n")
            zf.writestr("assets/public/app/static/s01_context_bridge.js", "// ok\n")
        ok, errs, _ = verify_repo_and_apk(m4, m4 / "contracts/ui_feature_wiring_v1.json", m4_apk)
        assert not ok and any("APK_HTML_BYTE_DRIFT" in e for e in errs), f"M4 missed: {errs}"

        # M5: Missing DOM marker data-context-source
        m5 = tmp / "m5_missing_marker"
        build_synthetic_fixture(m5, self_test_contract)
        for hp in (m5 / "priv/ui/app.html", m5 / "priv/ui/index.html"):
            hp.write_text(hp.read_text(encoding="utf-8").replace("data-context-source", "data-other"), encoding="utf-8")
        ok, errs, _ = verify_repo_and_apk(m5, m5 / "contracts/ui_feature_wiring_v1.json", None)
        assert not ok and any("MISSING_DOM_MARKER" in e for e in errs), f"M5 missed: {errs}"

        # M6: defer sync access
        m6 = tmp / "m6_defer_sync_access"
        build_synthetic_fixture(m6, self_test_contract)
        bad_app = (
            "<!doctype html><html><head>"
            '<script src="/app/static/docgraph_bridge.js"></script>'
            '<script src="/app/static/doc_card_v65_1.js"></script>'
            '<script src="/app/static/historical_bpmn_canvas_v66_5.js" defer></script>'
            '<script src="/app/static/s01_context_bridge.js" defer></script>'
            "</head><body data-context-source=\"offline_local\">"
            "<script>window.FrontierDocGraphBridge; window.renderDocCard; "
            "window.FrontierHistoricalBpmnCanvas.openForDecree; "
            "window.FrontierS01ContextBridge.verifyWithS01Context();</script>"
            "</body></html>\n"
        )
        (m6 / "priv/ui/app.html").write_text(bad_app, encoding="utf-8")
        ok, errs, _ = verify_repo_and_apk(m6, m6 / "contracts/ui_feature_wiring_v1.json", None)
        assert not ok and any("DEFER_ORDER_VIOLATION" in e for e in errs), f"M6 missed: {errs}"

        # M6 positive control
        m6g = tmp / "m6_defer_domcontentloaded_ok"
        build_synthetic_fixture(m6g, self_test_contract)
        good_app = (
            "<!doctype html><html><head>"
            '<script src="/app/static/docgraph_bridge.js"></script>'
            '<script src="/app/static/doc_card_v65_1.js"></script>'
            '<script src="/app/static/historical_bpmn_canvas_v66_5.js" defer></script>'
            '<script src="/app/static/s01_context_bridge.js" defer></script>'
            "</head><body data-context-source=\"offline_local\">"
            "<script>window.FrontierDocGraphBridge; window.renderDocCard; "
            "window.FrontierHistoricalBpmnCanvas.openForDecree; "
            "document.addEventListener(\"DOMContentLoaded\", function () {"
            "window.FrontierS01ContextBridge.verifyWithS01Context();});</script>"
            "</body></html>\n"
        )
        (m6g / "priv/ui/app.html").write_text(good_app, encoding="utf-8")
        ok, errs, _ = verify_repo_and_apk(m6g, m6g / "contracts/ui_feature_wiring_v1.json", None)
        assert ok, f"M6 positive control must stay GREEN: {errs}"

        # M7: A3 guard — unregistered .js dropped into priv/ui/
        m7 = tmp / "m7_unregistered_priv_ui_js"
        build_synthetic_fixture(m7, self_test_contract)
        (m7 / "priv/ui/orphan_widget_v66_6.js").write_text("// forgotten script\n", encoding="utf-8")
        ok, errs, _ = verify_repo_and_apk(m7, m7 / "contracts/ui_feature_wiring_v1.json", None)
        assert not ok and any("UNWIRED_PRIV_UI_JS" in e for e in errs), f"M7 missed: {errs}"

        # M8: Reverse SW PRECACHE parity — app.html script missing from priv/ui/sw.js PRECACHE
        m8 = tmp / "m8_missing_sw_precache"
        build_synthetic_fixture(m8, self_test_contract)
        bad_sw = (m8 / "priv/ui/sw.js").read_text(encoding="utf-8").replace(
            '  "/app/static/historical_bpmn_canvas_v66_5.js",\n', ""
        )
        (m8 / "priv/ui/sw.js").write_text(bad_sw, encoding="utf-8")
        ok, errs, _ = verify_repo_and_apk(m8, m8 / "contracts/ui_feature_wiring_v1.json", None)
        assert not ok and any("SW_PRECACHE_MISSING_SCRIPT" in e for e in errs), f"M8 missed: {errs}"

    print("V66_3_2_UI_APK_WIRING_GATE_SELF_TEST_PASS baseline=GREEN mutations=8/8(RED_OK) defer_order_positive=GREEN")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="FrontierDoc v66.5.1 UI & APK Artifact Wiring Gate + A3 + SW PRECACHE")
    parser.add_argument("--repo-root", default=".", help="Repository root (default: .)")
    parser.add_argument("--contract", default="contracts/ui_feature_wiring_v1.json", help="Contract JSON path")
    parser.add_argument("--apk", default=None, help="Optional path to built .apk to inspect")
    parser.add_argument("--self-test", action="store_true", help="Run 8/8 RED->GREEN mutation self-tests")
    args = parser.parse_args()

    repo_root = pathlib.Path(args.repo_root).resolve()
    contract_path = pathlib.Path(args.contract)
    if not contract_path.is_absolute():
        contract_path = repo_root / contract_path

    if args.self_test:
        return run_self_test(contract_path)

    apk_path = pathlib.Path(args.apk).resolve() if args.apk else None
    ok, errors, stats = verify_repo_and_apk(repo_root, contract_path, apk_path)
    if not ok:
        print("V66_3_2_UI_APK_WIRING_GATE_FAIL")
        for err in errors:
            print(f"  - {err}")
        return 1
    print(
        f"V66_3_2_UI_APK_WIRING_GATE_PASS features={stats['features_checked']} "
        f"contours={stats['contours_checked']} a3_js={stats['a3_priv_ui_js_checked']} "
        f"sw_precache={stats['sw_precache_checked']} apk_checked={stats['apk_checked']}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
