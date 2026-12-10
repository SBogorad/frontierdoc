# Laplace Testing Sprint Pack (`r1_3` + §2.3 + Hermes Shared Vectors)

- **Branch:** `dev/v0.1.0` (`BUILD_APK=0`, `0` edits in frozen `src/`, Clean-Room MIT)
- **Basis:** Aegis Directive `2026-12-10-dev-v0.1.0-aegis-testing-sprint-and-14-contour-gate-directive` (§2.3), Aegis Addendum `2026-12-10-dev-v0.1.0-aegis-addendum-merge-0338ff5-and-r2-2-r1-3` (§3), Zed Report `2026-12-10-dev-v0.1.0-zed-packages-and-full-regression.md`, Hermes Report `905-org-hermes-opinion-on-updates.md`.
- **Manifest Schema:** `frontierdoc_pkg_manifest_v1` (validated via `verify_pack_manifest_v1_schema.py --check-sidecar` -> `PACK_MANIFEST_V1_PREFLIGHT_PASS`; zero root `README.md`).

## 1. Included Files & Fixes

1. **`scripts/verify_historical_1885_corpus_purity.py` (`r1_3`)**
   - **Zed P6 Blocker Closed:** Rule `P6` on `priv/contracts/imperial_year_1885_scenario_v1.json` is now strictly scoped to display/canonical fields (`ui_title`, `display_title`, `canonical_title`, `title_ru`, `ui_label_ru`, `badge`, `ui_badge`, `status_badge`, `showcase_title`, `summary_ru`, `scenario_title`, `display_name`), explicitly excluding raw historical provenance fields (`title`, `body`, `title_ascii_ocr`, `text_verbatim`, `raw_ocr`, `raw_text`, `ocr_text`, `source_excerpt`) unless `--strict-scenario-provenance` is passed.
   - Retains full-file `purity_only_v1` / `no_DO` guards and act `#3055` `excerpt_only` / false-`"Полный текст"`-badge guards inside the scenario contract (plus optional `--check-3055-scenario-title`).
   - **Aegis §2.3 Live VPS Top-10 OCR Check:** Added `P4_SHOWCASE_TOP10_TITLE_OCR` explicitly checking the first 10 showcase acts' titles in `priv/historical_1885/` for live Cyrillic OCR typos (`январл`, `мивнге`, `совтыа`, `бобрузак`, `государственнало`, `госбударственнаго`, `совтъта`).
   - Default `--repo-root` now resolves to `Path(__file__).resolve().parents[1]`.
   - `--self-test`: baseline GREEN (including provenance-heavy scenario fixture with `ливаря`/`ливарл`/`высочайие`/`повелтлие`) + **12/12 RED mutations**.

2. **`scripts/verify_dev_v0_1_0_s01_s16_oma_audit_r2.py` (`r2.1 / §2.3`)**
   - Default `--repo-root` resolves to `Path(__file__).resolve().parents[1]`.
   - Added `--require-beam` (fail-closed `rc=1` if `mix` is absent, exits non-zero, or any vector disagrees with live `FrontierDoc.AiFirewall.contains_raw_pii?/1`).
   - Added boundary DLP vectors: NBSP (`\u00a0`) in marked & unmarked SNILS (`DLP-R09`, `DLP-R11`), en-dash (`\u2013`) in unmarked SNILS (`DLP-R10`), empty string `""` (`DLP-G04`), and broken UTF-8 bytes `<<0xFF, 0xFE, 0x80>>` (`F9-INVALID-UTF8`).
   - Cross-checks parity with `contracts/s01_s16_dlp_snils_vectors_v1.json`.
   - `--self-test`: **16/16 RED mutations**.

3. **`contracts/s01_s16_dlp_snils_vectors_v1.json` (Hermes 905 Single Source of Truth)**
   - Standalone JSON fixture for Hermes ExUnit (`dlp_red_vectors`, `dlp_green_vectors`, `snils_mod101_vectors`, `f9_non_binary_inputs`), verified 1-to-1 against `contracts/s16_process_graph_acceptance_v1.json`.

4. **`scripts/verify_lean4_anti_false_green_gate.py` (Aegis §2.3 / Synchron 14-Contour Receipt)**
   - Strips Lean 4 comments (`--` and nested `/- ... -/`) and enforces 0 `sorry`, 0 `axiom`, 0 `native_decide`, 0 `admit`, 0 `@[implemented_by`/`@[extern`.
   - Machine-counts `lean_lib`/`lean_exe` targets and `theorem`/`lemma` declarations; runs real `lake build` (`--require-lake` fails closed `rc=1`); outputs `lean4_anti_false_green_receipt_v1` JSON (`--json`, `--receipt-out`).
   - `--self-test`: **8/8 RED mutations**.

## 2. Mapping Table: `purity` Gate (`r1_1` -> `r1_2` -> `r1_3`) vs Historical `year1885` Suite (`18/18`)

| Suite / Revision | Scope | Assertions / Mutations | Primary Coverage |
|---|---|---|---|
| `verify_historical_1885_corpus_purity.py r1_1` | `priv/historical_1885/` showcase corpus | **8/8 RED** (`M1..M8`) | `P1` (241 acts), `P2` (`purity_only_v1`), `P3` (`no_DO`), `P4` (OCR garble), `P5` (#3055 `excerpt_only` & badge) |
| `verify_historical_1885_corpus_purity.py r1_2` | Showcase + `priv/contracts/imperial_year_1885_scenario_v1.json` | **10/10 RED** (`M1..M10`) | Added `P6` scenario contract check (superseded: hit historical provenance `title`/`body`) |
| `verify_historical_1885_corpus_purity.py r1_3` | Showcase + scoped scenario display/canonical fields | **12/12 RED** (`M1..M12`) | Fixed `P6` provenance scoping, added `P4_SHOWCASE_TOP10_TITLE_OCR` (`M11`) + `#3055` scenario `excerpt_only` guard (`M12`) |
| Historical `year1885` suite (`dev_v0_1_0_year1885_r6`) | Full 1885 domain simulation + Lean 4 + BPMN2 + Propp + Monte Carlo | **18/18 gates** | Structural/formal/simulation invariants across `contracts/imperial_year_1885_scenario_v1.json` (complementary to UI/corpus purity) |

## 3. Exact Verification Commands

```bash
# 1. Historical 1885 Corpus Purity Gate r1_3 (Zed + Synchron JSON log)
python3 -O scripts/verify_historical_1885_corpus_purity.py --self-test
python3 -O scripts/verify_historical_1885_corpus_purity.py --json

# 2. S-01 / S-16 Oma Audit Verifier r2.1 + Live BEAM AiFirewall check
python3 -O scripts/verify_dev_v0_1_0_s01_s16_oma_audit_r2.py --repo-mode --self-test
python3 -O scripts/verify_dev_v0_1_0_s01_s16_oma_audit_r2.py --repo-mode --require-beam

# 3. Anti-False-Green Lean 4 Gate (Synchron machine receipt for 14-contour Aegis gate)
python3 -O scripts/verify_lean4_anti_false_green_gate.py --self-test
python3 -O scripts/verify_lean4_anti_false_green_gate.py --require-lake --min-targets 15 --min-theorems 33 --json
```
