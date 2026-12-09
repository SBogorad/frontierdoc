#!/usr/bin/env python3
"""Historical 1885 Corpus Purity Gate for FrontierDoc (dev/v0.1.0, 0 edits in src/, MIT).

Checks all 241 acts in `priv/historical_1885/` (or explicit `--corpus-path`) for:
  P1. Exact 241 unique PSZRI-III 1885 acts (range 2661..3435, zero duplicates).
  P2. Zero `purity_only_v1` markers across acts and `priv/historical_1885/` assets.
  P3. Zero `no_DO` markers across acts and `priv/historical_1885/` assets.
  P4. Zero obvious OCR garble in display text (digit-glued Cyrillic, mixed Latin/Cyrillic
      homoglyph words, replacement chars, and known 1885 PSZRI OCR garble patterns).
  P5. Zero false "Полный текст" badges on `excerpt_only` acts (incl. PSZRI #3055 when < 2000 chars).

Stdlib only, `python3 -O` safe (no `assert` used for validation).
"""
from __future__ import annotations

import argparse
import json
import re
import sys
import tempfile
from pathlib import Path
from typing import Any

EXPECTED_ACT_COUNT = 241
PSZRI_MIN = 2650
PSZRI_MAX = 3435

FORBIDDEN_PURITY_RE = re.compile(r"purity_only_v1", re.IGNORECASE)
FORBIDDEN_NO_DO_RE = re.compile(r"\bno_DO\b|no_DO", re.UNICODE)

# Digits glued inside Cyrillic words (excluding valid forms like 1885г, 1-й, 2-го, №3055)
OCR_DIGIT_IN_CYR_RE = re.compile(
    r"(?:[А-Яа-яЁё]{2,}[0-9]+[А-Яа-яЁё]*|[0-9]+[А-Яа-яЁё]{2,})",
    re.UNICODE,
)
VALID_DIGIT_CYR_WHITELIST_RE = re.compile(
    r"^(?:\d{4}г|\d+го|\d+му|\d+м|\d+й|\d+я|\d+е|\d+х|т\d+|ст\d+)$",
    re.IGNORECASE | re.UNICODE,
)
# Mixed Latin + Cyrillic inside a single word token
OCR_MIXED_SCRIPT_RE = re.compile(
    r"(?:[А-Яа-яЁё]+[A-Za-z]+[А-Яа-яЁё]*|[A-Za-z]+[А-Яа-яЁё]+)",
    re.UNICODE,
)
# High-confidence 1885 PSZRI OCR garble signatures
KNOWN_OCR_GARBLE_PATTERNS = (
    "высочайие",
    "высомай",
    "повелтлие",
    "повелтьне",
    "повелтьнае",
    "повелльне",
    "бовьтиь",
    "жедтьзнодорожнызиб",
    "ливаря",
    "ливарл",
    "поня 12.",
    "с.-пвтврвург",
    "обидий устав",
    "полбря",
    "вовннало",
    "государствениаао",
    "милиистрово",
    "мумистром",
    "бобр. узак.",
    "собр. узак. 4885",
    "\ufffd",
)

# Standalone "Полный текст" badge (allowing explicit negation like "не полный текст")
FULL_TEXT_BADGE_RE = re.compile(r"(?<!не\s)(?<!не-)\bполный\s+текст\b", re.IGNORECASE | re.UNICODE)

TEXT_SCAN_EXTS = {".json", ".html", ".htm", ".js", ".mjs", ".css", ".md", ".txt"}


def _extract_acts_from_json(data: Any) -> list[dict[str, Any]]:
    if isinstance(data, list) and all(isinstance(x, dict) for x in data):
        return data
    if isinstance(data, dict):
        for key in ("events", "acts", "documents", "items", "corpus"):
            val = data.get(key)
            if isinstance(val, list) and val and isinstance(val[0], dict):
                return val
    return []


def discover_corpus_acts(hist_dir: Path, explicit_corpus: Path | None = None) -> tuple[list[dict[str, Any]], list[Path]]:
    if explicit_corpus is not None:
        if not explicit_corpus.is_file():
            raise FileNotFoundError(f"Corpus file not found: {explicit_corpus}")
        raw = json.loads(explicit_corpus.read_text(encoding="utf-8"))
        return _extract_acts_from_json(raw), [explicit_corpus]

    if not hist_dir.is_dir():
        raise FileNotFoundError(f"Historical 1885 directory not found: {hist_dir}")

    # 1. Try single consolidated JSON file inside priv/historical_1885/
    json_files = sorted(hist_dir.rglob("*.json"))
    for jf in json_files:
        try:
            data = json.loads(jf.read_text(encoding="utf-8"))
        except Exception:
            continue
        acts = _extract_acts_from_json(data)
        if len(acts) >= 50:
            return acts, [jf]

    # 2. Fallback: per-act JSON files (e.g. priv/historical_1885/acts/pszri_*.json)
    per_act: list[dict[str, Any]] = []
    used: list[Path] = []
    for jf in json_files:
        try:
            data = json.loads(jf.read_text(encoding="utf-8"))
        except Exception:
            continue
        if isinstance(data, dict) and ("pszri_number" in data or "event_id" in data):
            per_act.append(data)
            used.append(jf)
    return per_act, used


def find_ocr_garble(text: str) -> list[str]:
    if not text:
        return []
    hits: list[str] = []
    low = text.lower()
    for pat in KNOWN_OCR_GARBLE_PATTERNS:
        if pat in low:
            hits.append(f"known_ocr:{pat}")
    for m in OCR_DIGIT_IN_CYR_RE.finditer(text):
        tok = m.group(0)
        if not VALID_DIGIT_CYR_WHITELIST_RE.match(tok):
            hits.append(f"digit_in_cyr:{tok}")
            if len(hits) >= 5:
                break
    for m in OCR_MIXED_SCRIPT_RE.finditer(text):
        tok = m.group(0)
        hits.append(f"mixed_script:{tok}")
        if len(hits) >= 8:
            break
    return hits


def check_corpus_purity(
    repo_root: Path,
    corpus_path: Path | None = None,
    check_raw_ocr_field: bool = False,
) -> dict[str, Any]:
    hist_dir = repo_root / "priv/historical_1885"
    violations: list[dict[str, Any]] = []

    try:
        acts, sources = discover_corpus_acts(hist_dir, explicit_corpus=corpus_path)
    except FileNotFoundError as exc:
        return {
            "ok": False,
            "acts_checked": 0,
            "sources": [],
            "violations": [{"rule": "P0_MISSING_CORPUS", "detail": str(exc)}],
        }

    # P1: Exact 241 unique acts in PSZRI-III 1885 range
    if len(acts) != EXPECTED_ACT_COUNT:
        violations.append({
            "rule": "P1_ACT_COUNT",
            "detail": f"Expected {EXPECTED_ACT_COUNT} acts, found {len(acts)}",
        })

    seen_pszri: set[int] = set()
    for idx, act in enumerate(acts):
        pszri = act.get("pszri_number")
        act_label = f"pszri={pszri}" if pszri is not None else f"idx={idx}"

        if isinstance(pszri, int):
            if pszri in seen_pszri:
                violations.append({"rule": "P1_DUPLICATE_PSZRI", "act": act_label})
            seen_pszri.add(pszri)
            if not (PSZRI_MIN <= pszri <= PSZRI_MAX):
                violations.append({"rule": "P1_OUT_OF_1885_RANGE", "act": act_label})

        serialized = json.dumps(act, ensure_ascii=False)

        # P2: Zero purity_only_v1
        if FORBIDDEN_PURITY_RE.search(serialized):
            violations.append({"rule": "P2_FORBIDDEN_PURITY_ONLY_V1", "act": act_label})

        # P3: Zero no_DO
        if FORBIDDEN_NO_DO_RE.search(serialized):
            violations.append({"rule": "P3_FORBIDDEN_NO_DO", "act": act_label})

        # P4: Obvious OCR garble in display fields
        display_fields = ["title", "ui_title", "ui_label_ru", "body", "text_verbatim"]
        if check_raw_ocr_field:
            display_fields.append("title_ascii_ocr")
        for fld in display_fields:
            val = act.get(fld)
            if isinstance(val, str) and val:
                ocr_hits = find_ocr_garble(val)
                if ocr_hits:
                    violations.append({
                        "rule": "P4_OCR_GARBLE",
                        "act": act_label,
                        "field": fld,
                        "samples": ocr_hits[:3],
                    })

        # P5: False "Полный текст" badge on excerpt_only (and mandatory excerpt_only on short #3055)
        body_text = str(act.get("body") or act.get("text_verbatim") or "")
        is_excerpt = bool(act.get("excerpt_only")) or (act.get("full_charter_text_present") is False)
        if pszri == 3055 and len(body_text) < 2000 and not bool(act.get("excerpt_only")):
            violations.append({
                "rule": "P5_EXCERPT_FLAG_MISSING_3055",
                "act": act_label,
                "detail": f"PSZRI #3055 length={len(body_text)} < 2000 must set excerpt_only=true",
            })
            is_excerpt = True

        if is_excerpt:
            for badge_field in ("badge", "ui_badge", "ui_label_ru", "provenance_marker", "status_badge", "title"):
                bval = act.get(badge_field)
                if isinstance(bval, str) and FULL_TEXT_BADGE_RE.search(bval):
                    violations.append({
                        "rule": "P5_FALSE_FULL_TEXT_BADGE_ON_EXCERPT",
                        "act": act_label,
                        "field": badge_field,
                        "value": bval[:120],
                    })

    # Scan any sibling text/UI files inside priv/historical_1885/ for P2/P3 leaks
    if hist_dir.is_dir():
        for p in sorted(hist_dir.rglob("*")):
            if not p.is_file() or p.suffix.lower() not in TEXT_SCAN_EXTS:
                continue
            if p in sources:
                continue
            txt = p.read_text(encoding="utf-8", errors="replace")
            rel = p.relative_to(repo_root).as_posix()
            if FORBIDDEN_PURITY_RE.search(txt):
                violations.append({"rule": "P2_FORBIDDEN_PURITY_ONLY_V1_FILE", "file": rel})
            if FORBIDDEN_NO_DO_RE.search(txt):
                violations.append({"rule": "P3_FORBIDDEN_NO_DO_FILE", "file": rel})

    return {
        "ok": len(violations) == 0,
        "acts_checked": len(acts),
        "sources": [s.as_posix() for s in sources],
        "violations_count": len(violations),
        "violations": violations,
    }


def _make_clean_241_fixture() -> dict[str, Any]:
    events = []
    for i in range(EXPECTED_ACT_COUNT):
        pszri = 2661 + i if i != 121 else 3055
        act: dict[str, Any] = {
            "seq": i + 1,
            "event_id": f"Y1885-E{i+1:03d}",
            "pszri_number": pszri,
            "date": "1885-06-12" if pszri == 3055 else "1885-03-15",
            "title": (
                "Высочайше утверждённый Общий устав Российских железных дорог (выдержка)"
                if pszri == 3055
                else f"Высочайше утверждённое положение Комитета Министров №{pszri}"
            ),
            "body": (
                f"# ПСЗРИ №{pszri}\n\nВыдержка из заголовка и вводной части Устава."
                if pszri == 3055
                else f"# ПСЗРИ №{pszri}\n\nПолный выверенный текст акта 1885 года."
            ),
            "archival_provenance_status": "text_verified_from_corpus_v6",
        }
        if pszri == 3055:
            act["excerpt_only"] = True
            act["full_charter_text_present"] = False
            act["ui_label_ru"] = "939-знаковая выдержка (не полный текст Устава)"
            act["badge"] = "Выдержка (939 знаков)"
        else:
            act["excerpt_only"] = False
            act["badge"] = "Полный текст"
        events.append(act)
    return {"schema_version": "year1885_v1", "year": 1885, "events": events}


def run_self_test() -> int:
    with tempfile.TemporaryDirectory(prefix="fd_1885_purity_selftest_") as td:
        root = Path(td)
        hist = root / "priv/historical_1885"
        hist.mkdir(parents=True)
        corpus_file = hist / "imperial_year_1885_scenario_v1.json"
        clean_data = _make_clean_241_fixture()
        corpus_file.write_text(json.dumps(clean_data, ensure_ascii=False), encoding="utf-8")
        (hist / "showcase_1885.html").write_text("<html><body>1885 clean</body></html>", encoding="utf-8")

        # Baseline GREEN
        res0 = check_corpus_purity(root)
        if not res0["ok"] or res0["acts_checked"] != EXPECTED_ACT_COUNT:
            print(f"SELF_TEST_BASELINE_FAILED: {res0}", file=sys.stderr)
            return 1

        def run_mutation(name: str, mutate_fn, expected_rule: str) -> None:
            mut_data = json.loads(json.dumps(clean_data, ensure_ascii=False))
            html_file = hist / "showcase_1885.html"
            html_file.write_text("<html><body>1885 clean</body></html>", encoding="utf-8")
            mutate_fn(mut_data, html_file)
            corpus_file.write_text(json.dumps(mut_data, ensure_ascii=False), encoding="utf-8")
            r = check_corpus_purity(root)
            rules = {v["rule"] for v in r["violations"]}
            if r["ok"] or expected_rule not in rules:
                raise RuntimeError(f"Mutation {name} missed! expected={expected_rule} got={r}")

        run_mutation("M1_act_count_240", lambda d, _h: d["events"].pop(), "P1_ACT_COUNT")
        run_mutation("M2_purity_only_v1_act", lambda d, _h: d["events"][0].__setitem__("mode", "purity_only_v1"), "P2_FORBIDDEN_PURITY_ONLY_V1")
        run_mutation("M3_purity_only_v1_html", lambda _d, h: h.write_text("<!-- purity_only_v1 -->", encoding="utf-8"), "P2_FORBIDDEN_PURITY_ONLY_V1_FILE")
        run_mutation("M4_no_DO_marker", lambda d, _h: d["events"][5].__setitem__("body", "Текст с no_DO маркером"), "P3_FORBIDDEN_NO_DO")
        run_mutation("M5_ocr_digit_in_cyr", lambda d, _h: d["events"][3].__setitem__("title", "высочайшее повелтьне, 065леленное министром5"), "P4_OCR_GARBLE")
        run_mutation("M6_ocr_known_garble", lambda d, _h: d["events"][4].__setitem__("title", "положение о бовьтиь по жедтьзнодорожнызиб"), "P4_OCR_GARBLE")
        run_mutation("M7_false_full_text_badge", lambda d, _h: d["events"][121].__setitem__("badge", "Полный текст"), "P5_FALSE_FULL_TEXT_BADGE_ON_EXCERPT")
        run_mutation("M8_3055_missing_excerpt_flag", lambda d, _h: d["events"][121].__setitem__("excerpt_only", False), "P5_EXCERPT_FLAG_MISSING_3055")

    print("HISTORICAL_1885_CORPUS_PURITY_SELF_TEST_PASS (baseline=GREEN 241/241, mutations=8/8 RED_OK)")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description="FrontierDoc dev/v0.1.0 Historical 1885 Corpus Purity Gate")
    ap.add_argument("--repo-root", type=Path, default=Path("."))
    ap.add_argument("--corpus-path", type=Path, default=None)
    ap.add_argument("--strict-raw-ocr", action="store_true", help="Also scan raw title_ascii_ocr provenance field")
    ap.add_argument("--json", action="store_true", dest="as_json")
    ap.add_argument("--self-test", action="store_true")
    args = ap.parse_args()

    if args.self_test:
        return run_self_test()

    res = check_corpus_purity(
        repo_root=args.repo_root.resolve(),
        corpus_path=args.corpus_path.resolve() if args.corpus_path else None,
        check_raw_ocr_field=args.strict_raw_ocr,
    )
    if args.as_json:
        print(json.dumps(res, ensure_ascii=False, indent=2))
    elif res["ok"]:
        print(f"HISTORICAL_1885_CORPUS_PURITY_PASS acts={res['acts_checked']}/{EXPECTED_ACT_COUNT} violations=0")
    else:
        print(
            f"HISTORICAL_1885_CORPUS_PURITY_FAIL acts={res['acts_checked']}/{EXPECTED_ACT_COUNT} "
            f"violations={res['violations_count']}",
            file=sys.stderr,
        )
        for v in res["violations"][:20]:
            print(f"  - {json.dumps(v, ensure_ascii=False)}", file=sys.stderr)
    return 0 if res["ok"] else 1


if __name__ == "__main__":
    sys.exit(main())
