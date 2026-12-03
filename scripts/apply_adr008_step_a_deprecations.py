#!/usr/bin/env python3
"""
ADR-008 Step A (v66.2.1): Idempotently marks the 63 legacy tautologies in formal/*.lean
with `@[deprecated "ADR-008 Step A: tautology scheduled for removal in v66.2.2"]`.
Never touches src/ (ADR-001). Never deletes theorems on Step A.
"""
import argparse, json, pathlib, re, sys


def apply_deprecations(repo: pathlib.Path, manifest_path: pathlib.Path) -> dict:
    data = json.loads(manifest_path.read_text("utf-8"))
    by_file = {}
    for item in data["violations"]:
        by_file.setdefault(item["file"], []).append(item["theorem"])

    marked = 0
    already = 0
    missing = []

    for fname, thms in sorted(by_file.items()):
        fp = repo / "formal" / fname
        if not fp.is_file():
            missing.extend((fname, t) for t in thms)
            continue
        lines = fp.read_text("utf-8").splitlines()
        new_lines = []
        target_set = set(thms)
        i = 0
        while i < len(lines):
            line = lines[i]
            m = re.match(r"^(\s*)theorem\s+([A-Za-z0-9_]+)\b", line)
            if m and m.group(2) in target_set:
                indent, tname = m.group(1), m.group(2)
                prev = new_lines[-1] if new_lines else ""
                if "@[deprecated" in prev:
                    already += 1
                else:
                    new_lines.append(f'{indent}@[deprecated "ADR-008 Step A: tautology; replaced by transition/counterexample proof, removal in v66.2.2"]')
                    marked += 1
                target_set.discard(tname)
            new_lines.append(line)
            i += 1
        for rem in sorted(target_set):
            missing.append((fname, rem))
        fp.write_text("\n".join(new_lines) + "\n", encoding="utf-8")

    return {"marked": marked, "already_deprecated": already, "missing": missing}


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("repo", help="Repo root containing formal/")
    ap.add_argument("--manifest", required=True, help="Path to adr008_deprecated_63_tautologies.json")
    args = ap.parse_args()
    res = apply_deprecations(pathlib.Path(args.repo), pathlib.Path(args.manifest))
    print(json.dumps(res, indent=2, ensure_ascii=False))
    return 0 if not res["missing"] else 1


if __name__ == "__main__":
    sys.exit(main())
