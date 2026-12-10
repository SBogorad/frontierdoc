.PHONY: guard fuzz mutate run docker-up reset-demo verify-release verify-wave2 verify-s01 verify-wiring verify-verdict verify-supply-gates

guard:
	bash scripts/pre_commit_guard.sh

fuzz:
	python3 scripts/contract_fuzzer.py

mutate:
	python3 scripts/mutation_verify.py

run:
	./run_web_console.sh

docker-up:
	docker compose up --build -d

reset-demo:
	curl -s -X POST http://localhost:4000/api/demo/reset | python3 -m json.tool

# Волна 2 (решение №450): проверка релиза из пустого /tmp, подписи, корпуса паритета
# и герметичной стыковки пакетов. Значения ZIP/APK/папки пакетов — через переменные.
ZIP ?= $(shell ls -1 frontier_doc_open_enterprise_v*_russian_ui.zip 2>/dev/null | tail -1)
APK ?= $(if $(filter 1,$(BUILD_APK)),$(shell ls -1 frontierdoc-offline-v*.apk 2>/dev/null | tail -1),)
V66_PACKS_DIR ?=

# S-01 DocumentRegistry (v66.3.0): пакет Слоя II + формальные инварианты.
verify-s01:
	cd packages/v66_document_registry && gleam test
	python3 scripts/verify_v66_3_s01_document_registry.py
	python3 scripts/verify_s01_document_registry_pack.py
	node scripts/test_v66_3_1_doc_reader_pack.mjs
	node scripts/test_s01_ui_context_bridge.mjs --repo-root .
	python3 scripts/verify_v66_3_1_s01_ui_context_bridge.py

# 14-й контур: UI/APK Feature Wiring Gate (решение «Эгиды» №749).
verify-wiring:
	# Семафор mix-by-worktree: защитить _build от параллельных команд в одном дереве
	python3 scripts/verify_no_parallel_mix_same_worktree.py
	python3 scripts/verify_v66_3_2_ui_apk_wiring_gate.py --self-test
	python3 scripts/verify_v66_3_2_ui_apk_wiring_gate.py --repo-root . $(if $(APK),--apk "$(APK)",)
	node scripts/test_v66_3_3_app_runtime_marker.mjs --repo-root .

# SHA-bound verdict (№755 / ревью Zed на MiniMax-M4): гейт обязан быть
# подключён — самопроверка sign→verify→VERDICT_STALE на каждом прогоне.
verify-verdict:
	python3 scripts/verify_verdict_binding.py self-test

# Supply-chain / deploy RED self-tests. Does not build a release, does not
# touch VERSION or build_attestation.json, and does not run the full pipeline.
verify-supply-gates:
	bash scripts/release_artifact_finalize.sh --self-test
	python3 -O scripts/run_all_laplace_gates.py --self-test
	python3 -O scripts/verify_laplace_supply_security_r2.py --self-test
	python3 -O scripts/verify_laplace_supply_security_r2.py --repo-root .
	python3 scripts/zip_safe_extract.py --self-test
	node scripts/test_security_audit_20261210.mjs
	cd deploy/mobile && npm audit --package-lock-only --omit=dev

verify-wave2:
	python3 scripts/verify_v66_wave2.py $(if $(V66_PACKS_DIR),--packs-dir $(V66_PACKS_DIR),)

# Релизный прогон: V66_PACKS_DIR обязателен (замечание «Архимеда» — шаг не должен
# проскакивать молча). Для быстрой локальной проверки используйте `make verify-wave2`.
verify-release:
	@test -n "$(ZIP)" || (echo "VERIFY_RELEASE_FAIL: не найден релизный ZIP" && exit 1)
	@if [ "$(BUILD_APK)" = "1" ]; then test -n "$(APK)" || (echo "VERIFY_RELEASE_FAIL: BUILD_APK=1, но APK не найден" && exit 1); else echo "[APK-SKIP] BUILD_APK=0 — APK не требуется"; fi
	@test -n "$(V66_PACKS_DIR)" || (echo "VERIFY_RELEASE_FAIL: задайте V66_PACKS_DIR=<каталог ZIP-пакетов> (релизный прогон не пропускает стыковку)" && exit 1)
	@echo "[1/5] проверка ZIP из пустого /tmp"
	@tmp=$$(mktemp -d) && python3 scripts/zip_safe_extract.py --zip "$(ZIP)" --dest "$$tmp" && test -d "$$tmp"/frontier-doc-cursus-publicus && rm -rf "$$tmp"
	@echo "[2/5] двойная подпись ZIP"
	python3 scripts/sign_zip_detached.py verify --zip "$(ZIP)" --sig "$(ZIP).sig.json" --keys config/agent_keys.json --min-signers 2
	@echo "[2.4/5] гигиена и Tamper Guard на распакованном ZIP (ADR-007)"
	@test -z "$(FRONTIERDOC_GATE_CHANGE_CARD)" || echo "[ADR-007] явное разрешение на правку гейта: $(FRONTIERDOC_GATE_CHANGE_CARD)"
	@tmp=$$(mktemp -d) && python3 scripts/zip_safe_extract.py --zip "$(ZIP)" --dest "$$tmp" && \
	  python3 scripts/aegis_tamper_and_hygiene_gate.py --root "$$tmp"/frontier-doc-cursus-publicus \
	    --git-root . \
	    --git-diff "$${FRONTIERDOC_DIFF_BASE:-$$(git describe --tags --abbrev=0 2>/dev/null || echo HEAD~1)}..HEAD" \
	    $(if $(FRONTIERDOC_GATE_CHANGE_CARD),--allow-gate-change) && \
	  rm -rf "$$tmp"
	@echo "[2.5/5] DLP / Clean-Room гейт"
	python3 scripts/dlp_cleanroom_gate.py --zip "$(ZIP)"
	python3 scripts/dlp_cleanroom_gate.py --self-test
	@if [ "$(BUILD_APK)" = "1" ]; then python3 scripts/verify_apk_keystore_permissions.py; else echo "[APK-SKIP] verify_apk_keystore_permissions"; fi
	python3 scripts/verify_ui_attribute_duplicates.py --root .
	node scripts/test_v66_4_1_security_ui_hardening.mjs --repo-root . --self-test
	@echo "[2.7/5] S-01 DocumentRegistry (пакет Слоя II + инварианты)"
	@$(MAKE) --no-print-directory verify-s01
	@echo "[2.8/5] 14-й контур: UI/APK Feature Wiring Gate"
	@$(MAKE) --no-print-directory verify-wiring
	@echo "[2.9/5] строгая компиляция Elixir (--force --warnings-as-errors)"
	@echo "      ВНИМАНИЕ: не запускать параллельно с mutation_verify.py (мутирует src/)"
	python3 scripts/verify_no_parallel_mix_same_worktree.py --root . -- scripts/heavy_or_run.sh --pool cpu mix compile --force --warnings-as-errors
	@echo "[2.10/5] формальные гейты Lean: 6 компаньонов + 3 гейта + анти-ложнозелёный lake"
	python3 scripts/verify_v66_4_0_adr008_companion_gates_fix.py
	python3 scripts/verify_lake_all_targets_not_empty.py --require-lake
	python3 scripts/verify_v66_4_0_formal_lean_compile_and_lake_fix.py
	python3 scripts/verify_zip_intake_safety.py --packs-dir "$(V66_PACKS_DIR)"
	python3 scripts/zip_safe_extract.py --self-test
	python3 scripts/verify_pack_signatures.py --packs-dir "$(V66_PACKS_DIR)"
	python3 scripts/verify_pack_signatures.py --self-test
	python3 scripts/verify_apk_keystore_permissions.py --self-test
	python3 scripts/verify_ui_attribute_duplicates.py --self-test
	python3 scripts/verify_pack_manifest_closure.py --packs-dir "$(V66_PACKS_DIR)"
	python3 scripts/verify_package_lean_compiles.py --packs-dir "$(V66_PACKS_DIR)"
	python3 scripts/verify_formal_pin_is_verified.py
	python3 scripts/verify_v66_4_0_adr008_remaining_3_gates_fix.py
	@echo "[2.11/5] регрессионные барьеры конвейера (не дают уйти с красным гейтом)"
	node scripts/test_frontend_security_20261210.mjs
	node scripts/test_security_audit_20261210.mjs
	bash scripts/release_artifact_finalize.sh --self-test
	python3 scripts/test_release_attestation_gate.py
	python3 scripts/verify_sidecars.py
	python3 scripts/verify_attestation.py
	python3 scripts/verify_gates_wired.py
	python3 scripts/contract_fuzzer.py
	python3 scripts/mutation_verify.py
	python3 scripts/e2e_playwright_ui_verify.py --self-test
	@echo "[2.12/5] v66.5.0: исторические BPMN 2.0 и ридер полных текстов (ТЗ №813 / №788)"
	python3 scripts/verify_v66_5_0_historical_bpmn2.py --repo-root . --bpmn-dir priv/historical_1885/bpmn --correspondence priv/historical_1885/correspondence_by_rank_v64_3.json --strict-require-bpmn
	node scripts/test_v66_5_0_historical_bpmn_canvas.mjs --repo-root . --self-test
	node scripts/test_v66_5_0_tabel_cabinet_reader.mjs --repo-root . --self-test
	@echo "[2.12.2/5] v66.5.1: deploy-preflight + catalog-to-detail parity"
	python3 scripts/verify_v66_5_1_deploy_preflight.py --self-test
	python3 scripts/verify_v66_5_1_deploy_preflight.py --repo-root .
	python3 scripts/verify_v66_5_1_catalog_detail_parity.py --self-test
	python3 scripts/verify_v66_5_1_catalog_detail_parity.py --repo-root .
	node scripts/test_v66_5_1_proactive_ui_e2e.mjs --repo-root . --self-test
	node scripts/test_v66_5_1_tabel_reader_ux_polish.mjs --repo-root . --self-test
	@echo "[2.12.3a/5] ADR-011: каноничный Lustre-бандл (BUILD_APK=0 тоже собирается)"
	sh scripts/build_lustre_ui.sh
	test -s priv/ui/lustre/frontierdoc_ui.js
	node scripts/test_dev_v0_1_0_stage1_cms_ai_ui_r1.mjs
	python3 -O scripts/verify_cms_assistant_acl_and_promotion_gates.py --self-test
	python3 -O scripts/verify_cms_assistant_acl_and_promotion_gates.py --repo-root . --require-lean
	@echo "[2.12.3/5] v0.1.0: панель «Написать / Входящие» (задача №894)"
	node scripts/test_v0_1_0_messaging_panel.mjs --repo-root . --self-test
	@echo "[2.12.3b/5] UI-пакет Архимеда v1.1: панель «Год 1885»"
	node scripts/test_v0_2_0_imperial_year_1885_ui.mjs --repo-root . --self-test
	@echo "[2.12.3c/5] ADR-010: app cleanup + strict historical isolation gate"
	node scripts/test_dev_v0_1_0_app_cleanup_adr010.mjs
	python3 -O scripts/verify_adr010_historical_isolation.py --repo-root . --repo-mode
	python3 -O scripts/verify_adr010_historical_isolation.py --repo-root . --self-test --repo-mode
	@echo "[2.12.3d/5] S-01/S-16 TDD: гейт «Лапласа» + живой Lean"
	python3 -O scripts/verify_dev_v0_1_0_s01_s16_tdd.py --repo-root . --self-test --repo-mode
	python3 -O scripts/verify_dev_v0_1_0_s01_s16_tdd.py --repo-root . --repo-mode --require-lake
	@echo "[2.12.3d2/5] S-01/S-16 Oma Audit r2 + Anti-False-Green Lean 4"
	python3 -O scripts/verify_dev_v0_1_0_s01_s16_oma_audit_r2.py --repo-root . --repo-mode --self-test
	python3 scripts/verify_no_parallel_mix_same_worktree.py --root . -- scripts/heavy_or_run.sh --pool cpu python3 -O scripts/verify_dev_v0_1_0_s01_s16_oma_audit_r2.py --repo-root . --repo-mode --require-beam
	python3 -O scripts/verify_lean4_anti_false_green_gate.py --self-test
	python3 -O scripts/verify_lean4_anti_false_green_gate.py --repo-root . --require-lake --min-targets 15 --min-theorems 33 --json
	@echo "[2.12.3e/5] S-01/S-16 API-контракт и UI графа процессов r1"
	python3 -O scripts/verify_dev_v0_1_0_s01_s16_api_contract_and_agents.py --repo-root . --repo-mode
	python3 -O scripts/verify_dev_v0_1_0_s01_s16_api_contract_and_agents.py --repo-root . --self-test --repo-mode
	node scripts/test_dev_v0_1_0_s16_process_graph_ui.mjs
	@echo "[2.12.3e2/5] S-01/S-16 API r2 + Human Gate; корпус 1885 purity gate"
	node scripts/test_dev_v0_1_0_s01_s16_http_api_r2.mjs
	python3 -O scripts/verify_historical_1885_corpus_purity.py --repo-root .
	python3 -O scripts/verify_historical_1885_corpus_purity.py --self-test
	@echo "[2.12.3f/5] Релокация витрины 1885 в priv/historical_1885/"
	node scripts/test_dev_v0_1_0_historical_1885_relocation.mjs

	@echo "[2.12.4/5] Лаплас: общий раннер 8 гейтов и пакеты Слоя II"
	python3 -O scripts/run_all_laplace_gates.py --self-test
	python3 -O scripts/verify_laplace_supply_security_r2.py --self-test
	python3 -O scripts/verify_laplace_supply_security_r2.py --repo-root .
	@echo "[2.12.4b/5] Wave A1-A2: toolchain probe + единый реестр гейтов"
	python3 -O scripts/toolchain_probe.py --self-test
	python3 -O scripts/toolchain_probe.py --repo-root . --profile ci
	python3 -O scripts/audit_gates_registry.py --self-test
	python3 -O scripts/audit_gates_registry.py --repo-root .
	python3 -O scripts/verify_v0_2_0_year1885_lean_and_scenario.py --self-test --repo-mode
	python3 -O scripts/verify_v66_6_0_math_showcase_lab.py --self-test
	python3 -O scripts/verify_v66_6_0_openapi_compat.py --self-test
	python3 -O scripts/verify_v66_6_0_propp_morphology.py --self-test
	python3 -O scripts/verify_v66_6_0_site_parity_semantic.py --self-test
	@echo "[2.12.1/5] каталог инвариантов безопасности (Hermes, mise + heavy)"
	python3 scripts/verify_no_parallel_mix_same_worktree.py --root . -- scripts/heavy_or_run.sh --pool cpu python3 scripts/verify_security_invariants.py
	@echo "[3/5] корпус паритета"
	python3 scripts/parity_corpus_verify.py
	python3 scripts/parity_corpus_runner.py --mode self
	@echo "[4/5] герметичная стыковка + паритет таргетов Gleam"
	python3 scripts/dry_run_merge.py --self-test
	PATH=/usr/bin:/bin python3 scripts/dry_run_merge.py $$(find "$(V66_PACKS_DIR)" -maxdepth 1 -type f -name "*.zip" -print) --golden-fixtures contracts/golden_fixtures_v66.json --allow-dev-ui-packages
	python3 scripts/verify_v66_wave2.py --packs-dir "$(V66_PACKS_DIR)"
	@echo "[5/5] хост-гейт Волны 2"
	python3 scripts/verify_v66_wave2.py
	@echo "VERIFY_RELEASE_OK"
