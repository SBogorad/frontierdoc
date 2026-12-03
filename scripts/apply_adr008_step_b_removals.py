#!/usr/bin/env python3
"""ADR-008 Шаг B: физическое удаление помеченных @[deprecated] теорем (v66.2.2).

Шаг A пометил 63 тавтологии, не удаляя их. Шаг B удаляет их по манифесту
contracts/adr008_deprecated_63_tautologies.json: снимаются @[deprecated …],
привязанный doc-comment и тело теоремы до следующего top-level объявления.
Промах (имя не найдено) — Fail-Closed, код 1.
"""
from __future__ import annotations
import argparse, json, pathlib, re, sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
MANIFEST = ROOT / "contracts" / "adr008_deprecated_63_tautologies.json"
TOPLEVEL = re.compile(r"^(theorem|lemma|def|structure|inductive|instance|class|abbrev|@\[|end\b|namespace\b|section\b|#|open\b|variable\b|set_option\b)")
DECL = re.compile(r"^(theorem|lemma)\s+([A-Za-z0-9_'\.]+)")

def remove_one(lines, name):
    start = None
    for i, line in enumerate(lines):
        m = DECL.match(line)
        if m and m.group(2) == name:
            start = i; break
    if start is None:
        return lines, False
    top = start
    while top > 0:
        prev = lines[top - 1].rstrip()
        if prev.lstrip().startswith("@[deprecated"):
            top -= 1; continue
        if prev.strip() == "-/":
            j = top - 1
            while j >= 0 and not lines[j].lstrip().startswith("/--"):
                j -= 1
            if j >= 0:
                top = j; continue
        break
    end = start + 1
    while end < len(lines):
        line = lines[end]
        if TOPLEVEL.match(line) and end > start + 1:
            break
        if line.strip() == "":
            j = end + 1
            while j < len(lines) and lines[j].strip() == "":
                j += 1
            if j < len(lines) and TOPLEVEL.match(lines[j]):
                end = j; break
        end += 1
    while end < len(lines) and lines[end].strip() == "":
        end += 1
    return lines[:top] + lines[end:], True

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dry-run", action="store_true")
    a = ap.parse_args()
    man = json.loads(MANIFEST.read_text(encoding="utf-8"))
    items = man.get("violations") or man.get("items") or []
    if not items:
        print("ADR008_STEP_B_FAIL: манифест пуст", file=sys.stderr); return 1
    by_file = {}
    for it in items:
        by_file.setdefault(it["file"], []).append(it["theorem"])
    removed, missing = 0, []
    for fname in sorted(by_file):
        path = ROOT / "formal" / fname
        if not path.is_file():
            missing.extend(f"{fname}:{t} (файл)" for t in by_file[fname]); continue
        lines = path.read_text(encoding="utf-8").splitlines(keepends=True)
        before = len(lines); n = 0
        for name in by_file[fname]:
            lines, ok = remove_one(lines, name)
            if ok: removed += 1; n += 1
            else: missing.append(f"{fname}:{name}")
        if n and not a.dry_run:
            text = re.sub(r"\n{3,}", "\n\n", "".join(lines))
            path.write_text(text, encoding="utf-8")
        print(f"{fname}: removed={n}, lines {before}->{len(lines)}")
    print(json.dumps({"removed": removed, "missing": missing}, ensure_ascii=False))
    if missing:
        print(f"ADR008_STEP_B_FAIL: не найдено {len(missing)}", file=sys.stderr); return 1
    return 0

if __name__ == "__main__":
    sys.exit(main())
