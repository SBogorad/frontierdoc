defmodule FrontierDoc.EDO.MedoEtranMchdClearingEngine do
  @moduledoc """
  Движок внешнего юридически значимого электронного документооборота (ЮЗЭДО ФНС УПД 5.03 по Приказу № ЕД-7-26/970@,
  онлайн-проверка МЧД 003 через ЦПРР ФНС по Приказу № ЕД-7-26/648@), шлюза АС B2B-Клиринг (режим АСУ-АСУ, накладные ГУ-29,
  ведомости ФДУ-92, акты ГУ-22 и контроль предоплаты на Едином лицевом счёте ЕЛС субсчёт № 4.1 по Регламенту авансового клиринга ЕЛС)
  и Межведомственного электронного документооборота МЭДО с ФОИВ (Постановление Правительства РФ № 754, Типовой регламент СЭД пп. 2.66–2.67).
  Вызывает Фронтир #24 (`medo_etran_mchd_clearing_frontier.gleam`) через `FrontierGate`.
  """

  alias FrontierDoc.Pipeline.FrontierGate

  @doc "Верифицирует пакеты внешнего контура СЭД: ФНС УПД 5.03 + МЧД ЦПРР, АС B2B-Клиринг (ЕЛС субсчёт 4.1) и МЭДО ФОИВ"
  def evaluate_external_edo_clearing(params \\ %{}) do
    upd_doc_id = Map.get(params, :upd_doc_id, "УПД-ФНС970-2026-503")
    upd_fmt_x100 = Map.get(params, :upd_format_version_x100, 503)
    mchd_active = Map.get(params, :mchd_cprr_active, true)
    upd_rub = Map.get(params, :upd_amount_rub, 240_000)
    mchd_limit_rub = Map.get(params, :mchd_max_limit_rub, 300_000)

    etran_doc_id = Map.get(params, :etran_doc_id, "B2B-Клиринг-ГУ29-ФДУ92-774")
    ukep_ok = Map.get(params, :ukep_verified, true)
    els_balance_rub = Map.get(params, :els_subaccount_balance_rub, 850_000)
    etran_charge_rub = Map.get(params, :etran_tariff_charge_rub, 195_000)

    medo_packet_id = Map.get(params, :medo_packet_id, "МЭДО-МИНТРАНС-2026-119")
    medo_passport = Map.get(params, :medo_passport_valid, true)
    foiv_ukep = Map.get(params, :foiv_ukep_attached, true)
    elapsed_days = Map.get(params, :elapsed_days, 5)
    deadline_days = Map.get(params, :statutory_deadline_days, 15)

    gate_res =
      FrontierGate.verify_medo_etran_mchd_clearing_gate(
        upd_doc_id,
        upd_fmt_x100,
        mchd_active,
        upd_rub,
        mchd_limit_rub,
        etran_doc_id,
        ukep_ok,
        els_balance_rub,
        etran_charge_rub,
        medo_packet_id,
        medo_passport,
        foiv_ukep,
        elapsed_days,
        deadline_days
      )

    %{
      fns_uzedo_upd970: %{
        upd_doc_id: upd_doc_id,
        upd_format_version: Float.round(upd_fmt_x100 / 100.0, 2),
        mchd_cprr_active: mchd_active,
        upd_amount_rub: upd_rub,
        mchd_max_limit_rub: mchd_limit_rub
      },
      etran_asu_els_gateway: %{
        etran_doc_id: etran_doc_id,
        forms_supported: ["ГУ-29 (Накладная)", "ФДУ-92 (Накопительная ведомость)", "ГУ-22 (Коммерческий акт)"],
        ukep_verified: ukep_ok,
        els_subaccount_4_1_balance_rub: els_balance_rub,
        etran_tariff_charge_rub: etran_charge_rub,
        els_post_reserve_balance_rub: els_balance_rub - etran_charge_rub
      },
      medo_foiv_gateway: %{
        medo_packet_id: medo_packet_id,
        medo_passport_valid: medo_passport,
        foiv_ukep_attached: foiv_ukep,
        elapsed_days: elapsed_days,
        statutory_deadline_days: deadline_days
      },
      frontier_24_status: gate_res
    }
  end
end
