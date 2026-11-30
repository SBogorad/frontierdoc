defmodule FrontierDoc.V660AgentPolicyAndRefereeTest do
  use ExUnit.Case, async: false

  alias FrontierDoc.Layer2.RuleArchive
  alias FrontierDoc.Security.AgentPolicy
  alias FrontierDoc.Security.AssistantDecidingReferee, as: Referee

  @human %{actor_kind: :human}
  @agent %{actor_kind: :agent, operation: :write}

  defp doc(kind, opts \\ %{}) do
    Map.merge(
      %{uuid: "D-1", kind: kind, group: "INFORMATIONAL", agent_policy_level: 3},
      Map.new(opts)
    )
  end

  describe "матрица допуска 0..3" do
    test "уровень 0 запрещает всё" do
      assert {:deny, "AGENT_PROCESSING_FORBIDDEN"} =
               AgentPolicy.authorize(doc("memo_report", agent_policy_level: 0), @agent)
    end

    test "уровень 1 — только чтение и аналитика" do
      d = doc("memo_report", agent_policy_level: 1)
      assert :allow = AgentPolicy.authorize(d, %{actor_kind: :agent, operation: :read})
      assert {:deny, "AGENT_WRITE_FORBIDDEN"} = AgentPolicy.authorize(d, @agent)
    end

    test "уровень 2 требует Human Gate" do
      d = doc("memo_report", agent_policy_level: 2)
      assert :human_gate = AgentPolicy.authorize(d, @agent)
    end

    test "уровень 3 — детерминированное автоисполнение для типовых справок" do
      assert :allow = AgentPolicy.authorize(doc("memo_report"), @agent)
    end

    test "уровень 3 архитектурно заблокирован для rule и распорядительных record" do
      assert AgentPolicy.allowed_level(doc("instruction", agent_policy_level: 3)) == 2
      assert AgentPolicy.allowed_level(doc("order", agent_policy_level: 3)) == 2
      assert AgentPolicy.allowed_level(doc("directive", agent_policy_level: 3)) == 2
    end

    test "unstructured_clause_detected жёстко блокирует уровень 3" do
      assert AgentPolicy.allowed_level(doc("memo_report", unstructured_clause_detected: true)) == 2
    end

    test "агент никогда не подписывает — SIGNATORY_NOT_HUMAN безусловно" do
      assert {:deny, "SIGNATORY_NOT_HUMAN"} =
               AgentPolicy.authorize(doc("memo_report"), %{actor_kind: :agent, signing: true})
    end
  end

  describe "Human Gate уровня 2" do
    test "структура шлюза несёт исходный фрагмент, сырые параметры и правило" do
      gate =
        AgentPolicy.human_gate(
          doc("memo_report", agent_policy_level: 2),
          %{
            actor_kind: :human,
            confirmed: true,
            source_fragment: "Пункт 4.2 документа",
            raw_params: %{amount: 100},
            triggered_rule: "R-42",
            human_edits: 1,
            reviewed_fragments: 4
          }
        )

      assert gate.source_fragment == "Пункт 4.2 документа"
      assert gate.raw_params == %{amount: 100}
      assert gate.triggered_rule == "R-42"
      assert gate.override_rate == 0.25
      assert gate.decision == :approved
    end

    test "анти-штамповка: 100% правок помечается stamp_risk" do
      gate =
        AgentPolicy.human_gate(doc("memo_report"), %{
          actor_kind: :human,
          confirmed: true,
          human_edits: 3,
          reviewed_fragments: 3
        })

      assert gate.stamp_risk? == true
    end

    test "без human-подтверждения fail-closed" do
      gate = AgentPolicy.human_gate(doc("memo_report"), %{actor_kind: :agent, confirmed: true})
      assert gate.decision == :pending_human
    end
  end

  describe "архивация правила (ISO 9001 A.6)" do
    test "предыдущая редакция становится неизменяемой записью :record" do
      prev = %{uuid: "R-1", kind: "instruction", version: 3, entity_class: :rule}
      next = %{uuid: "R-2", kind: "instruction", version: 4, entity_class: :rule}

      assert {:ok, result} = RuleArchive.archive_previous(prev, next)
      assert result.archived.entity_class == :record
      assert result.archived.mutable == false
      assert result.archived.lifecycle_status == "superseded"
      assert result.archived.superseded_by == "R-2"
      assert result.successor.version == 4
    end

    test "без-incremента версии fail-closed" do
      assert {:error, :version_not_incremented, _} =
               RuleArchive.archive_previous(
                 %{kind: "instruction", version: 3, entity_class: :rule},
                 %{kind: "instruction", version: 3, entity_class: :rule}
               )
    end

    test "архивируется только правило" do
      assert {:error, :not_a_rule, _} =
               RuleArchive.archive_previous(
                 %{kind: "order", version: 1, entity_class: :record},
                 %{kind: "instruction", version: 2, entity_class: :rule}
               )
    end
  end

  describe "CoordinationReferee — Решено ассистентом" do
    test "informal разрешает ассистенту без действия человека" do
      assert :allow = Referee.review(doc("greeting"), %{actor_kind: :agent, operation: :write})
    end

    test "опция эскалации переводит informal в запись :record" do
      assert {:escalated, record} =
               Referee.review(doc("notice"), %{actor_kind: :agent, escalate_to_record: true})

      assert record.entity_class == :record
      assert record.mutable == false
      assert record.escalation_reason == "ASSISTANT_DECIDED_ESCALATION"
    end

    test "rule и распорядительные записи требуют Human Gate" do
      assert :human_gate = Referee.review(doc("instruction"), %{actor_kind: :agent})
      assert :human_gate = Referee.review(doc("order"), %{actor_kind: :agent})
    end

    test "агент не подписывает — unconditional" do
      assert {:deny, "SIGNATORY_NOT_HUMAN"} =
               Referee.review(doc("greeting"), %{actor_kind: :agent, signing: true})
    end

    test "политика арбитра машиночитаема" do
      assert Referee.policy().schema == "frontierdoc.assistant_deciding_referee_v1"
    end
  end
end
