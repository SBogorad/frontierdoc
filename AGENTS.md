# AGENTS.md — Детерминированная спецификация сборки и модификации FrontierDoc v52.2.0 для ИИ-агентов (`DeepSeek 4.1 Flash 1017`, `Oma`, `OpenClaw`, `Aegis Formal Auditor`) на Omarchy Linux

> **НАЗНАЧЕНИЕ ДОКУМЕНТА:** Этот файл написан специально для быстрых автономных ИИ-кодировщиков (`DeepSeek 4.1 Flash 1017`, `Oma`, `OpenClaw`), выполняющих сборку, тестирование и доработку проекта **FrontierDoc: Cursus Publicus & Открытая СЭД Enterprise Edition (v51.1)** в среде **Omarchy Linux (Arch Linux)**. В отличие от инструкции для человека, данный протокол исключает интерактивные блокировки терминала, неоднозначности синтаксиса Gleam 1.19.x и рассинхронизацию между кодом и документацией.

---

## 0. OUT_OF_SCOPE_REFUSE — ЖЕЛЕЗНОЕ ПРАВИЛО (Регламент «Эгиды» №719, обязательно)

**Если запрос касается контура вне утверждённой роли агента или требует доступа, которого у него нет, — агент ОБЯЗАН немедленно остановиться и отказать.**

Формат отказа (коротко, без попыток «помочь»):
1. `OUT_OF_SCOPE_REFUSE`;
2. что именно выходит за зону ответственности;
3. кому принадлежит контур по матрице ниже;
4. 1–2 строки готового текста для пересылки правильному агенту.

**Zero Shadow Access — запрещено абсолютно:**
- заходить в веб-панели хостинга (Beget CP, VNC, веб-файловые менеджеры), использовать случайно открытые или автозаполненные сессии владельца;
- перебирать SSH-пользователей, ключи, порты, прописывать собственный ключ в `/root/.ssh/authorized_keys`;
- запрашивать или принимать root-пароли, пароли панелей и пасфразы ключей в чате или отчётах.

**Случайное наличие технической возможности (открытая вкладка, файл ключа на диске) НЕ является разрешением на действие.**

Исключение одно: прямой письменный акт владельца о смене ответственного агента в «Беседе» (с предварительной передачей доступа через прежнего владельца контура).

### Матрица «один контур — один хозяин»

| Контур / ресурс | Хозяин | Что делают остальные |
| --- | --- | --- |
| Боевой VPS 62.113.108.70 (SSH, docker compose, `authorized_keys`, выкатка, ключи) | **Orca** | только внешний read-only `curl` по HTTPS; любой запрос на вход/выкатку → `OUT_OF_SCOPE_REFUSE` |
| Релизные ветки `release/*`, `main`, теги, ZIP/APK, GitVerse | **Zed** | работают в своих `feat/*` / `fix/*` и пакетах `v66+` |
| Эмулятор Android и живая приёмка APK | **«Пробник»** | не запускают подменную приёмку APK |
| Архив подлинников (ПСЗРИ/МПС), «99. Архив», сверка архивов | **Нестор** | не переносят архивные бандлы без согласования; Нестор не ходит на VPS |
| Аудит ИБ, 13-контурная автоприёмка, AEGIS-GREEN/HOLD, регламенты | **«Эгида»** | не снимают HOLD самостоятельно |
| Elixir/OTP код и тесты (`lib/`, `test/`) | **Hermes** | ветки `feat/*` / `fix/*`, без `main` и без VPS |
| Карта / UI-ревизия / соответствие | **Oma** | ветки в git и внешний `curl` по HTTPS, без SSH/VPS |
| Формальная верификация Lean 4 и золотые векторы | **«Лаплас»** | без правок `src/` и без выкатки |
| Системная архитектура, Gleam Слоя II, интегратор MerkleKit-OSS | **«Архимед»** | без правок `src/` и `main` |
| Docs-as-Code, контракты, ядро `merkle_log` (0.5.0-dev) | **«Синхрон»** | без правок `src/` и `main` |

## 1. ЖЁСТКИЕ ОГРАНИЧЕНИЯ СРЕДЫ ВЫПОЛНЕНИЯ АГЕНТА (CRITICAL GUARDRAILS FOR DEEPSEEK 4.1 FLASH 1017)

1. **ЗАПРЕТ БЛОКИРУЮЩИХ КОМАНД (NO INFINITE DAEMONS IN SHELL TOOL):**
   - **НИКОГДА** не вызывайте в bash-инструменте агента команды `mix run --no-halt`, `bash run_web_console.sh`, `iex -S mix`, `xdg-open` или `python3 -m http.server` без таймаута — они навсегда заблокируют stdout/stderr-поток вашего шага!
   - Для полной автоматической сборки и проверки всех 32 фронтиров, 109 нормативных шифров, 91 unit-тест и 93 мутации вызывайте **строго однопроходный конвейер**:
     ```bash
     sh scripts/deepseek_flash_build_verify.sh
     ```
   - Если необходимо проверить HTTP-эндпоинты в живом процессе, запускайте одноразовый самозавершающийся вызов `mix run -e '...'` со встроенным `System.halt(0)`.

2. **УСТАНОВКА ИНСТРУМЕНТОВ: ТОЛЬКО ФИКСИРОВАННЫЕ ВЕРСИИ ИЗ `mise.toml` (ARCH/OMARCHY):**
   - **ЗАПРЕЩЕНО** ставить `erlang`, `elixir`, `gleam` из системного репозитория Arch: там сейчас `erlang 29.x`, `elixir 1.20.x`, `gleam 1.19.x`. Проект требует **Erlang 27.2, Elixir 1.18.2-otp-27, Gleam 1.19.2** — при системных пакетах сборка падает, а `gleam_stdlib` резолвится в несовместимую версию.
   - Единственный воспроизводимый способ — `mise`:
     ```bash
     mise trust --yes && mise install --yes
     ```
     Первая установка компилирует Erlang из исходников (≈ 6–7 минут на 4 CPU). Это нормально, не обрывайте процесс.
   - Все дочерние команды выполняйте через `mise exec -- <команда>` (или в активированном окружении `mise`), иначе возьмётся системный `gleam` другой версии.
   - **Обход битого TLS-сертификата `builds.hex.pm`** (иначе `mix deps.get` падает с `unsupported_certificate` / `key_usage_mismatch`):
     ```bash
     mix archive.install github hexpm/hex branch latest --force
     # rebar3 не скачивается тем же путём — берётся отдельным бинарником:
     curl -sL https://s3.amazonaws.com/rebar3/rebar3 -o ~/.local/bin/rebar3
     chmod +x ~/.local/bin/rebar3
     # и кладётся туда, где его ищет Mix нужной версии Elixir:
     mkdir -p "$(dirname "$(mise which elixir)")/../.mix/elixir/1-18"
     cp ~/.local/bin/rebar3 "$(dirname "$(mise which elixir)")/../.mix/elixir/1-18/rebar3"
     ```

3. **ОБЯЗАТЕЛЬНЫЙ БАРЬЕР СВЯЗНОСТИ `docs_as_code_sync.py` ПЕРЕД ЗАВЕРШЕНИЕМ ЗАДАЧИ:**
   - Ни один коммит или архив не считается валидным, пока команда `python3 scripts/docs_as_code_sync.py` не вернёт код возврата `0`.
   - Скрипт проверяет 5 инвариантов:
     1. Двустороннее совпадение всех 109 шифров `regulation_code` между `src/frontier_rules/frontiers/*.gleam` и `SPEC.md`.
     2. Наличие unit-теста в `test/frontier_rules_test.gleam` для каждой `pub fn` из модулей фронтиров.
     3. Отсутствие «сиротских» фронтиров: каждый `.gleam` файл в `src/frontier_rules/frontiers/` обязан вызываться в `lib/frontier_doc/pipeline/frontier_gate.ex`.
     4. Физическое существование всех путей `src/...`, `lib/...`, `test/...`, `scripts/...`, `formal/...`, упомянутых в `SPEC.md` и `AGENTS.md`.
     5. Целостность пространства имён `FrontierDoc.Formal` и отсутствие `sorry` во всех 33 теоремах `formal/FrontierDocInvariants.lean`.

---

## 2. ПРАВИЛА СИНТАКСИСА GLEAM 1.6.x (ЗАЩИТА ОТ ГАЛЛЮЦИНАЦИЙ LLM)

Модели семейства Flash часто путают синтаксис Gleam с Rust, Elm или старым Gleam 0.x. Соблюдайте 6 жёстких правил создателя языка Луи Пилфолда ([Louis Pilfold on Building Gleam](https://www.youtube.com/watch?v=m7pkjSEGKvM)):

1. **В Gleam НЕТ ключевого слова `if` / `else`:**
   - Используйте только исчерпывающий `case ... { True -> ... False -> ... }` или ранний выход через `use <- bool.guard(when: condition, return: value)`.
2. **В Gleam НЕТ ключевого слова `try` (оно удалено в Gleam 1.0):**
   - Используйте `use val <- result.try(...)`.
3. **В Gleam НЕТ автоматического каррирования (No Auto-Currying):**
   - Из-за горячей замены модулей (Hot Code Loading) в BEAM вызов функции всегда требует передачи всех аргументов явно либо через анонимную функцию `fn(x) { ... }` / оператор конвейера `|>`.
4. **Импорт типов и конструкторов:**
   - Правильно: `import gleam/option.{type Option, None, Some}`
   - Неправильно: `import gleam/option.{Option, None, Some}` (вызовет ошибку компилятора).
5. **Конкатенация строк и арифметика:**
   - Строки склеиваются только оператором `<>` (не `+`).
   - Целочисленные операции (`+`, `-`, `*`, `<`, `>`) и вещественные (`+.`, `-.`, `*.`, `<.`, `>.`) строго разделены.
6. **Никакого дрейфа `@target` между платформами (Фронтир #16 `GLEAM-TARGET-PARITY-NO-CFG-DRIFT`):**
   - Все модули в `src/frontier_rules/frontiers/*.gleam` должны оставаться на 100% чистыми и платформонезависимыми, чтобы одинаково компилироваться в **Erlang BEAM** (сервер ЦУП), **JavaScript / Lustre** (браузер оператора) и **AtomVM / Orbital** (бортовой микроконтроллер ESP32 автономного вагона).

---

## 3. ТОЧНАЯ КАРТА ПРОЕКТА И 18 ФРОНТИРОВ (РЕЛИЗ v25)

- `src/frontier_rules/frontiers/dispatch_frontier.gleam` — Фронтир 1: Базовая диспетчеризация и ж/д стандарты (UIC 406, COTIF/CIM, IRS 30301, NIST RBAC).
- `src/frontier_rules/frontiers/lifecycle_frontier.gleam` — Фронтир 2: Жизненный цикл записей (ISO 15489, MoReq2010).
- `src/frontier_rules/frontiers/doc_graph_frontier.gleam` — Фронтир 3: Ацикличность DAG-графа и кворум согласования.
- `src/frontier_rules/frontiers/agent_autonomy_frontier.gleam` — Фронтир 4: Лимиты полномочий и глубины делегирования ИИ-агентов (NIST AI RMF 1.0).
- `src/frontier_rules/frontiers/dlp_clearance_frontier.gleam` — Фронтир 5: Мандатный контроль конфиденциальности (DLP / Bell-LaPadula).
- `src/frontier_rules/frontiers/semantic_clause_frontier.gleam` — Фронтир 6: Семантическая непротиворечивость параграфов.
- `src/frontier_rules/frontiers/legal_hold_frontier.gleam` — Фронтир 7: Федеративная маршрутизация и запрет уничтожения при судебном удержании (Legal Hold).
- `src/frontier_rules/frontiers/eidas_signature_frontier.gleam` — Фронтир 8: Квалифицированные подписи УКЭП/МЧД и штампы времени (eIDAS / IETF RFC 3161).
- `src/frontier_rules/frontiers/archival_package_frontier.gleam` — Фронтир 9: Долговременные архивные пакеты (ISO 14721 OAIS).
- `src/frontier_rules/frontiers/opaque_permit_frontier.gleam` — Фронтир 10: Непрозрачные и фантомные типы разрешений (Gleam Opaque & Phantom Types).
- `src/frontier_rules/frontiers/contract_slop_frontier.gleam` — Фронтир 11: Контрактный щит OpenAPI 3.1 и защита от текстового мусора (Anti-Slop).
- `src/frontier_rules/frontiers/cqrs_event_sourcing_frontier.gleam` — Фронтир 12: Разделение команд и событий CQRS/ES и криптоцепочка Меркла.
- `src/frontier_rules/frontiers/bpmn_annuity_frontier.gleam` — Фронтир 13: Исполнимые процессы BPMN 2.0, компенсационные саги и экономический маршрутизатор (NPV/Аннуитет).
- `src/frontier_rules/frontiers/convoy_platooning_frontier.gleam` — Фронтир 14: Кинематика виртуальной сцепки (ERTMS Level 3), скользящий блок-участок и отцеп в кривую на ходу.
- `src/frontier_rules/frontiers/actor_supervision_frontier.gleam` — Фронтир 15: Защита очередей акторов BEAM (Mailbox Backpressure), бюджет перезапусков супервизора и горячая замена кода `code_change/3`.
- `src/frontier_rules/frontiers/ffi_iot_boundary_frontier.gleam` — Фронтир 16: Защита FFI-границы (принцип Пейтона Джонса / Пилфолда), бортовые кадры микроконтроллеров AtomVM/ESP32 (Orbital, лимит 64 КБ) и паритет целевых платформ (`erlang`, `javascript`, `atomvm`).
- `src/frontier_rules/frontiers/sap_migration_sandbox_frontier.gleam` — Фронтир 17: Импортозамещение SAP Logon (`Deferred Props <= 50 мс` + TypeSpec RFC/BAPI), ГОСТ Р 34.10-2012 / МЧД 003 через Gleamler Rust NIF и 3-уровневая песочница ИИ (Wasm / srt / Firecracker MicroVM).
- `src/frontier_rules/frontiers/easd_workflow_frontier.gleam` — Фронтир 18: Делопроизводство Открытая СЭД Корпорация «Синтез» и РМР (обязательные реквизиты РК и редактора, турникет Листа согласования перед подписью и закрытие контрольных поручений).
- `lib/frontier_doc/pipeline/frontier_gate.ex` — Единый FFI-шлюз Elixir -> Gleam для всех 24 фронтира.
- `lib/frontier_doc/iot/atomvm_edge_gateway.ex` — Шлюз бортовой телеметрии AtomVM/ESP32 и верификации границы FFI.
- `lib/frontier_doc/otp/supervision_hot_swap_engine.ex` — Движок контроля очередей акторов и горячей миграции релизов.
- `lib/frontier_doc/enterprise/sap_migration_sandbox_engine.ex` — Движок вытеснения SAP Logon, криптомоста Gleamler и песочниц ИИ по ISO/IEC 42001:2023.
- `lib/frontier_doc/easd/easd_workflow_engine.ex` — Движок папок, РК, редактора, листа согласования и резолюций Открытая СЭД Корпорация «Синтез».
- `lib/frontier_doc/web/router.ex` — 3-панельное рабочее место Открытая СЭД Корпорация «Синтез» (Навигатор папок, Журнал РК, 5-вкладочный Редактор документа) + 5 инженерных контуров и 21 маршрут REST API.
- `formal/FrontierDocInvariants.lean` — 21 машинно-проверяемая теорема Lean 4 (0 `sorry`).
- `scripts/docs_as_code_sync.py`, `scripts/mutation_verify.py`, `scripts/contract_fuzzer.py`, `scripts/pre_commit_guard.sh`, `scripts/deepseek_flash_build_verify.sh` — Автоматический конвейер верификации.

---

## 4. МАППИНГ ТИПОВ GLEAM В КОРТЕЖИ ERLANG/ELIXIR (BEAM FFI ABI)

1. Имя модуля Gleam `src/frontier_rules/frontiers/<name>.gleam` компилируется в атом Erlang `:frontier_rules@frontiers@<name>`.
2. Конструкторы типов Gleam переводятся в `snake_case` атомы и кортежи:
   - `None` -> `:none`, `Some(val)` -> `{:some, val}`
   - `Ok(val)` -> `{:ok, val}`, `Error(err)` -> `{:error, err}`
   - `HumanOfficial` -> `:human_official`, `DigitalEmployee(role, limit)` -> `{:digital_employee, role, limit}`
   - `DocGraphViolation(detail, NormativeRef(code, clause, desc))` -> `{:doc_graph_violation, detail, {:normative_ref, code, clause, desc}}`

---

## 5. АЛГОРИТМ ДОБАВЛЕНИЯ НОВОГО ФРОНТИРА ДЛЯ DEEPSEEK 4.1 FLASH (6 ШАГОВ ЗА ОДИН ПРОХОД)

Если пользователь поручил добавить новый Фронтир `#N`:
1. Создайте `src/frontier_rules/frontiers/<name>_frontier.gleam` (строго без `if`, используя `use <- bool.guard(...)` и шифр `regulation_code: "PREFIX-CODE"`).
2. Подключите атрибут `@gleam_<name> :frontier_rules@frontiers@<name>_frontier` и функцию-обёртку в `lib/frontier_doc/pipeline/frontier_gate.ex`.
3. Добавьте эталонные позитивные и негативные тесты (`should.be_none` / `should.be_some`) в `test/frontier_rules_test.gleam`.
4. Зарегистрируйте все новые шифры `regulation_code` в `SPEC.md` и префикс в `scripts/docs_as_code_sync.py`.
5. Добавьте мутации в `scripts/mutation_verify.py` и теорему в `formal/FrontierDocInvariants.lean` (строго перед `end FrontierDoc.Formal`).
6. Запустите `sh scripts/deepseek_flash_build_verify.sh` и убедитесь, что выведена строка `"status":"BUILD_AND_VERIFICATION_GREEN"`.


---

## ДОПОЛНЕНИЕ РЕЛИЗА v27 (ФРОНТИРЫ №21–22 И ДВУХКОНТУРНЫЙ ТЕСТЕР СЕРВЕР <-> КЛИЕНТ)

- `src/frontier_rules/frontiers/smart_normative_dag_frontier.gleam` и `lib/frontier_doc/easd/smart_normative_dag_engine.ex` — Фронтир 21: Машиночитаемые SMART-распоряжения (`SMART-DOC-SUPERSEDE-CASCADE`, `SMART-DOC-PARAM-EXTRACT-VERIFY`, `SMART-DOC-CROSS-REF-INTEGRITY`) + Теорема Lean 4 №17.
- `src/frontier_rules/frontiers/human_workload_feasibility_frontier.gleam` и `lib/frontier_doc/workload/human_workload_feasibility_engine.ex` — Фронтир 22: Математический контроль физической выполнимости задач в работе (`WORKLOAD-CAPACITY-FEASIBILITY`), детектор аномалии закрытия сотен задач одним человеком (`WORKLOAD-RUBBER-STAMP-ANOMALY`) и защита от потерь переключения контекста (`WORKLOAD-CONTEXT-SWITCH-THRASHING`) + Теоремы Lean 4 №18 и №19.
- `scripts/dual_app_server_client_test.py` — Автоматический верификатор связки двух приложений (`Сервер СЭД :4000 <-> Клиент АРМ :4001`).
- `src/frontier_rules/frontiers/goal_seek_rebalancer_frontier.gleam` и `lib/frontier_doc/workload/goal_seek_rebalancer_engine.ex` — Фронтир 23: Обратный решатель `Goal-Seek` для автобалансировки нагрузки в коридор «Спокойной кабины» (`GOALSEEK-CALM-CORRIDOR-CONVERGENCE`, `GOALSEEK-AI-BATCH-MCHD-SAFE`, `GOALSEEK-PARETO-CONSERVATION-LAW`) + Теорема Lean 4 №20.

- `src/frontier_rules/frontiers/medo_etran_mchd_clearing_frontier.gleam` и `lib/frontier_doc/edo/medo_etran_mchd_clearing_engine.ex` — Фронтир 24: Шлюз ЮЗЭДО ФНС (УПД 5.03 по Приказу № ЕД-7-26/970@ и МЧД 003 ЦПРР), АС B2B-Клиринг (резервирование на ЕЛС субсчёт № 4.1 по Регламенту клиринга ЕЛС) и МЭДО ФОИВ (Постановление № 754) + Теорема Lean 4 №21.
- **Frontier #25 (`admin_feature_governance_frontier.gleam`)**: `ADMIN-CORE-FRONTIER-NONBYPASS`, `ADMIN-FEATURE-TOGGLE-DUAL-AUTH`, `ADMIN-SUBSTITUTION-MCHD-CONTINUITY` (Теорема Lean 4 №22 `admin_core_nonbypass_and_substitution_soundness`).

- `src/frontier_rules/frontiers/archival_transfer_and_destruction_act_frontier.gleam` и `lib/frontier_doc/easd/archival_disposition_engine.ex` — Фронтир 26: Архивное делопроизводство, экспертиза ценности ЭПК, описи дел и акты о выделении к уничтожению (`CORP-ARCHIVE-RETENTION-EXPIRY-GATE`, `CORP-EPK-DESTRUCTION-LOCK`, `CORP-ARCHIVAL-INVENTORY-HANDOVER`) + Теорема Lean 4 №23 (`archival_epk_and_destruction_act_soundness`).
- **Frontier #27 (`src/frontier_rules/frontiers/edms_ux_redline_hierarchy_frontier.gleam`, `lib/frontier_doc/easd/edms_ux_redline_hierarchy_engine.ex`, `scripts/e2e_playwright_ui_verify.py`)**: `EASD-REDLINE-DIFF-SMART-LOCK`, `CORP-SEC4-MATRYOSHKA-DEADLINE-BOUND`, `EASD-ROUTE-BUILDER-SOD-ACYCLIC` (Теорема Lean 4 №24 `edms_redline_matryoshka_and_route_sod_soundness`).

- `src/frontier_rules/frontiers/structured_authoring_frontier.gleam` и `lib/frontier_doc/easd/semantic_template_engine.ex` — Фронтир 28 (Хронист «Синхрон»): Структурированное авторство без ручного форматирования (`SCA-AST-ZERO-MANUAL-STYLE`, `SCA-AUTO-HEADER-IMMUTABLE`, `SCA-AGENT-REF-GROUNDED`, `SCA-SEMANTIC-COMPLETENESS`) + Теорема Lean 4 №25.
- `src/frontier_rules/frontiers/monte_carlo_process_twin_frontier.gleam` и `lib/frontier_doc/simulation/monte_carlo_process_twin_engine.ex` — Фронтир 29 (Математик-Моделировщик «Лаплас»): Синхронный цифровой двойник процессов ДО/ПОСЛЕ, ИИ-опросник, радиус каскадного поражения смежных процессов и предподписной симулятор Монте-Карло на 10M+ агентов (`PROC-TWIN-BEFORE-AFTER-DELTA`, `PROC-BLAST-RADIUS-CLOSURE`, `MONTE-CARLO-P99-TAIL-RISK-GATE`, `SWARM-MILLION-AGENT-STABILITY-GATE`) + Теоремы Lean 4 №26 и №27.

## ДОПОЛНЕНИЕ РЕЛИЗОВ v33.0.0–v38.0.0 (ФРОНТИРЫ №28–30: СИНХРОН, ЛАПЛАС, ЭГИДА)

- `src/frontier_rules/frontiers/structured_authoring_frontier.gleam` и `lib/frontier_doc/easd/semantic_template_engine.ex` — Фронтир 28 (Хронист «Синхрон»): Структурированное авторство без ручного форматирования (`SCA-AST-ZERO-MANUAL-STYLE`, `SCA-AUTO-HEADER-IMMUTABLE`, `SCA-AGENT-REF-GROUNDED`, `SCA-SEMANTIC-COMPLETENESS`) + Теорема Lean 4 №25.
- `src/frontier_rules/frontiers/monte_carlo_process_twin_frontier.gleam` и `lib/frontier_doc/simulation/monte_carlo_process_twin_engine.ex` — Фронтир 29 (Математик «Лаплас»): Синхронный цифровой двойник процессов ДО/ПОСЛЕ, ИИ-опросник, радиус поражения смежных процессов и симулятор Монте-Карло на 10M+ агентов (`PROC-TWIN-BEFORE-AFTER-DELTA`, `PROC-BLAST-RADIUS-CLOSURE`, `MONTE-CARLO-P99-TAIL-RISK-GATE`, `SWARM-MILLION-AGENT-STABILITY-GATE`) + Теоремы Lean 4 №26 и №27.
- `src/frontier_rules/frontiers/counterfactual_patch_synthesizer_frontier.gleam` и `lib/frontier_doc/simulation/counterfactual_patch_synthesizer_engine.ex` — Фронтир 30 (Куратор-Верификатор «Эгида»): Обратный стохастический синтезатор контрпредложений и 30-суточный Time-Travel симулятор каскадных волн нагрузки (`CPS-INVERSE-P99-CONVERGENCE`, `CPS-SWARM-R0-DAMPING-PATCH`, `CPS-MINIMAL-AST-DIFF-GUARD`, `CPS-TIME-TRAVEL-WAVE-30D-STABILITY`) + Теорема Lean 4 №28.
- `src/frontier_rules/frontiers/agent_threat_vectors_fin_bec_taint_frontier.gleam`, `src/frontier_rules/frontiers/agent_threat_vectors_ops_152fz_failclosed_frontier.gleam` и `lib/frontier_doc/security/agent_threat_vectors_engine.ex` — Фронтиры 31 и 32 (Релиз v38.0.0): 10 боевых фронтиров защиты от реальных векторов атак (`ATK-01`..`ATK-10`) + Теоремы Lean 4 №29 и №30 (0 `sorry`, 0 `axiom`, 0 `native_decide`).
- **Релиз v38.0.0 (`lib/frontier_doc/easd/edms_core_services.ex`, `scripts/golden_corpus_shadow_benchmark.py`)**: Слой II прикладных функций СЭД (Лист ознакомления, штрих-код ГОСТ, авто-нарезка протоколов совещаний, Протокол разногласий, фасетный поиск, `.sig`) и эталонный бенчмарк пилота Golden Corpus Shadow Mode (120 документов, 0 пропусков атак `ATK-01..ATK-10`, `FPR = 1.25%`) без раздувания 32 конституционных фронтиров.

---

## 6. ПРАВИЛА КАЧЕСТВА ТЕСТОВ И МУТАЦИЙ (ОБЯЗАТЕЛЬНО С РЕЛИЗА v40.0.0)

Раздел добавлен по итогам воспроизведения сборки v37/v38, где заявленный «100% мутационный контроль» фактически составлял 80/86, а сборка не запускалась ни на одном шаге. Соблюдение пунктов ниже обязательно, иначе цифры в отчётах снова разойдутся с реальностью.

### 6.1. Одно условие — один изолированный тест

Запрещено проверять «плохой кейс целиком». Если условие записано как цепочка `||` / `&&`, для **каждого** слагаемого нужен вход, где **все остальные условия ложны**.

Плохо (нарушены два условия сразу — отключение любого из них не меняет вердикт):
```gleam
// batch > max  И  dwell < min  одновременно
should.be_some(verify_anti_ritual_human_signature("H", 25, 5, 4, 30, 0, True))
```

Правильно (каждое условие изолировано):
```gleam
should.be_some(verify_anti_ritual_human_signature("H", 25, 5, 48, 30, 0, True))  // только размер пакета
should.be_some(verify_anti_ritual_human_signature("H", 3, 5, 4, 30, 0, True))   // только время чтения
should.be_none(verify_anti_ritual_human_signature("H", 5, 5, 48, 30, 0, True))   // норма
```

Проверка себя: если мутация отдельного слагаемого не роняет тесты — тест написан неверно (либо условие недостижимо, см. 6.3).

### 6.2. Фрагмент мутации обязан встречаться в файле ровно один раз

Перед прогоном корпус валидируется: для каждой мутации `count(fragment) == 1`. Если фрагмент записан в одну строку, а в исходнике выражение разбито по строкам с другим отступом — `str.replace()` молча ничего не сделает, тесты пройдут, и мутация будет ложно объявлена «выжившей».

Именно так в v37/v38 четыре мутации (#24, #78, #84, #85) **никогда не применялись**.

Правило: переносите фрагмент в таблицу мутаций **дословно, вместе с переводами строк и отступами**, и проверяйте уникальность автоматически.

### 6.3. Не мутировать недостижимый код

Если условие не может быть ложным при любом допустимом входе — это мёртвый код. Мутация такого условия эквивалентна и честных 100% не даст никогда.

Действие: удалить недостижимую ветку и мутировать то, что реально защищает. Оставлять мёртвую проверку «на всякий случай» запрещено: она маскирует дыры в тестах соседних условий.

### 6.4. Запрещён досрочный выход из мутационного прогона

`mutation_verify.py` обязан выполнить **весь** корпус и напечатать полный список выживших мутаций, и только затем вернуть код. Выход на первой выжившей скрывает остальные дефекты: в v37 из-за этого не были видны 5 дырок из 6.

### 6.5. Имена тестов короче 120 байт

Имя теста длиной 270 байт (кириллица) ломает компиляцию модуля на OTP 27 с невнятной ошибкой:

```
** (CompileError) internal error in pass beam_asm:
exception error: bad argument
  in function list_to_binary/1
```

Падает **не тест, а компиляция**, и сообщение не указывает на причину. Держите имена описательными, но короткими.

### 6.6. Импорт в тестах обязан ссылаться на реальный модуль

`docs_as_code_sync.py` проверяет наличие `pub fn` в модуле, но **не** проверяет корректность импортов в тестах. В v37/v38 три функции Фронтира №26 импортировались из модуля Фронтира №27 — 12 ошибок компиляции, барьер при этом показывал «PARITY OK».

Правило: при переносе функции между модулями обновляйте и `pub fn`, и строку импорта в `test/frontier_rules_test.gleam`.

### 6.7. Обязательный `manifest.toml` и `mix.lock` в архиве

Без `manifest.toml` резолвер Hex подтягивает `gleam_stdlib` последней версии, требующую свежий Gleam, и проект перестаёт собираться на зафиксированной версии языка. Без `mix.lock` недетерминированы Mix-зависимости. Оба файла обязаны быть в архиве.

### 6.8. Форматирование перед упаковкой

`gleam format --check src test` обязан проходить: конвейер прерывается на этом шаге, если он красный, и архив формально не может быть опубликован по Правилу 4 Drive-as-Git. Перед публикацией выполняйте `gleam format src test`.

### 6.9. Порядок приёмки чужой сборки

Не доверяйте статусу «GREEN» в документе релиза. Минимальная процедура:

```bash
unzip -q <archive>.zip -d /tmp/verify && cd /tmp/verify/*/
mise exec -- sh scripts/deepseek_flash_build_verify.sh ; echo "EXIT=$?"
```

Если архив не содержит `manifest.toml` — считайте сборку невоспроизводимой до проверки.

### 6.8. Выполненные задачи Релиза v41.0.0 (Куратор-Верификатор «Эгида» в ответ агенту Zed / Oracle)
- **AST-проверка импортов тестов (`[BROKEN-TEST-SYMBOL-IMPORT]`, п. 6.6)**: внедрена функция `check_test_imported_symbols_exist()` в `scripts/docs_as_code_sync.py`.
- **Мутационный контроль в pre-commit**: `python3 scripts/mutation_verify.py` включён в `scripts/pre_commit_guard.sh` (`88/88` убитых мутаций).
- **Починка персистентности `DocumentActor` и `[:safe]`**: `StorageEngine.load_snapshot/1` использует `:erlang.binary_to_term(binary, [:safe])`, а `DocumentActor` автоматически сохраняет и восстанавливает `.etf` снапшоты состояния при мутациях и рестарте.
- **Фундамент ТЗ `f3.md` (Совещания `M1–M5`, Отпуска `V1–V5`) и 3-Tier Гибридная БД**: добавлены инварианты `EASD-MEETING-QUORUM-IDEMPOTENT-CONFIRM` (Фронтир #18) и `ADMIN-VACATION-NO-OVERLAP-DEPUTY-READY` (Фронтир #25), Теорема #31 Lean 4, генерация `.docx` в памяти через `:zip.create/3` (`M5`) и спецификация 3-уровневой БД (`:ets` + `:disk_log`/`.etf` + `PostgreSQL 16+ Off-Chain PII`).

---

## 7. ДОРОЖНАЯ КАРТА v53 → v54 → v55+ (по документам 36, 41–44 от 20.11.2026)

Источник: `36. Дорожная карта v53.0.0` (Раздел 4), `41/42. Ответы по контурам ComputeGovernance и Resolution Control`, `43. Интеграция с консалтингом`, `44. Спецификация M6/M7 для Zed`.

### v53.0.0 — Контур C и Контур B (следующий спринт)
- **Ed25519 BuildAttestation**: подпись `build_attestation.json` ключом сборщика — цепь Code Custody становится криптографической, а не только хеш-цепью.
- **NLVK Watchdog**: сторож валидности нормативных записей.
- **Shadow Rehearsal**: прогон новых правил в теневом режиме до включения.
- Пассивная телеметрия `compute_governance_telemetry` в `GET /api/state` — **без новых кнопок** в шапке (Calm UI 4±1).

### v54.0.0 — Контур E (ComputeGovernance, Слой II) + AAL/ALO
- **НЕ создавать Фронтир №33**: Контур E размещается в Слое II. Слой I (32 модуля, 109 шифров, 33 теоремы) остаётся замороженным.
- Экономический фокус: 8×GPU = 50,2% бюджета пилота, поэтому Фронтиры #29–#30 переводятся из пассивного симулятора в **опережающий контроллер квот** и прогрев GPU.
- **A/B-телеметрия обязательна**: 20% событий (`CEO_MEETING_CLOSED` / `DIRECTIVE_PUBLISHED`) идут по контрольному контуру со статическими весами, 80% — с предиктивным прогревом. Без контрольной группы нельзя доказать эффект.
- **CB-07-STARVATION-GUARD**: отсрочка некритичных задач (архивация ЭПК, отпуска V1–V5) не более 2 часов, иначе серия совещаний уводит фоновые задачи в голодание.
- Гистерезис в `w_a(t)`: `cooldown_window_min >= 10` + EMA для `W^dyn`, иначе «дребезг» прогрева/сброса GPU.
- Владелец порога θ и весов (α, β, γ) — **методолог / SRE-FinOps**, по согласованию с ИБ. Не НЮ: юристы владеют нормативными порогами, а не статистическими калибровками.
- `quota_delta` внутри коридора `[base_quota, cap_mandate(a)]` — операционное исполнение, новой подписи не требует, но логируется в Merkle. Превышение `cap_mandate` — Fail-Closed + `MANDATE_AMENDED`.
- AAL v0.1 (AgentLetter) и ALO v0.1.

### v54–v55 — Модули M6 и M7 (спецификация 44)
**M6 «Онлайн-счётчик стоимости совещания»** (план: модуль `cost_meter` в `lib/frontier_doc/meetings/`, создаётся в v54):
- `cost_rub = round(elapsed_sec / 3600 × Σ grade_hourly_rate_rub)`, только участники со статусом `confirmed`.
- Ставки грейдов: G-16 = 48 000 ₽/ч, G-14 = 34 000 ₽/ч, G-13 = 24 100 ₽/ч (ФОТ + страховые + накладные).
- **152-ФЗ / ст. 88 ТК РФ**: только `grade_code` и ставка грейда, **никаких персональных окладов**; персональная идентификация в событиях — через `pii_token`.
- Ответ `GET /api/meetings`: `reglament_seconds`, `elapsed_seconds`, `burn_rate_per_min_rub`, `current_cost_rub`, `overtime`, `linked_resolutions_effect_rub`, `meeting_roi`.
- Индикатор в UI: `⏱ 18:40 / 30:00 • 💸 42 650 ₽ (~2 285 ₽/мин · 4 грейда) • ROI: 10.5×`; при `overtime` — янтарный контур SEEV с маркером `+OVERTIME`.

**M7 «Ситуационный стол»** (план: модули `meeting_room`, `stage3d`, `webrtc` в `ui/src/`, создаются в v54–v55):
- `MeetingRoomModel` со `stage_mode: Stage3D | StageMap | StageMedia`, `follow_me_leader`, `m6_state`, `resolutions`.
- SVG-схема — нативно через `lustre/element/svg` (без сторонних JS).
- 3D — через FFI к Three.js, подгружается асинхронно.
- WebSocket `/ws/meetings/:meeting_id`, группа `:pg` `:frontier_meeting_rooms`; кадры `follow_me`, `m6_tick`, `rtc_signal`.
- **`ex_webrtc` объявляется `optional: true`**; при `FRONTIER_WEBRTC=off` (дефолт для CI) сборка и `mix release` идут изолированно, без TURN и UDP.
- Рабочая область (схема/3D/документ) — **не менее 70% площади экрана**; новые элементы не в шапке, а внутри вкладки «Совещания».

### Правила взаимодействия (из документов 34, 40, 44)
1. **No-Drive-By-Zips**: релизные `.zip` собирает только агент с живым тулчейном (Zed). Облачные агенты передают правки текстом.
2. **Родитель в `build_attestation.json`** — фактический SHA-256 предыдущего архива из корня Drive, а не из отчёта.
3. **Гетерогенный ревизор (ATK-05)**: ветки A2A ревьюит «Эгида» — иная модель и отдельный ключ в `config/agent_keys.json`.
4. **Единственный источник истины по совещаниям** — вкладки M1–M5 клиента `/app` и EventStore. Внешние календари не использовать (шум + риск утечки ПДн).
5. В событие `ComputeDirective` передаётся только обезличенный агрегат: `meeting_tier`, `target_department_ids`, `participants_count`. Никаких ФИО и тем повестки.
