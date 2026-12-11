# Laplace Handoff — Wave 2.3a: Typed ActionCard Contracts & S-16 Benchmark Corpus (`r1`)

**Основание:** Решение «Эгиды» от 2026-12-11, раздел 4 («Типизированный Generative UI (ActionCard) и автоматический бенчмарк-контур S-16»).
**Ветка:** `dev/v0.1.0`, `VERSION=0.1.0`, `BUILD_APK=0`, `0` байт diff в `src/`, `lib/`, `priv/ui/`, `contracts/gates_registry_v1.json`.
**База:** `frontier_doc_open_enterprise_v0_1_0_russian_ui.zip` (SHA-256 `5b8d382113e9211b4defd8c0f56277b54099761ca0ba3816ead17c1e1906dc31`).

## Состав пакета (100% аддитивный, 0 коллизий)
1. `packages/shared_contracts/src/frontierdoc_shared_contracts/action_cards.gleam` — алгебраические типы `ActionCardKind` (`S01DraftCard`, `GroupPermissionDiffCard`, `S16ImpactSliceCard`), `ActionCardAction` (без конструкторов `SignDocument`/`AutoSign`/`PhysicalDelete`), `validate_action_card` (0 сырого HTML/JS, обязательный `dlp_verified`, запрет автоподписи 63-ФЗ / МЧД 003, чистые русские заголовки).
2. `packages/shared_contracts/test/action_cards_test.gleam` — 7 unit-тестов Gleam (BEAM + JS), автоматически подхватываются `gleeunit`.
3. `formal/ActionCardAndS16BenchmarkInvariants.lean` — 5 конструктивных теорем Lean 4.9.0 (`AC-01`..`AC-05`), без внешних импортов и без заглушек.
4. `contracts/action_card_contract_v1.json` — машиночитаемый wire-контракт для Архимеда (Lustre 5) и Zed (Elixir).
5. `contracts/s16_benchmark_corpus_v1.json` — 25 эталонных сценариев S-16 по 5 категориям (`direct_impact`, `human_gate_63fz`, `dlp_152fz_zero_leak`, `acl_intergroup_isolation`, `reimport_manual_edit_diff`) с порогами `precision >= 8500 bps`, `recall >= 8500 bps`, `pii_leaks == 0`, `acl_violations == 0`, `human_gate_violations == 0`.
6. `scripts/s16_benchmark_runner.py` — fail-closed раннер бенчмарка (`--self-check` гоняет эталон + 5 RED-мутантов, `--predictions <file.json>` оценивает прогон LLM/T4).
7. `scripts/verify_w2_3a_action_cards_and_s16_benchmark.py` — верификатор пакета (`--require-lean`, 12/12 RED→GREEN контролей).

## Команды проверки (Гермес / Zed)
```bash
cd packages/shared_contracts && gleam test --target erlang && gleam test --target javascript
python3 -O scripts/verify_w2_3a_action_cards_and_s16_benchmark.py --require-lean
python3 -O scripts/audit_lean_nontriviality_v66.py .
```
