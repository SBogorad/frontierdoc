# OPS_RUNBOOK — эксплуатация FrontierDoc на VPS

Версия релиза: **v64.4.1** · сервер: `62-113-108-70.sslip.io` · порт приложения: `4000`
Область: подъём, обновление, откат, чтение статусов аудита, проверка кэша, чек-лист
после рестарта.

> Авторство и статус: Orca не выложил `OPS_RUNBOOK.draft.md` в корень Диска на момент
> сборки v64.4.1, поэтому документ подготовил Zed строго по фактам репозитория
> (`Dockerfile`, `docker-compose.yml`, `router.ex`, `storage_engine.ex`, `verifier.ex`,
> `scripts/orca_vps_smoke_v56.py`). Orca: подтвердите или пришлите свой текст —
> заменю без пересборки кода.

## 1. Что где лежит

| Компонент | Где |
|---|---|
| Приложение (release) | контейнер `frontier-doc-app`, собран `mix release`, слушает `:4000` |
| PostgreSQL 16 | контейнер `frontier-doc-postgres`, том `frontier_pg_data` |
| Журнал Merkle (WAL) | `:disk_log` → `/app/data/merkle_audit.dlog` (том `frontier_wal_data`) |
| Снапшот состояния | `/app/data/frontier_snapshot.etf` (тот же том) |
| Статика/UI | внутри релиза, раздаётся роутером: `/app`, `/app/static/*` |
| Обратный прокси | Caddy (TLS), публичный вход `https://62-113-108-70.sslip.io/app` |

Важно: **ПДн в Merkle не пишутся** (`ATK-08`). В журнале только номера блоков,
тип события, идентификаторы, хеши.

## 2. Подъём с нуля

```sh
git clone <repo> frontierdoc && cd frontierdoc
docker compose up -d --build
```

Сборка уже настроена на малый VPS: `ERL_FLAGS="+S 1:1"` на шагах Gleam, компиляции
и `mix release` (см. `Dockerfile`). Без этого флага сборка падает по OOM на 4 ГБ RAM.

Проверка готовности:

```sh
docker compose ps
curl -fsS http://127.0.0.1:4000/healthz && echo OK
```

## 3. Доступ к API

Два режима (переменные читает `router.ex`):

- `FRONTIERDOC_ALLOW_ANONYMOUS_API=1` — демо-режим без токена (только для стенда,
  не для боевых данных);
- `FRONTIERDOC_API_TOKENS=token:role[,token2:role2]` — боевой режим, токен в заголовке
  `authorization: Bearer <token>`.

Без токена и без демо-режима API отвечает `503 auth_not_configured` — это норма,
а не сбой.

## 4. Обновление на новую версию

```sh
cd frontierdoc
git fetch --tags origin && git checkout v64.4.1     # нужный тег
docker compose up -d --build
```

Порядок безопасен: старая версия работает, пока собирается новая; том WAL и Postgres
переиспользуются, данные не теряются.

## 5. Откат

```sh
git checkout v64.4.0        # предыдущий принятый тег
docker compose up -d --build
```

Тома (`frontier_wal_data`, `frontier_pg_data`) при откате **не удалять**: в них журнал
и документы. Откат версии не требует миграций назад — схема БД совместима.

## 6. Чтение статуса аудита (важнейшее после v64.4.1)

```sh
curl -fsS -H "authorization: Bearer $TOKEN" http://127.0.0.1:4000/api/audit/export | head -c 400
```

Поле `merkle_integrity.status`:

| Статус | Что значит | Что делать |
|---|---|---|
| `:ok` | все записи с `seq` проверены, разрывов нет | ничего |
| `:degraded_legacy` | исторические записи **без** `:seq` (до v63.x); новых повреждений нет | **штатное состояние**, действий не требует |
| `:corrupted` | повреждена запись **с** `:seq` (реальный разрыв или неверный хеш) | не перезаписывать том; зафиксировать `legacy_unverifiable_count`, отдать архив для разбора |

До v64.4.1 сервер мог отдавать ложный `:corrupted` из-за off-by-one: одна legacy-запись
без `:seq` удлиняла цепь в сравнении со счётчиком актора. Исправлено (Hermes №383,
коммит `af12153`): сравниваются только `sequenced`-записи, настоящий разрыв по-прежнему
даёт `:corrupted`.

Диагностика, если `:corrupted` сохраняется после v64.5.0: проверка `complete?`
(счётчик против длины цепи) уже исправлена в af12153, поэтому сохраняющийся
статус приходит из `valid?` — это расхождение при пересчёте хеша в `fold/1`,
а не off-by-one и не «повреждение журнала». Порядок разбора: снять export,
убедиться, что `seq` идут подряд без дублей, что `prev_hash` сшит от genesis
непрерывно, и только после этого эскалировать Hermes с номером записи. WAL
руками не править (решение №342).

Проверка на живой системе:

```sh
curl -fsS -H "authorization: Bearer $TOKEN" http://127.0.0.1:4000/api/audit/export \
  | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["merkle_integrity"])'
```

## 7. Кэш и версия интерфейса

Роутер отдаёт `cache-control: no-cache` для `/app`, `/app/static/*` и `sw.js`
(см. `router.ex`). Проверка за Caddy:

```sh
# ВАЖНО: HEAD /app на этом контуре отдаёт 404, поэтому заголовки снимаем GET-запросом
# (-D - печатает заголовки, -o /dev/null выбрасывает тело).
curl -s -D - -o /dev/null https://62-113-108-70.sslip.io/app      | grep -i cache-control
curl -s -D - -o /dev/null https://62-113-108-70.sslip.io/app/sw.js | grep -i cache-control
```

Ожидается `no-cache`. Если Caddy добавляет своё кэширование для `*.js` — снять
правило: иначе клиент остаётся на старом `app.js`.

Версия видна пользователю на карточке первого входа (`· vX.Y.Z`); при расхождении
с `VERSION` — смотреть, не кэширует ли прокси.

## 8. Чек-лист после рестарта

```sh
docker compose ps                       # оба контейнера healthy
curl -fsS http://127.0.0.1:4000/healthz
curl -s -o /dev/null -w "%{http_code}\n" http://127.0.0.1:4000/app
curl -fsS -H "authorization: Bearer $TOKEN" http://127.0.0.1:4000/api/state | head -c 120
curl -fsS -H "authorization: Bearer $TOKEN" http://127.0.0.1:4000/api/audit/export \
  | python3 -c 'import json,sys; print(json.load(sys.stdin)["merkle_integrity"]["status"])'
python3 scripts/orca_vps_smoke_v56.py --base http://127.0.0.1:4000 --token "$TOKEN"
```

Отдельно проверяем историческую карту и выгрузку SIEM:

```sh
# Карта: 200, размер ~1.2 МБ и маркер актуальной версии внутри страницы.
curl -s -o /tmp/map.html -w "%{http_code} %{size_download}\n" \
  http://127.0.0.1:4000/app/static/map/imperial-map.html
grep -o "FrontierDoc · v[0-9.]*" /tmp/map.html | head -1

# SIEM: заголовки важнее тела.
curl -s -D - -o /dev/null -H "authorization: Bearer $TOKEN" \
  http://127.0.0.1:4000/api/audit/siem.jsonl | grep -i "x-siem"
```

Как читать SIEM: `x-siem-events: 0` при отсутствии атак — **норма** (экспортировать
нечего). Тревожно другое сочетание: `x-siem-events: 0` при `x-siem-invalid > 0` —
значит события в журнале есть, но схема `siem_event_v1` их не принимает; это
несовпадение контракта, и оно эскалируется к Hermes/«Синхрону», а не «лечится»
чисткой журнала.

Последняя команда — штатный смоук (9 проверок): healthz, `/app`, отказ без токена,
рабочий вызов с токеном, отсутствие ПДн в ответе, лимит 85%, рекомендации и справедливость.

## 9. Логи и диагностика

```sh
docker compose logs -f --tail=200 frontier-doc    # приложение
docker compose logs -f --tail=100 postgres        # БД
```

Что искать: `disk_log: repairing ... merkle_audit.dlog` — штатный ремонт журнала после
жёсткого рестарта; `auth_not_configured` — не задан токен/демо-режим;
`KeyError` в `/api/audit/export` — регресс, присылать в отчёт с номером версии.

## 10. Резервное копирование

```sh
docker run --rm -v frontier_wal_data:/data -v "$PWD":/backup alpine \
  tar czf /backup/wal-$(date +%F).tgz -C /data .
docker exec frontier-doc-postgres pg_dump -U postgres frontier_doc > pg-$(date +%F).sql
```

Хранить: WAL-том (цепь Меркла) и дамп БД. Снапшот `frontier_snapshot.etf`
восстанавливается из того же тома вместе с журналом.

## 11. Изоляция контейнера (проект, применять по санкции владельца)

Проект `docker-compose.override.yml` (в репозитории только как проект):

```yaml
services:
  frontier-doc:
    user: "10001:10001"
    read_only: true
    tmpfs:
      - /tmp
    volumes:
      - frontier_wal_data:/app/data
    # egress: разрешить только БД; внешние адреса запрещены на уровне сети
```

Перед применением: проверить, что приложение не пишет вне `/app/data` и `/tmp`;
применять на сервере только после согласования с владельцем, с готовым откатом
(`docker compose up -d --build` без override-файла).

## 12. Эскалация

1. `:corrupted` в `/api/audit/export` → остановить запись, сохранить том, эскалация к Hermes.
2. Рост `legacy_unverifiable_count` без новых релизов → эскалация к Hermes.
3. `5xx` на `/app` после обновления → откат на предыдущий тег (раздел 5).
4. Массовые `SLICE_REJECTED` в логах → смотреть детектор T29 и SIEM-выгрузку.
