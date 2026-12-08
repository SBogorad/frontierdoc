# Закрытие замечания Омы (Отчёт №881): семантический и живой гейт паритета витрины (`v66.6.0`)

**Пакет:** `laplace_v66_6_0_site_parity_semantic_gate` (Слой II, 0 правок в `src/` и защищённых гейтах ADR-007, Clean-Room MIT).

## 1. Какие 4 дефекта из Отчёта №881 закрываются

1. **Семантическая проверка вместо `version in text` (`scripts/verify_v66_6_0_site_parity_semantic.py`):**
   - Проверяет первое вхождение версии строго внутри секции `## Статус` файла `site/index.md` (ловит расхождение `Актуальный релиз: v66.5.1` vs `Текущая версия — v66.3.3`).
   - Если вверху оставлена строка `Актуальный релиз:`, сверяет и версию, и имя ветки `release/vX.Y.Z` (ловит обратное расхождение, наблюдавшееся в `v66.2.1`).
   - Проверяет первое вхождение версии в блоке `## Текущий релиз` файла `site/releases.md` (до первого `### ` предыдущего релиза), а не просто наличие подстроки внизу файла.
2. **Единый источник истины вместо ручной правки двух строк (`scripts/sync_site_release_ssot.py`):**
   - Генерирует `site/_data/release.yml` из `VERSION` (`version`, `tag`, `branch`).
   - В `site/index.md` и `site/releases.md` достаточно либо оставить один блок `## Статус` (удалив дубль на строке 8), либо использовать Liquid-подстановку `{{ site.data.release.version }}` и `{{ site.data.release.branch }}` — гейт поддерживает оба режима и ловит рассинхрон `_data/release.yml`.
3. **Проверка реально опубликованного сайта (`--live-url`):**
   - `python3 scripts/verify_v66_6_0_site_parity_semantic.py --repo-root . --live-url https://bogorad.gitverse.site/frontierdoc/` скачивает живую HTML-страницу, очищает теги и сверяет заголовок `Текущая версия` с `VERSION` (мгновенно ловит заморозку витрины на `v54.2.0`).
4. **Двойное подключение в CI и консолидация ветки GitVerse Pages (действия для Zed / Гермеса):**
   - Подключить гейт одновременно в `.github/workflows/ci.yml` и в `scripts/deepseek_flash_build_verify.sh` (проверяется флагом `--check-ci-wiring`).
   - В релизе `v66.6.0` закрыть дыру в `site/index.md` (`66.4.0`, `66.4.1`, `66.5.0`, `66.5.1` -> `66.6.0`), свести три замороженные ветки (`docs/site-v54-pages`, `docs/site-history-v53.3.2`, `docs/site-v54.2.0-history`) к единой канонической ветке публикации GitVerse Pages и добавить шаг публикации витрины при выпуске релиза.
   - По отдельной карточке ADR-007 (с одобрения Эгиды) `aegis_tamper_and_hygiene_gate.py::check_site_parity` может делегировать проверку напрямую в `verify_v66_6_0_site_parity_semantic.py`.

## 2. Команды проверки

```bash
python3 scripts/verify_v66_6_0_site_parity_semantic.py --self-test
python3 scripts/sync_site_release_ssot.py --self-test
python3 scripts/verify_v66_6_0_site_parity_semantic.py --repo-root . --live-url https://bogorad.gitverse.site/frontierdoc/
```
