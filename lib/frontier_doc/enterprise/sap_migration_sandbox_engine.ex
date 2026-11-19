defmodule FrontierDoc.Enterprise.SapMigrationSandboxEngine do
  @moduledoc """
  Движок поэтапного вытеснения SAP Logon (`SAP GUI / SAP ERP` -> `Inertia.js 2.0 Deferred Props + Lustre`),
  безопасного парсинга и проверки УКЭП ГОСТ Р 34.10-2012 / МЧД ФНС 003 через Rust NIF (`Gleamler`)
  и управления 3-уровневой песочницей цифровых сотрудников (`Wasmtime` / `Anthropic srt` / `Firecracker MicroVM`)
  по стандарту ISO/IEC 42001:2023.
  Сквозным образом вызывает Фронтир #17 (`sap_migration_sandbox_frontier.gleam`) через `FrontierGate`.
  """

  alias FrontierDoc.Pipeline.FrontierGate

  @doc "Верифицирует параметры вытеснения экрана SAP GUI, криптопроверку ГОСТ/МЧД в Gleamler NIF и профиль изоляции песочницы ИИ"
  def evaluate_sap_and_sandbox_gate(params \\ %{}) do
    tx_code = Map.get(params, :transaction_code, "MIRO->UPD-RECONCILE")
    shell_ttfb_ms = Map.get(params, :shell_ttfb_ms, 18)
    max_ttfb_ms = Map.get(params, :max_shell_ttfb_ms, 50)
    typespec_wrapped = Map.get(params, :rfc_bapi_wrapped_in_typespec, true)

    doc_id = Map.get(params, :doc_id, "УПД-СМЕЖ-2026-802")
    streebog_bits = Map.get(params, :gost_streebog_bits, 256)
    mchd_version = Map.get(params, :mchd_format_version, 3)
    cprr_active = Map.get(params, :cprr_status_active, true)
    panic_guarded = Map.get(params, :rust_nif_panic_guarded, true)

    sandbox_tier = Map.get(params, :sandbox_tier, 3)
    cold_start_ms = Map.get(params, :cold_start_ms, 115)
    max_cold_start_ms = Map.get(params, :max_tier_cold_start_ms, 150)
    shared_docker = Map.get(params, :host_kernel_shared_docker, false)
    egress_denied = Map.get(params, :network_egress_denied, true)

    gate_res =
      FrontierGate.verify_sap_migration_and_sandbox(
        tx_code,
        shell_ttfb_ms,
        max_ttfb_ms,
        typespec_wrapped,
        doc_id,
        streebog_bits,
        mchd_version,
        cprr_active,
        panic_guarded,
        sandbox_tier,
        cold_start_ms,
        max_cold_start_ms,
        shared_docker,
        egress_denied
      )

    tier_label =
      case sandbox_tier do
        1 -> "Эшелон 1: WebAssembly (Wasmtime / WASI — потоковый парсинг)"
        2 -> "Эшелон 2: ОС-песочница (Anthropic srt / bubblewrap / Landlock)"
        _ -> "Эшелон 3: Аппаратная микро-ВМ (AWS Firecracker / Kata KVM)"
      end

    %{
      sap_migration: %{
        legacy_transaction: tx_code,
        ui_engine: "Inertia.js 2.0 (Deferred Props + Prefetching) + Lustre (Gleam -> JS)",
        shell_ttfb_ms: shell_ttfb_ms,
        max_allowed_ttfb_ms: max_ttfb_ms,
        rfc_bapi_wrapped_in_typespec: typespec_wrapped
      },
      crypto_gleamler_nif: %{
        doc_id: doc_id,
        gost_algorithm: "ГОСТ Р 34.10-2012 / ГОСТ Р 34.11-2012 Стрибог-#{streebog_bits}",
        mchd_format: "ФНС 00#{mchd_version}",
        cprr_status_active: cprr_active,
        rust_nif_panic_guarded: panic_guarded
      },
      ai_sandbox_iso42001: %{
        tier: sandbox_tier,
        tier_description: tier_label,
        cold_start_ms: cold_start_ms,
        max_tier_cold_start_ms: max_cold_start_ms,
        host_kernel_shared_docker: shared_docker,
        network_egress_denied: egress_denied
      },
      frontier_17_status: gate_res
    }
  end
end
