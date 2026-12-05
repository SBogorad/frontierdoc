#!/usr/bin/env python3
"""
FrontierDoc v66.3.2 — UI & APK Artifact Wiring Gate (Wave 0 / Step 0.2, №746).
Prevents "module test GREEN != feature wired into shipped /app & APK".

Usage:
  python3 scripts/verify_v66_3_2_ui_apk_wiring_gate.py [--repo-root .] [--apk path/to/app.apk]
  python3 scripts/verify_v66_3_2_ui_apk_wiring_gate.py --self-test
"""
from __future__ import annotations

import argparse
import hashlib
import json
import pathlib
import re
import sys
import tempfile
import zipfile
from typing import Any

SCRIPT_TAG_RE = re.compile(r'<script\b[^>]*\bsrc\s*=\s*["\']([^"\']+)["\']', re.IGNORECASE)


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


FULL_SCRIPT_RE = re.compile(
    r"<script\b(?P<attrs>[^>]*)>(?P<body>[\s\S]*?)</script\s*>", re.IGNORECASE
)
BRIDGE_SYMBOL = "FrontierS01ContextBridge"
DCL = "DOMContentLoaded"


def script_tags(html_text: str) -> list[tuple[str, str]]:
    """Список (attrs, body) для всех <script>."""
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
    """Если скрипт подключён с defer, обращение к его глобалу обязано быть
    внутри DOMContentLoaded (или в type="module"), а не синхронно на верхнем
    уровне inline-скрипта.

    Дефект item 7 (Orca №757, подтверждён «Эгидой»): s01_context_bridge.js с
    defer, а inline-IIFE читал window.FrontierS01ContextBridge при разборе
    документа — раньше defer-скриптов — и делал early-return. Статический
    контур этого не видел: <script src> есть, символ есть, маркер в коде есть.
    """
    if not loaded_with_defer(html_text, script_name):
        return []
    errors: list[str] = []
    for attrs, body in script_tags(html_text):
        if "src=" in attrs.lower():
            continue  # внешний скрипт, не inline
        if re.search(r'type\s*=\s*["\']module["\']', attrs, re.IGNORECASE):
            continue  # module отложен по спецификации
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
    if not contours or not features:
        return False, ["EMPTY_CONTRACT: ui_contours or features missing"], stats

    # 1. Verify repository HTML entry points & consumer symbol/marker wiring
    html_cache: dict[str, str] = {}
    for cid, cinfo in contours.items():
        entry_rel = cinfo["entry_html"]
        entry_file = repo_root / entry_rel
        if not entry_file.is_file():
            errors.append(f"MISSING_ENTRY_HTML[{cid}]: {entry_rel}")
            continue
        html_cache[cid] = entry_file.read_text(encoding="utf-8", errors="replace")
        stats["contours_checked"] += 1

    for feat in features:
        fid = feat["id"]
        script_name = feat["script_basename"]
        req_contours = feat.get("required_contours", [])
        stats["features_checked"] += 1

        for cid in req_contours:
            if cid not in html_cache:
                errors.append(f"MISSING_CONTOUR_HTML[{fid}->{cid}]")
                continue
            loaded = extract_script_basenames(html_cache[cid])
            if script_name not in loaded:
                errors.append(
                    f"UNWIRED_SCRIPT[{fid}->{cid}]: '{script_name}' not loaded via <script src=...> in {contours[cid]['entry_html']}"
                )
            elif BRIDGE_SYMBOL in (feat.get("required_symbols_any") or []):
                # Проверка порядка defer относится только к функции, чей глобальный
                # символ читается в inline-коде (мост S-01). Иначе она давала бы
                # ложные срабатывания на функциях, которые defer-скриптов не
                # касаются (docgraph_bridge, doc_card).
                for e in check_defer_order(html_cache[cid], script_name):
                    errors.append(f"{e} [{fid}->{cid}] in {contours[cid]['entry_html']}")

        # Verify JS asset exists in repo priv/ui/
        js_matches = list((repo_root / "priv/ui").rglob(script_name)) if (repo_root / "priv/ui").exists() else []
        if not js_matches or all(p.stat().st_size == 0 for p in js_matches):
            errors.append(f"MISSING_JS_ASSET[{fid}]: '{script_name}' not found (or empty) under priv/ui/")

        # Verify at least one non-self consumer references required symbols & DOM markers
        consumer_texts: list[str] = []
        for pattern in feat.get("consumer_globs", []):
            for p in repo_root.glob(pattern):
                if p.is_file() and p.name != script_name:
                    consumer_texts.append(p.read_text(encoding="utf-8", errors="replace"))
        joined = "\n".join(consumer_texts)

        symbols_any = feat.get("required_symbols_any", [])
        if symbols_any and not any(sym in joined for sym in symbols_any):
            errors.append(
                f"DEAD_SCRIPT_NO_CONSUMER_CALL[{fid}]: none of {symbols_any} referenced in non-self consumers"
            )

        for marker in feat.get("required_dom_markers", []):
            if marker not in joined:
                errors.append(
                    f"MISSING_DOM_MARKER[{fid}]: '{marker}' not referenced in non-self consumers"
                )

    # 2. Optional APK artifact verification (closes №746 Finding 2 & №747)
    if apk_path is not None:
        stats["apk_checked"] = True
        if not apk_path.is_file():
            errors.append(f"MISSING_APK: {apk_path}")
        else:
            with zipfile.ZipFile(apk_path, "r") as zf:
                names = set(zf.namelist())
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
                        for feat in features:
                            if cid not in feat.get("required_contours", []):
                                continue
                            sname = feat["script_basename"]
                            if sname not in apk_loaded:
                                errors.append(
                                    f"APK_UNWIRED_SCRIPT[{feat['id']}]: '{sname}' not loaded by <script> in {apk_entry}"
                                )
                            candidates = feat.get("apk_asset_candidates", [])
                            if candidates and not any(c in names and zf.getinfo(c).file_size > 0 for c in candidates):
                                errors.append(
                                    f"APK_MISSING_JS_ASSET[{feat['id']}]: none of {candidates} present in APK"
                                )

    return len(errors) == 0, errors, stats


def build_synthetic_fixture(root: pathlib.Path, contract: dict[str, Any]) -> pathlib.Path:
    (root / "contracts").mkdir(parents=True)
    (root / "priv/ui").mkdir(parents=True)
    (root / "ui/src").mkdir(parents=True)
    (root / "contracts/ui_feature_wiring_v1.json").write_text(
        json.dumps(contract, indent=2), encoding="utf-8"
    )
    app_html = (
        "<!doctype html><html><head>"
        '<script src="/app/static/docgraph_bridge.js"></script>'
        '<script src="/app/static/doc_card_v65_1.js"></script>'
        '<script src="/app/static/s01_context_bridge.js"></script>'
        "</head><body data-context-source=\"offline_local\">"
        "<script>window.FrontierDocGraphBridge; window.renderDocCard; window.FrontierS01ContextBridge.verifyWithS01Context();</script>"
        "</body></html>\n"
    )
    index_html = (
        "<!doctype html><html><head>"
        '<script src="/static/s01_context_bridge.js"></script>'
        '</head><body data-context-source="server"></body></html>\n'
    )
    (root / "priv/ui/app.html").write_text(app_html, encoding="utf-8")
    (root / "priv/ui/index.html").write_text(index_html, encoding="utf-8")
    for js in ("docgraph_bridge.js", "doc_card_v65_1.js", "s01_context_bridge.js"):
        (root / "priv/ui" / js).write_text(f"// {js}\nwindow._ok = true;\n", encoding="utf-8")

    apk_path = root / "synthetic_v66_3_2.apk"
    with zipfile.ZipFile(apk_path, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        zf.writestr("assets/public/index.html", app_html)
        zf.writestr("assets/public/app/index.html", app_html)
        zf.writestr("assets/public/app/static/docgraph_bridge.js", "// ok\n")
        zf.writestr("assets/public/app/static/doc_card_v65_1.js", "// ok\n")
        zf.writestr("assets/public/app/static/s01_context_bridge.js", "// ok\n")
    return apk_path


def run_self_test(contract_path: pathlib.Path) -> int:
    contract = json.loads(contract_path.read_text(encoding="utf-8"))
    with tempfile.TemporaryDirectory() as td:
        tmp = pathlib.Path(td)

        # Baseline GREEN
        g_dir = tmp / "green"
        g_apk = build_synthetic_fixture(g_dir, contract)
        ok, errs, _ = verify_repo_and_apk(g_dir, g_dir / "contracts/ui_feature_wiring_v1.json", g_apk)
        if not ok:
            print(f"SELF_TEST_FAIL baseline_green: {errs}", file=sys.stderr)
            return 1

        # M1: №746 exact bug — s01_context_bridge.js exists in APK assets, but <script> omitted from app.html & APK index.html
        m1 = tmp / "m1_unwired_script"
        m1_apk = build_synthetic_fixture(m1, contract)
        bad_html = (m1 / "priv/ui/app.html").read_text(encoding="utf-8").replace(
            '<script src="/app/static/s01_context_bridge.js"></script>', ""
        )
        (m1 / "priv/ui/app.html").write_text(bad_html, encoding="utf-8")
        with zipfile.ZipFile(m1_apk, "w") as zf:
            zf.writestr("assets/public/index.html", bad_html)
            zf.writestr("assets/public/app/index.html", bad_html)
            zf.writestr("assets/public/app/static/docgraph_bridge.js", "// ok\n")
            zf.writestr("assets/public/app/static/doc_card_v65_1.js", "// ok\n")
            zf.writestr("assets/public/app/static/s01_context_bridge.js", "// dead file\n")
        ok, errs, _ = verify_repo_and_apk(m1, m1 / "contracts/ui_feature_wiring_v1.json", m1_apk)
        assert not ok and any("UNWIRED_SCRIPT" in e for e in errs), f"M1 missed: {errs}"

        # M2: №747 exact bug — <script> present, but JS file missing from APK
        m2 = tmp / "m2_missing_apk_asset"
        m2_apk = build_synthetic_fixture(m2, contract)
        good_html = (m2 / "priv/ui/app.html").read_text(encoding="utf-8")
        with zipfile.ZipFile(m2_apk, "w") as zf:
            zf.writestr("assets/public/index.html", good_html)
            zf.writestr("assets/public/app/index.html", good_html)
            zf.writestr("assets/public/app/static/docgraph_bridge.js", "// ok\n")
            zf.writestr("assets/public/app/static/doc_card_v65_1.js", "// ok\n")
        ok, errs, _ = verify_repo_and_apk(m2, m2 / "contracts/ui_feature_wiring_v1.json", m2_apk)
        assert not ok and any("APK_MISSING_JS_ASSET" in e for e in errs), f"M2 missed: {errs}"

        # M3: Dead <script> — loaded in HTML, but zero consumer calls
        m3 = tmp / "m3_dead_script"
        m3_apk = build_synthetic_fixture(m3, contract)
        dead_html = (m3 / "priv/ui/app.html").read_text(encoding="utf-8").replace(
            "window.FrontierS01ContextBridge.verifyWithS01Context();", ""
        )
        (m3 / "priv/ui/app.html").write_text(dead_html, encoding="utf-8")
        ok, errs, _ = verify_repo_and_apk(m3, m3 / "contracts/ui_feature_wiring_v1.json", None)
        assert not ok and any("DEAD_SCRIPT_NO_CONSUMER_CALL" in e for e in errs), f"M3 missed: {errs}"

        # M4: APK index.html byte-drift from priv/ui/app.html
        m4 = tmp / "m4_apk_drift"
        m4_apk = build_synthetic_fixture(m4, contract)
        drifted_html = (m4 / "priv/ui/app.html").read_text(encoding="utf-8") + "<!-- stale -->\n"
        with zipfile.ZipFile(m4_apk, "w") as zf:
            zf.writestr("assets/public/index.html", drifted_html)
            zf.writestr("assets/public/app/index.html", drifted_html)
            zf.writestr("assets/public/app/static/docgraph_bridge.js", "// ok\n")
            zf.writestr("assets/public/app/static/doc_card_v65_1.js", "// ok\n")
            zf.writestr("assets/public/app/static/s01_context_bridge.js", "// ok\n")
        ok, errs, _ = verify_repo_and_apk(m4, m4 / "contracts/ui_feature_wiring_v1.json", m4_apk)
        assert not ok and any("APK_HTML_BYTE_DRIFT" in e for e in errs), f"M4 missed: {errs}"

        # M5: Missing DOM marker data-context-source
        m5 = tmp / "m5_missing_marker"
        build_synthetic_fixture(m5, contract)
        for hp in (m5 / "priv/ui/app.html", m5 / "priv/ui/index.html"):
            hp.write_text(hp.read_text(encoding="utf-8").replace("data-context-source", "data-other"), encoding="utf-8")
        ok, errs, _ = verify_repo_and_apk(m5, m5 / "contracts/ui_feature_wiring_v1.json", None)
        assert not ok and any("MISSING_DOM_MARKER" in e for e in errs), f"M5 missed: {errs}"

        # M6: item 7 (Orca №757) — мост с defer, но обращение синхронное
        m6 = tmp / "m6_defer_sync_access"
        build_synthetic_fixture(m6, contract)
        bad_app = (
            "<!doctype html><html><head>"
            '<script src="/app/static/docgraph_bridge.js"></script>'
            '<script src="/app/static/doc_card_v65_1.js"></script>'
            '<script src="/app/static/s01_context_bridge.js" defer></script>'
            "</head><body data-context-source=\"offline_local\">"
            "<script>window.FrontierDocGraphBridge; window.renderDocCard; "
            "window.FrontierS01ContextBridge.verifyWithS01Context();</script>"
            "</body></html>\n"
        )
        (m6 / "priv/ui/app.html").write_text(bad_app, encoding="utf-8")
        ok, errs, _ = verify_repo_and_apk(m6, m6 / "contracts/ui_feature_wiring_v1.json", None)
        assert not ok and any("DEFER_ORDER_VIOLATION" in e for e in errs), f"M6 missed: {errs}"

        # Позитивный контроль: defer + обращение внутри DOMContentLoaded -> GREEN.
        # Без него гейт мог бы быть «всегда красным при defer» и не доказывать ничего.
        m6g = tmp / "m6_defer_domcontentloaded_ok"
        build_synthetic_fixture(m6g, contract)
        good_app = (
            "<!doctype html><html><head>"
            '<script src="/app/static/docgraph_bridge.js"></script>'
            '<script src="/app/static/doc_card_v65_1.js"></script>'
            '<script src="/app/static/s01_context_bridge.js" defer></script>'
            "</head><body data-context-source=\"offline_local\">"
            "<script>window.FrontierDocGraphBridge; window.renderDocCard; "
            "document.addEventListener(\"DOMContentLoaded\", function () {"
            "window.FrontierS01ContextBridge.verifyWithS01Context();});</script>"
            "</body></html>\n"
        )
        (m6g / "priv/ui/app.html").write_text(good_app, encoding="utf-8")
        ok, errs, _ = verify_repo_and_apk(m6g, m6g / "contracts/ui_feature_wiring_v1.json", None)
        assert ok, f"M6 positive control must stay GREEN: {errs}"

    print("V66_3_2_UI_APK_WIRING_GATE_SELF_TEST_PASS baseline=GREEN mutations=6/6(RED_OK) defer_order_positive=GREEN")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="FrontierDoc v66.3.2 UI & APK Artifact Wiring Gate")
    parser.add_argument("--repo-root", default=".", help="Repository root (default: .)")
    parser.add_argument("--contract", default="contracts/ui_feature_wiring_v1.json", help="Contract JSON path")
    parser.add_argument("--apk", default=None, help="Optional path to built .apk to inspect")
    parser.add_argument("--self-test", action="store_true", help="Run 5/5 RED->GREEN mutation self-tests")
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
        f"contours={stats['contours_checked']} apk_checked={stats['apk_checked']}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
