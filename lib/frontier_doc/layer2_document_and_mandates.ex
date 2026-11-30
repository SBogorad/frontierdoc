defmodule FrontierDoc.Layer2DocumentAndMandates do
  @moduledoc """
  Модель документа Слоя II, потоки «Инициатива / Исполнение», граф доверенностей
  и алгоритм «честной сверки» обратного импорта для FrontierDoc v65.0 (№409 / №410).

  Инварианты (парные к доказательствам Lean 4 «Лапласа»):
  1. No Privilege Escalation: передоверие не может расширить набор прав выше прав
     делегирующего узла; агенту никогда не присваивается право подписи (`SIGNATORY_NOT_HUMAN`).
  2. Fail-Closed: при `agent_processing_allowed == false` любой доступ агента
     блокируется (`AGENT_PROCESSING_FORBIDDEN`), а при отзыве доверенности (`revoked == true`)
     доступ мгновенно прекращается (`MANDATE_REVOKED`).
  3. Управляемая видимость цепочки (`Управление -> Служба -> Отдел`):
     - Режим А (`:inherit_chain`): Отдел видит полную цепочку `[Управление] -> [Служба] -> [Отдел]`.
     - Режим Б (`:isolate_current`): граф обрывается, Отдел видит только `[Служба] -> [Отдел]`.
  4. Честная сверка импорта: скрытое автоисправление запрещено, строго 3 явных выбора.

  Слой I (ADR-001) не затрагивается. Clean-Room, MIT.
  """

  @groups %{
    # v65.2.0: «Поручение» (order) перенесено в ORGANIZATIONAL/:record;
    # в INFORMATIONAL остаются только письма, записки, поздравления и уведомления (:informal).
    "INFORMATIONAL" => ["letter", "memo_report", "greeting", "notice"],
    "ORGANIZATIONAL" => [
      "order",
      "decree",
      "directive",
      "act",
      "protocol",
      "charter",
      "regulation",
      "instruction",
      "recommendation",
      "decision",
      "resolution"
    ],
    "PERSONNEL" => ["application", "hr_order"],
    "TECHNICAL" => ["tech_spec", "tech_act", "tech_process", "tech_norm"]
  }

  @mutable_statuses ["draft", "rework"]

  # v65.2.0: явный класс сущности по ГОСТ Р 7.0.97 / ISO 9001 (Clean-Room,
  # без внутренних распоряжений). Класс НЕ заменяет таксономию №409 — он
  # определяет режим аудита, версионирование и возможность прямого выпуска.
  @entity_class_by_kind %{
    "charter" => :rule,
    "regulation" => :rule,
    "instruction" => :rule,
    "tech_norm" => :rule,
    "order" => :record,
    "decree" => :record,
    "directive" => :record,
    "act" => :record,
    "protocol" => :record,
    "decision" => :record,
    "resolution" => :record,
    "hr_order" => :record,
    "tech_act" => :record,
    "tech_spec" => :record,
    "tech_process" => :record,
    "letter" => :informal,
    "memo_report" => :informal,
    "recommendation" => :informal,
    "application" => :informal,
    "greeting" => :informal,
    "notice" => :informal
  }
  @rule_kinds ["charter", "regulation", "instruction", "tech_norm"]
  @all_permissions [:read, :comment, :approve, :execute, :sign, :delegate]

  @doc """
  Валидирует документ Слоя II по таксономии №409 (4 базовые группы, без финансового класса)
  и автоматически вычисляет атрибут `mutable` из статуса жизненного цикла.
  """
  @spec validate_document(map()) :: {:ok, map()} | {:error, atom(), String.t()}
  def validate_document(doc) when is_map(doc) do
    group = Map.get(doc, :group) || Map.get(doc, "group")
    kind = Map.get(doc, :kind) || Map.get(doc, "kind")
    status = Map.get(doc, :lifecycle_status) || Map.get(doc, "lifecycle_status") || "draft"
    agent_flag = Map.get(doc, :agent_processing_allowed, Map.get(doc, "agent_processing_allowed"))

    cond do
      group == "FINANCIAL" ->
        {:error, :financial_class_excluded, "FINANCIAL_CLASS_EXCLUDED"}

      not Map.has_key?(@groups, group) ->
        {:error, :invalid_document_group, "INVALID_DOCUMENT_GROUP"}

      kind not in Map.fetch!(@groups, group) ->
        {:error, :invalid_document_kind, "INVALID_DOCUMENT_KIND"}

      not is_boolean(agent_flag) ->
        {:error, :missing_agent_flag, "MISSING_AGENT_PROCESSING_FLAG"}

      true ->
        mutable = status in @mutable_statuses

        {:ok,
         doc
         |> Map.put(:mutable, mutable)
         |> Map.put(:lifecycle_status, status)
         |> Map.put(:agent_processing_allowed, agent_flag)}
    end
  end

  @doc """
  Переключатель «регистрируемый / нерегистрируемый» разрешено менять только на этапе подготовки.
  """
  @spec set_registrable(map(), boolean()) :: {:ok, map()} | {:error, atom(), String.t()}
  def set_registrable(doc, registrable) when is_map(doc) and is_boolean(registrable) do
    status = Map.get(doc, :lifecycle_status) || Map.get(doc, "lifecycle_status") || "draft"

    if status in @mutable_statuses do
      {:ok, Map.put(doc, :registrable, registrable)}
    else
      {:error, :document_immutable, "REGISTRABLE_LOCKED_AFTER_DRAFT"}
    end
  end

  @doc """
  Строгое разделение потоков работ (№409 раздел 3.1):
  - `:created` / `:signing` -> `:initiative` («Инициатива»)
  - `:approval` / `:review` / `:execute_order` -> `:execution` («Исполнение»)
  """
  @spec route_workspace_stream(atom() | String.t()) :: {:ok, :initiative | :execution} | {:error, :unknown_action}
  def route_workspace_stream(action) when action in [:created, :signing, "created", "signing"], do: {:ok, :initiative}

  def route_workspace_stream(action)
      when action in [:approval, :review, :execute_order, "approval", "review", "execute_order"],
      do: {:ok, :execution}

  def route_workspace_stream(_), do: {:error, :unknown_action}

  # --- Политика владельца на v65.0 (решения Сергея Витальевича, запрос №409) ---
  #
  # 1. inherit_deny_on_graph_break = false: при обрыве графа доверенностей запрет
  #    agent_processing = denied вышестоящего узла НЕ наследуется вниз. Документ
  #    оценивается по собственному рубильнику.
  # 2. Отзыв доверенности — без уведомлений: только закрытие доступа и тихая
  #    запись в аудите (notify: false).
  # 3. Подписание документа с флажком расхождения импорта разрешено: флажок
  #    остаётся видимым в карточке и в аудите, но не блокирует подпись.
  # 4. Подписанный документ остаётся в «Инициативе» с ручной сортировкой:
  #    подпись не переводит его в «Исполнение» автоматически.
  @inherit_deny_on_graph_break false
  @mandate_revocation_notifies false
  @import_discrepancy_blocks_signing false
  @signed_document_moves_to_execution false

  @doc """
  Действующая политика владельца для v65.0 (машиночитаемо, для аудита и UI).
  """
  @spec owner_policy() :: map()
  def owner_policy do
    %{
      inherit_deny_on_graph_break: @inherit_deny_on_graph_break,
      mandate_revocation_notifies: @mandate_revocation_notifies,
      import_discrepancy_blocks_signing: @import_discrepancy_blocks_signing,
      signed_document_moves_to_execution: @signed_document_moves_to_execution
    }
  end

  @doc """
  Эффективный рубильник обработки агентами (решение 1).

  При обрыве графа (graph_broken: true) запрет предка не наследуется: решает
  только собственный флаг документа. Иначе учитывается и запрет предка.
  """
  @spec effective_agent_allowed(map(), map()) :: boolean()
  def effective_agent_allowed(doc, mandate) when is_map(doc) and is_map(mandate) do
    own = Map.get(doc, :agent_processing_allowed, false)
    graph_broken = Map.get(mandate, :graph_broken, false)
    ancestor_denied = Map.get(mandate, :ancestor_agent_denied, false)

    if graph_broken and not @inherit_deny_on_graph_break do
      own
    else
      own and not ancestor_denied
    end
  end

  @doc """
  Запись в аудит при отзыве доверенности (решение 2): тихо, без уведомлений.
  """
  @spec revocation_audit(map(), String.t()) :: map()
  def revocation_audit(mandate, reason) when is_map(mandate) and is_binary(reason) do
    %{
      event: "MANDATE_REVOKED",
      actor_id: Map.get(mandate, :actor_id),
      unit: Map.get(mandate, :unit),
      reason: reason,
      notify: @mandate_revocation_notifies,
      quiet: true
    }
  end

  @doc """
  Можно ли подписывать документ при флажке расхождения импорта (решение 3).
  Флажок не блокирует подпись, но остаётся видимым в карточке и аудите.
  """
  @spec sign_allowed_with_discrepancy?(map()) :: boolean()
  def sign_allowed_with_discrepancy?(doc) when is_map(doc) do
    _flag = Map.get(doc, :import_discrepancy, false)
    not @import_discrepancy_blocks_signing
  end

  @doc """
  Передоверие доступа в графе доверенностей (No Privilege Escalation + запрет подписи агенту).
  """
  @spec delegate_access(map(), map(), [atom()], atom()) :: {:ok, map()} | {:error, atom(), String.t()}
  def delegate_access(parent_mandate, target_actor, requested_perms, mode)
      when is_map(parent_mandate) and is_map(target_actor) and is_list(requested_perms) do
    parent_perms = Map.get(parent_mandate, :permissions, [])
    parent_revoked = Map.get(parent_mandate, :revoked, false)
    target_is_agent = Map.get(target_actor, :kind) == :agent
    invalid_perms = Enum.reject(requested_perms, &(&1 in @all_permissions))
    escalated_perms = Enum.reject(requested_perms, &(&1 in parent_perms))

    cond do
      parent_revoked ->
        {:error, :mandate_revoked, "MANDATE_REVOKED"}

      invalid_perms != [] ->
        {:error, :invalid_permission, "INVALID_PERMISSION"}

      target_is_agent and :sign in requested_perms ->
        {:error, :signatory_not_human, "SIGNATORY_NOT_HUMAN"}

      escalated_perms != [] ->
        {:error, :no_privilege_escalation, "NO_PRIVILEGE_ESCALATION"}

      mode not in [:inherit_chain, :isolate_current, :general_contour] ->
        {:error, :invalid_delegation_mode, "INVALID_DELEGATION_MODE"}

      true ->
        visible_chain =
          case mode do
            :inherit_chain -> Map.get(parent_mandate, :visible_doc_ids, [])
            :general_contour -> Map.get(parent_mandate, :visible_doc_ids, [])
            :isolate_current -> []
          end

        {:ok,
         %{
           actor_id: Map.get(target_actor, :id),
           actor_kind: Map.get(target_actor, :kind, :human),
           unit: Map.get(target_actor, :unit, "Отдел"),
           permissions: requested_perms,
           mode: mode,
           visible_doc_ids: visible_chain,
           revoked: false,
           signatory_flag: if(target_is_agent, do: "SIGNATORY_NOT_HUMAN", else: "MCHD_003_ELIGIBLE")
         }}
    end
  end

  @doc """
  Отзыв доверенности (немедленный fail-closed).
  """
  @spec revoke_mandate(map()) :: map()
  def revoke_mandate(mandate) when is_map(mandate), do: Map.put(mandate, :revoked, true)

  @doc """
  Fail-closed проверка доступа к документу по графу доверенностей и рубильнику обработки агентами.
  """
  @spec evaluate_access(map(), map(), atom()) :: {:ok, :allow} | {:error, atom(), String.t()}
  def evaluate_access(doc, mandate, requested_perm) when is_map(doc) and is_map(mandate) do
    actor_kind = Map.get(mandate, :actor_kind, :human)
    revoked = Map.get(mandate, :revoked, false)
    perms = Map.get(mandate, :permissions, [])
    doc_id = Map.get(doc, :uuid)
    visible_ids = Map.get(mandate, :visible_doc_ids, [])
    current_doc_id = Map.get(mandate, :current_doc_id)

    cond do
      revoked ->
        {:error, :mandate_revoked, "MANDATE_REVOKED"}

      # Решение 1: при обрыве графа запрет предка не наследуется (политика владельца).
      actor_kind == :agent and not effective_agent_allowed(doc, mandate) ->
        {:error, :agent_processing_forbidden, "AGENT_PROCESSING_FORBIDDEN"}

      actor_kind == :agent and requested_perm == :sign ->
        {:error, :signatory_not_human, "SIGNATORY_NOT_HUMAN"}

      doc_id != current_doc_id and doc_id not in visible_ids ->
        {:error, :chain_isolated, "CHAIN_ISOLATED"}

      requested_perm not in perms ->
        {:error, :no_privilege_escalation, "NO_PRIVILEGE_ESCALATION"}

      true ->
        {:ok, :allow}
    end
  end

  @doc """
  Алгоритм «честной сверки» обратного импорта (№409 раздел 3.3).
  Скрытое автоисправление запрещено: при расхождениях требуется явный выбор пользователя.
  """
  @spec reconcile_import([map()], [map()], atom() | nil) :: map()
  def reconcile_import(original_blocks, imported_blocks, choice \\ nil)
      when is_list(original_blocks) and is_list(imported_blocks) do
    diffs = compute_block_diffs(original_blocks, imported_blocks)

    if diffs == [] do
      %{status: :identical, diffs: [], working_blocks: original_blocks, divergence_flag: false}
    else
      case choice do
        nil ->
          %{
            status: :needs_user_choice,
            silent_autofix: false,
            diffs: diffs,
            choices: [:reject_import, :replace_working_copy, :mark_divergence]
          }

        :reject_import ->
          %{status: :rejected, diffs: diffs, working_blocks: original_blocks, divergence_flag: false}

        :replace_working_copy ->
          %{status: :replaced, diffs: diffs, working_blocks: imported_blocks, divergence_flag: false}

        :mark_divergence ->
          %{status: :marked_divergence, diffs: diffs, working_blocks: original_blocks, divergence_flag: true}
      end
    end
  end

  @doc """
  Три списка связей карточки: `predecessors`, `related`, `successors`.

  Если включён режим Б (`ISOLATE_CURRENT`) и связь ведёт в закрытую цепочку,
  соответствующая запись помечается `access: :chain_isolated` — без утечки содержимого.
  """
  @spec document_links(map(), [map()]) ::
          %{predecessors: [map()], related: [map()], successors: [map()]}
  def document_links(doc, links) when is_map(doc) and is_list(links) do
    mode = Map.get(doc, :mandate_mode) || Map.get(doc, "mandate_mode") || :inherit_chain
    isolated? = mode in [:isolate_current, "ISOLATE_CURRENT", "isolate_current"]

    links
    |> Enum.map(fn link ->
      kind = Map.get(link, :kind) || Map.get(link, "kind") || :related
      target = Map.get(link, :doc_id) || Map.get(link, "doc_id")
      restriction = Map.get(link, :restriction) || Map.get(link, "restriction")

      if isolated? and restriction == :chain_isolated do
        Map.put(link, :access, :chain_isolated)
      else
        Map.put(link, :access, :allow)
      end
      |> Map.put(:relation, kind)
      |> Map.put(:target, target)
    end)
    |> then(fn normalized ->
      %{
        predecessors: Enum.filter(normalized, &(&1.relation in [:predecessor, "predecessor"])),
        related: Enum.filter(normalized, &(&1.relation in [:related, "related"])),
        successors: Enum.filter(normalized, &(&1.relation in [:successor, "successor"]))
      }
    end)
  end

  def document_links(_, _), do: %{predecessors: [], related: [], successors: []}

  @doc """
  Явный класс сущности документа: :rule, :record или :informal.
  «Поручение» (order) переносится в :record — это неизменяемый факт из прошлого.
  """
  @spec entity_class(map()) :: :rule | :record | :informal
  def entity_class(doc) when is_map(doc) do
    explicit = Map.get(doc, :entity_class) || Map.get(doc, "entity_class")

    case explicit do
      cls when cls in [:rule, :record, :informal] ->
        cls

      "rule" ->
        :rule

      "record" ->
        :record

      "informal" ->
        :informal

      _ ->
        kind = Map.get(doc, :kind) || Map.get(doc, "kind")
        Map.get(@entity_class_by_kind, kind, :record)
    end
  end

  def entity_class(_), do: :record

  @doc """
  Проверка, что вид документа соответствует заявленному классу.
  """
  @spec entity_class_allowed?(map(), atom()) :: boolean()
  def entity_class_allowed?(doc, expected) when is_map(doc) and expected in [:rule, :record, :informal] do
    entity_class(doc) == expected
  end

  def entity_class_allowed?(_, _), do: false

  @doc """
  Выпуск директивы в 1 шаг без согласующих (v65.2.0).

  Разрешён ТОЛЬКО если одновременно:
    * инициатор — человек (не агент): SIGNATORY_NOT_HUMAN безусловно;
    * conflict_flags == [] (не затронуты чужие ресурсы, бюджет и безопасность);
    * класс сущности не :rule (правила НОРМАТИВНЫХ видов требуют согласования);
    * документ находится в пределах полномочий инициатора.

  Любое нарушение — fail-closed, без тихой подмены на :ok.
  """
  @spec direct_issue(map(), map()) :: {:ok, map()} | {:error, atom(), String.t()}
  def direct_issue(doc, initiator) when is_map(doc) and is_map(initiator) do
    actor_kind = Map.get(initiator, :kind) || Map.get(initiator, "kind")
    conflicts = Map.get(doc, :conflict_flags) || Map.get(doc, "conflict_flags") || []
    class = entity_class(doc)
    within = Map.get(doc, :within_initiator_authority) || Map.get(doc, "within_initiator_authority")
    kind = Map.get(doc, :kind) || Map.get(doc, "kind")
    normative? = kind in @rule_kinds

    cond do
      actor_kind == :agent or actor_kind == "agent" ->
        {:error, :signatory_not_human, "SIGNATORY_NOT_HUMAN"}

      conflicts != [] ->
        {:error, :approval_required, "CONFLICT_REQUIRES_APPROVAL"}

      class == :rule or normative? ->
        {:error, :approval_required, "NORMATIVE_RULE_REQUIRES_APPROVAL"}

      within != true ->
        {:error, :authority_exceeded, "OUT_OF_INITIATOR_AUTHORITY"}

      class == :informal ->
        {:error, :not_a_regulated_directive, "INFORMAL_CLASS_NOT_ISSUABLE"}

      true ->
        {:ok,
         doc
         |> Map.put(:entity_class, :record)
         |> Map.put(:lifecycle_status, "signed")
         |> Map.put(:mutable, false)
         |> Map.put(:issued_by, Map.get(initiator, :id) || Map.get(initiator, "id"))
         |> Map.put(:approval_chain, [])}
    end
  end

  def direct_issue(_, _), do: {:error, :invalid_input, "EXPECTED_DOC_AND_INITIATOR_MAPS"}

  defp compute_block_diffs(orig, imp) do
    max_len = max(length(orig), length(imp))

    0..(max_len - 1)
    |> Enum.reduce([], fn idx, acc ->
      o = Enum.at(orig, idx)
      i = Enum.at(imp, idx)

      if o == i do
        acc
      else
        [%{index: idx, original: o, imported: i} | acc]
      end
    end)
    |> Enum.reverse()
  end
end
