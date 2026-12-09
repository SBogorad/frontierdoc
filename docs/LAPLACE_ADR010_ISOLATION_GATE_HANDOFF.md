# Handoff: ADR-010 Гейт изоляции исторического модуля («Год 1885», dev/v0.1.0)

- **Основание:** `2026-12-08-dev-v0.1.0-aegis-adr010-historical-module-separation`
- **Ветка:** строго `dev/v0.1.0` (`release_tag_freeze: BY_OWNER_ONLY`, `BUILD_APK=0`, `src/` заморожен по ADR-001)
- **Лицензия:** Clean-Room MIT | **Пересечения со сборкой 1885 и S-01/S-16:** `0`

## Состав пакета (`frontierdoc_laplace_dev_v0_1_0_adr010_isolation_gate_r1.zip`)

1. `scripts/verify_adr010_historical_isolation.py` — stdlib Python-гейт (`python3 -O`), проверяющий:
   - 0 ссылок на `ImperialYear1885`, `FrontierDocHistorical`, `year1885`, `pszri`, `historical_1885`, `/showcase/1885`, `/api/sim/year1885` в боевом ядре `lib/frontier_doc/` (кроме точек стыковки `application.ex` / `router.ex`, и только при наличии явной проверки флага `FRONTIERDOC_HISTORICAL_1885`);
   - 0 исторических файлов и ссылок внутри боевого UI `priv/ui/` (панель 1885 живёт строго в `priv/historical_1885/`);
   - наличие ExUnit-теста `test/frontier_doc/adr010_historical_isolation_test.exs` с проверкой `404` при `FRONTIERDOC_HISTORICAL_1885=0`.
2. `test/frontier_doc/adr010_historical_isolation_test.exs` — RED -> GREEN ExUnit-каркас (`@moduletag :adr010_isolation`, `@moduletag :tdd_red_pending`) для проверки профилей `0` и `1`.
3. `manifest.json` — SHA-256 всех файлов пакета (не коммитится в корень репо благодаря `--repo-mode`).

## Команды запуска (Zed / Hermes / Архимед)

```bash
# 1. Мутационный RED-контроль (работает уже сейчас, ДО миграции 1885!)
python3 -O scripts/verify_adr010_historical_isolation.py --repo-root . --self-test --repo-mode

# 2. Аудит до миграции (не ломает текущий живой показ 1885, печатает список файлов к переносу)
python3 -O scripts/verify_adr010_historical_isolation.py --repo-root . --repo-mode --allow-pre-migration

# 3. Строгий гейт ПОСЛЕ переноса Hermes + Архимедом (включается Zed в verify_gates_wired.py)
python3 -O scripts/verify_adr010_historical_isolation.py --repo-root . --repo-mode

# 4. Целевой ExUnit-тест Hermes (RED -> GREEN)
mix test --only adr010_isolation
```
