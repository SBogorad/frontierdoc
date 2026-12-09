# AGENTS.md — FrontierDoc (UKLAD), ветка `dev/v0.1.0`

Единый операционный регламент разработки для агентов в репозитории.
Детальные архитектурные решения и runbook вынесены в `docs/adr/` (ADR-001..010) и `docs/runbooks/`.

## 1. Неизменные рамки ветки `dev/v0.1.0`
- **Версионирование и сборка:** строго `dev/v0.1.0` (внутренняя пред-альфа), `BUILD_APK=0`, лицензия Clean-Room MIT. Запрещено повышать версию `0.x`, ставить релизные теги и объявлять статус «альфа» без личного одобрения владельца после живого просмотра.
- **Заморозка Слоя I (ADR-001):** корневой каталог `src/` заморожен и проверяется побайтно. Запрещены любые правки в `src/` и создание `src/{domain,ports,adapters}` в корне.
- **Правовая рамка:** ИИ-агент не субъект права; юридически значимая подпись — только человек с МЧД 003; приоритет 63-ФЗ и 152-ФЗ; ПДн допускаются только в токенизированном виде (`<<PII:...>>`) при fail-closed DLP.
- **Истины и UI (ADR-003, ADR-006, ADR-010):** Sensor Truth и Legal Truth не смешиваются; Calm UI 4±1 (≤ 3 кнопок первого экрана, рабочая область ≥ 60–70%, WCAG AA ≥ 4.5:1); исторический модуль 1885 изолирован под флагом `FRONTIERDOC_HISTORICAL_1885=0|1` и не смешивается с боевым `/app`.

## 2. Матрица 4 контуров (ADR-009)

| Контур | Назначение и стек | Граница и правило изоляции |
| :--- | :--- | :--- |
| **1. Оркестрация и UI** | Elixir/Gleam на BEAM + Lustre/JS (`priv/ui/*.js`) | Деплой blue-green/rolling (без hot code reload); переходный `priv/ui/*.js` — строго тонкий view поверх `contracts/` без дублирования доменной логики |
| **2. Вычислительное ядро** | Чистый BEAM (текущий профиль) / Rust DirtyCpu NIF | Соблюдение правила 1 мс для обычных планировщиков ERTS; вынос за порт `simulation_runner` в Rust NIF/C-node только при тяжёлых многоэтапных DES-сериях |
| **3. Криптошлюз СКЗИ** | КриптоПро CSP 5.0, УКЭП, МЧД 003, ГОСТ-TLS | Строго изолированный Erlang Port или отдельный сервис за портом `gost_signer`; никогда не встраивается в NIF или `domain/` |
| **4. Формальная верификация** | Lean 4.9.0 core (`formal/*.lean`) + JSON-векторы | 0 импортов, 0 Mathlib, 0 `sorry`/`admit`/`axiom`/`native_decide`; юнит-тесты сверяются с закоммиченными векторами `contracts/`, Lean запускается в CI (`lake`) |

## 3. Гексагональная структура кода (ADR-009)
- **Elixir:** `lib/<context>/{domain,ports,adapters}/` (в частности `lib/frontier_doc/s01_registry/`, `lib/frontier_doc/s16_process_graph/`). Исторический плагин — строго в `lib/frontier_doc_historical/` (ADR-010).
- **Gleam / Lustre:** `packages/<pkg>/src/{domain,ports,adapters}/`.
- **`domain/`:** только чистые функции, ADT, opaque/typestate-типы (`Event(Authenticated) -> Event(Authorized)`), явный `Result`. Для Lustre — чистая TEA-логика (`Model`, `Msg`, чистый `update` без `Effect`). **Время (`now_utc`) и ГСЧ передаются параметрами**; запрещены `DateTime.utc_now`, `System.os_time`, скрытый I/O, БД, HTTP, OTP-акторы и `@external`.
- **`ports/`:** доменные контракты без имён технологий (`document_store`, `mandate_port`, `gost_signer`, `simulation_runner`, `audit_port`).
- **`adapters/`:** OTP-акторы, БД (PostgreSQL / `squirrel`), HTTP, UI (`adapters/lustre/` для `view`, `Effect` и JS-биндингов), Erlang Ports, Rust NIF. Домен никогда не импортирует адаптеры.
- **Карантин FFI (`@external`):** любой `@external(erlang|javascript, ...)` разрешён только внутри `adapters/` с обязательной валидацией через `gleam/dynamic/decode`. Прямые мутации `window`/`document` вне `adapters/` запрещены.

## 4. Команды проверки (`dev/v0.1.0`)
Перед коммитом, PR и сдачей задачи запускать профильные команды текущей ветки:

```bash
# 1. Elixir / BEAM — строгая компиляция и тесты
mix compile --warnings-as-errors
mix test
mix test --only s01_s16_tdd

# 2. Общий раннер гейтов Лапласа и изоляция ADR-010 (без root manifest.json)
python3 -O scripts/run_all_laplace_gates.py --repo-root .
python3 -O scripts/run_all_laplace_gates.py --self-test
python3 -O scripts/verify_adr010_historical_isolation.py --repo-root . --self-test --repo-mode

# 3. Верификация сценария «Год 1885» + живой Lean 4.9.0
python3 -O scripts/verify_v0_2_0_year1885_lean_and_scenario.py --repo-root . --repo-mode --require-lake
python3 -O scripts/verify_v0_2_0_year1885_lean_and_scenario.py --repo-root . --self-test --repo-mode

# 4. Верификация Test-First контура S-01 и S-16 + живой Lean 4.9.0
python3 -O scripts/verify_dev_v0_1_0_s01_s16_tdd.py --repo-root . --repo-mode --require-lake
python3 -O scripts/verify_dev_v0_1_0_s01_s16_tdd.py --repo-root . --self-test --repo-mode

# 5. Клиентский слой (переходный JS и автотесты Calm UI 4±1 / ADR-010)
node --check priv/ui/*.js
node scripts/test_*.mjs
```

## 5. Тестирование, контракты и дисциплина поставки
- **Test-First и парные негативные тесты (ADR-007):** каждое требование и дефект фиксируются парой RED → GREEN против `ports/` и эталонных JSON-векторов в `contracts/` и `docs/spec/` (без вызова Lean в юнит-тестах).
- **100% `@spec` в Elixir и чистый `domain/`:** все публичные и OTP-функции имеют явный `@spec`; криптопроверки выполняются в постоянном времени (`:crypto.hash_equals/2`), просроченные nonce очищаются детерминированным sweep.
- **Самодостаточность верификаторов:** все Python-скрипты в `scripts/` используют stdlib под `python3 -O`, поддерживают `--repo-mode` и `--self-test --repo-mode`. Корневой `manifest.json` пакетов в репозиторий не коммитится.
- **Изолированная поставка и чистый diff:** перед выкладкой любой ZIP-пакет проверяется распаковкой в чистый `/tmp` с `.sha256` sidecar; секреты, токены и временные отчёты никогда не попадают в git, логи или отчёты.

## 6. Справочные материалы (не дублировать здесь)
- Архитектура: `docs/adr/ADR-001` (`src/`), `ADR-003` (Calm UI 4±1), `ADR-005` (Zero-Server PWA), `ADR-006` (Sensor vs Legal Truth), `ADR-007` (Tamper Guard), `ADR-009` (4 контура, Exit Triggers Gleam, правила эволюции `AGENTS.md`), `ADR-010` (отделение исторического модуля 1885 и профили `FRONTIERDOC_HISTORICAL_1885=0|1`).
- Операционные регламенты и деплой: `docs/runbooks/` (VPS, Caddy/TLS, Forgejo/MCP, E2E-гейт, CI).
