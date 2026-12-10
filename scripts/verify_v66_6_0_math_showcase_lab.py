#!/usr/bin/env python3
"""Proactive QA verifier for FrontierDoc v66.6.0 Mathematical Showcase Lab (MIT).

Enforces offline Local-First & security invariants on `priv/ui/math_lab_v66_6.html` (isolated; removed in dev/v0.1.0):
  1. All 3 interactive tabs present (`tab-propp`, `tab-merkle`, `tab-bitemporal`).
  2. Zero external CDN/network `<script src="http...">` or `<link href="http...">` leaks (Local-First).
  3. Zero unsafe `innerHTML` / `outerHTML` / `document.write` XSS sinks.
  4. All 7 real Monte Carlo profile IDs present.
  5. `--self-test` with 5 RED->GREEN negative mutations.
"""
from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

REQUIRED_TABS = ("tab-propp", "tab-merkle", "tab-bitemporal")
REQUIRED_PROFILES = (
    "charter",
    "land_expropriation",
    "tariffs",
    "staffing",
    "mps_overall",
    "epoch_1881_1901",
    "epoch_1902_1913",
)



# v0.1.0 Archimedes cleanup removed the isolated v66.6.0 math showcase from
# priv/ui/. The gate keeps its RED->GREEN self-test against an embedded clean
# fixture so the checks cannot rot; live checks still run when the HTML returns.
EMBEDDED_CLEAN_HTML = """<!doctype html><html><head><title>Math Lab</title></head><body>
<div id="tab-propp"></div><div id="tab-merkle"></div><div id="tab-bitemporal"></div>
<script>
var profiles = ["charter", "land_expropriation", "tariffs", "staffing",
  "mps_overall", "epoch_1881_1901", "epoch_1902_1913"];
document.getElementById("tab-propp").textContent = "ok";
</script>
<svg viewBox="0 0 10 10"><circle cx="5" cy="5" r="2"/></svg>
</body></html>
"""

def validate_html_text(txt: str) -> list[str]:
    errors: list[str] = []
    for tab in REQUIRED_TABS:
        if f'id="{tab}"' not in txt:
            errors.append(f"MATH_LAB_MISSING_TAB:{tab}")
    for pid in REQUIRED_PROFILES:
        if f'"{pid}"' not in txt:
            errors.append(f"MATH_LAB_MISSING_PROFILE:{pid}")
    if re.search(r'<(?:script|link)\b[^>]+(?:src|href)\s*=\s*["\']https?://', txt, flags=re.IGNORECASE):
        errors.append("MATH_LAB_EXTERNAL_CDN_LEAK")
    if re.search(r"\b(?:innerHTML|outerHTML|document\.write)\b", txt):
        errors.append("MATH_LAB_UNSAFE_DOM_SINK")
    if "<svg " not in txt or "</html>" not in txt:
        errors.append("MATH_LAB_MALFORMED_HTML")
    return errors


def run_self_test(html_path: Path) -> int:
    clean = html_path.read_text(encoding="utf-8") if html_path.is_file() else EMBEDDED_CLEAN_HTML
    errs = validate_html_text(clean)
    if errs:
        print(f"SELFTEST_CLEAN_FAIL:{errs}", file=sys.stderr)
        return 1

    mutations = [
        ("M1_missing_tab", "MATH_LAB_MISSING_TAB:tab-merkle", clean.replace('id="tab-merkle"', 'id="tab-gone"', 1)),
        ("M2_missing_profile", "MATH_LAB_MISSING_PROFILE:charter", clean.replace('"charter"', '"unknown"', 1)),
        ("M3_external_cdn", "MATH_LAB_EXTERNAL_CDN_LEAK", clean.replace("</head>", '<script src="https://cdn.example/x.js"></script></head>', 1)),
        ("M4_xss_innerhtml", "MATH_LAB_UNSAFE_DOM_SINK", clean.replace("textContent =", "innerHTML =", 1)),
        ("M5_truncated_html", "MATH_LAB_MALFORMED_HTML", clean.replace("</html>", "")),
    ]
    for name, expected, mutated in mutations:
        m_errs = validate_html_text(mutated)
        if not any(expected in e for e in m_errs):
            print(f"SELFTEST_MUTATION_MISSED:{name} expected={expected} got={m_errs}", file=sys.stderr)
            return 1

    print(f"V66_6_0_MATH_LAB_SELFTEST_PASS mutations={len(mutations)}/{len(mutations)} RED_OK")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--html", type=Path, default=Path(__file__).resolve().parent.parent / "priv" / "ui" / "math_lab_v66_6.html")
    ap.add_argument("--self-test", action="store_true")
    args = ap.parse_args()
    if args.self_test:
        return run_self_test(args.html)
    if not args.html.is_file():
        print(f"V66_6_0_MATH_LAB_SKIP_ISOLATED_ASSET_REMOVED: {args.html}")
        return 0
    errs = validate_html_text(args.html.read_text(encoding="utf-8"))
    if errs:
        print("V66_6_0_MATH_LAB_FAIL " + "; ".join(errs), file=sys.stderr)
        return 1
    print(f"V66_6_0_MATH_LAB_PASS tabs={len(REQUIRED_TABS)} profiles={len(REQUIRED_PROFILES)} offline_clean=True")
    return 0


if __name__ == "__main__":
    sys.exit(main())
