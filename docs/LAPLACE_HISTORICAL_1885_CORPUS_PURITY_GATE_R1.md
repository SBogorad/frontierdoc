# FrontierDoc (`dev/v0.1.0`) — Historical 1885 Corpus Purity Gate

- **Contour:** `dev/v0.1.0`, `0` edits in `src/`, `BUILD_APK=0`, Clean-Room MIT, Python 3 stdlib (`python3 -O` safe).
- **Script:** `scripts/verify_historical_1885_corpus_purity.py`

## Rules Verified Across All 241 Acts (`priv/historical_1885/`)
1. **P1 (`P1_ACT_COUNT` / range):** Exactly 241 unique PSZRI-III 1885 acts (`2650..3435`).
2. **P2 (`P2_FORBIDDEN_PURITY_ONLY_V1`):** Zero occurrences of `purity_only_v1` in acts and `priv/historical_1885/` assets.
3. **P3 (`P3_FORBIDDEN_NO_DO`):** Zero occurrences of `no_DO` in acts and `priv/historical_1885/` assets.
4. **P4 (`P4_OCR_GARBLE`):** Zero obvious OCR garble in display fields (`title`, `ui_title`, `ui_label_ru`, `body`, `text_verbatim`): digit-glued Cyrillic tokens, mixed Latin/Cyrillic homoglyphs, replacement chars, and known 1885 PSZRI OCR garble patterns.
5. **P5 (`P5_FALSE_FULL_TEXT_BADGE_ON_EXCERPT` / `P5_EXCERPT_FLAG_MISSING_3055`):** Zero false «Полный текст» badges on `excerpt_only` acts (explicitly allowing negated labels like «не полный текст Устава» and requiring `excerpt_only: true` on short PSZRI №3055).

## Commands
```bash
# Self-test (synthetic clean 241-act baseline + 8/8 RED mutations)
python3 -O scripts/verify_historical_1885_corpus_purity.py --self-test

# Repository gate against priv/historical_1885/
python3 -O scripts/verify_historical_1885_corpus_purity.py --repo-root .

# Explicit corpus file check with JSON output
python3 -O scripts/verify_historical_1885_corpus_purity.py --corpus-path priv/historical_1885/imperial_year_1885_scenario_v1.json --json
```
