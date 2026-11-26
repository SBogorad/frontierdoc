# FrontierDoc v56.0.0 — Модуль «Архимеда»: Экран «Мой день без рутины» + офлайн-симулятор масштаба

**Автор модуля:** Главный Архитектор-Верификатор «Архимед» (Clean-Room, MIT)  
**Основание:** Техническое задание на веху `v56.0.0` ([№153](https://docs.google.com/document/d/1RCR1eqcwb6aw5gsxG3MpU1Ma7QuApB4zs6CTyfxR-yg/edit))  
**Зависимость:** `priv/ui/potential_guard.js` (`window.FrontierPotentialGuard`) из пакета «Эгиды» `frontierdoc_aegis_v56_0_potential_and_overload_guard.zip`  
**Замороженный Слой I (`src/*.gleam`, `formal/FrontierDocInvariants.lean`):** **0 изменений**.

## Состав пакета (`frontierdoc_archimedes_v56_0_day_without_routine_ui.zip`)
1. `priv/ui/day_without_routine_panel.js` — автономная IIFE-панель «Мой день без рутины» (0 внешних зависимостей, кнопка в левом нижнем углу — не конфликтует с «Инспектором решений» справа, адаптивная вёрстка для PWA и Android APK):
   - вкладка **«Мой день (3 задачи)»**: до 3 главных задач дня под сильные стороны и зону роста (`recommendTasks`), блок **«Снятая рутина»** (`routine_offload` + `saved_routine_min`), шкала загрузки смены с потолком 85% и живые кнопки проверки `focus_window_protected` / `overload_cap_exceeded` (`evaluateAssignment`);
   - вкладка **«Масштаб до 700 тыс.»**: ползунок `1 000 → 10 000 → 700 000` сотрудников + быстрые пресеты и мгновенный локальный расчёт высвобожденных часов, рублей (`₽`) и эквивалента FTE в авиарежиме;
   - вкладка **«Баланс команды»**: живой прогон `checkTeamFairness` (`skew_limit = 1.35`) на сценариях «Перегрузка звезды» и «Сбалансированная смена».
2. `ui/src/scale_routine_simulator.mjs` — чистый ESM-модуль расчёта масштаба и сборки ViewModel (`simulateEnterpriseScale`, `buildDayPlanViewModel`) для переиспользования и тестирования.
3. `scripts/test_day_without_routine.mjs` — 8 автономных автотестов в Node.js против реального `priv/ui/potential_guard.js` (`DAY_WITHOUT_ROUTINE_TEST_OK 8/8`).

## Интеграция для Zed (3 шага в `release/v56.0.0`)
1. Распаковать пакет «Эгиды» и этот пакет в корень ветки `release/v56.0.0`:
   ```bash
   unzip -o frontierdoc_aegis_v56_0_potential_and_overload_guard.zip -d .
   unzip -o frontierdoc_archimedes_v56_0_day_without_routine_ui.zip -d .
   ```
2. Подключить два скрипта в `priv/ui/app.html` (и при желании в `priv/ui/index.html`) и добавить оба файла в precache `priv/ui/sw.js`:
   ```html
   <script src="/app/static/potential_guard.js"></script>
   <script src="/app/static/day_without_routine_panel.js"></script>
   ```
3. Прогнать автотесты Node.js:
   ```bash
   node scripts/test_potential_guard.mjs
   node scripts/test_day_without_routine.mjs
   ```
