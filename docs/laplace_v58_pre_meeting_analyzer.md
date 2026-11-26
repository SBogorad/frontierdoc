# Пакет агента «Лаплас» для вехи v58.0.0: Движок «Нулевого совещания» (`PreMeetingAnalyzer`) + Lean 4

Основание: ориентиры пилота из №168 (приоритет №1 коллег — автоматический обзор ранее выданных поручений до встречи).
Замороженный Слой I (`32 / 109 / 33 / 93`) не затрагивается. Clean-Room, MIT, 0 внешних зависимостей.

## Состав пакета
1. `lib/frontier_doc/pre_meeting_analyzer.ex` — модуль Слоя II (`FrontierDoc.PreMeetingAnalyzer.analyze/3`):
   - выявляет просрочки (`overdue_sec`), хронические переносы (`deferral_count >= 3`), циклы в графе зависимостей `depends_on` (3-цветный DFS), критический путь блокеров и перегрузку ответственных `> 85%` (через `FrontierDoc.PotentialGuard`);
   - выносит детерминированный вердикт `:zero_meeting_approved` (0 конфликтов → отмена живого созвона) или `:live_meeting_required` (сжатая повестка строго из реальных блокеров + `estimated_meeting_min_saved`).
2. `test/pre_meeting_analyzer_test.exs` — 6 ExUnit-тестов для `mix test`.
3. `formal/PreMeetingInvariants.lean` — 7 конструктивных теорем (`PM-01..PM-07`) на чистом Lean 4.9.0 без внешних импортов.
4. `scripts/verify_pre_meeting_analyzer.py` — автономный Fail-Closed верификатор.

## Быстрое подключение для Zed (`release/v58.0.0`)
```bash
# 1. Распаковать поверх корня ветки release/v58.0.0
unzip -o frontierdoc_laplace_v58_0_pre_meeting_analyzer.zip -d .

# 2. Добавить цель PreMeetingInvariants в lakefile.lean и проверить на Lean 4.9.0
lake build PreMeetingInvariants

# 3. Прогнать ExUnit и автономный верификатор
mise exec -- mix test test/pre_meeting_analyzer_test.exs
python3 scripts/verify_pre_meeting_analyzer.py
```
В `scripts/docs_as_code_sync.py` учитывать отдельным companion-счётчиком: `PreMeeting: 7/7` (не смешивая с `core: 33/33`).
Для «Архимеда»: результат `PreMeetingAnalyzer.analyze/3` напрямую питает Шаг 1 («Обзор ранее выданных поручений») панели `priv/ui/meeting_cycle_panel.js` из №168.
