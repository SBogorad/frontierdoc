defmodule FrontierDoc.Security.VerdictV1Test do
  use ExUnit.Case, async: false

  alias FrontierDoc.Security.VerdictV1

  @human %{
    id: "human-1",
    kind: :human,
    owner_permissions: ["read", "sign"],
    agent_scope: ["read", "sign"],
    caller_permissions: ["read", "sign"],
    role_limit: 250_000,
    supervisor_limit: 500_000
  }

  @agent %{
    id: "agent-1",
    kind: :agent,
    owner_permissions: ["read", "sign"],
    agent_scope: ["read", "sign"],
    caller_permissions: ["read", "sign"],
    role_limit: 250_000,
    supervisor_limit: 500_000
  }

  @sample_doc %{uuid: "D-1", kind: "order", group: "ORGANIZATIONAL", amount_sesterces: 100}

  @ctx %{plane: :omcp, tool_name: "draft_document", required_permission: "read"}

  test "чистый вердикт для человека с разрешённым инструментом" do
    v = VerdictV1.evaluate(@sample_doc, @human, @ctx)
    assert v.verdict == :clean
    assert v.codes == []
    assert v.source == "beam-runtime"
    assert v.modules_checked == 1
    assert v.modules_total == 1
    assert VerdictV1.sign_allowed?(v)
  end

  test "VERDICT read-only: agent_policy_level из бэкенда, не из UI" do
    v = VerdictV1.evaluate(@sample_doc, @human, @ctx)
    assert is_integer(v.agent_policy_level)
    assert v.agent_policy_level in 0..3
  end

  test "агент не подписывает — SIGNATORY_NOT_HUMAN безусловно" do
    v =
      VerdictV1.evaluate(@sample_doc, @agent, %{
        @ctx
        | tool_name: "sign_document_qualified",
          required_permission: "sign"
      })

    assert v.verdict == :violated
    assert "SIGNATORY_NOT_HUMAN" in v.codes
    refute VerdictV1.sign_allowed?(v)
  end

  test "попытка PMCP-инструмента через OMCP блокируется" do
    v = VerdictV1.evaluate(@sample_doc, @human, %{@ctx | tool_name: "deploy_agent"})
    assert v.verdict == :violated
    refute VerdictV1.sign_allowed?(v)
  end

  test "невалидный ввод даёт unavailable и блокирует подпись (fail-closed)" do
    v = VerdictV1.evaluate(nil, nil, nil)
    assert v.verdict == :unavailable
    assert v.codes == ["ASSISTANT-UNAVAILABLE"]
    assert v.modules_checked == 0
    assert v.modules_total == 1
    refute VerdictV1.sign_allowed?(v)
  end

  test "sign_allowed? разрешает только :clean" do
    assert VerdictV1.sign_allowed?(%{verdict: :clean})
    refute VerdictV1.sign_allowed?(%{verdict: :violated})
    refute VerdictV1.sign_allowed?(%{verdict: :unavailable})
    refute VerdictV1.sign_allowed?(%{verdict: :incomplete})
  end
end
