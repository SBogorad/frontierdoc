#!/usr/bin/env python3
"""
FrontierDoc v66.6.0 — Semantic & Live Site Parity Gate (closes Oma Report #881).

Why this gate exists:
- Classic substring check (`version in text`) in `aegis_tamper_and_hygiene_gate.py`
  misses contradictory versions on `site/index.md` (e.g., line 8 says v66.5.1 while
  `## Статус` says v66.3.3, or v66.2.1 where line 8 said v66.0.3).
- It also never checks the actually published live site (`https://bogorad.gitverse.site/frontierdoc/`),
  which stayed frozen on v54.2.0 (`docs/site-v54.2.0-history`) across 12 releases.

Zero external dependencies (Python 3 stdlib only). Clean-Room MIT.
"""

from __future__ import annotations

import argparse
import html
import json
import re
import sys
import tempfile
import urllib.error
import urllib.request
from pathlib import Path

SEMVER_RE = re.compile(r"\b(?:v)?(\d+\.\d+\.\d+)\b")
BANNER_LINE_RE = re.compile(
    r"Актуальный\s+релиз\s*[:—-]\s*.*?(?:v?(\d+\.\d+\.\d+)|\{\{\s*site\.data\.release\.version\s*\}\})",
    re.IGNORECASE,
)
BRANCH_REF_RE = re.compile(
    r"release/(?:v?(\d+\.\d+\.\d+)|\{\{\s*site\.data\.release\.version\s*\}\})",
    re.IGNORECASE,
)
LIQUID_VERSION_TOKEN = "{{ site.data.release.version }}"
LIQUID_BRANCH_TOKEN = "{{ site.data.release.branch }}"


def strip_html_to_text(raw_html: str) -> str:
    no_script = re.sub(r"(?is)<(script|style)\b[^>]*>.*?</\1>", " ", raw_html)
    no_tags = re.sub(r"(?s)<[^>]+>", "\n", no_script)
    unescaped = html.unescape(no_tags)
    lines = [re.sub(r"[ \t]+", " ", ln).strip() for ln in unescaped.splitlines()]
    return "\n".join(ln for ln in lines if ln)


def read_ssot_release_yml(repo_root: Path) -> tuple[dict[str, str] | None, list[str]]:
    yml_path = repo_root / "site" / "_data" / "release.yml"
    if not yml_path.exists():
        return None, []
    data: dict[str, str] = {}
    for raw in yml_path.read_text(encoding="utf-8", errors="ignore").splitlines():
        line = raw.strip()
        if not line or line.startswith("#") or ":" not in line:
            continue
        k, v = line.split(":", 1)
        data[k.strip()] = v.strip().strip('"').strip("'")
    return data, []


def extract_markdown_section(text: str, heading_pattern: str) -> str | None:
    lines = text.splitlines()
    start_idx = None
    start_level = 2
    h_re = re.compile(rf"^(#{{1,6}})\s+{heading_pattern}\s*$", re.IGNORECASE)
    for idx, line in enumerate(lines):
        m = h_re.match(line.strip())
        if m:
            start_idx = idx + 1
            start_level = len(m.group(1))
            break
    if start_idx is None:
        return None
    collected = []
    for line in lines[start_idx:]:
        hm = re.match(r"^(#{1,6})\s+", line.strip())
        if hm and len(hm.group(1)) <= start_level:
            break
        collected.append(line)
    return "\n".join(collected)


def resolve_liquid(text: str, ssot: dict[str, str] | None, violations: list[str], rel_path: str) -> str:
    if "site.data.release." not in text:
        return text
    if ssot is None:
        violations.append(f"SITE_DATA_RELEASE_MISSING:{rel_path}")
        return text
    resolved = text
    ver = ssot.get("version", "")
    br = ssot.get("branch", "")
    resolved = re.sub(r"\{\{\s*site\.data\.release\.version\s*\}\}", ver, resolved)
    resolved = re.sub(r"\{\{\s*site\.data\.release\.branch\s*\}\}", br, resolved)
    return resolved


def check_repo_site_parity(
    repo_root: Path,
    expected_sha256: str | None = None,
    check_ci_wiring: bool = False,
) -> dict:
    violations: list[str] = []
    version_file = repo_root / "VERSION"
    if not version_file.exists():
        return {"status": "FAIL", "version": None, "violations": ["VERSION_FILE_MISSING"]}

    version = version_file.read_text(encoding="utf-8").strip()
    if not re.fullmatch(r"\d+\.\d+\.\d+", version):
        return {"status": "FAIL", "version": version, "violations": [f"VERSION_INVALID_SEMVER:{version}"]}

    ssot, ssot_err = read_ssot_release_yml(repo_root)
    violations.extend(ssot_err)
    if ssot is not None:
        if ssot.get("version") != version:
            violations.append(
                f"SITE_DATA_RELEASE_MISMATCH:expected={version}:actual={ssot.get('version')}"
            )
        expected_branch = f"release/v{version}"
        if ssot.get("branch") and ssot.get("branch") != expected_branch:
            violations.append(
                f"SITE_DATA_BRANCH_MISMATCH:expected={expected_branch}:actual={ssot.get('branch')}"
            )

    # 1. Semantic check on site/index.md
    index_path = repo_root / "site" / "index.md"
    index_banner_ver = None
    index_status_ver = None
    if not index_path.exists():
        violations.append("SITE_INDEX_MISSING:site/index.md")
    else:
        raw_index = index_path.read_text(encoding="utf-8", errors="ignore")
        resolved_index = resolve_liquid(raw_index, ssot, violations, "site/index.md")

        # 1a. Optional top banner ("Актуальный релиз: ...") — if present, MUST match VERSION and branch.
        for line in resolved_index.splitlines():
            if re.search(r"Актуальный\s+релиз", line, re.IGNORECASE):
                vm = SEMVER_RE.search(line)
                if not vm:
                    violations.append("SITE_INDEX_BANNER_VERSION_MISSING")
                else:
                    index_banner_ver = vm.group(1)
                    if index_banner_ver != version:
                        violations.append(
                            f"SITE_INDEX_BANNER_VERSION_MISMATCH:expected={version}:actual={index_banner_ver}"
                        )
                bm = re.search(r"release/v?(\d+\.\d+\.\d+)", line)
                if bm and bm.group(1) != version:
                    violations.append(
                        f"SITE_INDEX_BRANCH_MISMATCH:expected={version}:actual={bm.group(1)}"
                    )
                break

        # 1b. Mandatory `## Статус` section — FIRST version occurrence MUST match VERSION (Oma #881).
        status_sec = extract_markdown_section(resolved_index, r"Статус")
        if status_sec is None:
            violations.append("SITE_INDEX_STATUS_SECTION_MISSING")
        else:
            sm = SEMVER_RE.search(status_sec)
            if not sm:
                violations.append("SITE_INDEX_STATUS_VERSION_MISSING")
            else:
                index_status_ver = sm.group(1)
                if index_status_ver != version:
                    violations.append(
                        f"SITE_INDEX_STATUS_VERSION_MISMATCH:expected={version}:actual={index_status_ver}"
                    )

    # 2. Semantic check on site/releases.md
    releases_path = repo_root / "site" / "releases.md"
    releases_current_ver = None
    if not releases_path.exists():
        violations.append("SITE_RELEASES_MISSING:site/releases.md")
    else:
        raw_rel = releases_path.read_text(encoding="utf-8", errors="ignore")
        resolved_rel = resolve_liquid(raw_rel, ssot, violations, "site/releases.md")
        cur_sec = extract_markdown_section(resolved_rel, r"Текущий\s+релиз")
        if cur_sec is None:
            violations.append("SITE_RELEASES_CURRENT_SECTION_MISSING")
        else:
            # Restrict to content before first `### ` subsection (previous releases)
            current_block = re.split(r"(?m)^###\s+", cur_sec, maxsplit=1)[0]
            rm = SEMVER_RE.search(current_block)
            if not rm:
                violations.append("SITE_RELEASES_CURRENT_VERSION_MISSING")
            else:
                releases_current_ver = rm.group(1)
                if releases_current_ver != version:
                    violations.append(
                        f"SITE_RELEASES_CURRENT_MISMATCH:expected={version}:actual={releases_current_ver}"
                    )
            if expected_sha256:
                short_sha = expected_sha256.strip()[:12]
                if short_sha and short_sha not in current_block:
                    violations.append(f"SITE_RELEASES_SHA256_MISSING:{short_sha}")

    # 3. Optional CI dual-wiring check (Oma #881 P.S.)
    if check_ci_wiring:
        gate_name = "verify_v66_6_0_site_parity_semantic.py"
        for rel_ci in [".github/workflows/ci.yml", "scripts/deepseek_flash_build_verify.sh"]:
            p = repo_root / rel_ci
            if not p.exists():
                violations.append(f"CI_FILE_MISSING:{rel_ci}")
            elif gate_name not in p.read_text(encoding="utf-8", errors="ignore"):
                violations.append(f"CI_GATE_NOT_WIRED:{rel_ci}")

    return {
        "status": "FAIL" if violations else "PASS",
        "version": version,
        "index_banner_version": index_banner_ver,
        "index_status_version": index_status_ver,
        "releases_current_version": releases_current_ver,
        "ssot_enabled": ssot is not None,
        "violations": violations,
    }


def check_live_html_parity(raw_html: str, expected_version: str, source_label: str) -> dict:
    violations: list[str] = []
    text = strip_html_to_text(raw_html)
    found_claims: dict[str, str] = {}

    banner_m = re.search(r"Актуальный\s+релиз\s*[:—-][^\n]*?v?(\d+\.\d+\.\d+)", text, re.IGNORECASE)
    if banner_m:
        found_claims["banner"] = banner_m.group(1)
        if banner_m.group(1) != expected_version:
            violations.append(
                f"LIVE_SITE_BANNER_MISMATCH:expected={expected_version}:actual={banner_m.group(1)}"
            )

    status_m = re.search(r"Текущая\s+версия\s*[:—-][^\n]*?v?(\d+\.\d+\.\d+)", text, re.IGNORECASE)
    if status_m:
        found_claims["status_headline"] = status_m.group(1)
        if status_m.group(1) != expected_version:
            violations.append(
                f"LIVE_SITE_VERSION_MISMATCH:expected={expected_version}:actual={status_m.group(1)}"
            )
    else:
        # Fallback: locate 'Статус' heading line and inspect the first version after it
        sm = re.search(r"(?m)^Статус\s*$", text)
        if sm:
            after = text[sm.end():sm.end() + 400]
            vm = SEMVER_RE.search(after)
            if vm:
                found_claims["status_section"] = vm.group(1)
                if vm.group(1) != expected_version:
                    violations.append(
                        f"LIVE_SITE_VERSION_MISMATCH:expected={expected_version}:actual={vm.group(1)}"
                    )
            else:
                violations.append("LIVE_SITE_STATUS_VERSION_MISSING")
        else:
            violations.append("LIVE_SITE_STATUS_HEADLINE_MISSING")

    return {
        "status": "FAIL" if violations else "PASS",
        "source": source_label,
        "expected_version": expected_version,
        "found_claims": found_claims,
        "violations": violations,
    }


def fetch_live_html(url: str, timeout: float = 15.0) -> tuple[str | None, str | None]:
    req = urllib.request.Request(
        url,
        headers={"User-Agent": "FrontierDoc-SiteParityGate/1.0"},
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            if getattr(resp, "status", 200) != 200:
                return None, f"LIVE_SITE_HTTP_ERROR:{resp.status}"
            return resp.read().decode("utf-8", errors="replace"), None
    except (urllib.error.URLError, TimeoutError, OSError) as exc:
        return None, f"LIVE_SITE_FETCH_FAILED:{exc}"


def _write_fixture(
    root: Path,
    version: str,
    index_md: str,
    releases_md: str,
    release_yml: str | None = None,
) -> None:
    (root / "site").mkdir(parents=True, exist_ok=True)
    (root / "VERSION").write_text(version + "\n", encoding="utf-8")
    (root / "site" / "index.md").write_text(index_md, encoding="utf-8")
    (root / "site" / "releases.md").write_text(releases_md, encoding="utf-8")
    if release_yml is not None:
        (root / "site" / "_data").mkdir(parents=True, exist_ok=True)
        (root / "site" / "_data" / "release.yml").write_text(release_yml, encoding="utf-8")


def run_self_test() -> int:
    clean_releases = (
        "# Релизы\n\n## Текущий релиз\n\n"
        "**v66.6.0** — релиз v66.6.0.\n\n"
        "### v66.5.1 — предыдущий релиз\n\n**v66.5.1** — прежний.\n"
    )
    red_cases = []
    green_cases = []

    with tempfile.TemporaryDirectory(prefix="site_parity_selftest_") as td:
        base = Path(td)

        # M1: Exact Oma #881 reproduction (line 8 = 66.5.1, ## Статус = 66.3.3)
        d1 = base / "m1"
        _write_fixture(
            d1,
            "66.5.1",
            "# FrontierDoc\n\nАктуальный релиз: **v66.5.1** (ветка `release/v66.5.1`).\n\n"
            "## Статус\n\nТекущая версия — **v66.3.3** : устаревший текст.\n",
            "# Релизы\n\n## Текущий релиз\n\n**v66.5.1** — ок.\n",
        )
        r1 = check_repo_site_parity(d1)
        red_cases.append((
            "M1_OMA_881_SPLIT_VERSION",
            r1["status"] == "FAIL" and any("SITE_INDEX_STATUS_VERSION_MISMATCH" in v for v in r1["violations"]),
            r1["violations"],
        ))

        # M2: Reverse split (observed in v66.2.1: line 8 = 66.0.3, ## Статус = 66.2.1)
        d2 = base / "m2"
        _write_fixture(
            d2,
            "66.2.1",
            "# FrontierDoc\n\nАктуальный релиз: **v66.0.3** (ветка `release/v66.0.3`).\n\n"
            "## Статус\n\nТекущая версия — **v66.2.1** : ок.\n",
            "# Релизы\n\n## Текущий релиз\n\n**v66.2.1** — ок.\n",
        )
        r2 = check_repo_site_parity(d2)
        red_cases.append((
            "M2_REVERSE_SPLIT_V66_2_1",
            r2["status"] == "FAIL" and any("SITE_INDEX_BANNER_VERSION_MISMATCH" in v for v in r2["violations"]),
            r2["violations"],
        ))

        # M3: Branch tag drift in banner
        d3 = base / "m3"
        _write_fixture(
            d3,
            "66.6.0",
            "# FrontierDoc\n\nАктуальный релиз: **v66.6.0** (ветка `release/v66.5.1`).\n\n"
            "## Статус\n\nТекущая версия — **v66.6.0** : ок.\n",
            clean_releases,
        )
        r3 = check_repo_site_parity(d3)
        red_cases.append((
            "M3_BRANCH_TAG_DRIFT",
            r3["status"] == "FAIL" and any("SITE_INDEX_BRANCH_MISMATCH" in v for v in r3["violations"]),
            r3["violations"],
        ))

        # M4: releases.md mentions 66.6.0 in footer, but `## Текущий релиз` starts with 66.5.1
        d4 = base / "m4"
        _write_fixture(
            d4,
            "66.6.0",
            "# FrontierDoc\n\n## Статус\n\nТекущая версия — **v66.6.0** : ок.\n",
            "# Релизы\n\n## Текущий релиз\n\n**v66.5.1** — старый заголовок.\n\n"
            "### v66.5.0\n\nЗаметка: план на v66.6.0.\n",
        )
        r4 = check_repo_site_parity(d4)
        red_cases.append((
            "M4_RELEASES_STALE_HEADLINE",
            r4["status"] == "FAIL" and any("SITE_RELEASES_CURRENT_MISMATCH" in v for v in r4["violations"]),
            r4["violations"],
        ))

        # M5: Live site frozen on v54.2.0 (exact Oma #881 live HTML failure)
        live_html_stale = (
            "<html><body><h1>FrontierDoc</h1><h2>Статус</h2>"
            "<p>Текущая версия — <strong>v54.2.0</strong>: накопленная офлайн-очередь.</p>"
            "</body></html>"
        )
        r5 = check_live_html_parity(live_html_stale, "66.6.0", "fixture:v54.2.0")
        red_cases.append((
            "M5_LIVE_SITE_STALE_V54_2_0",
            r5["status"] == "FAIL" and any("LIVE_SITE_VERSION_MISMATCH" in v for v in r5["violations"]),
            r5["violations"],
        ))

        # M6: Jekyll SSOT _data/release.yml drift
        d6 = base / "m6"
        _write_fixture(
            d6,
            "66.6.0",
            "# FrontierDoc\n\nАктуальный релиз: **v{{ site.data.release.version }}**.\n\n"
            "## Статус\n\nТекущая версия — **v{{ site.data.release.version }}**.\n",
            "# Релизы\n\n## Текущий релиз\n\n**v{{ site.data.release.version }}**.\n",
            release_yml="version: 66.5.1\nbranch: release/v66.5.1\n",
        )
        r6 = check_repo_site_parity(d6)
        red_cases.append((
            "M6_SSOT_DATA_YML_DRIFT",
            r6["status"] == "FAIL" and any("SITE_DATA_RELEASE_MISMATCH" in v for v in r6["violations"]),
            r6["violations"],
        ))

        # G1: Single-place clean pass (Oma Rec #2: no duplicate banner line, only ## Статус) + live match
        d7 = base / "g1"
        _write_fixture(
            d7,
            "66.6.0",
            "# FrontierDoc\n\n## Статус\n\nТекущая версия — **v66.6.0** : все инварианты зелёные.\n",
            clean_releases,
        )
        r7 = check_repo_site_parity(d7)
        live_html_ok = (
            "<html><body><h1>FrontierDoc</h1><h2>Статус</h2>"
            "<p>Текущая версия — <strong>v66.6.0</strong>.</p></body></html>"
        )
        r7_live = check_live_html_parity(live_html_ok, "66.6.0", "fixture:v66.6.0")
        green_cases.append((
            "G1_SINGLE_PLACE_AND_LIVE_PASS",
            r7["status"] == "PASS" and r7_live["status"] == "PASS",
            r7["violations"] + r7_live["violations"],
        ))

        # G2: Jekyll SSOT Liquid pass
        d8 = base / "g2"
        _write_fixture(
            d8,
            "66.6.0",
            "# FrontierDoc\n\nАктуальный релиз: **v{{ site.data.release.version }}** "
            "(ветка `{{ site.data.release.branch }}`).\n\n"
            "## Статус\n\nТекущая версия — **v{{ site.data.release.version }}**.\n",
            "# Релизы\n\n## Текущий релиз\n\n**v{{ site.data.release.version }}**.\n",
            release_yml="version: 66.6.0\nbranch: release/v66.6.0\n",
        )
        r8 = check_repo_site_parity(d8)
        green_cases.append((
            "G2_LIQUID_SSOT_PASS",
            r8["status"] == "PASS",
            r8["violations"],
        ))

    red_ok = sum(1 for _, ok, _ in red_cases if ok)
    green_ok = sum(1 for _, ok, _ in green_cases if ok)
    for name, ok, detail in red_cases:
        print(f"  [{'RED_OK' if ok else 'RED_FAIL'}] {name} -> {detail}")
    for name, ok, detail in green_cases:
        print(f"  [{'GREEN_OK' if ok else 'GREEN_FAIL'}] {name} -> {detail}")

    if red_ok == len(red_cases) and green_ok == len(green_cases):
        print(f"V66_6_0_SITE_PARITY_SELFTEST_PASS red={red_ok}/{len(red_cases)} green={green_ok}/{len(green_cases)}")
        return 0
    print(f"V66_6_0_SITE_PARITY_SELFTEST_FAIL red={red_ok}/{len(red_cases)} green={green_ok}/{len(green_cases)}")
    return 1


def main() -> int:
    parser = argparse.ArgumentParser(
        description="FrontierDoc v66.6.0 Semantic & Live Site Parity Gate (Oma #881)"
    )
    parser.add_argument("--self-test", action="store_true", help="Run built-in RED->GREEN mutation suite")
    parser.add_argument("--repo-root", default=".", help="Repository root containing VERSION and site/")
    parser.add_argument("--expected-zip-sha256", default=None, help="Optional release ZIP SHA-256 to verify in site/releases.md")
    parser.add_argument("--live-url", default=None, help="Live published site URL (e.g. https://bogorad.gitverse.site/frontierdoc/)")
    parser.add_argument("--live-html-file", default=None, help="Local HTML snapshot of published site (offline check)")
    parser.add_argument("--check-ci-wiring", action="store_true", help="Require wiring in both ci.yml and deepseek_flash_build_verify.sh")
    parser.add_argument("--json-out", default=None, help="Optional path to write JSON report")
    args = parser.parse_args()

    if args.self_test:
        return run_self_test()

    repo_root = Path(args.repo_root).resolve()
    repo_res = check_repo_site_parity(
        repo_root,
        expected_sha256=args.expected_zip_sha256,
        check_ci_wiring=args.check_ci_wiring,
    )

    live_res = None
    expected_ver = repo_res.get("version")
    if args.live_html_file and expected_ver:
        raw = Path(args.live_html_file).read_text(encoding="utf-8", errors="replace")
        live_res = check_live_html_parity(raw, expected_ver, args.live_html_file)
    elif args.live_url and expected_ver:
        raw, err = fetch_live_html(args.live_url)
        if err or raw is None:
            live_res = {
                "status": "FAIL",
                "source": args.live_url,
                "expected_version": expected_ver,
                "violations": [err or "LIVE_SITE_EMPTY"],
            }
        else:
            live_res = check_live_html_parity(raw, expected_ver, args.live_url)

    all_violations = list(repo_res["violations"])
    if live_res:
        all_violations.extend(live_res["violations"])

    report = {
        "status": "FAIL" if all_violations else "PASS",
        "repo": repo_res,
        "live": live_res,
        "violations": all_violations,
    }
    if args.json_out:
        Path(args.json_out).write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    if all_violations:
        print(f"V66_6_0_SITE_PARITY_FAIL version={expected_ver} errors={len(all_violations)}")
        for v in all_violations:
            print(f"  - {v}")
        return 1

    live_tag = "live=PASS" if live_res else "live=SKIPPED_LOCAL_MODE"
    print(f"V66_6_0_SITE_PARITY_PASS version={expected_ver} {live_tag}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
