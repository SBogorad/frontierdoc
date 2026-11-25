defmodule FrontierDoc.DispatchTest do
  use ExUnit.Case, async: true
  alias FrontierDoc.Dispatch.DocumentActor
  alias FrontierDoc.Pipeline.FrontierGate
  alias FrontierDoc.Agents.AgentWorker

  setup do
    {:ok, pid} = DocumentActor.start_link(name: nil)
    %{server: pid}
  end

  test "Цезарь подписывает директиву UIC 406, рассылает в 4 провинции и проходит проверку хеш-цепочки Меркла (verify_audit_chain)", %{server: pid} do
    caesar_mandate = %{
      mandate_id: "DIPLOMA-CAESAR-709",
      signer_name: "Гай Юлий Цезарь",
      role: :consul_imperator,
      home_unit: :rome_h_q,
      actor_kind: :human,
      evectio_valid: true
    }

    directive_doc = %{
      doc_id: "DIR-UIC406-100",
      title: "Циркуляр о выделении ниток графика для снабжения провинций (UIC 406)",
      amount_sesterces: 450_000,
      payload: %{
        type: :cui_capacity,
        corridor: "Roma — Mediolanum — Tarraco",
        util_pct: 80,
        headway_min: 5
      }
    }

    provinces = ["PROV-GALLIA", "PROV-HISPANIA", "PROV-SYRIA", "PROV-AEGYPTUS"]

    assert {:ok, record} = DocumentActor.sign_and_broadcast(pid, caesar_mandate, directive_doc, provinces)
    assert record.status == :broadcasted

    assert {:ok, _updated} =
             DocumentActor.acknowledge_receipt(
               pid,
               "DIR-UIC406-100",
               "PROV-GALLIA",
               "Децим Юний Брут (Legatus Pro Praetore)",
               :acknowledged,
               "Нитка графика принята к исполнению по станции Медиолан"
             )

    assert {:ok, 2} = DocumentActor.verify_audit_chain(pid)
  end

  test "chain checkpoint advances across calls", %{server: pid} do
    mandate = %{mandate_id: "DIPLOMA-CHAIN-1", signer_name: "Tester", role: :consul_imperator,
      home_unit: :rome_h_q, actor_kind: :human, evectio_valid: true}
    doc = %{doc_id: "DOC-CHAIN-1", title: "Циркуляр о проверке инкрементальной цепочки аудита",
      amount_sesterces: 10,
      payload: %{type: :cui_capacity, corridor: "Roma", util_pct: 50, headway_min: 5}}

    assert {:ok, _} = DocumentActor.sign_and_broadcast(pid, mandate, doc, ["PROV-GALLIA"])
    assert {:ok, 1} = DocumentActor.verify_audit_chain(pid)
    assert {:ok, 1} = DocumentActor.verify_audit_chain(pid)

    assert {:ok, _} = DocumentActor.acknowledge_receipt(pid, "DOC-CHAIN-1", "PROV-GALLIA", "Tester", :acknowledged, "ok")
    assert {:ok, 2} = DocumentActor.verify_audit_chain(pid)
    assert {:ok, 2} = DocumentActor.verify_audit_chain(pid)
  end

  test "chain corruption stays sticky", %{server: pid} do
    :sys.replace_state(pid, fn state ->
      %{state | chain_check: %{verified_seq: 0, verified_hash: "0000", status: :corrupted}}
    end)

    assert {:corrupted, 0} = DocumentActor.verify_audit_chain(pid)
    assert {:corrupted, 0} = DocumentActor.verify_audit_chain(pid)
  end

  test "Топологический контроль блокирует отправку в Испанию (PROV-HISPANIA) без транзитной Галлии (PROV-GALLIA)", %{server: pid} do
    caesar_mandate = %{
      mandate_id: "DIPLOMA-CAESAR-709",
      signer_name: "Гай Юлий Цезарь",
      role: :consul_imperator,
      home_unit: :rome_h_q,
      actor_kind: :human,
      evectio_valid: true
    }

    doc = %{
      doc_id: "DIR-TOPO-FAIL",
      title: "Транзит в Тарракон в обход Медиолана",
      amount_sesterces: 180_000,
      payload: %{type: :cui_capacity, corridor: "Roma — Tarraco", util_pct: 72, headway_min: 6}
    }

    assert {:quarantine, record} =
             DocumentActor.sign_and_broadcast(pid, caesar_mandate, doc, ["PROV-HISPANIA"])

    assert Enum.any?(record.violations, fn v -> v.regulation_code == "COTIF-CUI-TRANSIT" end)
  end

  test "Защита от TOCTOU: блокировка подписи, если документ был изменён после предпроверки цифровым референтом", %{server: pid} do
    caesar_mandate = %{
      mandate_id: "DIPLOMA-CAESAR-709",
      signer_name: "Гай Юлий Цезарь",
      role: :consul_imperator,
      home_unit: :rome_h_q,
      actor_kind: :human,
      evectio_valid: true
    }

    instruction = "Срочно пропустить состав через Галлию с загрузкой 94% и интервалом 2 минуты на 220 тыс"
    assert {:ok, agent_res} = AgentWorker.draft_with_self_repair(instruction, caesar_mandate)

    expected_fp = agent_res.precheck_receipt.canonical_fingerprint
    tampered_doc = Map.put(agent_res.draft, :amount_sesterces, 999_000)

    assert {:quarantine, record} =
             DocumentActor.sign_and_broadcast(
               pid,
               caesar_mandate,
               tampered_doc,
               ["PROV-GALLIA"],
               expected_fp
             )

    assert Enum.any?(record.violations, fn v -> v.regulation_code == "AI-SEC-TOCTOU" end)
  end

  test "Цифровой сотрудник проходит DryRunPrecheck, но блокируется при попытке самостоятельной рассылки UIC 406", %{server: pid} do
    agent_mandate = %{
      mandate_id: "DIPLOMA-AGENT-01",
      signer_name: "Цифровой референт Тирон",
      role: :consul_imperator,
      home_unit: :rome_h_q,
      actor_kind: {:ai_agent, :consul_imperator, 500_000},
      evectio_valid: true
    }

    valid_uic_doc = %{
      doc_id: "DIR-UIC406-AI",
      title: "Приказ графика, подготовленный цифровым сотрудником",
      amount_sesterces: 200_000,
      payload: %{
        type: :cui_capacity,
        corridor: "Via Appia",
        util_pct: 75,
        headway_min: 5
      }
    }

    assert {:ok, _} = FrontierGate.precheck_draft(agent_mandate, valid_uic_doc)

    assert {:quarantine, record} =
             DocumentActor.sign_and_broadcast(pid, agent_mandate, valid_uic_doc, ["PROV-GALLIA"])

    assert record.status == :quarantined
    assert Enum.any?(record.violations, fn v -> v.regulation_code == "AI-GOV-FRONTIER" end)
  end
  test "Сквозной граф документов (DAG CUI -> CIM -> IRS) и каскадная приостановка при отзыве родителя", %{server: pid} do
    caesar = %{
      mandate_id: "DIPLOMA-CAESAR-709",
      signer_name: "Гай Юлий Цезарь",
      role: :consul_imperator,
      home_unit: :rome_h_q,
      actor_kind: :human,
      evectio_valid: true
    }

    cui_doc = %{
      doc_id: "DAG-CUI-1",
      title: "Приказ нитки графика",
      amount_sesterces: 300_000,
      payload: %{type: :cui_capacity, corridor: "Roma — Mediolanum", util_pct: 75, headway_min: 5}
    }

    cim_doc = %{
      doc_id: "DAG-CIM-2",
      title: "Дочерняя накладная CIM",
      amount_sesterces: 200_000,
      parent_doc_id: "DAG-CUI-1",
      payload: %{type: :cim_consignment, cargo: "Зерно", axle_x10: 200, is_rid: false, un_code: ""}
    }

    irs_over_doc = %{
      doc_id: "DAG-IRS-OVER",
      title: "Ведомость с превышением суммы родительской накладной",
      amount_sesterces: 250_000,
      parent_doc_id: "DAG-CIM-2",
      payload: %{type: :irs_settlement, period: "709 AUC Q4", contract_max: 500_000}
    }

    assert {:ok, _} = DocumentActor.sign_and_broadcast(pid, caesar, cui_doc, ["PROV-GALLIA"])
    assert {:ok, _} = DocumentActor.sign_and_broadcast(pid, caesar, cim_doc, ["PROV-GALLIA"])
    assert {:quarantine, q_rec} = DocumentActor.sign_and_broadcast(pid, caesar, irs_over_doc, ["PROV-GALLIA"])
    assert Enum.any?(q_rec.violations, fn v -> v.regulation_code == "UIC-IRS-30301-LINK" end)

    assert {:ok, revoked, ["DAG-CIM-2"]} =
             DocumentActor.revoke_document(pid, "DAG-CUI-1", "Гай Юлий Цезарь", "Закрытие перевала")
    assert revoked.status == :revoked
    assert DocumentActor.get_document_status(pid, "DAG-CIM-2").status == :suspended_by_parent
  end
  test "Защита от дробления бюджета (UIC-IRS-30301-CUMULATIVE): блокировка второй накладной при превышении остатка родителя", %{server: pid} do
    caesar = %{
      mandate_id: "DIPLOMA-CAESAR-709",
      signer_name: "Гай Юлий Цезарь",
      role: :consul_imperator,
      home_unit: :rome_h_q,
      actor_kind: :human,
      evectio_valid: true
    }

    cui_parent = %{
      doc_id: "CUI-BUDGET-300",
      title: "Приказ нитки на 300 000 HS",
      amount_sesterces: 300_000,
      payload: %{type: :cui_capacity, corridor: "Roma — Mediolanum", util_pct: 75, headway_min: 5}
    }

    cim_child1 = %{
      doc_id: "CIM-SPLIT-1",
      title: "Первая накладная на 180 000 HS",
      amount_sesterces: 180_000,
      parent_doc_id: "CUI-BUDGET-300",
      payload: %{type: :cim_consignment, cargo: "Зерно 1", axle_x10: 200, is_rid: false, un_code: ""}
    }

    cim_child2 = %{
      doc_id: "CIM-SPLIT-2",
      title: "Вторая накладная на 170 000 HS (суммарно 350 000 > 300 000)",
      amount_sesterces: 170_000,
      parent_doc_id: "CUI-BUDGET-300",
      payload: %{type: :cim_consignment, cargo: "Зерно 2", axle_x10: 200, is_rid: false, un_code: ""}
    }

    assert {:ok, _} = DocumentActor.sign_and_broadcast(pid, caesar, cui_parent, ["PROV-GALLIA"])
    assert {:ok, _} = DocumentActor.sign_and_broadcast(pid, caesar, cim_child1, ["PROV-GALLIA"])
    assert {:quarantine, q_split} = DocumentActor.sign_and_broadcast(pid, caesar, cim_child2, ["PROV-GALLIA"])
    assert Enum.any?(q_split.violations, fn v -> v.regulation_code == "UIC-IRS-30301-CUMULATIVE" end)
  end
  test "Юридическое удержание (MOREQ-LEGAL-HOLD-FREEZE) блокирует отзыв документа, а DLP блокирует утечки секретов", %{server: pid} do
    caesar = %{
      mandate_id: "DIPLOMA-CAESAR-709",
      signer_name: "Гай Юлий Цезарь",
      role: :consul_imperator,
      home_unit: :rome_h_q,
      actor_kind: :human,
      evectio_valid: true
    }

    doc = %{
      doc_id: "DOC-HOLD-100",
      title: "Контракт на поставку с защитой Legal Hold",
      amount_sesterces: 150_000,
      payload: %{type: :irs_settlement, period: "709 AUC Q4", contract_max: 500_000}
    }

    assert {:ok, _} = DocumentActor.sign_and_broadcast(pid, caesar, doc, ["PROV-GALLIA"])
    assert {:ok, held} = DocumentActor.set_legal_hold(pid, "DOC-HOLD-100", true, "Гай Юлий Цезарь", "Арбитражная проверка")
    assert held.legal_hold == true

    assert {:error, :legal_hold_active, violations, _} =
             DocumentActor.revoke_document(pid, "DOC-HOLD-100", "Гай Юлий Цезарь", "Попытка отзыва")
    assert Enum.any?(violations, fn v -> v.regulation_code == "MOREQ-LEGAL-HOLD-FREEZE" end)

    leaked_doc = %{
      doc_id: "DOC-DLP-LEAK",
      title: "Передача secret_token и закрытый ключ ЭЦП в открытом поле",
      amount_sesterces: 50_000,
      payload: %{type: :irs_settlement, period: "709 AUC Q4", contract_max: 500_000}
    }

    assert {:quarantine, q_dlp} = DocumentActor.sign_and_broadcast(pid, caesar, leaked_doc, ["PROV-GALLIA"])
    assert Enum.any?(q_dlp.violations, fn v -> v.regulation_code == "AI-DLP-REDACTION" end)
  end
  test "Релиз v13: асимметричная ЭЦП Ed25519 (:crypto), непрозрачный допуск Gleam (VerifiedPermit) и журнал :disk_log", %{server: pid} do
    caesar = %{
      mandate_id: "DIPLOMA-CAESAR-709",
      signer_name: "Гай Юлий Цезарь",
      role: :consul_imperator,
      home_unit: :rome_h_q,
      actor_kind: :human,
      evectio_valid: true
    }

    doc = %{
      doc_id: "DOC-ED25519-V13",
      title: "Приказ с криптоподписью Ed25519 и непрозрачным пропуском Gleam",
      amount_sesterces: 180_000,
      payload: %{type: :cui_capacity, corridor: "Roma — Mediolanum", util_pct: 75, headway_min: 5}
    }

    assert {:ok, rec} = DocumentActor.sign_and_broadcast(pid, caesar, doc, ["PROV-GALLIA"])
    assert rec.frontier_receipt.ed25519_verified == true
    assert String.length(rec.frontier_receipt.ed25519_signature) == 128
    assert String.length(rec.frontier_receipt.ed25519_public_key) == 64
    assert rec.frontier_receipt.opaque_permit_id == "PERMIT-DOC-ED25519-V13"

    assert {:ok, wal_entries} = FrontierDoc.Storage.StorageEngine.read_merkle_disk_log()
    assert Enum.any?(wal_entries, fn e -> Map.get(e, :doc_id) == "DOC-ED25519-V13" end)
  end
  test "CQRS / Event Sourcing (AshCommanded): проверка OCC-блокировки и Time-Travel реконструкции агрегатов", %{server: pid} do
    alias FrontierDoc.CQRS.DocumentAggregate

    assert :ok =
             DocumentAggregate.verify_command_envelope("DOC-1", 2, 2, %{
               command_id: "CMD-1",
               causation_id: "CAUS-1",
               correlation_id: "CORR-1"
             })

    assert {:error, occ_err} =
             DocumentAggregate.verify_command_envelope("DOC-1", 1, 2, %{
               command_id: "CMD-1",
               causation_id: "CAUS-1",
               correlation_id: "CORR-1"
             })

    assert occ_err.regulation_code == "CQRS-OCC-CONCURRENCY"

    caesar = %{
      mandate_id: "DIPLOMA-CAESAR-709",
      signer_name: "Гай Юлий Цезарь",
      role: :consul_imperator,
      home_unit: :rome_h_q,
      actor_kind: :human,
      evectio_valid: true
    }

    doc = %{
      doc_id: "DOC-CQRS-TIME-1",
      title: "Приказ с поддержкой Time-Travel реконструкции состояния",
      amount_sesterces: 140_000,
      payload: %{type: :cui_capacity, corridor: "Roma — Mediolanum", util_pct: 70, headway_min: 5}
    }

    assert {:ok, _} = DocumentActor.sign_and_broadcast(pid, caesar, doc, ["PROV-GALLIA"])
    assert {:ok, _} = DocumentActor.set_legal_hold(pid, "DOC-CQRS-TIME-1", true, "Гай Юлий Цезарь", "Проверка")

    audit = DocumentActor.list_audit_log(pid)
    # Проигрываем поток событий только до 1-го события (до наложения Legal Hold)
    snap_t1 = DocumentAggregate.replay_audit_stream(audit, 1)
    agg_t1 = Enum.find(snap_t1.aggregates, &(&1.doc_id == "DOC-CQRS-TIME-1"))
    assert agg_t1.status == :broadcasted
    assert agg_t1.legal_hold == false
    assert agg_t1.stream_version == 1

    # Проигрываем поток полностью (после наложения Legal Hold)
    snap_t2 = DocumentAggregate.replay_audit_stream(audit, :infinity)
    agg_t2 = Enum.find(snap_t2.aggregates, &(&1.doc_id == "DOC-CQRS-TIME-1"))
    assert agg_t2.legal_hold == true
    assert agg_t2.stream_version == 2
  end
  test "Релиз v41: персистентность DocumentActor (save_snapshot/load_snapshot [:safe]) при перезапуске процесса" do
    snap_path = "priv/data/test_snapshot_v41.etf"
    _ = File.rm(snap_path)
    {:ok, pid1} = DocumentActor.start_link(name: nil, snapshot_path: snap_path)

    caesar = %{
      mandate_id: "DIPLOMA-CAESAR-709",
      signer_name: "Гай Юлий Цезарь",
      role: :consul_imperator,
      home_unit: :rome_h_q,
      actor_kind: :human,
      evectio_valid: true
    }

    doc = %{
      doc_id: "DOC-SNAP-V41",
      title: "Приказ с проверкой восстановления снапшота после рестарта",
      amount_sesterces: 120_000,
      payload: %{type: :cui_capacity, corridor: "Roma — Mediolanum", util_pct: 70, headway_min: 5}
    }

    assert {:ok, _} = DocumentActor.sign_and_broadcast(pid1, caesar, doc, ["PROV-GALLIA"])
    GenServer.stop(pid1)

    {:ok, pid2} = DocumentActor.start_link(name: nil, snapshot_path: snap_path)
    restored = DocumentActor.get_document_status(pid2, "DOC-SNAP-V41")
    assert restored != nil
    assert restored.status == :broadcasted
    assert {:ok, 1} = DocumentActor.verify_audit_chain(pid2)
    GenServer.stop(pid2)
    _ = File.rm(snap_path)
  end
end
