# FrontierDoc v60.0.0 — Historical PSZRI/MPS Entity & Problem Miner (`Laplace`)

Built directly for Nestor's real historical corpus (`#203`, `imperial_mps_full_texts_corpus.zip` / `imperial_mps_structured_v1.zip`).
100% Clean-Room MIT, Zero-PII, zero external Python dependencies, Layer I (`ADR-001`) untouched.

## Run on Nestor's Full Corpus (1 command)
```bash
python3 scripts/pszri_entity_and_problem_miner.py \
  --input imperial_mps_full_texts_corpus.zip \
  --out-report imperial_problem_report_v1.json \
  --out-vectors historical_differential_vectors_v1.json
```

## Integration for Zed (`release/v60.0.0`)
1. Unpack into repo root.
2. Add `HistoricalCorpusInvariants` target to `lakefile.lean` (`7/7` theorems `HC-01..HC-07`, bringing total Lean 4.9.0 count from `94` to **`101` theorems**).
3. Run `python3 scripts/verify_imperial_entity_miner.py` (`V60_IMPERIAL_MINER_VERIFY_PASS`).
