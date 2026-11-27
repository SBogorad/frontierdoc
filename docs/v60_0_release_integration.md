# v60.0.0 — подготовка (не опубликовано)

Ветка `release/v60.0.0` от принятого `release/v59.0.2` (`4d2c2e0`). Слой I заморожен (32 / 109 / 33 / 93).

Интегрирован пакет «Лапласа» №205:
- `formal/HistoricalCorpusInvariants.lean` — 7/7 теорем HC-01..HC-07;
- `scripts/pszri_entity_and_problem_miner.py` — майнер сущностей и исторических проблем ПСЗРИ/МПС;
- `scripts/verify_imperial_entity_miner.py` — `V60_IMPERIAL_MINER_VERIFY_PASS`;
- `docs/releases/README_LAPLACE_V60_0_IMPERIAL_ENTITY_MINER.md`.

Суммарно Lean 4: **101 теорема на 9 целей** (33 + 16 + 6 + 8 + 7 + 7 + 7 + 10 + 7), 0 `sorry`.

Статус: ветка подготовлена, конвейер зелёный. Финальная сборка и публикация v60.0.0 — после патча развязки `DocumentActor` от «Архимеда» по итогам замера Orca №211 (pool_size=10 не устранил узкое место).
