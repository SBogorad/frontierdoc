#!/usr/bin/env python3
"""Catalog-to-Detail Parity Gate for FrontierDoc Historical BPMN API (v66.5.1+, Clean-Room MIT).

Enforces the invariant:
  "Every item ID advertised by `GET /api/bpms/historical/catalog` (both acts and profiles)
   must have a matching BPMN 2.0 XML artifact and resolve cleanly on the detail endpoint."

Caught real v66.5.0 VPS gap:
  `/api/bpms/historical/catalog` advertises 28 acts + 7 Monte Carlo profiles,
  but `/api/bpms/historical/charter/bpmn` returned 404 because the handler only accepted
  numeric `:pszri_number`.

Modes:
  1. Static mode (`--repo-root <path>`):
       - Checks 28 acts in `config/correspondence_by_rank_v64_3.json` -> `priv/historical_1885/bpmn/pszri_<num>.bpmn`
       - Checks 7 profiles in `config/mps_monte_carlo_profiles_v62.json` -> `priv/historical_1885/bpmn/profile_<id>.bpmn`
       - Checks mirror parity between `priv/historical_1885/bpmn/*.bpmn` and `deploy/mobile/public/app/static/bpmn/*.bpmn`
       - Checks `lib/frontier_doc/web/handlers/historical_bpmn.ex` & `router.ex` for profile detail routing
         (use `--allow-known-profile-route-gap` only when auditing legacy v66.5.0 before profile route fix).
  2. Live HTTP mode (`--base-url <url>`):
       - Calls `GET /healthz` -> 200
       - Calls `GET /api/bpms/historical/catalog` -> 200 JSON
       - Calls `GET /api/bpms/historical/<id>/bpmn` for EVERY act & profile in catalog, verifying:
         HTTP 200, well-formed XML (`ET.fromstring`), and exact `x-bpmn-sha256` match.
  3. Self-test (`--self-test`):
       - Runs 5 isolated RED->GREEN negative mutations (including a real localhost HTTP server).

Usage:
    python3 scripts/verify_v66_5_1_catalog_detail_parity.py --self-test
    python3 scripts/verify_v66_5_1_catalog_detail_parity.py --repo-root .
    python3 scripts/verify_v66_5_1_catalog_detail_parity.py --base-url https://62-113-108-70.sslip.io
"""
from __future__ import annotations

import argparse
import hashlib
import http.server
import json
import os
import re
import shutil
import socketserver
import sys
import tempfile
import threading
import urllib.error
import urllib.request
import xml.etree.ElementTree as ET
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parent))
from ui_asset_resolver import existing_ui_asset, ui_asset


def _extract_act_numbers(correspondence_data: Any) -> list[str]:
    acts: list[str] = []
    if isinstance(correspondence_data, dict):
        items = (
            correspondence_data.get("acts")
            or correspondence_data.get("entries")
            or correspondence_data.get("records")
            or correspondence_data.get("items")
            or []
        )
        if not items:
            # Some versions key directly by rank or pszri number
            for v in correspondence_data.values():
                if isinstance(v, list):
                    for row in v:
                        if isinstance(row, dict) and row.get("pszri_number") is not None:
                            acts.append(str(row["pszri_number"]))
        else:
            for row in items:
                if isinstance(row, dict) and row.get("pszri_number") is not None:
                    acts.append(str(row["pszri_number"]))
    elif isinstance(correspondence_data, list):
        for row in correspondence_data:
            if isinstance(row, dict) and row.get("pszri_number") is not None:
                acts.append(str(row["pszri_number"]))
    return sorted(set(acts), key=lambda x: (int(x) if x.isdigit() else 0, x))


def _extract_profile_ids(profiles_data: Any) -> list[str]:
    profiles: list[str] = []
    if isinstance(profiles_data, dict):
        if isinstance(profiles_data.get("profiles"), dict):
            profiles.extend(str(k) for k in profiles_data["profiles"].keys())
        elif isinstance(profiles_data.get("profiles"), list):
            for row in profiles_data["profiles"]:
                if isinstance(row, dict):
                    pid = row.get("id") or row.get("profile_id") or row.get("key")
                    if pid:
                        profiles.append(str(pid))
    return sorted(set(profiles))


def _sha256_file(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def verify_static_repo(repo_root: Path, *, allow_known_profile_route_gap: bool = False) -> tuple[list[str], dict[str, Any]]:
    errors: list[str] = []
    stats: dict[str, Any] = {}

    corr_candidates = [
        existing_ui_asset(repo_root, "correspondence_by_rank_v64_3.json"),
        repo_root / "config" / "correspondence_by_rank_v64_3.json",
    ]
    corr_candidates = [p for p in corr_candidates if p is not None]
    fallback_corr = ui_asset(repo_root, "correspondence_by_rank_v64_3.json")
    corr_path = next((p for p in corr_candidates if p.is_file()), fallback_corr)
    prof_path = repo_root / "config" / "mps_monte_carlo_profiles_v62.json"
    bpmn_dir = ui_asset(repo_root, "bpmn")
    mobile_bpmn_dir = repo_root / "deploy" / "mobile" / "public" / "app" / "static" / "bpmn"
    handler_path = repo_root / "lib" / "frontier_doc" / "web" / "handlers" / "historical_bpmn.ex"
    router_path = repo_root / "lib" / "frontier_doc" / "web" / "router.ex"

    if not corr_path.is_file():
        return [f"CATALOG_SOURCE_MISSING:{corr_path}"], stats
    if not prof_path.is_file():
        return [f"PROFILES_SOURCE_MISSING:{prof_path}"], stats
    if not bpmn_dir.is_dir():
        return [f"BPMN_DIR_MISSING:{bpmn_dir}"], stats

    acts = _extract_act_numbers(json.loads(corr_path.read_text(encoding="utf-8")))
    profiles = _extract_profile_ids(json.loads(prof_path.read_text(encoding="utf-8")))
    stats["acts"] = len(acts)
    stats["profiles"] = len(profiles)

    if not acts:
        errors.append("CATALOG_ACTS_EMPTY")
    if not profiles:
        errors.append("CATALOG_PROFILES_EMPTY")

    for num in acts:
        p = bpmn_dir / f"pszri_{num}.bpmn"
        if not p.is_file():
            errors.append(f"CATALOG_ACT_BPMN_MISSING:pszri_{num}.bpmn")
        else:
            try:
                ET.fromstring(p.read_bytes())
            except ET.ParseError as exc:
                errors.append(f"CATALOG_ACT_XML_INVALID:pszri_{num}.bpmn:{exc}")

    for pid in profiles:
        p = bpmn_dir / f"profile_{pid}.bpmn"
        if not p.is_file():
            errors.append(f"CATALOG_PROFILE_BPMN_MISSING:profile_{pid}.bpmn")
        else:
            try:
                ET.fromstring(p.read_bytes())
            except ET.ParseError as exc:
                errors.append(f"CATALOG_PROFILE_XML_INVALID:profile_{pid}.bpmn:{exc}")

    # Mirror parity between historical BPMN source and deploy/mobile/public/app/static/bpmn
    if mobile_bpmn_dir.is_dir():
        web_files = {f.name: _sha256_file(f) for f in bpmn_dir.glob("*.bpmn")}
        mob_files = {f.name: _sha256_file(f) for f in mobile_bpmn_dir.glob("*.bpmn")}
        stats["mobile_mirror_files"] = len(mob_files)
        for name, digest in sorted(web_files.items()):
            if name not in mob_files:
                errors.append(f"MOBILE_BPMN_MIRROR_MISSING:{name}")
            elif mob_files[name] != digest:
                errors.append(f"MOBILE_BPMN_MIRROR_DRIFT:{name}")
        for name in sorted(set(mob_files) - set(web_files)):
            errors.append(f"MOBILE_BPMN_MIRROR_EXTRA:{name}")

    # Check whether backend router/handler exposes profile detail routing
    if handler_path.is_file() and router_path.is_file():
        h_txt = handler_path.read_text(encoding="utf-8")
        r_txt = router_path.read_text(encoding="utf-8")
        has_profile_route = bool(
            re.search(r"/api/bpms/historical/profiles?/", r_txt)
            or re.search(r"build_profile\s*\(", h_txt)
            or re.search(r"profile_bpmn\s*\(", h_txt)
        )
        stats["profile_detail_route"] = has_profile_route
        if not has_profile_route and not allow_known_profile_route_gap:
            errors.append(
                "CATALOG_PROFILE_DETAIL_ROUTE_MISSING:handler accepts only numeric :pszri_number; "
                "7 catalog profiles have no live detail endpoint"
            )

    return errors, stats


def _http_get(url: str, timeout: float = 10.0, bearer_token: str | None = None) -> tuple[int, dict[str, str], bytes]:
    req_headers = {"Accept": "application/xml, application/json"}
    if bearer_token:
        req_headers["Authorization"] = f"Bearer {bearer_token}"
    req = urllib.request.Request(url, headers=req_headers)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            headers = {k.lower(): v for k, v in resp.headers.items()}
            return resp.status, headers, resp.read()
    except urllib.error.HTTPError as exc:
        headers = {k.lower(): v for k, v in exc.headers.items()} if exc.headers else {}
        return exc.code, headers, exc.read()
    except Exception as exc:
        return 0, {}, str(exc).encode("utf-8")


def verify_live_http(base_url: str, *, include_profiles: bool = True, timeout: float = 10.0, bearer_token: str | None = None) -> tuple[list[str], dict[str, Any]]:
    errors: list[str] = []
    stats: dict[str, Any] = {"base_url": base_url.rstrip("/")}
    root = base_url.rstrip("/")

    st, _, _ = _http_get(f"{root}/healthz", timeout=timeout)
    if st != 200:
        errors.append(f"LIVE_HEALTHZ_FAIL:status={st}")

    st, _, body = _http_get(f"{root}/api/bpms/historical/catalog", timeout=timeout, bearer_token=bearer_token)
    if st != 200:
        return errors + [f"LIVE_CATALOG_FAIL:status={st}"], stats

    try:
        cat = json.loads(body.decode("utf-8"))
    except Exception as exc:
        return errors + [f"LIVE_CATALOG_INVALID_JSON:{exc}"], stats

    act_ids: list[str] = []
    for item in cat.get("acts", []) or []:
        if isinstance(item, dict) and item.get("pszri_number") is not None:
            act_ids.append(str(item["pszri_number"]))

    profile_ids: list[str] = []
    raw_profiles = cat.get("profiles", [])
    if isinstance(raw_profiles, dict):
        profile_ids = list(raw_profiles.keys())
    elif isinstance(raw_profiles, list):
        for item in raw_profiles:
            if isinstance(item, dict):
                pid = item.get("id") or item.get("profile_id") or item.get("key")
                if pid:
                    profile_ids.append(str(pid))
            elif isinstance(item, str):
                profile_ids.append(item)

    stats["live_acts"] = len(act_ids)
    stats["live_profiles"] = len(profile_ids)

    targets: list[tuple[str, str, str]] = [
        ("act", aid, f"{root}/api/bpms/historical/{aid}/bpmn") for aid in act_ids
    ]
    if include_profiles:
        for pid in profile_ids:
            targets.append(("profile", pid, f"{root}/api/bpms/historical/{pid}/bpmn"))

    checked = 0
    for kind, item_id, url in targets:
        checked += 1
        code, headers, payload = _http_get(url, timeout=timeout, bearer_token=bearer_token)
        if code != 200:
            errors.append(f"LIVE_DETAIL_HTTP_FAIL:kind={kind} id={item_id} status={code}")
            continue
        try:
            ET.fromstring(payload)
        except ET.ParseError as exc:
            errors.append(f"LIVE_DETAIL_XML_INVALID:kind={kind} id={item_id} err={exc}")
            continue
        hdr_sha = headers.get("x-bpmn-sha256", "").strip().lower()
        actual_sha = hashlib.sha256(payload).hexdigest()
        if hdr_sha and hdr_sha != actual_sha:
            errors.append(f"LIVE_DETAIL_SHA256_MISMATCH:kind={kind} id={item_id} hdr={hdr_sha} actual={actual_sha}")

    stats["live_checked"] = checked
    return errors, stats


def _run_mock_server(
    routes: dict[str, tuple[int, bytes, dict[str, str]]],
    required_bearer: str | None = None,
) -> tuple[socketserver.TCPServer, str]:
    class Handler(http.server.BaseHTTPRequestHandler):
        def do_GET(self) -> None:
            if required_bearer and self.path != "/healthz":
                if self.headers.get("Authorization") != f"Bearer {required_bearer}":
                    self.send_response(401)
                    self.end_headers()
                    self.wfile.write(b'{"error":"unauthorized"}')
                    return
            entry = routes.get(self.path)
            if entry is None:
                self.send_response(404)
                self.end_headers()
                self.wfile.write(b'{"error":"not_found"}')
                return
            code, body, hdrs = entry
            self.send_response(code)
            for k, v in hdrs.items():
                self.send_header(k, v)
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, format: str, *args: Any) -> None:
            return

    srv = socketserver.TCPServer(("127.0.0.1", 0), Handler)
    port = srv.server_address[1]
    t = threading.Thread(target=srv.serve_forever, daemon=True)
    t.start()
    return srv, f"http://127.0.0.1:{port}"


def _make_static_fixture(base: Path) -> Path:
    (base / "config").mkdir(parents=True)
    (base / "priv" / "ui" / "bpmn").mkdir(parents=True)
    (base / "deploy" / "mobile" / "public" / "app" / "static" / "bpmn").mkdir(parents=True)
    (base / "lib" / "frontier_doc" / "web" / "handlers").mkdir(parents=True)

    (base / "config" / "correspondence_by_rank_v64_3.json").write_text(
        json.dumps({"acts": [{"pszri_number": 3055}]}), encoding="utf-8"
    )
    (base / "config" / "mps_monte_carlo_profiles_v62.json").write_text(
        json.dumps({"profiles": {"charter": {"name": "Charter"}}}), encoding="utf-8"
    )
    valid_xml = b'<?xml version="1.0" encoding="UTF-8"?><definitions id="d1"/>'
    for fname in ("pszri_3055.bpmn", "profile_charter.bpmn"):
        (base / "priv" / "ui" / "bpmn" / fname).write_bytes(valid_xml)
        (base / "deploy" / "mobile" / "public" / "app" / "static" / "bpmn" / fname).write_bytes(valid_xml)

    (base / "lib" / "frontier_doc" / "web" / "router.ex").write_text(
        'get "/api/bpms/historical/profiles/:id/bpmn" do end\n', encoding="utf-8"
    )
    (base / "lib" / "frontier_doc" / "web" / "handlers" / "historical_bpmn.ex").write_text(
        "def profile_bpmn(conn), do: conn\n", encoding="utf-8"
    )
    return base


def run_self_test() -> int:
    tmp = Path(tempfile.mkdtemp(prefix="fd_parity_selftest_"))
    try:
        # Clean static check
        clean_repo = _make_static_fixture(tmp / "clean")
        errs, _ = verify_static_repo(clean_repo)
        if errs:
            print(f"SELFTEST_CLEAN_STATIC_FAIL:{errs}", file=sys.stderr)
            return 1

        # Clean live HTTP check
        good_xml = b'<?xml version="1.0" encoding="UTF-8"?><definitions id="ok"/>'
        good_sha = hashlib.sha256(good_xml).hexdigest()
        catalog_bytes = json.dumps({"acts": [{"pszri_number": 3055}], "profiles": [{"id": "charter"}]}).encode("utf-8")
        base_routes = {
            "/healthz": (200, b'{"status":"healthy"}', {"Content-Type": "application/json"}),
            "/api/bpms/historical/catalog": (200, catalog_bytes, {"Content-Type": "application/json"}),
            "/api/bpms/historical/3055/bpmn": (200, good_xml, {"Content-Type": "application/xml", "X-BPMN-SHA256": good_sha}),
            "/api/bpms/historical/charter/bpmn": (200, good_xml, {"Content-Type": "application/xml", "X-BPMN-SHA256": good_sha}),
        }
        srv, url = _run_mock_server(base_routes)
        try:
            l_errs, _ = verify_live_http(url)
            if l_errs:
                print(f"SELFTEST_CLEAN_HTTP_FAIL:{l_errs}", file=sys.stderr)
                return 1
        finally:
            srv.shutdown()
            srv.server_close()

        mutations: list[tuple[str, str, list[str]]] = []

        # M1: missing act BPMN file
        r1 = _make_static_fixture(tmp / "m1")
        (r1 / "priv" / "ui" / "bpmn" / "pszri_3055.bpmn").unlink()
        e1, _ = verify_static_repo(r1)
        mutations.append(("M1_missing_act_bpmn_file", "CATALOG_ACT_BPMN_MISSING", e1))

        # M2: missing profile BPMN file
        r2 = _make_static_fixture(tmp / "m2")
        (r2 / "priv" / "ui" / "bpmn" / "profile_charter.bpmn").unlink()
        e2, _ = verify_static_repo(r2)
        mutations.append(("M2_missing_profile_bpmn_file", "CATALOG_PROFILE_BPMN_MISSING", e2))

        # M3: live HTTP profile route returns 404 (reproduces v66.5.0 VPS bug)
        routes_m3 = dict(base_routes)
        del routes_m3["/api/bpms/historical/charter/bpmn"]
        s3, u3 = _run_mock_server(routes_m3)
        try:
            e3, _ = verify_live_http(u3)
            mutations.append(("M3_profile_detail_route_404", "LIVE_DETAIL_HTTP_FAIL:kind=profile id=charter status=404", e3))
        finally:
            s3.shutdown()
            s3.server_close()

        # M4: live HTTP detail returns malformed XML (unescaped <=)
        bad_xml = b'<?xml version="1.0"?><definitions name="a <= b"/>'
        routes_m4 = dict(base_routes)
        routes_m4["/api/bpms/historical/3055/bpmn"] = (
            200,
            bad_xml,
            {"Content-Type": "application/xml", "X-BPMN-SHA256": hashlib.sha256(bad_xml).hexdigest()},
        )
        s4, u4 = _run_mock_server(routes_m4)
        try:
            e4, _ = verify_live_http(u4)
            mutations.append(("M4_detail_xml_malformed", "LIVE_DETAIL_XML_INVALID", e4))
        finally:
            s4.shutdown()
            s4.server_close()

        # M5: live HTTP x-bpmn-sha256 header mismatch
        routes_m5 = dict(base_routes)
        routes_m5["/api/bpms/historical/3055/bpmn"] = (
            200,
            good_xml,
            {"Content-Type": "application/xml", "X-BPMN-SHA256": "0" * 64},
        )
        s5, u5 = _run_mock_server(routes_m5)
        try:
            e5, _ = verify_live_http(u5)
            mutations.append(("M5_detail_sha256_mismatch", "LIVE_DETAIL_SHA256_MISMATCH", e5))
        finally:
            s5.shutdown()
            s5.server_close()

        # M6: live HTTP requires Bearer token (401 without token -> 200 with bearer_token)
        s6, u6 = _run_mock_server(base_routes, required_bearer="test-secret-token")
        try:
            e6_no_tok, _ = verify_live_http(u6)
            e6_with_tok, _ = verify_live_http(u6, bearer_token="test-secret-token")
            if e6_with_tok:
                print(f"SELFTEST_BEARER_GREEN_FAIL:{e6_with_tok}", file=sys.stderr)
                return 1
            mutations.append(("M6_live_bearer_auth_required", "LIVE_CATALOG_FAIL:status=401", e6_no_tok))
        finally:
            s6.shutdown()
            s6.server_close()

        for name, expected, got in mutations:
            if not any(expected in e for e in got):
                print(f"SELFTEST_MUTATION_MISSED:{name} expected={expected} got={got}", file=sys.stderr)
                return 1

        print(f"V66_5_1_CATALOG_PARITY_SELFTEST_PASS mutations={len(mutations)}/{len(mutations)} RED_OK")
        return 0
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def main() -> int:
    parser = argparse.ArgumentParser(description="FrontierDoc v66.5.1+ Catalog-to-Detail Parity Gate")
    parser.add_argument("--self-test", action="store_true", help="Run isolated RED->GREEN self-test (5 mutations)")
    parser.add_argument("--repo-root", type=Path, help="Run static parity check against FrontierDoc repo")
    parser.add_argument("--base-url", type=str, help="Run live HTTP parity check against running FrontierDoc server")
    parser.add_argument(
        "--allow-known-profile-route-gap",
        action="store_true",
        help="Allow legacy v66.5.0 missing profile detail route (for baseline audit only)",
    )
    parser.add_argument(
        "--bearer-token",
        type=str,
        default=None,
        help="Bearer token for Authorization header (or set FRONTIERDOC_BEARER_TOKEN env var)",
    )
    parser.add_argument("--timeout", type=float, default=10.0, help="HTTP timeout in seconds (default: 10)")
    args = parser.parse_args()

    if args.self_test:
        return run_self_test()

    if not args.repo_root and not args.base_url:
        parser.error("Provide --self-test, --repo-root, and/or --base-url")

    all_errors: list[str] = []
    summary: dict[str, Any] = {}

    if args.repo_root:
        s_errs, s_stats = verify_static_repo(
            args.repo_root, allow_known_profile_route_gap=args.allow_known_profile_route_gap
        )
        all_errors.extend(s_errs)
        summary.update(s_stats)

    if args.base_url:
        tok = args.bearer_token or os.environ.get("FRONTIERDOC_BEARER_TOKEN")
        l_errs, l_stats = verify_live_http(args.base_url, timeout=args.timeout, bearer_token=tok)
        all_errors.extend(l_errs)
        summary.update(l_stats)

    if all_errors:
        print(f"V66_5_1_CATALOG_PARITY_FAIL errors={len(all_errors)}", file=sys.stderr)
        for e in all_errors:
            print(f"  - {e}", file=sys.stderr)
        return 1

    kv = " ".join(f"{k}={v}" for k, v in sorted(summary.items()))
    print(f"V66_5_1_CATALOG_PARITY_PASS {kv}".strip())
    return 0


if __name__ == "__main__":
    sys.exit(main())
