defmodule FrontierDoc.Security.McpPlanePolicy do
  @moduledoc """
  Политика жёсткого разделения плоскостей агентов OMCP (Data & Action Plane)
  и PMCP (Control & Dev Plane) для FrontierDoc v66.1+ (Слой II, Clean-Room MIT).

  Обновление v2 (по замечанию «Эгиды»):
  - Дефолтный лимит `default_agent_auto_sign_limit` больше не зашит жёстко в коде:
    передаётся явно через `:default_agent_auto_sign_limit` из `config/policy_limits.json`
    (или загружается на этапе компиляции через `@external_resource "config/policy_limits.json"`
    без какого-либо скрытого runtime I/O).

  Реализует 4 инварианта без внешних движков (OPA/Cedar/Temporal):
  1. Изоляция плоскостей (`:omcp` vs `:pmcp`).
  2. Трёхфакторный расчёт полномочий (`Owner ∩ Agent Scope ∩ Caller`) и динамический
     расчёт денежного лимита `min(role_limit, supervisor_limit, agent_auto_sign_limit || policy_default)`.
  3. Agentic Segregation of Duties (`MCP_SOD_CONFLICT`).
  4. Read-Only по умолчанию для внешних систем (1С / внешняя СЭД) с явным `:saga_writeback`
     (`idempotency_key` + `compensation_handler`).

  Чистые функции, 100% `@spec`, 0 скрытого runtime I/O, канонические атомные ключи `siem_event_v1`.
  """

  @policy_limits_path "config/policy_limits.json"
  @external_resource @policy_limits_path

  @compiled_default_agent_limit (case Code.ensure_loaded?(Jason) and File.regular?(@policy_limits_path) do
                                   true ->
                                     with {:ok, raw} <- File.read(@policy_limits_path),
                                          {:ok, %{"default_agent_auto_sign_limit" => lim}}
                                          when is_integer(lim) and lim >= 0 <- Jason.decode(raw) do
                                       lim
                                     else
                                       _ -> 100_000
                                     end

                                   false ->
                                     100_000
                                 end)

  @omcp_tools MapSet.new([
                "read_document",
                "query_ontology",
                "dry_run_precheck",
                "draft_document",
                "route_exception",
                "read_external_erp",
                "execute_action_saga"
              ])

  @pmcp_tools MapSet.new([
                "read_repo",
                "propose_code_patch",
                "update_ontology_schema",
                "run_ci_gates",
                "update_parity_corpus"
              ])

  @human_only_tools MapSet.new([
                      "sign_document_qualified",
                      "direct_issue_rule",
                      "accept_release_as_human"
                    ])

  @type plane :: :omcp | :pmcp
  @type external_mode :: :read_only | :saga_writeback

  @type three_factor_ctx :: %{
          required(:owner_permissions) => [String.t()],
          required(:agent_scope) => [String.t()],
          required(:caller_permissions) => [String.t()],
          required(:role_limit) => non_neg_integer(),
          required(:supervisor_limit) => non_neg_integer(),
          optional(:agent_auto_sign_limit) => non_neg_integer() | nil,
          optional(:default_agent_auto_sign_limit) => non_neg_integer()
        }

  @type tool_request :: %{
          required(:plane) => plane(),
          required(:tool_name) => String.t(),
          required(:actor_agent_id) => String.t(),
          required(:caller_id) => String.t(),
          required(:required_permission) => String.t(),
          optional(:amount) => non_neg_integer(),
          optional(:creator_agent_id) => String.t() | nil,
          optional(:requires_sod) => boolean(),
          optional(:external_target) => boolean(),
          optional(:external_mode) => external_mode(),
          optional(:idempotency_key) => String.t() | nil,
          optional(:compensation_handler) => String.t() | nil
        }

  @type siem_meta :: %{
          optional(:timestamp_utc) => String.t(),
          optional(:key_id) => String.t(),
          optional(:source_ref) => String.t(),
          optional(:chain_merkle_root) => String.t()
        }

  @type preflight_error ::
          {:error,
           %{
             code: String.t(),
             reason: atom(),
             module: module(),
             details: map()
           }}

  @type auth_ok ::
          {:ok,
           %{
             verdict: :allow,
             plane: plane(),
             tool_name: String.t(),
             effective_permissions: [String.t()],
             effective_limit: non_neg_integer(),
             decision_audit_envelope: map()
           }}

  @doc "Возвращает fallback-лимит из `config/policy_limits.json` (зафиксированный при компиляции)."
  @spec default_agent_auto_sign_limit() :: non_neg_integer()
  def default_agent_auto_sign_limit, do: @compiled_default_agent_limit

  @doc "Вычисляет пересечение прав трёх субъектов (Owner ∩ Agent Scope ∩ Caller)."
  @spec intersect_permissions(three_factor_ctx()) :: [String.t()]
  def intersect_permissions(%{
        owner_permissions: owner_p,
        agent_scope: agent_p,
        caller_permissions: caller_p
      })
      when is_list(owner_p) and is_list(agent_p) and is_list(caller_p) do
    owner_p
    |> MapSet.new()
    |> MapSet.intersection(MapSet.new(agent_p))
    |> MapSet.intersection(MapSet.new(caller_p))
    |> MapSet.to_list()
    |> Enum.sort()
  end

  @doc "Вычисляет динамический лимит агента: `min(role, supervisor, auto_sign_limit || policy_default)`."
  @spec effective_agent_limit(three_factor_ctx()) :: non_neg_integer()
  def effective_agent_limit(%{role_limit: r, supervisor_limit: s} = ctx)
      when is_integer(r) and r >= 0 and is_integer(s) and s >= 0 do
    policy_default =
      case Map.get(ctx, :default_agent_auto_sign_limit) do
        n when is_integer(n) and n >= 0 -> n
        _ -> @compiled_default_agent_limit
      end

    agent_lim =
      case Map.get(ctx, :agent_auto_sign_limit) do
        n when is_integer(n) and n >= 0 -> n
        nil -> policy_default
      end

    min(min(r, s), agent_lim)
  end

  @doc "Проверяет допустимость вызова MCP-инструмента (pre-tool guard)."
  @spec authorize_tool_call(tool_request(), three_factor_ctx(), siem_meta()) ::
          auth_ok() | preflight_error()
  def authorize_tool_call(req, ctx, meta \\ %{})
      when is_map(req) and is_map(ctx) and is_map(meta) do
    plane = Map.get(req, :plane)
    tool = Map.get(req, :tool_name, "")
    actor = Map.get(req, :actor_agent_id, "unknown_agent")
    req_perm = Map.get(req, :required_permission, "")
    amount = Map.get(req, :amount, 0)

    cond do
      MapSet.member?(@human_only_tools, tool) ->
        deny("SIGNATORY_NOT_HUMAN", :signatory_not_human, req, meta, %{tool_name: tool})

      plane not in [:omcp, :pmcp] ->
        deny("MCP_UNKNOWN_PLANE", :unknown_plane, req, meta, %{plane: plane})

      plane == :omcp and MapSet.member?(@pmcp_tools, tool) ->
        deny("MCP_PLANE_VIOLATION", :cross_plane_escalation, req, meta, %{
          plane: :omcp,
          forbidden_tool: tool
        })

      plane == :pmcp and MapSet.member?(@omcp_tools, tool) ->
        deny("MCP_PLANE_VIOLATION", :dev_agent_business_write_forbidden, req, meta, %{
          plane: :pmcp,
          forbidden_tool: tool
        })

      plane == :omcp and not MapSet.member?(@omcp_tools, tool) ->
        deny("MCP_TOOL_NOT_ALLOWLISTED", :tool_not_allowlisted, req, meta, %{
          plane: :omcp,
          tool_name: tool
        })

      plane == :pmcp and not MapSet.member?(@pmcp_tools, tool) ->
        deny("MCP_TOOL_NOT_ALLOWLISTED", :tool_not_allowlisted, req, meta, %{
          plane: :pmcp,
          tool_name: tool
        })

      Map.get(req, :requires_sod, false) and Map.get(req, :creator_agent_id) == actor ->
        deny("MCP_SOD_CONFLICT", :agentic_sod_self_approval, req, meta, %{
          actor_agent_id: actor,
          creator_agent_id: Map.get(req, :creator_agent_id)
        })

      Map.get(req, :external_target, false) and tool == "execute_action_saga" and
          Map.get(req, :external_mode, :read_only) != :saga_writeback ->
        deny("MCP_EXTERNAL_WRITE_DISABLED", :external_source_read_only, req, meta, %{
          external_mode: Map.get(req, :external_mode, :read_only)
        })

      Map.get(req, :external_target, false) and tool == "execute_action_saga" and
          (not non_empty_binary?(Map.get(req, :idempotency_key)) or
             not non_empty_binary?(Map.get(req, :compensation_handler))) ->
        deny("MCP_SAGA_CONTRACT_INCOMPLETE", :missing_idempotency_or_compensation, req, meta, %{
          tool_name: tool
        })

      true ->
        eff_perms = intersect_permissions(ctx)
        eff_limit = effective_agent_limit(ctx)

        cond do
          req_perm not in eff_perms ->
            deny("MCP_THREE_FACTOR_DENIED", :permission_not_in_intersection, req, meta, %{
              required_permission: req_perm,
              effective_permissions: eff_perms
            })

          plane == :omcp and is_integer(amount) and amount > eff_limit ->
            deny("MCP_AGENT_LIMIT_EXCEEDED", :amount_exceeds_effective_limit, req, meta, %{
              amount: amount,
              effective_limit: eff_limit
            })

          true ->
            {:ok,
             %{
               verdict: :allow,
               plane: plane,
               tool_name: tool,
               effective_permissions: eff_perms,
               effective_limit: eff_limit,
               decision_audit_envelope: build_decision_audit_envelope(req, meta, :allow, eff_limit)
             }}
        end
    end
  end

  @doc "Формирует детерминированный конверт аудита решения (Per-Decision Audit Envelope)."
  @spec build_decision_audit_envelope(tool_request(), siem_meta(), :allow | :deny, non_neg_integer()) ::
          map()
  def build_decision_audit_envelope(req, meta, verdict, eff_limit)
      when is_map(req) and is_map(meta) and verdict in [:allow, :deny] and is_integer(eff_limit) do
    %{
      schema_version: "mcp_decision_audit_v1",
      plane: Map.get(req, :plane),
      tool_name: Map.get(req, :tool_name),
      actor_agent_id: Map.get(req, :actor_agent_id),
      caller_id: Map.get(req, :caller_id),
      verdict: verdict,
      effective_limit: eff_limit,
      timestamp_utc: Map.get(meta, :timestamp_utc, "2026-12-01T00:00:00Z"),
      chain_merkle_root: Map.get(meta, :chain_merkle_root, String.duplicate("0", 64))
    }
  end

  @doc "Строит каноническое 10-польное событие `siem_event_v1` с атомными ключами."
  @spec to_siem_event_v1(String.t(), tool_request(), siem_meta()) :: map()
  def to_siem_event_v1(rule_id, req, meta)
      when is_binary(rule_id) and is_map(req) and is_map(meta) do
    %{
      schema_version: "siem_event_v1",
      timestamp_utc: Map.get(meta, :timestamp_utc, "2026-12-01T00:00:00Z"),
      severity: "CRITICAL",
      event_type: "T29_COORDINATION_ALERT",
      rule_id: rule_id,
      agent_id: Map.get(req, :actor_agent_id, "unknown_agent"),
      key_id: Map.get(meta, :key_id, "ed25519_mcp_gateway_v66"),
      source_ref: Map.get(meta, :source_ref, "mcp_plane_policy:#{Map.get(req, :tool_name, "unknown")}"),
      action_taken: "ROUTING_BLOCKED",
      chain_merkle_root: Map.get(meta, :chain_merkle_root, String.duplicate("0", 64))
    }
  end

  defp non_empty_binary?(val), do: is_binary(val) and byte_size(String.trim(val)) > 0

  defp deny(code, reason, req, meta, extra) do
    siem = to_siem_event_v1(code, req, meta)

    {:error,
     %{
       code: code,
       reason: reason,
       module: __MODULE__,
       details: Map.put(extra, :siem_event, siem)
     }}
  end
end
