# Карточка: расширение детектора гейтов и подключение Tamper Guard (v66.3.3)

**Дата:** 05.12.2026
**Затрагиваемые файлы:** `scripts/verify_gates_wired.py`, `Makefile`, `scripts/deepseek_flash_build_verify.sh`
**Основание:** разбор Zed №758 (пункты 3.1 и 4), постановление «Эгиды» №749 (гигиена).

## Проблема

`verify_gates_wired.py` проверял только имена `verify_*.py` и `test_*.mjs`. Любой
новый гейт с другим именем (`verdict_binding.py`, `*_gate.py`) не проверялся
вовсе — то есть мог быть декорацией: скрипт есть, но никто его не вызывает.

## Что сделано

1. `NAME_RE` расширен: `verify_*.py`, `test_*.mjs`, `*_gate.py`, `*_verify.py`, `verdict_*.py`.
2. `wired_names()` теперь читает и `Makefile`: часть гейтов подключена именно там
   (`dlp_cleanroom_gate.py`, `verify-wiring`), и прежний детектор давал на них
   ложное срабатывание.
3. Добавлен `--self-test` — негативный самотест детектора (6 имён обязаны
   распознаваться как гейты, 5 — нет). Без самотеста сам детектор был бы такой же
   декорацией.
4. `aegis_tamper_and_hygiene_gate.py` (защищён ADR-007) подключён в
   `verify-release` шагом [2.4/5] — на распакованном ZIP, где он проходит.
   Раньше Tamper Guard не вызывался ни в конвейере, ни в CI, ни в Makefile.
5. Два исторических скрипта v54 (`v54_2_sync_verify.py`, `v54_route_verify.py`)
   внесены в `ALLOW_UNWIRED` с честной причиной: на текущем дереве они
   возвращают `rc=1` (устарели) и в конвейер не входят. Это техдолг, а не
   «проверено».

## Проверка

- `verify_gates_wired.py --self-test` → `PASS detected=6/6 ignored=5/5`.
- `verify_gates_wired.py` → `GATES_WIRED_OK: 66 подключено, 9 с объяснённой причиной`
  (было 60/7 — то есть 6 гейтов и 2 категории раньше не проверялись вовсе).
- `aegis_tamper_and_hygiene_gate.py` на распакованном ZIP v66.3.2 → все контуры PASS.

## Откат

Вернуть `NAME_RE` к `^(verify_.*\.py|test_.*\.mjs)$`, убрать `MAKEFILE` из
`wired_names()`, удалить `--self-test` и шаг [2.4/5] в `Makefile`.
