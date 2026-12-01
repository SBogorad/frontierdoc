defmodule FrontierDoc.Security.AssistantDecidingReferee do
  @moduledoc """
  v66.0.0 (Этап 2): лёгкий арбитр координации агентов.

  Для класса `:informal` (поздравления и уведомления) действие человека не
  требуется — сценарий «Решено ассистентом» разрешён с явной опцией эскалации
  в неизменяемую Запись (`:record`). Для `:rule` и распорядительных `:record`
  арбитр fail-closed требует Human Gate. 100% @spec, без зависимостей.
  """

  alias FrontierDoc.Layer2DocumentAndMandates, as: L2
  alias FrontierDoc.Security.AgentPolicy

  @doc """
  Ревью действия ассистента. `:allow` — можно, `:human_gate` — нужен человек,
  `{:deny, code}` — запрет, `{:escalated, record}` — эскалация в Запись.
  """
  @spec review(map(), map()) :: :allow | :human_gate | {:deny, String.t()} | {:escalated, map()}
  def review(doc, action) when is_map(doc) and is_map(action) do
    class = L2.entity_class(doc)

    cond do
      actor_agent?(action) and signing?(action) ->
        {:deny, "SIGNATORY_NOT_HUMAN"}

      class == :informal ->
        if truthy?(Map.get(action, :escalate_to_record) || Map.get(action, "escalate_to_record")) do
          {:escalated,
           doc
           |> Map.put(:entity_class, :record)
           |> Map.put(:mutable, false)
           |> Map.put(:escalation_reason, "ASSISTANT_DECIDED_ESCALATION")}
        else
          :allow
        end

      class == :rule or directive?(doc) ->
        :human_gate

      truthy?(Map.get(doc, :unstructured_clause_detected) || Map.get(doc, "unstructured_clause_detected")) ->
        {:deny, "UNSTRUCTURED_CLAUSE_ESCALATION"}

      true ->
        case AgentPolicy.authorize(doc, action) do
          :allow -> :allow
          :human_gate -> :human_gate
          {:deny, code} -> {:deny, code}
        end
    end
  end

  def review(_, _), do: {:deny, "REFINPUT_INVALID"}

  @doc "Прозрачная политика арбитра — машиночитаемая, для аудита."
  @spec policy() :: map()
  def policy do
    %{
      schema: "frontierdoc.assistant_deciding_referee_v1",
      informal_assistant_decision: :allow_with_optional_escalation,
      rule_requires_human_gate: true,
      directive_record_requires_human_gate: true,
      unstructured_clause: :deny_level3,
      signatory_not_human: :unconditional
    }
  end

  defp actor_agent?(action), do: Map.get(action, :actor_kind) in [:agent, "agent"]
  defp signing?(action), do: truthy?(Map.get(action, :signing))
  defp directive?(doc), do: Map.get(doc, :kind) in ["decree", "directive", "order", "act", "protocol", "resolution"]
  defp truthy?(v), do: v == true or v == "true"
end
