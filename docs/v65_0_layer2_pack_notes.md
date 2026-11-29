# Интеграционная записка компактного пакета «Архимеда» на v65.0 (№409 / Директива №410)

## Границы и дисциплина
- Строго **1 компактный пакет** на горизонт `v65.0` (стартует после приёмки `v64.4.2` и закрытия `v64.5`).
- Историческая карта (`imperial-map.html`), Слой I (`ADR-001`) и проверяющие скрипты (`ADR-007`: `selftest.js`, `check_architecture_gates.py`, `aegis_tamper_and_hygiene_gate.py`) **не затрагиваются**.
- 0 видений `v66+`, 0 внешних исследовательских стандартов (ODCS/LinkML и т.д.).

## Состав пакета (6 файлов)
1. `config/layer2_document_schema_v65.json` — каноническая схема Слоя II: 4 базовые группы документов (без финансового класса), системные реквизиты, автоматический `mutable`, рубильник `agent_processing_allowed`, модель графа доверенностей и 3 выбора «честной сверки» импорта.
2. `lib/frontier_doc/layer2_document_and_mandates.ex` — чистый Elixir-модуль Слоя II: валидация таксономии, потоки «Инициатива / Исполнение», граф доверенностей (`No Privilege Escalation`, `SIGNATORY_NOT_HUMAN`, `AGENT_PROCESSING_FORBIDDEN`, `MANDATE_REVOKED`, `CHAIN_ISOLATED`) и алгоритм `reconcile_import/3`.
3. `priv/ui/layer2_v65_workspace_panel.js` — UX-слой «Инициатива / Исполнение», рубильник обработки агентами, UX-переключатель графа доверенностей (Режим А / Режим Б без ручных ACL) и сценарий «честной сверки» импорта. Строго `minimalist-ui`, `STATIC_ONLY`, 0 FAB, 0 `innerHTML`, 0 `alert()`, адаптив 390–412 px.
4. `priv/ui/app.html` — подключение `layer2_v65_workspace_panel.js` (+1 строка поверх `v64.4.2`).
5. `priv/ui/sw.js` — добавление `layer2_v65_workspace_panel.js` в `PRECACHE` (+1 строка поверх `v64.4.2`).
6. `scripts/test_v65_0_layer2_and_mandate_invariants.mjs` — 12 парных негативных и сквозных тестов к инвариантам графа доверенностей «Лапласа» и критерию «одного живого рабочего дня».
