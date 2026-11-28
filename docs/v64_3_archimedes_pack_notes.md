# Интеграционная записка пакета «Архимеда» v64.3.0 (AI Firewall M2 + TCO / бюджет внимания + UI «Кабинета чина» №366)

## Состав пакета (8 файлов)
1. `lib/frontier_doc/ai_firewall.ex` — серверный шлюз AI Firewall (вход `data != instruction`, allowlist инструментов с `FW-F01` / `FW-F02` / `FW-F03`, выходное маскирование секретов и ПДн с SIEM-событием `frontierdoc_siem_event_v1`, расчёт стоп-фактора TCO).
2. `config/ai_firewall_policy_v64_3.json` — политика fail-closed, белый список 7 инструментов, запрещённые инструменты и пороги TCO / бюджета внимания.
3. `priv/ui/ai_firewall_tco_widget.js` — виджет «AI Firewall (M2) · Бюджет внимания и TCO / стоп-факторы» внутри панели «Цифровые помощники (Агенты)» (`#fd-agent-exchange-journal`), без нарушения идемпотентности Д1.
4. `priv/ui/tabel_cabinet_v64_3.js` — UI-часть «Кабинета чина по Табелю о рангах» (11 ролей, 3 среза «Входящие / На подпись / Исходящие», пастельная валидация `INSUFFICIENT_TABEL_RANK` / `SIGNATORY_NOT_HUMAN`, автоподхват `correspondence_by_rank_v64_3.json` Нестора + автономная проекция по 28 указам `imperial_showcase_texts_v64.json`).
5. `priv/ui/app.html` — подключение `ai_firewall_tco_widget.js` и `tabel_cabinet_v64_3.js`.
6. `priv/ui/sw.js` — добавление обоих модулей в `PRECACHE` Service Worker.
7. `scripts/test_v64_3_tabel_cabinet.mjs` — автономный тест «Кабинета чина» (6/6).
8. `scripts/test_v64_3_ai_firewall_and_tco.mjs` — автономный тест AI Firewall, TCO и бюджета внимания (7/7).

## Неизменность границ
- Слой I (`src/frontier_rules/`, `formal/`, `priv/ui/board-core/`): **0 изменений**.
- API-роутер, `app.js`, `app.css`, `VERSION`, идемпотентность Д1, `release_version_visible`, `no_fab`, ASI06 (10/10): **сохранены и верифицированы**.
