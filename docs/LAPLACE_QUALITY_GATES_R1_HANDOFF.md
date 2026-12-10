# FrontierDoc `dev/v0.1.0` — Quality & Anti-Regression Gates (`r1`)

**Scope:** `dev/v0.1.0` (`0` edits in `src/`, `BUILD_APK=0`, `frontierdoc_pkg_manifest_v1`, no root `README.md`).  
**Contents:**
1. `scripts/verify_gleam_ffi_contract.py` (`--self-test`: `6/6 RED_OK`) — static Gleam ↔ Erlang FFI contract & `--warnings-as-errors` pre-BEAM linter (exact `fn/arity` export check, non-`Result` `Ok(...)` match detector, `case (` syntax guard, unused private `@external` guard, invalid `-unsigned`/`-signed` BitArray modifier guard). Verified live on `merkle_log_v0_6_0_dev_c01b_v2_r1` (`42` externals, `47` bare `pub fn`, `0` violations).
2. `scripts/verify_mutation_coverage_floor.py` (`--self-test`: `4/4 RED_OK`) — enforces that every `verify_*.py` script has valid Python AST, executable mutation/negative-control coverage, and strict non-zero exit code when `--require-erlang` is invoked without `erl`/`gleam` on `PATH`.
3. `scripts/verify_historical_1885_corpus_purity.py` (`r1_2`, `--self-test`: `10/10 RED_OK`) — backward-compatible upgrade of `r1_1` (`241/241` corpus purity gate) adding rule `P6` to guard `priv/contracts/imperial_year_1885_scenario_v1.json` against OCR/purity relapse (regression #3055).

## Quick Verification
```bash
python3 -O scripts/verify_gleam_ffi_contract.py --self-test
python3 -O scripts/verify_mutation_coverage_floor.py --self-test
python3 -O scripts/verify_historical_1885_corpus_purity.py --self-test
python3 -O scripts/verify_historical_1885_corpus_purity.py --repo-root .
```
