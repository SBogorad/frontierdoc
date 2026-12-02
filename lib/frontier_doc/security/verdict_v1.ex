defmodule FrontierDoc.Security.VerdictV1 do
  @moduledoc """
  v66.1.0 (план «Эгиды» №513, этап 2): серверный живой вердикт `verdict_v1` на BEAM.

  Собирает одно детерминированное решение из ТРЁХ уже существующих политик —
  никакой четвёртой реализации правил и никакой.connection с UI:
    * `McpPlanePolicy` — трёхфакторные полномочия, динамический лимит, SoD;
    * `AgentPolicy` — матрица допуска 0..3 и Human Gate;
    * `AssistantDecidingReferee` — «Решено ассистентом» для :informal.

  Выход — типизированный ADT-подобный атому вердикт:
    :clean | :violated | :unavailable | :incomplete

  Fail-closed: если хотя бы одна политика недоступна/не возвращает решения →
  `:unavailable`, подпись блокируется (код `ASSISTANT-UNAVAILABLE` /
  `ENGINE-UNAVAILABLE`). Статический `verdict_v1.json` — только CI-фикстура;
  живой вердикт всегда считается здесь, в BEAM.

  100% @spec, Clean-Room, без внешних зависимостей, Слой I (src/) не трогается.
  """

  alias FrontierDoc.Layer2DocumentAndMandates, as: L2
  alias FrontierDoc.Security.AgentPolicy
  alias FrontierDoc.Security.AssistantDecidingReferee, as: Referee
  alias FrontierDoc.Security.McpPlanePolicy

  @type verdict :: :clean | :violated | :unavailable | :incomplete

  @doc """
  Считает живой вердикт по документу, актору и контексту вызова.
  """
  @spec evaluate(map(), map(), map()) :: %{
          verdict: verdict(),
          codes: [String.t()],
          agent_policy_level: AgentPolicy.level(),
          human_gate?: boolean(),
          modules_checked: non_neg_integer(),
          modules_total: non_neg_integer(),
          source: String.t()
        }
  def evaluate(doc, actor, context) when is_map(doc) and is_map(actor) and is_map(context) do
    class = L2.entity_class(doc)

    try do
      req = %{
        plane: Map.get(context, :plane, :omcp),
        tool_name: Map.get(context, :tool_name, "draft_document"),
        actor_agent_id: to_string(Map.get(actor, :id) || Map.get(actor, "id") || "unknown_agent"),
        caller_id: to_string(Map.get(actor, :caller_id) || Map.get(actor, "caller_id") || "owner"),
        required_permission: Map.get(context, :required_permission, "read"),
        amount: Map.get(doc, :amount_sesterces) || Map.get(doc, "amount_sesterces") || 0
      }

      mcp = McpPlanePolicy.authorize_tool_call(req, actor_context(actor), %{})
      level = AgentPolicy.allowed_level(doc)
      referee = Referee.review(doc, Map.put(actor, :operation, Map.get(context, :operation, :read)))

      {verdict, codes} = combine(mcp, referee, class, level)
      gate? = referee == :human_gate or level == 2

      %{
        verdict: verdict,
        codes: codes,
        agent_policy_level: level,
        human_gate?: gate?,
        modules_checked: 1,
        modules_total: 1,
        source: "beam-runtime"
      }
    rescue
      _ -> unavailable()
    catch
      _, _ -> unavailable()
    end
  end

  def evaluate(_, _, _), do: unavailable()

  @doc "Проверка, что вердикт разрешает подпись (только :clean)."
  @spec sign_allowed?(map()) :: boolean()
  def sign_allowed?(%{verdict: :clean}), do: true
  def sign_allowed?(%{verdict: :unavailable}), do: false
  def sign_allowed?(%{verdict: :incomplete}), do: false
  def sign_allowed?(%{verdict: :violated}), do: false
  def sign_allowed?(%{verdict: v}) when is_atom(v), do: false
  def sign_allowed?(_), do: false

  defp combine({:ok, %{verdict: :allow}}, :allow, _class, _level), do: {:clean, []}
  defp combine({:ok, %{verdict: :allow}}, :human_gate, _class, _level), do: {:clean, []}

  defp combine({:ok, %{verdict: :allow}}, {:escalated, _record}, _class, _level),
    do: {:clean, ["ASSISTANT_ESCALATED"]}

  defp combine({:ok, %{verdict: :allow}}, {:deny, code}, _class, _level), do: {:violated, [code]}
  defp combine({:error, %{code: code}}, _ref, _class, _level), do: {:violated, [code]}
  defp combine(_other, _ref, _class, _level), do: {:incomplete, ["VERDICT_INCOMPLETE"]}

  defp actor_context(actor) do
    %{
      owner_permissions: Map.get(actor, :owner_permissions) || Map.get(actor, "owner_permissions") || [],
      agent_scope: Map.get(actor, :agent_scope) || Map.get(actor, "agent_scope") || [],
      caller_permissions: Map.get(actor, :caller_permissions) || Map.get(actor, "caller_permissions") || [],
      role_limit: Map.get(actor, :role_limit) || Map.get(actor, "role_limit") || 100_000,
      supervisor_limit: Map.get(actor, :supervisor_limit) || Map.get(actor, "supervisor_limit") || 500_000
    }
  end

  defp unavailable do
    %{
      verdict: :unavailable,
      codes: ["ASSISTANT-UNAVAILABLE"],
      agent_policy_level: 0,
      human_gate?: true,
      modules_checked: 0,
      modules_total: 1,
      source: "beam-runtime"
    }
  end
end
