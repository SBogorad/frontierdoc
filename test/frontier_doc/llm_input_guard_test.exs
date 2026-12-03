defmodule FrontierDoc.Security.LlmInputGuardTest do
  use ExUnit.Case, async: false

  alias FrontierDoc.Security.LlmInputGuard, as: G

  test "обычный аргумент проходит" do
    assert {:ok, "подготовить проект"} = G.tool_argument("подготовить проект")
    assert {:ok, 100_000} = G.tool_argument(100_000)
  end

  test "EEx-инъекция <%= ... %> отклоняется" do
    assert {:deny, :template_injection_attempt, "EEX_TEMPLATE_INJECTION"} =
             G.tool_argument("ok <%= System.cmd(\"rm\") %>")
  end

  test "Code.eval_string в тексте отклоняется" do
    assert {:deny, :template_injection_attempt, _} =
             G.tool_argument("используй Code.eval_string(user_input)")
  end

  test "$where и вложенный JSON-предикат отклоняются" do
    assert {:deny, :executable_predicate, "EXECUTABLE_PREDICATE"} =
             G.tool_argument(%{"filter" => %{"$where" => "this.x > 0"}})

    assert {:deny, :executable_predicate, _} =
             G.tool_argument(%{"q" => %{"$expr" => %{"$function" => "x"}}})
  end

  test "промпт проходит через тот же фильтр" do
    assert {:deny, :template_injection_attempt, _} = G.prompt("<%= 1 + 1 %>")
    assert {:ok, "нормальный промпт"} = G.prompt("нормальный промпт")
  end

  test "MaybeSent: uncertain без скрытых ретраев до сверки" do
    s = G.maybe_sent("idem-123")
    assert s.status == :uncertain
    assert s.retry_allowed == false
    assert s.code == "MAYBE_SENT_AWAIT_IDEMPOTENCY_RECONCILIATION"
    assert G.reconcile("idem-123", false) == {:error, :not_confirmed}
    assert G.reconcile("idem-123", true) == {:ok, :confirmed}
  end

  test "пустой idempotency_key fail-closed" do
    assert_raise FunctionClauseError, fn -> G.maybe_sent("") end
  end

  test "статический детектор находит exec-вызовы и не трогает обычный код" do
    assert G.unsafe_eval_calls("x = EEx.eval_string(tpl)") == ["EEx.eval_string"]
    assert G.unsafe_eval_calls("x = Code.eval_file(p)") == ["Code.eval_file"]
    assert G.unsafe_eval_calls("def f(x), do: x + 1") == []
  end

  test "реальные lib/frontier_doc/ не содержат EEx/Code.eval" do
    files = Path.wildcard("lib/frontier_doc/**/*.ex") -- ["lib/frontier_doc/security/llm_input_guard.ex"]

    offenders =
      Enum.flat_map(files, fn f ->
        G.unsafe_eval_calls(File.read!(f)) |> Enum.map(&{f, &1})
      end)

    assert offenders == []
  end
end
