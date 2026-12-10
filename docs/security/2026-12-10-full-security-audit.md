# FrontierDoc dev/v0.1.0 — полный security-аудит

Дата: 2026-12-10. HEAD при проверке: `9da2560b6c57cd77a31a1ac8bf21e67d6e5ea661`.
Метод: четыре независимых субагента (backend/API, frontend/PWA, supply chain, infra/secrets), ручная сверка, локальные Plug/ExUnit PoC, SAST, dependency audit и read-only внешние HTTPS/TCP-проверки.

**Это pre-alpha, а не production-hardened система.** До исправления High-дефектов не считать `/app` безопасным для реальных документов и персональных данных. Боевые данные и production-конфигурация не изменялись.

## 1. Подтверждённые приоритеты

| ID | Severity | Подтверждение | Проблема | Последствие |
|---|---|---|---|---|
| SEC-RBAC-01 | High | RED ExUnit + `router.ex:1276-1277,1404-1405,1434-1435,1454-1455` | Неизвестная ACL-роль молча отображается в `caesar`/`gallia` | `tester` получает лимит и подпись caesar; возможны revoke/legal_hold от чужого имени |
| SEC-MSG-01 | High | RED ExUnit + `handlers/messages.ex:44-48` | IDOR/BOLA: `participant` берётся из query | Любой валидный токен читает чужой inbox |
| SEC-MSG-02 | High | RED ExUnit + `handlers/messages.ex:24-29,68-70,143-150` | `from`/`actor` доверяются телу при отсутствии `x-participant` | Подмена отправителя и подтверждения сообщения |
| SUPPLY-NPM | High (build) | `npm audit`, lock: `tar@7.5.23`, `cross-spawn@7.0.6`, `minimatch@11.0.9` | 1 high + 1 critical + 1 low advisory в production-дереве Capacitor CLI | Риск при сборке Android/обработке недоверенных архивов; не доказан runtime web exploit |
| SUPPLY-CI | High (CI) | `.github/workflows/ci.yml:29` | `curl … | sh` исполняет удалённый код до гейтов | Компрометация CI и подмена тулчейна/артефактов |
| SUPPLY-ATTEST | High (release) | `release_artifact_finalize.sh:24-27` | Верификация аттестации зависит от успеха `--help` | Сломанный helper тихо отключает проверку перед подписью ZIP |
| DEPLOY-DB | High при использовании compose | `docker-compose.yml:7-11,35` | Пароль postgres/postgres и публикация 5432 | При доступности порта — полный доступ к БД |
| SEC-RTC-01 | Medium | RED ExUnit + `webrtc_signaling.ex:79-96,143-164`; `router.ex:1758-1765` | Повторный join перезаписывает peer_id и pubkey | Подписанный ключом атакующего SDP доставляется от имени жертвы |
| SEC-IDEM-01 | Medium | RED ExUnit + `idempotency_plug.ex:30-80,102-106` | Ключ не включает actor/body; cap вытесняет только expired | Межпользовательский replay, подавление мутации, рост ETS |
| WEB-SYNC | Medium при включённой sync | `sync_settings_panel.js:10-17,54-61`; `offline_shim.js:254-259` | Произвольный http(s) origin + Bearer + raw HTML URL | Утечка токена/документов на настроенный хост; self-XSS |
| S01-AUTHZ | Medium, latent | `handlers/s01_s16_api.ex:310-322` | `X-Actor`/`X-Mandate` задают полномочия | Станет эксплуатируемым при появлении документов в store |
| WEB-XSS | Low/Medium | static RED + `index.html:3462,4916-4921,5615,5682,6118-6128,6407-6410` | Несколько raw `innerHTML` sinks | Сейчас преимущественно self-XSS; при серверном источнике станет stored XSS |
| XFF-QUOTA | Low/Medium | `router.ex:1260-1271` | Первый XFF участвует в quota key | Возможен обход квоты демо-AI при доступном backend |
| ZIP-RUNNER | Medium, latent | `run_all_laplace_gates.py:65-77,93` | Голый `extractall`, затем исполнение файла пакета | ZIP-slip/symlink/RCE при ручном `--zips-dir` |
| DEPLOY-SYSTEMD | Medium | `deploy/frontier-doc.service:7-14` | `mix run` без sandbox/hardening | Больший impact при компрометации service user |

## 2. Точные сценарии атаки и исправления

### 2.1. Эскалация привилегий

PoC: Bearer с ролью `tester`, `POST /api/dispatch` с amount 500000 и target PROV-GALLIA. Фактически получен `result=broadcasted`; ожидаемый безопасный результат — каратин/403, не caesar.

Исправление: явный server-side mapping token → domain role, fail-closed `403 DOMAIN_ROLE_UNMAPPED`; удалить fallback на caesar/gallia во всех четырёх обработчиках. Тест `SEC-RBAC-01` уже добавлен.

### 2.2. Сообщения

PoC подтвердил: второй токен читает inbox alice (200), отправляет сообщение от alice (201), повторный idempotency-key возвращает чужой ответ.

Исправление: участник должен быть отдельным authenticated claim/серверным mapping, а не ролью и не query/body. Несовпадение participant/from/actor — 403. Удалить `check_actor([]) -> :ok`. Idempotency key = actor + method + path + supplied key + SHA-256 canonical body; replay только для идентичного actor/body; жёсткий LRU/cap.

Тесты `SEC-MSG-01`, `SEC-MSG-02`, `SEC-IDEM-01` уже добавлены.

### 2.3. WebRTC

Повторный join с peer_id alice и новым ключом возвращает `{:ok, ...}` и заменяет запись. Подпись SDP затем проверяется уже новым ключом, поэтому криптография сама по себе не спасает binding identity.

Исправление: привязать peer_id/pubkey к authenticated identity; другой токен с занятым peer_id получает `peer_identity_conflict`; `relay_sdp` сверяет sender_id с этой привязкой. Тест `SEC-RTC-01` добавлен.

### 2.4. Frontend

Подтверждены raw sinks: JSON аудита (`index.html:3462`), command palette (`6118-6128`), protocol parser (`6407-6410`), admin log/verdict (`5615,5682`), DAG/Merkle/redline/mobile fields (`4916-4921,4945-4963,5819-5821,5900-5925,6043-6049`). Основной текущий источник — локальные формы/localStorage, поэтому не завышать до удалённого stored XSS.

Исправление: `textContent`/DOM nodes для текста, `fdEscapeHtml` на границе HTML, убрать inline onclick с интерполяцией в пользу `data-*` + `addEventListener`. Sync: HTTPS + allowlist origin, явное предупреждение о передаче Bearer; не отправлять Authorization произвольному origin. Статический RED-гейт: `scripts/test_security_audit_20261210.mjs`.

### 2.5. Supply chain

- Убрать `curl|sh`: pin installer по SHA-256 либо action по полному commit SHA.
- Сделать `verify_attestation.py` безусловным в release; parent hash обязателен в release-профиле.
- Заменить `extractall` в runner на общий `zip_safe_extract.safe_extract`.
- Dockerfile: SHA-256 для Gleam до распаковки, digest базового образа; убрать `HEX_UNSAFE_HTTPS=1` после восстановления CA.
- `actions/checkout` закрепить полным SHA; Gradle wrapper получить `distributionSha256Sum`.
- Обновить lock через `npm audit fix` в отдельном коммите, затем пересобрать APK только при снятии паузы. Не применять `--force` без разбора breaking changes.

## 3. Внешняя read-only проверка

Цель: публичный HTTPS `62-113-108-70.sslip.io`; никаких токенов, POST-мутаций, брутфорса, SSH или нагрузочных запросов.

- `/healthz`: HTTP 200, version `0.1.0`, OTP 27, Merkle status ok, 178 verified blocks. Это information disclosure, не proof of compromise.
- Root: HTTPS 200, HSTS, CSP, `frame-ancestors 'none'`, no-referrer, nosniff присутствуют.
- `Access-Control-Allow-Origin: *` подтверждён внешне. Для Bearer-only API это не CSRF само по себе, но production origin allowlist рекомендован.
- Наблюдаются дубли `content-type`, `referrer-policy`, `x-content-type-options`, а также `X-Frame-Options: SAMEORIGIN` и `DENY`. CSP DENY эквивалент строже, но дубли устранить.
- Внешний `http://62.113.108.70:4000` — timeout; TCP 5432 — closed/filtered. Следовательно, открытые боевые backend/Postgres через compose **не подтверждены**.

## 4. Зависимости, секреты и SAST

- `mix hex.audit`: rc=0, retired/security advisory packages не найдены.
- `npm audit --package-lock-only --omit=dev`: 3 advisories (critical/high/low), перечислены выше. Это преимущественно Capacitor build-tool chain, не доказанная уязвимость served JS.
- Sobelow: 119 файлов scanned, rc=0 с `--exit High`; low-confidence ZIP/traversal/XSS записи требуют ручного triage. Xlsx уже имеет лимиты 32 MiB input/256 MiB uncompressed; нет доказательства нового bypass, но лучше streaming/selected entries вместо full memory extraction.
- 1098 tracked files проверены на типовые секреты. PEM private keys, AWS/GitHub/Slack tokens и JWT не найдены. Публичные Ed25519 ключи и DLP fixtures не считаются утечками. Содержимое всей git-истории и локальные runtime data не считать проверенными.
- Не найдено SQL injection: Postgrex использует параметры. `.etf` загружается с `[:safe]`. Static paths проверяют expanded prefix. AuthBus HMAC/nonce/TTL/key registry fail-closed подтверждены.

## 5. RED-артефакты

Добавлены, production-код не изменён:

- `test/frontier_doc/web/security_audit_20261210_test.exs`: 5 tests, 5 failures — все пять backend PoC воспроизведены.
- `scripts/test_security_audit_20261210.mjs`: 8 static checks, 8 RED (XSS/sync/release/CI/deploy).
- `test/test_helper.exs`: RED-набор исключён из обычного прогона тегом `security_audit_red`; включать явно через `--include security_audit_red` до перевода в GREEN.

Команды:

```sh
MIX_ENV=test mise exec -- mix test \
  test/frontier_doc/web/security_audit_20261210_test.exs \
  --include security_audit_red
node scripts/test_security_audit_20261210.mjs
```

## 6. План исправления

1. Блокирующе: role mapping, messages identity/BOLA, idempotency scope, WebRTC binding. Перевести 5 ExUnit RED в GREEN.
2. Закрыть XSS/sync и release/CI fail-open. Перевести 8 static RED в GREEN.
3. Обновить npm lock, проверить dependency audit; закрепить toolchain checksums/digests.
4. Разделить dev/prod compose, убрать default password, не публиковать порты, добавить systemd sandbox и proxy trusted-IP policy.
5. После исправлений: два полных `mix test`, `gleam test`, все self-tests, pipeline + `make verify-release`; затем Hermes/Orca — VPS и Oma/«Пробник»/«Эгида» — живой независимый security retest.

## 7. Ограничения

Не проводились: нагрузочный fuzzing публичного VPS, brute force, эксплуатация реальных аккаунтов, PostgreSQL deployment, Android emulator, WebRTC media/TURN, содержимое всех исторических git blobs, фактические host systemd/firewall/key permissions. Поэтому отсутствие finding в этих областях не означает безопасность.
