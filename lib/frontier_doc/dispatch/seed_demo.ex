defmodule FrontierDoc.Dispatch.SeedDemo do
  @moduledoc """
  Предзаполняет СЭД демонстрационными документами Юлия Цезаря, Марка Агриппы
  и цифровых сотрудников, включая полный 3-уровневый граф связности (DAG: CUI -> CIM -> IRS).
  """
  alias FrontierDoc.Dispatch.DocumentActor

  def seed!(server \\ DocumentActor) do
    caesar = %{
      mandate_id: "DIPLOMA-CAESAR-001",
      signer_name: "Гай Юлий Цезарь",
      role: :consul_imperator,
      home_unit: :rome_h_q,
      actor_kind: :human,
      evectio_valid: true
    }

    agrippa = %{
      mandate_id: "DIPLOMA-AGRIPPA-002",
      signer_name: "Марк Випсаний Агриппа",
      role: :praefectus_vehiculorum,
      home_unit: :rome_dispatch,
      actor_kind: :human,
      evectio_valid: true
    }

    tiro_agent = %{
      mandate_id: "DIPLOMA-TIRO-AI-009",
      signer_name: "Цифровой референт Тирон (AI)",
      role: :consul_imperator,
      home_unit: :rome_h_q,
      actor_kind: {:ai_agent, :consul_imperator, 500_000},
      evectio_valid: true
    }

    # 1. Уровень 1 DAG (CUI): Валидная директива UIC 406 от Цезаря во все 4 провинции
    doc1 = %{
      doc_id: "DIR-UIC406-709-A",
      title: "Императорский приказ о выделении ниток графика для зерновых эшелонов (UIC 406 / COTIF CUI)",
      amount_sesterces: 420_000,
      parent_doc_id: nil,
      sla_policy: %{ack_sla_hours: 12, retention_years: 15},
      payload: %{
        type: :cui_capacity,
        corridor: "Roma — Mediolanum — Tarraco — Alexandria",
        util_pct: 78,
        headway_min: 6
      }
    }

    all_provinces = ["PROV-GALLIA", "PROV-HISPANIA", "PROV-SYRIA", "PROV-AEGYPTUS"]
    DocumentActor.sign_and_broadcast(server, caesar, doc1, all_provinces)

    DocumentActor.acknowledge_receipt(
      server,
      "DIR-UIC406-709-A",
      "PROV-GALLIA",
      "Децим Юний Брут (Legatus Pro Praetore)",
      :acknowledged,
      "Принято к исполнению по узлу Медиолан, пути свободны"
    )

    # 2. Уровень 2 DAG (CIM -> CUI): Дочерняя международная накладная COTIF CIM / RID от Марка Агриппы
    doc2 = %{
      doc_id: "CIM-RID-709-B",
      title: "Международная накладная CIM на перевозку сигнального масла (RID UN 1267, во исполнение DIR-UIC406-709-A)",
      amount_sesterces: 185_000,
      parent_doc_id: "DIR-UIC406-709-A",
      sla_policy: %{ack_sla_hours: 8, retention_years: 10},
      payload: %{
        type: :cim_consignment,
        cargo: "Масло сигнальное для семафоров (RID Class 3)",
        axle_x10: 210,
        is_rid: true,
        un_code: "UN1267"
      }
    }

    DocumentActor.sign_and_broadcast(server, agrippa, doc2, ["PROV-SYRIA", "PROV-AEGYPTUS"])

    # 3. Уровень 3 DAG (IRS -> CIM): Расчетно-клиринговая ведомость UIC IRS 30301
    doc3_irs = %{
      doc_id: "IRS-30301-709-C",
      title: "Междорожная клиринговая ведомость IRS 30301 по накладной CIM-RID-709-B",
      amount_sesterces: 160_000,
      parent_doc_id: "CIM-RID-709-B",
      payload: %{
        type: :irs_settlement,
        period: "709 AUC Q4",
        contract_max: 500_000
      }
    }

    DocumentActor.sign_and_broadcast(server, agrippa, doc3_irs, ["PROV-SYRIA", "PROV-AEGYPTUS"])

    # 4. Заблокированная попытка цифрового сотрудника самостоятельно разослать приказ UIC 406 без подписи человека
    doc4_ai_blocked = %{
      doc_id: "DIR-UIC406-AI-BLOCKED",
      title: "Попытка автономной рассылки графика цифровым сотрудником без визы Цезаря",
      amount_sesterces: 210_000,
      payload: %{
        type: :cui_capacity,
        corridor: "Roma — Capua Express",
        util_pct: 76,
        headway_min: 5
      }
    }

    DocumentActor.sign_and_broadcast(server, tiro_agent, doc4_ai_blocked, ["PROV-GALLIA"])

    # 5. Заблокированный на Фронтире Gleam документ (превышение 85% загрузки UIC 406 и интервал 2 мин)
    doc5_blocked = %{
      doc_id: "DIR-UIC406-QUARANTINE",
      title: "Сверхнормативный график прохода через Альпийский однопутный перевал",
      amount_sesterces: 310_000,
      payload: %{
        type: :cui_capacity,
        corridor: "Alpes Maritimae Single-Track Pass",
        util_pct: 94,
        headway_min: 2
      }
    }

    DocumentActor.sign_and_broadcast(server, agrippa, doc5_blocked, ["PROV-GALLIA", "PROV-HISPANIA"])
    :ok
  end
end
