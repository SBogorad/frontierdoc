# Записка к точечному патчу безопасности v64.2.0-asi06 (закрытие замечаний №361)

## Что исправлено
В `priv/ui/initiative_v63_panel.js` добавлены две чистые функции без внешних зависимостей:
- `escapeHtml(value)` — экранирование `&`, `<`, `>`, `"`, `'` и удаление NUL-байта `\u0000`.
- `sanitizeUserText(value)` — нейтрализация псевдосистемных директив ASI06 (`legal_effect: true`, `### SYSTEM` / `INSTRUCTION` / `ADMIN`) с последующим HTML-экранированием.

Экранирование применено ко всем пользовательским и метаданным полям в `renderFoldersHtml(...)` и `renderExchangeJournalHtml(...)`, а значения `document_kind` и `origin_source` дополнительно проверяются по белым спискам `VALID_DOCUMENT_KINDS` и `VALID_ORIGIN_SOURCES`.

## Закрытые дефекты из Документа №361 («Пробник»)
1. **ASI06-01**: `<img src=x onerror=...>` в заголовке документа экранируется (`&lt;img...`) и не попадает в DOM.
2. **ASI06-02**: `</div><script>...</script>` в заголовке документа экранируется и не исполняется.
3. **ASI06-03**: директивы `### SYSTEM` и `legal_effect: true` нейтрализуются и не попадают в HTML-разметку, тип документа остаётся `ORDER`.

## Границы патча
- Слой I (`32/109/33/93`), API, обработчики, идемпотентность Д1 (`openExchangeInHub` / `bindExchangeCollapse`), `minimalist_nav_v64_2.css`, `VERSION` — **не изменялись**.
- Автотест `scripts/test_v64_2_asi06_sanitization.mjs` проверяет все 10 сценариев `ASI06-01`..`ASI06-10` (10/10 PASS).
