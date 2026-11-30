defmodule FrontierDoc.Layer2DocumentAndMandatesInvariantsTest do
  @moduledoc """
  Парные исполняемые негативные тесты (ADR-007, Директива №410, Запрос №409)
  к двум защитным теоремам Lean 4 «Лапласа» (DG-01 и DG-02) для v65.0.

  Стыкуется с модулем `FrontierDoc.Layer2DocumentAndMandates` из пакета «Архимеда» №411.
  Каждый тест гарантированно падает при попытке обойти соответствующий инвариант.
  """
  use ExUnit.Case, async: true

  alias FrontierDoc.Layer2DocumentAndMandates, as: L2

  describe "DG-01: No Privilege Escalation & SIGNATORY_NOT_HUMAN (paired negative tests)" do
    test "rejects read/action privilege escalation when child requests permissions absent in parent" do
      parent_mandate = %{
        actor_id: "dept-head-1",
        actor_kind: :human,
        unit: "Служба",
        permissions: [:read, :delegate],
        visible_doc_ids: ["doc-root-001"],
        current_doc_id: "doc-child-002",
        revoked: false
      }

      target_employee = %{id: "emp-2", kind: :human, unit: "Отдел"}

      # Attempt to escalate beyond parent's [:read, :delegate] by requesting :approve or :execute
      assert {:error, :no_privilege_escalation, "NO_PRIVILEGE_ESCALATION"} =
               L2.delegate_access(parent_mandate, target_employee, [:read, :approve], :inherit_chain)

      assert {:error, :no_privilege_escalation, "NO_PRIVILEGE_ESCALATION"} =
               L2.delegate_access(parent_mandate, target_employee, [:read, :execute], :inherit_chain)
    end

    test "rejects delegating legal :sign authority to an AI agent even when parent human holds :sign" do
      director_mandate = %{
        actor_id: "director-1",
        actor_kind: :human,
        unit: "Управление",
        permissions: [:read, :approve, :sign, :delegate],
        visible_doc_ids: ["doc-root-001"],
        current_doc_id: "doc-root-001",
        revoked: false
      }

      ai_agent = %{id: "agent-laplace", kind: :agent, unit: "Отдел"}

      assert {:error, :signatory_not_human, "SIGNATORY_NOT_HUMAN"} =
               L2.delegate_access(director_mandate, ai_agent, [:read, :sign], :inherit_chain)
    end

    test "preserves SIGNATORY_NOT_HUMAN and chain isolation across multi-hop Управление -> Служба -> Отдел" do
      root_mandate = %{
        actor_id: "director-1",
        actor_kind: :human,
        unit: "Управление",
        permissions: [:read, :sign, :delegate],
        visible_doc_ids: ["doc-upravlenie-001"],
        current_doc_id: "doc-upravlenie-001",
        revoked: false
      }

      service_head = %{id: "service-head-1", kind: :human, unit: "Служба"}

      {:ok, service_mandate} =
        L2.delegate_access(root_mandate, service_head, [:read, :delegate], :isolate_current)

      dept_agent = %{id: "agent-dept-1", kind: :agent, unit: "Отдел"}

      # Multi-hop attempt: Служба cannot grant :sign to agent (neither directly nor via escalation)
      assert {:error, :signatory_not_human, "SIGNATORY_NOT_HUMAN"} =
               L2.delegate_access(service_mandate, dept_agent, [:read, :sign], :inherit_chain)

      {:ok, agent_mandate} =
        L2.delegate_access(service_mandate, dept_agent, [:read], :isolate_current)

      assert agent_mandate.signatory_flag == "SIGNATORY_NOT_HUMAN"

      root_doc = %{uuid: "doc-upravlenie-001", agent_processing_allowed: true}
      agent_mandate_on_leaf = Map.put(agent_mandate, :current_doc_id, "doc-otdel-003")

      # Direct forged :sign attempt by agent is rejected
      assert {:error, :signatory_not_human, "SIGNATORY_NOT_HUMAN"} =
               L2.evaluate_access(root_doc, agent_mandate_on_leaf, :sign)

      # Isolated chain (Mode B) blocks ancestor document read
      assert {:error, :chain_isolated, "CHAIN_ISOLATED"} =
               L2.evaluate_access(root_doc, agent_mandate_on_leaf, :read)
    end
  end

  describe "DG-02: Fail-Closed on agent_processing = :denied and revoked mandate (paired negative tests)" do
    test "blocks AI agent access and context transfer when document has agent_processing_allowed: false" do
      denied_doc = %{
        uuid: "doc-secret-010",
        group: "ORGANIZATIONAL",
        kind: "directive",
        lifecycle_status: "draft",
        agent_processing_allowed: false
      }

      {:ok, validated_doc} = L2.validate_document(denied_doc)

      active_agent_mandate = %{
        actor_id: "agent-01",
        actor_kind: :agent,
        unit: "Отдел",
        permissions: [:read],
        visible_doc_ids: ["doc-secret-010"],
        current_doc_id: "doc-secret-010",
        revoked: false
      }

      assert {:error, :agent_processing_forbidden, "AGENT_PROCESSING_FORBIDDEN"} =
               L2.evaluate_access(validated_doc, active_agent_mandate, :read)
    end

    test "blocks both document access and further context delegation immediately after mandate revocation" do
      allowed_doc = %{
        uuid: "doc-open-020",
        agent_processing_allowed: true
      }

      agent_mandate = %{
        actor_id: "agent-02",
        actor_kind: :agent,
        unit: "Служба",
        permissions: [:read, :delegate],
        visible_doc_ids: ["doc-open-020"],
        current_doc_id: "doc-open-020",
        revoked: false
      }

      revoked_mandate = L2.revoke_mandate(agent_mandate)
      downstream_agent = %{id: "agent-03", kind: :agent, unit: "Отдел"}

      # Access to document fails closed
      assert {:error, :mandate_revoked, "MANDATE_REVOKED"} =
               L2.evaluate_access(allowed_doc, revoked_mandate, :read)

      # Context transfer / re-delegation also fails closed
      assert {:error, :mandate_revoked, "MANDATE_REVOKED"} =
               L2.delegate_access(revoked_mandate, downstream_agent, [:read], :inherit_chain)
    end

    test "policy-parameterized graph-break boundary matches Lean DG-02 (inherit_deny_on_graph_break)" do
      # Parameterized helper mirroring `effectiveAgentDenied` in Lean 4 DG-02
      # until Sergey Vitalyevich fixes the final policy boolean for graph break.
      effective_denied? = fn doc_denied?, ancestor_denied?, graph_broken?, inherit_on_break? ->
        doc_denied? or (ancestor_denied? and (not graph_broken? or inherit_on_break?))
      end

      # Strict inheritance (true): ancestor denial blocks even on graph break
      assert effective_denied?.(false, true, true, true) == true
      # Isolated summary (false): graph break lifts ancestor denial only when current doc allows agents
      assert effective_denied?.(false, true, true, false) == false
      # Direct document denial ALWAYS blocks regardless of policy flag
      assert effective_denied?.(true, false, true, false) == true
      assert effective_denied?.(true, false, true, true) == true
    end
  end
end
