# BUILD_RULES.md — короткий свод правил сборки и приёмки (Quality Gates #322)

Действует вместе с `AGENTS.md`. Здесь только то, что ломалось в истории проекта.
Дата: 2026-11-27. База: v63.1.1 (`1130dfb`, Aegis #342).

## 1. Одна команда проверки — обязательна перед сдачей любой задачи

```sh
python3 scripts/docs_as_code_sync.py            # паритет SPEC <-> Gleam <-> тесты
python3 scripts/check_architecture_gates.py --root .   # заморозка Слоя I, FAB, cap sync, Clean-Room
python3 scripts/check_architecture_gates.py --root . --zip <release.zip>   # для релизного ZIP
mise exec -- mix compile --warnings-as-errors && mise exec -- mix test
```
Код возврата каждого шага — `0`. Любое другое — задача не сдана. `|| echo` и `|| true` запрещены.

## 2. Слой I заморожен

Граница: `src/frontier_rules/**` (34 файла Gleam) и `formal/FrontierDocInvariants.lean`.
Хеши — в `config/layer1_freeze_manifest.json`. Правка, удаление или добавление файла
в этой границе без явной разблокировки владельца и «Эгиды» валит сборку.
Разблокировка: файл `config/layer1_unlock.token`, значение передаётся в
`--allow-layer1-unlock`. Файл токена создаёт только владелец.
Lean-компаньоны (`formal/*Invariants.lean`, кроме ядра) добавлять можно — это не Слой I.

## 3. Мутационный прогон нельзя прерывать

`mutation_verify.py` по очереди вносит мутации в файлы Слоя I и восстанавливает их.
**Антипример (27.11.2026):** конвейер прервали посреди шага мутаций — в
`agent_autonomy_frontier.gleam` осталось `tokens_exceeded = False`. Файл восстановили
из git; в коммит не попало.
Правило: после любого прогона с мутациями — `git diff --stat HEAD -- src/ formal/` — пусто.

## 4. Интерфейс — STATIC_ONLY

Без плавающих кнопок (FAB). `position:fixed` разрешён только для панелей, drawer'ов,
сообщений. Страж ловит FAB-правила в `priv/ui/app.css`, `index.html`, `app.html`.

## 5. Дубликаты `cap sync` не попадают в релиз

`deploy/mobile/android/app/src/main/assets/public/` создаётся командой `cap sync`
и находится в `.gitignore`. В release-ZIP этих файлов быть не должно (исключены в
`scripts/source_tree_hash.py`). Сам APK их содержит — это нормально.
**Антипример:** ZIP v62.0.0 содержал 31 такой файл (Акт #293).

## 6. Clean-Room

Единый список закрытых терминов — `check_open_product_clean_room()` в
`scripts/docs_as_code_sync.py`. Страж использует тот же шаблон. Второй список не заводить.
`SAP Logon` — не закрытый бренд, а назначение Фронтира №17 (импортозамещение).

## 7. Бэкенд (Hermes)

Работа — строго в отдельном git worktree. Старые записи WAL читаются через `Map.get`
(антипример: `KeyError :seq` №312, `KeyError :prev_hash` №338). Возвращать `:ok` при сбое
целостности запрещено (антипример: `merkle_integrity.status` из ETS-кэша, №312).
ИИ-агенты не подписывают юридические акты (`SIGNATORY_NOT_HUMAN`).

## 8. Ресурсы ноутбука

BEAM-планировщики ограничены: `ERL_FLAGS="+S N:1"` в обоих скриптах, по умолчанию `2`,
потолок `4` (`FRONTIER_SCHEDULERS`). Dockerfile использует `+S 1:1`.

## 9. Тулчейн

Единственный источник версий — `mise.toml` (erlang 27.2, elixir 1.18.2-otp-27,
gleam 1.19.2, bun 1.4.2, node 26.13.1). Сверен с `Dockerfile`. При смене версии менять
оба файла. Второй файл `.mise.toml` не заводить.

## 10. Кэш браузера

`/`, `/app`, `/app/sw.js` отдаются с `cache-control: no-cache`. Статика —
Stale-While-Revalidate. Перезагрузка на `controllerchange` — один раз на вкладку и
не при открытой форме.
