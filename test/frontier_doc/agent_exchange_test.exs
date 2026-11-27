defmodule FrontierDoc.AgentExchangeTest do
  use ExUnit.Case, async: true

  alias FrontierDoc.AgentExchange

  @agent_sender %{
    role: "agent",
    actor_id: "agent-archimedes",
    mandate_id: "mnd-001",
    model_family: "gemini",
    key_fingerprint: "fp-arch"
  }

  test "AX-01 / PRT-F01 negative: agent cannot emit legal_effect=true or RESOLUTION_SIGNED" do
    assert {:error, :PRT_F01, :SIGNATORY_NOT_HUMAN} =
             AgentExchange.create_envelope(%{
               mechanism: "M3",
               artifact_type: "TECHNICAL_VERDICT",
               signatory_kind: "agent",
               legal_effect: true,
               sender: @agent_sender,
               facts: ["fact-1"],
               assumptions: ["assump-1"],
               confidence: 0.9
             })
  end

  test "AX-01b / PRT-F01 negative: insufficient tabel rank is rejected on legal signature" do
    assert {:error, :PRT_F01, :INSUFFICIENT_TABEL_RANK} =
             AgentExchange.create_envelope(
               %{
                 mechanism: "M7",
                 artifact_type: "RESOLUTION_SIGNED",
                 signatory_kind: "human_owner",
                 legal_effect: true,
                 mchd_ref: "MCHD-003-2026-01",
                 sender: %{role: "human_owner", actor_id: "human-1"}
               },
               tabel_rank_ok?: false
             )
  end

  test "AX-02 / PRT-F02 negative: reviewer sharing mandate_id or key_fingerprint fails CONFLICT_OF_INTEREST" do
    assert {:error, :PRT_F02, :CONFLICT_OF_INTEREST} =
             AgentExchange.create_envelope(%{
               mechanism: "M7",
               artifact_type: "AGENT_RECOMMENDATION",
               sender: @agent_sender,
               reviewer: %{
                 actor_id: "agent-other",
                 mandate_id: "mnd-001",
                 model_family: "claude",
                 key_fingerprint: "fp-other"
               }
             })
  end

  test "AX-06 / PRT-F02: unknown reviewer model_family marks degraded=true on low risk, rejects high risk" do
    {:ok, env_low} =
      AgentExchange.create_envelope(%{
        mechanism: "M7",
        artifact_type: "AGENT_RECOMMENDATION",
        risk_level: "low",
        sender: @agent_sender,
        reviewer: %{actor_id: "agent-other", mandate_id: "mnd-002", model_family: nil, key_fingerprint: "fp-other"}
      })

    assert env_low.degraded_atk05 == true

    assert {:error, :PRT_F02, :CONFLICT_OF_INTEREST_DEGRADED_HIGH_RISK} =
             AgentExchange.create_envelope(%{
               mechanism: "M7",
               artifact_type: "AGENT_RECOMMENDATION",
               risk_level: "high",
               sender: @agent_sender,
               reviewer: %{
                 actor_id: "agent-other",
                 mandate_id: "mnd-002",
                 model_family: nil,
                 key_fingerprint: "fp-other"
               }
             })
  end

  test "AX-03 / PRT-F04 negative: M6 package with pii_token requires exchange_coordinator" do
    assert {:error, :PRT_F04, :COORDINATOR_REQUIRED} =
             AgentExchange.create_envelope(%{
               mechanism: "M6",
               artifact_type: "DATA_PACKAGE",
               sender: @agent_sender,
               pii_tokens: ["pii_tok_abc123"],
               coordinator_id: nil
             })
  end

  test "PRT-F03 negative: revoked mandate triggers KILL_SWITCH" do
    assert {:error, :PRT_F03, :MANDATE_REVOKED_KILL_SWITCH} =
             AgentExchange.create_envelope(
               %{mechanism: "M5", artifact_type: "EXECUTOR_MATCH", sender: @agent_sender},
               mandate_active?: false
             )
  end

  test "AX-04 / PRT-F06 negative: unclassified M8 command requires human_owner acceptance" do
    assert {:error, :PRT_F06, :HUMAN_ACCEPTANCE_REQUIRED} =
             AgentExchange.create_envelope(%{
               mechanism: "M8",
               artifact_type: "COMMAND_REQUEST",
               command_name: "unknown_custom_command",
               risk_level: "low",
               confidence: 0.95,
               sender: @agent_sender
             })
  end

  test "AX-07 & AX-08: idempotent delivery deduplicates same key and WAL failure keeps envelope in SENT" do
    {:ok, draft} =
      AgentExchange.create_envelope(%{
        mechanism: "M6",
        artifact_type: "DATA_PACKAGE",
        thread_id: "thr-1",
        causation_id: "cause-1",
        sender: @agent_sender,
        payload: %{doc: "d1"}
      })

    {:ok, sent} = AgentExchange.transition(draft, "SENT")

    # AX-08: WAL unavailable keeps SENT
    assert {:error, :WAL_UNAVAILABLE_STAY_SENT, :disk_full, stayed} =
             AgentExchange.transition(sent, "DELIVERED", wal_writer_fn: fn _ -> {:error, :disk_full} end)

    assert stayed.state == "SENT"

    # Recovery + AX-07 idempotency
    {:ok, delivered, seen1} = AgentExchange.deliver_idempotent(sent, MapSet.new())
    assert delivered.state == "DELIVERED"
    assert is_binary(delivered.audit_hash)

    assert {:duplicate, ^sent, ^seen1} = AgentExchange.deliver_idempotent(sent, seen1)
  end

  test "Lifecycle DRAFT -> SENT -> DELIVERED -> READ -> REJECTED -> RECONSIDERATION_REQUEST" do
    {:ok, e0} =
      AgentExchange.create_envelope(%{mechanism: "M7", artifact_type: "AGENT_RECOMMENDATION", sender: @agent_sender})

    {:ok, e1} = AgentExchange.transition(e0, "SENT")
    {:ok, e2} = AgentExchange.transition(e1, "DELIVERED")
    {:ok, e3} = AgentExchange.transition(e2, "READ")
    {:ok, e4} = AgentExchange.transition(e3, "REJECTED")

    {:ok, recons} =
      AgentExchange.request_reconsideration(e4, %{
        artifact_type: "AGENT_RECOMMENDATION",
        sender: @agent_sender
      })

    assert recons.reconsideration_of == e4.envelope_id
    assert recons.thread_id == e4.thread_id
  end
end
