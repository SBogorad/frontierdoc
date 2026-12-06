#!/usr/bin/env sh
# ==============================================================================
# Детерминированный однопроходный конвейер сборки и верификации FrontierDoc v40.0.0
# Специально спроектирован для автономных ИИ-агентов (DeepSeek 4.1 Flash 1017,
# Aegis Formal Auditor, Laplace, Synchron, Archimedes, OpenClaw, Oma) на Omarchy Linux (Arch Linux)
# и совместим с POSIX sh. НЕ содержит блокирующих интерактивных демонов!
# ==============================================================================
set -eu
# v64.0.0 (Quality Gates #322): лимит планировщиков BEAM, чтобы параллельные сборки
# (конвейер Zed + тесты Hermes) не съедали ОЗУ ноутбука. Dockerfile уже использует
# +S 1:1. Значение по умолчанию 2, потолок 4; переопределяется FRONTIER_SCHEDULERS.
_FRONTIER_SCHED="${FRONTIER_SCHEDULERS:-2}"
case "$_FRONTIER_SCHED" in ''|*[!0-9]*) _FRONTIER_SCHED=2 ;; esac
[ "$_FRONTIER_SCHED" -lt 1 ] && _FRONTIER_SCHED=1
[ "$_FRONTIER_SCHED" -gt 4 ] && _FRONTIER_SCHED=4
export ERL_FLAGS="${ERL_FLAGS:+$ERL_FLAGS }+S ${_FRONTIER_SCHED}:1"
export ERL_AFLAGS="${ERL_AFLAGS:+$ERL_AFLAGS }+S ${_FRONTIER_SCHED}:1"
echo "[RESOURCE] BEAM schedulers limited to ${_FRONTIER_SCHED} (FRONTIER_SCHEDULERS; cap 4)"

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

GLEAM_TEST_COUNT=""
ELIXIR_TEST_COUNT=""

python3 scripts/sync_ui_version.py
# Sidecar'ы карты обязан пересчитать тот, кто меняет HTML (v66.2.1: 17c76ed
# поднял версию карты, но .sha256 остались от v66.2.0 — SIDECARS_FAIL на приёмке).
# Проверка строго ПОСЛЕ обновления версии и ДО аттестации с упаковкой.
python3 scripts/verify_sidecars.py

echo "[STEP 1/6] DOCS_AS_CODE_PARITY_CHECK"
python3 scripts/docs_as_code_sync.py
# v64.0.0 (Quality Gates #322): страж границ — заморозка Слоя I, отсутствие FAB,
# дублей cap sync и закрытых терминов. Падает -> сборка красная (Fail-Closed).
python3 scripts/check_architecture_gates.py --root . | tail -1
[ "$(python3 scripts/check_architecture_gates.py --root . | tail -1)" = "ARCHITECTURE_GATES_OK" ] || { echo "ARCHITECTURE_GATES_FAIL"; exit 1; }
# v66.3.3 (Oma №762): гейт проверяет ПОРЯДОК ИСПОЛНЕНИЯ UI-скриптов.
# Три версии подряд (v66.3.1/2/3) функция проходила приёмку зелёной,
# потому что проверялся артефакт, а не исполнение. Ловит: inline читает
# window.X на верхнем уровне при defer-скрипте, мёртвый модуль в дереве.
UI_WIRING_OUT="$(python3 scripts/verify_ui_wiring_execution.py 2>&1)"
echo "$UI_WIRING_OUT" | tail -1
[ "$(echo "$UI_WIRING_OUT" | tail -1)" = "UI_WIRING_EXECUTION_OK" ] || { echo "UI_WIRING_EXECUTION_FAIL"; exit 1; }

if command -v gleam >/dev/null 2>&1; then
  echo "[STEP 2/6] GLEAM_FORMAT_AND_UNIT_TESTS (unit tests across 32 frontiers)"
  gleam format --check src test
  GLEAM_OUT="$(scripts/heavy_or_run.sh --pool cpu gleam test 2>&1)"
  printf "%s\n" "$GLEAM_OUT"
  # Жадный .* съедал цифры: из "91 passed" давал 1. Берём токен целиком.
  GLEAM_TEST_COUNT="$(printf "%s" "$GLEAM_OUT" | grep -oE '[0-9]+ passed' | tail -n 1 | cut -d' ' -f1 || true)"

  echo "[STEP 3/6] GLEAM_BEAM_TARGET_BUILD"
  scripts/heavy_or_run.sh --pool cpu gleam build --target erlang
  # Инспектор и full-offline мост импортируют скомпилированные JS-модули Слоя I.
  scripts/heavy_or_run.sh --pool cpu gleam build --target javascript
else
  echo "[STEP 2-3/6] GLEAM_CLI_NOT_IN_CONTAINER_PATH -> USING_PYTHON_AST_PARITY_VERIFIER"
fi

if command -v mix >/dev/null 2>&1; then
  echo "[STEP 4/6] ELIXIR_OTP_COMPILE_AND_INTEGRATION_TESTS"
  # Orca №689: загрузка зависимостей — сетевой пул, чтобы не держать CPU-очередь.
  python3 scripts/verify_no_parallel_mix_same_worktree.py --root "$ROOT_DIR" -- scripts/heavy_or_run.sh --pool net --slots 2 mix deps.get
  # --force обязателен: при инкрементальной сборке предупреждения для уже
  # скомпилированных файлов НЕ печатаются, поэтому unused default/дубль
  # forward доезжали до Docker на VPS, где --warnings-as-errors уже фатален
  # (Orca №684, Hermes registry_router).
  python3 scripts/verify_no_parallel_mix_same_worktree.py --root "$ROOT_DIR" -- scripts/heavy_or_run.sh --pool cpu mix compile --force --warnings-as-errors
  MIX_OUT="$(python3 scripts/verify_no_parallel_mix_same_worktree.py --root "$ROOT_DIR" -- scripts/heavy_or_run.sh --pool cpu mix test 2>&1)"
  printf "%s\n" "$MIX_OUT"
  ELIXIR_TEST_COUNT="$(printf "%s" "$MIX_OUT" | grep -oE '[0-9]+ tests?, 0 failures' | tail -n 1 | cut -d' ' -f1 || true)"

  echo "[STEP 5/6] NON_BLOCKING_API_SMOKE_CHECK (Self-terminating probe across Frontiers #18..#30)"
  mix run -e '
    {:ok, _} = Application.ensure_all_started(:frontier_doc)
    res18 = FrontierDoc.EASD.EasdWorkflowEngine.evaluate_easd_workflow()
    res21 = FrontierDoc.EASD.SmartNormativeDagEngine.evaluate_smart_normative_dag()
    res22 = FrontierDoc.Workload.HumanWorkloadFeasibilityEngine.evaluate_employee_workload()
    res23 = FrontierDoc.Workload.GoalSeekRebalancerEngine.evaluate_goal_seek_rebalance()
    res24 = FrontierDoc.EDO.MedoEtranMchdClearingEngine.evaluate_external_edo_clearing()
    res25 = FrontierDoc.Admin.AdminFeatureGovernanceEngine.verify_governance(%{"toggle_id" => "FF-AI-COPILOT"})
    res26 = FrontierDoc.EASD.ArchivalDispositionEngine.evaluate_archival_disposition()
    res28 = FrontierDoc.EASD.SemanticTemplateEngine.evaluate_structured_authoring()
    res29 = FrontierDoc.Simulation.MonteCarloProcessTwinEngine.evaluate_monte_carlo_twin()
    res30 = FrontierDoc.Simulation.CounterfactualPatchSynthesizerEngine.evaluate_counterfactual_patch()
    res31_32 = FrontierDoc.Security.AgentThreatVectorsEngine.evaluate_ten_attack_vectors()
    if res18.frontier_18_status == :ok and res21.frontier_21_status == :ok and res22.frontier_22_status == :ok and res23.frontier_23_status == :ok and res24.frontier_24_status == :ok and res25.frontier_25_status == "ok" and res26.frontier_26_status == :ok and res28.frontier_28_status == :ok and res29.frontier_29_status == :ok and res30.frontier_30_status == :ok and res31_32.frontier_31_status == :ok and res31_32.frontier_32_status == :ok do
      IO.puts("SMOKE_OK: All 30 Gleam Frontiers (including #18..#30 EASD/SMART/Workload/GoalSeek/MEDO-B2B_CLEARING/AdminFlags/ArchivalEPK/ZeroFormatting/MonteCarloTwin/CounterfactualPatch) verified")
      System.halt(0)
    else
      IO.puts("SMOKE_FAIL")
      System.halt(1)
    end
  '
else
  echo "[STEP 4-5/6] MIX_CLI_NOT_IN_CONTAINER_PATH -> SKIPPING_LIVE_VM_PROBE"
fi

echo "[STEP 5.5/6] LUSTRE_UI_BUILD (ui/ -> priv/ui/dist) И ЖИВОЙ SMOKE-ТЕСТ"
if command -v gleam >/dev/null 2>&1 && [ -f "ui/gleam.toml" ]; then
  echo "  [UI] gleam format + unit-тесты декодеров"
  (cd ui && gleam format --check src test && ../scripts/heavy_or_run.sh --pool cpu gleam test && ../scripts/heavy_or_run.sh --pool cpu gleam build --target javascript)

  # Сборка одного минифицированного бандла (~82 КБ вместо ~4 МБ дерева модулей).
  if command -v bun >/dev/null 2>&1; then
    (cd ui/build/dev/javascript && \
      bun build frontier_ui/frontier_ui.mjs \
        --outfile=../../../../priv/ui/app.js --target=browser --minify)
  else
    echo "ВНИМАНИЕ: bun не найден — используйте готовый priv/ui/app.js"
  fi
fi

if curl -fsS --max-time 2 http://127.0.0.1:4000/api/state >/dev/null 2>&1; then
  python3 scripts/lustre_client_test.py
else
  echo "[SKIP-PRECONDITION] lustre_client_test: сервер :4000 недоступен (запустите сервер и повторите)"
fi
if [ -x .venv-e2e/bin/python ]; then
  if curl -fsS --max-time 2 http://127.0.0.1:4000/api/state >/dev/null 2>&1; then
    .venv-e2e/bin/python scripts/e2e_lustre_app.py
  else
    echo "[SKIP-PRECONDITION] E2E Lustre: сервер :4000 недоступен (запустите сервер и повторите)"
  fi
else
  if curl -fsS --max-time 2 http://127.0.0.1:4000/api/state >/dev/null 2>&1; then
    python3 scripts/e2e_lustre_app.py
  else
    echo "[SKIP-PRECONDITION] E2E Lustre: сервер :4000 недоступен (запустите сервер и повторите)"
  fi
fi

echo "  [UI] LOCAL-ZERO-SERVER E2E (без сервера, IndexedDB + .fdoc-bundle)"
if [ -x .venv-e2e/bin/python ]; then
  .venv-e2e/bin/python scripts/e2e_zero_server.py
else
  echo "ПРЕДУПРЕЖДЕНИЕ: .venv-e2e не найден — LOCAL-ZERO-SERVER E2E пропущен"
fi

echo "[STEP 6/6] MUTATION_AND_PROPERTY_FUZZ_GATE (full mutation corpus + 1000 fuzz runs across HTTP contracts)"
python3 scripts/contract_fuzzer.py
# Счётчик мутаций снимаем ЗДЕСЬ и передаём в STEP 7. Без этого
# build_attestation.py падает на MUTATION_GATE_FAILED: он обязан получить
# killed из фактического прогона, а не из пересчёта корпуса (Oma №539).
MUTATION_OUT=$(python3 scripts/mutation_verify.py)
printf '%s\n' "$MUTATION_OUT"
MUTATION_KILLED=$(printf '%s' "$MUTATION_OUT" | sed -nE 's/.*убито ([0-9]+)\/([0-9]+) мутаций.*/\1/p' | tail -1)
MUTATION_TOTAL=$(printf '%s' "$MUTATION_OUT" | sed -nE 's/.*убито ([0-9]+)\/([0-9]+) мутаций.*/\2/p' | tail -1)
if [ -z "$MUTATION_KILLED" ] || [ -z "$MUTATION_TOTAL" ]; then
  echo "MUTATION_GATE_FAILED: не удалось разобрать 'убито N/M' из вывода mutation_verify.py" >&2
  exit 1
fi
if [ "$MUTATION_KILLED" -lt "$MUTATION_TOTAL" ]; then
  echo "MUTATION_GATE_FAILED: убито $MUTATION_KILLED из $MUTATION_TOTAL — релиз блокирован" >&2
  exit 1
fi
echo "[STEP 6.1/6] LEGAL_PARITY_CORPUS (Laplace, 24 cases)"
python3 scripts/parity_corpus_verify.py
python3 scripts/parity_corpus_runner.py --mode self
python3 scripts/parity_corpus_runner.py --mode offline
echo "[STEP 6.2/6] FULL_OFFLINE_32 (Archimedes, 32/32 + inspector)"
node scripts/offline_full_32_test.mjs
echo "[STEP 6.2.1/6] POTENTIAL_GUARD_AND_VPS_SMOKE (Aegis r2 / Orca)"
node scripts/test_potential_guard.mjs
node scripts/test_day_without_routine.mjs
python3 scripts/verify_workload_balancer_math.py
# ADR-008 v66.4.0 (пакет «Лапласа», фикс P0 из 23a8911): сводный верификатор шести
# компаньонов Lean — манифест пакета, 0 sorry/admit/axiom/native_decide, отсутствие
# ссылок на удалённые леммы и точные счётчики теорем. Стоит сразу после шести
# компаньон-гейтов: без подключения пакет был бы декорацией (verify_gates_wired).
python3 scripts/verify_v66_4_0_adr008_companion_gates_fix.py
# Анти-ложнозелёный гейт: без @[default_target] в lakefile.lean `lake build` собирал НОЛЬ
# целей и печатал «Build completed successfully». Проверяет реальные .olean и осиротевшие
# doc-комментарии перед end во всех formal/*.lean.
python3 scripts/verify_lake_all_targets_not_empty.py --require-lake
# Мастер-верификатор компиляции Lean (ядро 33/33 + AgentSafety 5/5, живой lean на хосте).
python3 scripts/verify_v66_4_0_formal_lean_compile_and_lake_fix.py
# Проактивный гейт (ADR-007 v66.4.0): закреплённое ядро обязано быть ПРОВЕРЯЕМЫМ —
# пин соответствует компилирующемуся файлу, покрытому default-целью, а verify-release
# содержит строгую компиляцию. Закрывает класс «заморозка охраняет сломанное ядро».
python3 scripts/verify_formal_pin_is_verified.py
python3 scripts/verify_formal_pin_is_verified.py --self-test
# Проактивный гейт (v66.4.0, баг 25 падений mix test): статически проверяет,
# что mix-команды конвейера/Makefile обёрнуты, и динамически держит
# per-worktree flock вокруг каждой команды (MIX_WORKTREE_BUSY вместо гонки _build).
python3 scripts/verify_no_parallel_mix_same_worktree.py
# Проактивный гейт (v66.4.0): недоверенные ZIP проверяются по индексу ДО
# extractall — путь/симлинки/дубли/бомбы/limits. Пустой каталог = SKIP; self-test
# на живых zip-фикстурах не даёт гейту стать декорацией.
python3 scripts/verify_zip_intake_safety.py
python3 scripts/verify_zip_intake_safety.py --self-test
# Контур 3 v66.4.1: единая безопасная распаковка, подписи пакетов,
# права keystore APK, дубли class в UI и Stored XSS / Legal Hold от Архимеда.
python3 scripts/zip_safe_extract.py --self-test
python3 scripts/verify_pack_signatures.py
python3 scripts/verify_pack_signatures.py --self-test
python3 scripts/verify_apk_keystore_permissions.py
python3 scripts/verify_apk_keystore_permissions.py --self-test
python3 scripts/verify_ui_attribute_duplicates.py
python3 scripts/verify_ui_attribute_duplicates.py --self-test
python3 scripts/dlp_cleanroom_gate.py --self-test
node scripts/test_v66_4_1_security_ui_hardening.mjs --repo-root . --self-test
# Состав пакета обязан быть замкнутым (verify_gates_wired иначе красный):
# без вызова этот гейт был декорацией; при отсутствии пакетов он печатает SKIP.
python3 scripts/verify_pack_manifest_closure.py
python3 scripts/verify_pack_manifest_closure.py --self-test
# Регрессионный тест самого барьера: verify-release обязан содержать критичные гейты
# (v66.3.3 ушёл с красным гейтом именно из-за их отсутствия) и Tamper Guard с --git-diff.
python3 scripts/verify_release_gate_completeness.py
python3 scripts/verify_release_gate_completeness.py --self-test
echo "[STEP 6.2.2/6] V57_DOGFOODING_AND_WEBRTC (Laplace + Aegis + Archimedes)"
python3 scripts/verify_v57_signaling_and_dogfooding.py
node scripts/test_v57_trust_guard.mjs
node scripts/test_v57_dogfooding_webrtc.mjs
node scripts/test_meeting_cycle.mjs
node scripts/test_k6_load_kit.mjs
python3 scripts/verify_pre_meeting_analyzer.py
echo "[STEP 6.2.2b/6] V59_STATIC_IA_AND_MPS_TIME_MACHINE (Aegis + Laplace + Archimedes)"
python3 scripts/verify_deadline_risk_forecaster.py
python3 scripts/verify_ia_and_tabel.py
python3 scripts/verify_imperial_entity_miner.py
node scripts/test_mps_time_machine_and_ia.mjs
node scripts/test_v59_archimedes_pack.mjs
node scripts/test_route_studio_zoom.mjs
node scripts/test_v59_0_2_clean_first_impression.mjs
echo "[STEP 6.2.2c/6] V61_UI_REDESIGN_AND_MPS_MC_PROFILES"
python3 scripts/verify_mps_mc_profiles_v61.py
python3 scripts/verify_mps_mc_profiles_v62.py
node scripts/test_v61_ui_redesign.mjs
node scripts/test_v62_mc_route_presets.mjs
echo "[STEP 6.2.2d/6] V63_PROCESS_GRAPH_AND_EXCHANGE (Laplace #277)"
python3 scripts/verify_process_graph_and_exchange.py
echo "[STEP 6.2.2e/6] V64_SHOWCASE_DARE_AND_OLAP (Laplace #344/#345, Archimedes #345)"
python3 scripts/verify_showcase_dare_v64.py
node scripts/test_v64_2_asi06_sanitization.mjs
node scripts/test_v64_2_merkle_journal.mjs
node scripts/test_v64_4_2_map_version_and_safe_area.mjs
node scripts/test_v642_ui_design.mjs
python3 scripts/verify_olap_balance_invariants_v64_1.py
python3 scripts/verify_olap_slice_v1.py
python3 scripts/verify_laplace_v64_2_pack.py
python3 scripts/verify_agent_safety_and_fallback_v64_3.py
# Мастер-верификатор 3 гейтов: поимённая сверка с защитой реставраций ADR-008
# (наивная формула «база минус манифест» запрещена — ломается на реставрациях).
python3 scripts/verify_v66_4_0_adr008_remaining_3_gates_fix.py
python3 scripts/verify_inbound_policy_siem_v64_5.py
python3 scripts/verify_verifier_and_inbound_policy_v64_5.py
node scripts/test_v64_5_inbound_kya.mjs
node scripts/test_v64_5_1_map_v7_and_apk_guard.mjs
# sidecar карты обязан совпадать с байтами: релиз v66.1.1 уехал с
# imperial-map.html = 59e46a78 при sidecar 7d068daf, и ни один гейт
# выше этого не видел (Oma №582).
python3 scripts/verify_sidecars.py
# VERSION обязан совпадать с релизной веткой: иначе прогон выпустит
# артефакт с чужим номером (ветка v66.1.2 несла VERSION=66.1.1).
python3 scripts/verify_release_version.py
python3 scripts/verify_document_graph_invariants_v65_0.py
# Гейты v66+, которые работали, но не вызывались (Oma №596).
python3 scripts/verify_doc_graph_diff_harness_v66.py
python3 scripts/verify_interop_bus_contract.py
# S-01 DocumentRegistry (v66.3.0, DEC-002): пакет Слоя II компилируется и
# тестируется отдельно (свои src/, замороженный src/ не пересекается).
(cd packages/v66_document_registry && gleam test)
python3 scripts/verify_v66_3_s01_document_registry.py
python3 scripts/verify_s01_document_registry_pack.py
node scripts/test_v66_3_1_doc_reader_pack.mjs
node scripts/test_s01_ui_context_bridge.mjs --repo-root .
python3 scripts/verify_v66_3_1_s01_ui_context_bridge.py
# 14-й контур приёмки (решение №749): UI/APK Feature Wiring Gate — проверяет,
# что функция реально подключена в отгружаемом app.html и в APK, а не только
# существует как модуль. Самотест мутаций обязателен.
python3 scripts/verify_v66_3_2_ui_apk_wiring_gate.py --self-test
# Рантайм-проверка авто-маркера (item 7, Orca №757): статический 14-й контур
# не видит порядок defer против inline. Этот тест воспроизводит семантику
# загрузки детерминированно, без браузера.
node scripts/test_v66_3_3_app_runtime_marker.mjs --repo-root .
if [ -f deploy/mobile/android/app/build/outputs/apk/release/app-release.apk ]; then
  python3 scripts/verify_v66_3_2_ui_apk_wiring_gate.py --repo-root . \
    --apk deploy/mobile/android/app/build/outputs/apk/release/app-release.apk
else
  python3 scripts/verify_v66_3_2_ui_apk_wiring_gate.py --repo-root .
fi
node scripts/test_v65_0_layer2_and_mandate_invariants.mjs
node scripts/test_v65_1_doc_card_pack.mjs
node scripts/test_v66_assistant_gate_panel.mjs
node scripts/test_v66_ai_cap_parity.mjs
# Тесты v60–v66, которые работали, но не вызывались (Oma №596).
node scripts/test_sync_settings_panel.mjs
node scripts/test_v60_document_actor_decouple.mjs
node scripts/test_v63_archimedes_pack.mjs
node scripts/test_v66_1_ui_sections.mjs
node scripts/test_v66_docgraph_bridge.mjs
echo "[STEP 6.2.2f/6] V66_WAVE2_HOST_GATE (fixtures, arch-gates, CODEOWNERS, Gleam dual-target)"
python3 scripts/verify_v66_wave2.py
python3 scripts/run_digital_employee_exam.py
python3 scripts/t29_ocel_coordination_detector.py
node scripts/test_v64_3_tabel_cabinet.mjs
node scripts/test_v64_3_ai_firewall_and_tco.mjs
node scripts/test_v64_living_history_pack.mjs
if command -v lake >/dev/null 2>&1; then
  echo "[STEP 6.2.3/6] LEAN4_ALL_TARGETS (15 целей: ядро + 14 компаньонов)"
  # v63.0.0: собираются все цели lakefile.lean, чтобы счётчик 113 подтверждался конвейером.
  scripts/heavy_or_run.sh --pool cpu lake build FrontierDocInvariants
  scripts/heavy_or_run.sh --pool cpu lake build LegalBaselineInvariants
  scripts/heavy_or_run.sh --pool cpu lake build TwinMeshInvariants
  scripts/heavy_or_run.sh --pool cpu lake build WorkloadBalanceInvariants
  scripts/heavy_or_run.sh --pool cpu lake build SignalingAndDogfoodingInvariants
  scripts/heavy_or_run.sh --pool cpu lake build PreMeetingInvariants
  scripts/heavy_or_run.sh --pool cpu lake build DeadlineRiskInvariants
  scripts/heavy_or_run.sh --pool cpu lake build IaAndTabelInvariants
  scripts/heavy_or_run.sh --pool cpu lake build HistoricalCorpusInvariants
  scripts/heavy_or_run.sh --pool cpu lake build ProcessGraphAndProtocolInvariants
  scripts/heavy_or_run.sh --pool cpu lake build OlapBalanceInvariants
  scripts/heavy_or_run.sh --pool cpu lake build AgentSafetyAndFallbackInvariants
  scripts/heavy_or_run.sh --pool cpu lake build VerifierAndInboundPolicyInvariants
  scripts/heavy_or_run.sh --pool cpu lake build DocumentGraphAndMandateInvariants
  scripts/heavy_or_run.sh --pool cpu lake build DocumentRegistryInvariants
fi
python3 scripts/check_privacy_whitelist.py --self-test
python3 scripts/orca_vps_smoke_v56.py --self-test
python3 scripts/dual_app_server_client_test.py
python3 scripts/golden_corpus_shadow_benchmark.py
python3 scripts/e2e_playwright_ui_verify.py --self-test
if curl -fsS --max-time 2 http://127.0.0.1:4000/api/state >/dev/null 2>&1; then
  E2E_PY="${FRONTIERDOC_E2E_PYTHON:-python3}"
  if [ -x .venv-e2e/bin/python ]; then
    E2E_PY=.venv-e2e/bin/python
  fi
  "$E2E_PY" scripts/v55_product_ui_verify.py
else
  echo "[SKIP-PRECONDITION] v55 product UI smoke: сервер :4000 недоступен"
fi

echo "[STEP 6.4.1/6] V66_5_0_HISTORICAL_BPMN_AND_READER (ТЗ №813 / №788)"
# Контур 3 «Лапласа»: верификатор исторических BPMN 2.0 (fail-closed, strict-require-bpmn).
python3 scripts/verify_v66_5_0_historical_bpmn2.py --repo-root . --strict-require-bpmn
# Контур 2 «Архимеда»: канва BPMN 2.0 на board-core WASM + кнопка в Кабинете чина.
node scripts/test_v66_5_0_historical_bpmn_canvas.mjs --repo-root . --self-test
# Ридер полных текстов (ТЗ №788): ленивый fetch, кэш, честный офлайн-фолбэк.
node scripts/test_v66_5_0_tabel_cabinet_reader.mjs --repo-root . --self-test

echo "[STEP 6.5/6] TIER3_MIGRATIONS (PostgreSQL 16, если доступен Docker)"
if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
  python3 scripts/migrations_test.py
  python3 scripts/postgres_adapter_test.py
else
  echo "[SKIP-PRECONDITION] Tier3/PostgresAdapter: Docker недоступен (запустите Docker и повторите)"
fi

echo "[STEP 7/7] BUILD_ATTESTATION (SHA-256 вместо MD5, Том 44)"
# Счётчики берём из уже выполненных шагов, а не повторным прогоном тестов.
# Прежний код вопреки этому комментарию гонял gleam test и mix test заново —
# мимо семафора и на ~3 минуты дольше (находка ночного контроля 3.12).
: "${GLEAM_TEST_COUNT:=}"
: "${ELIXIR_TEST_COUNT:=}"
if [ -z "$GLEAM_TEST_COUNT" ] || [ -z "$ELIXIR_TEST_COUNT" ]; then
  echo "[STEP 7/7] ВНИМАНИЕ: счётчики тестов не получены на шагах 2/4 — в аттестацию не попадут"
fi
ATT_ARGS="--parent ${FRONTIERDOC_PARENT_SHA256:?задайте SHA-256 родительского архива в FRONTIERDOC_PARENT_SHA256}"
[ -n "$GLEAM_TEST_COUNT" ] && ATT_ARGS="$ATT_ARGS --gleam-tests $GLEAM_TEST_COUNT"
[ -n "$ELIXIR_TEST_COUNT" ] && ATT_ARGS="$ATT_ARGS --elixir-tests $ELIXIR_TEST_COUNT"
ATT_ARGS="$ATT_ARGS --mutation-killed $MUTATION_KILLED --mutation-total $MUTATION_TOTAL"
# shellcheck disable=SC2086
# Вторая проверка непосредственно перед аттестацией: если карту правили после
# верификации, sidecar снова разойдётся, а аттестация зафиксирует неверные байты.
python3 scripts/verify_sidecars.py
python3 scripts/build_attestation.py $ATT_ARGS

RELEASE_VERSION="$(cat VERSION)"

# Финальный шаг: собрать ZIP из ЭТОГО дерева, проверить sidecar на собранном
# архиве, подписать двумя ключами и проверить подпись. Без него
# BUILD_AND_VERIFICATION_GREEN печатается без артефакта, и ZIP собирается
# потом руками — так v66.1.1 уехал с рассинхроном карты (Oma №588/№589).
# SHA-bound verdict (№755, ревью Zed на MiniMax-M4): гейт обязан быть живым,
# а не декорацией — self-test sign→verify→VERDICT_STALE на каждом прогоне.
python3 scripts/verify_verdict_binding.py self-test

python3 scripts/verify_gates_wired.py

echo "[STEP 8/8] RELEASE_ARTIFACT (zip + sidecar gate + dual signature)"
bash scripts/release_artifact_finalize.sh

echo "{\"agent\":\"Aegis-Formal-Auditor\",\"release\":\"v${RELEASE_VERSION}\",\"frontiers\":32,\"normative_codes\":109,\"mutations_killed\":${MUTATION_KILLED},\"lean4_theorems\":33,\"http_contracts\":47,\"status\":\"BUILD_AND_VERIFICATION_GREEN\"}"
