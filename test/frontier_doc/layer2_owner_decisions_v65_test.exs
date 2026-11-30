defmodule FrontierDoc.Layer2OwnerDecisionsV65Test do
  @moduledoc """
  Четыре решения владельца на v65.0 (запрос №409, реализация по акту №425).
  Каждое решение проверяется отдельным тестом — по правилу «одно условие — один тест».
  """
  use ExUnit.Case, async: true

  alias FrontierDoc.Layer2DocumentAndMandates, as: L2

  defp doc(overrides \\ %{}) do
    Map.merge(
      %{
        uuid: "DOC-1",
        kind: :order,
        group: :organizational,
        agent_processing_allowed: true,
        import_discrepancy: false,
        registrable: true
      },
      overrides
    )
  end

  defp mandate(overrides \\ %{}) do
    Map.merge(
      %{
        actor_id: "emp-1",
        actor_kind: :agent,
        unit: "Отдел",
        permissions: [:read, :draft],
        visible_doc_ids: ["DOC-1"],
        current_doc_id: "DOC-1",
        revoked: false,
        graph_broken: false,
        ancestor_agent_denied: false
      },
      overrides
    )
  end

  test "политика владельца зафиксирована в коде" do
    assert %{
             inherit_deny_on_graph_break: false,
             mandate_revocation_notifies: false,
             import_discrepancy_blocks_signing: false,
             signed_document_moves_to_execution: false
           } = L2.owner_policy()
  end

  test "решение 1: при обрыве графа запрет предка НЕ наследуется" do
    d = doc(%{agent_processing_allowed: true})
    m = mandate(%{graph_broken: true, ancestor_agent_denied: true})

    assert L2.effective_agent_allowed(d, m) == true
    assert {:ok, :allow} = L2.evaluate_access(d, m, :read)
  end

  test "решение 1 (контроль): без обрыва графа запрет предка действует" do
    d = doc(%{agent_processing_allowed: true})
    m = mandate(%{graph_broken: false, ancestor_agent_denied: true})

    assert L2.effective_agent_allowed(d, m) == false

    assert {:error, :agent_processing_forbidden, "AGENT_PROCESSING_FORBIDDEN"} =
             L2.evaluate_access(d, m, :read)
  end

  test "решение 1 (контроль): собственный рубильник документа всё равно работает" do
    d = doc(%{agent_processing_allowed: false})
    m = mandate(%{graph_broken: true, ancestor_agent_denied: false})

    assert L2.effective_agent_allowed(d, m) == false
  end

  test "решение 2: отзыв доверенности без уведомлений, аудит тихий" do
    m = mandate(%{})
    revoked = L2.revoke_mandate(m)
    audit = L2.revocation_audit(revoked, "плановая ротация")

    assert revoked.revoked == true
    assert audit.event == "MANDATE_REVOKED"
    assert audit.notify == false
    assert audit.quiet == true
    assert {:error, :mandate_revoked, "MANDATE_REVOKED"} = L2.evaluate_access(doc(), revoked, :read)
  end

  test "решение 3: подпись с флажком расхождения импорта разрешена" do
    d = doc(%{import_discrepancy: true})
    m = mandate(%{actor_kind: :human, permissions: [:read, :sign]})

    assert L2.sign_allowed_with_discrepancy?(d) == true
    assert {:ok, :allow} = L2.evaluate_access(d, m, :sign)
  end

  test "решение 3 (контроль): флажок расхождения остаётся в результате сверки" do
    orig = [%{block: 1, text: "исходный"}]
    imp = [%{block: 1, text: "изменённый"}]

    assert %{status: :needs_user_choice, silent_autofix: false} =
             L2.reconcile_import(orig, imp)

    assert %{status: :marked_divergence, divergence_flag: true} =
             L2.reconcile_import(orig, imp, :mark_divergence)
  end

  test "решение 4: подписание оставляет документ в «Инициативе»" do
    assert {:ok, :initiative} = L2.route_workspace_stream(:signing)
    assert {:ok, :initiative} = L2.route_workspace_stream(:created)
    assert L2.owner_policy().signed_document_moves_to_execution == false
  end

  test "решение 4 (контроль): исполнение достижимо только явным действием" do
    assert {:ok, :execution} = L2.route_workspace_stream(:execute_order)
    assert {:ok, :execution} = L2.route_workspace_stream(:approval)
  end
end
