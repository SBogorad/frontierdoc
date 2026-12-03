#!/usr/bin/env python3
"""
FrontierDoc Lean 4 Anti-Tautology Auditor v2.1 (rules T1-T4, comment-stripped).
Catches:
  - SORRY_OR_ADMIT / UNPROVEN_AXIOM (after stripping -- and /- ... -/ comments)
  - TRIVIAL_PROOF (`True := trivial`)
  - T1_UNFOLD_PROJECTION (unfold <Def> + destructuring/omega/exact/simp without induction or case split)
  - T2_DOMAIN_DETACHED_ARITH (no project-defined type/def in signature)
  - T3_ONE_STEP_RFL (single-line rfl/decide/omega/simp without induction/cases)
  - T4_MISSING_CODE_BINDING (--strict-verifies: missing `-- @verifies <module.fn>`)
"""
import argparse, json, pathlib, re, sys

PRIMITIVE_IDENTS = {
    "Nat", "Int", "Bool", "String", "Prop", "Type", "Unit", "List", "Option",
    "true", "false", "and", "or", "not", "DecidableEq", "Repr", "Eq", "And", "Or", "Not",
}


def strip_comments(src: str) -> str:
    # Remove block comments /- ... -/ (non-nested) and line comments -- ...
    s = re.sub(r"/-.*?-/", "", src, flags=re.S)
    s = re.sub(r"--[^\n]*", "", s)
    return s


def analyze_lean_file(path: pathlib.Path, strict_verifies: bool = False) -> dict:
    raw = path.read_text("utf-8", errors="replace")
    code = strip_comments(raw)
    defined_symbols = set(
        re.findall(r"^\s*(?:def|inductive|structure|abbrev|opaque)\s+([A-Za-z0-9_]+)", code, re.M)
    )
    sorry_count = len(re.findall(r"\bsorry\b|\badmit\b", code))
    axiom_count = len(re.findall(r"^\s*axiom\s+", code, re.M))

    violations = []
    if sorry_count:
        violations.append({"file": path.name, "theorem": "*", "rule": "SORRY_OR_ADMIT", "detail": f"count={sorry_count}"})
    if axiom_count:
        violations.append({"file": path.name, "theorem": "*", "rule": "UNPROVEN_AXIOM", "detail": f"count={axiom_count}"})

    # Parse theorems on comment-stripped code
    lines = code.splitlines()
    raw_lines = raw.splitlines()
    thm_starts = [i for i, l in enumerate(lines) if re.match(r"^\s*theorem\s+[A-Za-z0-9_]+", l)]
    theorems_total = 0
    keep_list = []

    for idx_pos, start_i in enumerate(thm_starts):
        end_i = thm_starts[idx_pos + 1] if idx_pos + 1 < len(thm_starts) else len(lines)
        block = "\n".join(lines[start_i:end_i])
        block = re.split(r"\n(?=\s*(?:def|inductive|structure|abbrev|namespace|end\s+))", block)[0]

        m = re.match(r"^\s*theorem\s+([A-Za-z0-9_]+)(.*?):=\s*(by\b.*|.+)", block, re.S)
        if not m:
            continue
        theorems_total += 1
        name, sig, raw_body = m.group(1), m.group(2), m.group(3).strip()
        is_tactic = raw_body.startswith("by")
        body = raw_body[2:].strip() if is_tactic else raw_body
        b_lines = [l.strip() for l in body.splitlines() if l.strip()]
        joined = " ".join(b_lines)

        v_found = False
        if re.search(r":\s*True\s*$", sig) or "trivial" in b_lines:
            violations.append({"file": path.name, "theorem": name, "rule": "TRIVIAL_PROOF", "detail": joined[:80]})
            v_found = True
        else:
            if strict_verifies:
                # Find theorem line in raw to check preceding @verifies comment
                raw_i = next((k for k, rl in enumerate(raw_lines) if re.match(rf"^\s*theorem\s+{re.escape(name)}\b", rl)), 0)
                pre_ctx = "\n".join(raw_lines[max(0, raw_i - 10):raw_i])
                if "@verifies" not in pre_ctx:
                    violations.append({"file": path.name, "theorem": name, "rule": "T4_MISSING_CODE_BINDING", "detail": "missing @verifies"})
                    v_found = True

            sig_idents = set(re.findall(r"\b([A-Za-z_][A-Za-z0-9_]*)\b", sig))
            non_prim_caps = {x for x in sig_idents if x[0].isupper() and x not in PRIMITIVE_IDENTS}
            if defined_symbols and not (sig_idents & defined_symbols) and not non_prim_caps:
                violations.append({"file": path.name, "theorem": name, "rule": "T2_DOMAIN_DETACHED_ARITH", "detail": "no project type/def in signature"})
                v_found = True
            else:
                has_ind = bool(re.search(r"\binduction\b|\bList\.all_eq_true\b", joined))
                has_cases = bool(re.search(r"\bcases\b|\brcases\b|\bmatch\b|\bby_cases\b", joined))
                if len(b_lines) <= 1 and re.fullmatch(r"(?:rfl|decide|omega|simp(?:\s+\[.*\])?)", joined) and not has_ind and not has_cases:
                    violations.append({"file": path.name, "theorem": name, "rule": "T3_ONE_STEP_RFL", "detail": joined[:80]})
                    v_found = True
                elif "unfold" in joined and not has_ind and not has_cases and len(b_lines) <= 6:
                    # Pure projection: unfold + let/obtain/exact/omega/simp/constructor
                    non_unfold = [l for l in b_lines if not l.startswith("unfold")]
                    if non_unfold and all(
                        re.match(r"^(?:let\s+|obtain\s+|exact\s+|omega\b|simp\b|constructor\b|·\s+(?:exact|omega|rfl|simp))", l)
                        for l in non_unfold
                    ):
                        violations.append({"file": path.name, "theorem": name, "rule": "T1_UNFOLD_PROJECTION", "detail": joined[:100]})
                        v_found = True

        if not v_found:
            keep_list.append(name)

    return {
        "file": path.name,
        "theorems": theorems_total,
        "keep_count": len(keep_list),
        "keep_theorems": keep_list,
        "sorry_count": sorry_count,
        "violations": violations,
    }


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("repo", help="Path to repo containing formal/*.lean")
    ap.add_argument("--json", action="store_true")
    ap.add_argument("--strict-verifies", action="store_true")
    args = ap.parse_args()

    formal_dir = pathlib.Path(args.repo) / "formal"
    files = sorted(formal_dir.glob("*.lean")) if formal_dir.is_dir() else []
    per_file = [analyze_lean_file(f, strict_verifies=args.strict_verifies) for f in files]
    total_thms = sum(x["theorems"] for x in per_file)
    total_keep = sum(x["keep_count"] for x in per_file)
    all_viols = [v for x in per_file for v in x["violations"]]
    by_rule = {}
    for v in all_viols:
        by_rule[v["rule"]] = by_rule.get(v["rule"], 0) + 1

    out = {
        "schema_version": "lean_nontriviality_audit_v2_1",
        "status": "LEAN_NONTRIVIALITY_PASS" if not all_viols else "LEAN_TAUTOLOGY_FAIL",
        "files_checked": len(files),
        "total_theorems": total_thms,
        "clean_theorems": total_keep,
        "sorry_count": sum(x["sorry_count"] for x in per_file),
        "violations_count": len(all_viols),
        "by_rule": by_rule,
        "per_file_summary": [
            {"file": x["file"], "theorems": x["theorems"], "clean": x["keep_count"], "flagged": len(x["violations"])}
            for x in per_file
        ],
        "violations": all_viols,
    }
    if args.json:
        print(json.dumps(out, indent=2, ensure_ascii=False))
    else:
        print(f"{out['status']}: files={out['files_checked']} theorems={total_thms} clean={total_keep} flagged={len(all_viols)} by_rule={by_rule}")
    return 0 if not all_viols else 1


if __name__ == "__main__":
    sys.exit(main())
