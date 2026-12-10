#!/usr/bin/env python3
"""Static Gleam <-> Erlang FFI contract & --warnings-as-errors pre-BEAM linter (MIT)."""
from __future__ import annotations

import argparse
import json
import re
import sys
import tempfile
from pathlib import Path
from typing import Any


def _strip_gleam_comments(txt: str) -> str:
    return "\n".join(line.split("//", 1)[0] for line in txt.splitlines())


def _strip_erl_comments(txt: str) -> str:
    return "\n".join(line.split("%", 1)[0] for line in txt.splitlines())


def _parse_erl_exports(erl_path: Path) -> set[tuple[str, int]]:
    txt = _strip_erl_comments(erl_path.read_text(encoding="utf-8"))
    exports: set[tuple[str, int]] = set()
    for m in re.finditer(r"-export\s*\(\s*\[(.*?)\]\s*\)\s*\.", txt, flags=re.S):
        for fn, arity in re.findall(r"([a-z][a-zA-Z0-9_]*)\s*/\s*(\d+)", m.group(1)):
            exports.add((fn, int(arity)))
    return exports


def _count_gleam_params(param_blob: str) -> int:
    s = param_blob.strip()
    if not s:
        return 0
    depth = 0
    count = 1
    for ch in s:
        if ch in "([<{":
            depth += 1
        elif ch in ")]>}":
            depth = max(0, depth - 1)
        elif ch == "," and depth == 0:
            count += 1
    # Handle trailing comma in multi-line parameter lists
    stripped_no_ws = re.sub(r"\s+", "", s)
    if stripped_no_ws.endswith(","):
        count -= 1
    return max(0, count)


def check_gleam_ffi_contract(root: Path) -> dict[str, Any]:
    violations: list[dict[str, Any]] = []
    src_dir = root / "src"
    test_dir = root / "test"

    # 1. Index all .erl files by module stem
    erl_exports_by_mod: dict[str, set[tuple[str, int]]] = {}
    for folder in (src_dir, test_dir):
        if folder.is_dir():
            for ep in sorted(folder.rglob("*.erl")):
                erl_exports_by_mod[ep.stem] = _parse_erl_exports(ep)

    # 2. Scan Gleam files for @external, bare-return pub fns, syntax pitfalls
    gleam_files: list[Path] = []
    for folder in (src_dir, test_dir):
        if folder.is_dir():
            gleam_files.extend(sorted(folder.rglob("*.gleam")))

    bare_return_pub_fns: dict[tuple[str, str], str] = {}
    checked_externals = 0

    for gf in gleam_files:
        rel = gf.relative_to(root).as_posix()
        raw = gf.read_text(encoding="utf-8")
        code = _strip_gleam_comments(raw)

        # Rule G1: invalid Gleam `case (`
        if re.search(r"\bcase\s*\(", code):
            violations.append({"rule": "G1_INVALID_CASE_PARENS", "file": rel})

        # Rule G2: invalid BitArray modifiers `-unsigned` / `-signed`
        bad_mods = re.findall(r":[^,\n>]*-(?:unsigned|signed)\b", code)
        if bad_mods:
            violations.append({"rule": "G2_INVALID_BITARRAY_MODIFIER", "file": rel, "detail": bad_mods[:3]})

        # Rule G3/G4: @external(erlang, "mod", "fn") exact arity + unused private check
        ext_pat = re.compile(
            r'@external\s*\(\s*erlang\s*,\s*"([^"]+)"\s*,\s*"([^"]+)"\s*\)\s*'
            r'(pub\s+)?fn\s+([a-z][a-z0-9_]*)\s*\(([^)]*)\)\s*->\s*([^\n{]+)',
            flags=re.S,
        )
        for m in ext_pat.finditer(code):
            checked_externals += 1
            mod_name, erl_fn, is_pub, gleam_fn, params_blob, _ret = m.groups()
            arity = _count_gleam_params(params_blob)
            if mod_name in erl_exports_by_mod:
                exports = erl_exports_by_mod[mod_name]
                if (erl_fn, arity) not in exports:
                    same_name_arities = sorted(a for (fn, a) in exports if fn == erl_fn)
                    if same_name_arities:
                        violations.append({
                            "rule": "G3_FFI_ARITY_MISMATCH",
                            "file": rel,
                            "gleam_fn": gleam_fn,
                            "expected": f"{mod_name}:{erl_fn}/{arity}",
                            "exported_arities": same_name_arities,
                        })
                    else:
                        violations.append({
                            "rule": "G3_FFI_EXPORT_MISSING",
                            "file": rel,
                            "gleam_fn": gleam_fn,
                            "expected": f"{mod_name}:{erl_fn}/{arity}",
                        })
            # Rule G4: unused private @external triggers --warnings-as-errors
            if not is_pub:
                call_hits = len(re.findall(rf"\b{re.escape(gleam_fn)}\s*\(", code))
                # Declaration itself matches once; need >= 2 occurrences (or reference without call)
                ident_hits = len(re.findall(rf"\b{re.escape(gleam_fn)}\b", code))
                if call_hits < 2 and ident_hits < 2:
                    violations.append({
                        "rule": "G4_UNUSED_PRIVATE_EXTERNAL",
                        "file": rel,
                        "gleam_fn": gleam_fn,
                    })

        # Collect non-Result pub fn signatures from src/
        if src_dir in gf.parents:
            mod_short = gf.stem
            pub_pat = re.compile(
                r"\bpub\s+fn\s+([a-z][a-z0-9_]*)\s*\([^)]*\)\s*->\s*([A-Z][A-Za-z0-9_]*)",
                flags=re.S,
            )
            for pm in pub_pat.finditer(code):
                fn_name, ret_head = pm.group(1), pm.group(2)
                if ret_head != "Result":
                    bare_return_pub_fns[(mod_short, fn_name)] = ret_head

    # Rule G5: `let assert Ok(...) = mod.bare_fn(` where bare_fn does NOT return Result
    for gf in gleam_files:
        rel = gf.relative_to(root).as_posix()
        code = _strip_gleam_comments(gf.read_text(encoding="utf-8"))
        for (mod_short, fn_name), ret_head in bare_return_pub_fns.items():
            bad_ok_pat = re.compile(
                rf"\blet\s+(?:assert\s+)?Ok\s*\([^)]*\)\s*=\s*{re.escape(mod_short)}\.{re.escape(fn_name)}\s*\(",
                flags=re.S,
            )
            if bad_ok_pat.search(code):
                violations.append({
                    "rule": "G5_OK_MATCH_ON_NON_RESULT",
                    "file": rel,
                    "call": f"{mod_short}.{fn_name}",
                    "actual_return": ret_head,
                })

    return {
        "ok": len(violations) == 0,
        "gleam_files": len(gleam_files),
        "erl_modules": len(erl_exports_by_mod),
        "externals_checked": checked_externals,
        "bare_pub_fns_indexed": len(bare_return_pub_fns),
        "violations_count": len(violations),
        "violations": violations,
    }


def run_self_test() -> int:
    base_erl = """-module(sample_ffi).
-export([add/2, verify_sig/3]).
add(A, B) -> A + B.
verify_sig(_M, _S, _K) -> true.
"""
    base_gleam = """@external(erlang, "sample_ffi", "add")
fn ffi_add(a: Int, b: Int) -> Int

@external(erlang, "sample_ffi", "verify_sig")
pub fn verify_sig(m: BitArray, s: BitArray, k: BitArray) -> Bool

pub fn head_info(a: Int, b: Int) -> Int {
  ffi_add(a, b)
}
"""
    base_test = """import sample

pub fn ok_test() {
  let _h = sample.head_info(1, 2)
  Nil
}
"""

    with tempfile.TemporaryDirectory(prefix="gleam_ffi_contract_st_") as td:
        root = Path(td)
        (root / "src").mkdir(parents=True)
        (root / "test").mkdir(parents=True)

        def reset() -> None:
            (root / "src/sample_ffi.erl").write_text(base_erl, encoding="utf-8")
            (root / "src/sample.gleam").write_text(base_gleam, encoding="utf-8")
            (root / "test/sample_test.gleam").write_text(base_test, encoding="utf-8")

        reset()
        r0 = check_gleam_ffi_contract(root)
        if not r0["ok"]:
            print(f"SELF_TEST_BASELINE_FAILED: {r0}", file=sys.stderr)
            return 1

        mutations = [
            (
                "M1_missing_ffi_export",
                lambda: (root / "src/sample_ffi.erl").write_text(
                    base_erl.replace(", verify_sig/3", ""), encoding="utf-8"
                ),
                "G3_FFI_EXPORT_MISSING",
            ),
            (
                "M2_ffi_arity_mismatch",
                lambda: (root / "src/sample_ffi.erl").write_text(
                    base_erl.replace("verify_sig/3", "verify_sig/2"), encoding="utf-8"
                ),
                "G3_FFI_ARITY_MISMATCH",
            ),
            (
                "M3_ok_match_on_non_result",
                lambda: (root / "test/sample_test.gleam").write_text(
                    base_test.replace("let _h = sample.head_info(1, 2)", "let assert Ok(_h) = sample.head_info(1, 2)"),
                    encoding="utf-8",
                ),
                "G5_OK_MATCH_ON_NON_RESULT",
            ),
            (
                "M4_invalid_case_parens",
                lambda: (root / "src/sample.gleam").write_text(
                    base_gleam + "\npub fn bad(x: Int) -> Int { case (x) { _ -> x } }\n",
                    encoding="utf-8",
                ),
                "G1_INVALID_CASE_PARENS",
            ),
            (
                "M5_unused_private_external",
                lambda: (root / "src/sample.gleam").write_text(
                    base_gleam + '\n@external(erlang, "sample_ffi", "add")\nfn ffi_unused(a: Int, b: Int) -> Int\n',
                    encoding="utf-8",
                ),
                "G4_UNUSED_PRIVATE_EXTERNAL",
            ),
            (
                "M6_invalid_bitarray_unsigned",
                lambda: (root / "src/sample.gleam").write_text(
                    base_gleam + "\npub fn bits(x: Int) -> BitArray { <<x:size(32)-big-unsigned>> }\n",
                    encoding="utf-8",
                ),
                "G2_INVALID_BITARRAY_MODIFIER",
            ),
        ]

        for name, mut_fn, expected_rule in mutations:
            reset()
            mut_fn()
            res = check_gleam_ffi_contract(root)
            rules = {v["rule"] for v in res["violations"]}
            if res["ok"] or expected_rule not in rules:
                print(f"SELF_TEST_MUTATION_MISSED {name}: expected={expected_rule} got={res}", file=sys.stderr)
                return 1

    print("GLEAM_FFI_CONTRACT_SELF_TEST_PASS (baseline=GREEN, mutations=6/6 RED_OK)")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description="Static Gleam <-> Erlang FFI contract linter.")
    ap.add_argument("--root", type=Path, default=Path("."))
    ap.add_argument("--json", action="store_true", dest="as_json")
    ap.add_argument("--self-test", action="store_true")
    args = ap.parse_args()

    if args.self_test:
        return run_self_test()

    res = check_gleam_ffi_contract(args.root.resolve())
    if args.as_json:
        print(json.dumps(res, ensure_ascii=False, indent=2))
    elif res["ok"]:
        print(
            f"GLEAM_FFI_CONTRACT_PASS gleam_files={res['gleam_files']} erl_modules={res['erl_modules']} "
            f"externals={res['externals_checked']} bare_pub_fns={res['bare_pub_fns_indexed']} violations=0"
        )
    else:
        print(
            f"GLEAM_FFI_CONTRACT_FAIL violations={res['violations_count']}",
            file=sys.stderr,
        )
        for v in res["violations"][:20]:
            print(f"  - {json.dumps(v, ensure_ascii=False)}", file=sys.stderr)
    return 0 if res["ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
