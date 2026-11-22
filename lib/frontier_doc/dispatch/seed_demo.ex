defmodule FrontierDoc.Dispatch.SeedDemo do
  @moduledoc """
  Предзаполняет СЭД демонстрационными документами эпохи Генерального регламента 1720 г.
  и Табели о рангах 1722 г.: Правительствующий Сенат, коллегии и Сибирская губерния.
  Сохраняется полный 3-уровневый граф связности (DAG: CUI -> CIM -> IRS).
  """
  alias FrontierDoc.Dispatch.DocumentActor

  def seed!(server \\ DocumentActor) do
    _general_prosecutor = %{
      mandate_id: "DIPLOMA-CAESAR-001",
      signer_name: "Генерал-прокурор Правительствующего Сената",
      role: :consul_imperator,
      home_unit: :rome_h_q,
      actor_kind: :human,
      evectio_valid: true
    }

    admiral_college = %{
      mandate_id: "DIPLOMA-AGRIPPA-002",
      signer_name: "Президент Адмиралтейств-коллегии",
      role: :praefectus_vehiculorum,
      home_unit: :rome_dispatch,
      actor_kind: :human,
      evectio_valid: true
    }

    berg_college = %{
      mandate_id: "DIPLOMA-GALLIA-003",
      signer_name: "Президент Берг-коллегии",
      role: :legatus_pro_praetore,
      home_unit: :prov_gallia,
      actor_kind: :human,
      evectio_valid: true
    }

    _chamber_college = %{
      mandate_id: "DIPLOMA-HISPANIA-004",
      signer_name: "Президент Камер-коллегии",
      role: :legatus_pro_praetore,
      home_unit: :prov_hispania,
      actor_kind: :human,
      evectio_valid: true
    }

    siberia_governor = %{
      mandate_id: "DIPLOMA-SYRIA-005",
      signer_name: "Губернатор Сибирской губернии",
      role: :proconsul,
      home_unit: :prov_syria,
      actor_kind: :human,
      evectio_valid: true
    }

    ober_secretary = %{
      mandate_id: "DIPLOMA-AEGYPTUS-006",
      signer_name: "Обер-секретарь канцелярии",
      role: :praefectus_aegypti,
      home_unit: :prov_aegyptus,
      actor_kind: :human,
      evectio_valid: true
    }

    clerk_assistant = %{
      mandate_id: "DIPLOMA-TIRO-AI-009",
      signer_name: "Канцелярский помощник (ИИ)",
      role: :consul_imperator,
      home_unit: :rome_h_q,
      actor_kind: {:ai_agent, :consul_imperator, 500_000},
      evectio_valid: true
    }

    # 1. Уровень 1 DAG (CUI): указ об отпуске корабельного леса и парусины.
    doc1 = %{
      doc_id: "DIR-UIC406-709-A",
      title:
        "Указ об отпуске корабельного дуба и парусины на Санкт-Петербургскую Адмиралтейскую верфь (1721 г.) — по Высочайшему повелению о достройке линейных кораблей Балтийского флота к летней навигации: Камер-коллегии отпустить 1200 дубовых кряжей и 800 трубок парусного полотна вышневолоцких мануфактур под надзором корабельного мастера; 14 500 рублей 50 копеек",
      amount_sesterces: 14_500,
      parent_doc_id: nil,
      sla_policy: %{ack_sla_hours: 12, retention_years: 15},
      payload: %{
        type: :cui_capacity,
        corridor: "Санкт-Петербург — Вышний Волочек — Адмиралтейская верфь",
        util_pct: 70,
        headway_min: 6
      }
    }

    all_provinces = ["PROV-GALLIA", "PROV-HISPANIA", "PROV-SYRIA", "PROV-AEGYPTUS"]
    DocumentActor.sign_and_broadcast(server, admiral_college, doc1, all_provinces)

    DocumentActor.acknowledge_receipt(
      server,
      "DIR-UIC406-709-A",
      "PROV-GALLIA",
      "Президент Берг-коллегии",
      :acknowledged,
      "Принято к исполнению: дубовые кряжи и парусина отпущены под надзором корабельного мастера"
    )

    # 2. Уровень 2 DAG (CIM -> CUI): доношение Берг-коллегии о казённом железе и меди.
    doc2 = %{
      doc_id: "CIM-RID-709-B",
      title:
        "Доношение Берг-коллегии о поставке казённого уральского железа и пушечной меди с Невьянских заводов — 5000 пуд железа кричного и 1200 пуд меди чистой для отливки орудий на Сестрорецких заводах, расчёт по приёмным ведомостям за вычетом десятинной пошлины; 8 900 рублей",
      amount_sesterces: 8_900,
      parent_doc_id: "DIR-UIC406-709-A",
      sla_policy: %{ack_sla_hours: 8, retention_years: 10},
      payload: %{
        type: :cim_consignment,
        cargo: "Железо кричное 5000 пуд и медь чистая 1200 пуд (Невьянские заводы — Сестрорецкие заводы)",
        axle_x10: 210,
        is_rid: false,
        un_code: nil
      }
    }

    DocumentActor.sign_and_broadcast(server, berg_college, doc2, ["PROV-SYRIA", "PROV-AEGYPTUS"])

    # 3. Уровень 3 DAG (IRS): сводная ведомость Камер-коллегии по Сибирской губернии.
    doc3_irs = %{
      doc_id: "IRS-30301-709-C",
      title:
        "Сводная ведомость Камер-коллегии о проверке казённых сборов и расчётов по Сибирской губернии — ревизия счетных книг Тобольской и Иркутской канцелярий, недоимка 420 рублей взыскана с канцеляристов; 64 300 рублей 20 копеек",
      amount_sesterces: 64_300,
      parent_doc_id: nil,
      payload: %{
        type: :irs_settlement,
        period: "1721 г. — Тобольск, Иркутск",
        contract_max: 70_000
      }
    }

    DocumentActor.sign_and_broadcast(server, siberia_governor, doc3_irs, [
      "PROV-SYRIA",
      "PROV-AEGYPTUS"
    ])

    # 4. Протокол присутствия Сената: автономная рассылка без визы человека блокируется.
    doc4_ai_blocked = %{
      doc_id: "DIR-UIC406-AI-BLOCKED",
      title:
        "Протокол присутствия Правительствующего Сената — указ об освидетельствовании ладожских каналов и плотин, комиссия инженерных офицеров при полном кворуме сенаторов, 1500 рублей на проезд и содержание комиссии; автономная рассылка без визы генерал-прокурора заблокирована",
      amount_sesterces: 1_500,
      payload: %{
        type: :cui_capacity,
        corridor: "Санкт-Петербург — Ладога — Шлиссельбург",
        util_pct: 65,
        headway_min: 8
      }
    }

    DocumentActor.sign_and_broadcast(server, clerk_assistant, doc4_ai_blocked, ["PROV-GALLIA"])

    # 5. Прошение об отпуске: нулевая сумма удерживает документ в карантине турникета.
    doc5_blocked = %{
      doc_id: "DIR-UIC406-QUARANTINE",
      title:
        "Прошение об отпуске с назначением временного исправляющего должность — отбытие в родовое имение на 30 дней, передача дел, печатей и производств канцелярскому помощнику, проверка пересечений с графиком заседаний Сената; 0 рублей",
      amount_sesterces: 0,
      payload: %{
        type: :cui_capacity,
        corridor: "Санкт-Петербург — родовое имение",
        util_pct: 55,
        headway_min: 10
      }
    }

    DocumentActor.sign_and_broadcast(server, ober_secretary, doc5_blocked, [
      "PROV-GALLIA",
      "PROV-HISPANIA"
    ])

    :ok
  end
end
