defmodule FrontierDoc.Security.AgentPolicy do
  @moduledoc """
  v66.0.0 (Этап 2, ИИ-секретари): 4-уровневая матрица допуска ИИ и Human Gate.

  Уровни:
    0 — запрет любой обработки;
    1 — чтение и аналитика, без записи;
    2 — черновик с обязательным Human Gate (человек подтверждает);
    3 — детерминированное автоисполнение только для узких типовых справок.

  Fail-closed:
    * для `:rule` и распорядительных `:record` Уровень 3 архитектурно заблокирован;
    * `unstructured_clause_detected == true` жёстко блокирует Уровень 3;
    * при отсутствии Human Gate Уровень 2 не повышается;
    * SIGNATORY_NOT_HUMAN сохраняется безусловно.

  Clean-Room, без внешних зависимостей, 100% @spec. Слой I не трогается.
  """

  alias FrontierDoc.Layer2DocumentAndMandates, as: L2

  @type level :: 0 | 1 | 2 | 3

  @doc "Возвращает максимально допустимый уровень для документа."
  @spec allowed_level(map()) :: level()
  def allowed_level(doc) when is_map(doc) do
    class = L2.entity_class(doc)
    kind = Map.get(doc, :kind) || Map.get(doc, "kind")
    unstructured? = truthy?(Map.get(doc, :unstructured_clause_detected) || Map.get(doc, "unstructured_clause_detected"))

    requested =
      case Map.get(doc, :agent_policy_level) || Map.get(doc, "agent_policy_level") do
        n when n in [0, 1, 2, 3] -> n
        "0" -> 0
        "1" -> 1
        "2" -> 2
        "3" -> 3
        _ -> 0
      end

    cond do
      requested == 0 -> 0
      unstructured? and requested == 3 -> 2
      class == :rule and requested == 3 -> 2
      class == :record and directive_kind?(kind) and requested == 3 -> 2
      true -> requested
    end
  end

  def allowed_level(_), do: 0

  @doc """
  Human Gate Уровня 2: структура передаёт исходный фрагмент текста, сырые
  параметры и сработавшее правило; ведёт счётчик доли правок `override_rate`
  (анти-штамповка). Без human-подтверждения — fail-closed.
  """
  @spec human_gate(map(), map()) :: map()
  def human_gate(doc, decision) when is_map(doc) and is_map(decision) do
    actor_kind = Map.get(decision, :actor_kind) || Map.get(decision, "actor_kind")
    confirmed? = truthy?(Map.get(decision, :confirmed) || Map.get(decision, "confirmed"))
    source = Map.get(decision, :source_fragment) || Map.get(decision, "source_fragment")
    raw = Map.get(decision, :raw_params) || Map.get(decision, "raw_params") || %{}
    rule = Map.get(decision, :triggered_rule) || Map.get(decision, "triggered_rule")
    edits = Map.get(decision, :human_edits, 0) || Map.get(decision, "human_edits", 0)
    reviewed = Map.get(decision, :reviewed_fragments, 1) || Map.get(decision, "reviewed_fragments", 1)

    override_rate =
      if reviewed > 0 and is_number(edits), do: edits / reviewed, else: 0.0

    %{
      level: 2,
      actor_kind: actor_kind,
      confirmed: confirmed?,
      source_fragment: source,
      raw_params: raw,
      triggered_rule: rule,
      override_rate: override_rate,
      # анти-штамповка: 100% правок подозрительно, шлюз требует объяснения.
      stamp_risk?: override_rate >= 1.0,
      decision:
        if confirmed? and actor_kind != :agent and actor_kind != "agent" do
          :approved
        else
          :pending_human
        end
    }
  end

  def human_gate(_, _), do: %{level: 2, decision: :pending_human, override_rate: 0.0}

  @doc """
  Разрешить ли ИИ-секретарю действие. Возвращает `:allow`, `:human_gate` или
  `{:deny, code}`. Уровень 3 возможен только для узких справок.
  """
  @spec authorize(map(), map()) :: :allow | :human_gate | {:deny, String.t()}
  def authorize(doc, action) when is_map(doc) and is_map(action) do
    level = allowed_level(doc)
    actor = Map.get(action, :actor_kind) || Map.get(action, "actor_kind")
    operation = Map.get(action, :operation) || Map.get(action, "operation") || :read

    cond do
      actor in [:agent, "agent"] and truthy?(Map.get(action, :signing)) ->
        {:deny, "SIGNATORY_NOT_HUMAN"}

      level == 0 ->
        {:deny, "AGENT_PROCESSING_FORBIDDEN"}

      level == 1 and operation in [:read, :analyze] ->
        :allow

      level == 1 ->
        {:deny, "AGENT_WRITE_FORBIDDEN"}

      level == 2 ->
        :human_gate

      level == 3 and narrow_circuit?(doc) ->
        :allow

      level == 3 ->
        {:deny, "NARROW_CIRCUIT_ONLY"}
    end
  end

  def authorize(_, _), do: {:deny, "AGENT_PROCESSING_FORBIDDEN"}

  defp narrow_circuit?(doc) do
    kind = Map.get(doc, :kind) || Map.get(doc, "kind")
    L2.entity_class(doc) == :informal or kind == "memo_report"
  end

  defp directive_kind?(kind), do: kind in ["decree", "directive", "order", "act", "protocol", "resolution"]

  defp truthy?(v), do: v == true or v == "true"
end
