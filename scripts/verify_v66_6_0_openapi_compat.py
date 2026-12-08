#!/usr/bin/env python3
"""OpenAPI 3.1 Breaking-Change Compatibility Gate for FrontierDoc (v66.6.0, Clean-Room MIT).

Compares current `/openapi.json` (extracted statically from `lib/frontier_doc/web/router.ex`,
loaded from a JSON file, or fetched live over HTTP) against a frozen baseline release snapshot
(`contracts/openapi_baseline_v66_5_0.json`) and blocks breaking API changes fail-closed:

  - OPENAPI_MAJOR_DOWNGRADE                 — OpenAPI version missing or downgraded
  - OPENAPI_PATH_REMOVED                    — route present in baseline was deleted
  - OPENAPI_METHOD_REMOVED                  — HTTP method on an existing route was deleted
  - OPENAPI_RESPONSE_CODE_REMOVED           — documented response status code (e.g. 200) removed
  - OPENAPI_REQUIRED_FIELD_ADDED            — new required request field added (breaks clients)
  - OPENAPI_RESPONSE_REQUIRED_FIELD_REMOVED — required response/component field removed
  - OPENAPI_FIELD_TYPE_CHANGED              — incompatible schema field type change
  - OPENAPI_ENUM_VALUE_REMOVED              — allowed enum value removed

Additive changes (new paths, new methods, new optional fields, new enum values) are allowed.

Usage:
    python3 scripts/verify_v66_6_0_openapi_compat.py --self-test
    python3 scripts/verify_v66_6_0_openapi_compat.py --repo-root . --baseline contracts/openapi_baseline_v66_5_0.json
    python3 scripts/verify_v66_6_0_openapi_compat.py --base-url https://62-113-108-70.sslip.io --baseline contracts/openapi_baseline_v66_5_0.json
"""
from __future__ import annotations

import argparse
import copy
import json
import os
import re
import sys
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any

HTTP_METHODS = ("get", "post", "put", "patch", "delete", "head", "options")


def extract_openapi_from_router_ex(router_path: Path, version_override: str | None = None) -> dict[str, Any]:
    """Deterministically parse the `get \"/openapi.json\" do ... end` Elixir map literal."""
    txt = router_path.read_text(encoding="utf-8")
    lines = txt.splitlines()
    start = None
    for idx, line in enumerate(lines):
        if re.search(r'^\s*get\s+"/openapi\.json"\s+do\s*$', line):
            start = idx
            break
    if start is None:
        raise ValueError(f"OPENAPI_ROUTE_NOT_FOUND:{router_path}")

    end = None
    for idx in range(start + 1, len(lines)):
        if lines[idx].strip() == "end":
            end = idx
            break
    if end is None:
        raise ValueError(f"OPENAPI_ROUTE_UNTERMINATED:{router_path}")

    block = "\n".join(lines[start + 1 : end])
    m = re.search(r"schema\s*=\s*(%\{.*\})\s*json_resp\(", block, flags=re.DOTALL)
    if not m:
        raise ValueError("OPENAPI_SCHEMA_LITERAL_NOT_FOUND")
    ex_map = m.group(1)

    ver = version_override or "0.0.0"
    ver_file = router_path.parents[3] / "VERSION"
    if version_override is None and ver_file.is_file():
        ver = ver_file.read_text(encoding="utf-8").strip()

    # Strip Elixir line comments outside strings
    cleaned_lines = []
    for raw_line in ex_map.splitlines():
        if raw_line.lstrip().startswith("#"):
            continue
        cleaned_lines.append(raw_line)
    s = "\n".join(cleaned_lines)

    # Convert Elixir map literal syntax to strict JSON:
    # 1. `%{` -> `{`
    s = s.replace("%{", "{")
    # 2. `@version` -> `"<ver>"`
    s = re.sub(r"@version\b", json.dumps(ver), s)
    # 3. `"key" =>` -> `"key":`
    s = re.sub(r'"([^"\\]*(?:\\.[^"\\]*)*)"\s*=>', r'"\1":', s)
    # 4. bare keyword keys `key:` (at start of line or after `{` or `,`) -> `"key":`
    s = re.sub(r'([{,\n]\s*)([a-zA-Z_][a-zA-Z0-9_]*)\s*:(?!:)', r'\1"\2":', s)
    # 5. remove trailing commas before `}` or `]`
    s = re.sub(r",(\s*[}\]])", r"\1", s)

    return json.loads(s)


def _compare_schemas(
    base_schema: Any,
    curr_schema: Any,
    context: str,
    direction: str,
    errors: list[str],
) -> None:
    """Compare two JSON Schema objects (`direction` is 'request' or 'response')."""
    if not isinstance(base_schema, dict) or not isinstance(curr_schema, dict):
        return

    b_type = base_schema.get("type")
    c_type = curr_schema.get("type")
    if b_type is not None and c_type is not None and b_type != c_type:
        errors.append(f"OPENAPI_FIELD_TYPE_CHANGED:{context}:{b_type}->{c_type}")

    b_enum = base_schema.get("enum")
    c_enum = curr_schema.get("enum")
    if isinstance(b_enum, list) and isinstance(c_enum, list):
        for val in b_enum:
            if val not in c_enum:
                errors.append(f"OPENAPI_ENUM_VALUE_REMOVED:{context}:{val}")

    b_req = set(base_schema.get("required") or [])
    c_req = set(curr_schema.get("required") or [])
    if direction == "request":
        for added in sorted(c_req - b_req):
            errors.append(f"OPENAPI_REQUIRED_FIELD_ADDED:{context}:{added}")
    else:
        for removed in sorted(b_req - c_req):
            errors.append(f"OPENAPI_RESPONSE_REQUIRED_FIELD_REMOVED:{context}:{removed}")

    b_props = base_schema.get("properties") or {}
    c_props = curr_schema.get("properties") or {}
    if isinstance(b_props, dict) and isinstance(c_props, dict):
        for prop, b_sub in sorted(b_props.items()):
            if prop not in c_props:
                if direction == "response" and prop in b_req:
                    errors.append(f"OPENAPI_RESPONSE_REQUIRED_FIELD_REMOVED:{context}.{prop}")
                continue
            _compare_schemas(b_sub, c_props[prop], f"{context}.{prop}", direction, errors)


def compare_openapi_specs(baseline: dict[str, Any], current: dict[str, Any]) -> tuple[list[str], dict[str, Any]]:
    errors: list[str] = []

    b_ver = str(baseline.get("openapi", ""))
    c_ver = str(current.get("openapi", ""))
    if not c_ver.startswith("3."):
        errors.append(f"OPENAPI_MAJOR_DOWNGRADE:baseline={b_ver} current={c_ver}")

    b_paths = baseline.get("paths") or {}
    c_paths = current.get("paths") or {}
    if not isinstance(b_paths, dict) or not isinstance(c_paths, dict):
        return ["OPENAPI_INVALID_PATHS"], {}

    checked_ops = 0
    for path, b_item in sorted(b_paths.items()):
        if path not in c_paths:
            errors.append(f"OPENAPI_PATH_REMOVED:{path}")
            continue
        c_item = c_paths[path]
        if not isinstance(b_item, dict) or not isinstance(c_item, dict):
            continue

        for method in HTTP_METHODS:
            if method not in b_item:
                continue
            checked_ops += 1
            if method not in c_item:
                errors.append(f"OPENAPI_METHOD_REMOVED:{method.upper()} {path}")
                continue

            b_op = b_item[method] or {}
            c_op = c_item[method] or {}

            # Check requestBody schemas
            b_rb = (b_op.get("requestBody") or {}).get("content") or {}
            c_rb = (c_op.get("requestBody") or {}).get("content") or {}
            for mime, b_media in sorted(b_rb.items()):
                if mime in c_rb:
                    _compare_schemas(
                        (b_media or {}).get("schema"),
                        (c_rb[mime] or {}).get("schema"),
                        f"{method.upper()} {path} requestBody[{mime}]",
                        "request",
                        errors,
                    )

            # Check responses
            b_resps = b_op.get("responses") or {}
            c_resps = c_op.get("responses") or {}
            for code, b_r in sorted(b_resps.items()):
                if str(code) not in c_resps:
                    errors.append(f"OPENAPI_RESPONSE_CODE_REMOVED:{method.upper()} {path} status={code}")
                    continue
                c_r = c_resps[str(code)] or {}
                b_rc = (b_r or {}).get("content") or {}
                c_rc = (c_r or {}).get("content") or {}
                for mime, b_media in sorted(b_rc.items()):
                    if mime in c_rc:
                        _compare_schemas(
                            (b_media or {}).get("schema"),
                            (c_rc[mime] or {}).get("schema"),
                            f"{method.upper()} {path} response[{code}][{mime}]",
                            "response",
                            errors,
                        )

    # Check shared components.schemas (response-compatible contract)
    b_schemas = (baseline.get("components") or {}).get("schemas") or {}
    c_schemas = (current.get("components") or {}).get("schemas") or {}
    for sname, b_sc in sorted(b_schemas.items()):
        if sname not in c_schemas:
            errors.append(f"OPENAPI_COMPONENT_SCHEMA_REMOVED:{sname}")
        else:
            _compare_schemas(b_sc, c_schemas[sname], f"components.schemas.{sname}", "response", errors)

    stats = {
        "baseline_paths": len(b_paths),
        "current_paths": len(c_paths),
        "added_paths": len(set(c_paths) - set(b_paths)),
        "checked_ops": checked_ops,
    }
    return errors, stats


def fetch_live_openapi(base_url: str, bearer_token: str | None = None, timeout: float = 10.0) -> dict[str, Any]:
    url = base_url.rstrip("/") + "/openapi.json"
    headers = {"Accept": "application/json"}
    if bearer_token:
        headers["Authorization"] = f"Bearer {bearer_token}"
    req = urllib.request.Request(url, headers=headers)
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        if resp.status != 200:
            raise ValueError(f"OPENAPI_HTTP_STATUS:{resp.status}")
        return json.loads(resp.read().decode("utf-8"))


def run_self_test() -> int:
    baseline = {
        "openapi": "3.1.0",
        "info": {"title": "FrontierDoc", "version": "66.5.0"},
        "paths": {
            "/healthz": {"get": {"responses": {"200": {"description": "OK"}}}},
            "/api/meetings/preflight": {
                "get": {"responses": {"200": {"description": "OK"}}},
                "post": {
                    "requestBody": {
                        "content": {
                            "application/json": {
                                "schema": {
                                    "type": "object",
                                    "required": ["meeting_id"],
                                    "properties": {
                                        "meeting_id": {"type": "string"},
                                        "duration_minutes": {"type": "integer"},
                                    },
                                }
                            }
                        }
                    },
                    "responses": {
                        "200": {
                            "description": "OK",
                            "content": {
                                "application/json": {
                                    "schema": {
                                        "type": "object",
                                        "required": ["call_needed", "reason_codes"],
                                        "properties": {
                                            "call_needed": {"type": "boolean"},
                                            "reason_codes": {"type": "array"},
                                        },
                                    }
                                }
                            },
                        }
                    },
                },
            },
        },
    }

    # Positive additive check: new path + new optional request field + new response field must PASS
    additive = copy.deepcopy(baseline)
    additive["paths"]["/api/v66_6/propp"] = {"get": {"responses": {"200": {"description": "OK"}}}}
    additive["paths"]["/api/meetings/preflight"]["post"]["requestBody"]["content"]["application/json"]["schema"]["properties"]["notes"] = {"type": "string"}
    add_errs, _ = compare_openapi_specs(baseline, additive)
    if add_errs:
        print(f"SELFTEST_ADDITIVE_FAIL:{add_errs}", file=sys.stderr)
        return 1

    mutations: list[tuple[str, str, dict[str, Any]]] = []

    # M1: removed path
    m1 = copy.deepcopy(baseline)
    del m1["paths"]["/healthz"]
    mutations.append(("M1_removed_path", "OPENAPI_PATH_REMOVED:/healthz", m1))

    # M2: removed HTTP method
    m2 = copy.deepcopy(baseline)
    del m2["paths"]["/api/meetings/preflight"]["post"]
    mutations.append(("M2_removed_method", "OPENAPI_METHOD_REMOVED:POST /api/meetings/preflight", m2))

    # M3: removed 200 response
    m3 = copy.deepcopy(baseline)
    del m3["paths"]["/healthz"]["get"]["responses"]["200"]
    mutations.append(("M3_removed_200_response", "OPENAPI_RESPONSE_CODE_REMOVED:GET /healthz status=200", m3))

    # M4: new required request field
    m4 = copy.deepcopy(baseline)
    m4["paths"]["/api/meetings/preflight"]["post"]["requestBody"]["content"]["application/json"]["schema"]["required"].append("duration_minutes")
    mutations.append(("M4_new_required_request_field", "OPENAPI_REQUIRED_FIELD_ADDED", m4))

    # M5: removed required response field
    m5 = copy.deepcopy(baseline)
    m5["paths"]["/api/meetings/preflight"]["post"]["responses"]["200"]["content"]["application/json"]["schema"]["required"].remove("call_needed")
    mutations.append(("M5_removed_required_response_field", "OPENAPI_RESPONSE_REQUIRED_FIELD_REMOVED", m5))

    # M6: incompatible field type change (integer -> string)
    m6 = copy.deepcopy(baseline)
    m6["paths"]["/api/meetings/preflight"]["post"]["requestBody"]["content"]["application/json"]["schema"]["properties"]["duration_minutes"]["type"] = "string"
    mutations.append(("M6_incompatible_type_change", "OPENAPI_FIELD_TYPE_CHANGED", m6))

    for name, expected, mutated in mutations:
        errs, _ = compare_openapi_specs(baseline, mutated)
        if not any(expected in e for e in errs):
            print(f"SELFTEST_MUTATION_MISSED:{name} expected={expected} got={errs}", file=sys.stderr)
            return 1

    print(f"V66_6_0_OPENAPI_COMPAT_SELFTEST_PASS additive=OK mutations={len(mutations)}/{len(mutations)} RED_OK")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="FrontierDoc v66.6.0 OpenAPI Breaking-Change Compatibility Gate")
    parser.add_argument("--self-test", action="store_true", help="Run isolated RED->GREEN self-test (6 mutations)")
    parser.add_argument("--baseline", type=Path, help="Path to baseline OpenAPI JSON snapshot")
    parser.add_argument("--current", type=Path, help="Path to current OpenAPI JSON file")
    parser.add_argument("--repo-root", type=Path, help="Extract current OpenAPI statically from lib/frontier_doc/web/router.ex")
    parser.add_argument("--base-url", type=str, help="Fetch live /openapi.json from running server")
    parser.add_argument("--bearer-token", type=str, default=None, help="Optional Bearer token (or FRONTIERDOC_BEARER_TOKEN)")
    parser.add_argument("--timeout", type=float, default=10.0, help="HTTP timeout in seconds")
    args = parser.parse_args()

    if args.self_test:
        return run_self_test()

    if not args.baseline:
        parser.error("--baseline is required unless --self-test is used")

    baseline = json.loads(args.baseline.read_text(encoding="utf-8"))

    if args.current:
        current = json.loads(args.current.read_text(encoding="utf-8"))
    elif args.repo_root:
        current = extract_openapi_from_router_ex(args.repo_root / "lib" / "frontier_doc" / "web" / "router.ex")
    elif args.base_url:
        tok = args.bearer_token or os.environ.get("FRONTIERDOC_BEARER_TOKEN")
        current = fetch_live_openapi(args.base_url, bearer_token=tok, timeout=args.timeout)
    else:
        parser.error("Provide one of --current, --repo-root, or --base-url")

    errors, stats = compare_openapi_specs(baseline, current)
    if errors:
        print(f"V66_6_0_OPENAPI_COMPAT_FAIL errors={len(errors)}", file=sys.stderr)
        for e in errors:
            print(f"  - {e}", file=sys.stderr)
        return 1

    kv = " ".join(f"{k}={v}" for k, v in sorted(stats.items()))
    print(f"V66_6_0_OPENAPI_COMPAT_PASS {kv}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
